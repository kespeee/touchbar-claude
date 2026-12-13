/// macOS Terminal: tabs have a tty.
struct AppleTerminal: TerminalAdapter {
    let bundleIds: Set<String> = ["com.apple.Terminal"]

    func frontTTY() -> String? {
        TerminalTabs.run("tell application id \"com.apple.Terminal\" to return tty of selected tab of front window")
    }

    func select(_ tab: TabRef) -> Bool {
        guard let tty = TerminalTabs.valid(tab.tty) else { return false }
        return TerminalTabs.run("""
        tell application id "com.apple.Terminal"
          repeat with w in windows
            try
              repeat with t in tabs of w
                if tty of t is "\(tty)" then
                  if miniaturized of w then set miniaturized of w to false
                  set selected tab of w to t
                  set index of w to 1
                  activate
                  return "ok"
                end if
              end repeat
            end try
          end repeat
          return "no"
        end tell
        """) == "ok"
    }
}
