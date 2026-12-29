#!/bin/sh
# Tests the role guard (guard.py) on `git commit` during a merge (R03): a test or spec path staged exactly as git merged
# it is not judged; everything else is. Each case builds a scratch repository with real branches.
#   sh plugin/hooks/guard-merge.test.sh   (make test)
guard=$(cd "$(dirname "$0")" && pwd -P)/guard.py
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
d=$(mktemp -d) && [ -d "$d" ] || exit 1
trap 'rm -rf "$d"' EXIT

fails=0
ok() { printf 'PASS: %s\n' "$1"; }
bad() { printf 'FAIL: %s\n' "$1"; fails=$((fails + 1)); }
# need <desc> <command...> : a fact the following case relies on
need() { n_desc=$1; shift; "$@" >/dev/null 2>&1 || bad "setup: $n_desc"; }

g() { git -C "$r" "$@" </dev/null >/dev/null 2>&1; }
# put <path> <line...> : writes the file in the scratch repository
put() { p_file=$r/$1; shift; mkdir -p "$(dirname "$p_file")" && printf '%s\n' "$@" >"$p_file"; }
save() { g add -A && g commit -m "$1" || bad "setup: commit $1 in $r"; }

# new <name> : a repository with one base commit, left on branch main; sets r
new() {
	r=$d/$1
	git init -q -b main "$r" </dev/null || bad "setup: git init $r"
	g config user.name t; g config user.email t@example.invalid; g config commit.gpgsign false
	put src.txt base
	put chg.test.sh one two three four five six seven
	put rm.test.sh 'removed by the incoming side'
	put mine.test.sh 'changed by the branch only'
	put SPEC.md spec
	save base
}
# incoming: commits made after this go to branch inc; ours: back to main
incoming() { g checkout -b inc main || bad "setup: branch inc in $r"; }
ours() { g checkout main || bad "setup: checkout main in $r"; }
# merge : merges inc into main without committing (a conflict stops it too)
merge() { g merge --no-ff --no-commit inc; need "MERGE_HEAD after the merge in $r" test -f "$r/.git/MERGE_HEAD"; }
unmerged() { [ -n "$(git -C "$r" ls-files -u -- "$1")" ]; }
no_unmerged() { [ -z "$(git -C "$r" ls-files -u)" ]; }
staged_differs() { ! git -C "$r" diff --cached --quiet HEAD -- "$1"; }

# decide <role> <command> : sets rc and err
decide() { err=$(python3 -I -B "$guard" --role "$1" --kind shell --root "$r" --command="$2" </dev/null 2>&1 >/dev/null); rc=$?; }
# allow <desc> <role> [command] : exit 0 with nothing on stderr (an ignored internal error also exits 0)
allow() {
	decide "$2" "${3:-git commit -m x}"
	if [ "$rc" -eq 0 ] && [ -z "$err" ]; then ok "$1"; else bad "$1: want allow, got exit $rc: $err"; fi
}
# refuse <desc> <path> <role> [command] : exit 2 and the reason names the path
refuse() {
	decide "$3" "${4:-git commit -m x}"
	case $rc:$err in
	2:*" $2 is one"*) ok "$1" ;;
	*) bad "$1: want block naming $2, got exit $rc: $err" ;;
	esac
}

# ---------- R03-AC-1: conflict outside tests, incoming test (and spec) files changed, added and removed ----------
# ac1 <name> <with-specs 0|1>
ac1() {
	new "$1"
	incoming
	put src.txt incoming
	put chg.test.sh one two three four five six SEVEN
	put add.test.sh 'added by the incoming side'
	g rm rm.test.sh
	if [ "$2" = 1 ]; then put SPEC.md 'spec, incoming'; put nodes/B.md 'node B'; fi
	save incoming
	ours
	put src.txt ours
	save ours
	merge
	need "$1: src.txt is in conflict" unmerged src.txt
	put src.txt resolved
	g add src.txt
	need "$1: nothing left unmerged" no_unmerged
}
ac1 ac1-orch 0
allow "R03-AC-1: orchestrator commits a resolved merge carrying incoming test changes, additions and removals" orchestrator
ac1 ac1-impl 1
allow "R03-AC-1: implementer commits a resolved merge that also carries incoming spec files" implementer

