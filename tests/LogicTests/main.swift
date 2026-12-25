import Foundation

// Tests for Sources/BubbleLogic.swift. Run with: sh tests/run_logic_tests.sh
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("PASS \(name)") } else { print("FAIL \(name) \(detail())"); failures += 1 }
}
func snap(_ id: String, _ state: String, _ since: Double, _ tool: String = "Bash", work: Double = 0) -> SessionSnapshot {
    SessionSnapshot(id: id, state: state, since: since, workStart: work, tool: tool)
}

check("kindFromTool",
      NeedKind(tool: "AskUserQuestion") == .question && NeedKind(tool: "Bash") == .permission && NeedKind(tool: "") == .permission)

do {
    let t = NeedTracker()
    let r = t.update([snap("a", "waiting", 100)])
    check("seedsWithoutEmitting", r.new.isEmpty && r.cleared.isEmpty, "\(r)")
}

do {
    let t = NeedTracker()
    _ = t.update([snap("a", "working", 100)])
    let r1 = t.update([snap("a", "waiting", 105)])
    check("emitsOnNewWait", r1.new == [NeedEvent(sessionId: "a", since: 105, kind: .permission)], "\(r1)")
    let r2 = t.update([snap("a", "waiting", 105)])
    check("noRepeatWhileWaiting", r2.new.isEmpty, "\(r2)")
    _ = t.update([snap("a", "working", 110)])
    let r3 = t.update([snap("a", "waiting", 120, "AskUserQuestion")])
    check("newWaitBubblesAgain", r3.new == [NeedEvent(sessionId: "a", since: 120, kind: .question)], "\(r3)")
    let r4 = t.update([snap("a", "working", 125)])
    check("reportsCleared", r4.cleared == ["a"], "\(r4)")
}

do {
    // The hook keeps `since` when waiting repeats, so a question followed by a permission prompt
    // (or the reverse) in the same session only shows up as a change of tool.
    let t = NeedTracker()
    _ = t.update([snap("a", "working", 100)])
    _ = t.update([snap("a", "waiting", 100, "AskUserQuestion")])
    let r = t.update([snap("a", "waiting", 100, "")])
    check("kindChangeBubblesAgain", r.new == [NeedEvent(sessionId: "a", since: 100, kind: .permission)], "\(r)")
    let r2 = t.update([snap("a", "waiting", 100, "AskUserQuestion")])
    check("kindChangeBackBubblesAgain", r2.new == [NeedEvent(sessionId: "a", since: 100, kind: .question)], "\(r2)")
}

do {
    let t = NeedTracker()
    _ = t.update([snap("b", "working", 0)])
    _ = t.update([snap("b", "waiting", 1)])
    let r = t.update([])
    check("reportsClearedWhenGone", r.cleared == ["b"], "\(r)")
}

do {
    let t = NeedTracker()
    _ = t.update([])
    let r = t.update([snap("a", "waiting", 1), snap("b", "waiting", 2)])
    check("severalSessions", Set(r.new.map(\.sessionId)) == ["a", "b"] && r.new.count == 2, "\(r)")
}

check("headlines",
      bubbleHeadline(kind: .permission, project: "landing-page") == "landing-page needs permission"
      && bubbleHeadline(kind: .question, project: "landing-page") == "landing-page has a question")
check("headlineFallsBackToClaude", bubbleHeadline(kind: .permission, project: "") == "Claude needs permission")

// Which bubble to remove before showing one more: the oldest one that isn't already fading out.
check("evictOldestWhenFull", oldestToEvict(closing: [false, false, false], max: 3) == 0)
check("noEvictWithRoom", oldestToEvict(closing: [false], max: 3) == nil)
check("fadingBubbleFreesItsSlot", oldestToEvict(closing: [true, false, false], max: 3) == nil)
check("evictSkipsFading", oldestToEvict(closing: [true, false, false, false], max: 3) == 1)

do {
    // A session that vanishes and comes back waiting is a new request, even with the same `since`.
    let t = NeedTracker()
    _ = t.update([snap("a", "working", 1)])
    _ = t.update([snap("a", "waiting", 5)])
    _ = t.update([])
    let r = t.update([snap("a", "waiting", 5)])
    check("reappearBubblesAgain", r.new.count == 1, "\(r)")
}

do {
    // Abandoned-session cleanup removes all three of the session's files.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tbc-\(UUID().uuidString)")
    for d in ["sessions", "meta", "notes"] {
        try! FileManager.default.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
        try! "x".write(to: root.appendingPathComponent("\(d)/s1"), atomically: true, encoding: .utf8)
        try! "x".write(to: root.appendingPathComponent("\(d)/s2"), atomically: true, encoding: .utf8)
    }
    removeSessionFiles(root: root, id: "s1")
    let left = ["sessions", "meta", "notes"].flatMap { d in
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(d).path)) ?? []).map { "\(d)/\($0)" }
    }.sorted()
    check("cleanupRemovesAllFiles", left == ["meta/s2", "notes/s2", "sessions/s2"], "\(left)")
    try? FileManager.default.removeItem(at: root)
}

