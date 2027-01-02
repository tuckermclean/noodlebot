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

# Exercise each candidate independently in a fresh linked worktree.
fresh() {
	candidate=$tmp/$1
	git -C "$main" worktree add -q --detach "$candidate" main || exit 1
}
fingerprint() {
	sha256sum "$1" && stat -c %y "$1"
}

fresh replaced
git -C "$candidate" switch -qc replaced || exit 1
mkdir "$candidate/d" "$tmp/outside" || exit 1
echo tracked >"$candidate/d/file"
git -C "$candidate" add d/file || exit 1
git -C "$candidate" commit -qm directory || exit 1
mv "$candidate/d" "$candidate/original" || exit 1
echo external >"$tmp/outside/file"
ln -s "$tmp/outside" "$candidate/d" || exit 1
fingerprint "$tmp/outside/file" >"$tmp/external.before" || exit 1
git -C "$candidate" status --porcelain >"$tmp/status" || exit 1
run "$candidate" -- sh -c 'test -L d && test "$(readlink d)" = "$1" && git status --porcelain && exit 17' x "$tmp/outside"
if [ "$rc" = 17 ] && cmp -s "$tmp/status" "$tmp/out"; then
	pass "S64-AC-1: a link replacing a tracked directory retains its target, status and command exit"
else
	fail "S64-AC-1: link replacing a tracked directory ($(why))"
fi
if fingerprint "$tmp/outside/file" >"$tmp/external.after" && cmp -s "$tmp/external.before" "$tmp/external.after"; then
	pass "S64-AC-2: the outside file retains its bytes and mtime"
else
	fail "S64-AC-2: the outside file changed"
fi

fresh detached
git -C "$candidate" commit -qm detached --allow-empty || exit 1
detached=$(git -C "$candidate" rev-parse HEAD) || exit 1
run "$candidate" -- sh -c 'if git symbolic-ref -q HEAD; then exit 1; fi; git rev-parse HEAD'
if [ "$rc" = 0 ] && [ "$(cat "$tmp/out")" = "$detached" ]; then
	pass "S64-AC-1: detached HEAD beyond all refs"
else
	fail "S64-AC-1: detached HEAD beyond all refs ($(why))"
fi

for kind in untracked gitlink; do
	fresh "$kind"
	git init -q "$candidate/nested" || exit 1
	echo eligible >"$candidate/nested/file"
	git -C "$candidate/nested" add file || exit 1
	git -C "$candidate/nested" commit -qm nested || exit 1
	if [ "$kind" = gitlink ]; then
		git -C "$candidate" -c advice.addEmbeddedRepo=false add nested || exit 1
		git -C "$candidate" ls-files -s nested | grep -q '^160000 ' || exit 1
	fi
	rm -f "$tmp/ran"
	run "$candidate" -- sh -c ': >"$1" && cat nested/file' x "$tmp/ran"
	if { [ "$rc" = 0 ] && cmp -s "$candidate/nested/file" "$tmp/out"; } ||
		{ [ "$rc" = 125 ] && grep -q '^run-in-copy: error:' "$tmp/err" && [ ! -e "$tmp/ran" ]; }; then
		pass "S64-AC-1 S64-AC-2: $kind nested repository content visible or refused before execution"
	else
		fail "S64-AC-1 S64-AC-2: $kind nested repository content visible or refused before execution ($(why))"
	fi
done

fresh modes
git -C "$candidate" config core.fileMode false || exit 1
chmod +x "$candidate/modeonly" || exit 1
git -C "$candidate" status --porcelain >"$tmp/status" || exit 1
index=$(git -C "$candidate" rev-parse --absolute-git-dir)/index
cp "$index" "$tmp/mode.index" || exit 1
tree=$(cd "$candidate" && export GIT_INDEX_FILE="$tmp/mode.index" && git add -A && git write-tree) || exit 1
run "$candidate" -- git status --porcelain
if [ "$rc" = 0 ] && cmp -s "$tmp/status" "$tmp/out" && grep -Fq "$(printf %.12s "$tree")" "$tmp/err"; then
	pass "S64-AC-1: core.fileMode=false governs status and reported tree"
