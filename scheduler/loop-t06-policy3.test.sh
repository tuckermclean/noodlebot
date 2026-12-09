#!/bin/bash
# T06 slice S7d (S23-AC-7 "held, not failed" under T06-AC-14; owner Q1 of the S7 review): the resume of a session idle by the
# usage limit (resume_idle) checks the owner's model policy file (HOME/.config/noodlebot/models.json) under the session's own
# profile, the one its log or profile file records. With SCHED_PROFILES=bp (a BASE_URL and no MODEL_<TIER>/MODEL key) and a file valid
# under anthropic and not under bp (testdata/models/valid.json), a live limit-idle session recorded on bp is left as it is: not
# resumed (no resume status line, no `resumed` file, no harness resume), not stopped, not ended, and ONE status line names the
# profile (bp) and the role's tier (opus, the orchestrator's, from the file) with no text of the policy file or the profile file.
# The control, in the same world: the session recorded on bc, a profile that maps every tier, is resumed, so a loop with no
# resume step cannot pass. The fixture is that of loop-s23-kinds.test.sh (loop-s20.sh's s20idle, a live real run-session.sh with a
# limit-idle log) with the profile files of loop-t06.sh.
#   sh scheduler/loop-t06-policy3.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"
. "$src/testdata/lib/loop-t06.sh"

PF=$HOME/.config/noodlebot/models.json
VALID=$src/testdata/models/valid.json
chk() { python3 -I "$src/models.py" check "$1" --profile "$2" >/dev/null 2>&1; }   # chk <file> <profile>: models.py check passes
t6profile bp BASE_URL=http://127.0.0.1:9
t6profile bc BASE_URL=http://127.0.0.1:9 MODEL_OPUS=m-opus MODEL_SONNET=m-sonnet MODEL_HAIKU=m-haiku
setup_ok() { chk "$VALID" anthropic && chk "$VALID" bc && ! chk "$VALID" bp; }
t6ok "S7d setup: valid.json is valid under anthropic and bc, and not under bp" setup_ok
cp "$VALID" "$PF.tmp" && mv -f "$PF.tmp" "$PF"

# two runs side by side, each with node K01's session idle by the usage limit, recorded on the run's profile (the profile file of
# the unit's state folder and the start event of its log, which the fake harness wrote as anthropic, are rewritten)
for t in ph pc; do
	s20new "$t"
	s20repo "$t" "K01:0"
	mkdir -p "$(s20state "$t")/node/K01"
done
idle_on() {   # idle_on <tag> <profile>
	s20idle "$1" node K01 || return 1
	local sd; sd=$(s20state "$1")/node/K01
	printf '%s\n' "$2" >"$sd/profile"
	sed -i "s/\"profile\": \"anthropic\"/\"profile\": \"$2\"/" "$sd/events.jsonl"
	grep -q "\"profile\": \"$2\"" "$sd/events.jsonl"
}
t6ok "S7d setup: node K01's session of ph is idle by the usage limit on profile bp (a live session the loop would resume)" idle_on ph bp
t6ok "S7d setup: node K01's session of pc is idle by the usage limit on profile bc" idle_on pc bc
ph_pid=$(cat "$(s20state ph)/node/K01/session.pid" 2>/dev/null)
UH=$(s20state ph)/node/K01 UC=$(s20state pc)/node/K01
s20loop ph SCHED_PROFILES=bp SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0 USAGE_PROBE=0
s20loop pc SCHED_PROFILES=bc SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0 USAGE_PROBE=0

echo "== S23-AC-7 under T06-AC-14 (S7d): a limit-idle session is resumed under its own profile only if the policy file is valid under it"
DL=$(($(date +%s) + 40))
pc_resumed() { s20resumed pc "$UC" && [ -e "$UC/resumed" ]; }
t6ok "S23-AC-7 (control): the same world with the session on bc (every tier mapped) is resumed (a resume harness call and its resumed file)" dl pc_resumed
t6ok "S23-AC-7 (control): the loop says it resumes the session" dl s20line pc 'resuming session K01'
s20ticks 4 ph pc && pass "S7d setup: the loops went through four ticks" || fail "S7d setup: the loops went through four ticks"
no_resume() {
	[ "$(s20nresumes ph "$UH")" = 0 ] && ! s20line ph 'resuming session' && [ ! -e "$UH/resumed" ]
}
t6ok "S23-AC-7: with the file not valid under bp the idle session is not resumed (no harness resume, no resuming line, no resumed file)" no_resume
untouched() {
	[ "$(cat "$UH/session.pid" 2>/dev/null)" = "$ph_pid" ] && kill -0 "$ph_pid" 2>/dev/null && [ ! -e "$UH/session.rc" ]
}
t6ok "S23-AC-7: the session is left as it is: the same live process, neither stopped nor ended (no session.rc)" untouched
no_start() { [ "$(s20nstartlines ph)" = 1 ]; }   # the one start line is the setup's: the idle session
t6ok "S23-AC-7: no start is used or made: the fake harness saw no start but the setup's" no_start
LH=$(s20log ph)
tier_lines() { grep -E 'model policy file is not valid' "$LH" 2>/dev/null | grep -E '(^|[^A-Za-z0-9_.-])bp([^A-Za-z0-9_.-]|$)' | grep -cE '(^|[^A-Za-z0-9_.-])opus([^A-Za-z0-9_.-]|$)'; }
once() { [ "$(tier_lines)" = 1 ]; }
t6ok "S23-AC-7: one line per change: exactly one status line says the policy file is not valid under bp and names the role's tier opus over the four ticks" once
no_text() { ! grep -qE 'xhigh|ladder|TOKEN_FILE|BASE_URL|api-key|127\.0\.0\.1|"version"|AUTH=' "$LH" 2>/dev/null; }
t6ok "S23-AC-7: the status log carries no text of the policy file or the profile file" no_text
not_failed() { [ ! -e "$UH/FAILED" ]; }
t6ok "S23-AC-7: held, not failed: no FAILED marker for node K01" not_failed
t6done