// Finished turns: a bubble only when the turn took 20 s or more.
do {
    let t = NeedTracker()
    _ = t.update([snap("a", "working", 100, work: 100)])
    let r = t.update([snap("a", "done", 130, work: 100)])
    check("doneBubblesAfterLongTurn", r.new == [NeedEvent(sessionId: "a", since: 130, kind: .done, duration: 30)], "\(r)")
    let r2 = t.update([snap("a", "done", 130, work: 100)])
    check("doneNoRepeat", r2.new.isEmpty, "\(r2)")
    let r3 = t.update([snap("a", "working", 140, work: 140)])
    check("doneClearedOnNextPrompt", r3.cleared == ["a"], "\(r3)")
    let r4 = t.update([snap("a", "done", 150, work: 140)])
    check("doneSkipsShortTurn", r4.new.isEmpty, "\(r4)")
}
do {
    let t = NeedTracker()
    let r = t.update([snap("a", "done", 500, work: 100)])
    check("doneNotReplayedAtLaunch", r.new.isEmpty, "\(r)")
}
check("formatDuration", formatDuration(252) == "4m 12s" && formatDuration(30) == "30s" && formatDuration(3700) == "1h 1m")
check("doneHeadline",
      bubbleHeadline(kind: .done, project: "landing-page", duration: 252) == "landing-page done · 4m 12s"
      && bubbleHeadline(kind: .done, project: "", duration: 30) == "Claude done · 30s")
check("doneDetailFallback",
      bubbleDetail(kind: .done, note: "") == "Waiting for your next instruction"
      && bubbleDetail(kind: .done, note: "Added it") == "Added it"
      && bubbleDetail(kind: .question, note: "") == "")

// Pixel bubble copy and typewriter timing.
check("copyQuestion", bubbleCopy(kind: .question, project: "landing-page")
      == BubbleCopy(tag: "QUESTION", opener: "Psst!", project: "landing-page", rest: "has a question for you"))
check("copyPermission", bubbleCopy(kind: .permission, project: "api-server")
      == BubbleCopy(tag: "NEEDS YOUR OK", opener: "Hey!", project: "api-server", rest: "wants to run something"))
check("copyDone", bubbleCopy(kind: .done, project: "landing-page", duration: 252)
      == BubbleCopy(tag: "DONE · 4m 12s", opener: "Ta-da!", project: "landing-page", rest: "is finished"))
check("copyFallsBackToClaude", bubbleCopy(kind: .question, project: "").project == "Claude")
check("typedCountBeforeDelay", typedCount(length: 40, elapsed: 0.2) == 0)
check("typedCountMidway", typedCount(length: 40, elapsed: 0.3 + 0.22 + 0.001) == 10)
check("typedCountClamps", typedCount(length: 40, elapsed: 60) == 40)

// Stack layout (screen coordinates, y up). Sizes newest first: full size and box height.
do {
    let sizes = [BubbleSize(width: 312, height: 140, box: 124), BubbleSize(width: 312, height: 160, box: 144), BubbleSize(width: 312, height: 120, box: 104)]
    let c = stackLayout(sizes, minX: 700, top: 870, expanded: false, tailH: 12, shadow: 4, gap: 6, hasTail: true)
    check("collapsedFront", c[0] == StackSlot(frame: CGRect(x: 700, y: 730, width: 312, height: 140), tucked: false, tail: true), "\(c[0])")
    check("collapsedTucked1", c[1] == StackSlot(frame: CGRect(x: 708, y: 722, width: 296, height: 128), tucked: true, tail: false), "\(c[1])")
    check("collapsedTucked2", c[2] == StackSlot(frame: CGRect(x: 716, y: 714, width: 280, height: 128), tucked: true, tail: false), "\(c[2])")
    let e = stackLayout(sizes, minX: 700, top: 870, expanded: true, tailH: 12, shadow: 4, gap: 6, hasTail: true)
    check("expandedFirst", e[0] == StackSlot(frame: CGRect(x: 700, y: 730, width: 312, height: 140), tucked: false, tail: true), "\(e[0])")
    // next top = 730 + 4 - 6 = 728; trimmed by the tail area: y = 728 - 160 + 12 = 580
    check("expandedSecond", e[1] == StackSlot(frame: CGRect(x: 700, y: 580, width: 312, height: 160), tucked: false, tail: false), "\(e[1])")
    check("expandedThird", e[2].frame.origin.y == 580 + 4 - 6 - 120 + 12 && !e[2].tucked, "\(e[2])")
    let one = stackLayout([sizes[0]], minX: 700, top: 870, expanded: false, tailH: 12, shadow: 4, gap: 6, hasTail: false)
    check("noTailWithoutIcon", one.count == 1 && !one[0].tail)
}

