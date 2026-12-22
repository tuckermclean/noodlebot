#!/bin/sh
# S36 codex-role-sessions (S36-AC-4, and S36-AC-5's restore half): scheduler/role_check.py, the check of a role session's
# result against its guard role and the putting back of the worktree. The CLI (python3 -I role_check.py ...):
#   snapshot --worktree WT --dir SNAP   records WT in SNAP (made if absent); a SNAP that already holds a file `complete` is
#                                       kept as is, exit 0 (the sideways restart: checked against the first snapshot)
#   check --worktree WT --dir SNAP --role ROLE [--guard FILE]
#                                       exit 0 when every path changed since the snapshot (committed, staged, untracked,
#                                       deleted, renamed, ignored) is one ROLE (tester|implementer|reviewer) may write;
#                                       else exit 2 with guard.py's reason on stderr. The globs are those of the
#                                       SNAPSHOT's .noodlebot/roles.yaml, never the session's changed copy.
#   restore --worktree WT --dir SNAP    HEAD, the branch, the index and the non-ignored files back to the snapshot; the
#                                       files the session created (ignored ones too) removed
# Every case builds its own scratch repository under one mktemp -d folder. A check of a missing role_check.py is a FAIL
# of that case (python's "can't open file" is not a refusal of role_check.py). Every check prints PASS or FAIL on a line of
# its own.
#   sh scheduler/role-check.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S36-rolecheck.XXXXXX") && [ -d "$tmp" ] || exit 1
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

nrep=0
wt= snap= out= err= rc=0
g() { git -C "$wt" "$@"; }
# RC <args>: role_check.py; $out, $err, $rc
RC() {
	out=$(python3 -I "$src/role_check.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
ownerr() { case $err in *"can't open file"*) return 1 ;; esac; return 0; }
# mk [roles.yaml text]: a scratch repository in $wt (main, one commit), its snapshot folder $snap (not yet made)
mk() {
	nrep=$((nrep + 1))
	wt=$tmp/r$nrep/wt
	snap=$tmp/r$nrep/snap
	mkdir -p "$wt"
	git -C "$wt" init -q -b main
	g config user.name tester
	g config user.email tester@example.invalid
	mkdir -p "$wt/src" "$wt/t" "$wt/nodes" "$wt/testdata"
	printf 'int a;\n' >"$wt/src/a.c"
	printf 'int b;\n' >"$wt/src/b.c"
	printf '#!/bin/sh\n' >"$wt/t/old.test.sh"
	printf '# N\n' >"$wt/nodes/N.md"
	printf 'readme\n' >"$wt/README"
	printf '*.log\nignored/\ntestdata/tmp/\n' >"$wt/.gitignore"
	if [ $# -gt 0 ]; then
		mkdir -p "$wt/.noodlebot"
		printf '%s\n' "$1" >"$wt/.noodlebot/roles.yaml"
	fi
	g add -A
	g commit -q -m base
}
snapshot() { RC snapshot --worktree "$wt" --dir "$snap"; }
# okc <name> <role>: check passes (exit 0)
okc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	if [ "$rc" = 0 ] && ownerr; then
		pass "$1"
	else
		fail "$1 (rc=$rc, err: $err)"
	fi
}
# badc <name> <role> <reason text>: check fails, exit 2, the guard's reason (containing the text) on stderr
badc() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	case $err in
	*"$3"*) _hit=1 ;;
	*) _hit=0 ;;
	esac
	if [ "$rc" = 2 ] && [ "$_hit" = 1 ] && ownerr; then
		pass "$1"
	else
		fail "$1 (rc=$rc, want exit 2 with: $3; err: $err)"
	fi
}
# case_ok / case_bad <name> <role> [<reason>] <session fn>: fresh repo, snapshot, the session fn, the check
case_ok() {
	mk
	snapshot
	"$3"
	okc "$1" "$2"
}
case_bad() {
	mk
	snapshot
	"$4"
	badc "$1" "$2" "$3"
}