# ---------- R03-AC-2: both sides changed one test file in different places ----------
new ac2
incoming
put chg.test.sh one two three four five six SEVEN
save incoming
ours
put chg.test.sh ONE two three four five six seven
save ours
merge
need "ac2: the merge is clean" no_unmerged
need "ac2: the result differs from HEAD" staged_differs chg.test.sh
need "ac2: the result differs from the incoming side" sh -c "! git -C '$r' diff --cached --quiet inc -- chg.test.sh"
allow "R03-AC-2: orchestrator commits a test file git merged cleanly from both sides" orchestrator
allow "R03-AC-2: implementer commits a test file git merged cleanly from both sides" implementer

# ---------- R03-AC-3: a staged result that is neither HEAD's nor git's merge ----------
# clean <name> : both sides move on; incoming changes chg.test.sh; main changes mine.test.sh and adds brn.test.sh
clean() {
	new "$1"
	incoming
	put chg.test.sh one two three four five six SEVEN
	[ -z "${2:-}" ] || put "$2" l1 l2 l3 l4 l5 l6 l7 l8 incoming
	save incoming
	ours
	put mine.test.sh 'changed by the branch only, more'
	put brn.test.sh l1 l2 l3 l4 l5 l6 l7 l8 branch
	save ours
	merge
	need "$1: the merge is clean" no_unmerged
}
clean ac3-edit
put chg.test.sh one two three four five six SEVEN edited
g add chg.test.sh
refuse "R03-AC-3: a line edited in a test file the incoming commit changed" chg.test.sh orchestrator

clean ac3-mode
chmod +x "$r/chg.test.sh"
g add chg.test.sh
refuse "R03-AC-3: the mode changed on a test file the incoming commit changed" chg.test.sh orchestrator

clean ac3-new
put new.test.sh 'in neither parent'
g add new.test.sh
refuse "R03-AC-3: a new test file that neither parent has" new.test.sh orchestrator

clean ac3-theirs
g checkout inc -- mine.test.sh
need "ac3-theirs: mine.test.sh differs from HEAD" staged_differs mine.test.sh
refuse "R03-AC-3: a test file only the branch changed, replaced by the incoming version" mine.test.sh orchestrator

clean ac3-remove
g rm -f brn.test.sh
need "ac3-remove: the removal is staged" staged_differs brn.test.sh
refuse "R03-AC-3: a test file only the branch added, removed" brn.test.sh orchestrator

clean ac3-rename sim.test.sh
g rm -f brn.test.sh
need "ac3-rename: git reports the removal and sim.test.sh as a rename" \
	sh -c "git -C '$r' diff --cached --name-status HEAD | grep -q '^R[0-9]*.brn\.test\.sh.sim\.test\.sh$'"
refuse "R03-AC-3: a branch-added test file removed while the incoming commit adds a similar file" brn.test.sh orchestrator

# ---------- R03-AC-4: a conflicted test path is never excused ----------
# conflict <name> : both sides change the same line of chg.test.sh
conflict() {
	new "$1"
	incoming
	put chg.test.sh one two three four five six incoming
	save incoming
	ours
	put chg.test.sh one two three four five six ours
	save ours
	merge
	need "$1: chg.test.sh is in conflict" unmerged chg.test.sh
}
conflict ac4-theirs
g checkout --theirs -- chg.test.sh
g add chg.test.sh
refuse "R03-AC-4: a conflict resolved by taking the incoming side whole" chg.test.sh orchestrator

