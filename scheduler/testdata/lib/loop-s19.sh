# Shared by loop-s19*.test.sh (bash; source it after loop-prelude.sh: . "$src/testdata/lib/loop-s19.sh").
# The end-to-end fixture of S19 (failover and recovery): loop-t06.sh (every t6* name; its header has them) plus
#   - a remote of its own whose main has the one node N01 (a loop of this file starts one unit, so "one line a streak" counts one),
#   - turn.py wrapped: each call is logged to $T06/turn.log ("<arguments>") and then turn_real.py runs, so that "no turn was taken"
#     is a call log with no ask and no took on the loop's root,
#   - a stand-in session whose command line is the real one's (run-session.sh <worktree> <dir> "/fake:node <ID>"), which a
#     restarted loop recognises as its unit's running session.
#   s19profile NAME [KEY=VALUE...] / s19profile_nocred NAME [...]   t6profile / t6profile_nocred with a BASE_URL (the real backend's
#                                     preflight wants one); t6key NAME makes the missing credential
#   s19loop ROOT NAME [VAR=value...]  t6loop on the one-node remote, SCHED_MAX=1 (the fake harness)
#   s19exit ROOT NAME [VAR=value...]  the loop of o/NAME with the real backend (SCHED_HARNESS unset, the fake claude of the fixture),
#                                     its exit status written to $T06/NAME.rc when it ends; s19rc NAME prints it (nothing: still running)
#   s19unit ROOT NAME ID              the unit's state folder
#   s19first NAME ID                  the profile the fake harness's first start of the unit ran under ("-": none, "" : no start)
#   s19lastprof DIR                   the profile of the last line of DIR/profiles ("<time> <profile>")
#   s19turns ROOT                     how many turn.py ask or took calls the loops of ROOT made
#   s19clause ROOT NAME ID            report.py's start clause for the unit (--clause, as status.sh runs it)
#   s19live ROOT NAME ID PROFILE      a stand-in running session of the unit under PROFILE (pid in $t6live_pid)
#   s19stop PID                       kill a loop and wait (8 s at most) until it is gone

s19remote=$T06/remote1.git
s19w=$T06/work1
git init -q -b main "$s19w" && mkdir -p "$s19w/docs"
printf 'nodes:\n  - {id: N01, name: first, deps: []}\n' >"$s19w/docs/graph.yaml"
git -C "$s19w" add -A && git -C "$s19w" -c user.name=t -c user.email=t@t commit -q -m init
git clone -q --bare "$s19w" "$s19remote"

mv "$nb06/scheduler/turn.py" "$nb06/scheduler/turn_real.py"
cat >"$nb06/scheduler/turn.py" <<'EOT'
#!/usr/bin/env python3
# The S19 fixture's turn.py: logs each call's arguments to $T06/turn.log, then runs turn_real.py in this interpreter.
import os
import runpy
import sys

try:
    with open(os.path.join(os.environ.get("T06", "/nonexistent"), "turn.log"), "a") as f:
        f.write("%s\n" % " ".join(sys.argv[1:]))
except OSError:
    pass
here = os.path.dirname(os.path.realpath(__file__))
sys.argv[0] = os.path.join(here, "turn_real.py")
runpy.run_path(sys.argv[0], run_name="__main__")
EOT
chmod +x "$nb06/scheduler/turn.py"

s19profile() { local n=$1; shift; t6profile "$n" BASE_URL=http://profile.invalid "$@"; }
s19profile_nocred() { local n=$1; shift; t6profile_nocred "$n" BASE_URL=http://profile.invalid "$@"; }
s19loop() {
	local root=$1 n=$2
	shift 2
	mkdir -p "$root/repos"
	[ -d "$root/repos/$n" ] || git clone -q "$s19remote" "$root/repos/$n"
	t6loop "$root" "$n" SCHED_MAX=1 "$@"
}
s19exit() {
	local root=$1 n=$2
	shift 2
	mkdir -p "$root/repos" "$root/state/$n/node"
	[ -d "$root/repos/$n" ] || git clone -q "$s19remote" "$root/repos/$n"
	T6LOGS="$T6LOGS $root/state/$n/status.log"
	( env -u SCHED_HARNESS NOODLEBOT_DATA="$root" PATH="$bin06:$PATH" T06="$T06" SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		"$@" bash "$nb06/scheduler/loop.sh" "o/$n" >>"$T06/$n.out" 2>&1 </dev/null
	  echo $? >"$T06/$n.rc" ) &
	pids+=("$!")
}
s19rc() { cat "$T06/$1.rc" 2>/dev/null; }
s19unit() { printf '%s\n' "$1/state/$2/node/$3"; }
s19first() { grep -E " start [^ ]*/state/$1/node/$2 " "$T06/$1.calls" 2>/dev/null | head -n 1 | awk '{print $4}'; }
s19lastprof() { tail -n 1 "$1/profiles" 2>/dev/null | awk '{print $2}'; }
s19turns() { local c; c=$(grep -cE "^(ask|took) .*--root $1( |\$)" "$T06/turn.log" 2>/dev/null); echo "${c:-0}"; }
s19clause() { env PATH="$bin06:$PATH" python3 -I "$nb06/scheduler/report.py" --repo "o/$2" --state "$1/state/$2" --clause "$3" 2>/dev/null | head -n 1; }
s19live() {
	local d=$1/state/$2/node/$3
	mkdir -p "$d" "$1/worktrees/$2/$3"
	printf '%s\n' "$4" >"$d/profile"
	sh "$bin06/run-session.sh" "$1/worktrees/$2/$3" "$d" "/fake:node $3" &
	t6live_pid=$!
	pids+=("$t6live_pid")
	printf '%s\n' "$t6live_pid" >"$d/session.pid"
	wait_until 5 grep -q "node $3" "/proc/$t6live_pid/cmdline"
}
_s19gone() { local st; st=$(sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | cut -c1); [ -z "$st" ] || [ "$st" = Z ]; }
s19stop() {
	kill "$1" 2>/dev/null
	wait_until 8 _s19gone "$1"
}
# s19rec ROOT PROFILE REGEX: the profile's entry of the capacity record (state/capacities.json) has a text that matches REGEX
s19rec() { python3 -I -c 'import json, re, sys
try:
    e = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]
except Exception:
    sys.exit(1)
sys.exit(0 if re.search(sys.argv[3], json.dumps(e)) else 1)' "$1/state/capacities.json" "$2" "$3"; }