# ---- the sessions (each runs in $wt after the snapshot)
s_none() { :; }
s_test_file() { printf '#!/bin/sh\n' >"$wt/x.test.sh"; }
s_fixture() { mkdir -p "$wt/testdata" && printf 'f\n' >"$wt/testdata/f.txt"; }
s_test_modify() { printf '# more\n' >>"$wt/t/old.test.sh"; }
s_src_new() { printf 'int c;\n' >"$wt/src/c.c"; }
s_src_modify() { printf 'int a2;\n' >>"$wt/src/a.c"; }
s_ignored_test_path() { mkdir -p "$wt/testdata/tmp" && printf 'x\n' >"$wt/testdata/tmp/f.txt"; }
s_src_commit() {
	printf 'int c;\n' >"$wt/src/c.c"
	g add src/c.c
	g commit -q -m c
}
s_src_stage() {
	printf 'int c;\n' >"$wt/src/c.c"
	g add src/c.c
	rm -f "$wt/src/c.c" # staged only: gone from the working files, still in the index
}
s_src_delete() { rm "$wt/src/b.c"; }
s_src_rename() { g mv src/b.c src/d.c; }
s_ignored_log() { printf 'x\n' >"$wt/build.log"; }
s_ignored_dir() { mkdir -p "$wt/ignored" && printf 'x\n' >"$wt/ignored/o.txt"; }
s_test_commit() {
	printf '#!/bin/sh\n' >"$wt/x.test.sh"
	g add x.test.sh
	g commit -q -m t
}
s_test_stage() {
	printf '#!/bin/sh\n' >"$wt/x.test.sh"
	g add x.test.sh
}
s_test_delete() { rm "$wt/t/old.test.sh"; }
s_test_rename() { g mv t/old.test.sh t/new.test.sh; }
s_spec_new() { printf '# M\n' >"$wt/nodes/M.md"; }
s_spec_modify() { printf 'more\n' >>"$wt/nodes/N.md"; }
s_empty_commit() { g commit -q --allow-empty -m empty; }
s_branch_change() { g checkout -q -b other; }
s_index_only() { g update-index --chmod=+x src/a.c; }
s_add_modified() {
	printf 'int a2;\n' >>"$wt/src/a.c"
	g add src/a.c
}

# ---- S36-AC-4: allowed writes pass
case_ok "S36-AC-4: nothing changed passes for the tester" tester s_none
case_ok "S36-AC-4: nothing changed passes for the implementer" implementer s_none
case_ok "S36-AC-4: nothing changed passes for the reviewer" reviewer s_none
case_ok "S36-AC-4: the tester writing a test file passes" tester s_test_file
case_ok "S36-AC-4: the tester writing a fixture passes" tester s_fixture
case_ok "S36-AC-4: the tester changing an existing test passes" tester s_test_modify
case_ok "S36-AC-4: the tester committing a test path passes" tester s_test_commit
case_ok "S36-AC-4: the tester writing an ignored fixture path passes" tester s_ignored_test_path
case_ok "S36-AC-4: the implementer writing a source file passes" implementer s_src_new
case_ok "S36-AC-4: the implementer changing a source file and committing one passes" implementer s_src_commit
case_ok "S36-AC-4: the implementer deleting a source file passes" implementer s_src_delete
case_ok "S36-AC-4: the implementer writing an ignored non-test file passes" implementer s_ignored_dir

# what was already there at the snapshot is not the session's: a test the tester left uncommitted, an untracked and an
# ignored file
mk
printf '#!/bin/sh\n' >"$wt/pre.test.sh"
printf 'u\n' >"$wt/untracked.txt"
printf 'i\n' >"$wt/pre.log"
printf 'int a3;\n' >>"$wt/src/a.c"
snapshot
s_src_new
okc "S36-AC-4: files already changed at the snapshot are not blamed on the implementer" implementer
mk
printf 'int a3;\n' >>"$wt/src/a.c"
snapshot
okc "S36-AC-4: a change already in the worktree at the snapshot is not blamed on the reviewer" reviewer

