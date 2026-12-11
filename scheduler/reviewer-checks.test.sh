#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py), slice E2b: the regime checks `prepare` runs into checks.md.
#   sh scheduler/reviewer-checks.test.sh   (make test)
#
#   S16-AC-2 (checks.md)  `prepare N` runs the DEPLOYED noodlebot's checkers (`<dir of reviewer.py>/../plugin/skills/node/check-*.py`,
#             never the head's) as `python3 -I`, in the worktree (or a scratch worktree), with no NOODLEBOT_FORGE* and no *TOKEN*
#             variable in their environment, and records each in checks.md as a section `### <name>`, `command: <cmd>`, `exit: <code>`
#             and the output in a fenced block:
#             - a PR that changes only spec files: check-regime.py, check-coverage.py and check-spec-diff.py at the head, and the same
#               three as `### <name> (merged onto the base)` on the head merged onto the current base in a scratch worktree (a
#               conflict is a section with a non-zero exit; the scratch worktree is removed afterwards);
#             - a `node/<ID>-*` PR: the RED commits (subjects `test(<ID>)`), the GREEN commits (the others), the last `Fresh review
#               (<verdict>) at <sha>` comment (none: said so) as informational sections (no `exit:`), and `check-owns-diff.py <ID> <base>
#               <head>` only when the base's docs/graph.yaml has `owns`;
#             - every PR: `### closing keywords` (exit 1 on close(s|d)/fix(es|ed)/resolve(s|d) + `#N` in the body or a commit message,
#               case-insensitive, colon optional, else 0) and the informational `### CI result` (the head and each run's conclusion).
# The "deployed noodlebot" is a scratch copy of scheduler/ under $tmp/S16/deployed with FAKE checkers beside it (they record their
# argv, cwd, environment and the files of their cwd, print a line and exit with a code kept in a file next to them) and a copy of the
# real check-spec-diff.py (which also says whether a PR is spec-only). A real git world: the fake forge's repo.git. All scratch is
# under $tmp/S16; HOME is scratch and the real token script is never run.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/S16"
G=$(cd "$tmp/S16" && pwd -P)
mkdir -p "$G/home" "$G/world" "$G/seed"
export HOME=$G/home XDG_CONFIG_HOME=$G/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
real_py=$(command -v python3)
cp -R "$src/testdata/forge/fixture/." "$G/world/"
printf 'n00dl3b0t-reviewer[bot]\n' >"$G/home/reviewer-login"
export NOODLEBOT_FORGE_REVIEWER_LOGIN=$G/home/reviewer-login
repo=fake:$G/world
bare=$G/world/repo.git
w=$G/seed
marker=$G/poison-marker
rec=$G/rec

# ---- the deployed noodlebot: a copy of scheduler/ and fake checkers beside it (<dir of reviewer.py>/../plugin/skills/node/)
dep=$G/deployed
cks=$dep/plugin/skills/node
mkdir -p "$dep/scheduler/testdata" "$cks"
cp "$src/forge.py" "$src/reviewer.py" "$src/unattended-review.md" "$dep/scheduler/" && cp -R "$src/forges" "$dep/scheduler/forges" \
	&& cp -R "$src/testdata/forge" "$dep/scheduler/testdata/forge" || { echo "FAIL: the deployed copy was not made"; exit 1; }
cat >"$G/fake.py" <<'EOF'
import os, sys
rec = "@REC@"
name = os.path.basename(__file__)
here = os.path.dirname(os.path.abspath(__file__))
os.makedirs(rec, exist_ok=True)
lines = ["cwd " + os.getcwd()]
lines += ["arg " + a for a in sys.argv[1:]]
lines += ["env " + k for k in sorted(os.environ)]
lines += ["ls " + e for e in sorted(os.listdir("."))]
try:
    lines.append("spec " + open("SPEC.md").readline().rstrip("\n"))
except OSError:
    pass
with open(os.path.join(rec, "%s.%d" % (name, os.getpid())), "w") as f:
    f.write("\n".join(lines) + "\n")
print("FAKE-OUT %s" % name)
try:
    code = int(open(os.path.join(here, "exit." + name)).read().strip())
except OSError:
    code = 0
if code:
    print("FAKE-PROBLEM exit %d" % code)
