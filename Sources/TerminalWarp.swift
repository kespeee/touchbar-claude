import Cocoa

/// Warp has no AppleScript. Each of its shells has a warp://session/<id> link (WARP_FOCUS_URL, which
/// the hook records) that brings that tab forward. Warp can't say which tab is in front, so while
/// Warp is the front app its sessions count as looked at (no bubble).
struct Warp: TerminalAdapter {
    let bundleIds: Set<String> = ["dev.warp.Warp-Stable", "dev.warp.Warp-Preview", "dev.warp.Warp"]

    func frontTTY() -> String? { nil }

    func select(_ tab: TabRef) -> Bool {
        guard let url = tab.warpURL else { return false }
        return NSWorkspace.shared.open(url)
    }
}
