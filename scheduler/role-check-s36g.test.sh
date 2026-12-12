#!/bin/sh
# S36 codex-role-sessions, slice 8 rework (the reviewer's two must-fix findings on scheduler/role_check.py's put_back_config; the CLI is
# role-check.test.sh's, the F1/F2 cases are role-check-s36f.test.sh's):
#   G1 (S8-R1)  restore never follows a link planted at the temporary name `<gitdir>/config.restore`: a session that links it to a file
#       outside the worktree and changes the config must not make restore write that file or turn `<gitdir>/config` into a link:
#       the victim file keeps its content (or, when it did not exist, still does not exist), config is a regular file again with the
#       snapshot's keys, nothing named config.restore is left (file or link), restore exits 0, no script runs.
#   G2 (S8-R2)  a syntactically invalid configuration (an appended `[core`) is a changed configuration, not a failure of the check:
#       check exits 2 with the one-line reason (the tester's, the implementer's and the reviewer's: "git configuration or hooks" or, for
#       the reviewer, the read-only reason), restore exits 0 and puts the snapshot's configuration back (git config --list works,
#       the file the session wrote is gone, git status and ls-files work). A configuration truncated to zero bytes is a valid, plain change
#       of keys: check exits 2, restore puts the keys back.
# Each case runs in a plain repository and in a linked worktree (whose configuration is the common one). Every case builds its own scratch
# repositories under one mktemp -d folder.
#   sh scheduler/role-check-s36g.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S36-rolecheckg.XXXXXX") && [ -d "$tmp" ] || exit 1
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
d= R= W= wt= snap= marker= fsm= out= err= rc=0
RC() {
	out=$(python3 -I "$src/role_check.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
ownerr() { case $err in *"can't open file"* | *Traceback*) return 1 ;; esac; return 0; }
oneline() { case $err in '' | *'
'*) return 1 ;; esac; return 0; }
snapshot() { RC snapshot --worktree "$wt" --dir "$snap"; }
unran() { [ ! -e "$marker" ]; }
nomark() { if unran; then pass "$1"; else fail "$1 (the script ran $(grep -c . "$marker") time(s))"; fi; }
# chk <name> <role> <reason> [<reason2>]: check exits 2 with one stderr line holding the reason (or the second one)
chk() {
	RC check --worktree "$wt" --dir "$snap" --role "$2"
	case $err in *"$3"*) _hit=1 ;; *) _hit=0 ;; esac
	[ "$_hit" = 1 ] || case $err in *"${4:-$3}"*) _hit=1 ;; esac
	if [ "$rc" = 2 ] && [ "$_hit" = 1 ] && ownerr && oneline; then pass "$1"; else fail "$1 (rc=$rc, want exit 2, one line, with: $3; err: $err)"; fi
}
# mk: a repository R (main, one commit; src/a.c, t/old.test.sh, testdata/k.txt), and the paths of one case; mklinked: the session works in
# the linked worktree W of branch node/A. G is the git directory whose `config` the session changes (the common one in both).
mk() {
	nrep=$((nrep + 1))
	d=$tmp/r$nrep
	R=$d/R W=$d/W snap=$d/snap marker=$d/marker fsm=$d/fsm.sh
	mkdir -p "$R/src" "$R/t" "$R/testdata"
	git -C "$R" init -q -b main
	git -C "$R" config user.name tester
	git -C "$R" config user.email tester@example.invalid
	printf 'int a;\n' >"$R/src/a.c"
	printf '#!/bin/sh\n' >"$R/t/old.test.sh"
	printf 'k\n' >"$R/testdata/k.txt"
	git -C "$R" add -A
	git -C "$R" commit -q -m base
	printf '#!/bin/sh\necho ran >>%s\ncat\n' "$marker" >"$fsm"
	chmod +x "$fsm"
	wt=$R G=$R/.git
	printf 'victim-original\n' >"$d/victim"
}
mklinked() {
	mk
	git -C "$R" worktree add -q -b node/A "$W" >/dev/null 2>&1
	wt=$W
}
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }

