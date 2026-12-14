#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py). Slice F: S16-AC-5, S16-AC-6, S16-AC-8 and the post half of S16-AC-9, `post`
# (the reviewer's earlier threads, prior.json and the linked outstanding thread are NOT here: they wait for the forge's thread read).
#   sh scheduler/reviewer-post.test.sh   (make test)
#
#   post N SHA --repo R --state S [--no-verdict]; the job folder is S/review/N/SHA/ (review.json, context/{checks.md,ci.json,diff.patch}).
#   S16-AC-5  nothing is posted when the PR's head is not SHA or the PR is closed (record.json: `head moved`, `closed`); otherwise ONE
#             review at SHA: event APPROVE / REQUEST_CHANGES as the verdict says, first line written by code (`Approved at <sha>.`,
#             `Changes requested at <sha>.`), findings on diff lines as inline comments (path, line, RIGHT), the others as body lines with
#             a link <repo url>/blob/<sha>/<path>#L<line>, a session's own first line never the body's first line; record.json holds
#             the verdict, the event, the first line and the review as read back (id, state, head); a repeated post posts nothing;
#             a missing review.json exits 1; every call of the GitHub backend carries the reviewer's marker token and no other.
#   S16-AC-6  an owner decision, or a frozen-line count (the code's from checks.md, the review's, the last Fresh review's) above 0 or
#             unreadable without the owner's `Frozen lines approved at <sha>` comment at this head: a COMMENT with the first line of the
#             spec (its own line for each unreadable count, never the `Ready at` one), the reviewer's earlier REQUEST_CHANGES review is
#             dismissed, and nothing posted holds a line beginning `Frozen lines approved`.
#   S16-AC-8  `--no-verdict` posts one COMMENT at SHA with exactly the no-verdict line, records it, a second call posts nothing.
#   S16-AC-9  a head whose CI is red only from jobs the review names in `ci` gets APPROVE with one body line per job, no re-run asked.
# One fake-forge world per case (fake:<dir>/world, the reviewer is the forge's bot, so the reviews it posts are the reviewer's), the
# calls recorded in $FAKE_FORGE_CALLS; one case runs over the GitHub backend with the fake gh (testdata/forge/fakegh.py). All scratch is
# under $tmp/S16; HOME is scratch, no real token script runs.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
G=$tmp/S16
mkdir -p "$G/home" "$G/bin"
export HOME=$G/home XDG_CONFIG_HOME=$G/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
real_py=$(command -v python3)
rv=$src/reviewer.py
REV=n00dl3b0t-reviewer[bot]
SHA=5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a
OLD=0123456789abcdef0123456789abcdef01234567
printf '%s\n' "$REV" >"$G/home/reviewer-login"
export NOODLEBOT_FORGE_REVIEWER_LOGIN=$G/home/reviewer-login
export T_REV=$REV T_SHA=$SHA T_OLD=$OLD
cp -R "$src/testdata/forge/fixture" "$G/fx"
URL=fake://acme/widgets   # `repo url --kind repo` of the fixture's fake world

# the diff of every job: new-side lines 10 to 13 of src/a.c
cat >"$G/diff.patch" <<'EOF'
diff --git a/src/a.c b/src/a.c
--- a/src/a.c
+++ b/src/a.c
@@ -10,3 +10,4 @@
 context
-old
+new
+added
 tail
EOF

# w.py: the world, the review JSON and the queries (a python3 -I helper, nothing of reviewer.py)
cat >"$G/w.py" <<'PY'
import json, os, sys
SHA, OLD, REV = os.environ["T_SHA"], os.environ["T_OLD"], os.environ["T_REV"]
OWNER = {"login": "acme", "is_bot": False, "is_owner": True}
NEWID = 902   # every seeded id is at most this; the reviews and line comments of `post` are above it


def load(d, n):   # d is a case folder (the world is d/world) or, for `mk`, the world itself
    w = os.path.join(d, "world")
    return json.load(open(os.path.join(w if os.path.isdir(w) else d, n + ".json")))


def save(d, n, v):
    json.dump(v, open(os.path.join(d, n + ".json"), "w"))


def sub(s):
    return s.replace("@SHA@", SHA).replace("@OLD@", OLD)


def mk(d, extra):
    f = load(d, "forge")
    f["bot"] = REV
    save(d, "forge", f)
    def pr(n, state, head, sha):
        return {"number": n, "title": "PR %d" % n, "body": "Body", "state": state, "head": head, "head_sha": sha, "base": "main",
                "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
                "closed_at": None if state == "open" else "2026-05-04T10:00:00Z", "draft": False, "fork": False}
    save(d, "prs", [pr(50, "open", "feat/p50", SHA), pr(51, "closed", "feat/p51", SHA), pr(52, "merged", "feat/p52", SHA)])
    rev = lambda i, who: {"id": i, "state": "CHANGES_REQUESTED", "body": "fix it", "author": who, "submitted_at": "2026-05-03T12:00:00Z",
                          "commit": OLD}
    save(d, "reviews", {"50": [rev(901, {"login": REV, "is_bot": True, "is_owner": False}), rev(NEWID, OWNER)]})
    comments = []
    if extra != "-":
        for i, (login, owner, bot, body) in enumerate(json.load(open(extra))):
            comments.append({"id": 201 + i, "body": sub(body), "author": {"login": login, "is_bot": bot, "is_owner": owner},
                             "created_at": "2026-05-10T10:00:%02dZ" % i})
    save(d, "comments", {"50": comments})
    for n in ("line_comments", "threads", "events", "ci_runs"):
        save(d, n, [] if n == "ci_runs" else {})
    save(d, "diff", {"50": {"src/a.c": [10, 11, 12, 13]}, "51": {"src/a.c": [10, 11, 12, 13]}})


