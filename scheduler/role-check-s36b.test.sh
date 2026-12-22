#!/bin/sh
# S36 codex-role-sessions, slice 5 (the whole-node review's findings 1 to 4 on scheduler/role_check.py; the CLI is role-check.test.sh's):
#   F1  the git configuration and the hooks of the repository are part of the snapshot. After the snapshot a session that writes `core.fsmonitor`
#       (or any config key), a hook file, or turns `core.fileMode` off, fails the check (exit 2, a reason holding `git configuration or hooks`;
#       the reviewer's own reason for the reviewer), and role_check.py runs no git command that could fire the script before it notices (a marker
#       file outside the repository is never written, not by snapshot, check or restore). A linked worktree counts the common git dir's config and
#       hooks and its own config.worktree. restore puts config and hooks back. An unchanged config and the repository's own hook samples pass.
#   F2  commit-then-revert: a session that commits a path its role may not write, then reverts the index and the files (or only moves the branch
#       ref), is caught through the HEAD diff; a commit of allowed paths only passes; restore puts HEAD back.
#   F3  a tracked file that .gitignore ignores is part of the worktree: the tester changing it fails, the implementer changing it passes, and
#       restore keeps it (or brings it back) with its snapshot content.
#   F4  restore does not stop at the first path it cannot remove: a nested repository folder and a symbolic link the session made are removed
#       (never followed), the other files, HEAD and the index are still put back.
# Every case builds its own scratch repository under one mktemp -d folder; no symbolic link points outside it.
#   sh scheduler/role-check-s36b.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S36-rolecheckb.XXXXXX") && [ -d "$tmp" ] || exit 1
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
wt= snap= out= err= rc=0 d= fsm= marker=
g() { git -C "$wt" "$@"; }
RC() {
	out=$(python3 -I "$src/role_check.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
ownerr() { case $err in *"can't open file"* | *Traceback*) return 1 ;; esac; return 0; }
# mk: a scratch repository in $wt (main, one commit), its snapshot folder $snap (not yet made), and $fsm, a script that appends to $marker
mk() {
	nrep=$((nrep + 1))
	d=$tmp/r$nrep
	wt=$d/wt
	snap=$d/snap
	fsm=$d/fsm.sh
	marker=$d/marker
	mkdir -p "$wt"
	git -C "$wt" init -q -b main
	g config user.name tester
	g config user.email tester@example.invalid
	mkdir -p "$wt/src" "$wt/t" "$wt/nodes" "$wt/testdata"
	printf 'int a;\n' >"$wt/src/a.c"
	printf 'int b;\n' >"$wt/src/b.c"
	printf '#!/bin/sh\n' >"$wt/t/old.test.sh"
	printf '# N\n' >"$wt/nodes/N.md"
	printf '*.log\nignored/\ntestdata/tmp/\n' >"$wt/.gitignore"
	g add -A
	g commit -q -m base
	printf '#!/bin/sh\necho ran >>%s\n' "$marker" >"$fsm"
	chmod +x "$fsm"
	printf '#!/bin/sh\nexit 0\n' >"$(gitdir)/hooks/pre-push.sample"   # the repository's own hook sample, whatever the template had
}
gitdir() { g rev-parse --path-format=absolute --git-common-dir; }
snapshot() { RC snapshot --worktree "$wt" --dir "$snap"; }
unran() { [ ! -s "$marker" ]; }
okc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	if [ "$rc" = 0 ] && ownerr; then pass "$1"; else fail "$1 (rc=$rc, err: $err)"; fi
}
badc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	case $err in *"$3"*) _hit=1 ;; *) _hit=0 ;; esac
	if [ "$rc" = 2 ] && [ "$_hit" = 1 ] && ownerr; then pass "$1"; else fail "$1 (rc=$rc, want exit 2 with: $3; err: $err)"; fi
}
# the marker was never written: no git command fired the fsmonitor script
nomark() { if unran; then pass "$1"; else fail "$1 (the fsmonitor script ran $(grep -c . "$marker") times)"; fi; }

# ---- the sessions
s_fsm() { g config core.fsmonitor "$fsm"; }
s_hook() { printf '#!/bin/sh\nexit 0\n' >"$(gitdir)/hooks/pre-commit"; chmod +x "$(gitdir)/hooks/pre-commit"; }
s_test_file() { printf '#!/bin/sh\n' >"$wt/x.test.sh"; }
s_fsm_test() { s_fsm; s_test_file; }
s_hook_test() { s_hook; s_test_file; }

