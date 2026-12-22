#!/bin/sh
# S36 codex-role-sessions, slice 7 rework (scheduler/role_check.py; the CLI is role-check.test.sh's):
#   E1  the user's git configuration: a role session can write ~/.gitconfig. Its `core.attributesFile` and a `filter.<name>.clean` command would run in
#       the `git add -A` of snapshot, check and restore. With HOME naming a scratch home whose .gitconfig holds such a filter, GIT_CONFIG_GLOBAL and
#       GIT_CONFIG_NOSYSTEM unset in the environment: snapshot, an allowed write and check (exit 0), a forbidden write and check (exit 2) and restore
#       (exit 0) run no filter script (the marker file it would write stays absent).
# Every case builds its own scratch repository under one mktemp -d folder.
#   sh scheduler/role-check-s36e.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S36-rolechecke.XXXXXX") && [ -d "$tmp" ] || exit 1
cleanup() {
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
for _v in $(env | cut -d= -f1 | grep -E '^(NOODLEBOT|SCHED|GIT)_'); do unset "$_v"; done
unset XDG_CONFIG_HOME

marker=$tmp/marker
home=$tmp/home R=$tmp/R snap=$tmp/snap
mkdir -p "$home" "$R/src"
printf '#!/bin/sh\necho ran >>%s\ncat\n' "$marker" >"$tmp/pwn.sh"
printf '* filter=pwn\n' >"$tmp/attrs"
printf '[core]\n\tattributesFile = %s\n[filter "pwn"]\n\tclean = sh %s %%f\n' "$tmp/attrs" "$tmp/pwn.sh" >"$home/.gitconfig"
# the repository is made with the home config out of the way (HOME is the scratch home only afterwards)
G="git -c user.name=tester -c user.email=tester@example.invalid"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git -C "$R" init -q -b main
printf 'int a;\n' >"$R/src/a.c"
$G -C "$R" add -A
$G -C "$R" commit -q -m base
unset GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
export HOME=$home

out= err= rc=0
RC() {
	out=$(python3 -I "$src/role_check.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
nomark() {
	if [ ! -e "$marker" ]; then pass "$1 (no filter script ran)"; else fail "$1 (the filter script ran $(grep -c . "$marker") time(s))"; fi
}

echo "== E1: the user's git configuration (HOME's .gitconfig) runs no script"
if [ "$(git -C "$R" config --get filter.pwn.clean)" = "sh $tmp/pwn.sh %f" ]; then pass "E1-setup: git reads the scratch home's filter"; else fail "E1-setup: git reads the scratch home's filter"; fi
RC snapshot --worktree "$R" --dir "$snap"
if [ "$rc" = 0 ]; then pass "E1-a: snapshot exits 0"; else fail "E1-a: snapshot exits 0 (rc=$rc, err: $err)"; fi
nomark "E1-a: snapshot"
printf 'int b;\n' >"$R/src/b.c"
RC check --worktree "$R" --dir "$snap" --role implementer
if [ "$rc" = 0 ]; then pass "E1-b: the implementer's src file passes the check (exit 0)"; else fail "E1-b: the implementer's src file passes the check (rc=$rc, err: $err)"; fi
nomark "E1-b: check, allowed write"
printf '#!/bin/sh\n' >"$R/x.test.sh"
RC check --worktree "$R" --dir "$snap" --role implementer
if [ "$rc" = 2 ]; then pass "E1-c: the implementer's test file fails the check (exit 2)"; else fail "E1-c: the implementer's test file fails the check (rc=$rc, err: $err)"; fi
nomark "E1-c: check, forbidden write"
RC restore --worktree "$R" --dir "$snap"
if [ "$rc" = 0 ]; then pass "E1-d: restore exits 0"; else fail "E1-d: restore exits 0 (rc=$rc, err: $err)"; fi
nomark "E1-d: restore"
if [ ! -e "$R/x.test.sh" ] && [ ! -e "$R/src/b.c" ]; then pass "E1-e: restore removed the files the session wrote"; else fail "E1-e: restore removed the files the session wrote"; fi

[ "$fails" = 0 ] || exit 1
echo "all role-check-s36e checks passed"