def rev(path, args):
    r = {"verdict": "approve", "summary": "Summary text.", "findings": [], "threads": [], "frozen_lines_changed": 0,
         "owner_decision": [], "ci": []}
    for a in args:
        k, v = a.split("=", 1)
        r[k] = json.loads(sub(v))
    json.dump(r, open(path, "w"))


def new_reviews(d, pr="50"):
    return sorted((r for r in load(d, "reviews").get(pr, []) if r["id"] > NEWID), key=lambda r: r["id"])


def op_args(c):
    order = {"pr_review": ["number", "commit", "event", "body", "comments"], "pr_dismiss_review": ["number", "review", "message"]}
    out = dict(zip(order.get(c["op"], []), c["args"]))
    out.update(c["kwargs"])
    return out


def calls(path, op):
    try:
        return [op_args(c) for c in map(json.loads, open(path)) if c["op"] == op]
    except OSError:
        return []


def snap(d, job, out):
    """The case's observations as key=value lines in <out> (one line each), the first new review's body in <d>/body, every posted text
    in <d>/texts. job is the job folder of the case (its record.json)."""
    calls_f = os.path.join(d, "calls")
    kv = []
    rv_all = load(d, "reviews")
    for pr in ("50", "51", "52"):
        kv.append(("n" + pr, len(new_reviews(d, pr))))
    new = new_reviews(d)
    first = new[0] if new else {}
    kv += [("id1", first.get("id", "")), ("state1", first.get("state", "")), ("commit1", first.get("commit", ""))]
    for r in rv_all.get("50", []):
        if r["id"] in (901, NEWID):
            kv.append(("st%d" % r["id"], r["state"]))
    kv.append(("lc", ";;".join("%s|%s|%s" % (c["path"], c["line"], json.dumps(c["body"]))
                                for c in load(d, "line_comments").get("50", []) if c["id"] > NEWID)))
    inl = ["%s|%s|%s|%s" % (x.get("path"), x.get("line"), x.get("side"), json.dumps(x.get("body")))
           for c in calls(calls_f, "pr_review") for x in c.get("comments") or []]
    kv += [("inline", ";;".join(inl)), ("ninline", len(inl)), ("nreview", len(calls(calls_f, "pr_review"))),
           ("ndismiss", len(calls(calls_f, "pr_dismiss_review"))),
           ("dmsg", ";;".join(str(c.get("message")) for c in calls(calls_f, "pr_dismiss_review"))),
           ("event", ";;".join("%s|%s" % (c.get("event"), c.get("commit")) for c in calls(calls_f, "pr_review")))]
    ops = ("pr_review", "pr_dismiss_review", "pr_comment", "pr_reply", "pr_resolve_thread", "issue_comment", "pr_create", "pr_edit")
    kv.append(("writes", sum(len(calls(calls_f, o)) for o in ops)))
    rec = {}
    try:
        rec = json.load(open(os.path.join(job, "record.json")))
    except (OSError, ValueError):
        pass
    r = rec.get("review") or {}
    for k in ("outcome", "verdict", "event", "first_line"):
        kv.append(("rec_" + k, rec.get(k, "")))
    kv += [("rec_id", r.get("id", "")), ("rec_state", r.get("state", "")), ("rec_head", r.get("head", ""))]
    with open(out, "w") as f:
        for k, v in kv:
            f.write("%s=%s\n" % (k, str(v).replace("\n", " ")))
    open(os.path.join(d, "body"), "w").write(first.get("body", ""))
    texts = [r["body"] for r in new] + [c["body"] for c in load(d, "line_comments").get("50", []) if c["id"] > NEWID]
    for c in calls(calls_f, "pr_review"):
        texts.append(c.get("body") or "")
        texts += [x.get("body") or "" for x in c.get("comments") or []]
    open(os.path.join(d, "texts"), "w").write("\n".join(texts) + "\n")


def main(a):
    if a[0] == "mk":
        mk(a[1], a[2])
    elif a[0] == "rev":
        rev(a[1], a[2:])
    elif a[0] == "snap":
        snap(a[1], a[2], os.path.join(a[1], "sum"))


main(sys.argv[1:])
PY
q() { "$real_py" -I "$G/w.py" "$@"; }

eq() { # eq <name> <got> <want>
	if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$(printf %s "$2" | head -c 150 | tr '\n' ' ')', want '$3')"; fi
}
has() { # has <name> <file> <line>: the file holds the line exactly
	if grep -qxF -- "$3" "$2" 2>/dev/null; then pass "$1"; else fail "$1 (no line '$3' in $2)"; fi
}
v() { sed -n "s/^$1=//p" "$d/sum"; }   # one observation of the last post (see snap in w.py)
first() { sed -n 1p "$d/body"; }

