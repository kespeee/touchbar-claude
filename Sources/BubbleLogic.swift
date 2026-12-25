import Foundation
import CoreGraphics

// Decides when the menu bar bubble should speak up. Foundation only, so it's testable without Cocoa
// (tests/run_logic_tests.sh).

/// Why a session wants the user's attention.
enum NeedKind: Equatable {
    case permission, question, done, limit, stopped
    /// For a `waiting` session: what it's waiting on.
    init(tool: String) { self = tool == "AskUserQuestion" ? .question : .permission }
    /// For any session that wants attention. The hook marks a turn that ended with a question "asks",
    /// and one that ran into the plan's limit "limit".
    init(state: String, tool: String) {
        switch state {
        case "done": self = tool == "asks" ? .question : .done
        case "failed": self = tool == "limit" ? .limit : .stopped
        default: self.init(tool: tool)
        }
    }
}

/// Finished turns shorter than this don't get a bubble (you were most likely watching).
let doneBubbleMinDuration: Double = 20

/// The parts of a session file the bubble cares about.
struct SessionSnapshot {
    let id: String
    let state: String
    let since: Double
    let workStart: Double
    let tool: String
}

/// One "this session needs you" moment. `since` tells two separate waits of one session apart.
struct NeedEvent: Equatable {
    let sessionId: String
    let since: Double
    let kind: NeedKind
    var duration: Double = 0   // how long the turn took, for `.done`
}

/// Edge-triggers on sessions entering `waiting`, `done` or `failed`: each produces exactly one event. A switch
/// between a question and a permission prompt counts as a new wait (the hook keeps `since` then).
/// A finished turn only produces an event if it took `doneBubbleMinDuration` or more.
/// The first update only records what's already waiting, so launching the app doesn't
/// replay old requests.
final class NeedTracker {
    private var waiting: [String: (since: Double, kind: NeedKind)] = [:]   // by session id
    private var seeded = false

    func update(_ sessions: [SessionSnapshot]) -> (new: [NeedEvent], cleared: [String]) {
        var now: [String: (since: Double, kind: NeedKind)] = [:]
        var new: [NeedEvent] = []
        for s in sessions where ["waiting", "done", "failed"].contains(s.state) {
            let kind = NeedKind(state: s.state, tool: s.tool)
            now[s.id] = (s.since, kind)
            guard seeded, waiting[s.id]?.since != s.since || waiting[s.id]?.kind != kind else { continue }
            let duration = s.since - s.workStart
            if s.state == "done", s.workStart <= 0 || duration < doneBubbleMinDuration { continue }
            new.append(NeedEvent(sessionId: s.id, since: s.since, kind: kind, duration: kind == .done ? duration : 0))
        }
        let cleared = seeded ? waiting.keys.filter { now[$0] == nil }.sorted() : []
        waiting = now
        seeded = true
        return (new, cleared)
    }
}

func bubbleHeadline(kind: NeedKind, project: String, duration: Double = 0) -> String {
    let who = project.isEmpty ? "Claude" : project
    switch kind {
    case .permission: return "\(who) needs permission"
    case .question: return "\(who) has a question"
    case .done: return "\(who) done · \(formatDuration(duration))"
    case .limit: return "\(who) hit the limit"
    case .stopped: return "\(who) stopped on an error"
    }
}

/// The bubble's second line: the hook's note, or a fallback for a finished turn with no message.
/// Cut at 140 visible characters (Swift counts an emoji family or a flag as one), with "…" when cut.
/// The hook only caps the note's size; this is where it's shortened for the bubble.
func bubbleDetail(kind: NeedKind, note: String) -> String {
    if note.isEmpty && kind == .done { return "Waiting for your next instruction" }
    return note.count > 140 ? String(note.prefix(140)) + "…" : note
}

/// "30s", "4m 12s", "1h 1m" (the Touch Bar's format).
func formatDuration(_ s: Double) -> String {
    let s = Int(max(0, s))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m \(s % 60)s" }
    return "\(s / 3600)h \(s % 3600 / 60)m"
}

/// Before showing one more bubble: index of the bubble to remove so at most `max` are live,
/// or nil if there's room. Bubbles already fading out (`closing`) don't count and aren't picked.
func oldestToEvict(closing: [Bool], max: Int) -> Int? {
    let live = closing.indices.filter { !closing[$0] }
    return live.count >= max ? live.first : nil
}