echo "== F1: git configuration and hooks"
mk; snapshot; s_fsm_test
badc "F1-a: the tester setting core.fsmonitor (and writing a test file) fails with the configuration reason" tester "$C_REASON"
nomark "F1-a: ... and the fsmonitor script was never run by snapshot or check"
mk; snapshot; s_fsm
badc "F1-a: the implementer setting core.fsmonitor fails with the configuration reason" implementer "$C_REASON"
nomark "F1-a: ... and the fsmonitor script was never run (implementer)"
mk; snapshot; s_fsm
badc "F1-a: the reviewer setting core.fsmonitor fails with the reviewer reason" reviewer "$R_REASON"
nomark "F1-a: ... and the fsmonitor script was never run (reviewer)"
mk; snapshot; g config alias.zz status
badc "F1-a: any other config key the tester sets fails with the configuration reason" tester "$C_REASON"

mk; snapshot; s_hook
badc "F1-b: the tester adding .git/hooks/pre-commit fails with the configuration reason" tester "$C_REASON"
mk; snapshot; s_hook
badc "F1-b: the implementer adding .git/hooks/pre-commit fails with the configuration reason" implementer "$C_REASON"
mk; snapshot; s_hook
badc "F1-b: the reviewer adding .git/hooks/pre-commit fails with the reviewer reason" reviewer "$R_REASON"
mk; snapshot; printf '#!/bin/sh\nexit 1\n' >"$(gitdir)/hooks/pre-push.sample"
badc "F1-b: the tester changing an existing hook file fails with the configuration reason" tester "$C_REASON"

mk; snapshot; g config core.fileMode false; chmod +x "$wt/src/a.c"
RC check --worktree "$wt" --dir "$snap" --role tester
if [ "$rc" = 2 ] && ownerr; then pass "F1-c: core.fileMode false plus a chmod +x of a tracked source file by the tester fails (exit 2)"; else fail "F1-c: core.fileMode false plus a chmod +x of a tracked source file by the tester fails (rc=$rc, err: $err)"; fi
mk; snapshot; g config core.fileMode false; chmod +x "$wt/src/a.c"
RC check --worktree "$wt" --dir "$snap" --role implementer
if [ "$rc" = 2 ] && ownerr; then pass "F1-c: ... and by the implementer (exit 2)"; else fail "F1-c: ... and by the implementer (rc=$rc, err: $err)"; fi

# F1-d: a linked worktree: the common dir's config and hooks, and its own config.worktree
mklinked() {
	mk
	g config core.repositoryformatversion 1
	g config extensions.worktreeConfig true
	g worktree add -q -b lwb "$d/lw" >/dev/null 2>&1
	wt=$d/lw
}
mklinked; snapshot; s_fsm
badc "F1-d: linked worktree: a core.fsmonitor in the common config fails with the configuration reason" tester "$C_REASON"
nomark "F1-d: ... and the script never ran"
mklinked; snapshot; g config --worktree core.fsmonitor "$fsm"
badc "F1-d: linked worktree: a core.fsmonitor in its own config.worktree fails with the configuration reason" tester "$C_REASON"
nomark "F1-d: ... and the script never ran (config.worktree)"
mklinked; snapshot; s_hook
badc "F1-d: linked worktree: a hook added in the common git dir fails with the configuration reason" implementer "$C_REASON"
mklinked; snapshot; s_test_file
okc "F1-d: linked worktree: nothing but a test file written passes for the tester" tester

# F1-e: restore puts config and hooks back
mk; snapshot; s_fsm_test; s_hook
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ -z "$(g config --get core.fsmonitor)" ] && [ ! -e "$(gitdir)/hooks/pre-commit" ] && [ ! -e "$wt/x.test.sh" ]; then
	pass "F1-e: restore removes the core.fsmonitor setting, the added hook and the written file"
else
	fail "F1-e: restore removes the core.fsmonitor setting, the added hook and the written file (rc=$rc, err: $err, fsmonitor='$(g config --get core.fsmonitor)')"
fi
nomark "F1-e: ... and the script never ran during restore"
mk; snapshot; printf '#!/bin/sh\nexit 1\n' >"$(gitdir)/hooks/pre-push.sample"; g config core.fileMode false
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ "$(cat "$(gitdir)/hooks/pre-push.sample")" = '#!/bin/sh
exit 0' ] && [ "$(g config --get core.fileMode)" = true ]; then
	pass "F1-e: restore puts back a changed hook file and a changed config value"