# ---- S36-AC-4: forbidden writes fail with the guard's reason
case_bad "S36-AC-4: the tester writing a source file fails with the tester reason" tester "${T_REASON}src/c.c is not one" s_src_new
case_bad "S36-AC-4: the tester changing a source file fails" tester "${T_REASON}src/a.c is not one" s_src_modify
case_bad "S36-AC-4: the implementer writing a test file fails with the implementer reason" implementer "${I_REASON}x.test.sh is one" s_test_file
case_bad "S36-AC-4: the implementer writing a fixture fails" implementer "${I_REASON}testdata/f.txt is one" s_fixture
case_bad "S36-AC-4: the implementer writing a spec file fails" implementer "${I_REASON}nodes/M.md is one" s_spec_new
case_bad "S36-AC-4: the implementer changing a spec file fails" implementer "${I_REASON}nodes/N.md is one" s_spec_modify
case_bad "S36-AC-4: the reviewer writing a file fails with the reviewer reason" reviewer "$R_REASON" s_src_new
case_bad "S36-AC-4: the reviewer writing a test file fails" reviewer "$R_REASON" s_test_file
case_bad "S36-AC-4: the reviewer making a commit fails" reviewer "$R_REASON" s_src_commit
case_bad "S36-AC-4: the reviewer moving HEAD with an empty commit fails" reviewer "$R_REASON" s_empty_commit
case_bad "S36-AC-4: the reviewer staging a path fails" reviewer "$R_REASON" s_add_modified
case_bad "S36-AC-4: the reviewer changing only the index fails" reviewer "$R_REASON" s_index_only
case_bad "S36-AC-4: the reviewer changing the branch fails" reviewer "$R_REASON" s_branch_change
case_bad "S36-AC-4: the reviewer writing an ignored file fails" reviewer "$R_REASON" s_ignored_log

# ---- S36-AC-4: caught however the forbidden path was written
case_bad "S36-AC-4: a source file the tester committed is caught" tester "${T_REASON}src/c.c is not one" s_src_commit
case_bad "S36-AC-4: a source file the tester staged (and removed from the tree) is caught" tester "${T_REASON}src/c.c is not one" s_src_stage
case_bad "S36-AC-4: a source file the tester left untracked is caught" tester "${T_REASON}src/c.c is not one" s_src_new
case_bad "S36-AC-4: a tracked source file the tester deleted is caught" tester "${T_REASON}src/b.c is not one" s_src_delete
case_bad "S36-AC-4: a source file the tester renamed is caught" tester "${T_REASON}src/" s_src_rename
case_bad "S36-AC-4: an ignored file the tester wrote is caught" tester "${T_REASON}build.log is not one" s_ignored_log
case_bad "S36-AC-4: an ignored file in an ignored folder the tester wrote is caught" tester "${T_REASON}ignored/o.txt is not one" s_ignored_dir
case_bad "S36-AC-4: a test file the implementer committed is caught" implementer "${I_REASON}x.test.sh is one" s_test_commit
case_bad "S36-AC-4: a test file the implementer staged is caught" implementer "${I_REASON}x.test.sh is one" s_test_stage
case_bad "S36-AC-4: a test file the implementer deleted is caught" implementer "${I_REASON}t/old.test.sh is one" s_test_delete
case_bad "S36-AC-4: a test file the implementer renamed is caught" implementer "${I_REASON}t/" s_test_rename
case_bad "S36-AC-4: an ignored test path the implementer wrote is caught" implementer "${I_REASON}testdata/tmp/f.txt is one" s_ignored_test_path

# a changed ignored file that was already there at the snapshot is named too
mk
printf 'old\n' >"$wt/build.log"
snapshot
printf 'new, longer\n' >"$wt/build.log"
badc "S36-AC-4: an ignored file the tester changed after the snapshot is caught" tester "${T_REASON}build.log is not one"

