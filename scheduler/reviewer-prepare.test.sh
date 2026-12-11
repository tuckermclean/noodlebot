#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py), slice E1: `prepare`'s job folder, worktree and prompt.
#   sh scheduler/reviewer-prepare.test.sh   (make test)
#
#   S16-AC-2  `prepare N` on an eligible PR writes pr.md, diff.patch, commits.txt, discussion.md and ci.json under
#             review/<N>/<sha>/context/ and a detached worktree at the head (here: not prior.json and checks.md, which other
#             slices test); stdout is two lines, the job folder and the worktree; the job's `draft` script runs the deployed
#             reviewer.py, never the head's; prompt.md is scheduler/unattended-review.md with {job} and {worktree} replaced.
#   S16-AC-3  the job folder, the worktree and the prompt hold no forge credential and nothing from a node session's state
#             folder (reviewer.test.sh half).
# A real git world: the fake forge's repo.git (main, feat/p10 with two commits ahead of the merge base, feat/p11 one more,
# node/S77-thing), real git and python3 on PATH, an empty clone at <root>/repos/proj and the state folder <root>/state/proj.
# All scratch is under $tmp/S16; HOME is scratch and the real token script is never run.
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

# ---- the git world: C1 base; main moves on (C2); feat/p10 = C1 + C3 (changes a.txt) + C4 (adds new.txt and a reviewer.py
# of its own that leaves a marker if it runs); feat/p11 = feat/p10 + C5; node/S77-thing = feat/p10
g() { git -C "$w" "$@"; }
git init -q "$w" && g checkout -q -b main || { echo "FAIL: the git world was not made"; exit 1; }
printf 'one\nthree\nfour\n' >"$w/a.txt"
mkdir "$w/d" && printf 'x\n' >"$w/d/c.txt"
g add . && g commit -q -m 'base one'
C1=$(g rev-parse HEAD)
g checkout -q -b feat/p10
printf 'one\ntwo\nthree\nfour\n' >"$w/a.txt"
g commit -q -a -m 'change a'
C3=$(g rev-parse HEAD)
mkdir "$w/scheduler"
printf 'new file\n' >"$w/new.txt"
printf 'open("%s/headmark", "w").write("the head reviewer.py ran")\n' "$G" >"$w/scheduler/reviewer.py"
g add . && g commit -q -m 'add new and a reviewer'
C4=$(g rev-parse HEAD)
g checkout -q main
printf 'main only\n' >"$w/main-only.txt"
g add . && g commit -q -m 'main moves on'
C2=$(g rev-parse HEAD)
g checkout -q -b feat/p11 feat/p10
printf 'more\n' >"$w/more.txt"
g add . && g commit -q -m 'one more'
C5=$(g rev-parse HEAD)
g branch node/S77-thing feat/p10
git init -q --bare "$bare"
g push -q "$bare" main feat/p10 feat/p11 node/S77-thing 2>/dev/null
MB=$(g merge-base main feat/p10)
[ -n "$C4" ] && [ "$MB" = "$C1" ] && [ "$(git -C "$bare" rev-parse feat/p11)" = "$C5" ] || { echo "FAIL: the git world was not made"; exit 1; }

# ---- the forge's files: PRs 10, 11 (its head moved: the branch is at C5, the forge says C4) and 12 (a node PR), the CI runs
# and jobs at C4, the discussion of PR 10 (four items, listed out of time order)
"$real_py" -I - "$G/world" "$C3" "$C4" <<'PY'
import json, os, sys
world, c3, c4 = sys.argv[1:4]
def u(login, owner=False):
    return {"login": login, "is_bot": False, "is_owner": owner}
OWNER = u("acme", True)
def pr(n, head, title, body):
    return {"number": n, "title": title, "body": body, "state": "open", "head": head, "head_sha": c4, "base": "main", "author": OWNER,
            "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None, "closed_at": None,
            "draft": False, "fork": False}
def dump(name, value):
    with open(os.path.join(world, name + ".json"), "w") as f:
        json.dump(value, f)
