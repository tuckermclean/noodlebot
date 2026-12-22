#!/bin/bash
# S20-AC-10: the bootstrap gate. The real loop, the real usage.py and the claude-code backend over the fake forge, with
# the documented launch configuration (SCHED_PROFILE=deepseek SCHED_SCOPE_ISSUES=319, a `deepseek` profile file with
# deepseek-flash[1m]) and a fake claude that records each call's arguments and environment (its endpoint and model).
# The world: ready nodes B01 and B02 resolving #319; ready nodes S16, S17, G13, U08, M06 resolving other issues; a
# labelled issue #88; a conflicting spec PR and a node PR with feedback; owner comments for pickup on another unit's
# issue and on the log issue; and a persisted rejected, pace-held Claude (anthropic) window in usage.json.
# Run "boot" has the scope; run "ctl" is the same world without it (and without the start queue), so what "boot" must not start is shown to be live.
# The visibility lines it checks are report-s20.test.sh's interface (the loop's <state>/scope, read by report.py).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S20_)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s20.sh"
# one fixed day for every report.py run: a run on another local date than the seeding one would roll the log issue over
export NOODLEBOT_NOW=2026-06-02T12:00:00
TOOL=$src/testdata/pickup/tool.py
tool() { python3 -I "$TOOL" "$@"; }

key=sk-S20-deepseek-SECRET
url=https://api.deepseek.com/anthropic
mkdir -p "$HOME/.config/noodlebot/profiles"
printf '%s\n' "$key" >"$HOME/.config/noodlebot/deepseek-key"
printf '%s\n' 'AUTH=api-key' "BASE_URL=$url" "TOKEN_FILE=$HOME/.config/noodlebot/deepseek-key" \
	'MODEL=deepseek-flash[1m]' 'MODEL_HAIKU=deepseek-flash[1m]' 'MODEL_SONNET=deepseek-flash[1m]' \
	'MODEL_OPUS=deepseek-flash[1m]' 'MODEL_SUBAGENT=deepseek-flash[1m]' >"$HOME/.config/noodlebot/profiles/deepseek"

# The fake claude: one folder per call under $S20_REC (argv, env). A small-model call (--tools) answers an empty list;
# a session prints its init line and stays alive until the test ends.
cat >"$S20/claude" <<'SH'
#!/bin/sh
c=$(mktemp -d "${S20_REC:?}/call.XXXXXX") && [ -d "$c" ] || exit 1
env >"$c/env"
for a in "$@"; do printf '%s\n' "$a"; done >"$c/argv.tmp"
mv "$c/argv.tmp" "$c/argv"
printf '{"type":"system","subtype":"init","session_id":"sid-%s"}\n' "$$"
if grep -qx -- '--tools' "$c/argv"; then
	printf '{"type":"result","subtype":"success","result":"[]","num_turns":1,"total_cost_usd":0.001}\n'
	exit 0
fi
while :; do sleep 0.5; done
SH
chmod +x "$S20/claude"

# usage <root> <repo> <profile> <5h util> <5h status> <7d util>: a session's recorded reading, as run-session.sh leaves it
usage() {
	local d=$1/$2/node/X01 r5=$(($(date +%s) + 3600)) r7=$(($(date +%s) + 3 * 86400))
	mkdir -p "$d"
	echo "$(date +%s) $3" >"$d/profiles"
	echo 0 >"$d/profiles.pos"
	echo "$3" >"$d/profile"
	printf '{"type":"system","subtype":"init","session_id":"sid-%s"}\n' "$3" >"$d/session.jsonl"
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"%s"},"seven_day":{"utilization":%s,"resetsAt":%s,"status":"allowed"}}}}\n' \
		"$4" "$r5" "$5" "$6" "$r7" >>"$d/session.jsonl"
}

