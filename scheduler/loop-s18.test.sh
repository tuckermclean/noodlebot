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

loop_end
