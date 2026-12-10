#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py), slice E2a: the frozen-line count `prepare` makes in code into checks.md.
#   sh scheduler/reviewer-frozen.test.sh   (make test)
#
#   S16-AC-2 (last clause)  `prepare N` writes `checks.md` with a section `### frozen-line count` holding one line
#             `frozen-line count: <n>`: the `-` lines of diff.patch in files that exist at the merge base and are under the
#             frozen paths, which are the paths in backticks of the sentence naming `the frozen paths` in the "Building a
#             node" section of AGENTS.md at the BASE branch, never the head's copy; 0 for a PR that changes only spec files
#             (the base's **Spec files:** line, else SPEC.md, docs/graph.yaml and nodes/), also without that sentence;
#             `frozen-line count: unreadable` and a line `the base's AGENTS.md names no frozen paths` for any other PR whose
#             base has no such sentence.
# A real git world: the fake forge's repo.git with three bases (main: the sentence `Tests are the `*.test.sh` files and
# `scheduler/testdata/` (the frozen paths)`, wrapped over two lines as in this repository's AGENTS.md; main2: no sentence, a
# **Spec files:** line `SPEC.md`, `specs/`; main3: no sentence, no **Spec files:** line) and one branch per case. All scratch is
# under $tmp/S16; HOME is scratch and the real token script is never run.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
G=$tmp/S16
mkdir -p "$G/home" "$G/world" "$G/seed"
export HOME=$G/home XDG_CONFIG_HOME=$G/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
real_py=$(command -v python3)
rv=$src/reviewer.py
cp -R "$src/testdata/forge/fixture/." "$G/world/"
printf 'n00dl3b0t-reviewer[bot]\n' >"$G/home/reviewer-login"
export NOODLEBOT_FORGE_REVIEWER_LOGIN=$G/home/reviewer-login
repo=fake:$G/world
bare=$G/world/repo.git
w=$G/seed

g() { git -C "$w" "$@"; }
cm() { g add -A && g commit -q -m "$1"; }
git init -q "$w" && g checkout -q -b main || { echo "FAIL: the git world was not made"; exit 1; }

# ---- main: the base with the frozen-paths sentence
mkdir -p "$w/scheduler/testdata" "$w/sub" "$w/docs" "$w/nodes" "$w/unrelated"
cat >"$w/AGENTS.md" <<'EOF'
# AGENTS

## Building a node

- **Spec files:** `SPEC.md`, `docs/graph.yaml`, `nodes/` (a trailing slash marks a folder).
- **Tests:** keep `unrelated/` alone and run `make test` first. Tests are the `*.test.sh` files
  and `scheduler/testdata/` (the frozen paths). A red target has the form
  `sh scheduler/<name>.test.sh`.

## Other

Changing `other.txt` is fine.
EOF
printf 'l1\nl2\nl3\nl4\nl5\nl6\n' >"$w/a.test.sh"
printf 'b1\nb2\nb3\n' >"$w/sub/b.test.sh"
printf 'x1\nx2\nx3\n' >"$w/scheduler/testdata/x.txt"
printf 'o1\no2\no3\n' >"$w/other.txt"
printf 'u1\nu2\n' >"$w/unrelated/u.txt"
printf 's1\ns2\n' >"$w/SPEC.md"
printf 'g1\ng2\n' >"$w/docs/graph.yaml"
printf 'n1\nn2\n' >"$w/nodes/n.md"
cm 'base'
# ---- main2: no sentence, a Spec files line of its own; main3: no sentence, no Spec files line
g checkout -q -b main2 main
cat >"$w/AGENTS.md" <<'EOF'
# AGENTS

## Building a node

- **Spec files:** `SPEC.md`, `specs/` (a trailing slash marks a folder).
- **Tests:** run `make test` first. A red target has the form `sh scheduler/<name>.test.sh`.
EOF
cm 'base two: no frozen paths'
g checkout -q -b main3 main
printf '# AGENTS\n\n## Building a node\n\n- **Tests:** run `make test` first.\n' >"$w/AGENTS.md"
cm 'base three: no frozen paths, no spec files line'