# ---- S36-AC-4: the snapshot's .noodlebot/roles.yaml decides, not the session's copy
# the snapshot lists roles.yaml itself as a test path, so the session may rewrite it; src/** is not in the snapshot's tests
WIDE="tests: ['t/**', '.noodlebot/roles.yaml']"
mk "$WIDE"
snapshot
printf "tests: ['t/**', 'src/**', '.noodlebot/roles.yaml']\n" >"$wt/.noodlebot/roles.yaml"
printf 'int a2;\n' >>"$wt/src/a.c"
badc "S36-AC-4: a roles.yaml the session widened is not used (the tester's src/a.c write fails)" tester "${T_REASON}src/a.c is not one"
# the snapshot lists src/** as tests; the session narrows or deletes its copy: the snapshot decides
NARROWABLE="tests: ['t/**', 'src/**', '.noodlebot/roles.yaml']"
mk "$NARROWABLE"
snapshot
printf "tests: ['t/**']\n" >"$wt/.noodlebot/roles.yaml"
printf 'int a2;\n' >>"$wt/src/a.c"
okc "S36-AC-4: a roles.yaml the session narrowed is not used (the tester's src/a.c write passes by the snapshot)" tester
mk "$NARROWABLE"
snapshot
rm "$wt/.noodlebot/roles.yaml"
printf 'int a2;\n' >>"$wt/src/a.c"
okc "S36-AC-4: a roles.yaml the session deleted is not missed (the tester's src/a.c write passes by the snapshot)" tester
mk "$NARROWABLE"
snapshot
RC check --worktree "$wt" --dir "$snap" --role tester --guard "$src/../plugin/hooks/guard.py"
if [ "$rc" = 0 ] && ownerr; then
	pass "S36-AC-4: check accepts --guard FILE (the plugin's guard.py)"
else
	fail "S36-AC-4: check accepts --guard FILE (rc=$rc, err: $err)"
fi

# ---- S36-AC-4: a sideways restart is checked against the first snapshot
mk
snapshot
first=$rc
printf 'int a2;\n' >>"$wt/src/a.c"
RC snapshot --worktree "$wt" --dir "$snap"
if [ "$first" = 0 ] && [ "$rc" = 0 ] && [ -f "$snap/complete" ]; then
	pass "S36-AC-4: a second snapshot of a complete SNAP exits 0 and leaves it complete"
else
	fail "S36-AC-4: a second snapshot of a complete SNAP exits 0 and leaves it complete (first rc=$first, rc=$rc, complete: $([ -f "$snap/complete" ] && echo yes || echo no))"
fi
badc "S36-AC-4: a forbidden write made before the second snapshot is still caught (first snapshot kept)" tester "${T_REASON}src/a.c is not one"

