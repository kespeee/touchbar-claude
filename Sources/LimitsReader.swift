import Foundation

/// Reads the plan limits the status line script saved, one file per session in ~/.claude/claudebar/status.
/// A file is only read again once it has changed.
final class LimitsReader {
    static let keepFor: Double = 7 * 86400   // by then the weekly window is over too
    private let dir: URL
    private var cache: [String: (saved: Double, file: LimitFile?)] = [:]

    init(dir: URL) { self.dir = dir }

    func read(now: Double = Date().timeIntervalSince1970) -> PlanLimits? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") }
        cache = cache.filter { names.contains($0.key) }
        for name in names {
            let url = dir.appendingPathComponent(name)
            guard let saved = Self.modified(url), cache[name]?.saved != saved else { continue }
            var file = (try? Data(contentsOf: url)).flatMap(parseLimits)
            // The file is also saved without a new reply, so the numbers are as old as Claude's last one.
            if let f = file { file?.at = min(saved, Self.lastReply(f.transcript) ?? saved) }
            cache[name] = (saved, file)
        }
        return mergeLimits(cache.values.compactMap(\.file), now: now)
    }

    /// Deletes files no session has saved to for a week; nothing else ever removes them.
    func cleanUp(now: Double = Date().timeIntervalSince1970) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".json") {
            let url = dir.appendingPathComponent(name)
            if let saved = Self.modified(url), now - saved > Self.keepFor { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func modified(_ url: URL) -> Double? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970
    }

    private static func lastReply(_ transcript: String) -> Double? {
        guard !transcript.isEmpty, let h = FileHandle(forReadingAtPath: transcript) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        return (try? h.readToEnd()).flatMap { lastReplyTime(in: String(decoding: $0, as: UTF8.self)) }
    }
}