// Where a bubble scales from and back into: the mascot's spot on the menu bar, in the bubble's own coordinates.
do {
    let front = scalePivot(window: CGRect(x: 700, y: 730, width: 312, height: 140), iconX: 1012.5, barBottom: 870, fallbackX: 289.5, flipped: false)
    check("pivotFront", front == CGPoint(x: 312.5, y: 140), "\(front)")
    let tucked = scalePivot(window: CGRect(x: 708, y: 722, width: 296, height: 128), iconX: 1012.5, barBottom: 870, fallbackX: 289.5, flipped: false)
    check("pivotTucked", tucked == CGPoint(x: 304.5, y: 148), "\(tucked)")
    let flipped = scalePivot(window: CGRect(x: 708, y: 722, width: 296, height: 128), iconX: 1012.5, barBottom: 870, fallbackX: 289.5, flipped: true)
    check("pivotFlipped", flipped == CGPoint(x: 304.5, y: -20), "\(flipped)")
    let noIcon = scalePivot(window: CGRect(x: 700, y: 730, width: 312, height: 140), iconX: nil, barBottom: 870, fallbackX: 289.5, flipped: false)
    check("pivotNoIcon", noIcon == CGPoint(x: 289.5, y: 140), "\(noIcon)")
}

// Where the bubbles hang: on the active screen, at the mascot's place on its menu bar.
do {
    let laptop = ScreenBox(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 63, width: 1512, height: 886), notch: 662...850)
    let ext = ScreenBox(frame: CGRect(x: -538, y: 982, width: 2560, height: 1440), visible: CGRect(x: -538, y: 982, width: 2560, height: 1410), notch: nil)
    let shown = hangSpot(iconX: 1439, iconScreen: ext, iconVisible: true, active: ext)
    check("hangUnderMascot", shown == HangSpot(top: 2392, x: 1439, hasTail: true, rightEdge: 2018, bottom: 982), "\(shown)")
    // A full-screen app hides the menu bar: same place, nothing to point at.
    let full = hangSpot(iconX: 1439, iconScreen: ext, iconVisible: false, active: ext)
    check("hangFullScreenKeepsPlace", full == HangSpot(top: 2384, x: 1439, hasTail: false, rightEdge: 2010, bottom: 982), "\(full)")
    // The icon is reported on the other screen: menu bars line up from the right.
    let moved = hangSpot(iconX: 1439, iconScreen: ext, iconVisible: true, active: laptop)
    check("hangFollowsActiveScreen", moved == HangSpot(top: 941, x: 929, hasTail: false, rightEdge: 1500, bottom: 63), "\(moved)")
    // No icon, behind the notch, or off the screen: the active screen's corner.
    let corner = HangSpot(top: 941, x: nil, hasTail: false, rightEdge: 1500, bottom: 63)
    check("hangNoIcon", hangSpot(iconX: nil, iconScreen: nil, iconVisible: false, active: laptop) == corner)
    check("hangBehindNotch", hangSpot(iconX: 700, iconScreen: laptop, iconVisible: false, active: laptop) == corner)
    check("hangBehindNotchBarShown", hangSpot(iconX: 700, iconScreen: laptop, iconVisible: true, active: laptop) == corner)
    check("hangOffScreen", hangSpot(iconX: -900, iconScreen: ext, iconVisible: false, active: laptop) == corner)
}

// Whether a screen shows its menu bar, from the menu bar windows (y down from the primary screen's top).
do {
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982), ext = CGRect(x: -538, y: 982, width: 2560, height: 1440)
    let laptopBar = CGRect(x: 0, y: 0, width: 1512, height: 33), extBar = CGRect(x: -538, y: -1440, width: 2560, height: 30)
    check("barOnBoth", menuBarShown(on: laptop, primaryHeight: 982, bars: [extBar, laptopBar]) && menuBarShown(on: ext, primaryHeight: 982, bars: [extBar, laptopBar]))
    check("barHiddenByFullScreen", !menuBarShown(on: ext, primaryHeight: 982, bars: [laptopBar]))
    check("barSlidOut", !menuBarShown(on: laptop, primaryHeight: 982, bars: [laptopBar.offsetBy(dx: 0, dy: -33)]))
    check("barNone", !menuBarShown(on: laptop, primaryHeight: 982, bars: []))
}

