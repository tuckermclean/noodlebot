#!/bin/sh
# S08 harness: the conformance suite for scheduler/harness.py and its backends (the Claude Code backend over the
# fake claude of testdata/lib/, and the fake harness of testdata/harness/). The contract is fixed in the header of
# testdata/harness/fake.py. Covers S08-AC-1 (the README's inventory), S08-AC-2 (start and resume, the credential),
# S08-AC-3 (the recorded raw logs and the rebuild) and S08-AC-8 (the README's table across harnesses).
# Every missing piece is a FAIL line of its own; the file runs to its end whatever is missing.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness
readme=$src/harnesses/README.md
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION SCHED_HARNESS FAKE_HARNESS_SCRIPT FAKE_HARNESS_RESUME_SCRIPT \
	FAKE_HARNESS_RC FAKE_HARNESS_RESUME_RC FAKE_HARNESS_CAPS FAKE_HARNESS_PREFLIGHT FAKE_HARNESS_LOG

tok=tok-SECRET-4711
home=$tmp/home; mkdir -p "$home/.config/noodlebot" "$tmp/wt" "$tmp/bin" "$tmp/nohome"
printf '%s\n' "$tok" >"$home/.config/noodlebot/oauth-token"
ln -s "$src/testdata/lib/fake-claude.sh" "$tmp/bin/claude"

