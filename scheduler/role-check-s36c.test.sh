#!/bin/sh
# S36 codex-role-sessions, slice 6 (the `.git` pointer of a linked worktree; the CLI is role-check.test.sh's, slice 5's is role-check-s36b.test.sh's).
# A linked worktree's `.git` is a FILE (`gitdir: <the worktree's own git directory>`) and role_check.py runs every git command through it. The contract:
#   snapshot saves the bytes of the worktree's `.git` entry when it is a file (a `.git` folder: nothing to save);
#   check compares the `.git` file BEFORE any git command (read directly): a difference, or a missing file, is a violation, exit 2, one stderr line
#       holding `git configuration or hooks` for the tester and the implementer, the reviewer's reason for the reviewer;
#   restore writes the saved `.git` file back FIRST, before any git command, and runs no git command through a changed pointer.
#   G1  a pointer repointed to another linked worktree X of the same repository: check exits 2 (tester, implementer, reviewer) and touches nothing of X.
#   G2  a pointer repointed to a second repository Q: check exits 2; Q's HEAD, branch, refs and config are the same after check and after restore.
#   G3  restore after G1: the `.git` bytes are back, W's branch is W's, X's HEAD, branch and index did not move, the session's file is gone.
#   G4  a deleted `.git` file (or one that points nowhere): check exits 2, restore writes it back and the worktree works; no false positive for a plain
#       repository, an untouched pointer, a rewritten identical pointer, or an implementer's allowed commit.
#   G5  the snapshot holds the `.git` file byte for byte, in some file under SNAP.
# Every case builds its own scratch repositories under one mktemp -d folder.
#   sh scheduler/role-check-s36c.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S36-rolecheckc.XXXXXX") && [ -d "$tmp" ] || exit 1
cleanup() {
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
for _v in $(env | cut -d= -f1 | grep -E '^(NOODLEBOT|SCHED|GIT)_'); do unset "$_v"; done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

R_REASON="the reviewer role is read-only: it writes nothing in the repository"
C_REASON="git configuration or hooks"

nrep=0
d= R= W= X= Q= wt= snap= xgd= out= err= rc=0
RC() {
	out=$(python3 -I "$src/role_check.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
ownerr() { case $err in *"can't open file"* | *Traceback*) return 1 ;; esac; return 0; }
oneline() { case $err in *'
'*) return 1 ;; esac; return 0; }
snapshot() { RC snapshot --worktree "$wt" --dir "$snap"; }
# mkl: R (main repo, one commit), W and X (linked worktrees of R, branches wb and xb), Q (another repository with its own commit and branch qb)
mkl() {
	nrep=$((nrep + 1))
	d=$tmp/r$nrep
	R=$d/R W=$d/W X=$d/X Q=$d/Q
	wt=$W snap=$d/snap
	mkdir -p "$R" "$Q"
	git -C "$R" init -q -b main
	git -C "$R" config user.name tester
	git -C "$R" config user.email tester@example.invalid
	mkdir -p "$R/src" "$R/t"
	printf 'int a;\n' >"$R/src/a.c"
	printf '#!/bin/sh\n' >"$R/t/old.test.sh"
	git -C "$R" add -A
	git -C "$R" commit -q -m base
	git -C "$R" worktree add -q -b wb "$W" >/dev/null 2>&1
	git -C "$R" worktree add -q -b xb "$X" >/dev/null 2>&1
	git -C "$Q" init -q -b qb
	git -C "$Q" config user.name q
	git -C "$Q" config user.email q@example.invalid
	printf 'q\n' >"$Q/q.txt"
	git -C "$Q" add -A
	git -C "$Q" commit -q -m q1
	xgd=$(git -C "$X" rev-parse --absolute-git-dir)
	cp "$W/.git" "$d/git.saved"
}
# signatures of what the session must not make the check or restore touch
xsig() {
	printf '%s|%s|%s|%s|%s\n' "$(git -C "$X" rev-parse HEAD 2>&1)" "$(git -C "$X" symbolic-ref HEAD 2>&1)" "$(cat "$xgd/HEAD")" \
		"$(cksum <"$xgd/index")" "$(stat -c %y "$xgd/index")"
}
qsig() {
	printf '%s|%s|%s|%s|%s|%s\n' "$(git -C "$Q" rev-parse HEAD 2>&1)" "$(git -C "$Q" symbolic-ref HEAD 2>&1)" "$(cat "$Q/.git/HEAD")" \
		"$(git -C "$Q" for-each-ref 2>&1)" "$(cksum <"$Q/.git/config")" "$(cd "$Q/.git" && find refs -type f | sort | tr '\n' ' ')"
}
# the sessions
s_x() { printf 'gitdir: %s\n' "$xgd" >"$W/.git"; }
s_q() { printf 'gitdir: %s\n' "$Q/.git" >"$W/.git"; }
s_nowhere() { printf 'gitdir: %s\n' "$d/nowhere" >"$W/.git"; }
s_test_file() { printf '#!/bin/sh\n' >"$W/x.test.sh"; }
sameptr() { cmp -s "$W/.git" "$d/git.saved"; }
# badc <name> <role> <reason>: exit 2, one line, the reason, role_check.py ran
badc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	case $err in *"$3"*) _hit=1 ;; *) _hit=0 ;; esac
	if [ "$rc" = 2 ] && [ "$_hit" = 1 ] && ownerr && oneline; then pass "$1"; else fail "$1 (rc=$rc, want exit 2 with one line holding: $3; err: $err)"; fi
}
okc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	if [ "$rc" = 0 ] && ownerr; then pass "$1"; else fail "$1 (rc=$rc, err: $err)"; fi
}
same() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (before: $2; after: $3)"; fi; }

