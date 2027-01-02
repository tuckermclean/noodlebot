#!/bin/sh
# S64-AC-1 and S64-AC-2: run-in-copy.py on scratch repositories with a linked worktree.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/../../../scheduler/testdata/lib/common.sh"
helper=$src/run-in-copy.py
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
tmp=$(cd "$tmp" && pwd -P) || exit 1
trap 'chmod -R u+rwX "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_COUNT GIT_CONFIG_GLOBAL
export GIT_CONFIG_NOSYSTEM=1 HOME="$tmp/home" GIT_OPTIONAL_LOCKS=0 GIT_CEILING_DIRECTORIES="$tmp"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
main=$tmp/main wt=$tmp/wt sc=$tmp/scratch
mkdir -p "$HOME" "$sc/sibling" "$tmp/plain" || exit 1
printf 'keep\n' >"$sc/sibling/file"

fixture() (
	set -e
	git init -q -b main "$main"
	cd "$main"
	mkdir sub
	printf '*.log\nskip/\n' >.gitignore
	for f in staged unstaged gone-staged gone-unstaged modeonly sub/file; do printf '%s base\n' "$f" >"$f"; done
	printf '#!/bin/sh\n' >run.sh
	chmod +x run.sh
	printf 'tracked but ignored\n' >tracked.log
	ln -s staged link
	git add .
	git add -f tracked.log
	git commit -qm one
	git update-ref refs/remotes/origin/main HEAD
	printf 'two\n' >two
	git add two
	git commit -qm two
	git worktree add -q -b node "$wt"
	cd "$wt"
	printf 'excl.tmp\n' >>"$main/.git/info/exclude"
	printf 'three\n' >three
	git add three
	git commit -qm three
	printf 'staged change\n' >staged
	printf 'added\n' >added
	git add staged added
	printf 'then unstaged\n' >>staged
	printf 'unstaged change\n' >unstaged
	printf 'changed tracked ignored\n' >tracked.log
	git rm -q gone-staged
	rm gone-unstaged
	chmod +x modeonly
	printf 'untracked\n' >sub/new
	printf 'private\n' >secret-mode
	chmod 600 secret-mode
	printf '#!/bin/sh\n' >new.sh
	chmod 755 new.sh
	ln -s sub/new newlink
	ln -s nowhere dangling
	mkdir skip
	printf 'ignored\n' >skip/data
	printf 'ignored\n' >noise.log
	printf 'ignored\n' >excl.tmp
)
fixture || { fail "S64-AC-1: fixture could not be made"; exit 1; }

# What a command sees of a repository: commit, branch, refs, index, status and every file.
cat >"$tmp/dump.sh" <<'EOS'
cd "$(git rev-parse --show-toplevel)" || exit 1
git rev-parse HEAD refs/remotes/origin/main refs/heads/main
git symbolic-ref HEAD
git log --format=%H
git ls-files -s
git status --porcelain --untracked-files=all
find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while read -r f; do
	if [ -L "$f" ]; then echo "link $(readlink "$f") $f"
	else echo "file $(stat -c %a "$f") $(git hash-object --no-filters "$f") $f"; fi
done
EOS
# Everything of the source that must not change: files with modes and times, index, refs, configuration.
snapshot() (
	cd "$wt" || exit 1
	find . -path ./.git -prune -o -printf '%y %m %s %T@ %l %p\n' | LC_ALL=C sort
	find . -path ./.git -prune -o -type f -exec sha256sum {} + | LC_ALL=C sort
	git symbolic-ref HEAD
	git rev-parse HEAD
	git for-each-ref
	git ls-files -s -v
	cat .git "$main/.git/config"
	git worktree list
)
# run <folder> <args of the helper...>: sets rc, $tmp/out and $tmp/err.
run() {
	_dir=$1; shift
	rc=0
	(cd "$_dir" && TMPDIR="${RUN_TMPDIR:-$sc}" timeout -k 1 10 python3 -I -B "$helper" "$@") >"$tmp/out" 2>"$tmp/err" || rc=$?
}
only_sibling() { [ "$(ls -A "$sc")" = sibling ] && [ "$(cat "$sc/sibling/file")" = keep ]; }
why() { printf 'exit %s: %s' "$rc" "$(tail -n 2 "$tmp/err" | paste -sd ' ' -)"; }