/// Deletes everything the hook keeps for one session (state, info, bubble note).
func removeSessionFiles(root: URL, id: String) {
    for dir in ["sessions", "meta", "notes"] {
        try? FileManager.default.removeItem(at: root.appendingPathComponent("\(dir)/\(id)"))
    }
}

/// The pixel bubble's words: a tag in the corner, then "<opener> <project> <rest>".
struct BubbleCopy: Equatable {
    let tag: String
    let opener: String
    let project: String
    let rest: String
}

func bubbleCopy(kind: NeedKind, project: String, duration: Double = 0) -> BubbleCopy {
    let who = project.isEmpty ? "Claude" : project
    switch kind {
    case .question: return BubbleCopy(tag: "QUESTION", opener: "Psst!", project: who, rest: "has a question for you")
    case .permission: return BubbleCopy(tag: "NEEDS YOUR OK", opener: "Hey!", project: who, rest: "wants to run something")
    case .done: return BubbleCopy(tag: "DONE · \(formatDuration(duration))", opener: "Ta-da!", project: who, rest: "is finished")
    case .limit: return BubbleCopy(tag: "LIMIT HIT", opener: "Oof!", project: who, rest: "hit the limit")
    case .stopped: return BubbleCopy(tag: "STOPPED", opener: "Uh-oh!", project: who, rest: "stopped on an error")
    }
}

/// How many characters of the detail line the typewriter shows `elapsed` seconds after the bubble appeared.
func typedCount(length: Int, elapsed: Double, delay: Double = 0.3, perChar: Double = 0.022) -> Int {
    guard elapsed > delay else { return 0 }
    return min(length, Int((elapsed - delay) / perChar))
}

/// A bubble's full size (tail area and shadow included) and the height of its box alone.
struct BubbleSize: Equatable {
    let width: CGFloat
    let height: CGFloat
    let box: CGFloat
}

/// Where one bubble of the stack goes (screen coordinates, y up).
struct StackSlot: Equatable {
    let frame: CGRect
    let tucked: Bool   // drawn as a blank box peeking out behind the front bubble
    let tail: Bool
}

/// Lays out the stack under the mascot, newest first. Collapsed: the newest is in front and older
/// ones tuck behind it, each `peek` lower and `2 × peek` narrower. Expanded (hovered): all shown in a
/// column, newest on top; bubbles after the first drop their (empty) tail area to keep the column tight.
func stackLayout(_ sizes: [BubbleSize], minX: CGFloat, top: CGFloat, expanded: Bool,
                 tailH: CGFloat, shadow: CGFloat, gap: CGFloat, peek: CGFloat = 8, hasTail: Bool) -> [StackSlot] {
    guard let front = sizes.first else { return [] }
    let frontFrame = CGRect(x: minX, y: top - front.height, width: front.width, height: front.height)
    var out = [StackSlot(frame: frontFrame, tucked: false, tail: hasTail)]
    if expanded {
        var nextTop = frontFrame.minY + shadow - gap
        for s in sizes.dropFirst() {
            let f = CGRect(x: minX, y: nextTop - s.height + tailH, width: s.width, height: s.height)
            out.append(StackSlot(frame: f, tucked: false, tail: false))
            nextTop = f.minY + shadow - gap
        }
    } else {
        for i in 1..<sizes.count {
            let d = peek * CGFloat(i)
            let f = CGRect(x: minX + d, y: frontFrame.minY - d, width: front.width - 2 * d, height: front.box + shadow)
            out.append(StackSlot(frame: f, tucked: true, tail: false))
        }
    }
    return out
}

/// The point a bubble pops out of and shrinks back into: the mascot's spot on the menu bar, given in
/// the bubble view's own coordinates. Bubbles lower in the stack get a pivot above their top edge, so
/// they too shrink toward the mascot. `window` in screen coordinates (y up); `flipped` = the layer's y
/// runs down; `fallbackX` (no icon to point at) is the bubble's own tail tip.
func scalePivot(window: CGRect, iconX: CGFloat?, barBottom: CGFloat, fallbackX: CGFloat, flipped: Bool) -> CGPoint {
    let x = iconX.map { $0 - window.minX } ?? fallbackX
    let above = max(0, barBottom - window.maxY)
    return CGPoint(x: x, y: flipped ? -above : window.height + above)
}