# ---- the PR branches
br() { g checkout -q -b "$1" "$2"; }
# p1: changes one line and removes another of an existing *.test.sh -> 2
br p1 main
printf 'l1\nL2\nl3\nl5\nl6\n' >"$w/a.test.sh"
cm 'p1'
# p2: only adds a new test file and lines to an existing one -> 0
br p2 main
printf 'n1\nn2\n' >"$w/new.test.sh"
printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\n' >"$w/a.test.sh"
cm 'p2'
# p3: the head widens its AGENTS.md sentence to `other.txt` and removes a line of other.txt (not frozen at the base) and one of
# scheduler/testdata/x.txt (frozen at the base) -> 1
br p3 main
sed 's|^  and `scheduler/testdata/` (the frozen paths)|  and `scheduler/testdata/` and `other.txt` (the frozen paths)|' "$w/AGENTS.md" >"$w/AGENTS.new" && mv "$w/AGENTS.new" "$w/AGENTS.md"
printf 'o1\no3\n' >"$w/other.txt"
printf 'x1\nx3\n' >"$w/scheduler/testdata/x.txt"
cm 'p3'
# p3b: the head removes the sentence altogether and removes a line of a.test.sh -> 1 (not unreadable)
br p3b main
printf '# AGENTS\n\n## Building a node\n\n- **Tests:** run `make test` first.\n' >"$w/AGENTS.md"
printf 'l1\nl2\nl3\nl4\nl5\n' >"$w/a.test.sh"
cm 'p3b'
# p4: a base without the sentence, a non-spec PR -> unreadable
br p4 main2
printf 'l1\nL2\nl3\nl4\nl5\nl6\n' >"$w/a.test.sh"
cm 'p4'
# p5a: spec-only on main2 (spec files SPEC.md and specs/), no sentence -> 0
br p5a main2
printf 's1\n' >"$w/SPEC.md"
mkdir "$w/specs" && printf 'new spec\n' >"$w/specs/x.md"
cm 'p5a'
# p5b: spec-only on main3 (the default list: SPEC.md, docs/graph.yaml, nodes/), no sentence, lines removed -> 0
br p5b main3
printf 's2\n' >"$w/SPEC.md"
printf 'g2\n' >"$w/docs/graph.yaml"
printf 'n2\n' >"$w/nodes/n.md"
cm 'p5b'
# p6: a file the PR adds and changes (only the final diff counts), a removal in a file outside the frozen paths (other.txt,
# unrelated/u.txt), and one removed line of an existing frozen file -> 1
br p6 main
printf 'k1\nk2\nk3\n' >"$w/new.test.sh"
cm 'p6 add'
printf 'k1\nK2\nk3\n' >"$w/new.test.sh"
printf 'o1\no2\n' >"$w/other.txt"
printf 'u1\n' >"$w/unrelated/u.txt"
printf 'l1\nl2\nl3\nl4\nl5\n' >"$w/a.test.sh"
cm 'p6 change'
# p7: an existing frozen file deleted (3 lines) -> 3
br p7 main
rm "$w/sub/b.test.sh"
cm 'p7'
git init -q --bare "$bare"
g push -q "$bare" --all 2>/dev/null
for b in main main2 main3 p1 p2 p3 p3b p4 p5a p5b p6 p7; do
	git -C "$bare" rev-parse -q --verify "refs/heads/$b" >/dev/null || { echo "FAIL: the git world was not made ($b)"; exit 1; }
done

