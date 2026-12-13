/// Ghostty 1.4+: every terminal (tab or split) has a tty. Raises its window, selects its tab and
/// focuses it. Older Ghostty has no tty in its AppleScript; the script fails and the app is just brought forward.
struct Ghostty: TerminalAdapter {
    let bundleIds: Set<String> = ["com.mitchellh.ghostty"]

    func frontTTY() -> String? {
        TerminalTabs.run("tell application id \"com.mitchellh.ghostty\" to return tty of focused terminal of selected tab of front window")
    }

    func select(_ tab: TabRef) -> Bool {
        guard let tty = TerminalTabs.valid(tab.tty) else { return false }
        return TerminalTabs.run("""
        tell application id "com.mitchellh.ghostty"
          repeat with w in windows
            repeat with tb in tabs of w
              repeat with t in terminals of tb
                set found to false
                try
                  set found to (tty of t is "\(tty)")
                end try
                if found then
                  activate window w
                  select tab tb
                  focus t
                  activate
                  return "ok"
                end if
              end repeat
            end repeat
          end repeat
          return "no"
        end tell
        """) == "ok"
    }
}