sys.exit(code)
EOF
for c in check-regime.py check-coverage.py check-owns-diff.py; do sed "s|@REC@|$rec|" "$G/fake.py" >"$cks/$c"; done
cp "$src/../plugin/skills/node/check-spec-diff.py" "$cks/check-spec-diff.py" || { echo "FAIL: the deployed checkers were not made"; exit 1; }

g() { git -C "$w" "$@"; }
cm() { g add -A && g commit -q -m "$1"; }
git init -q "$w" && g checkout -q -b main || { echo "FAIL: the git world was not made"; exit 1; }

# ---- main: the base (no `owns` in its graph); the head's own plugin/skills/node/check-*.py are benign here
mkdir -p "$w/docs" "$w/nodes" "$w/feature" "$w/plugin/skills/node"
printf '# AGENTS\n\n## Building a node\n\n- **Tests:** run `make test`. Tests are the `*.test.sh` files (the frozen paths).\n' >"$w/AGENTS.md"
printf 's1\ns2\n' >"$w/SPEC.md"
printf 'nodes:\n  - {id: S77, track: now, name: thing, deps: []}\n' >"$w/docs/graph.yaml"
printf 'n1\nn2\n' >"$w/nodes/n.md"
printf 'o1\no2\n' >"$w/other.txt"
printf 'keep\n' >"$w/feature/keep.txt"
for c in check-regime check-coverage check-spec-diff check-owns-diff; do printf 'print("benign %s")\n' "$c" >"$w/plugin/skills/node/$c.py"; done
cm 'base'
# ---- bases: mainowns (a graph with `owns`), mainmoved (moved on with a new file), mainc (moved on in SPEC.md's first line)
g checkout -q -b mainowns main
printf 'nodes:\n  - {id: S78, track: now, name: poison, deps: [], owns: ["feature/*"]}\n' >"$w/docs/graph.yaml"
cm 'base with owns'
g checkout -q -b mainmoved main
printf 'moved\n' >"$w/moved.txt"
cm 'base moved on'
g checkout -q -b mainc main
printf 'base-edit\ns2\n' >"$w/SPEC.md"
cm 'base edits SPEC.md'

br() { g checkout -q -b "$1" "$2"; }
# sp1: spec-only, its base moved on meanwhile (a new file): merges clean
br sp1 main
printf 'head-edit\ns2\n' >"$w/SPEC.md"
printf 'n1\nn2\nn3\n' >"$w/nodes/n.md"
cm 'sp1'
# spc: spec-only, its base moved on in the same line of the same file: conflicts
br spc main
printf 'head-edit\ns2\n' >"$w/SPEC.md"
cm 'spc'
# k1..k5: non-spec PRs for the closing keywords (k1, k5: in the PR body; k2, k3: in a commit message; k4: none)
br k1 main
printf 'k1\n' >"$w/feature/k.txt"; cm 'Add thing'
br k2 main
printf 'k2\n' >"$w/feature/k.txt"; cm 'Add thing

fixes: #3'
br k3 main
printf 'k3\n' >"$w/feature/k.txt"; cm 'Add thing

RESOLVED #4 by this'
br k4 main
printf 'k4\n' >"$w/feature/k.txt"; cm 'Add thing, closes the loop

Refs #12'
br k5 main
printf 'k5\n' >"$w/feature/k.txt"; cm 'Add thing'
# n77: a node PR with two RED and two GREEN commits (base without owns)
br node/S77-thing main
printf 'r1\n' >"$w/feature/r1.test.sh"; cm 'test(S77): red one'
printf 'g1\n' >"$w/feature/g1.txt"; cm 'feat(S77): green one'
printf 'r2\n' >"$w/feature/r2.test.sh"; cm 'test(S77): red two'
printf 'g2\n' >"$w/feature/g2.txt"; cm 'fix: S77 green two'
# n78: a node PR on a base with owns whose head rewrites the checkers (a marker file and a marker line)
br node/S78-poison mainowns
printf 'r\n' >"$w/feature/r.test.sh"; cm 'test(S78): red'
for c in check-regime check-coverage check-spec-diff check-owns-diff; do
	printf 'open(%s, "w").write("ran")\nprint("POISON-" "LINE %s")\n' "\"$marker\"" "$c" >"$w/plugin/skills/node/$c.py"