conflict ac4-both
put chg.test.sh one two three four five six ours incoming
g add chg.test.sh
refuse "R03-AC-4: a conflict resolved by keeping both sides' lines" chg.test.sh orchestrator

# The branch modified the file, the incoming commit removed it; the resolution removes it.
new ac4-moddel
incoming
g rm chg.test.sh
save incoming
ours
put chg.test.sh one two three four five six ours
save ours
merge
need "ac4-moddel: chg.test.sh is in conflict" unmerged chg.test.sh
g rm -f chg.test.sh
refuse "R03-AC-4: a removal of a file the branch modified and the incoming commit removed" chg.test.sh orchestrator

# The reverse: the branch removed it, the incoming commit modified it; git's merge tree holds the incoming version,
# so only the conflict report keeps it from being excused.
new ac4-delmod
incoming
put chg.test.sh one two three four five six incoming
save incoming
ours
g rm chg.test.sh
save ours
merge
need "ac4-delmod: chg.test.sh is in conflict" unmerged chg.test.sh
g add chg.test.sh
need "ac4-delmod: the incoming version is staged" staged_differs chg.test.sh
refuse "R03-AC-4: a file the branch removed, resolved to the incoming modified version" chg.test.sh orchestrator

# ---------- R03-AC-5: no excuse for paths the command handles, or without one computable merge ----------
# one <name> : a clean merge whose only incoming test change is chg.test.sh
one() {
	new "$1"
	incoming
	put chg.test.sh one two three four five six SEVEN
	save incoming
	ours
	put src.txt ours
	save ours
	merge
	need "$1: chg.test.sh is staged" staged_differs chg.test.sh
}
one ac5-add
refuse "R03-AC-5: a path the same command adds" chg.test.sh orchestrator 'git add chg.test.sh && git commit -m x'
refuse "R03-AC-5: a path the same command names to commit" chg.test.sh orchestrator 'git commit -m x chg.test.sh'
refuse "R03-AC-5: a path the same command removes" chg.test.sh orchestrator 'git rm -f chg.test.sh && git commit -m x'

one ac5-nohead
g merge --quit
need "ac5-nohead: no MERGE_HEAD" test ! -e "$r/.git/MERGE_HEAD"
need "ac5-nohead: chg.test.sh is still staged" staged_differs chg.test.sh
refuse "R03-AC-5: no MERGE_HEAD" chg.test.sh orchestrator

new ac5-octopus
incoming
put chg.test.sh one two three four five six SEVEN
save incoming
g checkout -b inc2 main
put other.txt second
save incoming2
ours
put src.txt ours
save ours
g merge --no-ff --no-commit inc inc2
need "ac5-octopus: MERGE_HEAD names two commits" sh -c "[ \$(wc -l <'$r/.git/MERGE_HEAD') -eq 2 ]"
need "ac5-octopus: chg.test.sh is staged" staged_differs chg.test.sh
refuse "R03-AC-5: MERGE_HEAD names more than one commit" chg.test.sh orchestrator

new ac5-unrelated
g checkout --orphan inc
g rm -rf .
put far.test.sh 'from an unrelated history'
save unrelated
ours
g merge --no-commit --allow-unrelated-histories inc
need "ac5-unrelated: MERGE_HEAD exists" test -f "$r/.git/MERGE_HEAD"
need "ac5-unrelated: no common ancestor" sh -c "! git -C '$r' merge-base HEAD inc"
need "ac5-unrelated: far.test.sh is staged" staged_differs far.test.sh
refuse "R03-AC-5: git cannot compute the merge (unrelated histories)" far.test.sh orchestrator

