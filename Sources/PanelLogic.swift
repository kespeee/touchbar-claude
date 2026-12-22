import Foundation

// What the menu bar panel shows, and in which order. Foundation only, so it's testable without Cocoa
// (tests/run_logic_tests.sh).

/// What a row is about; all but the last two share the bubbles' tags and colours (NeedKind).
enum PanelTag: Equatable {
    case permission, question, limit, stopped, done, running, idle
}

/// One session as the panel needs it.
struct PanelInput {
    let id: String
    let name: String      // from /rename, or ""
    let project: String
    let state: String     // as in the session file: working, waiting, done, failed, idle
    let tool: String
    let since: Double
    let workStart: Double
    let updated: Double
    let note: String      // the message the hook saved for the bubble
}

struct PanelRow: Equatable, Identifiable {
    let id: String
    let tag: PanelTag
    let name: String      // "" when the session has no name of its own
    let project: String
    let detail: String
    let time: String
    let since: Double
    /// "Got it" can put it away: the turn is over, so nothing else would clear it.
    let canClear: Bool
}

struct PanelModel: Equatable {
    var needs: [PanelRow] = [], done: [PanelRow] = [], running: [PanelRow] = [], idle: [PanelRow] = []
    /// The rows keys 1–9 jump to, top to bottom.
    var jumpOrder: [String] { (needs + done + running).map(\.id) }
}

/// Groups the sessions: requests longest-waiting first, everything else newest first.
/// `cleared`: sessions marked "Got it", with the `since` of the turn that was cleared. A newer turn shows again.
func panelModel(_ items: [PanelInput], now: Double, cleared: [String: Double], limits: PlanLimits? = nil) -> PanelModel {
    var m = PanelModel()
    for i in items.sorted(by: { ($0.since, $0.id) < ($1.since, $1.id) }) {
        let tag: PanelTag
        switch i.state {
        case "waiting", "done", "failed":
            switch NeedKind(state: i.state, tool: i.tool) {
            case _ where i.state != "waiting" && cleared[i.id] == i.since: tag = .idle
            case .permission: tag = .permission
            case .question: tag = .question
            case .limit: tag = .limit
            case .stopped: tag = .stopped
            case .done: tag = .done
            }
        case "working": tag = now - i.updated < staleWorkingAfter ? .running : .idle
        default: tag = .idle
        }
        let started = tag == .running && i.workStart > 0 ? i.workStart : i.since
        let row = PanelRow(id: i.id, tag: tag, name: i.name == i.project ? "" : i.name,
                           project: i.project.isEmpty && i.name.isEmpty ? "Claude session" : i.project,
                           detail: panelDetail(tag, i, limits, now), time: started > 0 ? shortDuration(now - started) : "", since: i.since,
                           canClear: tag != .idle && (i.state == "done" || i.state == "failed"))
        switch tag {
        case .permission, .question, .limit, .stopped: m.needs.append(row)
        case .done: m.done.insert(row, at: 0)
        case .running: m.running.insert(row, at: 0)
        case .idle: m.idle.insert(row, at: 0)
        }
    }
    return m
}

/// Whether a session needs the user now: it waits on a request, stopped on an error or limit, or ended with
/// a question. The last two until they're marked "Got it" (`cleared`: the `since` that was). The panel's
/// first group, the count and the mascot all follow this.
func needsUser(state: String, tool: String, since: Double, cleared: Double?) -> Bool {
    switch state {
    case "waiting": return true
    case "done", "failed": return cleared != since && NeedKind(state: state, tool: tool) != .done
    default: return false
    }
}

private func panelDetail(_ tag: PanelTag, _ i: PanelInput, _ limits: PlanLimits?, _ now: Double) -> String {
    let note = i.note.trimmingCharacters(in: .whitespacesAndNewlines)
    switch tag {
    case .permission:
        // The tag already says it needs your OK: keep what for ("Bash: Deploy the site").
        let prefix = "Claude needs your permission to use "
        if note.isEmpty { return "Claude is asking for permission" }
        return note.hasPrefix(prefix) ? String(note.dropFirst(prefix.count)) : note
    case .question: return note.isEmpty ? "Claude has a question" : note
    case .stopped: return note.isEmpty ? "Claude stopped on an error" : note
    case .limit:
        let text = note.isEmpty ? "Claude hit the plan's limit" : note
        // Claude's message usually says when it resets; if not, the used-up window does.
        let full = [limits?.week, limits?.five].compactMap { $0 }.first { $0.left(now: now) == 0 }
        guard let full, !text.localizedCaseInsensitiveContains("reset") else { return text }
        return "\(text) · resets \(resetTime(full.resets, now: now))"
    case .done:
        if !note.isEmpty { return note }
        return i.workStart > 0 && i.since > i.workStart ? "Finished in \(formatDuration(i.since - i.workStart))" : "All finished"
    case .running: return activityLabel(tool: i.tool)
    case .idle: return "Idle"
    }
}

/// The finished turns you've marked "Got it", by session id, kept across restarts.
final class ClearedMarks {
    private(set) var marks: [String: Double]
    private let file: URL