done
cm 'feat(S78): green, and a changed checker'
git init -q --bare "$bare"
g push -q "$bare" --all 2>/dev/null
for b in main mainowns mainmoved mainc sp1 spc k1 k2 k3 k4 k5 node/S77-thing node/S78-poison; do
	git -C "$bare" rev-parse -q --verify "refs/heads/$b" >/dev/null || { echo "FAIL: the git world was not made ($b)"; exit 1; }
done

# ---- the forge's files: one PR per branch (21..), the CI runs (a success each, k1 also a failure), the comments of the S77 PR
: >"$G/prs.tsv"
n=20
for b in sp1 spc k1 k2 k3 k4 k5 node/S77-thing node/S78-poison; do
	n=$((n + 1))
	case $b in
	sp1) base=mainmoved body="spec change" ;;
	spc) base=mainc body="spec change, conflicting" ;;
	node/S78-poison) base=mainowns body="node body" ;;
	k1) base=main body="Closes #12" ;;
	k5) base=main body="Please review. Resolves #4." ;;
	k4) base=main body="Refs #12" ;;
	*) base=main body="plain body" ;;
	esac
	printf '%s\t%s\t%s\t%s\t%s\n' "$n" "$b" "$base" "$(git -C "$bare" rev-parse "refs/heads/$b")" "$body" >>"$G/prs.tsv"
	eval "N_$(echo "$b" | tr '/-' '__')=$n"
done
AAA=$(printf 'a%.0s' $(seq 1 40))
BBB=$(printf 'b%.0s' $(seq 1 40))
"$real_py" -I - "$G/world" "$G/prs.tsv" "$AAA" "$BBB" <<'PY'
import json, os, sys
world, tsv, aaa, bbb = sys.argv[1:5]
OWNER = {"login": "acme", "is_bot": False, "is_owner": True}
prs, runs, jobs, comments = [], [], {}, {}
for line in open(tsv):
    n, head, base, sha, body = line.rstrip("\n").split("\t")
    n = int(n)
    prs.append({"number": n, "title": "PR " + head, "body": body, "state": "open", "head": head, "head_sha": sha, "base": base,
                "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
                "closed_at": None, "draft": False, "fork": False})
    ids = [(9000 + n, "success")] + ([(9100, "failure")] if head == "k1" else [])
    for i, concl in ids:
        runs.append({"workflow": "ci.yml", "branch": head, "event": "pull_request", "id": i, "status": "completed",
                     "conclusion": concl, "head_sha": sha, "created_at": "2026-05-03T11:00:00Z"})
        jobs[str(i)] = [{"id": i * 10, "name": "test", "conclusion": concl, "log": "log\n"}]
    if head == "node/S77-thing":
        comments[str(n)] = [
            {"id": 1, "body": "Fresh review (request_changes) at %s\n\nold" % aaa, "author": OWNER, "created_at": "2026-05-03T10:00:00Z"},
            {"id": 2, "body": "Fresh review (approve) at %s\n\nnew" % bbb, "author": OWNER, "created_at": "2026-05-03T11:00:00Z"},
            {"id": 3, "body": "thanks", "author": OWNER, "created_at": "2026-05-03T12:00:00Z"}]
def dump(name, value):
    with open(os.path.join(world, name + ".json"), "w") as f:
        json.dump(value, f)
dump("prs", prs)
dump("ci_runs", runs)
dump("ci_jobs", jobs)
dump("comments", comments)
fj = os.path.join(world, "forge.json")
fx = json.load(open(fj))
fx["capabilities"] = ["pin", "resolve_threads", "site", "visibility", "ci_logs"]
with open(fj, "w") as f:
    json.dump(fx, f)
PY