# AC-1
head=$(git -C "$wt" rev-parse HEAD)
cp "$(git -C "$wt" rev-parse --absolute-git-dir)/index" "$tmp/index" || exit 1
tree=$(cd "$wt" && GIT_INDEX_FILE="$tmp/index" git add -A && GIT_INDEX_FILE="$tmp/index" git write-tree) || exit 1
(cd "$wt" && sh "$tmp/dump.sh") | grep -v -e ' \./noise\.log$' -e ' \./skip/' -e ' \./excl\.tmp$' >"$tmp/expected"

run "$wt" -- sh "$tmp/dump.sh"
if [ "$rc" = 0 ] && cmp -s "$tmp/expected" "$tmp/out"; then
	pass "S64-AC-1: the command sees the same commit, branch, refs, changes, bytes, modes and links, and no ignored file"
else
	fail "S64-AC-1: the command sees the same commit, branch, refs, changes, bytes, modes and links, and no ignored file ($(why); $(diff "$tmp/expected" "$tmp/out" | head -n 4 | paste -sd ' ' -))"
fi
if grep -Fq "$(printf %.12s "$head")" "$tmp/err" && grep -Fq "$(printf %.12s "$tree")" "$tmp/err"; then
	pass "S64-AC-1: stderr names HEAD and the tree of the copied working files"
else
	fail "S64-AC-1: stderr names HEAD and the tree of the copied working files ($(why))"
fi

