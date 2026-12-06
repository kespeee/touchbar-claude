#!/bin/sh
# Tests hooks/claudebar-hook.sh against a throwaway HOME. Usage: sh tests/hook_test.sh
cd "$(dirname "$0")/.." || exit 1
HOOK="$PWD/hooks/claudebar-hook.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0; out_all=""
run() { o=$(printf '%s' "$2" | HOME="$T" sh "$HOOK" "$1"); out_all="$out_all$o"; }
field1() { cut -d' ' -f1 "$T/.claude/claudebar/sessions/s1"; }
field5() { cut -d' ' -f5 "$T/.claude/claudebar/sessions/s1"; }
note() { cat "$T/.claude/claudebar/notes/s1" 2>/dev/null; }
check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got [$2] want [$3]"; fails=$((fails + 1)); fi; }

run working '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which auth provider?"}]}}'
check question_waits "$(field1) $(field5) | $(note)" "waiting AskUserQuestion | Which auth provider?"

run working '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"AskUserQuestion"}'
check answered_works "$(field1)" "working"

run waiting '{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash"}'
check permission_note "$(field1) | $(note)" "waiting | Claude needs your permission to use Bash"

run working '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash"}'
check other_tool_unchanged "$(field1)" "working"

# A second waiting event keeps the first one's start time (the app tells the two apart by tool).
run working '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Q?"}]}}'
since1=$(cut -d' ' -f2 "$T/.claude/claudebar/sessions/s1"); sleep 1
run waiting '{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt","message":"perm"}'
check waiting_repeat_keeps_since "$(cut -d' ' -f2 "$T/.claude/claudebar/sessions/s1") $(field1) [$(field5)] $(note)" "$since1 waiting [] perm"
run working '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"AskUserQuestion"}'

xs=$(printf '%600s' '' | tr ' ' x)
run working "{\"session_id\":\"s1\",\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"AskUserQuestion\",\"tool_input\":{\"questions\":[{\"question\":\"Line one\\nLine \\\"two\\\" 🎉$xs\"}]}}"
n=$(note)
check long_multiline_lines "$(wc -l < "$T/.claude/claudebar/notes/s1" | tr -d ' ')" "1"
check long_multiline_len "$([ "$(printf '%s' "$n" | LC_ALL=en_US.UTF-8 wc -m | tr -d ' ')" -le 400 ] && echo ok)" "ok"
case "$n" in 'Line one Line "two" 🎉'*) s=ok ;; *) s="$n" ;; esac
check long_multiline_start "$s" "ok"

run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"## Summary\n**Added** the `pricing` section.\n- and tests"}'
check stop_note "$(field1) | $(note)" "done | Summary Added the pricing section. and tests"
run done '{"session_id":"s1","hook_event_name":"Stop"}'
check stop_empty_note "$(field1) | [$(note)]" "done | []"

run end '{"session_id":"s1","hook_event_name":"SessionEnd"}'
check end_cleans "$(ls "$T/.claude/claudebar/notes/s1" "$T/.claude/claudebar/sessions/s1" 2>/dev/null)" ""
check silent "$out_all" ""

[ $fails -eq 0 ]