np=0 rc=0 job= checks= wt= clone= R=
prep() { # prep <branch> [VAR=value...]: a fresh root and clone, the record folder emptied, prepare run from a folder outside the repositories
	eval "_n=\$N_$(echo "$1" | tr '/-' '__')"; shift
	np=$((np + 1))
	R=$G/r$np
	mkdir -p "$R/state/proj" "$R/repos" && git init -q "$R/repos/proj"
	rm -rf "$rec"; mkdir -p "$rec"
	(cd "$G" && env "$@" "$real_py" "$dep/scheduler/reviewer.py" prepare "$_n" --repo "$repo" --state "$R/state/proj" --settle 0 >"$G/p.out" 2>"$G/p.err")
	rc=$?
	job=$(sed -n 1p "$G/p.out"); job=${job%/}
	checks=${job:-$G/no-job-made}/context/checks.md
	wt=$R/worktrees/proj/review-$_n
	clone=$R/repos/proj
}
sect() { # sect <ERE for the heading text after '### '>: the lines of the first matching section of $checks, up to the next ### heading
	SECT_PAT=$1 awk 'BEGIN { pat = ENVIRON["SECT_PAT"] } /^### / { if (on) exit; if (substr($0, 5) ~ pat) on = 1; next } on { print }' "$checks" 2>/dev/null
}
has() { grep -qE "$1" "$checks" 2>/dev/null; }          # has <ERE>: a line of checks.md matches
exit_of() { sect "$1" | sed -n 's/^exit: //p' | head -n 1; }
cmd_of() { sect "$1" | sed -n 's/^command: //p' | head -n 1; }
recs() { ls "$rec/$1".* 2>/dev/null; }                   # recs <checker file name>: its record files
nrec() { recs "$1" | awk 'END { print NR }'; }
nowt() { [ "$(git -C "$clone" worktree list | awk 'END { print NR }')" -eq 2 ]; }   # the clone and the review worktree only

CKD=$cks
CKD2=$dep/scheduler/../plugin/skills/node   # prepare may name the checkers by either spelling of the same folder
isdep() { # isdep <command line> <check-x.py> [args]: the command is `python3 -I <deployed folder>/<check-x.py>` (then the args, if given)
	case $1 in "python3 -I $CKD/$2"* | "python3 -I $CKD2/$2"*) return 0 ;; esac
	return 1
}
# ---- case 3: a spec-only PR (sp1; its base moved on with a new file): three checks at the head, three merged onto the base
prep sp1
if [ "$rc" -ne 0 ]; then fail "S16-AC-2: prepare of a spec-only PR exits 0 (rc=$rc: $(head -n 1 "$G/p.err"))"; else pass "S16-AC-2: prepare of a spec-only PR exits 0"; fi
for c in check-regime check-coverage check-spec-diff; do
	for suffix in "" " (merged onto the base)"; do
		h="$c.py$suffix"
		ere="^$(printf '%s' "$h" | sed 's/[.()]/\\&/g')\$"
		cmd=$(cmd_of "$ere"); ex=$(exit_of "$ere")
		if isdep "$cmd" "$c.py" && [ "$ex" = 0 ] && sect "$ere" | grep -q '^```'; then
			pass "S16-AC-2: a spec-only PR has '### $h' running 'python3 -I <deployed>/$c.py', exit 0 and a fenced output"
		else fail "S16-AC-2: a spec-only PR has '### $h' running 'python3 -I <deployed>/$c.py', exit 0 and a fenced output (command '$cmd', exit '$ex')"; fi
	done
done
sect '^check-regime\.py$' | grep -qF 'FAKE-OUT check-regime.py' \
	&& pass "S16-AC-2: the checker's output is in its section" || fail "S16-AC-2: the checker's output is in its section"
sect '^check-spec-diff\.py$' | grep -q 'spec files:' \
	&& pass "S16-AC-2: the deployed check-spec-diff.py's own output is in its section" || fail "S16-AC-2: the deployed check-spec-diff.py's own output is in its section"
for c in check-regime.py check-coverage.py; do
	if [ "$(nrec $c)" -eq 2 ]; then
		inwt=0 other=
		for f in $(recs "$c"); do
			case $(sed -n 's/^cwd //p' "$f") in "$wt") inwt=$((inwt + 1)) ;; *) other=$f ;; esac
		done
		wtf=$(for f in $(recs "$c"); do [ "$(sed -n 's/^cwd //p' "$f")" = "$wt" ] && echo "$f"; done | head -n 1)
		if [ "$inwt" -eq 1 ] && [ -n "$other" ] && ! grep -qx 'ls moved.txt' "$wtf" && grep -qx 'ls moved.txt' "$other" \
			&& grep -qx 'spec head-edit' "$other" && grep -qx 'spec head-edit' "$wtf" && [ ! -d "$(sed -n 's/^cwd //p' "$other")" ]; then
			pass "S16-AC-2: $c ran once in the worktree at the head and once in a scratch tree holding the head merged onto the moved base, since removed"
		else fail "S16-AC-2: $c ran once in the worktree at the head and once in a scratch tree holding the head merged onto the moved base, since removed (in the worktree: $inwt, other: '$other')"; fi
	else fail "S16-AC-2: $c ran once in the worktree at the head and once in a scratch tree holding the head merged onto the moved base, since removed ($(nrec $c) runs)"; fi
