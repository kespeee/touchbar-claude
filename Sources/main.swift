import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = staleWorkingAfter

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    private var preview: (mood: Mood, until: Double)?
    var onMoodChange: ((Mood) -> Void)?
    /// Called each time the session files were actually re-read (every ~0.4 s).
    var onPoll: (() -> Void)?

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions()
        refreshMessage()
        onPoll?()
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
    }

    func startPreview(_ m: Mood) {
        preview = (m, CACurrentMediaTime() + (m == .done ? 20 : 12))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            let age = now - up
            if !keepSession(age: age, claudeRunning: age > 12 * 3600 && claudeRuns(sessionId: f)) {
                removeSessionFiles(root: dir.deletingLastPathComponent(), id: f)
                continue
            }
            var state = parts[0]
            // Esc on a question, or a denied prompt, sends no hook event: look for it in the transcript.
            if state == "waiting", let tail = transcriptTail(sessionId: f), waitCancelled(transcriptTail: tail, since: since) {
                state = "idle"
            }
            out.append(Session(id: f, state: state, since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return out
    }

    /// The last `bytes` of a session's transcript (its path is line 1 of the session's meta file).
    private static func transcriptTail(sessionId sid: String, bytes: UInt64 = 65_536) -> String? {
        let meta = dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        guard let path = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n").first,
              !path.isEmpty, let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > bytes ? size - bytes : 0)
        guard let data = try? h.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    /// While sessions need you it's the longest-waiting one, so the Touch Bar message, a tap and the
    /// details all agree; for Done, the one that finished last.
    var focusSession: Session? {
        switch mood {
        case .waiting:
            if let m = message, m.kind != .done, let s = waiting.first(where: { $0.id == m.id }) { return s }
            if let s = Self.longestWaiting(waiting) { return s }
        case .done:
            if let m = message, m.kind == .done, let s = done.first(where: { $0.id == m.id }) { return s }
            if let s = done.max(by: { $0.since < $1.since }) { return s }
        case .working: if let s = working.max(by: { $0.updated < $1.updated }) { return s }
        case .idle: break
        }
        return sessions.max { $0.updated < $1.updated }
    }

    static func longestWaiting(_ w: [Session]) -> Session? { w.min { ($0.since, $0.id) < ($1.since, $1.id) } }

    /// The Touch Bar message's session with its label and note, worked out on each poll so `scene()`
    /// (30 fps) never reads files. The label means reading up to 1 MB of transcript, so it's only
    /// read again when the session, its wait or its kind changes; the note can arrive late, so it's re-read.
    /// `others`: other live sessions waiting too. Picked here, on the poll, because checking that a
    /// session's Claude still runs reads files; `focusSession` then follows the cached id.
    private var message: (id: String, since: Double, kind: NeedKind, label: String, note: String, others: Int)?

    private func refreshMessage() {
        let snap = { (s: Session) in SessionSnapshot(id: s.id, state: s.state, since: s.since, workStart: s.workStart, tool: s.tool) }
        let w = waiting.map(snap)
        let alive = { [unowned self] (id: String) in self.isAlive(sessionId: id) }
        guard let f = touchBarFocus(waiting: w, done: done.map(snap), alive: alive),
              let s = sessions.first(where: { $0.id == f.id }) else { message = nil; return }
        let kind: NeedKind = s.state == "done" ? .done : NeedKind(tool: s.tool)
        let label: String
        if let m = message, m.id == s.id, m.since == s.since, m.kind == kind {
            label = m.label
        } else {
            label = sessionLabel(name: sessionName(sessionId: s.id), project: project(sessionId: s.id))
        }
        let others = kind == .done ? 0 : max(0, liveCount(waiting: w, alive: alive) - 1)
        message = (s.id, s.since, kind, label, note(sessionId: s.id), others)
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            }
        }
        var l: Limits?
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() { activate(sessionId: focusSession?.id) }

    /// Brings the app running this session to the front; without session info, the Claude desktop app.
    func activate(sessionId: String?) {
        var target = sessionId.flatMap { hostApp(sessionId: $0) }
        if target == nil {   // no session info: fall back to the Claude desktop app if it's open
            target = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first
        }
        target?.activate(options: [.activateAllWindows])
        debugLog("activate session=\(sessionId?.prefix(8) ?? "nil") target=\(target?.bundleIdentifier ?? "nil") tty=\(sessionId.flatMap { tty(sessionId: $0) } ?? "nil")")
        // Terminal, iTerm2, Ghostty, Warp: also pick the right tab.
        if let sid = sessionId, let id = target?.bundleIdentifier {
            let tab = TabRef(tty: tty(sessionId: sid), warpURL: warpURL(sessionId: sid))
            let ok = TerminalTabs.select(tab, bundleId: id)
            debugLog("select tab \(tab.tty ?? "-") warp=\(tab.warpURL != nil) in \(id) -> \(ok)")
        }
    }

    /// The terminal device the hook recorded for this session, or nil.
    func tty(sessionId sid: String) -> String? {
        let lines = metaLines(sid)
        return lines.count > 6 && lines[6].hasPrefix("/dev/") ? lines[6] : nil
    }

    /// Warp's link to this session's tab, if it runs in Warp.
    func warpURL(sessionId sid: String) -> URL? {
        let lines = metaLines(sid)
        return lines.count > 7 ? warpFocusURL(lines[7]) : nil
    }

    private var names: [String: String] = [:]   // last /rename name seen, by session id

    /// The session's name from `/rename`, or "". Reads only the transcript's last 1 MB (transcripts run to
    /// hundreds of MB; Claude Code repeats the name often enough to find it there), else the last name seen.
    func sessionName(sessionId sid: String) -> String {
        if let tail = Self.transcriptTail(sessionId: sid, bytes: 1 << 20) {
            let found = lastCustomTitle(in: tail)
            if !found.isEmpty { names[sid] = found }
        }
        return names[sid] ?? ""
    }

    private func metaLines(_ sid: String) -> [String] { Self.metaLines(sid) }
    private static func metaLines(_ sid: String) -> [String] {
        let meta = dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        return (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n") ?? []
    }

    /// The GUI app hosting this session (Terminal, iTerm, VS Code, Claude...), if it can be found.
    func hostApp(sessionId sid: String) -> NSRunningApplication? {
        let lines = metaLines(sid)
        // Walk up from the first ancestor still alive to the GUI app that owns it.
        let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
        if let live = pids.first(where: { kill($0, 0) == 0 }), let app = Self.guiApp(above: live) { return app }
        if lines.count > 2, !lines[2].isEmpty {
            return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
        }
        return nil
    }

    /// False once the session's Claude process (the first pid the hook recorded) is gone; true if unknown.
    /// Claude Code doesn't always remove its session file, so ended sessions would otherwise linger.
    func isAlive(sessionId sid: String) -> Bool {
        sessionAlive(chain: Self.pids(sid), process: Self.processPath)
    }

    /// Stricter than isAlive: a Claude process of this session is certainly still there.
    private static func claudeRuns(sessionId sid: String) -> Bool {
        pids(sid).contains { processPath($0).map(isClaudeCLI) ?? false }
    }

    private static func pids(_ sid: String) -> [pid_t] {
        let lines = metaLines(sid)
        return (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
    }

    /// The executable of a running process ("" if it can't be read), or nil if there's no such process.
    private static func processPath(_ pid: pid_t) -> String? {
        guard kill(pid, 0) == 0 || errno == EPERM else { return nil }
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    /// Project name the hook recorded for this session, or "" if unknown.
    func project(sessionId sid: String) -> String {
        let lines = metaLines(sid)
        return lines.count > 5 ? lines[4] : ""
    }

    /// The bubble's second line (permission message or question), or "" if none was recorded.
    func note(sessionId sid: String) -> String {
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("notes/\(sid)")
        return ((try? String(contentsOf: url, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    func scene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        switch mood {
        case .idle:
            return Scene(mood: .idle, t: t, title: "Ready", subtitle: "Waiting for your prompt")
        case .waiting:
            if !isPreview, let m = message, m.kind != .done, m.id == focusSession?.id {
                let (title, sub) = touchBarMessage(kind: m.kind, label: m.label, note: m.note, others: m.others, duration: 0)
                return Scene(mood: .waiting, t: t, title: title, subtitle: sub)
            }
            let n = waiting.count
            let sub: String
            if !isPreview, waiting.allSatisfy({ $0.tool == "AskUserQuestion" }) {
                sub = n > 1 ? "\(n) sessions have questions" : "Claude has a question"
            } else {
                sub = n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission"
            }
            return Scene(mood: .waiting, t: t, title: "Needs you", subtitle: sub)
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            let w = working.sorted { $0.updated > $1.updated }
            var sub: String
            if let s = w.first, !isPreview {
                sub = "\(Self.label(for: s.tool)) · \(Self.duration(now - s.workStart))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
            } else {
                sub = "Editing files · \(Self.duration(t))"
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            return Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
        case .done:
            if !isPreview, let m = message, m.kind == .done, let s = focusSession, m.id == s.id {
                let (title, sub) = touchBarMessage(kind: .done, label: m.label, note: m.note, others: 0,
                                                   duration: s.workStart > 0 && s.since > s.workStart ? s.since - s.workStart : 0)
                return Scene(mood: .done, t: t, title: title, subtitle: sub)
            }
            var sub = "All finished"
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    static func label(for tool: String) -> String { activityLabel(tool: tool) }

    static func duration(_ s: Double) -> String { formatDuration(s) }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Views

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    static let fullWidth: CGFloat = 660
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    @objc private func tapped() {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onLongPress?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else {
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: compact)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    var bar: NSTouchBar!
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!
    var timer: Timer?
    let tracker = NeedTracker()
    var bubbles: BubbleController!
    /// The panel under the mascot (PanelController); nil before macOS 14, where a plain menu lists the sessions.
    private var panel: AnyObject?
    private let store = PanelStore()
    private let cleared = ClearedMarks(file: StatusModel.dir.deletingLastPathComponent().appendingPathComponent("cleared.json"))
    private let settings = NSMenu()
    private let limits = LimitsReader(dir: StatusModel.dir.deletingLastPathComponent().appendingPathComponent("status"))

    /// Pop a speech bubble under the menu bar mascot when a session asks a question or needs permission.
    var showBubbles: Bool {
        get { UserDefaults.standard.object(forKey: "showBubbles") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showBubbles") }
    }

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the app running Claude. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }

        bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [mainId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        PixelFont.register()
        setupMenuBar()
        bubbles = BubbleController(statusItem: statusItem)
        if #available(macOS 14.0, *) { setupPanel() }
        model.onPoll = { [weak self] in
            self?.checkNeeds()
            self?.updateCount()
        }

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
        }
        model.tick()
        showBar()

        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private var lastIconDraw = 0.0
    /// When the mascot last started its "I'm talking" hop (a bubble just appeared).
    private var hopStart: Double?

    private func frame() {
        model.tick()
        checkScreenshot()
        fullView.needsDisplay = true
        trayView.needsDisplay = true
        // The menu bar mascot animates too, at a gentler ~12 fps to keep the cost down.
        let now = CACurrentMediaTime()
        // While hopping, redraw at the full 30 fps so the steps read as deliberate, not as dropped frames.
        let hopT = hopStart.map { now - $0 }
        if let t = hopT, t > 0.7 { hopStart = nil }
        if hopStart != nil || now - lastIconDraw >= 1.0 / 12 {
            lastIconDraw = now
            statusItem.button?.image = Self.menuIcon(model.scene(), hop: Self.hopOffset(hopT ?? 1))
        }
    }

    @objc func showBar() { PrivateTouchBar.present(bar, trayId: trayId) }
    @objc func hideBar() { PrivateTouchBar.minimize(bar) }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == mainId else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = fullView
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuIcon(model.scene())
        let menu = settings
        menu.delegate = self
        // The session rows go right under this header; menuWillOpen fills them in.
        // From macOS 14 the panel lists them, and this menu is its Settings.
        let usesPanel: Bool
        if #available(macOS 14.0, *) { usesPanel = true } else { usesPanel = false }
        if !usesPanel {
            menu.addItem(withTitle: "Sessions", action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(.separator())
        }
        let bubbleItem = menu.addItem(withTitle: "Show bubbles", action: #selector(toggleBubbles(_:)), keyEquivalent: "")
        bubbleItem.target = self
        bubbleItem.state = showBubbles ? .on : .off

        // Touch Bar settings live in a submenu: Macs without a Touch Bar have no use for them.
        let tb = NSMenu()
        tb.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        tb.addItem(withTitle: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        tb.addItem(keepItem)
        let auto = tb.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        tb.addItem(.separator())
        let previewMenu = NSMenu()
        for (title, m) in [("Idle", Mood.idle), ("Building", .working), ("Needs you", .waiting), ("Done + flag", .done)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
        }
        tb.setSubmenu(previewMenu, for: tb.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: ""))
        menu.setSubmenu(tb, for: menu.addItem(withTitle: "Touch Bar", action: nil, keyEquivalent: ""))
        if usesPanel {
            menu.addItem(withTitle: "Show done sessions again", action: #selector(showDoneAgain), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        if !usesPanel { statusItem.menu = menu }
    }

    // MARK: Panel

    @available(macOS 14.0, *)
    private func setupPanel() {
        let p = PanelController(store: store) { [weak self] in self?.bubbles.anchor(clicked: true) ?? (0, nil, 0, 0) }
        p.onRefresh = { [weak self] in self?.refreshPanel() }
        store.onOpen = { [weak self, weak p] id in
            p?.close()
            self?.model.activate(sessionId: id)
        }
        store.onClear = { [weak self] row in
            guard let self else { return }
            self.cleared.clear(row.id, since: row.since)
            self.store.undo = row
            self.refreshPanel()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                if self?.store.undo == row { self?.store.undo = nil }
            }
        }
        store.onUndo = { [weak self] in
            guard let self, let row = self.store.undo else { return }
            self.cleared.unclear(row.id)
            self.store.undo = nil
            self.refreshPanel()
        }
        store.onDismiss = { [weak p] in p?.close() }
        store.onSettings = { [weak self] in
            self?.settings.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        panel = p
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])   // opens on press, like a menu
    }

    @objc private func togglePanel() {
        guard #available(macOS 14.0, *), let p = panel as? PanelController else { return }
        if p.isOpen { p.close(); return }
        model.tick()
        cleared.keepOnly(Set(model.sessions.map(\.id)))
        limits.cleanUp()
        panelNames = [:]   // names come from the transcript tail: read once per opening
        store.undo = nil
        refreshPanel()
        bubbles.dismissAll()
        p.open()
    }

    private var panelOpen: Bool {
        if #available(macOS 14.0, *) { return (panel as? PanelController)?.isOpen ?? false }
        return false
    }

    @objc private func showDoneAgain() {
        cleared.reset()
        store.undo = nil
        refreshPanel()
    }

    private var panelNames: [String: String] = [:]

    private func refreshPanel() {
        let inputs = model.sessions.filter { model.isAlive(sessionId: $0.id) }.map { s -> PanelInput in
            if panelNames[s.id] == nil { panelNames[s.id] = model.sessionName(sessionId: s.id) }
            return Self.input(s, name: panelNames[s.id] ?? "", project: model.project(sessionId: s.id), note: model.note(sessionId: s.id))
        }
        let now = Date().timeIntervalSince1970
        let plan = limits.read(now: now)
        let new = panelModel(inputs, now: now, cleared: cleared.marks, limits: plan)
        if new != store.model { store.model = new }
        store.now = now
        if plan != store.limits { store.limits = plan }
        updateCount()
    }

    private static func input(_ s: StatusModel.Session, name: String = "", project: String = "", note: String = "") -> PanelInput {
        PanelInput(id: s.id, name: name, project: project, state: s.state, tool: s.tool,
                   since: s.since, workStart: s.workStart, updated: s.updated, note: note)
    }

    /// How many sessions need you, beside the mascot; nothing when none do.
    private func updateCount() {
        guard panel != nil, let button = statusItem.button else { return }
        // The same rules as the panel. This runs on every poll, so names and notes aren't read.
        let n = panelModel(model.sessions.map { Self.input($0) }, now: Date().timeIntervalSince1970, cleared: cleared.marks)
            .needs.filter { model.isAlive(sessionId: $0.id) }.count
        let title = n > 0 ? "\(n)" : ""
        guard button.title != title else { return }
        button.imagePosition = n > 0 ? .imageLeft : .imageOnly
        button.title = title
        button.setAccessibilityLabel(n > 0 ? "Touchbar Claude, \(n) need you" : "Touchbar Claude")
    }

    // MARK: Session list

    private var listItems: [NSMenuItem] = []           // rows, the idle fold and the empty line now in the menu
    private var rowItems: [String: NSMenuItem] = [:]   // by session id, for the live refresh
    private var listLabels: [String: String] = [:]     // names read when the menu opened
    private var listTimer: Timer?

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        model.tick()
        // Names come from the transcript tail: read once per opening, not every refresh.
        listLabels = Dictionary(uniqueKeysWithValues: model.sessions.map {
            ($0.id, sessionLabel(name: model.sessionName(sessionId: $0.id), project: model.project(sessionId: $0.id)))
        })
        buildList(in: menu)
        // Times tick while the menu is open. The order stays put, so rows don't move under the pointer.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshList() }
        RunLoop.main.add(t, forMode: .eventTracking)
        listTimer = t
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        listTimer?.invalidate()
        listTimer = nil
    }

    private func listNow() -> (rows: [ListRow], folded: [ListRow]) {
        let inputs = model.sessions.filter { model.isAlive(sessionId: $0.id) }.map {
            ListInput(id: $0.id, label: listLabels[$0.id] ?? "", state: $0.state, since: $0.since, workStart: $0.workStart,
                      updated: $0.updated, tool: $0.tool)
        }
        return sessionList(inputs, now: Date().timeIntervalSince1970)
    }

    private func buildList(in menu: NSMenu) {
        listItems.forEach { menu.removeItem($0) }
        listItems = []
        rowItems = [:]
        let (rows, folded) = listNow()
        var items: [NSMenuItem] = []
        for (i, r) in rows.enumerated() {
            items.append(rowItem(r, key: i < 9 ? "\(i + 1)" : ""))
        }
        if !folded.isEmpty {
            let sub = NSMenu()
            folded.forEach { sub.addItem(rowItem($0, key: "")) }
            let fold = NSMenuItem(title: "\(folded.count) idle sessions", action: nil, keyEquivalent: "")
            fold.image = Self.dot(.idle)
            fold.submenu = sub
            items.append(fold)
        }
        if rows.isEmpty && folded.isEmpty {
            let empty = NSMenuItem(title: "No Claude sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            items.append(empty)
        }
        for (i, it) in items.enumerated() { menu.insertItem(it, at: 1 + i) }   // after the header
        listItems = items
    }

    private func rowItem(_ r: ListRow, key: String) -> NSMenuItem {
        let it = NSMenuItem(title: r.title, action: #selector(jumpToSession(_:)), keyEquivalent: key)
        it.target = self
        it.representedObject = r.id
        apply(r, to: it)
        rowItems[r.id] = it
        return it
    }

    private func apply(_ r: ListRow, to it: NSMenuItem) {
        it.image = Self.dot(r.state)
        if #available(macOS 14.4, *) {
            it.title = r.title
            it.subtitle = r.subtitle
        } else {
            it.title = "\(r.title) — \(r.subtitle)"
        }
    }

    private func refreshList() {
        model.tick()
        let (rows, folded) = listNow()
        for r in rows + folded { if let it = rowItems[r.id] { apply(r, to: it) } }
    }

    @objc private func jumpToSession(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        model.activate(sessionId: id)
    }

    /// The row's dot, in the bubbles' colours: amber needs your OK, blue a question, green done.
    private static var dots: [RowState: NSImage] = [:]
    static func dot(_ s: RowState) -> NSImage {
        if let d = dots[s] { return d }
        let img = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in
            let p = NSBezierPath(ovalIn: r.insetBy(dx: 1.5, dy: 1.5))
            switch s {
            case .permission: accent(.permission).tag.setFill(); p.fill()
            case .question: accent(.question).tag.setFill(); p.fill()
            case .stopped: accent(.stopped).tag.setFill(); p.fill()
            case .done: accent(.done).tag.setFill(); p.fill()
            case .working: NSColor.secondaryLabelColor.setFill(); p.fill()
            case .idle: NSColor.tertiaryLabelColor.setStroke(); p.lineWidth = 1.2; p.stroke()
            }
            return true
        }
        dots[s] = img
        return img
    }

    @objc private func toggleBubbles(_ sender: NSMenuItem) {
        showBubbles.toggle()
        sender.state = showBubbles ? .on : .off
    }

    /// Bubbles for sessions that just started waiting on the user or finished a long turn;
    /// early fade for ones that moved on.
    private func checkNeeds() {
        let snaps = model.sessions.map { SessionSnapshot(id: $0.id, state: $0.state, since: $0.since, workStart: $0.workStart, tool: $0.tool) }
        let (new, cleared) = tracker.update(snaps)
        cleared.forEach { bubbles?.dismiss(sessionId: $0) }
        guard showBubbles, !panelOpen, let bubbles else { return }   // the panel already shows it, in the same spot
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for e in new {
            // Already looking at that very session (its app is in front and, in a terminal, its tab): stay quiet.
            let id = e.sessionId
            if let host = model.hostApp(sessionId: id) {
                let isFront = host.processIdentifier == front
                let frontTTY = isFront ? host.bundleIdentifier.flatMap { TerminalTabs.frontTTY(bundleId: $0) } : nil
                let sessionTTY = model.tty(sessionId: id)
                let looking = isLookingAtSession(hostIsFront: isFront, sessionTTY: sessionTTY, frontTTY: frontTTY)
                debugLog("event \(e.kind) \(id.prefix(8)) hostFront=\(isFront) sessionTTY=\(sessionTTY ?? "nil") frontTTY=\(frontTTY ?? "nil") quiet=\(looking)")
                if looking { continue }
            } else { debugLog("event \(e.kind) \(id.prefix(8)) no host app found") }
            let label = sessionLabel(name: model.sessionName(sessionId: id), project: model.project(sessionId: id))
            bubbles.show(sessionId: id, kind: e.kind,
                         copy: bubbleCopy(kind: e.kind, project: label, duration: e.duration),
                         detail: bubbleDetail(kind: e.kind, note: model.note(sessionId: id)),
                         onClick: { [weak self] in self?.model.activate(sessionId: id) })
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { hopStart = CACurrentMediaTime() }
        }
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Mood(rawValue: raw) else { return }
        showBar()
        model.startPreview(m)
    }

    /// Two stepped bounces over 0.7 s (8 steps), in points upward.
    static func hopOffset(_ t: Double) -> CGFloat {
        guard t >= 0, t < 0.7 else { return 0 }
        let step = Int(t / (0.7 / 8))
        return [0, 2, 3, 2, 0, 1.5, 1, 0][min(step, 7)]
    }

    private static func menuIcon(_ scene: Scene, hop: CGFloat = 0) -> NSImage {
        // 22 pt tall with the mascot in the lower 18 pt, so a hop has room to rise.
        let img = NSImage(size: NSSize(width: 26, height: 22), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: NSRect(x: 0, y: 4 - hop, width: r.width, height: 18), scene: scene, compact: true)
            return true
        }
        return img
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