// Detail text is cut at 140 visible characters, never inside an emoji, with "…" when cut.
do {
    let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"   // one visible emoji, five code points
    let long = String(repeating: "a", count: 138) + family + "tail"
    check("detailCutKeepsEmojiWhole", bubbleDetail(kind: .question, note: long) == String(repeating: "a", count: 138) + family + "t…")
    check("detailShortUntouched", bubbleDetail(kind: .question, note: "Clerk or Supabase?") == "Clerk or Supabase?")
    check("detailExactly140Untouched", bubbleDetail(kind: .done, note: String(repeating: "b", count: 140)) == String(repeating: "b", count: 140))
}

// A wait the user cancelled (Esc on a question, or a denied permission prompt) shows up only in the
// transcript: a rejected tool result and "[Request interrupted by user ...]" after the wait began.
do {
    let since = 1796588099.0   // 2026-12-06T20:14:59Z
    let rejected = #"{"type":"user","isSidechain":false,"timestamp":"2026-12-06T20:15:20.882Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","is_error":true,"content":"The user doesn't want to proceed with this tool use. The tool use was rejected."}]}}"#
    let interrupted = #"{"type":"user","isSidechain":false,"timestamp":"2026-12-06T20:15:20.884Z","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#
    let assistant = #"{"type":"assistant","timestamp":"2026-12-06T20:15:30.000Z","message":{"role":"assistant","content":[{"type":"text","text":"[Request interrupted by user for tool use] is what Esc leaves"}]}}"#
    let subagent = #"{"type":"user","isSidechain":true,"timestamp":"2026-12-06T20:15:20.884Z","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
    check("cancelledByEsc", waitCancelled(transcriptTail: rejected + "\n" + interrupted + "\n", since: since))
    check("cancelledByDenial", waitCancelled(transcriptTail: "garbage line\n" + rejected, since: since))
    check("oldCancelDoesNotCount", !waitCancelled(transcriptTail: interrupted, since: since + 60))
    check("assistantQuotingDoesNotCount", !waitCancelled(transcriptTail: assistant, since: since))
    check("subagentDoesNotCount", !waitCancelled(transcriptTail: subagent, since: since))
    check("emptyTail", !waitCancelled(transcriptTail: "", since: since))
}

// Tab-aware quiet rule
check("otherAppFront_speaks", !isLookingAtSession(hostIsFront: false, sessionTTY: "/dev/ttys001", frontTTY: nil))
check("sameTab_quiet", isLookingAtSession(hostIsFront: true, sessionTTY: "/dev/ttys001", frontTTY: "/dev/ttys001"))
check("otherTab_speaks", !isLookingAtSession(hostIsFront: true, sessionTTY: "/dev/ttys001", frontTTY: "/dev/ttys002"))
check("unknownTab_quiet", isLookingAtSession(hostIsFront: true, sessionTTY: "-", frontTTY: "/dev/ttys002"))
check("noFrontTTY_quiet", isLookingAtSession(hostIsFront: true, sessionTTY: "/dev/ttys001", frontTTY: nil))
// /rename + label
let tr = "{\"type\":\"custom-title\",\"customTitle\":\"discussions\"}\n{\"x\":1}\n{\"type\":\"custom-title\",\"customTitle\":\"stuff\"}\n"
check("lastTitle", lastCustomTitle(in: tr) == "stuff")
check("noTitle", lastCustomTitle(in: "{\"a\":1}") == "")
check("labelNamed", sessionLabel(name: "stuff", project: "afisha-proto") == "stuff · afisha-proto")
check("labelUnnamed", sessionLabel(name: "", project: "afisha-proto") == "afisha-proto")
check("labelSame", sessionLabel(name: "x", project: "x") == "x")

// Session list
check("shortDuration", shortDuration(45) == "45s" && shortDuration(130) == "2m" && shortDuration(3600) == "1h" && shortDuration(3900) == "1h 5m" && shortDuration(-3) == "0s")
check("rowStates",
      rowState(state: "waiting", tool: "Bash", since: 0, updated: 0, now: 10) == .permission &&
      rowState(state: "waiting", tool: "AskUserQuestion", since: 0, updated: 0, now: 10) == .question &&
      rowState(state: "working", tool: "", since: 0, updated: 0, now: 10) == .working &&
      rowState(state: "idle", tool: "", since: 0, updated: 0, now: 10) == .idle)