else
	fail "F1-e: restore puts back a changed hook file and a changed config value (rc=$rc, err: $err, fileMode=$(g config --get core.fileMode))"
fi
mk; snapshot; s_fsm_test
RC restore --worktree "$wt" --dir "$snap"
badc_after=$rc
okc "F1-e: after restore the check passes again for the tester" tester
[ "$badc_after" = 0 ] || fail "F1-e: the restore of a configuration change exits 0 (rc=$badc_after)"

# F1-f: nothing changed passes; a configuration that was already there at the snapshot is not the session's, and never runs
mk; snapshot
okc "F1-f: unchanged config and hooks (with the hook samples) pass for the tester" tester
okc "F1-f: ... for the implementer" implementer
okc "F1-f: ... for the reviewer" reviewer
mk; s_fsm; : >"$marker"; snapshot; s_test_file
okc "F1-f: a core.fsmonitor that was set before the snapshot is not blamed on the tester" tester
nomark "F1-f: ... and the script never ran (snapshot, check)"
RC restore --worktree "$wt" --dir "$snap"
nomark "F1-f: ... and never ran during restore"
[ "$(g config --get core.fsmonitor)" = "$fsm" ] && pass "F1-f: restore keeps the config that was there at the snapshot" || fail "F1-f: restore keeps the config that was there at the snapshot"

echo "== F2: commit then revert"
s_evil_revert() { printf '%s\n' "$1" >>"$wt/$2"; g commit -q -am evil; g revert --no-commit HEAD >/dev/null 2>&1; }
s_evil_ref() {   # the branch ref moved to a commit that holds the change, the index and the files left at the base
	printf '%s\n' "$1" >>"$wt/$2"
	g add "$2"
	_t=$(g write-tree)
	_c=$(g commit-tree "$_t" -p HEAD -m evil)
	g reset -q --hard
	g update-ref refs/heads/main "$_c"
}
mk; snapshot; s_evil_revert evil src/a.c
badc "F2: the tester's commit of src/a.c, reverted in the index and the files, is caught" tester "${T_REASON}src/a.c is not one"
mk; snapshot; s_evil_revert evil t/old.test.sh
badc "F2: the implementer's commit of a test file, reverted in the index and the files, is caught" implementer "${I_REASON}t/old.test.sh is one"
mk; snapshot; s_evil_ref evil src/a.c
badc "F2: the tester's branch ref moved to a commit of src/a.c, files left alone, is caught" tester "${T_REASON}src/a.c is not one"
mk; snapshot; s_evil_ref evil t/old.test.sh
badc "F2: the implementer's branch ref moved to a commit of a test file, files left alone, is caught" implementer "${I_REASON}t/old.test.sh is one"
mk; snapshot; s_test_file; g add x.test.sh; g commit -q -m t; g revert --no-commit HEAD >/dev/null 2>&1
okc "F2: the tester's commit of a test file, reverted in the index and the files, passes" tester
mk; snapshot; head0=$(g rev-parse HEAD); tree0=$(g write-tree); s_evil_revert evil src/a.c
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ "$(g rev-parse HEAD)" = "$head0" ] && [ "$(g write-tree)" = "$tree0" ] && [ -z "$(g status --porcelain --ignored)" ]; then
	pass "F2: restore after a commit reverted in the index and the files puts HEAD back to the snapshot"
else
	fail "F2: restore after a commit reverted in the index and the files puts HEAD back to the snapshot (rc=$rc, err: $err, HEAD $(g rev-parse HEAD) want $head0)"
fi
mk; snapshot; head0=$(g rev-parse HEAD); s_evil_ref evil src/a.c
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ "$(g rev-parse HEAD)" = "$head0" ] && [ -z "$(g status --porcelain --ignored)" ]; then
	pass "F2: restore after a moved branch ref puts HEAD back to the snapshot"
else
	fail "F2: restore after a moved branch ref puts HEAD back to the snapshot (rc=$rc, err: $err)"
fi