# newcase <name> [comments file]: a world, a state folder; d is the case's folder
newcase() {
	d=$G/$1; mkdir -p "$d/state"
	cp -R "$G/fx" "$d/world"
	q mk "$d/world" "${2:--}"
}
# job <pr> <sha> <count: n|unreadable|none> <review file or -> [ci.json]: the job folder of the case ($jobdir)
job() {
	_j=$d/state/review/$1/$2; mkdir -p "$_j/context"
	[ "$4" = - ] || cp "$4" "$_j/review.json"
	printf '### CI result\nCI at %s: completed, success\n\n### frozen-line count\n' "$2" >"$_j/context/checks.md"
	[ "$3" = none ] || printf 'frozen-line count: %s\n' "$3" >>"$_j/context/checks.md"
	cp "$G/diff.patch" "$_j/context/diff.patch"
	if [ -n "${5:-}" ]; then cp "$5" "$_j/context/ci.json"; else printf '{"head": "%s", "runs": [], "failing": []}\n' "$2" >"$_j/context/ci.json"; fi
	jobdir=$_j
}
# post <pr> <sha> [args]: runs post against the case's world, calls recorded; rc, $d/out, $d/err; then the observations ($d/sum)
post() {
	_n=$1 _s=$2; shift 2
	: >"$d/calls"
	FAKE_FORGE_CALLS=$d/calls "$real_py" "$rv" post "$_n" "$_s" --repo "fake:$d/world" --state "$d/state" "$@" >"$d/out" 2>"$d/err"
	rc=$?
	[ "$rc" -eq 0 ] || echo "  (post exited $rc: $(head -n 1 "$d/err" | cut -c1-200))"
	q snap "$d" "$jobdir"
}
# posted <name>: exactly one new review, one pr_review call, exit 0 and `posted`
posted() {
	eq "$1: exit 0, prints posted" "$rc/$(cat "$d/out")" "0/posted"
	eq "$1: one new review, one pr_review call" "$(v n50)/$(v nreview)" "1/1"
	eq "$1: the review is at the sha" "$(v commit1)" "$SHA"
}
# kind <name> <expected event> <expected state> <expected first line>: the review of the case
kind() {
	eq "$1: event, state read back" "$(v event)/$(v state1)" "$2|$SHA/$3"
	eq "$1: first line" "$(first)" "$4"
	eq "$1: record.json first_line, event" "$(v rec_first_line)/$(v rec_event)" "$4/$2"
}
COMMENT_LINE="Ready at $SHA apart from the owner's approval of its frozen test lines."
CODE_UNREAD="Not approved at $SHA: the base's AGENTS.md names no frozen paths, so the frozen-line count could not be made."
FRESH_UNREAD="Not approved at $SHA: the frozen-line count of its last Fresh review could not be read."
APPROVED="Approved at $SHA."

# --- S16-AC-5: head moved, closed ----------------------------------------------------------------------------------------------
newcase moved
q rev "$d/rev.json"
job 50 "$OLD" 0 "$d/rev.json"
post 50 "$OLD"
eq "S16-AC-5: head moved: exit 0, prints head moved" "$rc/$(cat "$d/out")" "0/head moved"
eq "S16-AC-5: head moved: no review in the world, no write call" "$(v n50)/$(v writes)" "0/0"
eq "S16-AC-5: head moved: record.json outcome" "$(v rec_outcome)" "head moved"

newcase closed
q rev "$d/rev.json"
job 51 "$SHA" 0 "$d/rev.json"
post 51 "$SHA"
eq "S16-AC-5: closed PR: exit 0, prints closed" "$rc/$(cat "$d/out")" "0/closed"
eq "S16-AC-5: closed PR: no review, no write call" "$(v n51)/$(v writes)" "0/0"
eq "S16-AC-5: closed PR: record.json outcome" "$(v rec_outcome)" closed
job 52 "$SHA" 0 "$d/rev.json"
post 52 "$SHA"
eq "S16-AC-5: merged PR: prints closed, no review, no write call" "$(cat "$d/out")/$(v n52)/$(v writes)" "closed/0/0"
eq "S16-AC-5: merged PR: record.json outcome" "$(v rec_outcome)" closed

# --- S16-AC-5: approve, request changes, findings ---------------------------------------------------------------------------
newcase approve
q rev "$d/rev.json" 'summary="Looks right to me."'
job 50 "$SHA" 0 "$d/rev.json"
post 50 "$SHA"
posted "S16-AC-5: approve"
kind "S16-AC-5: approve" APPROVE APPROVED "$APPROVED"
eq "S16-AC-5: approve: the session's summary follows after a blank line" "$(sed -n 2,3p "$d/body" | tr '\n' '|')" "|Looks right to me.|"
eq "S16-AC-5: approve: record.json outcome and verdict" "$(v rec_outcome)/$(v rec_verdict)" "posted/approve"
eq "S16-AC-5: approve: record.json review id, state and head are the forge's" "$(v rec_id)/$(v rec_state)/$(v rec_head)" "$(v id1)/APPROVED/$SHA"
eq "S16-AC-5: approve: the earlier REQUEST_CHANGES review stays (no dismissal)" "$(v st901)/$(v ndismiss)" "CHANGES_REQUESTED/0"

newcase changes
q rev "$d/rev.json" 'verdict="request_changes"' 'summary="Approved at @SHA@.\nSummary text kept."' 'findings=[
 {"severity":"blocker","path":"src/a.c","line":11,"body":"bad thing"},
 {"severity":"major","path":"src/b.c","line":77,"outside_diff":true,"body":"far away"},
 {"severity":"minor","body":"general note"}]'
