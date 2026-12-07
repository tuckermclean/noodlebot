#!/bin/bash
# S18 inference profiles (slice 2): the loop runs a node session through the selected profile (SCHED_PROFILE=deepseek),
# with no setting through the built-in anthropic profile, and refuses an unknown or credential-less selected profile
# at its start naming it; loops.sh start passes SCHED_PROFILE to each loop. Covers S18-AC-2 (a selected profile's
# missing credential named in the loop's error, its Verify of this path) and S18-AC-3. Part of the end-to-end test of
# scheduler/loop.sh: a fake claude records its argv and its whole environment, the fake gh answers the forge and a
# runtime root per run sits under $tmp/S18.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
unset SCHED_PROFILE SCHED_HARNESS

S18=$tmp/S18
home=$S18/home
nb18=$S18/nb
bin=$S18/bin
mkdir -p "$home/.config/noodlebot/profiles" "$bin" "$S18"
export HOME=$home
tok=oauth-S18-SECRET-4711
key=sk-S18-deepseek-SECRET-90210
url=https://deepseek.example/anthropic
printf '#!/bin/sh\necho fake-token-S18\n' >"$home/.config/noodlebot/token"
chmod +x "$home/.config/noodlebot/token"
printf '%s\n' "$tok" >"$home/.config/noodlebot/oauth-token"
printf '%s\n' "$key" >"$home/.config/noodlebot/deepseek-key"
printf '%s\n' 'AUTH=api-key' "BASE_URL=$url" "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" \
	'MODEL=deepseek-flash[1m]' 'MODEL_HAIKU=deepseek-flash[1m]' 'MODEL_SONNET=deepseek-flash[1m]' \
	'MODEL_OPUS=deepseek-flash[1m]' 'MODEL_SUBAGENT=deepseek-flash[1m]' >"$home/.config/noodlebot/profiles/deepseek"
printf '%s\n' 'AUTH=api-key' "BASE_URL=$url" "TOKEN_FILE=$home/.config/noodlebot/no-such-key" \
	>"$home/.config/noodlebot/profiles/nokey"
# A second home with no OAuth token: SCHED_PROFILE=anthropic's missing credential is an error naming the profile.
nohome=$S18/nohome
mkdir -p "$nohome"

