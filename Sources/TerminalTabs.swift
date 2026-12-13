import Cocoa

/// What the hook recorded about a session's tab (meta lines 7 and 8): its terminal device, and in Warp
/// a link to it. Each terminal uses whichever it can.
struct TabRef {
    var tty: String?
    var warpURL: URL?
    var isEmpty: Bool { tty == nil && warpURL == nil }
}

/// One terminal app whose tabs Touchbar Claude can find. Each lives in its own Terminal*.swift file;
/// to support another terminal, add a file and list it in `TerminalTabs.adapters`.
protocol TerminalAdapter {
    var bundleIds: Set<String> { get }
    /// The tty of the tab you're looking at in the front window, or nil if this terminal can't tell.
    func frontTTY() -> String?
    /// Brings the session's tab forward and raises its window. False if it wasn't found.
    func select(_ tab: TabRef) -> Bool
}

/// Knows which tab of a terminal is in front and can bring a given tab forward.
/// AppleScript terminals need the Automation permission (macOS asks the first time).
enum TerminalTabs {
    static let adapters: [TerminalAdapter] = [AppleTerminal(), ITerm2(), Ghostty(), Warp()]

    private static func adapter(_ bundleId: String) -> TerminalAdapter? {
        adapters.first { $0.bundleIds.contains(bundleId) }
    }

    static func frontTTY(bundleId: String) -> String? { adapter(bundleId)?.frontTTY() }

    @discardableResult
    static func select(_ tab: TabRef, bundleId: String) -> Bool {
        guard !tab.isEmpty else { return false }
        return adapter(bundleId)?.select(tab) ?? false
    }

    /// Runs on the main thread (NSAppleScript isn't thread-safe), so each script gets 2 seconds at most:
    /// a busy terminal mustn't freeze the menu bar for AppleScript's default 2 minutes.
    static func run(_ source: String) -> String? {
        var err: NSDictionary?
        let out = NSAppleScript(source: "with timeout of 2 seconds\n\(source)\nend timeout")?.executeAndReturnError(&err)
        if let err { debugLog("AppleScript error: \(err)") }
        return err == nil ? out?.stringValue : nil
    }

    /// Only a plain /dev/ttysNNN goes into a script.
    static func valid(_ tty: String?) -> String? {
        guard let tty, tty.hasPrefix("/dev/tty"), tty.dropFirst(5).allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return tty
    }
}
