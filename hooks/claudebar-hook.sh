#!/bin/sh
# Touchbar Claude hook: records what each Claude Code session is doing.
# Usage (from Claude Code hooks): claudebar-hook.sh idle|working|waiting|done|failed|end
# Writes ~/.claude/claudebar/sessions/<session_id> as: state since workStart updated tool
# Must stay silent on stdout (UserPromptSubmit output would be added to the prompt).

state="$1"
dir="$HOME/.claude/claudebar/sessions"
mkdir -p "$dir" 2>/dev/null

input=$(cat)
field() { printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null || true; }
sid=$(field session_id)
case "$sid" in *"Could not extract"*) sid="" ;; esac
tool=$(field tool_name)
case "$tool" in *"Could not extract"*) tool="" ;; esac
tool=$(printf '%s' "$tool" | tr -cd 'A-Za-z0-9_.-')
event=$(field hook_event_name)
case "$event" in *"Could not extract"*) event="" ;; esac
# A question Claude is asking (AskUserQuestion) waits on the user just like a permission prompt.
# PostToolUse for the same tool flips it back to working once it's answered.
if [ "$state" = "working" ] && [ "$event" = "PreToolUse" ] && [ "$tool" = "AskUserQuestion" ]; then
  state=waiting
fi
# Claude's last message without its markdown markers; and whether it ends with a question.
clean() { tr -d '*`' | sed -E 's/^[[:space:]]*[#>-]+[[:space:]]*//' | tr -s '\n\r\t ' '    ' | sed -E 's/^ +//; s/ +$//'; }
message=""; asks=""
if [ "$state" = "done" ] || [ "$state" = "failed" ]; then
  message=$(field last_assistant_message); case "$message" in *"Could not extract"*) message="" ;; esac
fi
if [ "$state" = "done" ]; then
  case "$(printf '%s\n' "$message" | clean | sed -E "s/[])\"'_ ]+\$//")" in *"?"|*"？") asks=1 ;; esac
fi
# Claude finished replying, but background agents or workflows are still going: they wake it up again, so the
# turn isn't over. Background commands don't count, since a dev server never ends. A question for you comes first.
if [ "$state" = "done" ] && [ -z "$asks" ]; then
  i=0
  while [ $i -lt 30 ]; do
    kind=$(field "background_tasks.$i.type")
    case "$kind" in
      ""|*"Could not extract"*) break ;;
      subagent|workflow)
        case "$(field "background_tasks.$i.status")" in
          completed|failed|killed|stopped|cancelled|done) ;;
          *) state=working; tool=Agent; break ;;
        esac ;;
    esac
    i=$((i + 1))
  done
fi
# The turn died on an API error (Stop doesn't run then). A subagent's error doesn't end the turn.
if [ "$state" = "failed" ]; then
  agent=$(field agent_id); case "$agent" in *"Could not extract"*) agent="" ;; esac
  [ -n "$agent" ] && exit 0
  tool=$(field error); case "$tool" in *"Could not extract"*) tool="" ;; esac
  tool=$(printf '%s' "$tool" | tr -cd 'A-Za-z0-9_.-')
fi
[ -z "$sid" ] && sid=default
sid=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-')
f="$dir/$sid"