fj = os.path.join(world, "forge.json")
fx = json.load(open(fj))
fx["capabilities"] = ["pin", "resolve_threads", "site", "visibility", "ci_logs"]   # the fixture's default set lacks ci_logs
with open(fj, "w") as f:
    json.dump(fx, f)
dump("prs", [pr(10, "feat/p10", "Add two and a new file", "Body line one\n\nBody line two"),
             pr(11, "feat/p11", "Moved head", "moved"), pr(12, "node/S77-thing", "Node thing", "node body")])
def run(i, sha, concl):
    return {"workflow": "ci.yml", "branch": "feat/p10", "event": "pull_request", "id": i, "status": "completed",
            "conclusion": concl, "head_sha": sha, "created_at": "2026-05-03T11:00:0%dZ" % (i % 10)}
dump("ci_runs", [run(8001, c4, "failure"), run(8002, c4, "failure"), run(8003, "e" * 40, "failure")])
def job(i, name, concl):
    return {"id": i, "name": name, "conclusion": concl, "log": "LOGMARKER-%d the whole log text\n" % i}
dump("ci_jobs", {"8001": [job(8101, "build", "failure"), job(8102, "lint", "success")],
                 "8002": [job(8103, "e2e", "timed_out"), job(8104, "docs", "cancelled"), job(8105, "setup", "startup_failure"),
                          job(8106, "optional", "skipped")],
                 "8003": [job(8107, "other-sha", "failure")]})
dump("comments", {"10": [{"id": 701, "body": "CONVO-FOUR last word", "author": OWNER, "created_at": "2026-05-03T13:00:00Z"},
                         {"id": 702, "body": "CONVO-ONE first word", "author": u("bob"), "created_at": "2026-05-03T10:00:00Z"}]})
dump("reviews", {"10": [{"id": 703, "state": "COMMENTED", "body": "REVIEW-TWO a review", "author": u("ada"),
                         "submitted_at": "2026-05-03T11:00:00Z", "commit": c3}]})
dump("line_comments", {"10": [{"id": 704, "body": "LINE-THREE a line note", "author": u("eve"), "path": "a.txt", "line": 2,
                               "in_reply_to": None, "created_at": "2026-05-03T12:00:00Z", "outdated": False}]})
PY

mkroot() { # mkroot <dir>: <dir>/state/proj and an empty clone <dir>/repos/proj
	mkdir -p "$1/state/proj" "$1/repos" && git init -q "$1/repos/proj"
}
prep() { # prep <N> <state> [VAR=value...]: run prepare from a folder outside the repositories; $rc, $G/p.out, $G/p.err
	_n=$1 _s=$2; shift 2
	(cd "$G" && env "$@" "$real_py" "$rv" prepare "$_n" --repo "$repo" --state "$_s" --settle 0 >"$G/p.out" 2>"$G/p.err")
	rc=$?
}

# ---- the happy path: PR 10, NOODLEBOT_DATA names the root (the state folder is elsewhere)
R1=$G/r1
mkroot "$R1"
mkdir -p "$G/elsewhere/state/proj"
S1=$G/elsewhere/state/proj
prep 10 "$S1" "NOODLEBOT_DATA=$R1"
job=$(sed -n 1p "$G/p.out"); job=${job%/}
wt=$(sed -n 2p "$G/p.out"); wt=${wt%/}
nl=$(awk 'END {print NR}' "$G/p.out")
job=${job:-$G/no-job-made}; wt=${wt:-$G/no-worktree-made}
[ "$rc" -eq 0 ] && pass "S16-AC-2: prepare of an eligible PR exits 0" || fail "S16-AC-2: prepare of an eligible PR exits 0 (rc=$rc: $(head -n 1 "$G/p.err"))"
[ "$nl" -eq 2 ] && [ "$job" = "$S1/review/10/$C4" ] && [ "$wt" = "$R1/worktrees/proj/review-10" ] \
	&& pass "S16-AC-2: stdout is two lines, the job folder review/10/<sha> and the worktree <root>/worktrees/<name>/review-10 (the root is \$NOODLEBOT_DATA)" \
	|| fail "S16-AC-2: stdout is two lines, the job folder review/10/<sha> and the worktree <root>/worktrees/<name>/review-10 (the root is \$NOODLEBOT_DATA) (got $nl lines: '$job' '$wt')"