# ---- G1: a link planted at <gitdir>/config.restore
g1() {
	_kind=$1 _mkfn=$2 _tgt=$3
	$_mkfn; snapshot
	case $_tgt in existing) _victim=$d/victim ;; *) _victim=$d/nofile ;; esac
	ln -s "$_victim" "$G/config.restore"
	git -C "$R" config user.name changed
	git -C "$R" config core.fsmonitor "$fsm"
	RC restore --worktree "$wt" --dir "$snap"
	if [ "$rc" = 0 ] && ownerr; then pass "G1-a: $_kind, link to a $_tgt file: restore exits 0"; else fail "G1-a: $_kind, link to a $_tgt file: restore exits 0 (rc=$rc, err: $err)"; fi
	if [ "$_tgt" = existing ]; then
		if [ "$(cat "$_victim" 2>/dev/null)" = victim-original ]; then pass "G1-b: $_kind: the file the link named is unchanged"; else fail "G1-b: $_kind: the file the link named is unchanged (now: $(head -c 80 "$_victim" 2>&1))"; fi
	else
		if [ ! -e "$_victim" ] && [ ! -L "$_victim" ]; then pass "G1-b: $_kind: the file the link named was not created"; else fail "G1-b: $_kind: the file the link named was not created"; fi
	fi
	if regular "$G/config"; then pass "G1-c: $_kind, $_tgt: <gitdir>/config is a regular file, not a link"; else fail "G1-c: $_kind, $_tgt: <gitdir>/config is a regular file, not a link"; fi
	if [ -z "$(git -C "$R" config --get core.fsmonitor 2>/dev/null)" ] && [ "$(git -C "$R" config --get user.name 2>/dev/null)" = tester ]; then
		pass "G1-d: $_kind, $_tgt: the snapshot's keys are back (core.fsmonitor gone, user.name tester)"
	else
		fail "G1-d: $_kind, $_tgt: the snapshot's keys are back (core.fsmonitor: $(git -C "$R" config --get core.fsmonitor 2>&1); user.name: $(git -C "$R" config --get user.name 2>&1))"
	fi
	if [ ! -e "$G/config.restore" ] && [ ! -L "$G/config.restore" ]; then pass "G1-e: $_kind, $_tgt: no config.restore is left (file or link)"; else fail "G1-e: $_kind, $_tgt: no config.restore is left (file or link)"; fi
	nomark "G1-f: $_kind, $_tgt: restore ran no script"
}
echo "== G1: a link planted at <gitdir>/config.restore is never followed"
g1 "plain repository" mk existing
g1 "plain repository" mk missing
g1 "linked worktree" mklinked existing
g1 "linked worktree" mklinked missing

# ---- G2: an invalid configuration is a changed one
g2() {
	_kind=$1 _mkfn=$2
	$_mkfn; snapshot
	printf '[core\n' >>"$G/config"
	printf 'int n;\n' >"$wt/src/new.c"
	chk "G2-a: $_kind, invalid config and src/new.c: the tester's check exits 2, one line, the configuration reason" tester "$C_REASON"
	chk "G2-b: $_kind: the implementer's check exits 2, one line, the configuration reason" implementer "$C_REASON"
	chk "G2-c: $_kind: the reviewer's check exits 2, one line, the read-only or the configuration reason" reviewer "$R_REASON" "$C_REASON"
	RC restore --worktree "$wt" --dir "$snap"
	if [ "$rc" = 0 ] && ownerr; then pass "G2-d: $_kind: restore exits 0"; else fail "G2-d: $_kind: restore exits 0 (rc=$rc, err: $err)"; fi
	if git -C "$wt" config --list >/dev/null 2>&1 && [ "$(git -C "$wt" config --get user.name 2>/dev/null)" = tester ]; then
		pass "G2-e: $_kind: git config --list works again, with the snapshot's keys"
	else
		fail "G2-e: $_kind: git config --list works again, with the snapshot's keys ($(git -C "$wt" config --list 2>&1 | head -n 2))"
	fi
	if [ ! -e "$wt/src/new.c" ]; then pass "G2-f: $_kind: src/new.c is gone"; else fail "G2-f: $_kind: src/new.c is gone"; fi
	if [ "$(git -C "$wt" ls-files 2>/dev/null | grep -c .)" -ge 3 ] && [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ]; then
		pass "G2-g: $_kind: git ls-files and git status work, the worktree is clean"
	else
		fail "G2-g: $_kind: git ls-files and git status work, the worktree is clean ($(git -C "$wt" status --porcelain 2>&1 | head -n 2))"
	fi
}
echo "== G2: an unterminated section header appended to the configuration"
g2 "plain repository" mk
g2 "linked worktree" mklinked

# a configuration truncated to zero bytes is valid: a plain change of keys
g2z() {
	_kind=$1 _mkfn=$2
	$_mkfn; snapshot
	: >"$G/config"
	chk "G2-h: $_kind, config truncated to zero bytes: the tester's check exits 2, one line, the configuration reason" tester "$C_REASON"
	RC restore --worktree "$wt" --dir "$snap"
	if [ "$rc" = 0 ] && ownerr; then pass "G2-i: $_kind, truncated config: restore exits 0"; else fail "G2-i: $_kind, truncated config: restore exits 0 (rc=$rc, err: $err)"; fi
	if [ "$(git -C "$wt" config --get user.name 2>/dev/null)" = tester ] && [ "$(git -C "$wt" config --get user.email 2>/dev/null)" = tester@example.invalid ]; then
		pass "G2-j: $_kind, truncated config: restore put the keys back"
	else
		fail "G2-j: $_kind, truncated config: restore put the keys back (user.name: $(git -C "$wt" config --get user.name 2>&1))"
	fi
}
echo "== G2: a configuration truncated to zero bytes"
g2z "plain repository" mk
g2z "linked worktree" mklinked

[ "$fails" = 0 ] || exit 1
echo "all role-check-s36g checks passed"