done
nowt && pass "S16-AC-2: the scratch worktree is removed: git worktree list shows the clone and the review worktree only" \
	|| fail "S16-AC-2: the scratch worktree is removed: git worktree list shows the clone and the review worktree only ($(git -C "$clone" worktree list | tr '\n' ';'))"
! has '^### .*(RED|GREEN|Fresh review)|^### check-owns-diff' && pass "S16-AC-2: a PR that is not a node PR has no RED, GREEN, Fresh review or check-owns-diff section" \
	|| fail "S16-AC-2: a PR that is not a node PR has no RED, GREEN, Fresh review or check-owns-diff section"
[ "$(exit_of '^closing keywords$')" = 0 ] && ! sect '^CI result$' | grep -q '^exit:' && pass "S16-AC-2: a spec-only PR has the every-PR sections too (closing keywords exit 0, CI result)" \
	|| fail "S16-AC-2: a spec-only PR has the every-PR sections too (closing keywords exit 0, CI result)"

# a failing fake checker gives a non-zero exit in its section (and its output stays there)
printf '1\n' >"$cks/exit.check-coverage.py"
prep sp1
[ "$rc" -eq 0 ] && [ "$(exit_of '^check-coverage\.py$')" = 1 ] && [ "$(exit_of '^check-coverage\.py \(merged onto the base\)$')" = 1 ] \
	&& [ "$(exit_of '^check-regime\.py$')" = 0 ] && sect '^check-coverage\.py$' | grep -qF 'FAKE-PROBLEM exit 1' \
	&& pass "S16-AC-2: a checker that fails gives 'exit: 1' in its sections (head and merged) with its output, the others stay 0, prepare still exits 0" \
	|| fail "S16-AC-2: a checker that fails gives 'exit: 1' in its sections (head and merged) with its output, the others stay 0, prepare still exits 0 (rc=$rc, exit '$(exit_of '^check-coverage\.py$')')"
rm -f "$cks/exit.check-coverage.py"

# the head merged onto a base that moved on in the same line: a conflict is a section with a non-zero exit
prep spc
bad=$(awk '/^### / { h = $0 } /^exit: / { if (index(h, "(merged onto the base)") && $2 != "0") n++ } END { print n + 0 }' "$checks" 2>/dev/null)
[ "$rc" -eq 0 ] && [ "$bad" -ge 1 ] && [ "$(exit_of '^check-spec-diff\.py$')" = 0 ] && [ "$(exit_of '^check-regime\.py$')" = 0 ] \
	&& pass "S16-AC-2: a head that conflicts with the current base gives a '(merged onto the base)' section with a non-zero exit, the head's checks are unaffected" \
	|| fail "S16-AC-2: a head that conflicts with the current base gives a '(merged onto the base)' section with a non-zero exit, the head's checks are unaffected (rc=$rc, $bad non-zero merged sections)"
nowt && pass "S16-AC-2: after a conflicting merge the scratch worktree is removed too" \
	|| fail "S16-AC-2: after a conflicting merge the scratch worktree is removed too ($(git -C "$clone" worktree list | tr '\n' ';'))"