# Remember where this session's transcript lives (the app reads model + token usage from it).
meta="$HOME/.claude/claudebar/meta"
transcript=$(field transcript_path); case "$transcript" in *"Could not extract"*) transcript="" ;; esac
cwd=$(field cwd); case "$cwd" in *"Could not extract"*) cwd="" ;; esac
if [ -n "$transcript" ] && [ "$state" != "end" ]; then
  mkdir -p "$meta" 2>/dev/null
  # Lines 3-4: the app hosting this session (so tapping the bar can bring it forward).
  # Worked out once per session (again on SessionStart: a resumed session may run in another tab or app):
  # bundle id the app passed down, and our ancestor pids.
  app=""; chain=""; fresh=""
  [ "$event" = "SessionStart" ] && fresh=1
  if [ -f "$meta/$sid" ] && [ -z "$fresh" ]; then
    app=$(sed -n 3p "$meta/$sid"); chain=$(sed -n 4p "$meta/$sid")
  fi
  if [ -z "$chain" ]; then
    app=$(printf '%s' "${__CFBundleIdentifier:-}" | tr -cd 'A-Za-z0-9._-')
    p=$PPID; i=0
    while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ $i -lt 15 ]; do
      chain="$chain $p"
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
      i=$((i + 1))
    done
    chain=${chain# }
  fi
  # Lines 5-6: project and git branch. Read here because this runs inside Terminal or Claude, which
  # already have access to the folder; the app reading it could bring up a macOS permission prompt.
  project=${cwd##*/}; branch=""
  if [ -n "$cwd" ]; then
    { read -r top; read -r common; read -r ref; } <<GIT
$(unset GIT_DIR GIT_WORK_TREE; git -C "$cwd" rev-parse --show-toplevel --git-common-dir --symbolic-full-name HEAD 2>/dev/null)
GIT
    case "$top" in /*) project=${top##*/} ;; esac
    case "$common" in /*/.git) common=${common%/.git}; project=${common##*/} ;; esac   # worktree: name the main repository
    case "$ref" in refs/heads/*) branch=${ref#refs/heads/} ;; esac                     # otherwise not on a branch
  fi
  # Line 7: the terminal device this session runs on ("-" if none), so the app can tell which tab it is.
  tty=""
  [ -f "$meta/$sid" ] && [ -z "$fresh" ] && tty=$(sed -n 7p "$meta/$sid")
  if [ -z "$tty" ]; then
    tty="-"
    for p in $chain; do
      t=$(ps -o tty= -p "$p" 2>/dev/null | tr -d ' ')
      case "$t" in ""|"?"|"??") ;; *) tty="/dev/$t"; break ;; esac
    done
  fi
  # Line 8: Warp's link to this tab ("-" outside Warp). Warp has no AppleScript, but opening the link
  # brings this exact tab forward. Only a plain warp://session/<id> is kept. Not under tmux or screen:
  # their server keeps the link of the tab it was started in, which may not be this one.
  warp="-"
  [ -z "${TMUX:-}" ] && [ -z "${STY:-}" ] && case "${WARP_FOCUS_URL:-}" in
    warp://session/*|warppreview://session/*)
      w=$(printf '%s' "$WARP_FOCUS_URL" | tr -cd 'A-Za-z0-9:/_-')
      [ "$w" = "$WARP_FOCUS_URL" ] && warp=$w ;;
  esac
  printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' "$transcript" "$cwd" "$app" "$chain" "$project" "$branch" "$tty" "$warp" > "$meta/$sid"
fi

# What the session was doing before this event: state since workStart updated tool.
pstate=""; psince=""; pwork=""; ptool=""
if [ -f "$f" ]; then
  read -r pstate psince pwork _pupdated ptool < "$f"
fi

# Claude ended its turn with a question while background agents work: their tools don't take it back.
if [ "$state" = "working" ] && [ "$pstate" = "done" ] && [ "$ptool" = "asks" ]; then
  agent=$(field agent_id); case "$agent" in *"Could not extract"*) agent="" ;; esac
  [ -n "$agent" ] && exit 0
fi

# While a session waits on a tool (a question or a permission prompt), another tool finishing
# doesn't end the wait: only that tool finishing (or failing), a new prompt, or the turn ending does.
# Esc and denied prompts send no event; the app spots those in the transcript.
if [ "$pstate" = "waiting" ] && [ -n "$ptool" ] && [ "$tool" != "$ptool" ]; then
  case "$event" in PostToolUse|PostToolUseFailure) exit 0 ;; esac
fi
# The permission_prompt notification comes ~6s after PermissionRequest and names no tool: keep that wait
# as it is. (After a question it's a new permission prompt: let it through, so the bubble switches.)
if [ "$event" = "Notification" ] && [ "$pstate" = "waiting" ] && [ -n "$ptool" ] && [ "$ptool" != "AskUserQuestion" ]; then
  exit 0
fi

notes="$HOME/.claude/claudebar/notes"
if [ "$state" = "end" ]; then
  rm -f "$f" "$HOME/.claude/claudebar/meta/$sid" "$notes/$sid"
  exit 0
fi

# What the menu bar bubble says under its headline: the permission message, the question, or
# (turn finished or failed) Claude's last message with its markdown markers taken out.
oldnote=""; note=""
if [ "$state" = "waiting" ] || [ "$state" = "done" ] || [ "$state" = "failed" ]; then
  [ -f "$notes/$sid" ] && read -r oldnote < "$notes/$sid"
  if [ "$state" = "done" ] || [ "$state" = "failed" ]; then note=$message
  elif [ "$event" = "Notification" ]; then note=$(field message)
  elif [ "$event" = "PermissionRequest" ] && [ "$tool" != "AskUserQuestion" ]; then
    what=$(field tool_input.description); case "$what" in *"Could not extract"*) what="" ;; esac
    if [ -z "$what" ]; then what=$(field tool_input.command); case "$what" in *"Could not extract"*) what="" ;; esac; fi
    note="Claude needs your permission to use $tool${what:+: $what}"
  else note=$(field tool_input.questions.0.question); fi
  case "$note" in *"Could not extract"*) note="" ;; esac
  if [ "$state" = "done" ] || [ "$state" = "failed" ]; then
    note=$(printf '%s\n' "$note" | clean)
  fi
  if [ -n "$asks" ]; then
    # Keep just the question, since the start of a long message says little about it: the last line's last
    # sentence. A sentence ends after a word of 3+ letters, so "e.g. React" and "2. Supabase" stay whole.
    tool=asks
    all=$note
    note=$(printf '%s\n' "$message" | awk 'NF { l = $0 } END { print l }' | clean |
      LC_ALL=en_US.UTF-8 sed -E 's/^.*[[:alpha:]]{3}[.!?] +([^[:lower:][:digit:]].*)$/\1/')
    # Too short to mean much on its own ("Ship it?"): show the end of the message instead.
    [ "$(printf '%s' "$note" | LC_ALL=en_US.UTF-8 wc -m)" -lt 12 ] &&
      note=$(printf '%s' "$all" | LC_ALL=en_US.UTF-8 sed -E 's/^.+ (.{70,90})$/…\1/')
  elif [ "$state" = "failed" ]; then
    # A plan limit says so in plain words; a passing one starts with "API Error:", like every other error.
    case "$note" in
      "API Error: "*) note=${note#API Error: } ;;
      *) [ "$tool" = "rate_limit" ] && tool=limit ;;
    esac
  fi
  # Size cap only (the app cuts it to 140 visible characters, keeping emoji whole).
  note=$(printf '%s' "$note" | tr '\n\r\t' '   ' | LC_ALL=en_US.UTF-8 cut -c1-400)
  mkdir -p "$notes" 2>/dev/null
  printf '%s\n' "$note" > "$notes/$sid.tmp" && mv -f "$notes/$sid.tmp" "$notes/$sid"
fi

now=$(date +%s)
[ -z "$psince" ] && psince=$now
[ -z "$pwork" ] && pwork=$now

since=$now; work=$now
case "$state" in
  working)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "working" ] && since=$psince
    ;;
  waiting|done|failed)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "$state" ] && since=$psince
    # Finished again with something new to say: a new finish, even if the last one was marked "Got it".
    [ "$state" != "waiting" ] && [ "$note" != "$oldnote" ] && since=$now
    ;;
esac

printf '%s %s %s %s %s\n' "$state" "$since" "$work" "$now" "$tool" > "$f.tmp" && mv -f "$f.tmp" "$f"
exit 0