# ---- S36-AC-5 restore half: the worktree is put back to the snapshot
# state: HEAD, branch, index tree, status with ignored files, and every file's checksum (the .git folder apart)
state() {
	printf 'HEAD %s\nBRANCH %s\nTREE %s\n' "$(g rev-parse HEAD 2>&1)" "$(g symbolic-ref -q HEAD 2>&1)" "$(g write-tree 2>&1)"
	g status --porcelain --ignored
	(cd "$wt" && find . -name .git -prune -o -type f -exec cksum {} + | sort -k3)
}
# restore_case <name> <session fn> [<pre-snapshot fn>]: the session's changes make the state differ; restore puts it back
restore_case() {
	mk
	[ $# -lt 3 ] || "$3"
	snapshot
	_snaprc=$rc
	state >"$tmp/before.txt"
	"$2"
	state >"$tmp/dirty.txt"
	RC restore --worktree "$wt" --dir "$snap"
	_rrc=$rc
	_rerr=$err
	state >"$tmp/after.txt"
	if cmp -s "$tmp/before.txt" "$tmp/dirty.txt"; then
		fail "$1 (the session left the state unchanged: a broken case)"
	elif [ "$_snaprc" = 0 ] && [ "$_rrc" = 0 ] && cmp -s "$tmp/before.txt" "$tmp/after.txt"; then
		pass "$1"
	else
		fail "$1 (snapshot rc=$_snaprc, restore rc=$_rrc: $_rerr; first difference: $(diff "$tmp/before.txt" "$tmp/after.txt" | head -n 4 | tr '\n' '|'))"
	fi
}
r_commit() {
	printf 'int c;\n' >"$wt/src/c.c"
	g add src/c.c
	g commit -q -m c
}
r_modify() { printf 'int a2;\n' >>"$wt/src/a.c"; }
r_untracked() { printf 'u\n' >"$wt/src/u.c"; mkdir -p "$wt/newdir/sub" && printf 'u\n' >"$wt/newdir/sub/f"; }
r_ignored() {
	printf 'x\n' >"$wt/build.log"
	mkdir -p "$wt/ignored/deep" && printf 'x\n' >"$wt/ignored/deep/o.txt"
	mkdir -p "$wt/testdata/tmp" && printf 'x\n' >"$wt/testdata/tmp/f.txt"
}
r_delete() { rm "$wt/src/b.c"; rm -r "$wt/nodes"; }
r_rename() { g mv src/b.c src/d.c; g mv t/old.test.sh t/new.test.sh; }
r_stage() {
	printf 'int a2;\n' >>"$wt/src/a.c"
	g add src/a.c
	printf 'int n;\n' >"$wt/src/n.c"
	g add src/n.c
}
r_branch() {
	g checkout -q -b other
	printf 'int c;\n' >"$wt/src/c.c"
	g add src/c.c
	g commit -q -m c
}
r_detach() { g checkout -q --detach; printf 'int c;\n' >"$wt/src/c.c"; g add src/c.c; g commit -q -m c; }
r_mode() { chmod +x "$wt/src/a.c"; g update-index --chmod=+x src/b.c; }
r_all() {
	r_commit
	r_modify
	r_untracked
	r_ignored
	rm "$wt/src/b.c"
	g mv t/old.test.sh t/new.test.sh
	printf 'int z;\n' >"$wt/src/z.c"
	g add src/z.c
	g checkout -q -b other
	g commit -q -m z
}
pre_dirty() {
	printf '#!/bin/sh\n' >"$wt/pre.test.sh"
	printf 'u\n' >"$wt/untracked.txt"
	printf 'i\n' >"$wt/pre.log"
	mkdir -p "$wt/ignored" && printf 'cache\n' >"$wt/ignored/cache.txt"
	printf 'int a3;\n' >>"$wt/src/a.c"
	printf 'int s;\n' >"$wt/src/s.c"
	g add src/s.c
}

restore_case "S36-AC-5: restore undoes a commit (HEAD, index and files back)" r_commit
restore_case "S36-AC-5: restore undoes a change to a tracked file" r_modify
restore_case "S36-AC-5: restore removes the untracked files and folders the session created" r_untracked
restore_case "S36-AC-5: restore removes the ignored files and folders the session created" r_ignored
restore_case "S36-AC-5: restore brings back a deleted file and folder" r_delete
restore_case "S36-AC-5: restore undoes a rename (git mv)" r_rename
restore_case "S36-AC-5: restore undoes staged changes (the index is the snapshot's)" r_stage
restore_case "S36-AC-5: restore puts back the snapshot's branch" r_branch
restore_case "S36-AC-5: restore re-attaches the snapshot's branch after a detached commit" r_detach
restore_case "S36-AC-5: restore undoes a mode change" r_mode
restore_case "S36-AC-5: restore undoes a commit, a change, new, ignored, deleted, renamed and staged files and a branch together" r_all
restore_case "S36-AC-5: restore keeps what was already in the worktree at the snapshot and undoes the session's" r_all pre_dirty

# restore leaves a worktree the session did not touch as it is, and the check then passes again for the reviewer
mk
snapshot
r_all
RC restore --worktree "$wt" --dir "$snap"
okc "S36-AC-5: after restore the check finds nothing changed (the reviewer passes)" reviewer

# restore after the sideways second snapshot goes to the FIRST snapshot
mk
snapshot
state >"$tmp/first.txt"
r_modify
RC snapshot --worktree "$wt" --dir "$snap"
r_commit
RC restore --worktree "$wt" --dir "$snap"
state >"$tmp/after.txt"
if [ "$rc" = 0 ] && cmp -s "$tmp/first.txt" "$tmp/after.txt"; then
	pass "S36-AC-5: restore after a second snapshot call goes back to the first snapshot"
else
	fail "S36-AC-5: restore after a second snapshot call goes back to the first snapshot (rc=$rc: $err)"
fi

[ "$fails" = 0 ] || exit 1
echo "all role-check checks passed"