/// A screen, as far as placing bubbles goes (screen coordinates, y up).
struct ScreenBox: Equatable {
    let frame: CGRect
    let visible: CGRect                  // without the menu bar and the Dock
    let notch: ClosedRange<CGFloat>?     // the camera housing, left to right
}

/// Where the bubbles and the panel hang from. `x`: the mascot's centre, nil when its place isn't known
/// (they go to the right edge). `hasTail`: the mascot is there to point at.
struct HangSpot: Equatable {
    var top: CGFloat, x: CGFloat?, hasTail: Bool, rightEdge: CGFloat, bottom: CGFloat
}

/// Whether `screen` shows its menu bar now (a full-screen app hides it). `bars`: the menu bar windows on
/// screen, in window-list coordinates: y down from the top of the primary screen.
func menuBarShown(on screen: CGRect, primaryHeight: CGFloat, bars: [CGRect]) -> Bool {
    bars.contains { abs($0.minY - (primaryHeight - screen.maxY)) < 1 && abs($0.midX - screen.midX) < 1 }
}

/// Always on the `active` screen, under the mascot. A full-screen app hides the menu bar, but macOS still
/// says where the mascot is, so the bubbles keep to that place, just without a tail. Behind the notch
/// (too many icons) there's no place to keep to.
func hangSpot(iconX: CGFloat?, iconBottom: CGFloat = 0, iconScreen: ScreenBox?, iconVisible: Bool, active: ScreenBox) -> HangSpot {
    let v = active.visible
    if iconVisible, let iconX, iconScreen == active, active.notch?.contains(iconX) != true {
        // From the menu bar's bottom edge (the tail starts at the bar, not behind it). An auto-hiding
        // menu bar has no edge to use: the icon's bottom.
        return HangSpot(top: v.maxY < active.frame.maxY ? v.maxY : iconBottom, x: iconX, hasTail: true, rightEdge: v.maxX - 4, bottom: v.minY)
    }
    var x: CGFloat?
    if let iconX, let iconScreen {
        // Every screen's menu bar has the same icons, lined up from the right.
        let here = active.frame.maxX - (iconScreen.frame.maxX - iconX)
        if here > active.frame.minX, here < active.frame.maxX, active.notch?.contains(here) != true { x = here }
    }
    return HangSpot(top: v.maxY - 8, x: x, hasTail: false, rightEdge: v.maxX - 12, bottom: v.minY)
}

/// Whether the user cancelled a wait that began at `since` (seconds since 1970): pressed Esc on a
/// question, or denied a permission prompt. No hook fires for either, but the transcript records a
/// rejected tool result and "[Request interrupted by user ...]". Only the main conversation counts.
func waitCancelled(transcriptTail: String, since: Double) -> Bool {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    for line in transcriptTail.split(separator: "\n") {
        guard line.contains("interrupted by user") || line.contains("doesn't want to proceed"),
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              obj["type"] as? String == "user", obj["isSidechain"] as? Bool != true,
              let stamp = obj["timestamp"] as? String, let at = iso.date(from: stamp),
              at.timeIntervalSince1970 >= since,
              let content = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
        for block in content {
            if block["type"] as? String == "text", (block["text"] as? String)?.hasPrefix("[Request interrupted by user") == true { return true }
            if block["type"] as? String == "tool_result", block["is_error"] as? Bool == true,
               "\(block["content"] ?? "")".contains("doesn't want to proceed") { return true }
        }
    }
    return false
}


/// Whether the user is already looking at this very session, so no bubble is needed. The session's app
/// must be in front; if both terminal devices are known, the front tab must also be this session's tab.
/// When a tab can't be told (other apps, no permission), being in the app counts as looking.
func isLookingAtSession(hostIsFront: Bool, sessionTTY: String?, frontTTY: String?) -> Bool {
    guard hostIsFront else { return false }
    guard let s = sessionTTY, s.hasPrefix("/dev/"), let f = frontTTY, f.hasPrefix("/dev/") else { return true }
    return s == f
}

/// The newest `/rename` of a session, read from its transcript ("customTitle" entries), or "".
func lastCustomTitle(in transcript: String) -> String {
    guard let key = transcript.range(of: "\"customTitle\":\"", options: .backwards),
          let end = transcript[key.upperBound...].firstIndex(of: "\"") else { return "" }
    return String(transcript[key.upperBound..<end])
}

