#!/bin/bash
# S36-AC-5 (a stale session.pid, rework R3): role_end stops only the group of a request's own session. A stale or reused pid in session.pid may
# name a LIVE process group leader that merely looks like the request: it is not run-session.sh (that one is gone or a zombie once its group is an
# orphan), and what it holds must not match the request's folder or the worktree except as a whole path (the path itself or a path under it; a
# sibling such as <worktree>-spec, or a folder whose name extends the request's, e.g. roles/12 for roles/1, is another path).
# One real loop (the run's fixture of testdata/lib/loop-s36-orphan.sh), three Claude-pool implementer requests whose role sessions are alive; the
# test starts three `setsid` leaders and overwrites each request's session.pid (atomically) with one of their pids:
#   a  a leader whose working directory is the request's worktree (empty environment)
#   b  a leader with working directory "/" whose environment holds X=<worktree>-spec/x (a sibling of the worktree)
#   c  a leader with working directory "/" whose command line has an argument <request folder>2 (a folder whose name extends the request's)
# For each: the request ends (roles/<n>/result.json within the bound) and the leader's group is still alive after it (it was never signalled).
# The control (an orphaned role call group of the request itself is stopped) is loop-s36-orphan.test.sh's; the unrelated group of a stale pid
# whose cwd, environment and command line name nothing of the request is loop-s36-pid.test.sh's.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset TMUX
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S36" && S23=$tmp/S36 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"
. "$src/testdata/lib/loop-s36-end.sh"
. "$src/testdata/lib/loop-s36-kill.sh"
. "$src/testdata/lib/loop-s36-orphan.sh"

sl_a= sl_b= sl_c=
# the leaders are the only processes this test starts apart from the loop's: only their own groups are killed, and only when each leads its own
extra_cleanup() {
	local s
	for s in $sl_a $sl_b $sl_c; do
		case $s in '' | *[!0-9]*) continue ;; esac
		[ "$(ps -o pgid= -p "$s" 2>/dev/null | tr -d ' ')" = "$s" ] && kill -s KILL -- "-$s" 2>/dev/null
	done
	return 0
}
leader() { [ "$(ps -o pgid= -p "$1" 2>/dev/null | tr -d ' ')" = "$1" ]; }
alive() { kill -0 -- "-$1" 2>/dev/null; }
cwd_is() { [ "$(readlink "/proc/$1/cwd" 2>/dev/null)" = "$(cd "$2" && pwd -P)" ]; }
has_env() { tr '\0' '\n' <"/proc/$1/environ" 2>/dev/null | grep -qxF -- "$2"; }
has_arg() { tr '\0' '\n' <"/proc/$1/cmdline" 2>/dev/null | grep -qxF -- "$2"; }
put_pid() { printf '%s\n' "$1" >"$2/session.pid.tmp" && mv -f "$2/session.pid.tmp" "$2/session.pid"; }

echo "== setup: one loop"
s36new p ""
s36end_write p noodlebot:implementer x.test.sh
s36end_loop p
lo=$s23pid
s23okw p "setup: node A01 runs (its worktree is known)" 25 s36end_ready p
s23ok p "setup: the worktree's state is recorded before the requests" s36end_base p
s33todo p "implementer 1 noodlebot:implementer" "implementer 1 noodlebot:implementer" "implementer 1 noodlebot:implementer"
s23okw p "setup: the role session of request 1 is alive and has not written yet" 30 s36o_alive p 2
s23okw p "setup: the role session of request 2 is alive and has not written yet" 30 s36o_alive p 3
s23okw p "setup: the role session of request 3 is alive and has not written yet" 30 s36o_alive p 4
wt=$(s36end_wt p)
q1=$(s33rdir p 1) q2=$(s33rdir p 2) q3=$(s33rdir p 3)
s23ok p "setup: every request's session.pid names its run-session.sh and no session.rc exists" sh -c 'for q; do [ -s "$q/session.pid" ] && [ ! -e "$q/session.rc" ] || exit 1; done' sh "$q1" "$q2" "$q3"
( cd "$wt" && exec env -i PATH="$PATH" setsid sleep 300 ) </dev/null >/dev/null 2>&1 &
sl_a=$!
( cd / && exec env -i PATH="$PATH" "X=${wt}-spec/x" setsid sleep 300 ) </dev/null >/dev/null 2>&1 &
sl_b=$!
( cd / && exec env -i PATH="$PATH" setsid sh -c 'sleep 300; :' sh "${q3}2" ) </dev/null >/dev/null 2>&1 &
sl_c=$!
s23okw p "setup: leader a is alive and leads its own process group" 5 leader "$sl_a"
s23okw p "setup: leader b is alive and leads its own process group" 5 leader "$sl_b"
s23okw p "setup: leader c is alive and leads its own process group" 5 leader "$sl_c"
s23okw p "setup: leader a's working directory is the worktree" 5 cwd_is "$sl_a" "$wt"
s23okw p "setup: leader b's environment holds X=<worktree>-spec/x" 5 has_env "$sl_b" "X=${wt}-spec/x"
s23okw p "setup: leader c's command line has the argument <request 3's folder>2" 5 has_arg "$sl_c" "${q3}2"

echo "== S36-AC-5: stale session.pids name live leaders that only look like the requests' own"
s23ok p "setup: request 1's session.pid is overwritten with leader a's pid" put_pid "$sl_a" "$q1"
s23ok p "setup: request 2's session.pid is overwritten with leader b's pid" put_pid "$sl_b" "$q2"
s23ok p "setup: request 3's session.pid is overwritten with leader c's pid" put_pid "$sl_c" "$q3"
s23okw p "S36-AC-5 (stale pid, cwd is the worktree): the request ends: roles/1/result.json is written" 40 s36end_has_result p 1
s23okw p "S36-AC-5 (stale pid, environment names <worktree>-spec): the request ends: roles/2/result.json is written" 40 s36end_has_result p 2
s23okw p "S36-AC-5 (stale pid, argument names <folder>2): the request ends: roles/3/result.json is written" 40 s36end_has_result p 3
sleep 2
s23ok p "S36-AC-5 (stale pid, cwd is the worktree): the live leader's group is still alive after the request's end (it was never signalled)" alive "$sl_a"
s23ok p "S36-AC-5 (stale pid, environment names <worktree>-spec): the live leader's group is still alive after the request's end" alive "$sl_b"
s23ok p "S36-AC-5 (stale pid, argument names <folder>2): the live leader's group is still alive after the request's end" alive "$sl_c"

s23release p
s23stop "$lo"
loop_end
