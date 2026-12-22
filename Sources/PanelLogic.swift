import Foundation

// What the menu bar panel shows, and in which order. Foundation only, so it's testable without Cocoa
// (tests/run_logic_tests.sh).

/// What a row is about; the first two and `done` share the bubbles' tags and colours.
enum PanelTag: Equatable {
    case permission, question, done, running, idle
}

/// One session as the panel needs it.
struct PanelInput {
    let id: String
    let name: String      // from /rename, or ""
    let project: String
    let state: String     // as in the session file: working, waiting, done, idle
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
    /// "Got it" can put it away: a finished turn, which nothing else would clear.
    var canClear: Bool { tag == .done }
}

struct PanelModel: Equatable {
    var needs: [PanelRow] = [], done: [PanelRow] = [], running: [PanelRow] = [], idle: [PanelRow] = []
    /// The rows keys 1–9 jump to, top to bottom.
    var jumpOrder: [String] { (needs + done + running).map(\.id) }
}

/// Groups the sessions: requests longest-waiting first, everything else newest first.
/// `cleared`: sessions marked "Got it", with the `since` of the turn that was cleared. A newer turn shows again.
func panelModel(_ items: [PanelInput], now: Double, cleared: [String: Double]) -> PanelModel {
    var m = PanelModel()
    for i in items.sorted(by: { ($0.since, $0.id) < ($1.since, $1.id) }) {
        let tag: PanelTag
        switch i.state {
        case "waiting": tag = NeedKind(tool: i.tool) == .question ? .question : .permission
        case "working": tag = now - i.updated < staleWorkingAfter ? .running : .idle
        case "done": tag = cleared[i.id] == i.since ? .idle : .done
        default: tag = .idle
        }
        let started = tag == .running && i.workStart > 0 ? i.workStart : i.since
        let row = PanelRow(id: i.id, tag: tag, name: i.name == i.project ? "" : i.name,
                           project: i.project.isEmpty && i.name.isEmpty ? "Claude session" : i.project,
                           detail: panelDetail(tag, i), time: started > 0 ? shortDuration(now - started) : "", since: i.since)
        switch tag {
        case .permission, .question: m.needs.append(row)
        case .done: m.done.insert(row, at: 0)
        case .running: m.running.insert(row, at: 0)
        case .idle: m.idle.insert(row, at: 0)
        }
    }
    return m
}

private func panelDetail(_ tag: PanelTag, _ i: PanelInput) -> String {
    let note = i.note.trimmingCharacters(in: .whitespacesAndNewlines)
    switch tag {
    case .permission:
        // The tag already says it needs your OK: keep what for ("Bash: Deploy the site").
        let prefix = "Claude needs your permission to use "
        if note.isEmpty { return "Claude is asking for permission" }
        return note.hasPrefix(prefix) ? String(note.dropFirst(prefix.count)) : note
    case .question: return note.isEmpty ? "Claude has a question" : note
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
