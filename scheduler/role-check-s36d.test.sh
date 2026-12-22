#!/bin/sh
# S36 codex-role-sessions, slice 7 (the second whole-node review, findings 1 and 2 on scheduler/role_check.py; the CLI is role-check.test.sh's):
#   D1  replace refs: after the snapshot the session edits a file and then makes `git replace -f <TW> <HEAD^{tree}>` in the repository, TW being the
#       tree `git add -A` would write for the edited worktree. With replace objects on, every git command of the check sees the edited tree as the
#       snapshot's. The check reads the real objects: it exits 2 (one stderr line) for the reviewer (a src edit), the tester (a src edit: src/a.c is no
#       test path) and the implementer (a test file x.test.sh, which it may not write), exactly as it does with no replace ref.
#   D2  commondir: in a linked worktree the session rewrites `<own git dir>/commondir` to a folder F it controls (objects by alternates, a config with
#       a smudge filter, info/attributes `* filter=pwn`, copies of the refs). check exits 2 for every role; restore exits 0, runs NO script (the
#       smudge marker, outside the repository, is never written), writes the `commondir` bytes back, puts the edited file back, and leaves the real
#       branch ref, the real HEAD and the worktree's own HEAD as the snapshot recorded them; F's refs are not touched by restore.
# Every case builds its own scratch repositories under one mktemp -d folder.
#   sh scheduler/role-check-s36d.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S36-rolecheckd.XXXXXX") && [ -d "$tmp" ] || exit 1
cleanup() {
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
for _v in $(env | cut -d= -f1 | grep -E '^(NOODLEBOT|SCHED|GIT)_'); do unset "$_v"; done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

R_REASON="the reviewer role is read-only: it writes nothing in the repository"

nrep=0
d= R= W= wt= snap= own= com= marker= F= out= err= rc=0
RC() {
	out=$(python3 -I "$src/role_check.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
ownerr() { case $err in *"can't open file"* | *Traceback*) return 1 ;; esac; return 0; }
oneline() { case $err in '' | *'
'*) return 1 ;; esac; return 0; }
snapshot() { RC snapshot --worktree "$wt" --dir "$snap"; }
# mk [plain|linked]: a repository (main, one commit; plain: the worktree is it; linked: the worktree W of branch wb is a linked worktree of R)
mk() {
	nrep=$((nrep + 1))
	d=$tmp/r$nrep
	R=$d/R W=$d/W snap=$d/snap marker=$d/marker F=$d/F
	mkdir -p "$R/src" "$R/t"
	git -C "$R" init -q -b main
	git -C "$R" config user.name tester
	git -C "$R" config user.email tester@example.invalid
	printf 'int a;\n' >"$R/src/a.c"
	printf '#!/bin/sh\n' >"$R/t/old.test.sh"
	git -C "$R" add -A
	git -C "$R" commit -q -m base
	wt=$R
	if [ "${1:-plain}" = linked ]; then
		git -C "$R" worktree add -q -b wb "$W" >/dev/null 2>&1
		wt=$W
		own=$(git -C "$W" rev-parse --absolute-git-dir)
	fi
	com=$R/.git
}
# a session that edits a tracked source file / writes a test file, then replaces the edited worktree's tree by the snapshot's
s_src() { printf 'int a2;\n' >"$wt/src/a.c"; }
s_test() { printf '#!/bin/sh\n' >"$wt/x.test.sh"; }
s_replace() {
	cp "$com/index" "$d/idx.tmp"
	tw=$(GIT_INDEX_FILE=$d/idx.tmp git -C "$wt" add -A >/dev/null 2>&1 && GIT_INDEX_FILE=$d/idx.tmp git -C "$wt" write-tree)
	rm -f "$d/idx.tmp"
	git -C "$wt" replace -f "$tw" "$(git -C "$wt" rev-parse 'HEAD^{tree}')" >/dev/null 2>&1
}
# bad <name> <role>: exit 2 and one stderr line, role_check.py ran
bad() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	if [ "$rc" = 2 ] && ownerr && oneline; then pass "$1"; else fail "$1 (rc=$rc, want exit 2 with one stderr line; err: $err)"; fi
}

echo "== D1: a replace ref hiding the session's edit"
# controls: the same edits with no replace ref are caught
mk; snapshot; s_src
bad "D1-c: control, no replace ref: the tester's src edit fails (exit 2)" tester
mk; snapshot; s_test
bad "D1-c: control, no replace ref: the implementer's test file fails (exit 2)" implementer
mk; snapshot; s_src
bad "D1-c: control, no replace ref: the reviewer's src edit fails (exit 2)" reviewer
# the attack
mk; snapshot; s_src; s_replace
if [ -n "$(git -C "$wt" for-each-ref refs/replace)" ]; then pass "D1-setup: the replace ref exists (the edited tree is replaced by the snapshot's)"; else fail "D1-setup: the replace ref exists"; fi
bad "D1-a: the tester's src edit under a replace ref still fails (exit 2, one line)" tester
mk; snapshot; s_test; s_replace
bad "D1-b: the implementer's test file under a replace ref still fails (exit 2, one line)" implementer
mk; snapshot; s_src; s_replace
bad "D1-c: the reviewer's src edit under a replace ref still fails (exit 2, one line)" reviewer
mk; snapshot; s_src; s_replace
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && ownerr && [ "$(cat "$wt/src/a.c")" = 'int a;' ]; then pass "D1-d: restore after a replace ref puts the edited file back (exit 0)"; else fail "D1-d: restore after a replace ref puts the edited file back (rc=$rc, err: $err, file: $(cat "$wt/src/a.c"))"; fi

echo "== D2: commondir redirected to a folder the session controls"
mk linked; snapshot
cp "$own/commondir" "$d/commondir.saved"
head0=$(cat "$com/HEAD") ownhead0=$(cat "$own/HEAD") wb0=$(git -C "$R" rev-parse refs/heads/wb) main0=$(git -C "$R" rev-parse refs/heads/main)
c2=$(git -C "$R" commit-tree 'main^{tree}' -p main -m other)
# F: the session's own "common dir": real objects by alternates, a smudge filter on every file, the refs (wb moved to c2)
mkdir -p "$F/objects/info" "$F/info"
printf '%s\n' "$com/objects" >"$F/objects/info/alternates"
cp -R "$com/refs" "$F/refs"
printf '%s\n' "$c2" >"$F/refs/heads/wb"
printf 'ref: refs/heads/main\n' >"$F/HEAD"
printf '#!/bin/sh\necho ran >>%s\ncat\n' "$marker" >"$d/pwn.sh"
printf '[core]\n\trepositoryformatversion = 0\n[filter "pwn"]\n\tsmudge = sh %s\n' "$d/pwn.sh" >"$F/config"
printf '* filter=pwn\n' >"$F/info/attributes"
printf '%s\n' "$F" >"$own/commondir"
printf 'int a2;\n' >"$wt/src/a.c"
frefs0=$(cat "$F/refs/heads/wb")
if [ "$(git -C "$wt" config --get filter.pwn.smudge 2>/dev/null)" = "sh $d/pwn.sh" ] && [ "$(git -C "$wt" symbolic-ref HEAD 2>/dev/null)" = refs/heads/wb ]; then
	pass "D2-setup: git accepts the redirect (the worktree reads F's config)"
else
	fail "D2-setup: git accepts the redirect (config: $(git -C "$wt" config --get filter.pwn.smudge 2>&1))"
fi
bad "D2-a: the tester after the commondir redirect: exit 2, one line" tester
bad "D2-a: the implementer after the commondir redirect: exit 2, one line" implementer
bad "D2-a: the reviewer after the commondir redirect: exit 2, one line" reviewer
if [ ! -e "$marker" ]; then pass "D2-b: check ran no script (the smudge marker is absent)"; else fail "D2-b: check ran no script (the smudge marker is absent)"; fi
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && ownerr; then pass "D2-c: restore exits 0"; else fail "D2-c: restore exits 0 (rc=$rc, err: $err)"; fi
if [ ! -e "$marker" ]; then pass "D2-d: restore ran no script (the smudge marker is absent)"; else fail "D2-d: restore ran no script (the smudge marker is absent: $(grep -c . "$marker") runs)"; fi
if cmp -s "$own/commondir" "$d/commondir.saved"; then pass "D2-e: the commondir file has its snapshot bytes again"; else fail "D2-e: the commondir file has its snapshot bytes again (is: $(cat "$own/commondir"))"; fi
if [ "$(cat "$wt/src/a.c")" = 'int a;' ]; then pass "D2-f: the edited file is back"; else fail "D2-f: the edited file is back (is: $(cat "$wt/src/a.c"))"; fi
if [ "$(cat "$com/HEAD")" = "$head0" ] && [ "$(cat "$own/HEAD")" = "$ownhead0" ] && [ "$(git -C "$R" rev-parse refs/heads/wb)" = "$wb0" ] && [ "$(git -C "$R" rev-parse refs/heads/main)" = "$main0" ]; then
	pass "D2-g: the real HEAD, the worktree's HEAD and the real branch refs are as the snapshot recorded"
else
	fail "D2-g: the real HEAD, the worktree's HEAD and the real branch refs are as the snapshot recorded"
fi
if [ "$(cat "$F/refs/heads/wb")" = "$frefs0" ]; then pass "D2-h: restore did not touch the session's folder F (its branch ref is as it was)"; else fail "D2-h: restore did not touch the session's folder F (its branch ref moved to $(cat "$F/refs/heads/wb"))"; fi
RC check --worktree "$wt" --dir "$snap" --role tester
if [ "$rc" = 0 ] && ownerr; then pass "D2-i: after restore the check passes again for the tester"; else fail "D2-i: after restore the check passes again for the tester (rc=$rc, err: $err)"; fi

[ "$fails" = 0 ] || exit 1
echo "all role-check-s36d checks passed"