[ "$rc" -eq 0 ] && [ ! -e "$G/elsewhere/worktrees" ] && pass "S16-AC-2: with NOODLEBOT_DATA set nothing is made under the state folder's grandparent" \
	|| fail "S16-AC-2: with NOODLEBOT_DATA set nothing is made under the state folder's grandparent"
ctx=$job/context
{ [ "$(sed -n 1p "$ctx/pr.md" 2>/dev/null)" = "# Add two and a new file" ] && [ -z "$(sed -n 2p "$ctx/pr.md" 2>/dev/null)" ] \
	&& [ "$(sed -n '3,$p' "$ctx/pr.md" 2>/dev/null)" = "$(printf 'Body line one\n\nBody line two')" ]; } \
	&& pass "S16-AC-2: pr.md is '# <title>', a blank line, the body" || fail "S16-AC-2: pr.md is '# <title>', a blank line, the body"
git -C "$bare" diff "$MB" "$C4" >"$G/exp.diff"
cmp -s "$G/exp.diff" "$ctx/diff.patch" && ! grep -q main-only "$ctx/diff.patch" \
	&& pass "S16-AC-2: diff.patch is git diff <merge-base> <head> (the base's own later commits are not in it)" \
	|| fail "S16-AC-2: diff.patch is git diff <merge-base> <head> (the base's own later commits are not in it)"
git -C "$bare" log --reverse --format='%H %s' "$MB..$C4" >"$G/exp.commits"
cmp -s "$G/exp.commits" "$ctx/commits.txt" && [ "$(wc -l <"$G/exp.commits")" -eq 2 ] \
	&& pass "S16-AC-2: commits.txt is '<sha> <subject>' for <merge-base>..<head>, oldest first" \
	|| fail "S16-AC-2: commits.txt is '<sha> <subject>' for <merge-base>..<head>, oldest first"
# discussion.md: every item once, in time order, with its author's login (and the review's commit, the line comment's path
# and line) in the item's own text: the lines between the previous item's body line and the next item's
d=$ctx/discussion.md
"$real_py" -I - "$d" "$C3" <<'PY' >"$G/disc.out" 2>&1
import re, sys
try:
    lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
except OSError as e:
    print("unreadable: %s" % e); sys.exit(0)
c3 = sys.argv[2]
items = [("CONVO-ONE", "bob", []), ("REVIEW-TWO", "ada", []), ("LINE-THREE", "eve", ["a.txt", "2"]), ("CONVO-FOUR", "acme", [])]
pos = []
for marker, _, _ in items:
    at = [i for i, l in enumerate(lines) if marker in l]
    if len(at) != 1:
        print("%s appears on %d lines" % (marker, len(at))); sys.exit(0)
    pos.append(at[0])
if pos != sorted(pos):
    print("not in time order: %s" % pos); sys.exit(0)
for k, (marker, login, extra) in enumerate(items):
    lo = pos[k - 1] + 1 if k else 0
    hi = pos[k + 1] if k + 1 < len(items) else len(lines)
    window = "\n".join(lines[lo:hi])
    if marker == "REVIEW-TWO" and c3[:7] not in window:
        print("%s: its commit is not with it" % marker)
    for need in [login] + extra:
        if not re.search(r"(?<![A-Za-z0-9._-])%s(?![A-Za-z0-9._-])" % re.escape(need), window):
            print("%s: '%s' is not with it" % (marker, need))
print("ok")
PY
[ "$(cat "$G/disc.out")" = ok ] && pass "S16-AC-2: discussion.md holds the conversation comment, review (with its commit) and line comment (with path and line), each with its author, in time order" \
	|| fail "S16-AC-2: discussion.md holds the conversation comment, review (with its commit) and line comment (with path and line), each with its author, in time order ($(tr '\n' ' ' <"$G/disc.out"))"