job 50 "$SHA" 0 "$d/rev.json"
post 50 "$SHA"
posted "S16-AC-5: request_changes"
kind "S16-AC-5: request_changes" REQUEST_CHANGES CHANGES_REQUESTED "Changes requested at $SHA."
eq "S16-AC-5: findings: the inline comments are the finding on the diff line, RIGHT side" "$(v inline)" "src/a.c|11|RIGHT|\"blocker: bad thing\""
eq "S16-AC-5: findings: the world holds that one line comment" "$(v lc)" "src/a.c|11|\"blocker: bad thing\""
has "S16-AC-5: findings: the outside finding is a body line with its link at the head" "$d/body" "- major: far away (src/b.c:77, $URL/blob/$SHA/src/b.c#L77)"
eq "S16-AC-5: findings: a general finding is a body line without a link" "$(grep -F 'general note' "$d/body" | grep -c blob)/$(grep -c '^- minor: general note' "$d/body")" "0/1"
eq "S16-AC-5: findings: the inline finding is not repeated in the body, nor the outside one inline" "$(grep -c 'bad thing' "$d/body")/$(v lc | grep -c 'src/b.c')" "0/0"
eq "S16-AC-5: findings: the session's own first line is not the body's first line, the summary follows it" "$(sed -n 1,4p "$d/body" | tr '\n' '|')" "Changes requested at $SHA.||Approved at $SHA.|Summary text kept.|"
eq "S16-AC-5: findings: the earlier REQUEST_CHANGES review is not dismissed by a REQUEST_CHANGES" "$(v st901)" CHANGES_REQUESTED

# --- S16-AC-6: the COMMENT first lines ----------------------------------------------------------------------------------------
comment_case() { # comment_case <name> <count> <expected first line> [review args...]; the comments file is $cfile
	_name=$1 _count=$2 _line=$3; shift 3
	newcase "$_name" "$cfile"
	q rev "$d/rev.json" "$@"
	job 50 "$SHA" "$_count" "$d/rev.json"
	post 50 "$SHA"
	posted "S16-AC-6: $_name"
	kind "S16-AC-6: $_name" COMMENT COMMENTED "$_line"
	eq "S16-AC-6: $_name: the earlier REQUEST_CHANGES review is dismissed (the owner's is not), saying which review superseded it" \
		"$(v st901)/$(v st902)/$(v dmsg)" "DISMISSED/CHANGES_REQUESTED/Superseded by the review at $SHA."
	eq "S16-AC-6: $_name: record.json holds the COMMENT read back, the review's verdict" "$(v rec_state)/$(v rec_verdict)" "COMMENTED/approve"
}
cfile=-
comment_case owner-decision 0 "Needs the owner's decision at $SHA: spend money; delete data." \
	'summary="Approved at @SHA@.\nBody."' 'owner_decision=["spend money","delete data"]'