else
	fail "S64-AC-1: core.fileMode=false expected tree $tree and source status, saw $(cat "$tmp/out") ($(why))"
fi

fresh stale
index=$(git -C "$candidate" rev-parse --absolute-git-dir)/index
touch -t 200001010000 "$candidate/staged" || exit 1
fingerprint "$index" >"$tmp/index.before" || exit 1
unset GIT_OPTIONAL_LOCKS
run "$candidate" -- git status --porcelain
if [ "$rc" = 0 ] && fingerprint "$index" >"$tmp/index.after" && cmp -s "$tmp/index.before" "$tmp/index.after"; then
	pass "S64-AC-2: stale linked worktree index retains checksum and mtime with optional locks enabled"
else
	fail "S64-AC-2: stale linked worktree index checksum and mtime ($(why))"
fi

fresh options
run "$candidate" -- sh -c 'echo started; echo report >"${1#--output=}"' x --output="$candidate/report"
if [ "$rc" = 125 ] && grep -q '^run-in-copy: error:' "$tmp/err" &&
	[ ! -s "$tmp/out" ] && [ ! -e "$candidate/report" ]; then
	pass "S64-AC-2: refuses an output option naming a source path before execution"
else
	fail "S64-AC-2: refuses an output option naming a source path ($(why); $(cat "$tmp/out"))"
fi
run "$candidate" -- sh -c 'echo ok >"${1#KEY=}" && cat "relative value"' x 'KEY=relative value'
if [ "$rc" = 0 ] && grep -qx ok "$tmp/out" && [ ! -e "$candidate/relative value" ]; then
	pass "S64-AC-2: relative assignment runs inside the copy"
else
	fail "S64-AC-2: relative assignment runs inside the copy ($(why))"
fi

fresh filtered
git -C "$candidate" config --local filter.strip.clean 'sed "/^# generated$/d"' || exit 1
echo 'document filter=strip' >"$candidate/.gitattributes"
printf "# generated\nbody\n" >"$candidate/document"
git -C "$candidate" add .gitattributes document || exit 1
git -C "$candidate" commit -qm filtered || exit 1
touch -t 200001010000 "$candidate/document" || exit 1
git -C "$candidate" status --porcelain >"$tmp/status" && [ ! -s "$tmp/status" ] || { cat "$tmp/status"; exit 1; }
index=$(git -C "$candidate" rev-parse --absolute-git-dir)/index
cp "$index" "$tmp/filter.index" || exit 1
tree=$(cd "$candidate" && export GIT_INDEX_FILE="$tmp/filter.index" && git add -A && git write-tree) || exit 1
run "$candidate" -- git status --porcelain
if [ "$rc" = 0 ] && cmp -s "$tmp/status" "$tmp/out" && grep -Fq "$(printf %.12s "$tree")" "$tmp/err"; then
	pass "S64-AC-1: local clean filter governs status and reported tree"
else
	fail "S64-AC-1: clean filter expected clean status and tree $tree, saw $(cat "$tmp/out") ($(why))"
fi

# Each launch gets its own module and empty directory so a prior cache cannot mask a write.
export PYTHONDONTWRITEBYTECODE=1
launch() (
	dir=$tmp/launch-$1
	expected=$2
	shift 2
	mkdir "$dir" && cd "$dir" || exit 1
	echo 'value = 64' >probe.py
	if [ "$1" = compile ]; then
		python3 -I -B -m py_compile probe.py || exit 1
	else
		"$@" -c 'import sys; sys.path.insert(0, "."); import probe; assert probe.value == 64' || exit 1
	fi
	[ "$(find . -name '*.pyc' | wc -l)" -eq "$expected" ]
)
matrix() {
	if launch "$@"; then
		pass "S64-AC-4: $1 writes $2 pyc"
	else
		fail "S64-AC-4: $1 expected $2 pyc"
	fi
}
matrix plain 0 python3
matrix plain-B 0 python3 -B
for flag in -I -E; do
	matrix "$flag" 1 python3 "$flag"
	matrix "$flag-B" 0 python3 "$flag" -B
