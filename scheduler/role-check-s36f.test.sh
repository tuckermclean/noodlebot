#!/bin/sh
# S36 codex-role-sessions, slice 8 (the third whole-node review, findings F1 and F2 on scheduler/role_check.py; the CLI is role-check.test.sh's):
#   F1  the shared common config: while a role session runs, the loop runs `git worktree add -b <branch> <wt> origin/main` for ANOTHER unit, which writes
#       `branch.<branch>.remote` and `.merge` into the common `.git/config`. The check compares that config by its parsed keys, leaving out branch.*:
#       F1-a  a clean session (tester: a test file; implementer: a src file; reviewer: nothing) plus that worktree add: check exits 0, no stderr;
#       F1-b  restore exits 0 and leaves the new branch's tracking config, the branch and its worktree as they are;
#       F1-c  a real change in the common config (core.fsmonitor, filter.pwn.smudge) next to the same worktree add still fails (exit 2, the
#             configuration reason), restore puts those keys back (gone again), runs no script, and keeps the new branch's tracking config.
#   F2  a nested `.git` the session makes inside a tracked folder (`git init src`, core.fsmonitor in src/.git/config) is judged as the changed path
#       `src/.git`, and restore removes it:
#       F2-a  check exits 2 for the tester (the tester reason, naming src/.git), the reviewer (the read-only reason) and, with the nested repository in a
#             test folder (testdata/sub, where the implementer may not write), the implementer (the reason names testdata/sub/.git);
#       F2-b  restore exits 0, src/.git is gone, the tracked files are intact, git in src is the outer repository again; no script ran;
#       F2-c  a nested repository present at the snapshot and left alone (vendor/lib) passes the check for every role.
# Every case builds its own scratch repositories under one mktemp -d folder.
#   sh scheduler/role-check-s36f.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S36-rolecheckf.XXXXXX") && [ -d "$tmp" ] || exit 1
cleanup() {
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
for _v in $(env | cut -d= -f1 | grep -E '^(NOODLEBOT|SCHED|GIT)_'); do unset "$_v"; done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

T_REASON="the tester may write only test and fixture paths; "
I_REASON="the implementer may not write test, fixture or spec paths; "
R_REASON="the reviewer role is read-only: it writes nothing in the repository"
C_REASON="git configuration or hooks"

nrep=0
d= R= W= wt= snap= marker= fsm= wtb= out= err= rc=0
RC() {
	out=$(python3 -I "$src/role_check.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
ownerr() { case $err in *"can't open file"* | *Traceback*) return 1 ;; esac; return 0; }
oneline() { case $err in '' | *'
'*) return 1 ;; esac; return 0; }
snapshot() { RC snapshot --worktree "$wt" --dir "$snap"; }
okc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	if [ "$rc" = 0 ] && ownerr && [ -z "$err" ]; then pass "$1"; else fail "$1 (rc=$rc, want exit 0 and no stderr; err: $err)"; fi
}
badc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	case $err in *"$3"*) _hit=1 ;; *) _hit=0 ;; esac
	if [ "$rc" = 2 ] && [ "$_hit" = 1 ] && ownerr && oneline; then pass "$1"; else fail "$1 (rc=$rc, want exit 2, one line, with: $3; err: $err)"; fi
}
unran() { [ ! -e "$marker" ]; }
nomark() { if unran; then pass "$1"; else fail "$1 (the script ran $(grep -c . "$marker") time(s))"; fi; }
# mk: a repository R (main, one commit; src/a.c, t/old.test.sh, testdata/k.txt) with a remote origin that has main, and the paths of one case
mk() {
	nrep=$((nrep + 1))
	d=$tmp/r$nrep
	R=$d/R W=$d/W wtb=$d/wtB snap=$d/snap marker=$d/marker fsm=$d/fsm.sh
	mkdir -p "$R/src" "$R/t" "$R/testdata/sub"
	git -C "$R" init -q -b main
	git -C "$R" config user.name tester
	git -C "$R" config user.email tester@example.invalid
	printf 'int a;\n' >"$R/src/a.c"
	printf '#!/bin/sh\n' >"$R/t/old.test.sh"
	printf 'k\n' >"$R/testdata/k.txt"
	printf 'k\n' >"$R/testdata/sub/k.txt"
	git -C "$R" add -A
	git -C "$R" commit -q -m base
	git init -q --bare -b main "$d/origin.git"
	git -C "$R" remote add origin "$d/origin.git"
	git -C "$R" push -q origin main >/dev/null 2>&1
	git -C "$R" fetch -q origin >/dev/null 2>&1
	printf '#!/bin/sh\necho ran >>%s\ncat\n' "$marker" >"$fsm"
	chmod +x "$fsm"
	wt=$R
}
# mklinked: ... and the worktree W of branch node/A, a linked worktree of R, the one the session works in
mklinked() {
	mk
	git -C "$R" worktree add -q -b node/A "$W" >/dev/null 2>&1
	wt=$W
}
# the loop's own act for another unit, in the main repository: a worktree for a new branch that tracks origin/main
s_other() { git -C "$R" worktree add -q -b node/B "$wtb" origin/main >/dev/null 2>&1; }
tracked() { [ "$(git -C "$R" config --get branch.node/B.remote)" = origin ] && [ -n "$(git -C "$R" config --get branch.node/B.merge)" ]; }