check("staleWorkingGoesIdle", rowState(state: "working", tool: "Bash", since: 0, updated: 1000, now: 1000 + staleWorkingAfter) == .idle)
do {
    let procs: [Int32: String] = [20: "/Users/a/.local/share/claude/versions/2.1.345", 30: "/bin/zsh", 40: "/usr/bin/login",
                                  50: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", 60: "/opt/homebrew/bin/node",
                                  70: "/Applications/Claude.app/Contents/MacOS/Claude"]
    let look = { (p: Int32) in procs[p] }
    check("aliveFirstPid", sessionAlive(chain: [20, 30, 40, 50], process: look))
    check("aliveBehindExitedShell", sessionAlive(chain: [10, 20, 30, 50], process: look))
    check("aliveNode", sessionAlive(chain: [10, 60, 30], process: look))
    check("endedEvenThoughTerminalLives", !sessionAlive(chain: [10, 30, 40, 50], process: look))
    check("unknownChainShown", sessionAlive(chain: [], process: look))
    check("desktopAppDoesNotCount", !sessionAlive(chain: [10, 70], process: look))
    check("claudeBinary", isClaudeCLI(path: "/usr/local/bin/claude") && !isClaudeCLI(path: "/bin/zsh"))
}
check("doneGoesIdle", rowState(state: "done", tool: "", since: 1000, updated: 1000, now: 1000 + 60) == .done &&
      rowState(state: "done", tool: "", since: 1000, updated: 1000, now: 1000 + listDoneFor + 1) == .idle)
check("subtitles",
      rowSubtitle(.permission, since: 100, workStart: 0, tool: "Bash", now: 225) == "Needs your OK · 2m" &&
      rowSubtitle(.question, since: 100, workStart: 0, tool: "", now: 130) == "Has a question · 30s" &&
      rowSubtitle(.done, since: 100, workStart: 0, tool: "", now: 820) == "Done · 12m ago" &&
      rowSubtitle(.working, since: 300, workStart: 100, tool: "Bash", now: 290) == "Running a command · 3m" &&
      rowSubtitle(.idle, since: 0, workStart: 0, tool: "", now: 9) == "Idle",
      rowSubtitle(.working, since: 300, workStart: 100, tool: "Bash", now: 290))
do {
    func inp(_ id: String, _ state: String, _ since: Double, _ tool: String = "Bash", label: String = "") -> ListInput {
        ListInput(id: id, label: label.isEmpty ? id : label, state: state, since: since, workStart: since, updated: since, tool: tool)
    }
    let now = 10_000.0
    let items = [inp("idleOld", "idle", 100), inp("work", "working", 9000), inp("done", "done", 9500),
                 inp("ask", "waiting", 9900, "AskUserQuestion"), inp("okNew", "waiting", 9950), inp("okOld", "waiting", 9800),
                 inp("idleNew", "idle", 5000), inp("staleDone", "done", 200)]
    let r = sessionList(items, now: now)
    check("listOrder", r.rows.map(\.id) == ["okOld", "okNew", "ask", "done", "work", "idleNew", "staleDone", "idleOld"] && r.folded.isEmpty,
          "\(r.rows.map(\.id))")
    let many = items + [inp("w2", "working", 9990), inp("i3", "idle", 50)]
    let f = sessionList(many, now: now)
    check("listFoldsIdle", f.rows.map(\.id) == ["okOld", "okNew", "ask", "done", "w2", "work"] &&
          f.folded.map(\.id) == ["idleNew", "staleDone", "idleOld", "i3"], "\(f.rows.map(\.id)) \(f.folded.map(\.id))")
    check("listUnnamed", sessionList([inp("x", "idle", 1, label: "")].map { ListInput(id: $0.id, label: "", state: $0.state, since: 1, workStart: 0, updated: 1, tool: "") }, now: now).rows.first?.title == "Claude session")
    check("listEmpty", sessionList([], now: now).rows.isEmpty)
}

// Terminals
check("warpLink", warpFocusURL("warp://session/3f2c1a9e-7b4d-4e0a")?.absoluteString == "warp://session/3f2c1a9e-7b4d-4e0a")
check("warpPreviewLink", warpFocusURL("warppreview://session/abc") != nil)
check("warpRejects", warpFocusURL("-") == nil && warpFocusURL("") == nil && warpFocusURL("https://x/session/a") == nil &&
      warpFocusURL("warp://session/a b") == nil && warpFocusURL("warp://action/new_tab") == nil && warpFocusURL("warp://session/") == nil)

// Touch Bar messages
check("tbQuestion", touchBarMessage(kind: .question, label: "deploy · afisha-proto", note: "Which auth provider?", others: 0, duration: 0)
      == ("Question · deploy · afisha-proto", "Which auth provider?"))
check("tbPermissionOthers", touchBarMessage(kind: .permission, label: "x", note: "Claude needs your permission to use Bash: ls", others: 2, duration: 0)
      == ("Needs your OK · x +2", "Claude needs your permission to use Bash: ls"))
check("tbDone", touchBarMessage(kind: .done, label: "x", note: "Added the pricing section.", others: 0, duration: 252)
      == ("Done! · x", "Added the pricing section."))
