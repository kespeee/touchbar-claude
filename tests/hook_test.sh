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

# PermissionRequest: waits right away, naming the tool; only that tool finishing ends the wait.
since0() { cut -d' ' -f2 "$T/.claude/claudebar/sessions/s1"; }
run working '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}'
run waiting '{"session_id":"s1","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"rm -rf node_modules","description":"Remove node_modules"}}'
check perm_request_waits "$(field1) $(field5) | $(note)" "waiting Bash | Claude needs your permission to use Bash: Remove node_modules"
ps=$(since0); sleep 1
run working '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Read"}'
check other_tool_done_keeps_wait "$(field1) $(field5) $(since0)" "waiting Bash $ps"
run waiting '{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission"}'
check late_notification_keeps_tool_and_note "$(field1) $(field5) $(since0) | $(note)" "waiting Bash $ps | Claude needs your permission to use Bash: Remove node_modules"
run working '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash"}'
check same_tool_done_ends_wait "$(field1)" "working"
run waiting '{"session_id":"s1","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}'
check perm_note_falls_back_to_command "$(note)" "Claude needs your permission to use Bash: ls"
run working '{"session_id":"s1","hook_event_name":"PostToolUseFailure","tool_name":"Bash","error":"Exit code 1"}'
check same_tool_failure_ends_wait "$(field1)" "working"
run working '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Clerk or Supabase?"}]}}'
run working '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Read"}'
check question_survives_other_tool "$(field1) $(field5)" "waiting AskUserQuestion"
run waiting '{"session_id":"s1","hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Clerk or Supabase?"}]}}'
check question_permission_request_keeps_question "$(field1) $(field5) | $(note)" "waiting AskUserQuestion | Clerk or Supabase?"
run working '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"AskUserQuestion"}'
check question_answered_ends_wait "$(field1)" "working"

# tty line: always present in the meta file ("-" when no ancestor has a terminal)
run working '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","transcript_path":"/tmp/x.jsonl","cwd":"/tmp"}'
check meta_has_tty_line "$([ "$(sed -n 7p "$T/.claude/claudebar/meta/s1")" ] && echo ok)" "ok"

# SessionStart works the tab out again (a resumed session may be in another tab): a stale line 7 is replaced.
m="$T/.claude/claudebar/meta/s1"
sed '7s|.*|/dev/ttysSTALE|' "$m" > "$m.x" && mv "$m.x" "$m"
run working '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","transcript_path":"/tmp/x.jsonl","cwd":"/tmp"}'
check tty_cached_between_events "$(sed -n 7p "$m")" "/dev/ttysSTALE"
run idle '{"session_id":"s1","hook_event_name":"SessionStart","transcript_path":"/tmp/x.jsonl","cwd":"/tmp"}'
check session_start_refreshes_tty "$([ "$(sed -n 7p "$m")" != /dev/ttysSTALE ] && echo ok)" "ok"

# Warp link line: "-" outside Warp, the link inside, and nothing that isn't a plain session link.
b='{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","transcript_path":"/tmp/x.jsonl","cwd":"/tmp"}'
unset WARP_FOCUS_URL
run working "$b"
check warp_none "$(sed -n 8p "$m")" "-"
export WARP_FOCUS_URL='warp://session/3f2c1a9e-7b4d-4e0a-9c1f-2a6b8d0e5f71'
run working "$b"
check warp_link "$(sed -n 8p "$m")" "warp://session/3f2c1a9e-7b4d-4e0a-9c1f-2a6b8d0e5f71"
export WARP_FOCUS_URL='warp://session/abc";do shell script "x'
run working "$b"
check warp_junk_dropped "$(sed -n 8p "$m")" "-"
export WARP_FOCUS_URL='https://example.com/session/abc'
run working "$b"
check warp_other_scheme_dropped "$(sed -n 8p "$m")" "-"
export WARP_FOCUS_URL='warp://session/3f2c1a9e7b4d'
TMUX=/tmp/tmux-501/default,1,0; export TMUX
run working "$b"
check warp_skipped_under_tmux "$(sed -n 8p "$m")" "-"
unset TMUX; STY=123.pts; export STY
run working "$b"
check warp_skipped_under_screen "$(sed -n 8p "$m")" "-"
unset STY WARP_FOCUS_URL