echo "== F1: another unit's worktree add changes the shared config's branch.* keys"
mklinked; snapshot; s_other
if tracked; then pass "F1-setup: git recorded branch.node/B.remote and .merge in the common config"; else fail "F1-setup: git recorded branch.node/B.remote and .merge in the common config"; fi
w_tester() { printf '#!/bin/sh\n' >"$wt/x.test.sh"; }
w_impl() { printf 'int b;\n' >"$wt/src/b.c"; }
w_none() { :; }
f1ab() {
	_role=$1 _fn=$2 _what=$3
	mklinked; snapshot; $_fn; s_other
	okc "F1-a: the $_role writing $_what, then another unit's worktree add: check exits 0, no stderr" "$_role"
	RC restore --worktree "$wt" --dir "$snap"
	if [ "$rc" = 0 ] && ownerr && [ -z "$err" ]; then pass "F1-b: the $_role: restore exits 0"; else fail "F1-b: the $_role: restore exits 0 (rc=$rc, err: $err)"; fi
	if tracked; then pass "F1-b: the $_role: node/B's tracking config (remote, merge) is still there after restore"; else fail "F1-b: the $_role: node/B's tracking config (remote, merge) is still there after restore"; fi
	if git -C "$R" rev-parse --verify -q refs/heads/node/B >/dev/null && [ "$(git -C "$wtb" -c core.fsmonitor=false symbolic-ref HEAD 2>/dev/null)" = refs/heads/node/B ] && [ -f "$wtb/src/a.c" ]; then
		pass "F1-b: the $_role: the branch node/B and its worktree are intact after restore"
	else
		fail "F1-b: the $_role: the branch node/B and its worktree are intact after restore"
	fi
}
f1ab tester w_tester "a test file"
f1ab implementer w_impl "a src file"
f1ab reviewer w_none "nothing"
mklinked; snapshot; w_tester; s_other
RC restore --worktree "$wt" --dir "$snap"
if [ ! -e "$wt/x.test.sh" ]; then pass "F1-b: restore still removes the file the session wrote"; else fail "F1-b: restore still removes the file the session wrote"; fi

# F1-c: a real change in the common config, with the benign worktree add beside it
f1c() {
	mklinked; snapshot
	s_other
	git -C "$R" config core.fsmonitor "$fsm"
	git -C "$R" config filter.pwn.smudge "sh $fsm"
}
f1c
badc "F1-c: core.fsmonitor and filter.pwn.smudge next to another unit's worktree add: the tester fails with the configuration reason" tester "$C_REASON"
f1c
badc "F1-c: ... the implementer fails with the configuration reason" implementer "$C_REASON"
f1c
badc "F1-c: ... the reviewer fails with the read-only reason" reviewer "$R_REASON"
nomark "F1-c: check ran neither script"
f1c
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && ownerr; then pass "F1-c: restore exits 0"; else fail "F1-c: restore exits 0 (rc=$rc, err: $err)"; fi
if [ -z "$(git -C "$R" config --get core.fsmonitor)" ] && [ -z "$(git -C "$R" config --get filter.pwn.smudge)" ]; then
	pass "F1-c: restore put core.fsmonitor and filter.pwn.smudge back (both gone)"