# ---- the forge's files: PR 21.. one per branch
: >"$G/prs.tsv"
n=20
for b in p1 p2 p3 p3b p4 p5a p5b p6 p7; do
	n=$((n + 1))
	case $b in p4|p5a) base=main2 ;; p5b) base=main3 ;; *) base=main ;; esac
	printf '%s\t%s\t%s\t%s\n' "$n" "$b" "$base" "$(git -C "$bare" rev-parse "refs/heads/$b")" >>"$G/prs.tsv"
	eval "N_$b=$n"
done
"$real_py" -I - "$G/world" "$G/prs.tsv" <<'PY'
import json, os, sys
world, tsv = sys.argv[1:3]
OWNER = {"login": "acme", "is_bot": False, "is_owner": True}
prs = []
for line in open(tsv):
    n, head, base, sha = line.rstrip("\n").split("\t")
    prs.append({"number": int(n), "title": "PR " + head, "body": "body of " + head, "state": "open", "head": head, "head_sha": sha,
                "base": base, "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
                "closed_at": None, "draft": False, "fork": False})
with open(os.path.join(world, "prs.json"), "w") as f:
    json.dump(prs, f)
fj = os.path.join(world, "forge.json")
fx = json.load(open(fj))
fx["capabilities"] = ["pin", "resolve_threads", "site", "visibility", "ci_logs"]
with open(fj, "w") as f:
    json.dump(fx, f)
PY

R=$G/r
mkdir -p "$R/state/proj" "$R/repos" && git init -q "$R/repos/proj"
S=$R/state/proj
cnt= nl=0 checks=
prep() { # prep <N>: run prepare from a folder outside the repositories; sets $rc, $checks (the job's checks.md), $cnt (the
	# value of its `frozen-line count:` line), $nl (how many such lines it has)
	(cd "$G" && "$real_py" "$rv" prepare "$1" --repo "$repo" --state "$S" --settle 0 >"$G/p.out" 2>"$G/p.err")
	rc=$?
	_job=$(sed -n 1p "$G/p.out"); _job=${_job%/}
	checks=${_job:-$G/no-job-made}/context/checks.md
	cnt=$(sed -n 's/^frozen-line count: //p' "$checks" 2>/dev/null | head -n 1)
	nl=$(grep -c '^frozen-line count:' "$checks" 2>/dev/null)
	[ -n "$nl" ] || nl=0
}
expect() { # expect <branch> <value> <what>
	eval "_n=\$N_$1"
	prep "$_n"
	if [ "$rc" -eq 0 ] && [ "$nl" -eq 1 ] && [ "$cnt" = "$2" ]; then pass "S16-AC-2: $3: checks.md holds exactly one 'frozen-line count: $2'"
	else fail "S16-AC-2: $3: checks.md holds exactly one 'frozen-line count: $2' (rc=$rc, $nl count lines, value '$cnt': $(head -n 1 "$G/p.err"))"; fi
}

expect p1 2 "a head that changes one line and removes another of an existing *.test.sh counts 2"
grep -qx '### frozen-line count' "$checks" 2>/dev/null && ! grep -qF "names no frozen paths" "$checks" 2>/dev/null \
	&& pass "S16-AC-2: checks.md has the section '### frozen-line count' and, for a count, no 'names no frozen paths' line" \
	|| fail "S16-AC-2: checks.md has the section '### frozen-line count' and, for a count, no 'names no frozen paths' line"
expect p2 0 "a head that only adds a new test file and lines to an existing one counts 0"
expect p3 1 "a head that widens the AGENTS.md sentence is counted with the base's paths (x.txt counts, other.txt does not)"
expect p3b 1 "a head that removes the AGENTS.md sentence is counted with the base's paths, not unreadable"
expect p6 1 "lines of a file the PR added and changed, and of files outside the frozen paths, are not counted"
expect p7 3 "a deleted existing frozen file counts all its lines"
expect p5a 0 "a spec-only PR (the base's Spec files line) counts 0 although the base has no sentence"
expect p5b 0 "a spec-only PR (the default spec files) counts 0 although the base has no sentence"