# ---- case 1 and 2: the poisoned head (node/S78-poison, a base with owns), with forge variables and tokens in the parent's environment
prep node/S78-poison NOODLEBOT_FORGE_REPO=junk/repo NOODLEBOT_FORGE_TOKEN_SCRIPT=/nonexistent/token GH_TOKEN=ghp_x FOO_TOKEN=w KEEP_ME_S16=1
[ "$rc" -eq 0 ] && pass "S16-AC-2: prepare of a head with rewritten checkers exits 0" || fail "S16-AC-2: prepare of a head with rewritten checkers exits 0 (rc=$rc: $(head -n 1 "$G/p.err"))"
[ ! -e "$marker" ] && pass "S16-AC-2: the head's own check-*.py did not run: no marker file" || fail "S16-AC-2: the head's own check-*.py did not run: no marker file"
if ! grep -rqF 'POISON-LINE' "$G/p.out" "$G/p.err" "$job" 2>/dev/null; then pass "S16-AC-2: the head's marker line is nowhere in checks.md, the job folder or prepare's output"
else fail "S16-AC-2: the head's marker line is nowhere in checks.md, the job folder or prepare's output"; fi
ck=$(cmd_of '^check-owns-diff\.py$')
base78=$(git -C "$bare" rev-parse refs/heads/mainowns); head78=$(git -C "$bare" rev-parse refs/heads/node/S78-poison)
{ { isdep "$ck" "check-owns-diff.py S78 " ; } && [ "$(exit_of '^check-owns-diff\.py$')" = 0 ] && ! grep -qF "$wt/plugin" "$checks" 2>/dev/null; } \
	&& pass "S16-AC-2: checks.md names the deployed checker's path ('python3 -I <deployed>/check-owns-diff.py S78 ...') and never the worktree's" \
	|| fail "S16-AC-2: checks.md names the deployed checker's path ('python3 -I <deployed>/check-owns-diff.py S78 ...') and never the worktree's (command '$ck')"
f=$(recs check-owns-diff.py | head -n 1)
{ [ "$(nrec check-owns-diff.py)" -eq 1 ] && [ "$(sed -n 's/^arg //p' "$f" | tr '\n' ' ')" = "S78 $base78 $head78 " ] && [ "$(sed -n 's/^cwd //p' "$f")" = "$wt" ]; } \
	&& pass "S16-AC-2: check-owns-diff.py ran once as '<ID> <base> <head>' in the worktree, because the base's graph has owns" \
	|| fail "S16-AC-2: check-owns-diff.py ran once as '<ID> <base> <head>' in the worktree, because the base's graph has owns ($(nrec check-owns-diff.py) runs, args '$(sed -n 's/^arg //p' "$f" 2>/dev/null | tr '\n' ' ')')"
if [ -n "$f" ] && ! grep -E '^env (NOODLEBOT_FORGE|.*TOKEN)' "$f" | grep -q . && grep -qx 'env KEEP_ME_S16' "$f" && grep -qx 'env HOME' "$f"; then
	pass "S16-AC-2: the checker's environment has no NOODLEBOT_FORGE* and no *TOKEN* variable (seeded in the parent), and keeps the others"
else fail "S16-AC-2: the checker's environment has no NOODLEBOT_FORGE* and no *TOKEN* variable (seeded in the parent), and keeps the others ($(grep -E '^env (NOODLEBOT_FORGE|.*TOKEN)' "$f" 2>/dev/null | tr '\n' ' '))"; fi
# a node PR: RED and GREEN sections; no Fresh review comment: said so; a node PR that touches no spec file has no spec-only sections
red=$(sect '^.*RED'); grn=$(sect '^.*GREEN'); fr=$(sect '^.*Fresh review')
{ printf '%s\n' "$red" | grep -q 'test(S78): red' && ! printf '%s\n' "$red" | grep -q 'feat(S78)' && printf '%s\n' "$grn" | grep -q 'feat(S78): green' \
	&& ! printf '%s\n' "$grn" | grep -q 'test(S78)'; } \
	&& pass "S16-AC-2: a node PR has a RED section naming its test(S78) commit and a GREEN section naming the other, not mixed" \
	|| fail "S16-AC-2: a node PR has a RED section naming its test(S78) commit and a GREEN section naming the other, not mixed (red '$red', green '$grn')"
printf '%s\n' "$fr" | grep -qi 'none' && ! sect '^.*Fresh review' | grep -q '^exit:' \
	&& pass "S16-AC-2: a node PR with no Fresh review comment says none in an informational section" || fail "S16-AC-2: a node PR with no Fresh review comment says none in an informational section (got '$fr')"
! has '^### check-(regime|coverage|spec-diff)\.py' && pass "S16-AC-2: a PR that changes non-spec files gets none of the spec-only sections" \
	|| fail "S16-AC-2: a PR that changes non-spec files gets none of the spec-only sections"