# world <tag>
world() {
	local t=$1 d=$S20/$1 n log
	s20new "$t"
	s20repo "$t" "B01:319 B02:319 S16:316 S17:317 G13:213 U08:208 M06:206 F07:600" "node/F07-u-F07 spec/triage-77-x"
	for n in 316 319 600; do s20issue "$t" "$n" ""; done
	s20issue "$t" 88 noodlebot
	s20pr "$t" 31 node/F07-u-F07 MERGEABLE
	s20pr "$t" 32 spec/triage-77-x CONFLICTING
	cp "$S20/claude" "$d/bin/claude"
	mkdir -p "$d/rec" "$(s20state "$t")/node/S16" "$d/data/repos"
	echo 316 >"$(s20state "$t")/node/S16/issue"
	git clone -q "$d/forge/repo.git" "$d/data/repos/forge"
	# report.py has run before (twice, as a loop's first ticks): the comments added after it are new
	for n in 1 2; do
		python3 -I "$d/nb/scheduler/report.py" --repo "fake:$d/forge" --state "$(s20state "$t")" --owner o \
			--worktrees "$d/data/worktrees/forge" --clone "$d/data/repos/forge" --version 9.9 --signature SIG >>"$d/seed.out" 2>&1
	done
	log=$(tool logissue "$d/forge")
	tool addc "$d/forge" 316 o 1 0 "unrelated words on S16's issue" >/dev/null
	tool addc "$d/forge" "${log:-0}" o 1 0 "unrelated words on the log" >/dev/null
	s20feedback "$t" F07 31 node/F07-u-F07
	# the persisted Claude history: a rejected five-hour window and a week far ahead of pace, written by usage.py itself
	usage "$d/data/state" claude anthropic 1.0 rejected 0.75
	env -u SCHED_PROFILE USAGE_7D_PACE=1 python3 -I "$d/nb/scheduler/usage.py" --state-root "$d/data/state" >"$d/claude-usage.out" 2>&1
}
run() { s20loop "$1" SCHED_HARNESS=claude-code SCHED_RAMP=1 SCHED_REPORT=1 SCHED_PROFILE=deepseek S20_REC="$S20/$1/rec" "${@:2}"; }
# calls <tag> <ERE on a whole argument>: the recorded calls with such an argument
calls() { local n; n=$(grep -lE -- "$2" "$S20/$1"/rec/call.*/argv 2>/dev/null | wc -l); echo $((n)); }
ncalls() { local n=0 f; for f in "$S20/$1"/rec/call.*/argv; do [ ! -e "$f" ] || n=$((n + 1)); done; echo "$n"; }
called() { [ "$(calls "$1" "$2")" -ge 1 ]; }
envof() { # <tag> <node> <variable>: its value in that node's session
	local f; f=$(grep -lE -- "^/noodlebot:node $2( |\$)" "$S20/$1"/rec/call.*/argv 2>/dev/null | head -n 1)
	[ -n "$f" ] && sed -n "s/^$3=//p" "$(dirname "$f")/env"
}
isv() { [ "$(envof "$1" "$2" "$3")" = "$4" ]; }

world boot
world ctl
ok "S20-AC-10: setup: the persisted Claude window is rejected and holds a run with no profile" grep -q '^hold: five-hour window rejected' "$S20/boot/claude-usage.out"
run boot SCHED_SCOPE_ISSUES=319
run ctl SCHED_RAMP=0   # the control only shows the world is live: no start queue, so it takes seconds
# One deadline for B01's and B02's starts and the control's. B02 starts one start gap (SCHED_RAMP=1) after B01, 15-16 s
# after the loop start under load, so 60 s leaves room for a late B01. A wait ends once its recorded call exists: only a late start reaches the bound; a missing start still fails its check at the bound.
DL=$(($(date +%s) + 60))
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }

for n in B01 B02; do
	ok "S20-AC-10: the #319 node $n starts, past the persisted Claude rejection and pace hold" dl called boot "^/noodlebot:node $n( |\$)"
	ok "S20-AC-10: $n's session talks to the deepseek endpoint" isv boot "$n" ANTHROPIC_BASE_URL "$url"
	ok "S20-AC-10: $n's session runs the model deepseek-flash[1m]" isv boot "$n" ANTHROPIC_MODEL 'deepseek-flash[1m]'
	ok "S20-AC-10: $n's session sends the profile's key and no Claude OAuth token" eval "isv boot $n ANTHROPIC_AUTH_TOKEN $key && [ -z \"\$(envof boot $n CLAUDE_CODE_OAUTH_TOKEN)\" ]"
	ok "S20-AC-10: $n records the profile deepseek" test "$(cat "$(s20state boot)/node/$n/profile" 2>/dev/null)" = deepseek
done
# the control: without the scope the same world starts the unrelated work
for n in S16 S17 G13 U08 M06; do
	ok "S20-AC-10: setup (no scope): the unrelated ready node $n starts" dl called ctl "^/noodlebot:node $n( |\$)"
done
ok "S20-AC-10: setup (no scope): the labelled issue #88 is triaged" dl called ctl '^/noodlebot:triage 88( |$)'
ok "S20-AC-10: setup (no scope): F07's feedback starts" dl called ctl '^/noodlebot:node --feedback 31( |$)'
ok "S20-AC-10: setup (no scope): the owner comments start a pickup run" dl called ctl '^--tools$'
ok "S20-AC-10: setup: the scoped loop has seen the owner comments (the status log's PR list and report ran)" test -s "$(s20state boot)/report.json"

s20ticks 3 boot
ok "S20-AC-10: the scoped loop calls claude for the two #319 nodes and nothing else" test "$(ncalls boot)" = 2
for n in S16 S17 G13 U08 M06; do
	ok "S20-AC-10: the unrelated ready node $n does not start" eval "[ \$(calls boot '^/noodlebot:node $n( |\$)') = 0 ] && [ ! -e '$(s20state boot)/node/$n/session.pid' ] && [ ! -e '$(s20state boot)/node/$n/FAILED' ] && called boot '^/noodlebot:node B01( |\$)'"
done
ok "S20-AC-10: no unrelated triage starts (the labelled #88)" eval "[ ! -e '$(s20state boot)/issue/88/session.pid' ] && called boot '^/noodlebot:node B01( |\$)' && [ \$(calls boot '^/noodlebot:triage ') = 0 ]"
ok "S20-AC-10: no unrelated update starts (the conflicting spec PR #32)" eval "[ ! -e '$(s20state boot)/pr/32/session.pid' ] && called boot '^/noodlebot:node B01( |\$)'"
ok "S20-AC-10: no unrelated feedback starts (F07)" eval "[ \$(calls boot '^/noodlebot:node --feedback') = 0 ] && [ -e '$(s20state boot)/node/F07/FEEDBACK.md' ] && called boot '^/noodlebot:node B01( |\$)'"
ok "S20-AC-10: no unrelated pickup item starts a pickup run" eval "[ \$(calls boot '^--tools\$') = 0 ] && called boot '^/noodlebot:node B01( |\$)'"
blog=$(tool logissue "$S20/boot/forge")
ok "S20-AC-10: and the unrelated comments get no reply" test "$(tool notrec "$S20/boot/forge" | wc -l)$(tool count "$S20/boot/forge" 316 'Noted (')$(tool count "$S20/boot/forge" "${blog:-0}" 'Noted (')" = 000
body=$(tool issue "$S20/boot/forge" "${blog:-0}" body)
ok "S20-AC-10: the status issue names the scope SCHED_SCOPE_ISSUES with #319" eval 'printf "%s" "$body" | grep -qE "SCHED_SCOPE_ISSUES[^\\\\]*#319|#319[^\\\\]*SCHED_SCOPE_ISSUES"'
ok "S20-AC-10: the held #88 is queued with the work scope as its reason" test "$(tool count "$S20/boot/forge" 88 'The triage is queued: waits for the work scope.')" = 1
loop_end