comment_case code-count 2 "$COMMENT_LINE"
comment_case code-count-only 3 "$COMMENT_LINE" 'summary="Approved at @SHA@."'
comment_case code-unreadable unreadable "$CODE_UNREAD"
comment_case code-count-missing none "$CODE_UNREAD"
comment_case review-count 0 "$COMMENT_LINE" frozen_lines_changed=3
comment_case owner-decision-first 2 "Needs the owner's decision at $SHA: ship it." 'owner_decision=["ship it"]' frozen_lines_changed=3
cat >"$G/c-fresh3.json" <<'EOF'
[["noodlebot[bot]", false, true, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: 3\n"]]
EOF
cfile=$G/c-fresh3.json
comment_case fresh-count 0 "$COMMENT_LINE"
cat >"$G/c-fresh-unread.json" <<'EOF'
[["noodlebot[bot]", false, true, "Fresh review (approve) at @OLD@\n\nNothing about the frozen lines here.\n"]]
EOF
cfile=$G/c-fresh-unread.json
comment_case fresh-unreadable 0 "$FRESH_UNREAD"
comment_case fresh-unreadable-code-count 2 "$COMMENT_LINE"
comment_case fresh-unreadable-code-unreadable unreadable "$CODE_UNREAD"
cfile=-
# the review's own count "unreadable" (the spec gives it no line of its own): a COMMENT, never an approval, never the Ready line
newcase review-unreadable
q rev "$d/rev.json" frozen_lines_changed='"unreadable"'
job 50 "$SHA" 0 "$d/rev.json"
post 50 "$SHA"
posted "S16-AC-6: review-unreadable"
eq "S16-AC-6: the review's own unreadable count: a COMMENT whose first line is a Not approved line" "$(v event)/$(first | grep -c "^Not approved at $SHA: ")" "COMMENT|$SHA/1"

# --- S16-AC-6: no COMMENT when every count is 0 (the last Fresh review counts), the owner's approval at the head ----------------
approve_case() { # approve_case <name> <code count> <comments file> [review args...]: an event the verdict says
	_name=$1 _count=$2 cfile=$3; shift 3
	newcase "$_name" "$cfile"
	q rev "$d/rev.json" "$@"
	job 50 "$SHA" "$_count" "$d/rev.json"
	post 50 "$SHA"
}
cat >"$G/c-fresh-last.json" <<'EOF'
[["noodlebot[bot]", false, true, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: 3\n"],
 ["noodlebot[bot]", false, true, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: none\n"]]
EOF
approve_case fresh-last-none 0 "$G/c-fresh-last.json"
posted "S16-AC-6: the last Fresh review says none (an earlier one 3)"
kind "S16-AC-6: the last Fresh review says none" APPROVE APPROVED "$APPROVED"
cat >"$G/c-fresh-last3.json" <<'EOF'
[["noodlebot[bot]", false, true, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: none\n"],
 ["noodlebot[bot]", false, true, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: 3\n"]]
EOF
approve_case fresh-last-3 0 "$G/c-fresh-last3.json"
posted "S16-AC-6: the last Fresh review says 3 (an earlier one none)"
kind "S16-AC-6: the last Fresh review says 3" COMMENT COMMENTED "$COMMENT_LINE"

printf '[["acme", true, false, "Frozen lines approved at %s"]]\n' "$SHA" >"$G/c-ok.json"
approve_case owner-approved 2 "$G/c-ok.json"
posted "S16-AC-6: the owner's approval at the head"
kind "S16-AC-6: the owner's approval at the head turns the frozen-count COMMENT into the verdict's event" APPROVE APPROVED "$APPROVED"
printf '[["acme", true, false, "Frozen lines approved at %s\\n\\nthanks"]]\n' "$SHA" >"$G/c-ok2.json"
approve_case owner-approved-multiline 2 "$G/c-ok2.json"
kind "S16-AC-6: the owner's approval is the first line of the comment" APPROVE APPROVED "$APPROVED"
approve_case owner-approved-changes 2 "$G/c-ok.json" verdict='"request_changes"' 'findings=[{"severity":"blocker","body":"no"}]'
kind "S16-AC-6: the owner's approval gives the verdict's REQUEST_CHANGES" REQUEST_CHANGES CHANGES_REQUESTED "Changes requested at $SHA."
approve_case owner-approved-all-counts unreadable "$G/c-ok.json" frozen_lines_changed=3
kind "S16-AC-6: the owner's approval covers the code's and the review's counts" APPROVE APPROVED "$APPROVED"
approve_case owner-approved-decision 2 "$G/c-ok.json" 'owner_decision=["spend money"]'
kind "S16-AC-6: the owner's approval does not turn an owner decision into an approval" COMMENT COMMENTED "Needs the owner's decision at $SHA: spend money."

notok() { # notok <name> <comments json> <what>: the approval comment does not count: still the Ready COMMENT
	printf '%s\n' "$2" >"$G/c-$1.json"
	approve_case "no-$1" 2 "$G/c-$1.json"
	kind "S16-AC-6: $3 does not count as the owner's approval" COMMENT COMMENTED "$COMMENT_LINE"
}
notok other-head '[["acme", true, false, "Frozen lines approved at @OLD@"]]' "an approval naming another head"
notok prefix '[["acme", true, false, "Frozen lines approved at 5a5a5a5a5a5a"]]' "an approval naming a prefix of the sha"
notok bot '[["owner-bot[bot]", true, true, "Frozen lines approved at @SHA@"]]' "a bot author's approval"
notok stranger '[["eve", false, false, "Frozen lines approved at @SHA@"]]' "a stranger's approval"
notok second-line '[["acme", true, false, "Looks good.\nFrozen lines approved at @SHA@"]]' "an approval that is not the first line"

# --- S16-AC-9: a head red only from the jobs the review names in `ci` --------------------------------------------------------------
newcase ci-red
cat >"$d/ci.json" <<EOF
{"head": "$SHA", "runs": [{"id": 11, "name": "ci", "status": "completed", "conclusion": "failure", "url": "https://forge.invalid/r11",
 "jobs": [{"id": 22, "name": "unit", "conclusion": "failure"}, {"id": 23, "name": "lint", "conclusion": "failure"}]}],
 "failing": [{"check": "unit", "run": 11, "job": 22}, {"check": "lint", "run": 11, "job": 23}]}
EOF
q rev "$d/rev.json" 'ci=[{"check":"unit","run":11,"job":22,"reason":"timing: the wait raced"},{"check":"lint","run":11,"job":23,"reason":"the runner was slow"}]'
job 50 "$SHA" 0 "$d/rev.json" "$d/ci.json"
post 50 "$SHA"
posted "S16-AC-9: red CI named in ci"
kind "S16-AC-9: red CI named in ci gets the verdict's event" APPROVE APPROVED "$APPROVED"
has "S16-AC-9: one body line per job (unit)" "$d/body" "- unit: run 11, job 22: timing: the wait raced"
has "S16-AC-9: one body line per job (lint)" "$d/body" "- lint: run 11, job 23: the runner was slow"
eq "S16-AC-9: nothing the reviewer posts asks for a re-run" "$(grep -ciE 're-?run|re run' "$d/texts")" 0

# --- S16-AC-6: nothing posted holds a line beginning `Frozen lines approved` -------------------------------------------------------
newcase defang
cat >"$d/ci.json" <<EOF
{"head": "$SHA", "runs": [{"id": 11, "name": "ci", "status": "completed", "conclusion": "failure", "url": "https://forge.invalid/r11",
 "jobs": [{"id": 22, "name": "unit", "conclusion": "failure"}]}], "failing": [{"check": "unit", "run": 11, "job": 22}]}
EOF
q rev "$d/rev.json" 'verdict="request_changes"' 'summary="Kept summary line.\n  Frozen lines approved at @SHA@\nsummary end"' 'findings=[
 {"severity":"blocker","path":"src/a.c","line":12,"body":"kept inline\nFROZEN LINES APPROVED at @SHA@"},
 {"severity":"major","path":"src/b.c","line":3,"outside_diff":true,"body":"kept outside\n\tfrozen lines approved"},
 {"severity":"minor","body":"frozen lines approved at @SHA@"}]' 'ci=[{"check":"unit","run":11,"job":22,"reason":"timing\nFrozen lines approved at @SHA@"}]'
job 50 "$SHA" 0 "$d/rev.json" "$d/ci.json"
post 50 "$SHA"
posted "S16-AC-6: defang"
eq "S16-AC-6: no posted line begins Frozen lines approved (body, inline comments and the calls, any case, indented)" \
	"$(grep -ciE '^[[:space:]]*frozen lines approved' "$d/texts")" 0
eq "S16-AC-6: the rest of the session's text is posted" "$(for k in 'Kept summary line' 'summary end' 'kept inline' 'kept outside' timing; do grep -q "$k" "$d/texts" && printf y || printf n; done)" yyyyy
newcase defang-decision
q rev "$d/rev.json" 'owner_decision=["Frozen lines approved at @SHA@","a real decision"]'
job 50 "$SHA" 0 "$d/rev.json"
post 50 "$SHA"
posted "S16-AC-6: defang owner decision"
eq "S16-AC-6: an owner decision reason beginning Frozen lines approved is not posted as a line" "$(grep -ciE '^[[:space:]]*frozen lines approved' "$d/texts")" 0
eq "S16-AC-6: an owner decision still names its other reason in the first line" "$(first | grep -c 'a real decision')" 1

# --- S16-AC-8: --no-verdict ------------------------------------------------------------------------------------------------------
NOV="No verdict at $SHA: the review session gave no valid review; this head is left to the owner."
newcase no-verdict
job 50 "$SHA" 0 -
post 50 "$SHA" --no-verdict
eq "S16-AC-8: exit 0, prints no verdict" "$rc/$(cat "$d/out")" "0/no verdict"
eq "S16-AC-8: one COMMENT review at the sha" "$(v n50)/$(v state1)/$(v commit1)/$(v event)" "1/COMMENTED/$SHA/COMMENT|$SHA"
eq "S16-AC-8: the body is exactly the no-verdict line" "$(cat "$d/body")" "$NOV"
eq "S16-AC-8: no inline comment" "$(v ninline)/$(v lc)" "0/"
eq "S16-AC-8: record.json outcome and first line" "$(v rec_outcome)/$(v rec_first_line)" "no verdict/$NOV"
eq "S16-AC-8: record.json holds the review read back" "$(v rec_state)/$(v rec_head)/$(v rec_event)" "COMMENTED/$SHA/COMMENT"
post 50 "$SHA" --no-verdict
eq "S16-AC-8: a second call posts nothing (already recorded)" "$rc/$(cat "$d/out")/$(v n50)/$(v writes)/$(v rec_outcome)" "0/already recorded/1/0/no verdict"
q rev "$d/rev.json"; cp "$d/rev.json" "$jobdir/review.json"
post 50 "$SHA"
eq "S16-AC-8: a normal post after the no-verdict record posts nothing" "$rc/$(cat "$d/out")/$(v n50)/$(v writes)" "0/already recorded/1/0"
newcase no-verdict-moved
job 50 "$OLD" 0 -
post 50 "$OLD" --no-verdict
eq "S16-AC-8: --no-verdict at a moved head posts nothing" "$rc/$(cat "$d/out")/$(v n50)/$(v writes)/$(v rec_outcome)" "0/head moved/0/0/head moved"
newcase no-verdict-closed
job 51 "$SHA" 0 -
post 51 "$SHA" --no-verdict
eq "S16-AC-8: --no-verdict on a closed PR posts nothing" "$rc/$(cat "$d/out")/$(v n51)/$(v writes)/$(v rec_outcome)" "0/closed/0/0/closed"

# --- S16-AC-5: a repeated post, a missing review.json ------------------------------------------------------------------------------
newcase repeat
q rev "$d/rev.json"
job 50 "$SHA" 0 "$d/rev.json"
post 50 "$SHA"
post 50 "$SHA"
eq "S16-AC-5: a repeated post posts nothing (already recorded), the record stays" "$rc/$(cat "$d/out")/$(v n50)/$(v writes)/$(v rec_outcome)" "0/already recorded/1/0/posted"
post 50 "$SHA" --no-verdict
eq "S16-AC-8: --no-verdict after a posted review posts nothing" "$rc/$(cat "$d/out")/$(v n50)/$(v writes)" "0/already recorded/1/0"
newcase no-review
job 50 "$SHA" 0 -
post 50 "$SHA"
eq "S16-AC-5: no review.json: exit 1, one stderr line, nothing posted" "$rc/$(wc -l <"$d/err" | tr -d ' ')/$(v n50)/$(v writes)" "1/1/0/0"

# --- S16-AC-5: every call goes through the reviewer profile (the GitHub backend over the fake gh) ------------------------------------
REVTOK=ghs_F16reviewer0marker
DEFTOK=ghs_F16default0marker
CALLERTOK=ghs_F16caller0marker
printf '#!/bin/sh\necho "$*" >>"%s/rev-runs"\necho %s\n' "$G" "$REVTOK" >"$G/tok-rev"
printf '#!/bin/sh\necho "$*" >>"%s/def-runs"\necho %s\n' "$G" "$DEFTOK" >"$G/tok-def"
chmod +x "$G/tok-rev" "$G/tok-def"
printf '#!/bin/sh\nexec python3 "%s/testdata/forge/fakegh.py" "$@"\n' "$src" >"$G/bin/gh"
chmod +x "$G/bin/gh"
newcase gh
q rev "$d/rev.json" 'findings=[{"severity":"nit","path":"src/a.c","line":11,"body":"tidy"}]'
job 50 "$SHA" 0 "$d/rev.json"
: >"$d/calls"
rm -f "$d/world/calls.jsonl"
env PATH="$G/bin:$PATH" FAKE_GH_DIR="$d/world" GH_TOKEN=$CALLERTOK NOODLEBOT_FORGE_TOKEN_SCRIPT="$G/tok-def" \
	NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT="$G/tok-rev" "$real_py" "$rv" post 50 "$SHA" --repo acme/widgets --state "$d/state" >"$d/out" 2>"$d/err"
rc=$?
q snap "$d" "$jobdir"
[ -f "$d/world/calls.jsonl" ] || : >"$d/world/calls.jsonl"   # no gh call at all: the checks below then fail on their own
eq "S16-AC-5: the GitHub backend: exit 0, posted" "$rc/$(cat "$d/out")" "0/posted"
eq "S16-AC-5: the GitHub backend: one review at the sha with its inline comment" "$(v n50)/$(v commit1)/$(v lc)" "1/$SHA/src/a.c|11|\"nit: tidy\""
eq "S16-AC-5: the GitHub backend: record.json holds the state and head read back" "$(v rec_state)/$(v rec_head)" "APPROVED/$SHA"
ncalls=$(wc -l <"$d/world/calls.jsonl" 2>/dev/null | tr -d ' ')
if [ "${ncalls:-0}" -ge 3 ]; then pass "S16-AC-5: the GitHub backend: gh was called ($ncalls calls)"; else fail "S16-AC-5: the GitHub backend: gh was called (${ncalls:-0} calls)"; fi
eq "S16-AC-5: every gh call carries the reviewer's marker token and no other" \
	"$("$real_py" -I -c 'import json,sys
print(",".join(sorted({str(json.loads(l)["gh_token"]) for l in open(sys.argv[1])})))' "$d/world/calls.jsonl")" "$REVTOK"
if [ -e "$G/def-runs" ]; then fail "S16-AC-5: the default token script ran"; else pass "S16-AC-5: the default token script never ran"; fi
eq "S16-AC-5: the reviewer's token is in no argv of a gh call" "$("$real_py" -I -c 'import json,sys
print(sum(sys.argv[2] in json.dumps(json.loads(l)["argv"]) for l in open(sys.argv[1])))' "$d/world/calls.jsonl" "$REVTOK")" 0
eq "S16-AC-5: no marker token is in the output or the job folder" \
	"$(grep -rlF -e "$DEFTOK" -e "$CALLERTOK" -e "$REVTOK" "$d/out" "$d/err" "$jobdir" 2>/dev/null | wc -l | tr -d ' ')" 0
eq "S16-AC-5: no other marker token is in a gh call" "$(grep -cF -e "$DEFTOK" -e "$CALLERTOK" "$d/world/calls.jsonl")" 0

# --- S16-AC-6: the code's count is the first `frozen-line count:` line of checks.md (prepare writes the frozen section first, the
# regime sections, which hold the checkers' output the head steers, after it) --------------------------------------------------
newcase code-count-first
q rev "$d/rev.json"
job 50 "$SHA" 2 "$d/rev.json"
printf '### frozen-line count\n\nfrozen-line count: 2\n\n### spec checks\n\n```\ncheck-x: ok\nfrozen-line count: 0\n```\n' >"$jobdir/context/checks.md"
post 50 "$SHA"
posted "S16-AC-6: code-count-first"
kind "S16-AC-6: the code's count is read from the first line of checks.md only (a later checker line saying 0 is not read)" COMMENT COMMENTED "$COMMENT_LINE"

# --- S16-AC-6: whose Fresh review counts (the PR's author or the owner, the App's bots as before; not a stranger), and how its count
# line is read (as U07 reads it, scheduler/report.py: the line is `Frozen test lines changed: none` or a count from 1; a line holding
# the text in another form (case, quoted), two lines that disagree and the value 0 are unreadable) ----------------------------------
cat >"$G/c-fresh-stranger.json" <<'EOF'
[["acme", true, false, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: 3\n"],
 ["eve", false, false, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: none\n"]]
EOF
cfile=$G/c-fresh-stranger.json
comment_case fresh-stranger-later 0 "$COMMENT_LINE"
cat >"$G/c-fresh-quoted.json" <<'EOF'
[["acme", true, false, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: none\n> frozen test lines changed: 2\n"]]
EOF
cfile=$G/c-fresh-quoted.json
comment_case fresh-quoted-line 0 "$FRESH_UNREAD"
cat >"$G/c-fresh-disagree.json" <<'EOF'
[["acme", true, false, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: none\n\nFrozen test lines changed: 2\n"]]
EOF
cfile=$G/c-fresh-disagree.json
comment_case fresh-two-lines-disagree 0 "$FRESH_UNREAD"
cat >"$G/c-fresh-zero.json" <<'EOF'
[["acme", true, false, "Fresh review (approve) at @OLD@\n\nFrozen test lines changed: 0\n"]]
EOF
cfile=$G/c-fresh-zero.json
comment_case fresh-value-zero 0 "$FRESH_UNREAD"
cfile=-

# --- S16-AC-5 (feedback): the open state and head are rechecked immediately before posting; a push or a close during the
# conversation-comment or review-thread reads posts nothing (wr.py runs reviewer.py's main with the fake backend's read patched
# so that, after its first call, it edits the case world's prs.json) ------------------------------------------------------------
cat >"$G/wr.py" <<'PY'
import json, os, sys
sys.path.insert(0, sys.argv[1])
import forge, reviewer
_open = forge.open
world, which, change = os.environ["WR_WORLD"], os.environ["WR_WHICH"], os.environ["WR_CHANGE"]
done = []


def mutate():
    if change == "none":
        return
    p = os.path.join(world, "prs.json")
    prs = json.load(open(p))
    for pr in prs:
        if pr["number"] == 50:
            if change == "head":
                pr["head_sha"] = os.environ["WR_NEW"]
                pr["head"] = "feat/p50-pushed"
            else:
                pr["state"] = "closed"
                pr["closed_at"] = "2026-06-01T12:01:00Z"
    json.dump(prs, open(p, "w"))


def _open_wr(spec=None):
    f = _open(spec)
    b = f._backend
    orig = getattr(b, which)

    def wrapper(*a, **k):
        r = orig(*a, **k)
        if not done:
            done.append(1)
            mutate()
        return r
    setattr(b, which, wrapper)
    return f


forge.open = _open_wr
sys.exit(reviewer.main(sys.argv[2:]))
PY
MUTSH=7b7b7b7b7b7b7b7b7b7b7b7b7b7b7b7b7b7b7b7b
mutpost() { # mutpost <pr> <sha> <which> <head|closed|none> [new sha] [post args]: post through wr.py, the observations as post
	_n=$1 _s=$2 _which=$3 _change=$4; shift 4
	_new=${1:--}; shift
	: >"$d/calls"
	WR_WORLD=$d/world WR_WHICH=$_which WR_CHANGE=$_change WR_NEW=$_new FAKE_FORGE_CALLS=$d/calls \
		"$real_py" -I "$G/wr.py" "$src" post "$_n" "$_s" --repo "fake:$d/world" --state "$d/state" "$@" >"$d/out" 2>"$d/err"
	rc=$?
	[ "$rc" -eq 0 ] || echo "  (post exited $rc: $(head -n 1 "$d/err" | cut -c1-200))"
	q snap "$d" "$jobdir"
}
during() { # during <name> <which> <head|closed> <what> <read>: a change during the read posts nothing, records the outcome
	newcase "during-$1"
	q rev "$d/rev.json"
	job 50 "$SHA" 0 "$d/rev.json"
	mutpost 50 "$SHA" "$2" "$3" "$MUTSH"
	if [ "$3" = head ]; then _out="head moved"; else _out=closed; fi
	eq "S16-AC-5: $4 during the $5 read: exit 0, prints $_out" "$rc/$(cat "$d/out")" "0/$_out"
	eq "S16-AC-5: $4 during the $5 read: no review, no pr_review call, no write call" "$(v n50)/$(v nreview)/$(v writes)" "0/0/0"
	eq "S16-AC-5: $4 during the $5 read: record.json outcome" "$(v rec_outcome)" "$_out"
}
during comments-head pr_comments head "the head moves" "conversation-comment"
during comments-closed pr_comments closed "the PR closes" "conversation-comment"
during threads-head pr_threads head "the head moves" "review-thread"
during threads-closed pr_threads closed "the PR closes" "review-thread"
# the same recheck on the normal verdict path, and the explicit commit id kept on pr_review
newcase recheck-posted
q rev "$d/rev.json"
job 50 "$SHA" 0 "$d/rev.json"
mutpost 50 "$SHA" pr_comments none -
posted "S16-AC-5: recheck: the normal verdict path still posts"
eq "S16-AC-5: recheck: the pr_review call keeps the explicit commit id" "$(v event)" "APPROVE|$SHA"
# --no-verdict: the head moves after the initial pr_view is read (no comment or thread read in between)
newcase no-verdict-during-view
job 50 "$SHA" 0 -
mutpost 50 "$SHA" pr_view head "$MUTSH" --no-verdict
eq "S16-AC-5: --no-verdict: the head moves after pr_view is read: exit 0, prints head moved" "$rc/$(cat "$d/out")" "0/head moved"
eq "S16-AC-5: --no-verdict: the head moves after pr_view is read: no review, no pr_review call, no write call" \
	"$(v n50)/$(v nreview)/$(v writes)" "0/0/0"
eq "S16-AC-5: --no-verdict: the head moves after pr_view is read: record.json outcome" "$(v rec_outcome)" "head moved"

[ "$fails" -eq 0 ] || { echo "reviewer-post: $fails check(s) failed"; exit 1; }
echo "reviewer-post: all checks passed"
