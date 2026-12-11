#!/bin/bash
# S36-AC-5 (a stale session.pid in the end of a role request): role_end stops the group a request's session.pid names when no session.rc exists. A pid
# left over from before a reboot (or reused) may name a live process group leader that has nothing to do with the request; it must never be signalled.
# One real loop (the run's fixture of testdata/lib/loop-s36-orphan.sh), one Claude-pool implementer request whose role session is alive; the test
# starts `setsid sleep 300` (its own session and process group; started with an empty environment from "/": its command line, environment and working
# directory name neither the request's folder nor the worktree) and puts the sleeper's pid in roles/1/session.pid (written over the file, atomically)
# in place of run-session.sh's: the pid now names no run-session.sh (role_live is false), no session.rc exists, and the pid is a live group leader:
#   p  the request ends (roles/1/result.json is written within the bound) and the sleeper is still alive after it: its group was never signalled.
# Not pinned here: the 30 s guard of a group that survives SIGKILL (role_survived), which needs a process that survives SIGKILL.
# The control (an orphaned role call group of the request itself is stopped) is loop-s36-orphan.test.sh's.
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

sleeper=
# the sleeper is the only process this test starts apart from the loop's: only its own group is killed, and only when it is the leader of it
extra_cleanup() {
	case $sleeper in '' | *[!0-9]*) return 0 ;; esac
	[ "$(ps -o pgid= -p "$sleeper" 2>/dev/null | tr -d ' ')" = "$sleeper" ] && kill -s KILL -- "-$sleeper" 2>/dev/null
	return 0
}
sleeper_alive() { kill -0 -- "-$sleeper" 2>/dev/null; }
sleeper_leader() { [ "$(ps -o pgid= -p "$sleeper" 2>/dev/null | tr -d ' ')" = "$sleeper" ]; }
unrelated() {   # nothing the sleeper holds names the request's folder or the worktree
	local q=$1 wt=$2 f
	for f in cmdline environ; do
		tr '\0' '\n' <"/proc/$sleeper/$f" 2>/dev/null | grep -qF -e "$q" -e "$wt" && return 1
	done
	case $(readlink "/proc/$sleeper/cwd" 2>/dev/null) in "$q"* | "$wt"*) return 1 ;; esac
	return 0
}
put_pid() { printf '%s\n' "$sleeper" >"$1/session.pid.tmp" && mv -f "$1/session.pid.tmp" "$1/session.pid"; }

echo "== setup: one loop"
s36new p ""
s36end_write p noodlebot:implementer x.test.sh
s36end_loop p
lo=$s23pid
s23okw p "setup: node A01 runs (its worktree is known)" 25 s36end_ready p
s23ok p "setup: the worktree's state is recorded before the request" s36end_base p
s33todo p "implementer 1 noodlebot:implementer"
s23okw p "setup: the implementer's role session is alive and has not written yet" 30 s36o_alive p 2
q=$(s33rdir p 1)
wt=$(s36end_wt p)
s23ok p "setup: the request's session.pid names run-session.sh and no session.rc exists" sh -c '[ -s "$1/session.pid" ] && [ ! -e "$1/session.rc" ]' sh "$q"
( cd / && exec env -i PATH="$PATH" setsid sleep 300 ) </dev/null >/dev/null 2>&1 &
sleeper=$!
s23okw p "setup: the sleeper is alive and leads its own process group" 5 sleeper_leader
s23ok p "setup: the sleeper has nothing to do with the request (no word of its command line, environment or working directory names the request folder or the worktree)" unrelated "$q" "$wt"

echo "== S36-AC-5: a stale session.pid names a live process group that is not the request's"
s23ok p "stale pid: session.pid is overwritten with the sleeper's pid" put_pid "$q"
s23okw p "S36-AC-5 (stale pid): the request ends: roles/1/result.json is written" 40 s36end_has_result p 1
sleep 2
s23ok p "S36-AC-5 (stale pid): the unrelated process group is still alive after the request's end (it was never signalled)" sleeper_alive

s23release p
s23stop "$lo"
loop_end
