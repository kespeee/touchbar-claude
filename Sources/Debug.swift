import Foundation

/// Appends a line to ~/.claude/claudebar/debug.log, only if a file named `debug` exists next to it (touch it to turn on).
func debugLog(_ line: String) {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar")
    guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("debug").path) else { return }
    let url = dir.appendingPathComponent("debug.log")
    let text = "\(Date()) \(line)\n"
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
    else { try? text.write(to: url, atomically: true, encoding: .utf8) }
}