check("tbFallbacks",
      touchBarMessage(kind: .permission, label: "x", note: "", others: 0, duration: 0).subtitle == "Claude is asking for permission" &&
      touchBarMessage(kind: .question, label: "x", note: "  ", others: 0, duration: 0).subtitle == "Claude has a question" &&
      touchBarMessage(kind: .done, label: "x", note: "", others: 0, duration: 252).subtitle == "Finished in 4m 12s")
check("tbDoneNoDuration", touchBarMessage(kind: .done, label: "x", note: "", others: 0, duration: 0).subtitle == "All finished")
check("tbNoLabel", touchBarMessage(kind: .question, label: "", note: "Q?", others: 1, duration: 0).title == "Question +1")
check("tbLabelCut", shortLabel(String(repeating: "a", count: 41)) == String(repeating: "a", count: 39) + "…" &&
      shortLabel(String(repeating: "a", count: 40)) == String(repeating: "a", count: 40))
check("tbLabelCutEmoji", shortLabel(String(repeating: "é", count: 38) + "🎉🎉🎉") == String(repeating: "é", count: 38) + "🎉…")

// Final review fixes
do {
    let c = textColumns(titleWidth: 422, available: 574)
    check("tbTitleCappedForMessage", c.title <= 574 * 0.4 + 0.01 && c.subtitle >= 574 * 0.6 - 10 - 0.01, "\(c)")
    let short = textColumns(titleWidth: 120, available: 574)
    check("tbShortTitleKeepsWidth", short.title == 120 && short.subtitle == 574 - 120 - 10, "\(short)")
    check("tbWorkingFixedColumn", textColumns(titleWidth: 60, available: 574, fixedTitle: 82) == (82, 482))
    check("tbWideTitleNeverPushesSubtitleNegative", textColumns(titleWidth: 925, available: 574).subtitle > 0)
}
do {
    func w(_ id: String, _ since: Double) -> SessionSnapshot { SessionSnapshot(id: id, state: "waiting", since: since, workStart: 0, tool: "Bash") }
    func d(_ id: String, _ since: Double) -> SessionSnapshot { SessionSnapshot(id: id, state: "done", since: since, workStart: 0, tool: "") }
    let alive: (String) -> Bool = { $0 != "dead" }
    check("tbFocusSkipsDeadSession", touchBarFocus(waiting: [w("dead", 10), w("live", 50)], done: [], alive: alive)?.id == "live")
    check("tbFocusLongestWaiting", touchBarFocus(waiting: [w("b", 30), w("a", 20), w("c", 40)], done: [], alive: alive)?.id == "a")
    check("tbFocusDoneLatest", touchBarFocus(waiting: [], done: [d("x", 5), d("y", 9)], alive: alive)?.id == "y")
    check("tbFocusWaitingBeatsDone", touchBarFocus(waiting: [w("a", 1)], done: [d("y", 9)], alive: alive)?.id == "a")
    check("tbFocusOnlyDead", touchBarFocus(waiting: [w("dead", 1)], done: [], alive: alive) == nil)
    check("tbLiveWaitingCount", liveCount(waiting: [w("dead", 1), w("a", 2), w("b", 3)], alive: alive) == 2)
}