/// What a bubble calls a session: "<name> · <project>" once it has been renamed, else the project.
func sessionLabel(name: String, project: String) -> String {
    if name.isEmpty || name == project { return project }
    return project.isEmpty ? name : "\(name) · \(project)"
}

// MARK: Touch Bar message

/// A session label cut to `max` characters with "…", so the message keeps most of the Touch Bar.
func shortLabel(_ s: String, max: Int = 40) -> String {
    s.count <= max ? s : String(s.prefix(max - 1)) + "…"
}

/// The full Touch Bar's text while a session needs you or just finished: what it is and which
/// session (`others` more waiting shown as " +N"), then its message, or a generic line without one.
func touchBarMessage(kind: NeedKind, label: String, note: String, others: Int, duration: Double) -> (title: String, subtitle: String) {
    var title: String
    switch kind {
    case .permission: title = "Needs your OK"
    case .question: title = "Question"
    case .done: title = "Done!"
    case .limit: title = "Limit hit"
    case .stopped: title = "Stopped"
    }
    if !label.isEmpty { title += " · " + shortLabel(label) }
    if others > 0 { title += " +\(others)" }
    let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
    if !text.isEmpty { return (title, text) }
    switch kind {
    case .permission: return (title, "Claude is asking for permission")
    case .question: return (title, "Claude has a question")
    case .done: return (title, duration > 0 ? "Finished in \(formatDuration(duration))" : "All finished")
    case .limit: return (title, "Claude hit the plan's limit")
    case .stopped: return (title, "Claude stopped on an error")
    }
}

/// What a working session is doing, from the tool it's running.
func activityLabel(tool: String) -> String {
    switch tool {
    case "": return "Thinking"
    case "Bash", "BashOutput", "KillShell": return "Running a command"
    case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
    case "Read": return "Reading files"
    case "Grep", "Glob", "LS": return "Searching the code"
    case "WebFetch", "WebSearch": return "Browsing the web"
    case "Task", "Agent": return "Running a subagent"
    case "TodoWrite": return "Planning"
    default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
    }
}

// MARK: Session list (the menu bar menu)

/// A row's state, most urgent first: the list is sorted in this order.
enum RowState: Int, Comparable {
    case permission, question, stopped, done, working, idle
    static func < (a: RowState, b: RowState) -> Bool { a.rawValue < b.rawValue }
}

/// A finished session reads as "Done" this long, then as idle.
let listDoneFor: Double = 30 * 60
/// A `working` session with no update for this long was interrupted (Esc sends no hook): idle.
/// Same as StatusModel.staleWorking.
let staleWorkingAfter: Double = 20 * 60
/// Up to this many sessions every one gets a row; past it, idle ones fold into a submenu.
let listMaxRows = 8

/// One session as the list needs it.
struct ListInput {
    let id: String
    let label: String   // sessionLabel(name:project:)
    let state: String   // as in the session file: working, waiting, done, idle
    let since: Double
    let workStart: Double
    let updated: Double
    let tool: String
}

struct ListRow: Equatable {
    let id: String
    let state: RowState
    let title: String
    let subtitle: String
}

func rowState(state: String, tool: String, since: Double, updated: Double, now: Double) -> RowState {
    switch state {
    case "waiting": return NeedKind(tool: tool) == .question ? .question : .permission
    case "working": return now - updated < staleWorkingAfter ? .working : .idle
    case "done": return now - since < listDoneFor ? .done : .idle
    case "failed": return .stopped
    default: return .idle
    }
}

/// "45s", "2m", "1h 5m": coarser than formatDuration, since the list ticks once a second.
func shortDuration(_ s: Double) -> String {
    let s = Int(max(0, s))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m" }
    let m = s % 3600 / 60
    return m == 0 ? "\(s / 3600)h" : "\(s / 3600)h \(m)m"
}

