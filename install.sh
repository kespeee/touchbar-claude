#!/bin/sh
# Builds Touchbar Claude, installs the Claude Code hooks, and (optionally) starts it at login.
#   ./install.sh            build + hooks + launch
#   ./install.sh --login    also start Touchbar Claude automatically when you log in
#   ./install.sh --uninstall
set -e
cd "$(dirname "$0")"
# The app is compiled on this Mac, and this script uses python3: both come with Apple's Command Line Tools.
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Touchbar Claude needs Apple's Command Line Tools (they include the Swift compiler)."
  echo "Run:  xcode-select --install"
  echo "then run ./install.sh again."
  exit 1
fi
HOOK_DIR="$HOME/.claude/claudebar"
SETTINGS="$HOME/.claude/settings.json"
AGENT="$HOME/Library/LaunchAgents/com.touchbarclaude.app.plist"
# A status line script line that reads all its input into a variable, e.g. input=$(cat), INPUT="$(cat)",
# local data=$(cat -), export x=$(cat /dev/stdin). Group 1 is the indentation, group 2 the variable name.
# Used both to detect such a line and to add the Touchbar Claude line after it, so the two always agree.
CLAUDEBAR_READ_RE='^([ \t]*)(?:(?:local|export|declare|readonly)[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)=(?:\$\(cat(?:[ \t]+(?:-|/dev/stdin))?\)|"\$\(cat(?:[ \t]+(?:-|/dev/stdin))?\)")[ \t]*$'
export CLAUDEBAR_READ_RE

# Your own status line, if it is a shell script: prints "<state>\t<script>\t<variable>", where state is
#   chained  it already passes its input on to Touchbar Claude
#   ready    it reads its input into a variable (see CLAUDEBAR_READ_RE above), so one line can be added after it
#   manual   anything else: see "Already have a status line?" in the README
if [ "$1" = "--statusline-script" ]; then
  python3 - "$SETTINGS" <<'PY'
import json, os, re, shlex, sys
try: cmd = json.load(open(sys.argv[1])).get("statusLine", {}).get("command", "")
except Exception: sys.exit()
if not cmd or "claudebar" in cmd: sys.exit()
try: words = shlex.split(cmd)
except ValueError: words = cmd.split()
shells = {"sh", "bash", "zsh", "/bin/sh", "/bin/bash", "/bin/zsh"}
if words and words[0] in shells: words = words[1:]
if not words: sys.exit()
script = os.path.expanduser(os.path.expandvars(words[0]))
try: text = open(script).read()
except Exception: print("manual\t" + script + "\t"); sys.exit()
if "claudebar-statusline.sh" in text: print("chained\t" + script + "\t"); sys.exit()
first = text.split("\n", 1)[0]
is_shell = script.endswith(".sh") or re.match(r"#!.*\b(ba|z)?sh\b", first)
m = re.search(os.environ["CLAUDEBAR_READ_RE"], text, re.M)
print(("ready" if is_shell and m else "manual") + "\t" + script + "\t" + (m.group(2) if m else ""))
PY
  exit 0
fi

if [ "$1" = "--uninstall" ]; then
  python3 - "$SETTINGS" remove <<'PY'
import json, sys
p = sys.argv[1]
s = json.load(open(p))
hooks = s.get("hooks", {})
for ev in list(hooks):
    hooks[ev] = [g for g in hooks[ev] if not any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))]
    if not hooks[ev]: del hooks[ev]
if not hooks: s.pop("hooks", None)
if "claudebar" in s.get("statusLine", {}).get("command", ""): s.pop("statusLine")
json.dump(s, open(p, "w"), indent=2)
PY
  ./install.sh --statusline-script 2>/dev/null | while IFS="$(printf '\t')" read -r kind script var; do
    [ "$kind" = "chained" ] || continue
    python3 - "$script" <<'PY'
import sys
p = sys.argv[1]
lines = open(p).read().split("\n")
out, skip = [], False
for l in lines:
    if l.lstrip().startswith("# Touchbar Claude (added by install.sh"): skip = True; continue
    if skip and "claudebar-statusline.sh" in l: skip = False; continue
    skip = False
    out.append(l)
open(p, "w").write("\n".join(out))
print("Removed Touchbar Claude from", p)
PY
  done
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"; pkill -x TouchbarClaude || true
  rm -rf "$HOOK_DIR"
  echo "Touchbar Claude removed."
  exit 0
fi