# ci.json
"$real_py" -I - "$ctx/ci.json" "$C4" <<'PY' >"$G/ci.out" 2>&1
import json, sys
head = sys.argv[2]
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError as e:
    print("unreadable: %s" % e); sys.exit(0)
why = []
try:
    d = json.loads(text)
except ValueError as e:
    print("does not parse: %s" % e); sys.exit(0)
if "LOGMARKER" in text:
    why.append("holds log text")
if d.get("head") != head:
    why.append("head %r" % (d.get("head"),))
runs = d.get("runs") if isinstance(d.get("runs"), list) else []
if sorted(r.get("id") for r in runs if isinstance(r, dict)) != [8001, 8002]:
    why.append("run ids %r" % ([r.get("id") for r in runs],))
WANT = {8001: {8101: ("build", "failure"), 8102: ("lint", "success")},
        8002: {8103: ("e2e", "timed_out"), 8104: ("docs", "cancelled"), 8105: ("setup", "startup_failure"), 8106: ("optional", "skipped")}}
for r in runs:
    if not isinstance(r, dict):
        continue
    for k in ("id", "name", "status", "conclusion", "url", "jobs"):
        if k not in r:
            why.append("run %s lacks %s" % (r.get("id"), k))
    if r.get("status") != "completed" or r.get("conclusion") != "failure":
        why.append("run %s: %r %r" % (r.get("id"), r.get("status"), r.get("conclusion")))
    got = {}
    for j in r.get("jobs") if isinstance(r.get("jobs"), list) else []:
        if not isinstance(j, dict) or set(j) != {"id", "name", "conclusion"} or type(j.get("id")) is not int:
            why.append("run %s: job %r" % (r.get("id"), j))
        else:
            got[j["id"]] = (j["name"], j["conclusion"])
    if got != WANT.get(r.get("id")):
        why.append("run %s jobs %r" % (r.get("id"), got))
fl = d.get("failing")
if not isinstance(fl, list):
    why.append("failing is %r" % (fl,))
else:
    pairs = set()
    for f in fl:
        if not isinstance(f, dict) or set(f) != {"check", "run", "job"} or type(f.get("run")) is not int \
                or type(f.get("job")) is not int or not isinstance(f.get("check"), str) or not f["check"]:
            why.append("failing entry %r" % (f,))
        else:
            pairs.add((f["run"], f["job"]))
    if len(fl) != 4 or pairs != {(8001, 8101), (8002, 8103), (8002, 8104), (8002, 8105)}:
        why.append("failing %r" % (fl,))
print("; ".join(why) or "ok")
PY
[ "$(cat "$G/ci.out")" = ok ] && pass "S16-AC-2: ci.json holds the head, the runs at it with their jobs (integer ids, no log text) and failing: the failure, timed_out, cancelled and startup_failure jobs" \
	|| fail "S16-AC-2: ci.json holds the head, the runs at it with their jobs (integer ids, no log text) and failing: the failure, timed_out, cancelled and startup_failure jobs ($(cat "$G/ci.out"))"
# the worktree
if [ "$(git -C "$wt" rev-parse HEAD 2>/dev/null)" = "$C4" ] && ! git -C "$wt" symbolic-ref -q HEAD >/dev/null 2>&1 \
	&& [ "$(cat "$wt/new.txt" 2>/dev/null)" = "new file" ] && grep -q '^two$' "$wt/a.txt" 2>/dev/null && [ ! -e "$wt/main-only.txt" ]; then
	pass "S16-AC-2: the worktree is detached at the head sha and holds the head's files"
else fail "S16-AC-2: the worktree is detached at the head sha and holds the head's files"; fi
# draft: executable, the deployed reviewer.py, valid against the job's context (prior.json and checks.md come from the
# fixture when prepare has not written them yet: they are another slice's)
if [ -d "$job/context" ]; then
	[ -f "$job/context/prior.json" ] || cp "$src/testdata/reviewer/draft-job/context/prior.json" "$job/context/prior.json"
	[ -f "$job/context/checks.md" ] || cp "$src/testdata/reviewer/draft-job/context/checks.md" "$job/context/checks.md"