# A copy of the scheduler for the runs: every top-level file, the harness backends and the forges.
mkdir -p "$nb18/scheduler/harnesses" "$nb18/scheduler/forges" "$nb18/plugin"
cp_scheduler "$nb18/scheduler"
cp "$src/harness.py" "$nb18/scheduler/"
cp "$src"/harnesses/*.py "$nb18/scheduler/harnesses/"
[ -f "$src/forge.py" ] && { cp "$src/forge.py" "$nb18/scheduler/"; cp "$src"/forges/*.py "$nb18/scheduler/forges/"; }

# The fake forge: it knows nothing and answers the loop's calls.
cat >"$bin/gh" <<'EOT'
#!/bin/sh
case " $* " in
*" --state open "* | *" --state merged "* | *" --state closed "*) ;;
*"/issues?labels=noodlebot"*) echo '[]' ;;
*"/events"*) echo '[]' ;;
*"/labels"*) cat >/dev/null; echo '{}' ;;
esac
exit 0
EOT
# The fake claude: records its arguments and its whole environment per call, then prints the scripted stream.
cat >"$bin/claude" <<'SH'
#!/bin/sh
rec=${S18_REC:?S18_REC}
mkdir -p "$rec"
{ echo "--- call"; for a in "$@"; do printf '%s\n' "$a"; done; } >>"$rec/argv"
{ echo "--- call"; env | sort; } >>"$rec/env"
[ -z "${S18_STREAM:-}" ] || cat "$S18_STREAM"
exit 0
SH
chmod +x "$bin/gh" "$bin/claude"
stream=$src/testdata/harness/normal.jsonl

# pval <record folder> <call> <variable>: the variable's value in that call of the fake claude (empty when unset).
pval() { awk -v n="$2" -v k="$3" '/^--- call/ { i++; next } i == n && index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$1/env" 2>/dev/null; }
pcheck() { [ "$(pval "$1" "$2" "$3")" = "$4" ]; }
pempty() { [ -z "$(pval "$1" "$2" "$3")" ]; }
pboth() { pempty "$1" "$2" "$3" && pempty "$1" "$2" "$4"; }
# s18root <name>: a run's runtime root, its repository clone and its state folder.
s18root() {
	local d=$S18/d-$1
	mkdir -p "$d/state/$1/node" "$S18/rec/$1"
	[ -d "$d/repos/$1" ] || { mkdir -p "$d/repos"; git clone -q "$tmp/remote.git" "$d/repos/$1"; }
}
# s18loop <name> [VAR=value...]: a real loop of o/<name> in the background (pid in $s18pid), the fake claude on PATH.
s18loop() {
	local n=$1; shift
	s18root "$n"
	env NOODLEBOT_DATA="$S18/d-$n" PATH="$bin:$PATH" SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		S18_REC="$S18/rec/$n" S18_STREAM="$stream" "$@" bash "$nb18/scheduler/loop.sh" "o/$n" >>"$S18/$n.loop.out" 2>&1 &
	s18pid=$!; pids+=("$s18pid")
}
# stoploop <pid>: the loop and (on exit) its session's group go.
stoploop() { kill "$1" 2>/dev/null; wait "$1" 2>/dev/null; }
nodefile() { echo "$S18/d-$1/state/$1/node/A01/profile"; }
# errorrun <root> <home> <profile> <repo>: a loop that must fail at its start; output in $S18/<repo>.out, status in $rrc.
errorrun() {
	timeout 30 env NOODLEBOT_DATA="$1" HOME="$2" PATH="$bin:$PATH" SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		SCHED_PROFILE="$3" bash "$nb18/scheduler/loop.sh" "o/$4" >"$S18/$4.out" 2>&1
	rrc=$?
}

echo "== S18-AC-3: with no setting the loop starts a node through the built-in anthropic profile"
s18loop none
pid=$s18pid
ok "S18-AC-3: with no setting the loop starts node A01" wait_until 20 test -s "$(nodefile none)"
ok "S18-AC-3: with no setting node/A01/profile holds anthropic" test "$(cat "$(nodefile none)" 2>/dev/null)" = anthropic
ok "S18-AC-3: with no setting the fake claude sees the built-in OAuth token" wait_until 20 pcheck "$S18/rec/none" 1 CLAUDE_CODE_OAUTH_TOKEN "$tok"
ok "S18-AC-3: with no setting the child has no endpoint and no auth token" pboth "$S18/rec/none" 1 ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN
stoploop "$pid"

echo "== S18-AC-3: SCHED_PROFILE=deepseek runs the node session through the configured profile"
s18loop ds SCHED_PROFILE=deepseek
pid=$s18pid
ok "S18-AC-3: SCHED_PROFILE=deepseek starts node A01 and writes node/A01/profile" wait_until 20 test -s "$(nodefile ds)"
ok "S18-AC-3: SCHED_PROFILE=deepseek records the profile deepseek in node/A01/profile" test "$(cat "$(nodefile ds)" 2>/dev/null)" = deepseek
ok "S18-AC-3: the session's fake claude sees the profile's endpoint" wait_until 20 pcheck "$S18/rec/ds" 1 ANTHROPIC_BASE_URL "$url"
ok "S18-AC-3: the session's fake claude sees the profile's credential" pcheck "$S18/rec/ds" 1 ANTHROPIC_AUTH_TOKEN "$key"
ok "S18-AC-3: the session's fake claude sees the profile's model alias" pcheck "$S18/rec/ds" 1 ANTHROPIC_MODEL 'deepseek-flash[1m]'
ok "S18-AC-3: the deepseek session sends no OAuth token" pempty "$S18/rec/ds" 1 CLAUDE_CODE_OAUTH_TOKEN
ok "S18-AC-3: the deepseek credential is in no argv or state file" sh -c "! grep -rqF -- '$key' '$S18/d-ds/state' 2>/dev/null && ! grep -qF -- '$key' '$S18/rec/ds/argv' 2>/dev/null"
stoploop "$pid"

echo "== S18-AC-2/S18-AC-3: an unknown profile or a missing credential stops the loop at its start, naming the profile"
errorrun "$S18/d-bad" "$home" nosuch bad
ok "S18-AC-2: an unknown profile name makes the loop exit 2" test "$rrc" = 2
ok "S18-AC-2: an unknown profile's message names it" grep -q nosuch "$S18/bad.out"
ok "S18-AC-2: an unknown profile starts nothing" test ! -e "$S18/d-bad/state/bad/node/A01/session.pid"
errorrun "$S18/d-nokey" "$home" nokey nokey
ok "S18-AC-2: a selected profile whose credential file is missing makes the loop exit 2" test "$rrc" = 2
ok "S18-AC-2: a missing credential's message names the profile nokey" grep -q nokey "$S18/nokey.out"
ok "S18-AC-2: a missing credential starts nothing" test ! -e "$S18/d-nokey/state/nokey/node/A01/session.pid"
# The built-in profile selected by name: its missing OAuth token is an error naming the profile too.
errorrun "$S18/d-nocred" "$nohome" anthropic nocred
ok "S18-AC-2: a loop whose selected profile (anthropic) lacks its credential exits 2 at its start" test "$rrc" = 2
ok "S18-AC-2: the missing-credential message names the selected profile anthropic" grep -qi anthropic "$S18/nocred.out"
ok "S18-AC-2: the credential-less loop starts nothing" test ! -e "$S18/d-nocred/state/nocred/node/A01/session.pid"

echo "== S18-AC-3: loops.sh start passes SCHED_PROFILE to each loop it starts"
l=$S18/loops
lhome=$l/home
lnb=$l/nb
mkdir -p "$lhome/.config/noodlebot" "$lnb/scheduler" "$l/bin"
printf 'o/alpha\no/beta\n' >"$lhome/.config/noodlebot/repos"
cp "$src/loops.sh" "$lnb/scheduler/loops.sh"
# The fake loop takes its lock and records its environment, then waits for STOP.
cat >"$lnb/scheduler/loop.sh" <<'EOT'
#!/bin/sh
name=${1#*/}
nb=$(cd "$(dirname "$0")/.." && pwd -P)
mkdir -p "$HOME/seen" "$nb/state/$name"
exec 9>"$nb/state/$name/loop.lock"
flock -n 9 || exit 1
env >"$HOME/seen/$name.env"
while [ ! -e "$HOME/STOP" ] && [ ! -e "$HOME/STOP-$name" ]; do sleep 0.2; done
EOT
chmod +x "$lnb/scheduler/loop.sh"
export NB_FIXTURE_SH=$src/testdata/lib/fixture.sh
cat >"$l/bin/tmux" <<'EOT'
#!/bin/sh
echo "$*" >>"$S18_TMUXLOG"
case $1 in
new | new-session)
	shift
	while [ $# -gt 0 ]; do case $1 in -d) shift ;; -s) shift 2 ;; *) break ;; esac; done
	. "$NB_FIXTURE_SH"
	fixture_start sh -c "$*" >/dev/null 2>&1 </dev/null &
	exit 0 ;;
esac
exit 1
EOT
chmod +x "$l/bin/tmux"
S18_TMUXLOG=$l/tmux.log; export S18_TMUXLOG
env NOODLEBOT_DATA="$lnb" HOME="$lhome" SCHED_PROFILE=deepseek PATH="$l/bin:$PATH" LOOPS_START_WAIT=10 LOOPS_STOP_WAIT=15 \
	timeout 30 sh "$lnb/scheduler/loops.sh" start >"$l/start.out" 2>&1
lrc=$?
ok "S18-AC-3: loops.sh start with SCHED_PROFILE=deepseek exits 0" test "$lrc" = 0
ok "S18-AC-3: loops.sh start starts the alpha loop" wait_until 10 test -s "$lhome/seen/alpha.env"
ok "S18-AC-3: loops.sh start starts the beta loop" wait_until 10 test -s "$lhome/seen/beta.env"
for n in alpha beta; do
	ok "S18-AC-3: loops.sh start passes SCHED_PROFILE=deepseek to the $n loop" grep -qx 'SCHED_PROFILE=deepseek' "$lhome/seen/$n.env"
done
touch "$lhome/STOP"

echo "== S18-AC-11/S18-AC-14: a limit-idle deepseek session is not resumed by an anthropic loop"
# A second fake claude for these runs only: each call records its argv, env and pwd under $S18_REC/<n>. A first fresh
# start writes out/node/A01 (so S04's resume path has work), the init line, waits for $S18_ARM, writes a rejected
# five-hour window that reset 300 s ago and stays alive (a limit-idle session). A resumed conversation (S06's path on
# the same profile; at head the cross-profile resume the guard must refuse) writes QUESTION.md and exits. A fresh start
# after the first writes QUESTION.md and exits: the restart the guard makes on the loop's selected profile.
binG=$S18/binG
mkdir -p "$binG"
cp "$bin/gh" "$binG/gh"
cat >"$binG/claude" <<'SH'
#!/bin/sh
rec=${S18_REC:?S18_REC} st=${S18_STATE:?S18_STATE} mode=${S18_MODE:?S18_MODE}
mkdir -p "$rec"
n=$(( $(cat "$rec/n" 2>/dev/null || echo 0) + 1 ))
printf '%s\n' "$n" >"$rec/n"
mkdir -p "$rec/$n"
for a in "$@"; do printf '%s\n' "$a"; done >"$rec/$n/argv"
env | sort >"$rec/$n/env"
pwd -P >"$rec/$n/pwd"
printf '%s\n' "$$" >"$rec/$n/pid"
sid= app= prev=
for a in "$@"; do
	case $prev in --resume) sid=$a ;; --append-system-prompt) app=$a ;; esac
	prev=$a
