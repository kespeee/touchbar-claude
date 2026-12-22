# Touchbar Claude

A little pixel Claude in your menu bar that shows what Claude Code is doing, and speaks up when a session needs you. Got a MacBook with a Touch Bar? It lives there too.

<img width="900" alt="A question, a permission prompt and a finished turn pop out of the menu bar mascot as speech bubbles. A click on the mascot opens the session panel with the plan's limits; Got it puts the finished session away, and a click on the permission row opens its Terminal tab" src="docs/bubbles.webp" />

This is a fork of [nokzon/touchbar-claude](https://github.com/nokzon/touchbar-claude), the Touch Bar original. It adds:

- **[Menu bar bubbles](#bubbles):** a speech bubble when a session asks a question, needs your OK, or finishes a long turn. Click it to jump to that session's tab.
- **[A session panel](#session-list):** click the mascot to see which sessions need you, which are finished and which are still running, and jump to any of them.
- **[Ghostty and Warp](#terminals)**, next to Terminal and iTerm2.

So it's useful on any Mac, Touch Bar or not. [Install it](#install) in a minute.

<br>

## On the Touch Bar (╭ರ_•́)

<img width="900" alt="The mascot on the Touch Bar" src="https://github.com/user-attachments/assets/f6561446-86c8-4908-834e-499452944474" />

<br>

#### Ready

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 11 59 PM" src="https://github.com/user-attachments/assets/058f16f5-76c1-4f45-9292-b77e7c42cda8" />

<br>

#### Building

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 16 PM" src="https://github.com/user-attachments/assets/f3cc5c26-6fd3-4e77-859f-e0691de239e5" />

<br>

#### Needs you

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 14 10 PM" src="https://github.com/user-attachments/assets/0b59dc49-53f1-4e6f-96f6-c5e7075de15d" />

<br>

#### Done

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 22 PM" src="https://github.com/user-attachments/assets/a2861c89-4eed-4410-bb4d-6cda91e292b5" />

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 19 PM" src="https://github.com/user-attachments/assets/7c75d239-2dea-45ea-bd3e-bbdf167442d4" />

<br>
<br>

*Added in this fork:* while a session needs you, the bar names it and shows what it wants: `Question · deploy · afisha-proto  Which auth provider: Clerk or Supabase?`, or `Needs your OK · …` with the permission message. It stays until you answer or approve. When a turn finishes, `Done! · …` shows Claude's last reply while the flag waves. With several sessions waiting, it shows the longest-waiting one, with `+2` for the others, and a tap goes to that session.

<br>

## Tap and hold (｡- .•)

- **Tap** the mascot to jump back to your Claude session.
- **Hold** the mascot to see details about the session.

What you see depends on where you're using Claude Code:

| Detail | Claude app | Terminal |
|---|:---:|:---:|
| Model and effort | ✓ | ✓ |
| Context used | ✓ | ✓ |
| Context limit | – | ✓ |
| 5-hour and weekly usage | – | ✓ |
| Project and branch | ✓ | ✓ |

#### Claude app

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 19 04 AM" src="https://github.com/user-attachments/assets/8e0b7f41-957c-474d-b4ed-5280b057588b" />

<br>

#### Terminal

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 20 00 AM" src="https://github.com/user-attachments/assets/5912ab0d-c8c7-4812-9372-39adf184c05e" />

<br>

### Why can't I see my usage limits? (≖_≖ )

Claude Code only shares usage limits with Touchbar Claude in Terminal, and only for Claude subscriptions, not API keys.

Touchbar Claude hides them when they might be out of date, so you'll see them:

- after Claude's first reply in a Terminal session
- for up to 5 minutes after Claude's latest reply
- when the Touch Bar is showing that Terminal session

If they're missing, send a message in Terminal and hold the mascot again.

If you use your own status line, see [Already have a status line?](#already-have-a-status-line)

<br>

<a name="bubbles"></a>

## Menu bar bubbles (˶ᵔ ᵕ ᵔ˶)

*Added in this fork.* The mascot also lives in the macOS menu bar, and pops a pixel speech bubble out of it when a session needs you (the animation at the top of this page):

- **QUESTION · "Psst! *project* has a question for you"**: Claude asked you something (AskUserQuestion).
- **NEEDS YOUR OK · "Hey! *project* wants to run something"**: a permission prompt is waiting.
- **DONE · 4m 12s · "Ta-da! *project* is finished"**: a turn that took 20 seconds or more has finished, with Claude's last message.
- **STOPPED** and **LIMIT HIT**: a session died on an error, or ran into your plan's limit.

Bubbles say what's going on but never take focus. Click one to jump to its session; in Terminal, iTerm2, Ghostty and Warp that means the right tab. A bubble names the session: the project, plus the name you gave it with `/rename` (`stuff · afisha-proto`). No bubble appears when you're already looking at that session. In Terminal, iTerm2 and Ghostty that means its own tab is in front, so a session waiting in a background tab still gets a bubble. (The first time, macOS asks to let the app control the terminal; if you say no, any tab of the front terminal counts as looking.) Warp can't say which tab is in front, so while Warp is the front app its sessions stay quiet. They close by themselves after 6 seconds. When several sessions speak up, the bubbles stack behind the newest one; hover the stack to see them all, and they wait while you do. Cream in Light Mode, night in Dark Mode, and just a fade with Reduce Motion. Turn them off with **Show bubbles** in the panel's Settings.

### Session list

*Added in this fork.* Click the mascot for every running session, most urgent first:

```
 🟠 NEEDS YOUR OK                              2m
    cases · portfolio
    Bash: Deploy the site to production
 ──────────────────────────────────────────────
 🟢 DONE                           [Got it]   12m
    touchbar-claude
    Added a section to the README.
 ──────────────────────────────────────────────
    readme · ticketon     Running a command · 3m
 ──────────────────────────────────────────────
    2 idle sessions                          Show
```

Click the mascot to open the panel; click anywhere else, press Esc or click the mascot again to close it. Requests come first, longest-waiting on top, with what Claude is asking. A reply that ends with a question counts as a request too, and so does a session that hit your plan's limit (**LIMIT HIT**) or died on an error, such as the Mac going to sleep mid-reply (**STOPPED**). Those have a **Got it** button. Then finished turns with Claude's last message: they stay until you press **Got it** (you can undo that for 5 seconds), send a new prompt or close the session. Then sessions at work, including ones whose background agents are still going, and a line that unfolds the idle ones. Click a row, or press 1–9, to jump to that session (and its tab in Terminal, iTerm2, Ghostty and Warp). The number beside the mascot is how many sessions need you. Bubbles hold back while the panel is open. A session interrupted mid-work (Esc) counts as idle after 20 minutes, and sessions whose Claude process has ended are left out. **Settings** has the bubbles switch, the Touch Bar options and **Show done sessions again**.

At the top is what's left of your plan: the 5-hour and weekly limits, with when they reset. Claude Code only reports them to a status line, on Pro, Max and Ultra plans, so if you have your own, let `./install.sh` add its one line (see [Already have a status line?](#already-have-a-status-line)). The footer says how old the numbers are; they update when Claude replies in a terminal. Without numbers the strip stays hidden.

The panel needs macOS 14. On older systems a plain menu lists the sessions instead.

### Terminals

| | Jumps to the tab | Knows the tab you're looking at |
|---|---|---|
| Terminal | ✅ | ✅ |
| iTerm2 | ✅ | ✅ |
| Ghostty 1.4+ | ✅ | ✅ |
| Warp | ✅ | — |
| Anything else | brings the app forward | — |

Terminal, iTerm2 and Ghostty find the tab by its terminal device through AppleScript, so macOS asks once per terminal to let Touchbar Claude control it. Warp has no AppleScript; instead the hook records the link Warp gives every tab (`WARP_FOCUS_URL`) and the app opens it. Older Ghostty has no tty in its AppleScript, so it just comes forward. Each terminal is one small file (`Sources/Terminal*.swift`); to add another, add a file and list it in `TerminalTabs.adapters`.

<br>

<a name="install"></a>

## Install („• ֊ •„)

You need [Claude Code](https://claude.com/claude-code) and Apple's Command Line Tools. If `git` works in Terminal, you have them; if not, run `xcode-select --install` first.

Paste this into Terminal:

```bash
git clone https://github.com/kespeee/touchbar-claude.git
cd touchbar-claude
./install.sh --login
```

The installer builds the app on your Mac, sets up the Claude Code hooks, starts it, and has it start again every time you log in (leave out `--login` if you'd rather start it yourself). There's nothing to download and no "unidentified developer" warning: macOS only asks about apps that come from the internet, and this one is built right there on your Mac.

The first time you click a bubble or a session, macOS asks to let Touchbar Claude control your terminal. Say OK so it can pick the right tab.

### Already have a status line?

If it's a shell script, run `./install.sh` in Terminal and type `y` when it asks to add a line to it. That way the context limit and usage still show on the Touch Bar. It keeps a backup, and `./install.sh --uninstall` takes the line out again.

To add it yourself instead, put this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already has a line like `input=$(cat)`, add only the second line below it, using your own variable name.

<br>

## Everyday use (๑'ᵕ'๑)⸝*

You only need to install once. After that:

- **Start it** (for example after restarting your Mac): `open "build/Touchbar Claude.app"`
- **After changing the code:** `./build.sh`, then quit Touchbar Claude from its menu bar icon and open it again
- **Preview an animation:** menu bar icon → Settings → Touch Bar → Preview animation
- **Stop it:** menu bar icon → Settings → Quit Touchbar Claude

<br>

<img width="307" height="233" alt="image" src="https://github.com/user-attachments/assets/55aa0922-937b-41c1-bb30-450b2f58749b" />

<br>

## Updating 〜⁠(⁠꒪⁠꒳⁠꒪⁠)⁠〜

Touchbar Claude doesn't update itself. To get the latest version, go to the folder you cloned it into, pull the changes and run the installer again. It rebuilds the app, refreshes the Claude Code hooks and restarts Touchbar Claude:

```bash
cd touchbar-claude
git pull
./install.sh --login
```

(Use plain `./install.sh` if you didn't set it to start at login.)

To hear about new versions, click **Watch → Custom → Releases** at the top of the GitHub page.

<br>

## Uninstall (•́ ᴖ •̀)

```bash
./install.sh --uninstall
```

<br>

## License

Made by [Janelle Tan](https://github.com/nokzon). Released under the [MIT License](LICENSE).

If you share or build on this, please keep the copyright notice and link back here.

The MIT License also applies to all earlier versions of this project.

This fork adds the menu bar bubbles, the session list, and Ghostty and Warp support. It's an unofficial fan project, not affiliated with or endorsed by Anthropic.

The bubbles use [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) by The Pixelify Sans Project Authors, under the [SIL Open Font License 1.1](Resources/PixelifySans-OFL.txt).
