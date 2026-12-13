/// Ghostty 1.4+: every terminal (tab or split) has a tty, and `focus` brings it forward.
/// Older Ghostty has no tty in its AppleScript; the script fails and the app is just brought forward.
struct Ghostty: TerminalAdapter {
    let bundleIds: Set<String> = ["com.mitchellh.ghostty"]

    func frontTTY() -> String? {
        TerminalTabs.run("tell application id \"com.mitchellh.ghostty\" to return tty of focused terminal of selected tab of front window")
    }

    func select(_ tab: TabRef) -> Bool {
        guard let tty = TerminalTabs.valid(tab.tty) else { return false }
        return TerminalTabs.run("""
        tell application id "com.mitchellh.ghostty"
          repeat with t in terminals
            if tty of t is "\(tty)" then
              focus t
              activate
              return "ok"
            end if
          end repeat
          return "no"
        end tell
        """) == "ok"
    }
}