fi
if [ -x "$job/draft" ] && [ "$(head -n 1 "$job/draft" 2>/dev/null)" = '#!/bin/sh' ] && grep -qF -- "$rv" "$job/draft" && grep -q -- 'python3 -I' "$job/draft" \
	&& ! grep -qF -- "$wt" "$job/draft"; then
	pass "S16-AC-2: <job>/draft is an executable sh script running python3 -I on the deployed reviewer.py, not the head's"
else fail "S16-AC-2: <job>/draft is an executable sh script running python3 -I on the deployed reviewer.py, not the head's"; fi
printf '{"verdict": "request_changes", "summary": "CI fails.", "findings": [' >"$G/ok.json"
sep=
for j in 8101 8103 8104 8105; do
	printf '%s{"severity": "blocker", "job": %s, "body": "job %s fails"}' "$sep" "$j" "$j" >>"$G/ok.json"
	sep=,
done
printf '], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": []}\n' >>"$G/ok.json"
printf '{"verdict": "request_changes", "summary": "x", "findings": [{"severity": "blocker", "job": 8101, "body": "b"}], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": []}\n' >"$G/bad.json"
(cd / && "$job/draft" "$G/bad.json") >"$G/d.out" 2>&1
drc=$?
if [ "$drc" -eq 1 ] && [ ! -e "$job/review.json" ] && grep -q 8103 "$G/d.out"; then
	pass "S16-AC-2: <job>/draft rejects a review that leaves a failing job of ci.json unnamed, naming it"
else fail "S16-AC-2: <job>/draft rejects a review that leaves a failing job of ci.json unnamed, naming it (rc=$drc: $(head -n 2 "$G/d.out" | tr '\n' ' '))"; fi
(cd / && "$job/draft" "$G/ok.json") >"$G/d.out" 2>&1
drc=$?
if [ "$drc" -eq 0 ] && cmp -s "$G/ok.json" "$job/review.json" && [ ! -e "$G/headmark" ]; then
	pass "S16-AC-2: <job>/draft accepts a valid review against the job's context (review.json written) and the head's reviewer.py never ran"
else fail "S16-AC-2: <job>/draft accepts a valid review against the job's context (review.json written) and the head's reviewer.py never ran (rc=$drc, headmark $([ -e "$G/headmark" ] && echo present || echo absent): $(head -n 2 "$G/d.out" | tr '\n' ' '))"; fi
# prompt.md: the template with {job} and {worktree} replaced, nothing else changed
tpl=$src/unattended-review.md
sed -e "s|{job}|$job|g" -e "s|{worktree}|$wt|g" "$tpl" >"$G/exp.prompt"
if [ -s "$G/exp.prompt" ] && grep -q '{job}' "$tpl" && grep -q '{worktree}' "$tpl" && cmp -s "$G/exp.prompt" "$job/prompt.md" \
	&& ! grep -q -e '{job}' -e '{worktree}' "$job/prompt.md"; then
	pass "S16-AC-2: prompt.md is scheduler/unattended-review.md with {job} and {worktree} replaced by the two paths and nothing else changed"
else fail "S16-AC-2: prompt.md is scheduler/unattended-review.md with {job} and {worktree} replaced by the two paths and nothing else changed"; fi

# ---- a head that moved after `candidates`: the fetched ref is at C5, the forge's head is C4
R2=$G/r2
mkroot "$R2"
S2=$R2/state/proj
prep 11 "$S2"
if [ "$rc" -eq 1 ] && [ "$(awk 'END {print NR}' "$G/p.err")" -eq 1 ] && [ ! -s "$G/p.out" ]; then
	pass "S16-AC-2: a head that moved after candidates: prepare exits 1 with one stderr line and no stdout"
else fail "S16-AC-2: a head that moved after candidates: prepare exits 1 with one stderr line and no stdout (rc=$rc, $(awk 'END {print NR}' "$G/p.err") stderr lines: $(head -n 1 "$G/p.err"))"; fi
if [ "$rc" -eq 1 ] && [ -z "$(ls "$S2/review/11" 2>/dev/null | grep -v '^seen$')" ] && [ ! -e "$R2/worktrees/proj/review-11" ] \
	&& [ "$(git -C "$R2/repos/proj" worktree list | wc -l)" -eq 1 ]; then
	pass "S16-AC-2: a head that moved leaves no job folder and no worktree"