./build.sh
mkdir -p "$HOOK_DIR"
cp hooks/claudebar-hook.sh "$HOOK_DIR/claudebar-hook.sh"
chmod +x "$HOOK_DIR/claudebar-hook.sh"
cp hooks/claudebar-statusline.sh "$HOOK_DIR/claudebar-statusline.sh"
chmod +x "$HOOK_DIR/claudebar-statusline.sh"

[ -f "$SETTINGS" ] && cp "$SETTINGS" "$SETTINGS.claudebar-backup"
python3 - "$SETTINGS" <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p)) if os.path.exists(p) else {}
cmd = lambda st: '"$HOME/.claude/claudebar/claudebar-hook.sh" ' + st
wanted = [
    ("SessionStart", None, "idle"),
    ("UserPromptSubmit", None, "working"),
    ("PreToolUse", "*", "working"),
    ("PostToolUse", "*", "working"),
    ("PostToolUseFailure", "*", "working"),
    ("PermissionRequest", "*", "waiting"),
    ("Notification", "permission_prompt", "waiting"),
    ("Stop", None, "done"),
    ("StopFailure", None, "failed"),
    ("SessionEnd", None, "end"),
]
hooks = s.setdefault("hooks", {})
for ev, matcher, st in wanted:
    groups = [g for g in hooks.get(ev, []) if not any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))]
    g = {"hooks": [{"type": "command", "command": cmd(st), "timeout": 5}]}
    if matcher: g = {"matcher": matcher, **g}
    groups.append(g)
    hooks[ev] = groups
# Status line: only claim it if you don't already have one (it prints nothing).
if "statusLine" not in s:
    s["statusLine"] = {"type": "command", "command": '"$HOME/.claude/claudebar/claudebar-statusline.sh"'}
json.dump(s, open(p, "w"), indent=2)
print("Hooks installed in", p)
PY

# Already have a status line? It can pass what Claude Code sends it on to Touchbar Claude too,
# so the context limit and plan usage still show up on the Touch Bar.
./install.sh --statusline-script | while IFS="$(printf '\t')" read -r kind script var; do
  case "$kind" in
    chained) echo "Your status line already passes its input on to Touchbar Claude." ;;
    ready)
      # Only ask when there is a terminal to answer in (not when run from a script or CI).
      if ! { true < /dev/tty; } 2>/dev/null; then
        echo "You already have a status line ($script). Run ./install.sh in Terminal to have it set up, or see \"Already have a status line?\" in the README."
        continue
      fi
      printf 'You already have a status line (%s).\nAdd one line to it so the Touch Bar can show context and plan usage? A backup is kept. [y/N] ' "$script"
      answer=""
      read -r answer < /dev/tty || true
      case "$answer" in
        y|Y|yes|Yes|YES)
          cp "$script" "$script.claudebar-backup"
          python3 - "$script" "$var" <<'PY'
import os, re, sys
p, var = sys.argv[1], sys.argv[2]
text = open(p).read()
m = next((m for m in re.finditer(os.environ["CLAUDEBAR_READ_RE"], text, re.M) if m.group(2) == var), None)
if not m:
    print("Couldn't find where to add the line, so", p, "was left as it is. See \"Already have a status line?\" in the README.")
    sys.exit()
ind = m.group(1)
add = ("\n" + ind + "# Touchbar Claude (added by install.sh; ./install.sh --uninstall removes it)\n" + ind +
       '[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf \'%s\' "$' + var
       + '" | "$HOME/.claude/claudebar/claudebar-statusline.sh"')
open(p, "w").write(text[:m.end()] + add + text[m.end():])
print("Added Touchbar Claude to", p, "(backup:", p + ".claudebar-backup)")
PY
          ;;
        *) echo "Left it as it is. To add it yourself, see \"Already have a status line?\" in the README." ;;
      esac ;;
    manual) echo "You already have a status line, so context and plan usage won't show on the Touch Bar. See \"Already have a status line?\" in the README." ;;
  esac
done

if [ "$1" = "--login" ]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.touchbarclaude.app</string>
  <key>ProgramArguments</key><array><string>$(pwd)/build/Touchbar Claude.app/Contents/MacOS/TouchbarClaude</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl unload "$AGENT" 2>/dev/null || true
  launchctl load "$AGENT"
  echo "Touchbar Claude will start at login."
fi

pkill -x TouchbarClaude 2>/dev/null || true
sleep 0.5
open "build/Touchbar Claude.app"
echo "Touchbar Claude is running: look for the little Claude in your menu bar (and on your Touch Bar, if you have one)."