# ---------- R03-AC-4, AC-3: a file/directory conflict moves the file to <path>~<side>; <path> is not excused ----------
# filedir <name> <1: x.test.sh is in the base and the branch changes it | 0: only the branch adds it>
filedir() {
	new "$1"
	[ "$2" = 0 ] || { put x.test.sh one; save 'base x'; }
	incoming
	[ "$2" = 0 ] || g rm x.test.sh
	put x.test.sh/helper helper
	save incoming
	ours
	put x.test.sh one ours
	save ours
	merge
	need "$1: git moved the branch's file aside" test -f "$r/x.test.sh~HEAD"
	g rm -f 'x.test.sh~HEAD'
	need "$1: nothing left unmerged" no_unmerged
	need "$1: x.test.sh/helper is staged" staged_differs x.test.sh/helper
}
filedir ac4-filedir 1
refuse "R03-AC-4: a file the branch modified, removed by the incoming commit for a directory, then dropped" x.test.sh orchestrator
filedir ac3-filedir 0
refuse "R03-AC-3: a file only the branch added, where the incoming commit adds a directory, then dropped" x.test.sh orchestrator

# The incoming commit renames a.test.sh onto a path that is a directory on the branch.
new ac4-rename-filedir
put a.test.sh l1 l2 l3 l4 l5 l6 l7 l8
save 'base a'
incoming
g mv a.test.sh moved
save incoming
ours
put a.test.sh l1 l2 l3 l4 l5 l6 l7 l8 branch
put moved/inner inner
save ours
merge
aside=$(git -C "$r" ls-files -u | sed -n 's/^.*	\(moved~.*\)$/\1/p' | head -n 1)
need "ac4-rename-filedir: git moved the renamed file aside" test -n "$aside"
g rm -f "$aside"
need "ac4-rename-filedir: nothing left unmerged" no_unmerged
need "ac4-rename-filedir: the removal of a.test.sh is staged" staged_differs a.test.sh
refuse "R03-AC-4: a file the branch modified, renamed by the incoming commit into a file/directory conflict, then dropped" a.test.sh orchestrator

# ---------- R03-AC-5: a path the same command handles through a directory, a pattern, mv or stage ----------
new ac5-operands
put d/a.test.sh one
save 'base d'
incoming
put d/a.test.sh one incoming
save incoming
ours
put src.txt ours
save ours
merge
need "ac5-operands: d/a.test.sh is staged" staged_differs d/a.test.sh
# handled <desc> <command>
handled() { refuse "R03-AC-5: a path the same command handles: $1" d/a.test.sh orchestrator "$2"; }
handled 'git mv of the file' 'git mv d/a.test.sh d/a.txt && git commit -m x'
handled 'git rm -r of its directory' 'git rm -rf d && git commit -m x'
handled 'git add of its directory' 'git add d && git commit -m x'
handled 'git commit -i of its directory' 'git commit -m x -i d'
handled 'git stage of the file' 'git stage d/a.test.sh && git commit -m x'
handled 'git add of the top pathspec' 'git add :/ && git commit -m x'
handled 'git add of a pattern' "git add 'd/*' && git commit -m x"
allow "R03-AC-5: adding another file in the same command keeps the excuse" orchestrator 'git add src.txt && git commit -m x'

# ---------- R03-AC-4, AC-3: a conflict that moved the branch's test file elsewhere; dropping it is not excused ----------
# The incoming commit renames a.test.sh and both sides edit the same line; the conflict is under the new name only.
new ac4-ren-conflict
put a.test.sh l1 l2 l3 l4 l5 l6 l7 l8
save 'base a'
incoming
g mv a.test.sh c.test.sh
put c.test.sh l1 l2 l3 l4 l5 l6 l7 incoming
save incoming
ours
put a.test.sh l1 l2 l3 l4 l5 l6 l7 branch
save ours
merge
need "ac4-ren-conflict: c.test.sh is in conflict" unmerged c.test.sh
g rm -f c.test.sh
need "ac4-ren-conflict: nothing left unmerged" no_unmerged
refuse "R03-AC-4: a file the branch modified, renamed by the incoming commit with a conflict, then dropped" a.test.sh orchestrator