else fail "S16-AC-2: a head that moved leaves no job folder and no worktree (rc=$rc; review/11: $(ls "$S2/review/11" 2>/dev/null | tr '\n' ' '); worktrees: $(ls "$R2/worktrees/proj" 2>/dev/null | tr '\n' ' '))"; fi

# ---- a rerun replaces the old worktree (here at an older commit, with an untracked file); the root derives from the state folder
R3=$G/r3
mkroot "$R3"
S3=$R3/state/proj
git -C "$R3/repos/proj" fetch -q "$bare" 'refs/heads/*:refs/remotes/origin/*'
git -C "$R3/repos/proj" worktree add -q --detach "$R3/worktrees/proj/review-10" "$C3"
printf 'stale\n' >"$R3/worktrees/proj/review-10/untracked.txt"
prep 10 "$S3"
wt3=$R3/worktrees/proj/review-10
if [ "$rc" -eq 0 ] && [ "$(git -C "$wt3" rev-parse HEAD 2>/dev/null)" = "$C4" ] && [ ! -e "$wt3/untracked.txt" ] && [ -f "$wt3/new.txt" ] \
	&& [ "$(sed -n 2p "$G/p.out" | sed 's|/$||')" = "$wt3" ] && [ "$(git -C "$R3/repos/proj" worktree list | wc -l)" -eq 2 ]; then
	pass "S16-AC-2: a rerun replaces the old review-N worktree (new head, no leftover file) and the root derives from the state folder"
else fail "S16-AC-2: a rerun replaces the old review-N worktree (new head, no leftover file) and the root derives from the state folder (rc=$rc: $(head -n 1 "$G/p.err"); head $(git -C "$wt3" rev-parse HEAD 2>/dev/null))"; fi

# ---- no credential and no node-session state reach the job folder, the worktree or the prompt (PR 12 is node/S77-thing)
R4=$G/r4
mkroot "$R4"
S4=$R4/state/proj
mkdir -p "$S4/node/S77" "$HOME/.config/noodlebot"
for f in session.jsonl events.jsonl brief.md handoff.md QUESTION.md; do
	printf 'NODEMARKER-5f3a the node session says\n' >"$S4/node/$f.tmp" && mv "$S4/node/$f.tmp" "$S4/node/S77/$f"
done
printf 'echo TOKMARKER-9c1d\n' >"$G/tokscript"
for f in token reviewer-token oauth-token; do printf 'TOKMARKER-9c1d\n' >"$HOME/.config/noodlebot/$f"; done
prep 12 "$S4" GH_TOKEN=TOKMARKER-9c1d FOO_TOKEN=TOKMARKER-9c1d NOODLEBOT_FORGE_TOKEN_SCRIPT="$G/tokscript"
job4=$(sed -n 1p "$G/p.out"); job4=${job4%/}
wt4=$(sed -n 2p "$G/p.out"); wt4=${wt4%/}
if [ "$rc" -eq 0 ] && [ "$job4" = "$S4/review/12/$C4" ] && [ -d "$wt4" ] && [ -f "$job4/context/diff.patch" ] && [ -s "$job4/prompt.md" ]; then
	hits=$(grep -rlaF -e NODEMARKER-5f3a -e TOKMARKER-9c1d "$job4" "$wt4" 2>/dev/null | head -n 3 | tr '\n' ' ')
	[ -z "$hits" ] && pass "S16-AC-3: no token marker and no node-session state marker reaches the job folder, the worktree or the prompt" \
		|| fail "S16-AC-3: no token marker and no node-session state marker reaches the job folder, the worktree or the prompt (in: $hits)"
else fail "S16-AC-3: no token marker and no node-session state marker reaches the job folder, the worktree or the prompt (prepare 12 did not finish: rc=$rc: $(head -n 1 "$G/p.err"))"; fi

