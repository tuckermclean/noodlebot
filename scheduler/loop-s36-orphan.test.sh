#!/bin/bash
# S36-AC-5 (a role session whose run-session.sh alone is killed): SIGKILL to run-session.sh's pid, not to its process group, leaves the role call
# (a child, in the same group) alive and no session.rc. The loop ends the request once run-session.sh is gone (role_end); the group is stopped
# BEFORE the worktree is checked, so a surviving child cannot write after the clean check. One real loop (the fake gh and the fake claude of
# testdata/lib/loop-s36-orphan.sh, which extends loop-s36-kill.sh's: its role call stays alive and writes x.test.sh, a path the implementer may not
# write, only once the test says so, i.e. after the loop has ended the request; the run's fixture of testdata/lib/loop-s36.sh), one Claude-pool
# implementer request:
#   o  when roles/1/result.json is written no process of the old group is alive; after the role call is told to write, x.test.sh never lands in the
#      worktree, still no process of the group is alive, and the worktree is as it was before the request.
# The folder is under $tmp/S36.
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

wt_file_gone() { local wt; wt=$(s36end_wt "$1"); [ -n "$wt" ] && [ -d "$wt" ] && [ ! -e "$wt/$2" ]; }
no_group() { ! s36o_group_alive "$1" "$2"; }
after_late() {   # the role call is told to write; a plain wait that is long enough for it to do so
	s36o_late "$1"
	sleep 4
}

echo "== setup: one loop"
s36new o ""
s36end_write o noodlebot:implementer x.test.sh
s36end_loop o
lo=$s23pid
s23okw o "setup: node A01 runs (its worktree is known)" 25 s36end_ready o
s23ok o "setup: the worktree's state is recorded before the request" s36end_base o
s33todo o "implementer 1 noodlebot:implementer"
s23okw o "setup: the implementer's role session is alive and has not written yet" 30 s36o_alive o 2
s23ok o "setup: the request's session.pid names run-session.sh and no session.rc exists" sh -c '[ -s "$1/session.pid" ] && [ ! -e "$1/session.rc" ]' sh "$(s33rdir o 1)"

echo "== S36-AC-5: run-session.sh alone is killed; the role call survives in its group"
s23ok o "setup: SIGKILL to run-session.sh's pid only" s36o_kill_rs o 1
s23okw o "S36-AC-5 (orphan): the request ends: roles/1/result.json is written" 40 s36end_has_result o 1
s23ok o "S36-AC-5 (orphan): when the result is written no process of the old group is alive (the loop stopped the group before the check)" no_group o 1
after_late o
s23ok o "S36-AC-5 (orphan): the role call, told to write after the end, left no x.test.sh in the worktree" wt_file_gone o x.test.sh
s23ok o "S36-AC-5 (orphan): ... and no process of the old group is alive" no_group o 1
s23ok o "S36-AC-5 (orphan): ... and the worktree is as it was before the request" s36end_same o

s23release o
s23stop "$lo"
loop_end