# The incoming commit renames a.test.sh onto a file the branch adds; keeping the branch's file drops a.test.sh's edits.
new ac4-ren-add
put a.test.sh l1 l2 l3 l4 l5 l6 l7 l8
save 'base a'
incoming
g mv a.test.sh b.txt
put b.txt l1 l2 l3 l4 l5 l6 l7 incoming
save incoming
ours
put a.test.sh branch l2 l3 l4 l5 l6 l7 l8
put b.txt 'added by the branch'
save ours
merge
need "ac4-ren-add: b.txt is in conflict" unmerged b.txt
g checkout HEAD -- b.txt
need "ac4-ren-add: nothing left unmerged" no_unmerged
need "ac4-ren-add: the removal of a.test.sh is staged" staged_differs a.test.sh
refuse "R03-AC-4: a file the branch modified, renamed by the incoming commit onto a file the branch adds" a.test.sh orchestrator

# The incoming commit renames the directory t; git moves the branch's new file into u, which is then dropped.
new ac3-dirren
put t/x.test.sh l1 l2 l3 l4 l5 l6 l7 l8
save 'base t'
incoming
g mv t u
save incoming
ours
put t/new.test.sh 'added by the branch'
save ours
merge
need "ac3-dirren: u/new.test.sh is in conflict" unmerged u/new.test.sh
g rm -f u/new.test.sh
need "ac3-dirren: nothing left unmerged" no_unmerged
need "ac3-dirren: the removal of t/new.test.sh is staged" staged_differs t/new.test.sh
refuse "R03-AC-3: a file only the branch added, moved by the incoming directory rename, then dropped" t/new.test.sh orchestrator

# A conflict elsewhere does not end the excuse for an incoming rename of a file the branch did not touch.
new ac1-ren
incoming
put src.txt incoming
g mv chg.test.sh ren.test.sh
save incoming
ours
put src.txt ours
save ours
merge
need "ac1-ren: src.txt is in conflict" unmerged src.txt
put src.txt resolved
g add src.txt
need "ac1-ren: nothing left unmerged" no_unmerged
need "ac1-ren: the removal of chg.test.sh is staged" staged_differs chg.test.sh
allow "R03-AC-1: orchestrator commits a resolved merge carrying an incoming rename of a test file" orchestrator

# ---------- R03-AC-5: the guard's root below the top of the repository ----------
new ac5-subroot
put d/a.test.sh one
save 'base d'
incoming
put d/a.test.sh one incoming
save incoming
ours
put src.txt ours
save ours
merge
need "ac5-subroot: d/a.test.sh is staged" staged_differs d/a.test.sh
err=$(python3 -I -B "$guard" --role orchestrator --kind shell --root "$r/d" \
	--command='git mv a.test.sh a.txt && git commit -m x' </dev/null 2>&1 >/dev/null); rc=$?
case $rc:$err in
2:*"a.test.sh is one"*) ok "R03-AC-5: a path the same command moves, with the root in a subdirectory" ;;
*) bad "R03-AC-5: a path the same command moves, with the root in a subdirectory: want block naming a.test.sh, got exit $rc: $err" ;;
esac

# ---------- R03-AC-5: a forced add of everything re-adds an ignored leftover over the incoming removal ----------
new ac5-force
incoming
g rm rm.test.sh
save incoming
ours
put src.txt ours
save ours
merge
put .git/info/exclude rm.test.sh
put rm.test.sh 'ignored leftover'
need "ac5-force: rm.test.sh is ignored" g check-ignore -q rm.test.sh
allow "R03-AC-5: without a forced add the incoming removal stays excused" orchestrator 'git add -A && git commit -m x'
refuse "R03-AC-5: a path the same command adds by force with -A" rm.test.sh orchestrator 'git add -A -f && git commit -m x'

[ "$fails" -eq 0 ] || { printf '%s failure(s)\n' "$fails"; exit 1; }
echo "all passed"