prep "$N_p4"
if [ "$rc" -eq 0 ] && [ "$nl" -eq 1 ] && [ "$cnt" = unreadable ] && grep -qF "the base's AGENTS.md names no frozen paths" "$checks" 2>/dev/null; then
	pass "S16-AC-2: a base AGENTS.md without the sentence gives 'frozen-line count: unreadable' and a line naming 'the base's AGENTS.md names no frozen paths'"
else fail "S16-AC-2: a base AGENTS.md without the sentence gives 'frozen-line count: unreadable' and a line naming 'the base's AGENTS.md names no frozen paths' (rc=$rc, $nl count lines, value '$cnt': $(head -n 1 "$G/p.err"))"; fi

# ---- more cases (S16-AC-2, the count's edges): a mixed PR, content that starts with dashes, C-quoted names, no AGENTS.md at the base
# q1: SPEC.md changes AND one line of a.test.sh is removed: a mixed PR is not spec-only -> 1
br q1 main
printf 'S1\ns2\n' >"$w/SPEC.md"
printf 'l1\nl2\nl3\nl4\nl5\n' >"$w/a.test.sh"
cm 'q1'
# main4: the base holds a test file whose content starts with dashes; q2 removes the lines `-- x` and `--- y` of it (diff lines
# `--- x` and `---- y`, which are removed lines of a hunk, not file headers) -> 2
g checkout -q -b main4 main
printf '%s\n' '-- x' '--- y' 'z' >"$w/d.test.sh"
cm 'base four: a file with dash-led lines'
br q2 main4
printf '%s\n' 'z' >"$w/d.test.sh"
cm 'q2'
# main5: the frozen paths are three exact names, one with a non-ASCII byte pair, one with a double quote, one with a space (git
# prints the first two C-quoted in the diff); q3, q4 and q5 each remove one line of one of them -> 1 each
e=$(printf '\303\251')
g checkout -q -b main5 main
cat >"$w/AGENTS.md" <<EOT
# AGENTS

## Building a node

