#!/bin/sh
# D36-AC-1: a run of runtests.sh in the top folder of a Git checkout fails, with one `LOST ` line, when a test
# file removes a file Git tracks directly in that folder, or a `.git` that is a file.
#   sh scheduler/runtests-d36.test.sh   (make test)
#
# Every run is in a scratch checkout (or plain folder) with stub test files kept outside it. In the loss cases
# end-rm removes the entry and ends while wait-run is still running (it waits for end-rm's TIME line in the
# run's output), and later-next is not yet started (TEST_JOBS=2).
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
d=$(mktemp -d) && [ -d "$d" ] || exit 1
trap 'rm -rf "$d"' EXIT
real=$(cd "$d" && pwd -P) || exit 1

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR TEST_SHARD TEST_BUDGET_ENFORCE
# no repository above the scratch folder counts
export GIT_CEILING_DIRECTORIES="$real"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

# files <folder>: the top-folder files and one in a subfolder
files() {
	mkdir -p "$1/sub" || exit 1
	for f in .containerignore .gitignore plain.txt sub/inner.txt; do echo x >"$1/$f"; done
}
# checkout <folder> [git init options...]
checkout() {
	c=$1; shift
	files "$c"
	git init -q "$@" "$c" && git -C "$c" add -A -f && git -C "$c" commit -q -m base || exit 1
}

mkdir "$real/stubs"
# $REMOVE: the paths end-rm removes, relative to the folder of the run
cat >"$real/stubs/end-rm.test.sh" <<'STUB'
for p in $REMOVE; do rm -f "./$p" || exit 1; done
STUB
cat >"$real/stubs/wait-run.test.sh" <<'STUB'
. "$LIB"
wait_line 10 '^TIME .*end-rm\.test\.sh' "$OUT" || { echo "wait-run: end-rm was not reported"; exit 1; }
STUB
cat >"$real/stubs/later-next.test.sh" <<'STUB'
: >"$MARK"
STUB
echo 'exit 1' >"$real/stubs/bad.test.sh"

# run <name> <folder> <paths to remove> [extra test files...]: output in $out, status in $rc
run() {
	name=$1 where=$2 rem=$3; shift 3
	out=$real/$name.out mark=$real/$name.mark
	rm -f "$out" "$mark"
	(cd "$where" && REMOVE=$rem OUT=$out MARK=$mark LIB=$src/testdata/lib/common.sh TEST_JOBS=2 \
		sh "$src/runtests.sh" "$real/stubs/end-rm.test.sh" "$real/stubs/wait-run.test.sh" \
		"$real/stubs/later-next.test.sh" "$@") >"$out" 2>&1
	rc=$?
}
lost_count() { grep -c '^LOST ' "$out"; }

# loss <label> <folder> <entry>
loss() {
	l="D36-AC-1: $1"
	run "loss$3" "$2" "$3"
	if [ "$rc" -ne 0 ]; then pass "$l: the run exits non-zero"
	else fail "$l: the run exits non-zero (exit $rc)"; fi
	n=$(lost_count)
	if [ "$n" -eq 1 ]; then pass "$l: exactly one LOST line"
	else fail "$l: exactly one LOST line (got $n)"; fi
	line=$(grep '^LOST ' "$out" | head -n 1)
	for want in "$3" end-rm.test.sh wait-run.test.sh; do
		case $line in
		*"$want"*) pass "$l: the LOST line names $want" ;;
		*) fail "$l: the LOST line names $want (line: [$line])" ;;
		esac
	done
	case $line in
	'') fail "$l: the LOST line leaves out the unstarted later-next.test.sh (no LOST line)" ;;
	*later-next*) fail "$l: the LOST line leaves out the unstarted later-next.test.sh (line: [$line])" ;;
	*) pass "$l: the LOST line leaves out the unstarted later-next.test.sh" ;;
	esac
	if ! grep -q '^FAILED ' "$out"; then pass "$l: no FAILED line"
	else fail "$l: no FAILED line ($(grep '^FAILED ' "$out" | head -n 1))"; fi
	if [ -e "$mark" ] && [ "$(grep -c '^TIME ' "$out")" -eq 3 ]; then pass "$l: the remaining files run"
	else fail "$l: the remaining files run"; fi
	if [ ! -e "$2/$3" ]; then pass "$l: the removed entry is not restored"
	else fail "$l: the removed entry is not restored"; fi
}
# quiet <label> <name> <folder> <paths to remove> <expected status> [extra test files...]
quiet() {
	l="D36-AC-1: $1" qn=$2 q=$3 rem=$4 expect=$5; shift 5
	run "$qn" "$q" "$rem" "$@"
	if [ "$rc" -eq "$expect" ]; then pass "$l: exit status $expect"
	else fail "$l: exit status $expect (exit $rc)"; fi
	n=$(lost_count)
	if [ "$n" -eq 0 ]; then pass "$l: no LOST line"
	else fail "$l: no LOST line (got $n)"; fi
}

checkout "$real/c-dot"
loss "tracked dot file removed" "$real/c-dot" .containerignore
checkout "$real/c-plain"
loss "tracked plain file removed" "$real/c-plain" plain.txt
checkout "$real/c-gitfile" --separate-git-dir "$real/gitdir"
if [ -f "$real/c-gitfile/.git" ]; then loss ".git file removed" "$real/c-gitfile" .git
else fail "D36-AC-1: fixture has a .git that is a file"; fi

checkout "$real/c-keep"
quiet "checkout, nothing removed" keep "$real/c-keep" "" 0
quiet "checkout, nothing removed, a failing file" keepbad "$real/c-keep" "" 1 "$real/stubs/bad.test.sh"

files "$real/nogit"
quiet "no checkout, a file removed" nogit "$real/nogit" ".containerignore" 0
quiet "no checkout, a failing file" nogitbad "$real/nogit" "plain.txt" 1 "$real/stubs/bad.test.sh"

checkout "$real/c-sub"
quiet "run started in a subfolder of a checkout" sub "$real/c-sub/sub" "inner.txt ../.gitignore" 0

[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
echo "all checks passed"