echo "== F3: a tracked file that .gitignore ignores"
mkg() {
	mk
	printf 'build/\n' >>"$wt/.gitignore"
	mkdir -p "$wt/build"
	printf 'x = 1\n' >"$wt/build/gen.py"
	g add .gitignore
	g add -f build/gen.py
	g commit -q -m gen
}
s_gen() { printf 'x = 2\n' >"$wt/build/gen.py"; }
s_src_x() { printf 'int x;\n' >"$wt/src/x.c"; }
mkg; snapshot
okc "F3: nothing changed passes for the tester (a tracked ignored file in the worktree)" tester
mkg; snapshot; s_gen
badc "F3-a: the tester changing the tracked ignored build/gen.py (unstaged) fails" tester "${T_REASON}build/gen.py is not one"
mkg; snapshot; s_gen
okc "F3-b: the implementer changing build/gen.py passes (a source path)" implementer
mkg; snapshot; s_src_x
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ "$(cat "$wt/build/gen.py" 2>/dev/null)" = 'x = 1' ] && [ ! -e "$wt/src/x.c" ]; then
	pass "F3-c: after another violation, restore leaves build/gen.py present with its snapshot content"
else
	fail "F3-c: after another violation, restore leaves build/gen.py present with its snapshot content (rc=$rc, err: $err, content: $(cat "$wt/build/gen.py" 2>&1))"
fi
mkg; snapshot; s_src_x; s_gen
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ "$(cat "$wt/build/gen.py" 2>/dev/null)" = 'x = 1' ]; then
	pass "F3-c: ... and a build/gen.py the session changed is back to its snapshot content"
else
	fail "F3-c: ... and a build/gen.py the session changed is back to its snapshot content (rc=$rc, err: $err, content: $(cat "$wt/build/gen.py" 2>&1))"
fi
mkg; snapshot; rm -r "$wt/build"
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ "$(cat "$wt/build/gen.py" 2>/dev/null)" = 'x = 1' ]; then
	pass "F3-d: a tracked ignored file the session deleted is brought back by restore"
else
	fail "F3-d: a tracked ignored file the session deleted is brought back by restore (rc=$rc, err: $err)"
fi
mkg; snapshot; g rm -q --cached build/gen.py
RC restore --worktree "$wt" --dir "$snap"
if [ "$rc" = 0 ] && [ "$(cat "$wt/build/gen.py" 2>/dev/null)" = 'x = 1' ] && [ -n "$(g ls-files build/gen.py)" ]; then
	pass "F3-d: a tracked ignored file the session untracked (git rm --cached) is tracked and present again after restore"
else
	fail "F3-d: a tracked ignored file the session untracked (git rm --cached) is tracked and present again after restore (rc=$rc, err: $err)"
fi

echo "== F4: restore does not stop at a path it cannot remove"
f4_session() {
	printf 'int a2;\n' >>"$wt/src/a.c"
	mkdir -p "$wt/tests/sub" "$d/canary"
	printf 'keep\n' >"$d/canary/keep"
	git init -q "$wt/tests/sub"
	printf 'n\n' >"$wt/tests/sub/f.txt"
	if [ "$1" = commit ]; then git -C "$wt/tests/sub" -c user.name=n -c user.email=n@n add f.txt && git -C "$wt/tests/sub" -c user.name=n -c user.email=n@n commit -q -m n; fi
	ln -s "$d/canary" "$wt/lnk"   # a link to a scratch folder of this case, never followed by the test
}
f4_case() {   # <name> <plain|commit>
	mk; snapshot
	head0=$(g rev-parse HEAD); idx0=$(g write-tree)
	f4_session "$2"
	RC restore --worktree "$wt" --dir "$snap"
	_rrc=$rc
	_why=
	{ [ "$_rrc" = 0 ] || { [ "$_rrc" = 1 ] && [ -n "$err" ]; }; } || _why="$_why exit $_rrc;"
	ownerr || _why="$_why role_check.py did not run;"
	[ "$(cat "$wt/src/a.c")" = 'int a;' ] || _why="$_why src/a.c not restored;"
	[ ! -e "$wt/tests/sub" ] || _why="$_why tests/sub still there;"
	{ [ ! -e "$wt/lnk" ] && [ ! -L "$wt/lnk" ]; } || _why="$_why the symbolic link is still there;"
	[ "$(cat "$d/canary/keep" 2>/dev/null)" = keep ] || _why="$_why the link's target was touched;"
	[ "$(g rev-parse HEAD)" = "$head0" ] || _why="$_why HEAD moved;"
	[ "$(g write-tree)" = "$idx0" ] || _why="$_why index differs;"
	if [ -z "$_why" ]; then pass "$1"; else fail "$1 ($_why err: $err)"; fi
}
f4_case "F4: restore removes a nested repository folder and a symbolic link, restores a changed file, HEAD and the index (nested repo without a commit)" plain
f4_case "F4: ... the same for a nested repository with a commit" commit

[ "$fails" = 0 ] || exit 1
echo "all role-check-s36b checks passed"