// Panel
do {
    func p(_ id: String, _ state: String, _ since: Double, tool: String = "", updated: Double? = nil, work: Double = 0, note: String = "", name: String = "n", project: String = "p") -> PanelInput {
        PanelInput(id: id, name: name, project: project, state: state, tool: tool, since: since, workStart: work, updated: updated ?? since, note: note)
    }
    let now = 100_000.0
    let m = panelModel([
        p("ask", "waiting", now - 60, tool: "AskUserQuestion", note: "Which one?"), p("ok", "waiting", now - 300, tool: "Bash", note: "Claude needs your permission to use Bash: Deploy"),
        p("old", "done", now - 9 * 3600, note: "Shipped"), p("new", "done", now - 60, work: now - 312), p("run", "working", now - 5, tool: "Edit", work: now - 480),
        p("stale", "working", now - 9000), p("idle", "idle", now - 50),
    ], now: now, cleared: [:])
    check("panelNeedsLongestFirst", m.needs.map(\.id) == ["ok", "ask"] && m.needs.map(\.tag) == [.permission, .question], "\(m.needs)")
    check("panelDoneStaysNewestFirst", m.done.map(\.id) == ["new", "old"], "\(m.done.map(\.id))")
    check("panelRunningAndIdle", m.running.map(\.id) == ["run"] && m.idle.map(\.id) == ["idle", "stale"], "\(m)")
    check("panelDetail", m.needs[0].detail == "Bash: Deploy" && m.needs[1].detail == "Which one?" && m.done[0].detail == "Finished in 4m 12s" && m.running[0].detail == "Editing files")
    check("panelTimes", m.needs[0].time == "5m" && m.running[0].time == "8m" && m.done[1].time == "9h")
    check("panelOnlyDoneClears", m.done.allSatisfy(\.canClear) && !m.needs.contains(where: \.canClear) && !m.running.contains(where: \.canClear))
    check("panelJumpOrder", m.jumpOrder == ["ok", "ask", "new", "old", "run"])
    let c = panelModel([p("a", "done", 50), p("b", "done", 60)], now: now, cleared: ["a": 50, "b": 40])
    check("panelClearedGoesIdleNewTurnReturns", c.done.map(\.id) == ["b"] && c.idle.map(\.id) == ["a"], "\(c)")
    check("panelUnnamed", panelModel([p("a", "idle", 1, name: "", project: "")], now: now, cleared: [:]).idle[0].project == "Claude session")
    check("panelNameSameAsProject", panelModel([p("a", "idle", 1, name: "x", project: "x")], now: now, cleared: [:]).idle[0].name == "")
}
do {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cleared-\(ProcessInfo.processInfo.processIdentifier).json")
    let a = ClearedMarks(file: url)
    a.clear("x", since: 10); a.clear("y", since: 20)
    check("clearedPersists", ClearedMarks(file: url).marks == ["x": 10, "y": 20])
    a.unclear("x"); check("clearedUndo", ClearedMarks(file: url).marks == ["y": 20])
    a.clear("z", since: 5); a.keepOnly(["z"]); check("clearedPrunes", ClearedMarks(file: url).marks == ["z": 5])
    a.reset(); check("clearedReset", ClearedMarks(file: url).marks.isEmpty)
    try? "junk".write(to: url, atomically: true, encoding: .utf8)
    check("clearedSurvivesJunk", ClearedMarks(file: url).marks.isEmpty)
    try? FileManager.default.removeItem(at: url)
}
check("keepOvernightDone", keepSession(age: 16 * 3600, claudeRunning: true) && !keepSession(age: 16 * 3600, claudeRunning: false)
      && keepSession(age: 11 * 3600, claudeRunning: false) && !keepSession(age: 8 * 86400, claudeRunning: true))
check("textRuns", textRuns("DONE · 4m 12s").map(\.text) == ["DONE · ", "4m 12s"] && textRuns("v15-site").map(\.digits) == [false, true, false]
      && textRuns("cart").map(\.text) == ["cart"] && textRuns("").isEmpty, "\(textRuns("DONE · 4m 12s")) \(textRuns("v15-site"))")

