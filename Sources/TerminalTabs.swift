import Cocoa

/// Knows which tab of Terminal / iTerm2 is in front and can bring a given tab forward, by its tty.
/// Needs the Automation permission (macOS asks the first time).
enum TerminalTabs {
    /// Runs on the main thread (NSAppleScript isn't thread-safe), so each script gets 2 seconds at most:
    /// a busy Terminal mustn't freeze the menu bar for AppleScript's default 2 minutes.
    private static func run(_ source: String) -> String? {
        var err: NSDictionary?
        let out = NSAppleScript(source: "with timeout of 2 seconds\n\(source)\nend timeout")?.executeAndReturnError(&err)
        if let err { debugLog("AppleScript error: \(err)") }
        return err == nil ? out?.stringValue : nil
    }

    private static func valid(_ tty: String) -> Bool {
        tty.hasPrefix("/dev/tty") && tty.dropFirst(5).allSatisfy { $0.isLetter || $0.isNumber }
    }

    /// The tty of the selected tab in the front window of that app, if it can be read.
    static func frontTTY(bundleId: String) -> String? {
        switch bundleId {
        case "com.apple.Terminal":
            return run("tell application id \"com.apple.Terminal\" to return tty of selected tab of front window")
        case "com.googlecode.iterm2":
            return run("tell application id \"com.googlecode.iterm2\" to return tty of current session of current window")
        default: return nil
        }
    }

    /// Selects the tab running on `tty` and raises its window. Returns false if not found.
    @discardableResult
    static func select(tty: String, bundleId: String) -> Bool {
        guard valid(tty) else { return false }
        switch bundleId {
        case "com.apple.Terminal":
            return run("""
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
        case "com.googlecode.iterm2":
            return run("""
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
        default: return false
        }
    }
}