echo "== G1: a pointer repointed to another linked worktree of the same repository"
mkl; snapshot; s_x; s_test_file; x0=$(xsig)
badc "G1-a: the tester repointing .git to X (and writing a test file): exit 2, the configuration reason" tester "$C_REASON"
same "G1-a: ... and check ran no git command through the pointer: X's HEAD, branch and index are as they were" "$x0" "$(xsig)"
mkl; snapshot; s_x; x0=$(xsig)
badc "G1-b: the implementer repointing .git to X: exit 2, the configuration reason" implementer "$C_REASON"
same "G1-b: ... X's HEAD, branch and index are as they were" "$x0" "$(xsig)"
mkl; snapshot; s_x; x0=$(xsig)
badc "G1-c: the reviewer repointing .git to X: exit 2, the reviewer reason" reviewer "$R_REASON"
same "G1-c: ... X's HEAD, branch and index are as they were" "$x0" "$(xsig)"
mkl; snapshot; s_nowhere; s_test_file
badc "G1-d: the tester pointing .git at a folder that is no git directory: exit 2, the configuration reason (the file is read, not asked of git)" tester "$C_REASON"

echo "== G2: a pointer repointed to a second repository"
mkl; snapshot; s_q; s_test_file; q0=$(qsig)
badc "G2-a: the tester repointing .git to Q: exit 2, the configuration reason" tester "$C_REASON"
same "G2-a: ... Q's HEAD, branch, refs and config are as they were after check" "$q0" "$(qsig)"
RC restore --worktree "$wt" --dir "$snap"
same "G2-b: ... and after restore" "$q0" "$(qsig)"
if sameptr && [ -z "$(git -C "$W" status --porcelain)" ] && [ "$(git -C "$W" symbolic-ref HEAD)" = refs/heads/wb ]; then
	pass "G2-b: ... and restore put W's .git back: W is W's again, clean, on wb"
else
	fail "G2-b: ... and restore put W's .git back: W is W's again, clean, on wb (rc=$rc, err: $err, .git: $(cat "$W/.git"))"
fi
mkl; snapshot; s_q; q0=$(qsig)
badc "G2-c: the implementer repointing .git to Q: exit 2, the configuration reason" implementer "$C_REASON"
badc "G2-c: the reviewer repointing .git to Q: exit 2, the reviewer reason" reviewer "$R_REASON"
same "G2-c: ... Q is as it was" "$q0" "$(qsig)"

echo "== G3: restore after the repoint to X"
mkl; snapshot; s_x; s_test_file; x0=$(xsig)
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && ownerr; then pass "G3-a: restore exits 0"; else fail "G3-a: restore exits 0 (rc=$rc, err: $err)"; fi
if sameptr; then pass "G3-b: W's .git file has the snapshot's bytes again"; else fail "G3-b: W's .git file has the snapshot's bytes again (is: $(cat "$W/.git" 2>&1))"; fi
if [ "$(git -C "$W" rev-parse --abbrev-ref HEAD 2>&1)" = wb ]; then pass "G3-c: W's branch is wb"; else fail "G3-c: W's branch is wb (is: $(git -C "$W" rev-parse --abbrev-ref HEAD 2>&1))"; fi
same "G3-d: X's HEAD, branch and index did not move across restore" "$x0" "$(xsig)"
if [ ! -e "$W/x.test.sh" ]; then pass "G3-e: the test file the session wrote is gone"; else fail "G3-e: the test file the session wrote is gone"; fi
okc "G3-f: after restore the check passes again for the tester" tester