# A turn that ends with a question waits for an answer: marked "asks", and the note is the question itself.
run working '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}'
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"Done with v1.2. All tests pass.\n\n**Want me to deploy v1.3 now?**","background_tasks":[]}'
check stop_question "$(field1) $(field5) | $(note)" "done asks | Want me to deploy v1.3 now?"
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"Why did it fail? A typo. Fixed."}'
check stop_question_midway_is_done "$(field1) [$(field5)] | $(note)" "done [] | Why did it fail? A typo. Fixed."

# The question is kept whole: abbreviations and list numbers don't end a sentence.
q() { run working '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}'; run done "{\"session_id\":\"s1\",\"hook_event_name\":\"Stop\",\"last_assistant_message\":\"$1\"}"; }
q 'Should I use a framework, e.g. React?'; check question_abbreviation "$(note)" "Should I use a framework, e.g. React?"
q 'Which one: 1. Clerk or 2. Supabase?'; check question_list_numbers "$(note)" "Which one: 1. Clerk or 2. Supabase?"
q 'All tests pass. The page is live. Want me to clean up?'; check question_last_sentence "$(note)" "Want me to clean up?"
q '## Result\nEverything works\n\nВсё готово. Выкатить на прод?'; check question_cyrillic "$(field5) $(note)" "asks Выкатить на прод?"
q 'I changed the colours and the spacing of the whole settings page to match the draft that you picked yesterday. Then the header. Ship it?'
check question_short_keeps_context "$(note)" "…to match the draft that you picked yesterday. Then the header. Ship it?"

# A question beats background agents: it shows, and the agents' own tools don't hide it. Claude going on does.
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"Agents run. Should I update the API meanwhile?","background_tasks":[{"id":"2","type":"subagent","status":"running"}]}'
check question_beats_agents "$(field1) $(field5) | $(note)" "done asks | Should I update the API meanwhile?"
run working '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Read","agent_id":"a1"}'
check question_survives_agent_tools "$(field1) $(field5)" "done asks"
run working '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Read"}'
check question_ends_when_claude_goes_on "$(field1)" "working"

# A second Stop with a new message is a new finish (it may have been marked Got it); the same one isn't.
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"Why did it fail? A typo. Fixed."}'
d1=$(since0); sleep 1
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"Why did it fail? A typo. Fixed."}'
check stop_repeat_keeps_since "$(since0)" "$d1"
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"The build finished too."}'
check stop_new_message_new_since "$([ "$(since0)" -gt "$d1" ] && echo ok)" "ok"

# Background agents and workflows wake Claude again, so the turn isn't over. A dev server never ends: it is.
run working '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}'
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"Agents are on it.","background_tasks":[{"id":"1","type":"shell","status":"running","command":"npm run dev"},{"id":"2","type":"subagent","status":"running"}]}'
check stop_waits_for_agents "$(field1) $(field5)" "working Agent"
run done '{"session_id":"s1","hook_event_name":"Stop","last_assistant_message":"All in.","background_tasks":[{"id":"1","type":"shell","status":"running","command":"npm run dev"},{"id":"2","type":"subagent","status":"completed"}]}'
check stop_ignores_dev_server "$(field1) | $(note)" "done | All in."

# API errors end a turn with StopFailure instead of Stop.
run working '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}'
run failed '{"session_id":"s1","hook_event_name":"StopFailure","error":"server_error","last_assistant_message":"API Error: Your computer went to sleep mid-response."}'
check failure_stops "$(field1) $(field5) | $(note)" "failed server_error | Your computer went to sleep mid-response."
run failed '{"session_id":"s1","hook_event_name":"StopFailure","error":"rate_limit","last_assistant_message":"You have hit your limit · resets 5pm"}'
check failure_plan_limit "$(field1) $(field5) | $(note)" "failed limit | You have hit your limit · resets 5pm"
run failed '{"session_id":"s1","hook_event_name":"StopFailure","error":"rate_limit","last_assistant_message":"API Error: Rate limit reached"}'
check failure_passing_rate_limit "$(field1) $(field5) | $(note)" "failed rate_limit | Rate limit reached"
run working '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}'
run failed '{"session_id":"s1","hook_event_name":"StopFailure","agent_id":"a1","error":"server_error","last_assistant_message":"API Error: x"}'
check failure_of_subagent_ignored "$(field1)" "working"

run end '{"session_id":"s1","hook_event_name":"SessionEnd"}'
check end_cleans "$(ls "$T/.claude/claudebar/notes/s1" "$T/.claude/claudebar/sessions/s1" 2>/dev/null)" ""
check silent "$out_all" ""

[ $fails -eq 0 ]