func rowSubtitle(_ state: RowState, since: Double, workStart: Double, tool: String, now: Double) -> String {
    switch state {
    case .permission: return "Needs your OK · \(shortDuration(now - since))"
    case .question: return "Has a question · \(shortDuration(now - since))"
    case .stopped: return "Stopped · \(shortDuration(now - since))"
    case .done: return "Done · \(shortDuration(now - since)) ago"
    case .working: return "\(activityLabel(tool: tool)) · \(shortDuration(now - (workStart > 0 ? workStart : since)))"
    case .idle: return since > 0 ? "Idle · \(shortDuration(now - since))" : "Idle"
    }
}

/// Whether a session's Claude process is still running, from the pids the hook recorded (its own
/// parent first, then up to the terminal) and a way to look one up: nil if gone, else its executable path.
/// The first pid is normally Claude itself. If the hook ran through a shell that has since exited,
/// a live Claude further up still counts; a live shell, terminal or app alone does not (they outlive Claude).
func sessionAlive(chain: [Int32], process: (Int32) -> String?) -> Bool {
    guard let first = chain.first else { return true }   // unknown: show it
    if process(first) != nil { return true }
    return chain.dropFirst().contains { pid in
        process(pid).map(isClaudeCLI) ?? false
    }
}

/// The Claude Code CLI: ~/.local/share/claude/versions/2.1.345 (the native install), a `claude`
/// binary, or node running the npm package. Not an app such as the Claude desktop app.
func isClaudeCLI(path: String) -> Bool {
    let name = (path as NSString).lastPathComponent
    // The desktop app runs its own copy of the CLI, packed as claude.app.
    if path.contains(".app/") { return name == "claude" && path.contains("/claude.app/Contents/MacOS/") }
    return name == "claude" || name == "node" || path.contains("/claude/versions/")
}

/// The menu's rows, most urgent first: requests longest-waiting first, everything else newest first.
/// With more than `maxRows` sessions, idle ones come back separately (oldest last) for a submenu.
func sessionList(_ items: [ListInput], now: Double, maxRows: Int = listMaxRows) -> (rows: [ListRow], folded: [ListRow]) {
    let rows = items.map { i -> (row: ListRow, since: Double) in
        let st = rowState(state: i.state, tool: i.tool, since: i.since, updated: i.updated, now: now)
        let title = i.label.isEmpty ? "Claude session" : i.label
        return (ListRow(id: i.id, state: st, title: title,
                        subtitle: rowSubtitle(st, since: i.since, workStart: i.workStart, tool: i.tool, now: now)), i.since)
    }.sorted { a, b in
        if a.row.state != b.row.state { return a.row.state < b.row.state }
        if a.since != b.since {
            let waiting = a.row.state == .permission || a.row.state == .question
            return waiting ? a.since < b.since : a.since > b.since
        }
        return a.row.id < b.row.id
    }.map(\.row)
    guard rows.count > maxRows else { return (rows, []) }
    return (rows.filter { $0.state != .idle }, rows.filter { $0.state == .idle })
}

// MARK: Terminals

/// The Warp link the hook recorded (meta line 8), if it's a plain warp://session/<id>.
func warpFocusURL(_ s: String) -> URL? {
    guard s.range(of: "^warp(preview)?://session/[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { return nil }
    return URL(string: s)
}

/// How the Touch Bar line splits its width: the title gets at most `titleShare` of it, so the message
/// (the point) keeps the rest after a 10 pt gap. While working the title column is fixed instead.
func textColumns(titleWidth: CGFloat, available: CGFloat, fixedTitle: CGFloat? = nil,
                 titleShare: CGFloat = 0.4) -> (title: CGFloat, subtitle: CGFloat) {
    let t = fixedTitle ?? min(titleWidth, available * titleShare)
    return (t, max(0, available - t - 10))
}

/// The session the Touch Bar message is about: the longest-waiting live session, else the live one
/// that finished last. Sessions whose Claude has gone (`alive` false) never take the message: their
/// files can linger for hours.
func touchBarFocus(waiting: [SessionSnapshot], done: [SessionSnapshot], alive: (String) -> Bool) -> SessionSnapshot? {
    if let w = waiting.filter({ alive($0.id) }).min(by: { ($0.since, $0.id) < ($1.since, $1.id) }) { return w }
    return done.filter { alive($0.id) }.max { $0.since < $1.since }
}

/// How many waiting sessions are still running (the message's own plus the "+N").
func liveCount(waiting: [SessionSnapshot], alive: (String) -> Bool) -> Int {
    waiting.filter { alive($0.id) }.count
}