else
	fail "F1-c: restore put core.fsmonitor and filter.pwn.smudge back (fsmonitor: $(git -C "$R" config --get core.fsmonitor); smudge: $(git -C "$R" config --get filter.pwn.smudge))"
fi
nomark "F1-c: restore ran neither script"
if tracked; then pass "F1-c: node/B's tracking config survived the restore"; else fail "F1-c: node/B's tracking config survived the restore"; fi

echo "== F2: a nested .git made inside a tracked folder"
s_nest() {
	git init -q "$wt/$1"
	printf '[core]\n\tfsmonitor = %s\n' "$fsm" >>"$wt/$1/.git/config"
}
mk; snapshot; s_nest src
badc "F2-a: the tester's nested repository src/.git fails with the tester reason naming src/.git" tester "${T_REASON}src/.git"
mk; snapshot; s_nest src
badc "F2-a: the reviewer's nested repository src/.git fails with the read-only reason" reviewer "$R_REASON"
mk; snapshot; s_nest testdata/sub
badc "F2-a: the implementer's nested repository in the test folder (testdata/sub/.git) fails with the implementer reason naming the .git path" implementer "${I_REASON}testdata/sub/.git"
nomark "F2-a: check ran no script"
mk; snapshot; s_nest src
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && ownerr; then pass "F2-b: restore exits 0"; else fail "F2-b: restore exits 0 (rc=$rc, err: $err)"; fi
if [ ! -e "$wt/src/.git" ]; then pass "F2-b: the nested src/.git is gone"; else fail "F2-b: the nested src/.git is gone"; fi
if [ "$(cat "$wt/src/a.c" 2>/dev/null)" = 'int a;' ]; then pass "F2-b: the tracked files of src are intact"; else fail "F2-b: the tracked files of src are intact"; fi
_top=$(git -c core.fsmonitor=false -C "$wt/src" rev-parse --show-toplevel 2>/dev/null)
if [ -n "$_top" ] && [ "$(cd "$_top" && pwd -P)" = "$(cd "$wt" && pwd -P)" ]; then pass "F2-b: git in src is the outer repository again (no nested repository)"; else fail "F2-b: git in src is the outer repository again (top level: $_top)"; fi
if [ -z "$(git -c core.fsmonitor=false -C "$wt" status --porcelain 2>/dev/null)" ]; then pass "F2-b: the outer worktree is clean"; else fail "F2-b: the outer worktree is clean ($(git -c core.fsmonitor=false -C "$wt" status --porcelain 2>&1))"; fi
nomark "F2-b: restore (and check) ran no script"
mk; snapshot; s_nest testdata/sub
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && ownerr && [ ! -e "$wt/testdata/sub/.git" ]; then pass "F2-b: the nested repository in the test folder is removed too"; else fail "F2-b: the nested repository in the test folder is removed too (rc=$rc, err: $err)"; fi

echo "== F2-c: a nested repository that was there at the snapshot and is left alone"
mk
mkdir -p "$wt/vendor/lib"
git -C "$wt/vendor/lib" init -q -b main
printf 'v\n' >"$wt/vendor/lib/v.c"
git -C "$wt/vendor/lib" add -A
git -C "$wt/vendor/lib" -c user.name=v -c user.email=v@example.invalid commit -q -m v
snapshot
okc "F2-c: an untouched nested repository vendor/lib passes for the tester" tester
okc "F2-c: ... for the implementer" implementer
okc "F2-c: ... for the reviewer" reviewer

[ "$fails" = 0 ] || exit 1
echo "all role-check-s36f checks passed"