done
printf '%s' "$sid" >"$rec/$n/sid"
printf '%s' "$app" >"$rec/$n/append"
if [ -n "$sid" ]; then
	printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$sid"
	printf 'Q1: resumed\n' >"$st/node/A01/QUESTION.md"
	touch "$rec/resumed"
	exit 0
fi
if [ -e "$rec/up" ]; then
	printf '{"type":"system","subtype":"init","session_id":"sid-fresh-1"}\n'
	printf 'Q1: fresh\n' >"$st/node/A01/QUESTION.md"
	touch "$rec/fresh"
	exit 0
fi
mkdir -p out/node/A01 && printf 'brief\n' >out/node/A01/brief.md
printf '{"type":"system","subtype":"init","session_id":"sid-%s-1"}\n' "$mode"
touch "$rec/up"
while [ ! -e "$S18_ARM" ]; do sleep 0.1; done
r=$(( $(date +%s) - 300 ))
printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":1.0,"resetsAt":%s,"status":"rejected"}}}}\n' "$r" "$r"
touch "$rec/idle"
while :; do sleep 0.2; done
SH
chmod +x "$binG/claude"
# gval/gcheck/gempty: one variable of one call's recorded environment; ganth: the built-in profile's environment;
# gsid: the session id a call was resumed with; gresumed: how many calls were resumed (--resume in their argv);
# gs04: the call's system prompt is S04's resume section naming the usage-limit end.
gval() { awk -v k="$3" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$1/$2/env" 2>/dev/null; }
gcheck() { [ "$(gval "$1" "$2" "$3")" = "$4" ]; }
gempty() { [ -z "$(gval "$1" "$2" "$3")" ]; }
ganth() { gempty "$1" "$2" ANTHROPIC_BASE_URL && gempty "$1" "$2" ANTHROPIC_AUTH_TOKEN && gcheck "$1" "$2" CLAUDE_CODE_OAUTH_TOKEN "$tok"; }
gfreshanth() { [ -e "$1/fresh" ] && ganth "$1" 2; }
gsid() { cat "$1/$2/sid" 2>/dev/null; }
gresumed() { grep -lx -- '--resume' "$1"/*/argv 2>/dev/null | wc -l | tr -d ' '; }
gs04() { grep -q 'RESUMING AFTER A STOP' "$1/$2/append" 2>/dev/null && grep -qi 'last session ended: usage limit' "$1/$2/append" 2>/dev/null; }
# gprof <profile file> <name>: the file holds that profile; gcalln <record> <n>: the record has n calls yet;
# gstartprof <events.jsonl> <name>: the start events' profiles (space separated) are exactly that name;
# gstart1n <state dir>: "started A01 ... start 1 of 2" lines; gwhyn <state dir>: status lines naming A01 and both profiles.
gprof() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
gcalln() { local n; n=$(cat "$1/n" 2>/dev/null) || n=0; [ "${n:-0}" -ge "${2:-2}" ]; }
gstartprof() {
	python3 -I -c 'import json, sys
try:
    ev = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
except (OSError, ValueError):
    ev = []
print(" ".join(str(e.get("profile")) for e in ev if e.get("type") == "start"))' "$1" 2>/dev/null | grep -qx "$2"
}
gstart1n() { grep -cE 'started A01 .* start 1 of 2' "$1/status.log" 2>/dev/null; }
gwhyn() { awk 'tolower($0) ~ /a01/ && /deepseek/ && /anthropic/ { c++ } END { print c + 0 }' "$1/status.log" 2>/dev/null; }
# gone <pgid>: no live (non-zombie) process is in that group; goneold <pid>: the pid is a number above 1 and its group is gone.
gone() { ! ps -eo pgid=,stat= | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { f = 1 } END { exit !f }'; }
goneold() { [ -n "$1" ] && [ "$1" -gt 1 ] 2>/dev/null && gone "$1"; }
# gloop <name> [VAR=value...]: a loop of o/<name> over $S18/d-<name> with the guard fake on PATH (pid in gpid).
gloop() {
	local n=$1; shift
	env NOODLEBOT_DATA="$S18/d-$n" PATH="$binG:$bin:$PATH" SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		S18_REC="$S18/rec/$n" S18_STATE="$S18/d-$n/state/$n" S18_MODE="$n" S18_ARM="$S18/arm.$n" "$@" \
		bash "$nb18/scheduler/loop.sh" "o/$n" >>"$S18/$n.loop.out" 2>&1 &
	gpid=$!; pids+=("$gpid")
}
# failrest <name>: A02..A05 are held, so the runs are about A01 only.
failrest() { local i; for i in A02 A03 A04 A05; do mkdir -p "$S18/d-$1/state/$1/node/$i"; : >"$S18/d-$1/state/$1/node/$i/FAILED"; done; }
. "$src/testdata/lib/kill-own.sh"
extra_cleanup() {
	kill_own "$tmp" "$S18"/rec/*/*/pid
	local f
	for f in "$S18"/d-guard/state/guard/node/*/session.pid "$S18"/d-same/state/same/node/*/session.pid; do
		[ -e "$f" ] && kill_own "$tmp" "$f"
	done
	return 0
}

echo "== S18-AC-11: the same profile resumes a limit-idle conversation as S06 does"
s18root same
failrest same
sts=$S18/d-same/state/same
gloop same SCHED_PROFILE=deepseek
g=$gpid
ok "S18-AC-11: the deepseek loop starts A01 and the session records deepseek" wait_until 20 gprof "$(nodefile same)" deepseek
ok "S18-AC-11: the same-profile session is running" wait_until 20 test -e "$S18/rec/same/up"
: >"$S18/arm.same"
ok "S18-AC-11: the same-profile session goes limit-idle" wait_until 10 grep -q rejected "$sts/node/A01/session.jsonl"
ok "S18-AC-11: once the reset has passed, the same profile resumes the conversation (claude --resume)" wait_until 20 test -e "$S18/rec/same/resumed"
ok "S18-AC-11: the same-profile resume calls --resume once" test "$(gresumed "$S18/rec/same")" = 1
ok "S18-AC-11: the same-profile resume is on the session id of the log's last start" test "$(gsid "$S18/rec/same" 2)" = sid-same-1
ok "S18-AC-11: the same-profile resume's child sees the profile's endpoint" gcheck "$S18/rec/same" 2 ANTHROPIC_BASE_URL "$url"
ok "S18-AC-11: the same-profile resume's child sees the profile's credential" gcheck "$S18/rec/same" 2 ANTHROPIC_AUTH_TOKEN "$key"
ok "S18-AC-11: the same-profile resume uses no new start (starts stay 1)" test "$(cat "$sts/node/A01/starts" 2>/dev/null)" = 1
ok "S18-AC-11: one status line says the same-profile session was resumed after the usage limit" test "$(grep -c 'resuming session A01' "$sts/status.log" 2>/dev/null)" = 1
stoploop "$g"

echo "== S18-AC-14: with S08 and S18 alone a deepseek loop runs a node despite a persisted rejected Claude window"
s18root guard
failrest guard
stg=$S18/d-guard/state/guard
# Claude's persisted history: a rejected five-hour window, persisted by running usage.py with no setting first.
zo=$S18/d-guard/state/old/node/Z01
mkdir -p "$zo"
rj=$(($(date +%s) + 3600))
printf '{"type":"system","subtype":"init","session_id":"sid-claude-1"}\n' >"$zo/session.jsonl"
printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":1.0,"resetsAt":%s,"status":"rejected"}}}}\n' "$rj" "$rj" >>"$zo/session.jsonl"
printf 'anthropic\n' >"$zo/profile"
env -u SCHED_PROFILE python3 -I "$nb18/scheduler/usage.py" --state-root "$S18/d-guard/state" >"$S18/old-usage.out" 2>&1
ok "S18-AC-14: the persisted Claude history holds a rejected five-hour window" grep -q '^hold: five-hour window rejected' "$S18/old-usage.out"
gloop guard SCHED_PROFILE=deepseek
g1=$gpid
ok "S18-AC-14: the deepseek loop starts and runs node A01 despite the persisted rejected Claude window" wait_until 20 test -s "$(nodefile guard)"
ok "S18-AC-14: the deepseek loop is not held by the Claude history (no throttle line)" test -z "$(grep 'throttle engaged' "$stg/status.log" 2>/dev/null)"
ok "S18-AC-14: the deepseek session records its profile in node/A01/profile" gprof "$(nodefile guard)" deepseek
ok "S18-AC-14: the deepseek session's start event carries profile deepseek" wait_until 10 gstartprof "$stg/node/A01/events.jsonl" deepseek
ok "S18-AC-14: the deepseek session's child sees the profile's endpoint" wait_until 10 gcheck "$S18/rec/guard" 1 ANTHROPIC_BASE_URL "$url"
ok "S18-AC-14: the deepseek session's child sees the profile's credential" wait_until 10 gcheck "$S18/rec/guard" 1 ANTHROPIC_AUTH_TOKEN "$key"
stoploop "$g1"
oldpid=$(cat "$stg/node/A01/session.pid" 2>/dev/null)
ok "S18-AC-14: the deepseek session survives the loop restart that changes the profile" test -n "$oldpid"
: >"$S18/arm.guard"
ok "S18-AC-14: the deepseek session goes limit-idle" wait_until 10 grep -q rejected "$stg/node/A01/session.jsonl"
# The Claude rejection would hold an anthropic loop (every profile merges with no setting), so it is released before
# the switch; the subject here is the cross-profile resume.
rm -rf "$S18/d-guard/state/old" "$S18/d-guard/state/usage.json"
gloop guard SCHED_PROFILE=anthropic
g2=$gpid
ok "S18-AC-11/S18-AC-14: the anthropic loop's resume pass reaches the limit-idle deepseek session (a second call)" wait_until 10 gcalln "$S18/rec/guard" 2
wait_ticks 2 "$stg"
ok "S18-AC-11: a limit-idle session recorded on deepseek is not resumed when the loop selects anthropic (no --resume)" test "$(gresumed "$S18/rec/guard")" = 0
ok "S18-AC-11: the cross-profile session is stopped as a limit exit (its start given back)" grep -qE 'session A01 stopped by the usage limit .*start not counted' "$stg/status.log" 2>/dev/null
ok "S18-AC-11: the cross-profile session's old process group is gone" goneold "$oldpid"
ok "S18-AC-11: the node is restarted fresh on anthropic (a start without --resume)" test -e "$S18/rec/guard/fresh"
ok "S18-AC-11: the fresh start runs on the built-in profile (the OAuth token, no deepseek endpoint or credential)" gfreshanth "$S18/rec/guard"
ok "S18-AC-11: the fresh start is S04's resume path: the worktree resume prompt names the usage-limit end" gs04 "$S18/rec/guard" 2
ok "S18-AC-11: the fresh start is recorded as start 1 of 2 after the old start was given back" test "$(gstart1n "$stg")" = 2
ok "S18-AC-11: one status-log line says why: it names the session and the two profiles" test "$(gwhyn "$stg")" = 1
ok "S18-AC-14: the deepseek loop refuses the cross-profile resume after the profile switch (no --resume)" test "$(gresumed "$S18/rec/guard")" = 0
ok "S18-AC-14: after the refusal a fresh anthropic session runs the node, not the deepseek conversation" test -e "$S18/rec/guard/fresh"
stoploop "$g2"
loop_end
