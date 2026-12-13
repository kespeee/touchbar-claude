/// iTerm2: each session (split pane) in a tab has a tty.
struct ITerm2: TerminalAdapter {
    let bundleIds: Set<String> = ["com.googlecode.iterm2"]

    func frontTTY() -> String? {
        TerminalTabs.run("tell application id \"com.googlecode.iterm2\" to return tty of current session of current window")
    }

    func select(_ tab: TabRef) -> Bool {
        guard let tty = TerminalTabs.valid(tab.tty) else { return false }
        return TerminalTabs.run("""
        tell application id "com.googlecode.iterm2"
          repeat with w in windows
            try
              repeat with t in tabs of w
                repeat with s in sessions of t
                  if tty of s is "\(tty)" then
                    select w
                    tell w to select t
                    tell t to select s
                    activate
                    return "ok"
                  end if
                end repeat
              end repeat
            end try
          end repeat
          return "no"
        end tell
        """) == "ok"
    }
}