    init(file: URL) {
        self.file = file
        marks = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Double].self, from: $0) } ?? [:]
    }

    func clear(_ id: String, since: Double) { marks[id] = since; save() }
    func unclear(_ id: String) { marks[id] = nil; save() }
    func reset() { marks = [:]; save() }
    /// Forgets sessions that no longer exist.
    func keepOnly(_ ids: Set<String>) {
        let kept = marks.filter { ids.contains($0.key) }
        if kept.count != marks.count { marks = kept; save() }
    }

    private func save() {
        try? JSONEncoder().encode(marks).write(to: file, options: .atomic)
    }
}

/// Whether to keep a session whose file was last touched `age` seconds ago. Past 12 hours it's abandoned,
/// unless its Claude still runs: a turn that finished in the evening must still be there in the morning.
func keepSession(age: Double, claudeRunning: Bool) -> Bool {
    age <= 12 * 3600 || (claudeRunning && age <= 7 * 86400)
}

/// Splits text for drawing: Pixelify Sans' 5 reads as an S and its 2 as an 8 at small sizes, so numbers
/// (with their units: "4m 12s") are drawn in the system font.
func textRuns(_ s: String) -> [(text: String, digits: Bool)] {
    var out: [(text: String, digits: Bool)] = []
    var rest = s.startIndex
    while let r = s.range(of: "[0-9]+([hms]\\b( [0-9]+[hms]\\b)*)?", options: .regularExpression, range: rest..<s.endIndex) {
        if r.lowerBound > rest { out.append((String(s[rest..<r.lowerBound]), false)) }
        out.append((String(s[r]), true))
        rest = r.upperBound
    }
    if rest < s.endIndex { out.append((String(s[rest...]), false)) }
    return out
}

// MARK: Plan limits

/// One usage window of the plan, as Claude Code reports it.
struct PlanWindow: Equatable {
    let used: Double      // percent
    let resets: Double    // unix time

    /// Whole percent left. Never shows 0 before it's really used up; full again once the window has reset.
    func left(now: Double) -> Int {
        if resets <= now { return 100 }
        return used >= 100 ? 0 : min(100, max(1, Int((100 - used).rounded())))
    }
}

/// The numbers one session last saved. `at`: when the reply that brought them came in.
struct LimitFile: Equatable {
    var five: PlanWindow?
    var week: PlanWindow?
    var at: Double
    var transcript = ""
}

struct PlanLimits: Equatable {
    let five: PlanWindow?
    let week: PlanWindow?
    let at: Double
}

/// Limits count for the whole account, but every session saves the numbers it last saw, and a quiet one can
/// save old numbers again. So: the window of the latest reply (the account in use now, if you switched),
/// and the highest use seen in it (use only goes up).
func mergeLimits(_ files: [LimitFile], now: Double) -> PlanLimits? {
    var at = 0.0
    func pick(_ key: KeyPath<LimitFile, PlanWindow?>) -> PlanWindow? {
        let seen = files.compactMap { f in f[keyPath: key].map { (window: $0, at: f.at) } }
        guard let latest = seen.max(by: { ($0.at, $0.window.resets) < ($1.at, $1.window.resets) })?.window.resets else { return nil }
        // Reset times can differ by moments between replies; windows are hours apart.
        let same = seen.filter { abs(latest - $0.window.resets) < 600 }
        guard let best = same.max(by: { ($0.window.used, $0.at) < ($1.window.used, $1.at) }) else { return nil }
        at = max(at, best.at)
        return best.window
    }
    let five = pick(\.five), week = pick(\.week)
    return five == nil && week == nil ? nil : PlanLimits(five: five, week: week, at: at)
}

/// Reads the limits from what Claude Code passes to a status line; nil if there are none in it.
func parseLimits(_ data: Data) -> LimitFile? {
    guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let rl = o["rate_limits"] as? [String: Any] else { return nil }
    func window(_ key: String) -> PlanWindow? {
        guard let w = rl[key] as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
              let resets = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
        return PlanWindow(used: used, resets: resets)
    }
    let f = LimitFile(five: window("five_hour"), week: window("seven_day"), at: 0, transcript: o["transcript_path"] as? String ?? "")
    return f.five == nil && f.week == nil ? nil : f
}

/// When Claude last replied, from the end of a transcript.
func lastReplyTime(in tail: String) -> Double? {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    for line in tail.split(separator: "\n").reversed() where line.contains("\"assistant\"") {
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], o["type"] as? String == "assistant",
              let at = (o["timestamp"] as? String).flatMap(iso.date(from:)) else { continue }
        return at.timeIntervalSince1970
    }
    return nil
}

/// "17:00" within a day, otherwise the weekday: "Sun".
func resetTime(_ at: Double, now: Double) -> String {
    let f = DateFormatter()
    if at - now < 86400 { f.setLocalizedDateFormatFromTemplate("jmm") } else { f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE" }
    return f.string(from: Date(timeIntervalSince1970: at))
}

func limitsAge(at: Double, now: Double) -> String {
    now - at < 60 ? "Limits from just now" : "Limits from \(shortDuration(now - at)) ago"
}