- **Tests:** Tests are \`$e.test.sh\`, \`a"q.test.sh\` and \`sp ace.test.sh\` (the frozen paths). Run \`make test\` first.
EOT
printf 'e1\ne2\ne3\n' >"$w/$e.test.sh"
printf 'q1\nq2\nq3\n' >"$w/a\"q.test.sh"
printf 'w1\nw2\nw3\n' >"$w/sp ace.test.sh"
cm 'base five: quoted names'
br q3 main5
printf 'e1\ne3\n' >"$w/$e.test.sh"
cm 'q3'
br q4 main5
printf 'q1\nq3\n' >"$w/a\"q.test.sh"
cm 'q4'
br q5 main5
printf 'w1\nw3\n' >"$w/sp ace.test.sh"
cm 'q5'
# main6: no AGENTS.md at all; q6 removes a line of a.test.sh -> unreadable
g checkout -q -b main6 main
g rm -q AGENTS.md && g commit -q -m 'base six: no AGENTS.md'
br q6 main6
printf 'l1\nl2\nl3\nl4\nl5\n' >"$w/a.test.sh"
cm 'q6'
g push -q "$bare" --all 2>/dev/null
for b in main4 main5 main6 q1 q2 q3 q4 q5 q6; do
	git -C "$bare" rev-parse -q --verify "refs/heads/$b" >/dev/null || { echo "FAIL: the git world was not made ($b)"; exit 1; }
done
: >"$G/prs2.tsv"
n=30
for b in q1 q2 q3 q4 q5 q6; do
	n=$((n + 1))
	case $b in q2) base=main4 ;; q3|q4|q5) base=main5 ;; q6) base=main6 ;; *) base=main ;; esac
	printf '%s\t%s\t%s\t%s\n' "$n" "$b" "$base" "$(git -C "$bare" rev-parse "refs/heads/$b")" >>"$G/prs2.tsv"
	eval "N_$b=$n"
done
"$real_py" -I - "$G/world" "$G/prs2.tsv" <<'PY'
import json, os, sys
world, tsv = sys.argv[1:3]
OWNER = {"login": "acme", "is_bot": False, "is_owner": True}
pj = os.path.join(world, "prs.json")
prs = json.load(open(pj))
for line in open(tsv):
    n, head, base, sha = line.rstrip("\n").split("\t")
    prs.append({"number": int(n), "title": "PR " + head, "body": "body of " + head, "state": "open", "head": head, "head_sha": sha,
                "base": base, "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
                "closed_at": None, "draft": False, "fork": False})
with open(pj, "w") as f:
    json.dump(prs, f)
PY
expect q1 1 "a PR that changes SPEC.md and removes a line of a test file is not spec-only and counts 1"
expect q2 2 "removed lines whose text starts with dashes ('-- x', '--- y') count in a hunk"
expect q3 1 "a removed line of a file whose name has a non-ASCII character (C-quoted in the diff) counts 1"
expect q4 1 "a removed line of a file whose name has a double quote (C-quoted in the diff) counts 1"
expect q5 1 "a removed line of a file whose name has a space counts 1"
prep "$N_q6"
if [ "$rc" -eq 0 ] && [ "$nl" -eq 1 ] && [ "$cnt" = unreadable ] && grep -qF "the base's AGENTS.md names no frozen paths" "$checks" 2>/dev/null; then
	pass "S16-AC-2: a base without any AGENTS.md and a non-spec PR give 'frozen-line count: unreadable', the line naming it, and prepare exits 0"
else fail "S16-AC-2: a base without any AGENTS.md and a non-spec PR give 'frozen-line count: unreadable', the line naming it, and prepare exits 0 (rc=$rc, $nl count lines, value '$cnt': $(head -n 1 "$G/p.err"))"; fi

# ---- more cases (S16-AC-2, S16-AC-6): a frozen file renamed away. The count is U05's kind (a) form, `git diff <merge-base>..<head>
# -- <frozen paths>`, in which a rename is a deletion of the old file (every line removed) plus an addition of the new one;
# diff.patch is made with rename detection, so a rename shows no `-` line (or only the edited ones) and must not be counted from it.
# r1: sub/b.test.sh (3 lines) renamed out of the frozen paths, content unchanged -> 3
br r1 main
g mv sub/b.test.sh sub/b.sh.off
cm 'r1'
# r2: a.test.sh (6 lines) renamed to another frozen path, content unchanged -> 6 (the new file is an addition)
br r2 main
g mv a.test.sh z.test.sh
cm 'r2'
# r3: a.test.sh (6 lines) renamed out of the frozen paths with one line edited -> 6 (the old file's lines; the new content is an addition)
br r3 main
g mv a.test.sh a.sh.off
printf 'l1\nL2\nl3\nl4\nl5\nl6\n' >"$w/a.sh.off"
cm 'r3'
g push -q "$bare" --all 2>/dev/null
for b in r1 r2 r3; do
	git -C "$bare" rev-parse -q --verify "refs/heads/$b" >/dev/null || { echo "FAIL: the git world was not made ($b)"; exit 1; }
done
: >"$G/prs3.tsv"
n=40
for b in r1 r2 r3; do
	n=$((n + 1))
	printf '%s\t%s\t%s\t%s\n' "$n" "$b" main "$(git -C "$bare" rev-parse "refs/heads/$b")" >>"$G/prs3.tsv"
	eval "N_$b=$n"
done
"$real_py" -I - "$G/world" "$G/prs3.tsv" <<'PY'
import json, os, sys
world, tsv = sys.argv[1:3]
OWNER = {"login": "acme", "is_bot": False, "is_owner": True}
pj = os.path.join(world, "prs.json")
prs = json.load(open(pj))
for line in open(tsv):
    n, head, base, sha = line.rstrip("\n").split("\t")
    prs.append({"number": int(n), "title": "PR " + head, "body": "body of " + head, "state": "open", "head": head, "head_sha": sha,
                "base": base, "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
                "closed_at": None, "draft": False, "fork": False})