# ---- a failure after the job folder is written: <root>/worktrees/proj is a regular file, so the worktree's folder cannot be made
R5=$G/r5
mkroot "$R5"
S5=$R5/state/proj
mkdir -p "$R5/worktrees" && printf 'in the way\n' >"$R5/worktrees/proj"
prep 10 "$S5"
if [ "$rc" -eq 1 ] && [ "$(awk 'END {print NR}' "$G/p.err")" -eq 1 ] && [ ! -s "$G/p.out" ]; then
	pass "S16-AC-2: a failure after the job folder is written: prepare exits 1 with one stderr line and no stdout"
else fail "S16-AC-2: a failure after the job folder is written: prepare exits 1 with one stderr line and no stdout (rc=$rc, $(awk 'END {print NR}' "$G/p.err") stderr lines: $(head -n 1 "$G/p.err"))"; fi
if [ "$rc" -eq 1 ] && [ ! -e "$S5/review/10/$C4" ] && [ "$(git -C "$R5/repos/proj" worktree list | wc -l)" -eq 1 ] && [ -f "$R5/worktrees/proj" ]; then
	pass "S16-AC-2: a failure after the job folder is written removes what the run made (no job folder, only the clone's own worktree entry)"
else fail "S16-AC-2: a failure after the job folder is written removes what the run made (no job folder, only the clone's own worktree entry) (rc=$rc; review/10: $(ls "$S5/review/10" 2>/dev/null | tr '\n' ' '); worktrees: $(git -C "$R5/repos/proj" worktree list | wc -l))"; fi

# ---- the draft script quotes its paths: the state folder's path holds a space and a single quote
R6="$G/with 'quote"
mkroot "$R6"
S6=$R6/state/proj
prep 10 "$S6"
job6=$(sed -n 1p "$G/p.out"); job6=${job6%/}
if [ "$rc" -eq 0 ] && [ "$job6" = "$S6/review/10/$C4" ] && [ -d "$job6/context" ]; then
	cp "$src/testdata/reviewer/draft-job/context/prior.json" "$src/testdata/reviewer/draft-job/context/checks.md" "$job6/context/"
	(cd / && "$job6/draft" "$G/ok.json") >"$G/d.out" 2>&1
	drc=$?
	if [ "$drc" -eq 0 ] && cmp -s "$G/ok.json" "$job6/review.json"; then
		pass "S16-AC-2: <job>/draft quotes the job folder: with a space and a quote in its path it still validates and writes review.json"
	else fail "S16-AC-2: <job>/draft quotes the job folder: with a space and a quote in its path it still validates and writes review.json (rc=$drc: $(head -n 2 "$G/d.out" | tr '\n' ' '))"; fi
else fail "S16-AC-2: <job>/draft quotes the job folder: with a space and a quote in its path it still validates and writes review.json (prepare did not finish: rc=$rc: $(head -n 1 "$G/p.err"))"; fi

# ---- prepare run through a symlink to a reviewer.py that sits in a folder with a space and a quote: the draft script names the
# real path (quoted) and the template is found there; the symlink's own folder holds no template
dep="$G/dep 'q"
mkdir -p "$dep" "$G/lnk" && cp "$src/forge.py" "$src/reviewer.py" "$src/unattended-review.md" "$dep/" && cp -R "$src/forges" "$dep/forges" && mkdir -p "$dep/testdata" && cp -R "$src/testdata/forge" "$dep/testdata/forge" \
	&& ln -s "$dep/reviewer.py" "$G/lnk/reviewer.py"