done
matrix cleared 1 env -i PATH="$PATH" python3
matrix cleared-B 0 env -i PATH="$PATH" python3 -B
matrix py_compile 1 compile

# Exercise regime_files (including check-spec-diff.py) and an actual reviewer denial.
direct() (
	set -e
	git clone -q --local . "$tmp/$1"
	cd "$tmp/$1"
	test -z "$(find . -name __pycache__ -o -name '*.pyc')"
	case $1 in
		check-*)
			echo 'nodes: [{id: Example, name: example, owns: ["**"]}]' >docs/graph.yaml
			git add docs/graph.yaml
			git commit -qm ownership
			if [ "$1" = check-coverage ]; then
				python3 -I plugin/skills/node/check-coverage.py >result
				grep -qx 'PROBLEMS 0' result
			else
				python3 -I plugin/skills/node/check-owns-diff.py Example HEAD HEAD >result
				grep -q '^OWN GLOBS Example:' result
			fi ;;
		*)
			echo '{"tool_name":"Bash","tool_input":{"command":"git commit -m x"}}' >input
			status=0
			NOODLEBOT_ROLE=reviewer CLAUDE_PROJECT_DIR="$PWD" python3 -I "plugin/hooks/$1.py" <input 2>reason || status=$?
			test "$status" = 2
			grep -qi reviewer reason ;;
	esac
	cache=$(find . -name __pycache__ -o -name '*.pyc')
	test -z "$cache" || { echo "$cache"; exit 1; }
)
for entry in check-coverage check-owns-diff claude_code codex; do
	direct "$entry"
	if [ "$?" -eq 0 ]; then
		pass "S64-AC-4: $entry runs cache-free under -I"
	else
		fail "S64-AC-4: $entry must run cache-free under -I"
	fi
done

# A source path inside a longer argument. Take a new baseline: drop the unreadable file, which would make any copy
# fail and so hide a missing refusal, and list the worktrees added above.
rm -f "$wt/unreadable"
unchanged() { snapshot >"$tmp/after" && cmp -s "$tmp/before" "$tmp/after"; }
snapshot >"$tmp/before"
refused "a shell string that changes into the source" "$wt" -- sh -c "cd $wt && : >leak && : >$tmp/ran"
rm -f "$wt/leak"
refused "a path list that names the source" "$wt" -- env "PYTHONPATH=/nonexistent:$wt" touch "$tmp/ran"
refused "a shell string that writes in the git folder" "$wt" -- sh -c ": >$main/.git/leak && : >$tmp/ran"
rm -f "$main/.git/leak"
run "$wt" -- sh -c "echo $wt-other"
if [ "$rc" = 0 ] && [ "$(cat "$tmp/out")" = "$wt-other" ]; then
	pass "S64-AC-2: allows a text naming a sibling whose path starts with the source's"
else
	fail "S64-AC-2: allows a text naming a sibling whose path starts with the source's ($(why))"
fi

# A shallow source: the clone holds the last of the fixture's two commits on main.
shallow=$tmp/shallow
git clone -q --depth 1 "file://$main" "$shallow" &&
	[ "$(git -C "$shallow" rev-parse --is-shallow-repository)" = true ] || exit 1
printf 'staged change\n' >"$shallow/staged"
git -C "$shallow" add staged || exit 1
printf 'unstaged change\n' >"$shallow/unstaged"
printf 'untracked\n' >"$shallow/sub/new"
# shellcheck disable=SC2016
look='git rev-parse HEAD && { git symbolic-ref -q HEAD || echo detached; } && git log --format=%H && git status --porcelain'
for state in attached detached; do
	if [ "$state" = detached ]; then git -C "$shallow" checkout -q --detach || exit 1; fi
	(cd "$shallow" && sh -c "$look") >"$tmp/status" || exit 1
	run "$shallow" -- sh -c "$look"
	if [ "$rc" = 0 ] && cmp -s "$tmp/status" "$tmp/out"; then
		pass "S64-AC-1: a shallow source, $state, gives the same HEAD, log and status"
	else
		fail "S64-AC-1: a shallow source, $state, gives the same HEAD, log and status ($(why))"
	fi
done

[ "$fails" -eq 0 ]