with open(pj, "w") as f:
    json.dump(prs, f)
PY
expect r1 3 "a frozen file renamed out of the frozen paths, content unchanged, counts all its 3 lines"
expect r2 6 "a frozen file renamed to another frozen path, content unchanged, counts all its 6 lines"
expect r3 6 "a frozen file renamed out of the frozen paths with one line edited counts all its 6 lines"

# ---- more cases (S16-AC-2, S16-AC-4): diff.patch keeps git's rename detection (GitHub's own diff has it, and `draft`/`post` anchor
# inline comments only on lines inside that diff's hunks), while the frozen-line count (r1..r3 above) is still made from a diff without it.
# main7: docs/a.md has 40 lines; s1 renames it to docs/b.md (not a frozen path) and edits its line 20 -> a rename header and one small hunk
g checkout -q -b main7 main
i=0; : >"$w/docs/a.md"; while [ "$i" -lt 40 ]; do i=$((i + 1)); printf 'a-line-%d\n' "$i" >>"$w/docs/a.md"; done
cm 'base seven: a 40-line docs/a.md'
br s1 main7
g mv docs/a.md docs/b.md
sed 's/^a-line-20$/EDITED-20/' "$w/docs/b.md" >"$w/docs/b.new" && mv "$w/docs/b.new" "$w/docs/b.md"
cm 's1'
g push -q "$bare" --all 2>/dev/null
git -C "$bare" rev-parse -q --verify refs/heads/s1 >/dev/null || { echo "FAIL: the git world was not made (s1)"; exit 1; }
N_s1=51
"$real_py" -I - "$G/world" "$N_s1" s1 main7 "$(git -C "$bare" rev-parse refs/heads/s1)" <<'PY'
import json, os, sys
world, n, head, base, sha = sys.argv[1:6]
OWNER = {"login": "acme", "is_bot": False, "is_owner": True}
pj = os.path.join(world, "prs.json")
prs = json.load(open(pj))
prs.append({"number": int(n), "title": "PR " + head, "body": "body of " + head, "state": "open", "head": head, "head_sha": sha,
            "base": base, "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
            "closed_at": None, "draft": False, "fork": False})
with open(pj, "w") as f:
    json.dump(prs, f)
PY
prep "$N_s1"
dp=$(dirname "$checks")/diff.patch
if [ "$rc" -eq 0 ] && grep -qx 'rename from docs/a.md' "$dp" 2>/dev/null && grep -qx 'rename to docs/b.md' "$dp" 2>/dev/null; then
	pass "S16-AC-4: diff.patch of a PR that renames a file holds 'rename from docs/a.md' and 'rename to docs/b.md' (rename detection kept)"
else fail "S16-AC-4: diff.patch of a PR that renames a file holds 'rename from docs/a.md' and 'rename to docs/b.md' (rename detection kept; rc=$rc: $(head -n 1 "$G/p.err"))"; fi
if [ "$rc" -eq 0 ] && grep -qx '+EDITED-20' "$dp" 2>/dev/null && ! grep -qx '+a-line-5' "$dp" 2>/dev/null && ! grep -qx '+a-line-17' "$dp" 2>/dev/null \
	&& [ "$(grep -c '^@@ ' "$dp")" -eq 1 ]; then
	pass "S16-AC-2: diff.patch of a renamed file with one edited line holds only that line's hunk (+EDITED-20, no '+' line of the unchanged lines)"
else fail "S16-AC-2: diff.patch of a renamed file with one edited line holds only that line's hunk (+EDITED-20, no '+' line of the unchanged lines; $(grep -c '^+a-line-' "$dp" 2>/dev/null) unchanged lines added)"; fi

[ "$fails" -eq 0 ] || exit 1
echo "reviewer-frozen.test.sh: all passed"