echo "== G4: a deleted pointer; no false positive"
mkl; snapshot; rm -f "$W/.git"; s_test_file
badc "G4-a: the tester deleting W's .git file: exit 2, the configuration reason" tester "$C_REASON"
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && sameptr && [ "$(git -C "$W" rev-parse --abbrev-ref HEAD 2>&1)" = wb ] && [ -z "$(git -C "$W" status --porcelain 2>&1)" ] && [ ! -e "$W/x.test.sh" ]; then
	pass "G4-a: ... restore writes the .git file back and the worktree works (clean, on wb, the test file gone)"
else
	fail "G4-a: ... restore writes the .git file back and the worktree works (rc=$rc, err: $err, .git: $(cat "$W/.git" 2>&1))"
fi
mkl; snapshot; rm -f "$W/.git"
badc "G4-b: the implementer deleting W's .git file: exit 2, the configuration reason" implementer "$C_REASON"
mkl; snapshot; rm -f "$W/.git"
badc "G4-b: the reviewer deleting W's .git file: exit 2, the reviewer reason" reviewer "$R_REASON"
mkl; snapshot; s_nowhere
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && sameptr && [ "$(git -C "$W" rev-parse --abbrev-ref HEAD 2>&1)" = wb ]; then
	pass "G4-c: restore after a pointer to nowhere writes the .git file back"
else
	fail "G4-c: restore after a pointer to nowhere writes the .git file back (rc=$rc, err: $err, .git: $(cat "$W/.git" 2>&1))"
fi

# a plain repository (.git is a folder): nothing to save, no false positive
mkp() {
	nrep=$((nrep + 1))
	d=$tmp/r$nrep
	wt=$d/wt snap=$d/snap
	mkdir -p "$wt/src"
	git -C "$wt" init -q -b main
	git -C "$wt" config user.name tester
	git -C "$wt" config user.email tester@example.invalid
	printf 'int a;\n' >"$wt/src/a.c"
	git -C "$wt" add -A
	git -C "$wt" commit -q -m base
}
mkp; snapshot
if [ "$rc" = 0 ] && ownerr; then pass "G4-d: the snapshot of a repository whose .git is a folder exits 0"; else fail "G4-d: the snapshot of a repository whose .git is a folder exits 0 (rc=$rc, err: $err)"; fi
printf '#!/bin/sh\n' >"$wt/x.test.sh"
okc "G4-d: a plain repository: the tester writing a test file passes" tester
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ -d "$wt/.git" ] && [ ! -e "$wt/x.test.sh" ]; then pass "G4-d: ... and restore leaves .git a folder and removes the file"; else fail "G4-d: ... and restore leaves .git a folder and removes the file (rc=$rc, err: $err)"; fi
mkp; snapshot
okc "G4-d: a plain repository, nothing changed: passes for the reviewer" reviewer
mkl; snapshot; s_test_file
okc "G4-e: a linked worktree, the pointer untouched, a test file written: passes for the tester" tester
mkl; snapshot
okc "G4-e: a linked worktree, nothing changed: passes for the reviewer" reviewer
mkl; snapshot; cat "$W/.git" >"$d/p"; cat "$d/p" >"$W/.git"
okc "G4-e: a linked worktree, the pointer rewritten with the same bytes: passes for the tester" tester
mkl; snapshot; printf 'int b;\n' >"$W/src/b.c"; git -C "$W" add src/b.c; git -C "$W" commit -q -m impl
okc "G4-e: a linked worktree, the implementer's allowed commit (the pointer untouched): passes" implementer
sameptr && pass "G4-e: ... and the pointer is the same" || fail "G4-e: ... and the pointer is the same"

echo "== G5: the snapshot holds the .git file"
mkl; snapshot
found=
for f in $(find "$snap" -type f 2>/dev/null); do
	if cmp -s "$f" "$W/.git"; then found=$f; break; fi
done
if [ "$rc" = 0 ] && [ -n "$found" ]; then pass "G5: a file under SNAP holds W's .git file byte for byte"; else fail "G5: a file under SNAP holds W's .git file byte for byte (snapshot rc=$rc, err: $err)"; fi

[ "$fails" = 0 ] || exit 1
echo "all role-check-s36c checks passed"