// Plan limits
do {
    func f(_ five: (Double, Double)?, _ week: (Double, Double)?, at: Double) -> LimitFile {
        LimitFile(five: five.map { PlanWindow(used: $0.0, resets: $0.1) }, week: week.map { PlanWindow(used: $0.0, resets: $0.1) }, at: at)
    }
    let now = 10_000.0, r = 20_000.0
    check("limitsNone", mergeLimits([], now: now) == nil && mergeLimits([f(nil, nil, at: 5)], now: now) == nil)
    // A quiet session's old numbers lose, even though its file is newer.
    let a = mergeLimits([f((30, r), (60, 90_000), at: 9_900), f((55, r), (61, 90_000), at: 9_500)], now: now)
    check("limitsHighestInWindow", a?.five == PlanWindow(used: 55, resets: r) && a?.week?.used == 61 && a?.at == 9_500, "\(String(describing: a))")
    let b = mergeLimits([f((99, 9_000), nil, at: 8_000), f((4, r), nil, at: 9_000)], now: now)
    check("limitsNewestWindow", b?.five == PlanWindow(used: 4, resets: r) && b?.week == nil, "\(String(describing: b))")
    let c = mergeLimits([f((40, r), nil, at: 9_000), f((41, r - 30), nil, at: 9_100)], now: now)
    check("limitsResetJitterIsSameWindow", c?.five?.used == 41, "\(String(describing: c))")
    check("limitsLeft", PlanWindow(used: 32.4, resets: r).left(now: now) == 68 && PlanWindow(used: 99.7, resets: r).left(now: now) == 1
          && PlanWindow(used: 100, resets: r).left(now: now) == 0 && PlanWindow(used: 100, resets: 9_999).left(now: now) == 100)
    check("limitsAge", limitsAge(at: now - 20, now: now) == "Limits from just now" && limitsAge(at: now - 125, now: now) == "Limits from 2m ago")
    let json = #"{"session_id":"s","transcript_path":"/t.jsonl","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},"seven_day":{"used_percentage":41,"resets_at":1738857600}}}"#
    let p = parseLimits(Data(json.utf8))
    check("limitsParse", p?.five == PlanWindow(used: 23.5, resets: 1738425600) && p?.week?.used == 41 && p?.transcript == "/t.jsonl")
    check("limitsParseWithout", parseLimits(Data(#"{"session_id":"s"}"#.utf8)) == nil && parseLimits(Data("{".utf8)) == nil)
    let tail = #"""
    ut off","timestamp":"2026-12-22T10:00:00.000Z"}
    {"type":"assistant","isSidechain":false,"timestamp":"2026-12-22T11:00:00.500Z","message":{}}
    {"type":"user","timestamp":"2026-12-22T12:00:00.000Z"}
    """#
    check("limitsReplyTime", lastReplyTime(in: tail) == 1_797_937_200.5 && lastReplyTime(in: "x") == nil, "\(String(describing: lastReplyTime(in: tail)))")
}

// Stops and end-of-turn questions
check("needKinds", NeedKind(state: "done", tool: "asks") == .question && NeedKind(state: "done", tool: "") == .done
      && NeedKind(state: "failed", tool: "limit") == .limit && NeedKind(state: "failed", tool: "server_error") == .stopped
      && NeedKind(state: "waiting", tool: "Bash") == .permission && NeedKind(state: "waiting", tool: "AskUserQuestion") == .question)
do {
    let t = NeedTracker(); _ = t.update([snap("a", "working", 1), snap("b", "working", 1), snap("c", "working", 1)])
    let r = t.update([snap("a", "failed", 100, "server_error", work: 95), snap("b", "done", 100, "asks", work: 95), snap("c", "done", 100, "asks", work: 50)])
    check("trackerStopsAlwaysShortQuestionsQuiet", r.new.map(\.sessionId) == ["a", "c"] && r.new.map(\.kind) == [.stopped, .question], "\(r.new)")
}
do {
    let now = 100_000.0
    func p(_ id: String, _ state: String, _ since: Double, _ tool: String, _ note: String = "") -> PanelInput {
        PanelInput(id: id, name: id, project: "p", state: state, tool: tool, since: since, workStart: 0, updated: since, note: note)
    }
    let items = [p("lim", "failed", now - 60, "limit", "You hit your limit"), p("err", "failed", now - 90, "server_error", ""), p("ask", "done", now - 30, "asks", "Deploy?"),
                 p("wait", "waiting", now - 10, "AskUserQuestion", "Which?")]
    let used = PlanLimits(five: PlanWindow(used: 100, resets: now + 3600), week: PlanWindow(used: 10, resets: now + 400_000), at: now)
    let m = panelModel(items, now: now, cleared: [:], limits: used)
    check("panelStops", m.needs.map(\.tag) == [.stopped, .limit, .question, .question] && m.needs.map(\.canClear) == [true, true, true, false], "\(m.needs)")
    check("panelLimitDetail", m.needs[1].detail == "You hit your limit · resets \(resetTime(now + 3600, now: now))" && m.needs[0].detail == "Claude stopped on an error", "\(m.needs)")
    check("panelLimitDetailKeepsOwnReset", panelModel([p("l", "failed", 1, "limit", "Limit reached · resets 5pm")], now: now, cleared: [:], limits: used).needs[0].detail == "Limit reached · resets 5pm")
    let c = panelModel(items, now: now, cleared: ["lim": now - 60, "ask": now - 30, "err": now - 90, "wait": now - 10])
    check("panelStopsClear", c.needs.map(\.id) == ["wait"] && c.idle.count == 3, "\(c)")
}
check("listStopped", rowState(state: "failed", tool: "limit", since: 0, updated: 0, now: 10) == .stopped)

// From the review before merging
check("needsUser", needsUser(state: "waiting", tool: "", since: 1, cleared: 1) && needsUser(state: "failed", tool: "x", since: 1, cleared: nil)
      && !needsUser(state: "failed", tool: "x", since: 1, cleared: 1) && needsUser(state: "done", tool: "asks", since: 2, cleared: 1)
      && !needsUser(state: "done", tool: "", since: 1, cleared: nil) && !needsUser(state: "working", tool: "", since: 1, cleared: nil))
check("claudeInDesktopApp", isClaudeCLI(path: "/Users/u/Library/Application Support/Claude/claude-code/2.1.355/ab12/claude.app/Contents/MacOS/claude")
      && !isClaudeCLI(path: "/Applications/Claude.app/Contents/MacOS/Claude"))
do {
    // Another account's window may reset later: the latest reply says which account is in use.
    func w(_ used: Double, _ resets: Double, at: Double) -> LimitFile { LimitFile(five: nil, week: PlanWindow(used: used, resets: resets), at: at) }
    check("limitsAfterAccountSwitch", mergeLimits([w(95, 90_000, at: 9_000), w(5, 70_000, at: 9_900)], now: 10_000)?.week?.used == 5)
}

exit(failures == 0 ? 0 : 1)