# ---- case 5: a node PR on a base without owns (S77): RED/GREEN, the last Fresh review, no check-owns-diff
prep node/S77-thing
[ "$rc" -eq 0 ] || fail "S16-AC-2: prepare of the S77 node PR exits 0 (rc=$rc: $(head -n 1 "$G/p.err"))"
red=$(sect '^.*RED'); grn=$(sect '^.*GREEN'); fr=$(sect '^.*Fresh review')
sub() { printf '%s\n' "$1" | grep -qF "$2"; }
{ sub "$red" 'test(S77): red one' && sub "$red" 'test(S77): red two' && ! sub "$red" 'green' \
	&& sub "$grn" 'feat(S77): green one' && sub "$grn" 'fix: S77 green two' && ! sub "$grn" 'red one' && ! sub "$grn" 'red two'; } \
	&& pass "S16-AC-2: a node PR's RED section names both test(S77) commits and its GREEN section the two others" \
	|| fail "S16-AC-2: a node PR's RED section names both test(S77) commits and its GREEN section the two others (red '$red', green '$grn')"
{ sub "$fr" "$BBB" && sub "$fr" approve && ! sub "$fr" "$AAA" && ! sub "$fr" request_changes; } \
	&& pass "S16-AC-2: the Fresh review section names the last 'Fresh review (approve) at <sha>' comment and its head, not the earlier one" \
	|| fail "S16-AC-2: the Fresh review section names the last 'Fresh review (approve) at <sha>' comment and its head, not the earlier one (got '$fr')"
{ ! has '^### check-owns-diff' && [ "$(nrec check-owns-diff.py)" -eq 0 ]; } \
	&& pass "S16-AC-2: check-owns-diff.py is not run when the base's graph has no owns" || fail "S16-AC-2: check-owns-diff.py is not run when the base's graph has no owns"
! has '^### check-(regime|coverage|spec-diff)\.py' && pass "S16-AC-2: a node PR that changes non-spec files gets none of the spec-only sections" \
	|| fail "S16-AC-2: a node PR that changes non-spec files gets none of the spec-only sections"

# ---- case 6: closing keywords (every PR) and the CI result
for b in k1 k2 k3 k5; do
	prep $b
	[ "$rc" -eq 0 ] && [ "$(exit_of '^closing keywords$')" = 1 ] \
		&& pass "S16-AC-2: closing keywords: PR $b (k1 body 'Closes #12', k2 commit 'fixes: #3', k3 commit 'RESOLVED #4', k5 body 'Resolves #4.') is 'exit: 1'" \
		|| fail "S16-AC-2: closing keywords: PR $b is 'exit: 1' (rc=$rc, exit '$(exit_of '^closing keywords$')')"
	if [ "$b" = k1 ]; then
		head1=$(git -C "$bare" rev-parse refs/heads/k1)
		ci=$(sect '^CI result$')
		okrun=$((9000 + N_k1))
		{ [ -n "$ci" ] && ! printf '%s\n' "$ci" | grep -q '^exit:' && printf '%s\n' "$ci" | grep -qF "$head1" \
			&& printf '%s\n' "$ci" | grep -F "$okrun" | grep -q success && ! printf '%s\n' "$ci" | grep -F "$okrun" | grep -q failure \
			&& printf '%s\n' "$ci" | grep -F 9100 | grep -q failure; } \
			&& pass "S16-AC-2: '### CI result' is informational (no exit line) and names the head and each run's conclusion ($((9000 + N_k1)) success, 9100 failure)" \
			|| fail "S16-AC-2: '### CI result' is informational (no exit line) and names the head and each run's conclusion ($((9000 + N_k1)) success, 9100 failure) (got '$ci')"
	fi
done
prep k4
[ "$rc" -eq 0 ] && [ "$(exit_of '^closing keywords$')" = 0 ] \
	&& pass "S16-AC-2: closing keywords: 'Refs #12' and 'closes the loop' (no issue number) are 'exit: 0'" \
	|| fail "S16-AC-2: closing keywords: 'Refs #12' and 'closes the loop' (no issue number) are 'exit: 0' (rc=$rc, exit '$(exit_of '^closing keywords$')')"
! has '^### check-(regime|coverage|spec-diff|owns-diff)\.py' && ! has '^### .*(RED|GREEN|Fresh review)' \
	&& pass "S16-AC-2: a plain non-node, non-spec PR has only the every-PR sections (no spec-only, owns, RED, GREEN, Fresh review)" \
	|| fail "S16-AC-2: a plain non-node, non-spec PR has only the every-PR sections (no spec-only, owns, RED, GREEN, Fresh review)"

[ "$fails" -eq 0 ] || exit 1
echo "reviewer-checks.test.sh: all passed"