run "$wt/sub" -- sh -c 'git rev-parse --show-prefix; pwd -P; cat file; echo ERR-LINE >&2; exit 7'
cwd=$(sed -n 2p "$tmp/out")
case $cwd in "$sc"/*/sub) in_scratch=yes ;; *) in_scratch=no ;; esac
if [ "$rc" = 7 ] && [ "$in_scratch" = yes ] && grep -qx ERR-LINE "$tmp/err" &&
	[ "$(cat "$tmp/out")" = "$(printf 'sub/\n%s\nsub/file base' "$cwd")" ]; then
	pass "S64-AC-1: runs from the matching folder and returns stdout, stderr and exit status"
else
	fail "S64-AC-1: runs from the matching folder and returns stdout, stderr and exit status ($(why))"
fi
printf 'from stdin\n' | { run "$wt" -- cat; echo "$rc" >"$tmp/rc"; }
if [ "$(cat "$tmp/rc")" = 0 ] && [ "$(cat "$tmp/out")" = 'from stdin' ]; then
	pass "S64-AC-1: passes its input through"
else
	fail "S64-AC-1: passes its input through"
fi
for sig in TERM:143 KILL:137; do
	run "$wt" -- sh -c "kill -${sig%:*} \$\$"
	if [ "$rc" = "${sig#*:}" ]; then
		pass "S64-AC-1: a command ended by ${sig%:*} gives ${sig#*:}"
	else
		fail "S64-AC-1: a command ended by ${sig%:*} gives ${sig#*:} ($(why))"
	fi
done

# AC-2
cat >"$tmp/mutate.sh" <<'EOS'
set -e
echo new >made
echo more >>unstaged
rm -rf staged sub
echo ignored >made.log
git config s64.changed yes
git add -A
git commit -qm in-copy
git branch in-copy
git update-ref refs/remotes/origin/main HEAD
git update-ref refs/heads/main HEAD
echo MUTATED
EOS
snapshot >"$tmp/before"
unchanged() { snapshot >"$tmp/after" && cmp -s "$tmp/before" "$tmp/after"; }
for end in 0 7; do
	run "$wt" -- sh -c 'sh "$1" && exit "$2"' x "$tmp/mutate.sh" "$end"
	if [ "$rc" = "$end" ] && grep -qx MUTATED "$tmp/out" && unchanged && only_sibling; then
		pass "S64-AC-2: source unchanged and only the helper's scratch removed after a command that writes, commits and exits $end"
	else
		fail "S64-AC-2: source unchanged and only the helper's scratch removed after a command that writes, commits and exits $end ($(why))"
	fi
done

(cd "$wt" && TMPDIR="$sc" exec python3 -I -B "$helper" -- sh -c 'sh "$1" >/dev/null && : >"$2" && exec sleep 3' x \
	"$tmp/mutate.sh" "$tmp/ready") >"$tmp/out" 2>"$tmp/err" &
pid=$!
started() { [ -e "$tmp/ready" ] || ! kill -0 "$pid" 2>/dev/null; }
wait_until 8 started
kill -TERM "$pid" 2>/dev/null
rc=0
wait "$pid" || rc=$?
if [ -e "$tmp/ready" ] && [ "$rc" != 0 ] && unchanged && only_sibling; then
	pass "S64-AC-2: source unchanged and scratch removed after the helper is terminated"
else
	fail "S64-AC-2: source unchanged and scratch removed after the helper is terminated ($(why))"
fi

# The command makes TMPDIR read-only, so the helper cannot remove its own folder from it.
mkdir "$tmp/stuck" || exit 1
RUN_TMPDIR=$tmp/stuck
run "$wt" -- sh -c 'chmod a-w "$1" && echo LOCKED' x "$tmp/stuck"
unset RUN_TMPDIR
chmod u+w "$tmp/stuck"
left=$(find "$tmp/stuck" -mindepth 1 -maxdepth 1 | head -n 1)
if grep -qx LOCKED "$tmp/out" && [ -n "$left" ] && grep -Fq "$left" "$tmp/err"; then
	pass "S64-AC-2: a scratch folder that cannot be removed is named on stderr"
else
	fail "S64-AC-2: a scratch folder that cannot be removed is named on stderr ($(why))"
fi

# refused <label> <folder> <args...>: exit 125, an error line, the command (which would make $tmp/ran) not run.
refused() {
	_label=$1; shift
	rm -f "$tmp/ran"
	run "$@"
	if [ "$rc" = 125 ] && grep -q '^run-in-copy: error:' "$tmp/err" && [ ! -e "$tmp/ran" ] &&
		[ ! -e "$wt/written" ] && unchanged && only_sibling; then
		pass "S64-AC-2: refuses $_label"
	else
		fail "S64-AC-2: refuses $_label ($(why))"
	fi
}
refused "no command" "$wt"
refused "an empty command" "$wt" --
refused "a folder outside a worktree" "$tmp/plain" -- touch "$tmp/ran"
refused "an argument naming a new path in the source" "$wt" -- touch "$tmp/ran" "$wt/written"
refused "an argument naming a file in the source" "$wt/sub" -- sh -c ': >"$1"' x "$tmp/ran" "$wt/sub/file"
printf 'not a folder\n' >"$tmp/notdir"
RUN_TMPDIR=$tmp/notdir
refused "when the scratch folder cannot be made" "$wt" -- touch "$tmp/ran"
unset RUN_TMPDIR
printf 'unreadable\n' >"$wt/unreadable"
chmod 0 "$wt/unreadable"
# The snapshot cannot hash an unreadable file: take this one case's baseline with it in place.
snapshot >"$tmp/before" 2>/dev/null
unchanged() { snapshot >"$tmp/after" 2>/dev/null; cmp -s "$tmp/before" "$tmp/after"; }
refused "when the copy cannot be made" "$wt" -- touch "$tmp/ran"

[ "$fails" -eq 0 ]