R7=$G/r7
mkroot "$R7"
S7=$R7/state/proj
rv_save=$rv; rv=$G/lnk/reviewer.py
prep 10 "$S7"
rv=$rv_save
job7=$(sed -n 1p "$G/p.out"); job7=${job7%/}
if [ "$rc" -eq 0 ] && [ "$job7" = "$S7/review/10/$C4" ] && [ -s "$job7/prompt.md" ]; then
	cp "$src/testdata/reviewer/draft-job/context/prior.json" "$src/testdata/reviewer/draft-job/context/checks.md" "$job7/context/"
	(cd / && "$job7/draft" "$G/ok.json") >"$G/d.out" 2>&1
	drc=$?
	named=$("$real_py" -I -c 'import shlex, sys; print(shlex.split(open(sys.argv[1]).read().split("\n")[1])[3])' "$job7/draft" 2>/dev/null)
	if [ "$drc" -eq 0 ] && cmp -s "$G/ok.json" "$job7/review.json" && [ "$named" = "$dep/reviewer.py" ]; then drc=good; else drc=bad; fi
	if [ "$drc" = bad ]; then fail "S16-AC-2: prepare run through a symlink: <job>/draft runs the real path (quoted), not the symlink's (names '$named': $(head -n 2 "$G/d.out" | tr '\n' ' '))"
	else pass "S16-AC-2: prepare run through a symlink: <job>/draft runs the real path (quoted), not the symlink's"; fi
	if ! grep -qF -- "$G/lnk" "$job7/draft"; then pass "S16-AC-2: prepare run through a symlink: the draft script does not name the symlink"
	else fail "S16-AC-2: prepare run through a symlink: the draft script does not name the symlink"; fi
else
	fail "S16-AC-2: prepare run through a symlink: <job>/draft runs the real path (quoted), not the symlink's (prepare did not finish: rc=$rc: $(head -n 1 "$G/p.err"))"
	fail "S16-AC-2: prepare run through a symlink: the draft script does not name the symlink (prepare did not finish)"
fi

# ---- a PR whose base is not main: release = feat/p10's first commit C3 plus one commit of its own, so the merge base with it is
# C3 (main's is C1): the diff and the commits run against the PR's own base
g checkout -q -b release "$C3" && printf 'release only\n' >"$w/rel-only.txt" && g add . && g commit -q -m 'release moves on' \
	&& g push -q "$bare" release 2>/dev/null
MB13=$(git -C "$bare" merge-base release "$C4")
"$real_py" -I - "$G/world" <<'PY'
import json, os, sys
p = os.path.join(sys.argv[1], "prs.json")
prs = json.load(open(p))
n = dict(prs[0])
n.update(number=13, title="Against release", base="release")
prs.append(n)
json.dump(prs, open(p, "w"))
PY
R8=$G/r8
mkroot "$R8"
S8=$R8/state/proj
prep 13 "$S8"
job8=$(sed -n 1p "$G/p.out"); job8=${job8%/}
if [ "$rc" -eq 0 ] && [ "$MB13" = "$C3" ] && [ -f "$job8/context/diff.patch" ]; then
	git -C "$bare" diff "$MB13" "$C4" >"$G/exp13.diff"
	git -C "$bare" log --reverse --format='%H %s' "$MB13..$C4" >"$G/exp13.commits"
	if cmp -s "$G/exp13.diff" "$job8/context/diff.patch" && [ -s "$G/exp13.diff" ] && ! cmp -s "$G/exp.diff" "$job8/context/diff.patch"; then
		pass "S16-AC-2: a PR whose base is release: diff.patch is git diff <merge-base with release> <head>"
	else fail "S16-AC-2: a PR whose base is release: diff.patch is git diff <merge-base with release> <head>"; fi
	if cmp -s "$G/exp13.commits" "$job8/context/commits.txt" && [ "$(wc -l <"$G/exp13.commits")" -eq 1 ]; then
		pass "S16-AC-2: a PR whose base is release: commits.txt is <merge-base with release>..<head>"
	else fail "S16-AC-2: a PR whose base is release: commits.txt is <merge-base with release>..<head>"; fi
else
	fail "S16-AC-2: a PR whose base is release: diff.patch is git diff <merge-base with release> <head> (rc=$rc, mb $MB13: $(head -n 1 "$G/p.err"))"
	fail "S16-AC-2: a PR whose base is release: commits.txt is <merge-base with release>..<head> (rc=$rc)"
fi

[ "$fails" -eq 0 ] || exit 1
echo "reviewer-prepare.test.sh: all passed"