# ck <name> <command...>: PASS when the command succeeds.
ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 4 "$tmp/ck.out" | sed 's/^/    /'; fi; }
hcli() { HOME=$home python3 -I "$src/harness.py" "$@"; }
# sub <expected events> <actual events>: the expected fields are all there, the same number of events.
sub() { python3 -I "$fx/subset.py" "$1" "$2"; }
has() { grep -qxF -- "$2" "$1"; }
# nolines <text> <file>: the file exists and does not hold the text.
nolines() { test -e "$2" && ! grep -qF -- "$1" "$2"; }
types() { python3 -I -c '
import json, sys
print(" ".join(json.loads(l)["type"] for l in open(sys.argv[1]) if l.strip()))' "$1"; }

# sess <backend> <state dir> <stream file> <exit code> [<session id>]: run-session.sh as the loop runs it (stdout to
# session.jsonl, stderr to session.stderr, appended), with the fake claude on PATH, a fake HOME and a forge token in
# the environment. $rec is the fake claude's record folder, $errf its stderr file. For the Claude Code backend
# (backend ""), the credential file is a FIFO fed once: a second read of it blocks and the run times out.
sess() {
	b=$1 d=$2 stream=$3 rc=$4 sid=${5:-}
	mkdir -p "$d" "$rec"
	echo "the system prompt" >"$d/unattended.md"; echo "the resume prompt" >"$d/resume-prompt.md"
	f=$home/.config/noodlebot/oauth-token wp=
	if [ -z "$b" ]; then rm -f "$f"; mkfifo "$f"; ( printf '%s\n' "$tok" >"$f" ) & wp=$!; fi
	env HOME="$home" PATH="$tmp/bin:$PATH" ${b:+SCHED_HARNESS=$b} FAKE_CLAUDE_REC="$rec" FAKE_CLAUDE_STREAM="$stream" \
		FAKE_CLAUDE_STDERR="${errf:-}" FAKE_CLAUDE_RC="$rc" GH_TOKEN=ghx ANTHROPIC_API_KEY=ak \
		timeout -k 1 10 bash "$src/run-session.sh" "$tmp/wt" "$d" "/node B03" $sid >>"$d/session.jsonl" 2>>"$d/session.stderr"
	SESS_RC=$?
	if [ -n "$wp" ]; then kill "$wp" 2>/dev/null; wait "$wp" 2>/dev/null; rm -f "$f"; printf '%s\n' "$tok" >"$f"; fi
}
# call <n> <argv file>: the arguments of the n-th call of the fake claude.
call() { awk -v n="$1" '/^--- call/ { i++; next } i == n' "$2"; }

echo "== S08-AC-1: the README's inventory of call sites, and the interface exporting each operation"
ck "S08-AC-1: scheduler/harnesses/README.md exists" test -s "$readme"
inv=$tmp/inventory
awk '/^## /{ on = ($0 ~ /^## Inventory/) } on && /^\|/ && NF' "$readme" 2>/dev/null >"$inv"
# rows: | Call site | What it does | What it reads | Operation |  (header and separator rows have no backticked operation)
awk -F'|' '$5 ~ /`/' "$inv" >"$tmp/inv.rows"
ck "S08-AC-1: the inventory (a '## Inventory' table) has at least 10 call sites" sh -c "[ \$(wc -l <'$tmp/inv.rows') -ge 10 ]"
ck "S08-AC-1: every inventory row says what it reads" sh -c "[ -s '$tmp/inv.rows' ] && awk -F'|' '\$4 !~ /[A-Za-z]/ { exit 1 }' '$tmp/inv.rows'"
for f in loop.sh loops.sh status.sh run-session.sh usage.py api.py report.py site.py; do
	ck "S08-AC-1: the inventory lists a call site in $f" grep -q "$f" "$tmp/inv.rows"
done
awk -F'|' '{ print $5 }' "$tmp/inv.rows" | grep -o '`[a-z_]*`' | tr -d '`' | sort -u >"$tmp/ops.listed"
for op in start resume skill_command matches preflight events capabilities; do
	ck "S08-AC-1: the inventory lists the operation $op" has "$tmp/ops.listed" "$op"
done
for op in $(cat "$tmp/ops.listed"); do
	ck "S08-AC-1: the listed operation $op is exported by harness.py (a function of that name)" \
		python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import harness; sys.exit(0 if callable(getattr(harness, sys.argv[2], None)) else 1)' "$src" "$op"
done

echo "== S08-AC-8: the README's table across harnesses"
for row in op:start op:resume op:skill_command op:matches op:preflight op:events op:capabilities \
	event:start event:usage event:tool event:tool_result event:text event:result event:task_done event:cutoff event:other event:garbled; do
	ck "S08-AC-8: row \`$row\` has Claude Code, Codex, Pi and OpenCode cells, filled and linked" sh -c "
		grep -E '^\\| *\`$row\` *\\|' '$readme' | head -n 1 |
		awk -F'|' 'NF >= 7 { ok = 1; for (i = 3; i <= 6; i++) if (\$i !~ /[A-Za-z]/ || \$i !~ /\\]\\(https?:\\/\\/[^ )]+\\)/) ok = 0 } END { exit !(NR && ok) }'"
done
ck "S08-AC-8: the table has a header naming the four harnesses" sh -c "grep -E '^\\|.*Claude Code.*\\|.*Codex.*\\|.*Pi.*\\|.*OpenCode' '$readme'"

echo "== operations through the CLI (S08-AC-2 / change 2)"
ck "S08-AC-2: skill-command (Claude Code) is /noodlebot:node B03" sh -c "[ \"\$(HOME='$home' python3 -I '$src/harness.py' skill-command node B03)\" = '/noodlebot:node B03' ]"
ck "S08-AC-2: skill-command with a shipped skill (Claude Code) is /node B03" sh -c "[ \"\$(HOME='$home' python3 -I '$src/harness.py' skill-command node B03 shipped)\" = '/node B03' ]"
ck "S08-AC-2: matches (Claude Code) a run-session.sh command line" hcli matches B03 "bash /x/scheduler/run-session.sh /w/B03 /s/node/B03 /node B03 "
ck "S08-AC-2: matches (Claude Code) a bare claude -p /node line" hcli matches B03 "claude -p /node B03"
ck "S08-AC-2: matches (Claude Code) not another unit" sh -c "! HOME='$home' python3 -I '$src/harness.py' matches B03 'bash /x/scheduler/run-session.sh /w /s /node B030' && HOME='$home' python3 -I '$src/harness.py' matches B03 'bash /x/scheduler/run-session.sh /w /s /node B03 '"
ck "S08-AC-2: preflight (Claude Code) passes with the credential file" hcli preflight
ck "S08-AC-2: preflight (Claude Code) fails with a message when there is no credential file" sh -c "HOME='$tmp/nohome' python3 -I '$src/harness.py' preflight 2>'$tmp/pf.err'; [ \$? = 1 ] && [ -s '$tmp/pf.err' ]"
caps() { c=$(env "$@" HOME="$home" python3 -I "$src/harness.py" capabilities 2>/dev/null) || { echo ERROR; return; }; echo "${c:-none}" | sort | paste -sd, -; }
ck "S08-AC-2: capabilities (Claude Code): bg-wait,resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage" sh -c "[ \"$(caps)\" = bg-wait,resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage ]"
ck "S08-AC-2: capabilities (fake, default): bg-wait,resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage" sh -c "[ \"$(caps SCHED_HARNESS=fake)\" = bg-wait,resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage ]"
ck "S08-AC-2: capabilities (fake without usage): bg-wait,resume" sh -c "[ \"$(caps SCHED_HARNESS=fake FAKE_HARNESS_CAPS=resume,bg-wait)\" = bg-wait,resume ]"
ck "S08-AC-2: capabilities (fake without resume): bg-wait,usage" sh -c "[ \"$(caps SCHED_HARNESS=fake FAKE_HARNESS_CAPS=usage,bg-wait)\" = bg-wait,usage ]"
ck "S08-AC-2: capabilities (fake without bg-wait): resume,usage" sh -c "[ \"$(caps SCHED_HARNESS=fake FAKE_HARNESS_CAPS=usage,resume)\" = resume,usage ]"
ck "S08-AC-2: capabilities (fake with none): nothing" sh -c "[ \"$(caps SCHED_HARNESS=fake FAKE_HARNESS_CAPS=)\" = none ]"
ck "S08-AC-2: skill-command (fake) names the skill and its argument" sh -c "SCHED_HARNESS=fake HOME='$home' python3 -I '$src/harness.py' skill-command node B03 | grep -q 'node.*B03'"
ck "S08-AC-2: matches (fake) a run-session.sh line, not another unit" sh -c "export SCHED_HARNESS=fake HOME='$home'; python3 -I '$src/harness.py' matches B03 'bash /x/run-session.sh /w /s /node B03' && ! python3 -I '$src/harness.py' matches B03 'bash /x/run-session.sh /w /s /node B030'"
ck "S08-AC-2: preflight (fake) passes, and fails when configured to" sh -c "export SCHED_HARNESS=fake HOME='$home'; python3 -I '$src/harness.py' preflight && ! FAKE_HARNESS_PREFLIGHT=fail python3 -I '$src/harness.py' preflight"

echo "== S08-AC-2: a start and a resume, Claude Code over the fake claude, and the fake harness"
rec=$tmp/rec-cc errf=; d=$tmp/cc
sess "" "$d" "$fx/resumed-1.jsonl" 1
ck "S08-AC-2: the start finished in time (the credential file was read once)" test "$SESS_RC" = 1
ck "S08-AC-2: Claude Code start wrote session.rc 1 (the claude exit code)" sh -c "[ \"\$(cat '$d/session.rc' 2>/dev/null)\" = 1 ]"
ck "S08-AC-2: no session.rc.tmp left behind" test ! -e "$d/session.rc.tmp"
ck "S08-AC-2: Claude Code start: events are the script's" sub "$fx/resumed-1.events" "$d/events.jsonl"
ck "S08-AC-2: Claude Code start keeps today's claude command line (-p prompt, stream-json, plugin, system prompt, no --resume)" sh -c "
	a='$tmp/cc.argv1'; awk '/^--- call/ { i++; next } i == 1' '$rec/argv' >\$a
	grep -qx -- '-p' \$a && grep -qx -- '/node B03' \$a && grep -qx -- 'stream-json' \$a && grep -qx -- '--plugin-dir' \$a &&
	grep -qx -- '--append-system-prompt' \$a && grep -qx -- 'the system prompt' \$a && ! grep -qx -- '--resume' \$a"
sess "" "$d" "$fx/resumed-2.jsonl" 0 sess-res-1
ck "S08-AC-2: the resume finished in time (the credential file was read once)" test "$SESS_RC" = 0
ck "S08-AC-2: Claude Code resume wrote session.rc 0" sh -c "[ \"\$(cat '$d/session.rc' 2>/dev/null)\" = 0 ]"
ck "S08-AC-2: Claude Code resume: claude -p <resume prompt> --resume <id>" sh -c "
	call 2 >/dev/null 2>&1; a='$tmp/cc.argv2'; awk '/^--- call/ { i++; next } i == 2' '$rec/argv' >\$a
	grep -qx -- '--resume' \$a && grep -qx -- 'sess-res-1' \$a && grep -qx -- 'the resume prompt' \$a"
ck "S08-AC-2: Claude Code start then resume: the events of both scripts" sub "$fx/resumed.events" "$d/events.jsonl"
ck "S08-AC-2: the credential reached claude's environment at each start and resume, and the ceiling defaults to 0" sh -c "
	[ \"\$(grep -c '^CLAUDE_CODE_OAUTH_TOKEN=$tok\$' '$rec/env')\" = 2 ] && [ \"\$(grep -c '^CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0\$' '$rec/env')\" = 2 ]"
ck "S08-AC-2: forge and API tokens are not in claude's environment" sh -c "! grep -E '^(GH_TOKEN|ANTHROPIC_API_KEY)=.' '$rec/env'"
for p in "$d/events.jsonl" "$d/session.jsonl" "$d/session.stderr" "$rec/argv"; do
	ck "S08-AC-2: the credential is not in $(basename "$p") (Claude Code)" nolines "$tok" "$p"
done
ck "S08-AC-2: an explicit SCHED_HARNESS=claude-code is the same backend" sh -c "[ \"\$(SCHED_HARNESS=claude-code HOME='$home' python3 -I '$src/harness.py' skill-command node B03)\" = '/noodlebot:node B03' ]"

d=$tmp/fk; rec=$tmp/rec-fk
export FAKE_HARNESS_LOG=$tmp/fake.log
FAKE_HARNESS_SCRIPT=$fx/resumed-1.events FAKE_HARNESS_RC=1 sess fake "$d" /dev/null 99
ck "S08-AC-2: fake start wrote session.rc 1 (its chosen exit code)" sh -c "[ \"\$(cat '$d/session.rc' 2>/dev/null)\" = 1 ]"
ck "S08-AC-2: fake start: events are the script's" sub "$fx/resumed-1.events" "$d/events.jsonl"
FAKE_HARNESS_SCRIPT=$fx/resumed-1.events FAKE_HARNESS_RESUME_SCRIPT=$fx/resumed-2.events FAKE_HARNESS_RC=1 FAKE_HARNESS_RESUME_RC=0 sess fake "$d" /dev/null 99 sess-res-1
ck "S08-AC-2: fake resume wrote session.rc 0" sh -c "[ \"\$(cat '$d/session.rc' 2>/dev/null)\" = 0 ]"
ck "S08-AC-2: fake start then resume: the events of both scripts" sub "$fx/resumed.events" "$d/events.jsonl"
ck "S08-AC-2: the fake was started and resumed with the session id and the resume prompt" sh -c "grep -q '^start $d /node B03' '$tmp/fake.log' && grep -q '^resume $d sess-res-1 the resume prompt' '$tmp/fake.log'"
ck "S08-AC-2: Claude Code and the fake harness give the same events for the same script (the same types in the same order)" sh -c "
	[ -s '$tmp/cc/events.jsonl' ] && [ \"\$(python3 -I -c 'import json,sys; print([json.loads(l)[\"type\"] for l in open(sys.argv[1])])' '$tmp/cc/events.jsonl')\" = \"\$(python3 -I -c 'import json,sys; print([json.loads(l)[\"type\"] for l in open(sys.argv[1])])' '$d/events.jsonl')\" ]"
for p in "$d/events.jsonl" "$d/session.jsonl" "$d/session.stderr"; do
	ck "S08-AC-2: the credential is not in $(basename "$p") (fake)" nolines "$tok" "$p"
done
unset FAKE_HARNESS_LOG

echo "== S08-AC-3: the recorded raw logs, live and rebuilt"
# live <name> <fixture events name>: run the fixture through run-session.sh, then rebuild its events from a copy of
# the raw log with no events file, and check both.
check_log() {
	f=$1; exp=$2; d=$tmp/live-$f; rec=$tmp/rec-$f; rb=$tmp/rb-$f
	hcli events "$tmp/none-$f" >/dev/null 2>&1   # (nothing to rebuild from: must not crash the suite)
	ck "S08-AC-3: $f: the raw log is the claude stream, untouched" cmp "$d/session.jsonl" "$tmp/raw-$f"
	ck "S08-AC-3: $f: the events written while the session ran" sub "$exp" "$d/events.jsonl"
	mkdir -p "$rb"; cp "$d/session.jsonl" "$rb/"; [ ! -e "$d/session.stderr" ] || cp "$d/session.stderr" "$rb/"
	hcli events "$rb" >"$tmp/rb-$f.out" 2>"$tmp/rb-$f.err"
	ck "S08-AC-3: $f: events rebuilt from the raw log alone give the same events" sub "$exp" "$rb/events.jsonl"
	ck "S08-AC-3: $f: the rebuilt events.jsonl equals the live one (whole file)" cmp "$d/events.jsonl" "$rb/events.jsonl"
	ck "S08-AC-3: $f: events() prints events.jsonl" cmp "$rb/events.jsonl" "$tmp/rb-$f.out"
}
runlog() {   # <name> <fixture> <rc> [<stderr fixture>]
	errf=${4:-}; cp "$fx/$2" "$tmp/raw-$1"; sess "" "$tmp/live-$1" "$fx/$2" "$3"
}
rec=$tmp/rec-n; runlog normal normal.jsonl 0;      check_log normal "$fx/normal.events"
rec=$tmp/rec-l; runlog limit limit.jsonl 1;        check_log limit "$fx/limit.events"
rec=$tmp/rec-i; runlog idle idle.jsonl 143;        check_log idle "$fx/idle.events"
rec=$tmp/rec-t; runlog truncated truncated.jsonl 0; check_log truncated "$fx/truncated.events"
rec=$tmp/rec-m; runlog malformed malformed.jsonl 0; check_log malformed "$fx/malformed.events"
rec=$tmp/rec-c; runlog cutoff cutoff.jsonl 0 "$fx/cutoff.stderr"; check_log cutoff "$fx/cutoff.events"
# a resumed log: a start (limit exit), then a resume appended to the same log
rec=$tmp/rec-r; errf=; cat "$fx/resumed-1.jsonl" "$fx/resumed-2.jsonl" >"$tmp/raw-resumed"
sess "" "$tmp/live-resumed" "$fx/resumed-1.jsonl" 1; sess "" "$tmp/live-resumed" "$fx/resumed-2.jsonl" 0 sess-res-1
check_log resumed "$fx/resumed.events"
ck "S08-AC-3: truncated: the cut last line is the last event (the last line is unknown)" sh -c "[ \"\$(tail -n 1 '$tmp/live-truncated/events.jsonl' | grep -c '\"garbled\"')\" = 1 ]"
ck "S08-AC-3: cutoff: no cutoff event without the stderr line (the normal log)" sh -c "[ -s '$tmp/live-normal/events.jsonl' ] && ! grep -q '\"cutoff\"' '$tmp/live-normal/events.jsonl'"

# a log over 400 KB: the init line lies before the last 400 KB, the limit at the end
python3 -I - "$tmp" <<'PYEOF'
import json, sys
tmp = sys.argv[1]
raw = [{"type": "system", "subtype": "init", "session_id": "sess-big-1", "timestamp": "2026-11-09T18:00:00Z"}]
exp = [{"t": "2026-11-09T18:00:00Z", "type": "start", "session": "sess-big-1"}]
for i in range(1200):
    t = "chunk %04d " % i + "x" * 380
    raw.append({"type": "assistant", "timestamp": "2026-11-09T18:01:00Z", "message": {"content": [{"type": "text", "text": t}]}})
    exp.append({"t": "2026-11-09T18:01:00Z", "type": "text", "text": t, "subagent": False})
raw.append({"type": "rate_limit_event", "timestamp": "2026-11-09T18:02:00Z", "rate_limit_info": {"status": "rejected", "resetsAt": 1795100000, "rateLimitType": "five_hour"}})
exp.append({"t": "2026-11-09T18:02:00Z", "type": "usage", "status": "rejected", "reset": 1795100000, "window": "five_hour"})
raw.append({"type": "result", "subtype": "success", "timestamp": "2026-11-09T18:02:01Z", "is_error": True, "result": "You've hit your limit", "total_cost_usd": 9.5, "num_turns": 40})
exp.append({"t": "2026-11-09T18:02:01Z", "type": "result", "subtype": "success", "text": "You've hit your limit", "cost": 9.5, "turns": 40, "limit": True})
open(tmp + "/big.jsonl", "w").write("".join(json.dumps(x) + "\n" for x in raw))
open(tmp + "/big.events", "w").write("".join(json.dumps(x) + "\n" for x in exp))
PYEOF
ck "S08-AC-3: (precondition) the big log is over 400 KB" sh -c "[ \$(wc -c <'$tmp/big.jsonl') -gt 400000 ]"
cp "$tmp/big.jsonl" "$tmp/raw-big"; rec=$tmp/rec-b; errf=; sess "" "$tmp/live-big" "$tmp/big.jsonl" 1; check_log big "$tmp/big.events"

# a rebuild when the events are behind the raw log (a restart, a session started before the node)
d=$tmp/live-normal; rb=$tmp/behind; mkdir -p "$rb"; cp "$d/session.jsonl" "$d/events.jsonl" "$rb/"
printf '%s\n' '{"type":"result","subtype":"success","timestamp":"2026-11-09T09:30:00Z","result":"More.","total_cost_usd":9.5,"num_turns":1}' >>"$rb/session.jsonl"
hcli events "$rb" >/dev/null 2>&1
ck "S08-AC-3: events behind the raw log are rebuilt first (the appended result is the last event)" sh -c "
	[ \"\$(wc -l <'$rb/events.jsonl')\" = \"\$(( \$(wc -l <'$d/events.jsonl') + 1 ))\" ] && tail -n 1 '$rb/events.jsonl' | grep -q '\"cost\": *9.5'"
mkdir -p "$tmp/part"; cp "$d/session.jsonl" "$tmp/part/"; head -n 3 "$d/events.jsonl" >"$tmp/part/events.jsonl"
hcli events "$tmp/part" >/dev/null 2>&1
ck "S08-AC-3: a half-written events.jsonl is rebuilt to the whole" cmp "$d/events.jsonl" "$tmp/part/events.jsonl"

echo "== S08-AC-3: lines that make a naive translator raise, and a reader looking while the session runs"
# The choice (contract: fake.py header, events): a line nested so deeply that it cannot be parsed is a "garbled" event
# (a non-blank line that is no JSON object we can read); a result whose total_cost_usd or num_turns is an integer
# too large for a float is a result event with cost null / turns null (as report.py's num() and whole() reject them).
# The raw log passes through byte-equal, the later lines are still translated, and the rebuild equals the live file.
rec=$tmp/rec-o; runlog overflow overflow.jsonl 0; check_log overflow "$fx/overflow.events"
ck "S08-AC-3: overflow: the session ran to its end (session.rc 0)" sh -c "[ \"\$(cat '$tmp/live-overflow/session.rc' 2>/dev/null)\" = 0 ]"
ck "S08-AC-3: overflow: a later line is still translated (the last event is the 2.5 result)" sh -c "tail -n 1 '$tmp/live-overflow/events.jsonl' | grep -q '\"cost\": *2.5'"
python3 -I - "$tmp" <<'PYEOF'
import json, sys
tmp = sys.argv[1]
n = 100000
raw = ['{"type":"system","subtype":"init","session_id":"sess-deep-1","timestamp":"2026-11-09T11:00:00Z"}',
       "[" * n + "]" * n,
       '{"a":' * n + '"x"' + "}" * n,
       '{"type":"assistant","timestamp":"2026-11-09T11:00:03Z","message":{"content":[{"type":"text","text":"after deep"}]}}',
       '{"type":"result","subtype":"success","timestamp":"2026-11-09T11:00:04Z","total_cost_usd":3.5,"num_turns":4}']
exp = [{"t": "2026-11-09T11:00:00Z", "type": "start", "session": "sess-deep-1"},
       {"t": None, "type": "garbled"}, {"t": None, "type": "garbled"},
       {"t": "2026-11-09T11:00:03Z", "type": "text", "text": "after deep", "subagent": False},
       {"t": "2026-11-09T11:00:04Z", "type": "result", "subtype": "success", "text": None, "cost": 3.5, "turns": 4, "limit": False}]
open(tmp + "/deep.jsonl", "w").write("".join(l + "\n" for l in raw))
open(tmp + "/deep.events", "w").write("".join(json.dumps(e) + "\n" for e in exp))
PYEOF
cp "$tmp/deep.jsonl" "$tmp/raw-deep"; rec=$tmp/rec-dp; errf=; sess "" "$tmp/live-deep" "$tmp/deep.jsonl" 0; check_log deep "$tmp/deep.events"
ck "S08-AC-3: deep: the session ran to its end (session.rc 0)" sh -c "[ \"\$(cat '$tmp/live-deep/session.rc' 2>/dev/null)\" = 0 ]"

# A reader calling events() before the agent has printed anything must not lose the events that follow, nor
# those after later calls: a slow fake claude prints the 12-line normal log in three parts when the test says so.
ln -s "$src/testdata/lib/fake-claude-slow.sh" "$tmp/slowbin-claude"; mkdir -p "$tmp/slowbin"; mv "$tmp/slowbin-claude" "$tmp/slowbin/claude"
sd=$tmp/slow; hs=$tmp/slow-hs; sdir=$tmp/slow-state
mkdir -p "$sd" "$sdir"
head -n 4 "$fx/normal.jsonl" >"$sd/p1"; sed -n 5,8p "$fx/normal.jsonl" >"$sd/p2"; tail -n +9 "$fx/normal.jsonl" >"$sd/p3"
echo "the system prompt" >"$sdir/unattended.md"
# waitfor <timeout in 0.1 s> <command...>: poll for a condition
waitfor() { w=$1; shift; while ! "$@" 2>/dev/null; do w=$((w - 1)); [ "$w" -gt 0 ] || return 1; sleep 0.1; done; }
rawsize() { [ "$(wc -c <"$sdir/session.jsonl")" -ge "$(cat "$sd/p$1.size")" ]; }
sz=0; for i in 1 2 3; do sz=$((sz + $(wc -c <"$sd/p$i"))); echo $sz >"$sd/p$i.size"; done
env HOME="$home" PATH="$tmp/slowbin:$PATH" FAKE_SLOW_DIR="$hs" FAKE_SLOW_PARTS="$sd/p1 $sd/p2 $sd/p3" \
	timeout -k 1 25 bash "$src/run-session.sh" "$tmp/wt" "$sdir" "/node B03" >>"$sdir/session.jsonl" 2>>"$sdir/session.stderr" &
slowpid=$!
ck "S08-AC-3: slow: the agent started and the recorder is up (events.jsonl exists) before anything is printed" waitfor 100 sh -c "[ -e '$hs/started' ] && [ -e '$sdir/events.jsonl' ]"
hcli events "$sdir" >"$tmp/slow-r0.out" 2>"$tmp/slow-r0.err"
: >"$hs/go-1"; waitfor 100 test -e "$hs/done-1"; waitfor 100 rawsize 1
hcli events "$sdir" >"$tmp/slow-r1.out" 2>"$tmp/slow-r1.err"
: >"$hs/go-2"; waitfor 100 test -e "$hs/done-2"; waitfor 100 rawsize 2
hcli events "$sdir" >"$tmp/slow-r2.out" 2>"$tmp/slow-r2.err"
: >"$hs/go-3"
waitfor 200 test -e "$sdir/session.rc"; wait $slowpid
hcli events "$sdir" >"$tmp/slow-r3.out" 2>"$tmp/slow-r3.err"
ck "S08-AC-3: slow: the session finished (session.rc 0)" sh -c "[ \"\$(cat '$sdir/session.rc' 2>/dev/null)\" = 0 ]"
ck "S08-AC-3: slow: the raw log is the claude stream, untouched" cmp "$sdir/session.jsonl" "$fx/normal.jsonl"
ck "S08-AC-3: slow: no event is lost (events.jsonl holds the script's events)" sub "$fx/normal.events" "$sdir/events.jsonl"
ck "S08-AC-3: slow: the last events() call printed all of them" sub "$fx/normal.events" "$tmp/slow-r3.out"
mkdir -p "$tmp/slow-rb"; cp "$sdir/session.jsonl" "$tmp/slow-rb/"; mv "$sdir/events.jsonl" "$tmp/slow-live.events"; rm -f "$sdir/events.pos"
hcli events "$sdir" >/dev/null 2>&1
ck "S08-AC-3: slow: events.jsonl equals the rebuild from the raw log (whole file)" cmp "$tmp/slow-live.events" "$sdir/events.jsonl"

# A raw line holding a lone surrogate escape (Claude Code can cut a string in the middle of a pair), as a text block
# and as a tool input, between good lines and before the result. Which event such a line gives is the backend's choice
# (a text event with an escaped or replacement character, or garbled); what is certain: nothing crashes, the raw log is
# byte-equal, every later event is written, the events() of the directory exits 0, the rebuild equals the live file,
# and the line's text does not reach session.stderr.
python3 -I - "$tmp" <<'PYEOF'
import sys
tmp = sys.argv[1]
raw = ['{"type":"system","subtype":"init","session_id":"sess-sur-1","timestamp":"2026-11-10T10:00:00Z"}',
       '{"type":"assistant","timestamp":"2026-11-10T10:00:01Z","message":{"content":[{"type":"text","text":"before"}]}}',
       '{"type":"assistant","timestamp":"2026-11-10T10:00:02Z","message":{"content":[{"type":"text","text":"SURMARK-A cut \\ud83d"}]}}',
       '{"type":"assistant","timestamp":"2026-11-10T10:00:03Z","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"echo SURMARK-B \\ud83d"}}]}}',
       '{"type":"assistant","timestamp":"2026-11-10T10:00:04Z","message":{"content":[{"type":"text","text":"after surrogate"}]}}',
       '{"type":"result","subtype":"success","timestamp":"2026-11-10T10:00:05Z","total_cost_usd":4.5,"num_turns":6}']
open(tmp + "/sur.jsonl", "w").write("".join(l + "\n" for l in raw))
PYEOF
cp "$tmp/sur.jsonl" "$tmp/raw-sur"; rec=$tmp/rec-sur; errf=; sess "" "$tmp/live-sur" "$tmp/sur.jsonl" 0
ck "S08-AC-3: surrogate: the raw log is the claude stream, untouched (every line byte-equal)" cmp "$tmp/live-sur/session.jsonl" "$tmp/raw-sur"
ck "S08-AC-3: surrogate: the session ran to its end (session.rc 0)" sh -c "[ \"\$(cat '$tmp/live-sur/session.rc' 2>/dev/null)\" = 0 ]"
ck "S08-AC-3: surrogate: a later line is still written live (the 4.5 result event is the last)" sh -c "tail -n 1 '$tmp/live-sur/events.jsonl' | grep -q '\"cost\": *4.5'"
ck "S08-AC-3: surrogate: the line after the surrogate lines is written live (after surrogate)" grep -q 'after surrogate' "$tmp/live-sur/events.jsonl"
ck "S08-AC-3: surrogate: events.pos covers the whole raw log" sh -c "[ \"\$(cat '$tmp/live-sur/events.pos' 2>/dev/null | tr -dc 0-9)\" = \"\$(wc -c <'$tmp/live-sur/session.jsonl')\" ] || grep -q '[^0-9]'$(printf '\\') /dev/null || awk '{ for (i = 1; i <= NF; i++) if (\$i == $(wc -c <"$tmp/live-sur/session.jsonl")) ok = 1 } END { exit !ok }' '$tmp/live-sur/events.pos'"
ck "S08-AC-3: surrogate: the line's text does not reach session.stderr" sh -c "! grep -q SURMARK '$tmp/live-sur/session.stderr'"
mkdir -p "$tmp/rb-sur"; cp "$tmp/live-sur/session.jsonl" "$tmp/rb-sur/"
hcli events "$tmp/live-sur" >"$tmp/sur-live.out" 2>"$tmp/sur-live.err"; echo $? >"$tmp/sur-live.rc"
ck "S08-AC-3: surrogate: events of the live directory exits 0 (no traceback)" sh -c "[ \"\$(cat '$tmp/sur-live.rc')\" = 0 ] && ! grep -q Traceback '$tmp/sur-live.err'"
ck "S08-AC-3: surrogate: events of the live directory prints the events, the result among them" grep -q '"cost": *4.5' "$tmp/sur-live.out"
hcli events "$tmp/rb-sur" >"$tmp/sur-rb.out" 2>"$tmp/sur-rb.err"; echo $? >"$tmp/sur-rb.rc"
ck "S08-AC-3: surrogate: the rebuild from the raw log alone exits 0 (no traceback)" sh -c "[ \"\$(cat '$tmp/sur-rb.rc')\" = 0 ] && ! grep -q Traceback '$tmp/sur-rb.err'"
ck "S08-AC-3: surrogate: the rebuild holds the result event" grep -q '"cost": *4.5' "$tmp/rb-sur/events.jsonl"
ck "S08-AC-3: surrogate: the rebuilt events.jsonl equals the live one (whole file)" cmp "$tmp/live-sur/events.jsonl" "$tmp/rb-sur/events.jsonl"

# A raw log ending in a cut line (no trailing newline), then a resume appending a new stream with its init line:
# the resumed start must not be merged into the cut line. Live equals the rebuild; two start events in both.
printf '%s\n%s\n%s' \
	'{"type":"system","subtype":"init","session_id":"sess-cut-1","timestamp":"2026-11-10T11:00:00Z"}' \
	'{"type":"assistant","timestamp":"2026-11-10T11:00:01Z","message":{"content":[{"type":"text","text":"first part"}]}}' \
	'{"type":"assistant","timestamp":"2026-11-10T11:00:02Z","message":{"content":[{"type":"te' >"$tmp/cut-1.jsonl"
printf '%s\n%s\n%s\n' \
	'{"type":"system","subtype":"init","session_id":"sess-cut-1","timestamp":"2026-11-10T11:10:00Z"}' \
	'{"type":"assistant","timestamp":"2026-11-10T11:10:01Z","message":{"content":[{"type":"text","text":"resumed work"}]}}' \
	'{"type":"result","subtype":"success","timestamp":"2026-11-10T11:10:02Z","total_cost_usd":5.5,"num_turns":7}' >"$tmp/cut-2.jsonl"
rec=$tmp/rec-cut; errf=; sess "" "$tmp/live-cut" "$tmp/cut-1.jsonl" 0; sess "" "$tmp/live-cut" "$tmp/cut-2.jsonl" 0 sess-cut-1
mkdir -p "$tmp/rb-cut"; cp "$tmp/live-cut/session.jsonl" "$tmp/rb-cut/"
hcli events "$tmp/rb-cut" >"$tmp/cut-rb.out" 2>"$tmp/cut-rb.err"
nstart() { grep -c '"type": *"start"' "$1" 2>/dev/null; }
ck "S08-AC-3: cut line then resume: the live events hold both start events (2)" sh -c "[ \"\$(grep -c '\"type\": *\"start\"' '$tmp/live-cut/events.jsonl')\" = 2 ]"
ck "S08-AC-3: cut line then resume: the rebuild holds both start events (2)" sh -c "[ \"\$(grep -c '\"type\": *\"start\"' '$tmp/rb-cut/events.jsonl')\" = 2 ]"
ck "S08-AC-3: cut line then resume: the rebuilt events.jsonl equals the live one (whole file)" cmp "$tmp/live-cut/events.jsonl" "$tmp/rb-cut/events.jsonl"
ck "S08-AC-3: cut line then resume: the resumed result is in the live events" grep -q '"cost": *5.5' "$tmp/live-cut/events.jsonl"

echo "== S09-AC-2: the small-model, no-tools, one-turn start (Claude Code over the fake claude, and the fake harness)"
# THE CONTRACT (S09 slice 1; brief "Harness (slice 1)"). The capability is NOT in capabilities() (its lists are pinned above).
#   harness.small_start(state_dir, prompt) -> int     one small-model, no-tools, one-turn session in the foreground: the raw
#       stream goes to stdout (the caller redirects it to <state_dir>/session.jsonl), events to <state_dir>/events.jsonl as
#       start() does; returns the session's exit code
#   harness.small_capable() -> bool                   true when the backend has the operation
#   harness.py small-start <state-dir> <prompt-file>  exit code = the session's (the file's text is the prompt)
#   harness.py small                                  exit 0 and the small model's name on stdout when capable; exit 1 when not
#   Claude Code: claude -p <prompt> --model haiku --tools "" --max-turns 1 (and --strict-mcp-config, --disable-slash-commands,
#       stream-json, --verbose); no --plugin-dir, no --permission-mode, no --resume; the credential as start() has it.
#   Fake: replays FAKE_HARNESS_SMALL_SCRIPT (else FAKE_HARNESS_SCRIPT) with exit code FAKE_HARNESS_SMALL_RC (default 0), and logs
#       a line "small <state_dir> <prompt or its first line>" to FAKE_HARNESS_LOG; FAKE_HARNESS_SMALL=0: not capable (default: capable).
s9=$tmp/S09; mkdir -p "$s9/wt" "$s9/home/.config/noodlebot" "$s9/bin"
unset FAKE_HARNESS_SMALL FAKE_HARNESS_SMALL_SCRIPT FAKE_HARNESS_SMALL_RC FAKE_HARNESS_LOG FAKE_CLAUDE_REC FAKE_CLAUDE_STREAM \
	FAKE_CLAUDE_STDERR FAKE_CLAUDE_RC
printf '%s\n' "$tok" >"$s9/home/.config/noodlebot/oauth-token"
ln -s "$src/testdata/lib/fake-claude.sh" "$s9/bin/claude"
printf '%s\n' "Decide what each item is. ITEM-MARK-S09" "second line" >"$s9/prompt.md"
# small9 <backend> <state dir> <exit code> [env...]: harness.py small-start as the pickup run runs it (stdout to session.jsonl)
small9() {
	b=$1 d=$2 rc=$3; shift 3; mkdir -p "$d"
	env HOME="$s9/home" PATH="$s9/bin:$PATH" ${b:+SCHED_HARNESS=$b} FAKE_CLAUDE_REC="$s9/rec" FAKE_CLAUDE_STREAM="$fx/normal.jsonl" \
		FAKE_CLAUDE_RC="$rc" GH_TOKEN=ghx ANTHROPIC_API_KEY=ak "$@" \
		timeout -k 1 10 python3 -I "$src/harness.py" small-start "$d" "$s9/prompt.md" >>"$d/session.jsonl" 2>>"$d/session.stderr"
	SMALL_RC=$?
}
# opt <argv file> <flag>: the argument after the flag (one argument per line; an empty one is an empty line)
opt() { awk -v f="$2" 'NR > 1 && p { print; exit } $0 == f { p = 1 }' "$1"; }

small9 "" "$s9/cc" 3
awk '/^--- call/ { i++; next } i == 1' "$s9/rec/argv" >"$s9/cc.argv" 2>/dev/null
ck "S09-AC-2: Claude Code small-start exits with claude's exit code" test "$SMALL_RC" = 3
ck "S09-AC-2: Claude Code small-start calls claude -p with the prompt file's text" sh -c "
	grep -qx -- '-p' '$s9/cc.argv' && grep -qxF -- 'Decide what each item is. ITEM-MARK-S09' '$s9/cc.argv' && grep -qx -- 'stream-json' '$s9/cc.argv'"
ck "S09-AC-2: Claude Code small-start names the small model (--model haiku)" sh -c "[ \"\$(awk 'NR > 1 && p { print; exit } \$0 == \"--model\" { p = 1 }' '$s9/cc.argv')\" = haiku ]"
ck "S09-AC-2: Claude Code small-start allows no tool (--tools followed by an empty argument)" sh -c "[ \"\$(grep -c '^--tools\$' '$s9/cc.argv')\" = 1 ] && [ -z \"\$(awk 'NR > 1 && p { print; exit } \$0 == \"--tools\" { p = 1 }' '$s9/cc.argv')\" ] && awk '\$0 == \"--tools\" { getline; if (\$0 == \"\") ok = 1 } END { exit !ok }' '$s9/cc.argv'"
ck "S09-AC-2: Claude Code small-start is one turn (--max-turns 1)" sh -c "[ \"\$(awk 'NR > 1 && p { print; exit } \$0 == \"--max-turns\" { p = 1 }' '$s9/cc.argv')\" = 1 ]"
ck "S09-AC-2: Claude Code small-start has no plugin, no permission mode, no resume, no system prompt file" sh -c "
	! grep -qxE -- '--plugin-dir|--permission-mode|--resume|--dangerously-skip-permissions|--allowedTools|--allowed-tools' '$s9/cc.argv'"
ck "S09-AC-2: Claude Code small-start: the raw stream is on stdout (session.jsonl is the claude stream)" cmp "$s9/cc/session.jsonl" "$fx/normal.jsonl"
for f in --strict-mcp-config --disable-slash-commands; do
	ck "S09-AC-2: Claude Code small-start holds $f exactly once" sh -c "[ \"\$(grep -cx -- '$f' '$s9/cc.argv')\" = 1 ]"
done
for f in --mcp-config --append-system-prompt --system-prompt --plugin-dir --permission-mode; do
	ck "S09-AC-2: Claude Code small-start holds no $f" sh -c "! grep -qx -- '$f' '$s9/cc.argv'"
done
ck "S09-AC-2: Claude Code small-start: events.jsonl holds the stream's events" sub "$fx/normal.events" "$s9/cc/events.jsonl"
ck "S09-AC-2: Claude Code small-start: the credential reached claude, the forge and API tokens did not" sh -c "
	grep -qx 'CLAUDE_CODE_OAUTH_TOKEN=$tok' '$s9/rec/env' && ! grep -E '^(GH_TOKEN|ANTHROPIC_API_KEY)=.' '$s9/rec/env'"
for p in "$s9/cc/events.jsonl" "$s9/cc/session.jsonl" "$s9/cc/session.stderr" "$s9/rec/argv"; do
	ck "S09-AC-2: the credential is not in $(basename "$p") (small-start, Claude Code)" nolines "$tok" "$p"
done
ck "S09-AC-2: harness.py small (Claude Code) exits 0 and names the small model (haiku)" sh -c "[ \"\$(HOME='$s9/home' python3 -I '$src/harness.py' small 2>/dev/null)\" != '' ] && HOME='$s9/home' python3 -I '$src/harness.py' small 2>/dev/null | grep -qi haiku"
ck "S09-AC-2: the small-model start is not a capability of capabilities() (Claude Code)" sh -c "[ \"$(caps)\" = bg-wait,resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage ]"

# fake harness
fl=$s9/fake.log
small9 fake "$s9/fk" 9 FAKE_HARNESS_LOG="$fl" FAKE_HARNESS_SMALL_SCRIPT="$fx/resumed-1.events" FAKE_HARNESS_SMALL_RC=2 FAKE_HARNESS_SCRIPT="$fx/normal.events"
ck "S09-AC-2: fake small-start exits with FAKE_HARNESS_SMALL_RC" test "$SMALL_RC" = 2
ck "S09-AC-2: fake small-start replays FAKE_HARNESS_SMALL_SCRIPT (not FAKE_HARNESS_SCRIPT) into events.jsonl" sub "$fx/resumed-1.events" "$s9/fk/events.jsonl"
ck "S09-AC-2: fake small-start logs a small line with the state dir" grep -q "^small $s9/fk " "$fl"
small9 fake "$s9/fk2" 9 FAKE_HARNESS_LOG="$fl" FAKE_HARNESS_SCRIPT="$fx/resumed-1.events" FAKE_HARNESS_RC=5
ck "S09-AC-2: fake small-start without a small script falls back to FAKE_HARNESS_SCRIPT" sub "$fx/resumed-1.events" "$s9/fk2/events.jsonl"
ck "S09-AC-2: fake small-start exit code defaults to 0 (not FAKE_HARNESS_RC)" test "$SMALL_RC" = 0
ck "S09-AC-2: fake small-start is not a start: no start line in the log for these calls" sh -c "! grep -q '^start ' '$fl' && [ \"\$(grep -c '^small ' '$fl')\" = 2 ]"
ck "S09-AC-2: fake small-start logs the prompt (its first line or the file)" grep -qE "^small $s9/fk (.*Decide what each item is|.*prompt\.md)" "$fl"
smallcap() { env "$@" HOME="$s9/home" python3 -I "$src/harness.py" small >"$s9/small.out" 2>&1; echo $?; }
ck "S09-AC-2: harness.py small (fake, default) is capable (exit 0)" sh -c "[ \"$(smallcap SCHED_HARNESS=fake)\" = 0 ]"
ck "S09-AC-2: harness.py small (fake, FAKE_HARNESS_SMALL=0) is not capable (exit 1)" sh -c "[ \"$(smallcap SCHED_HARNESS=fake FAKE_HARNESS_SMALL=0)\" = 1 ]"
ck "S09-AC-2: harness.py small (fake, FAKE_HARNESS_SMALL=1) is capable (exit 0)" sh -c "[ \"$(smallcap SCHED_HARNESS=fake FAKE_HARNESS_SMALL=1)\" = 0 ]"
ck "S09-AC-2: capabilities (fake with FAKE_HARNESS_SMALL=0) are still bg-wait,resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage" sh -c "[ \"$(caps SCHED_HARNESS=fake FAKE_HARNESS_SMALL=0)\" = bg-wait,resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage ]"
pycap() { env "$@" HOME="$s9/home" python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import harness; print(harness.small_capable())' "$src" 2>/dev/null; }
ck "S09-AC-2: harness.small_capable() is True for Claude Code and the default fake, False for FAKE_HARNESS_SMALL=0" sh -c "
	[ \"$(pycap SCHED_HARNESS=claude-code)\" = True ] && [ \"$(pycap SCHED_HARNESS=fake)\" = True ] && [ \"$(pycap SCHED_HARNESS=fake FAKE_HARNESS_SMALL=0)\" = False ]"
ck "S09-AC-2: harness.small_start is a function of harness.py" python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import harness; sys.exit(0 if callable(getattr(harness, "small_start", None)) else 1)' "$src"

echo "== S10-AC-1: the small start passes --no-session-persistence (no transcript), node starts and resumes are unchanged"
s10=$tmp/S10; mkdir -p "$s10"
# the fake claude's recorded arguments of the S09 block's Claude Code small start ($s9/cc.argv: one argument per line)
ck "S10-AC-1: Claude Code small-start passes --no-session-persistence exactly once" sh -c "[ \"\$(grep -cx -- '--no-session-persistence' '$s9/cc.argv')\" = 1 ]"
printf '%s\n' -p "Decide what each item is. ITEM-MARK-S09" "second line" "" --model haiku --tools "" --max-turns 1 --strict-mcp-config \
	--disable-slash-commands --output-format stream-json --verbose >"$s10/small.today"
grep -vx -- '--no-session-persistence' "$s9/cc.argv" >"$s10/small.rest" 2>/dev/null
ck "S10-AC-1: Claude Code small-start passes every other argument it passed before, in the same order (the prompt, -p, --model haiku, --tools '', --max-turns 1, ...)" cmp "$s10/small.today" "$s10/small.rest"
ck "S10-AC-1: Claude Code small-start has no other argument (the count is today's plus one)" sh -c "[ \"\$(wc -l <'$s10/small.today')\" = \"\$(( \$(wc -l <'$s9/cc.argv') - 1 ))\" ]"
# a node session's start and resume over the same fake claude: no --no-session-persistence
rec=$s10/rec; errf=$s10/err; d=$s10/node
sess "" "$d" "$fx/resumed-1.jsonl" 0
sess "" "$d" "$fx/resumed-2.jsonl" 0 sess-s10-1
call 1 "$rec/argv" >"$s10/start.argv" 2>/dev/null; call 2 "$rec/argv" >"$s10/resume.argv" 2>/dev/null
ck "S10-AC-1: a node session's start still calls claude -p with its system prompt, and has no --no-session-persistence" sh -c "
	grep -qx -- '-p' '$s10/start.argv' && grep -qx -- '--append-system-prompt' '$s10/start.argv' && ! grep -qx -- '--no-session-persistence' '$s10/start.argv'"
ck "S10-AC-1: a node session's resume still passes --resume <id> and the resume prompt, and has no --no-session-persistence" sh -c "
	grep -qx -- '--resume' '$s10/resume.argv' && grep -qx -- 'sess-s10-1' '$s10/resume.argv' && grep -qx -- 'the resume prompt' '$s10/resume.argv' &&
	! grep -qx -- '--no-session-persistence' '$s10/resume.argv'"

echo "== S19-AC-3: conformance: the provider_error event through Claude Code and the fake harness"
# The same story (a 500, then a resumed start that works) as a raw Claude Code stream and as the fake harness's script
# (testdata/harness/perr-fake.events): both give a provider_error event, in the same order among the start events.
s19=$tmp/S19; mkdir -p "$s19"
s19types() { python3 -I -c '
import json, sys
try:
    ev = [json.loads(l)["type"] for l in open(sys.argv[1]) if l.strip()]
except (OSError, ValueError):
    ev = []
print(" ".join(t for t in ev if t in ("start", "provider_error")))' "$1"; }
rec=$s19/rec-cc errf=; s19cc=$s19/cc
sess "" "$s19cc" "$fx/perr-recovered.jsonl" 0
export FAKE_HARNESS_LOG=$s19/fake.log
FAKE_HARNESS_SCRIPT=$fx/perr-fake.events sess fake "$s19/fk" /dev/null 0
unset FAKE_HARNESS_LOG
s19same() { [ "$(s19types "$1")" = "start provider_error start" ] && [ "$(s19types "$1")" = "$(s19types "$2")" ]; }
s19rb() { rm -f "$s19cc/events.jsonl"; hcli events "$s19cc" >"$s19/cc.rebuilt" 2>&1; [ "$(s19types "$s19/cc.rebuilt")" = "start provider_error start" ]; }
ck "S19-AC-3: Claude Code gives a provider_error event between the two starts of the recovered stream" \
	sh -c "[ \"\$(sed -n 's/.*\"type\": *\"\(provider_error\)\".*/\1/p' '$s19cc/events.jsonl' | wc -l)\" = 1 ]"
ck "S19-AC-3: the fake harness's script event is in its events.jsonl" sh -c "grep -q '\"type\": *\"provider_error\"' '$s19/fk/events.jsonl'"
ck "S19-AC-3: Claude Code and the fake harness give the same provider_error and start events in the same order (start provider_error start)" \
	s19same "$s19cc/events.jsonl" "$s19/fk/events.jsonl"
ck "S19-AC-3: a rebuild from Claude Code's raw log (harness.py events) gives the same order again" s19rb

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
