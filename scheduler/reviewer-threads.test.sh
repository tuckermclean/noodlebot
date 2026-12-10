#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py), slice I: S16-AC-5, the thread part of `post`.
#   sh scheduler/reviewer-threads.test.sh   (make test)
#
#   post N SHA --repo R --state S; the job folder is S/review/N/SHA/ (review.json with its `threads` [{id, status}],
#   context/{checks.md,ci.json,diff.patch,prior.json}); prior.json lists the reviewer's earlier threads (id, comment = root comment id,
#   path, line, url, body, resolved, resolved_by), the live state of a thread is read with `pr threads` before the review is posted.
#   S16-AC-5  after the review is posted and recorded, each thread the review marks `addressed` gets ONE reply to its root comment
#             naming the sha (`Addressed at <sha>.`) and is resolved (a reply only when it is already resolved, by another author),
#             its id appended to S/review/N/addressed (one a line) and record.json gets "threads": {"replied": [ids], "resolved": [ids]};
#             an `outstanding` thread gets no call; an `outstanding` thread another author resolved is a body line
#             `- thread resolved by <login> but still outstanding (<path>:<line>, <url>)` of the review posted (one the reviewer resolved
#             is not); head moved, closed, already recorded and --no-verdict make no thread call at all; a thread whose reply fails
#             leaves the rest handled, the review posted and recorded, exit 1 with one stderr line; every thread write on the GitHub
#             backend carries the reviewer's marker token and no other; no reply holds a line beginning `Frozen lines approved`.
# One fake-forge world per case (fake:<dir>/world; the reviewer is the forge's bot), the calls recorded in $FAKE_FORGE_CALLS; one case
# over the GitHub backend with the fake gh. All scratch is under $tmp/S16; HOME is scratch, no real token script runs.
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

# w.py: the world, the review JSON, prior.json and the observations (a python3 -I helper, nothing of reviewer.py)
#   thr <world> <pr> SPEC...   seeds threads; SPEC = id:comment:resolved(0|1):resolved_by(-)[:flags][:path:line]   (flag nolc: the root
#                              comment is not in line_comments.json, so a reply to it fails; flag rev: the reviewer wrote it)
#   prior <jobdir> SPEC...     writes <jobdir>/context/prior.json from the same specs
cat >"$G/w.py" <<'PY'
import json, os, sys
SHA, OLD, REV = os.environ["T_SHA"], os.environ["T_OLD"], os.environ["T_REV"]
OWNER = {"login": "acme", "is_bot": False, "is_owner": True}
NEWID = 901   # the only seeded review; the reviews of `post` are above it


def load(d, n):
    w = os.path.join(d, "world")
    return json.load(open(os.path.join(w if os.path.isdir(w) else d, n + ".json")))


def save(d, n, v):
    json.dump(v, open(os.path.join(d, n + ".json"), "w"))


def sub(s):
    return s.replace("@SHA@", SHA).replace("@OLD@", OLD)


def mk(d):
    f = load(d, "forge")
    f["bot"] = REV
    save(d, "forge", f)
    def pr(n, state):
        return {"number": n, "title": "PR %d" % n, "body": "Body", "state": state, "head": "feat/p%d" % n, "head_sha": SHA, "base": "main",
                "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
                "closed_at": None if state == "open" else "2026-05-04T10:00:00Z", "draft": False, "fork": False}
    save(d, "prs", [pr(50, "open"), pr(51, "closed")])
    save(d, "reviews", {"50": [{"id": 901, "state": "COMMENTED", "body": "earlier", "author": OWNER,
                                "submitted_at": "2026-05-03T12:00:00Z", "commit": OLD}]})
    save(d, "comments", {"50": []})
    for n in ("line_comments", "threads", "events", "ci_runs"):
        save(d, n, [] if n == "ci_runs" else {})
    save(d, "diff", {"50": {"src/a.c": [10, 11, 12, 13]}, "51": {"src/a.c": [10, 11, 12, 13]}})


def spec(s):
    p = (s.split(":") + [""] * 7)[:7]
    return {"id": p[0], "cid": int(p[1]), "res": p[2] == "1", "by": None if p[3] in ("", "-") else p[3], "flags": p[4].split(","),
            "path": p[5] or "src/a.c", "line": int(p[6] or 11)}


def thr(d, pr, specs):
    lc, th = load(d, "line_comments"), load(d, "threads")
    for s in map(spec, specs):
        who = {"login": REV, "is_bot": True, "is_owner": False}
        if "nolc" not in s["flags"]:
            lc.setdefault(pr, []).append({"id": s["cid"], "body": "root of " + s["id"], "author": who, "path": s["path"], "line": s["line"],
                                          "in_reply_to": None, "created_at": "2026-05-04T10:00:00Z", "outdated": False})
        t = {"id": s["id"], "resolved": s["res"], "comments": [s["cid"]]}
        if s["by"]:
            t["resolved_by"] = s["by"]
        th.setdefault(pr, []).append(t)
    save(d, "line_comments", lc)
    save(d, "threads", th)


def prior(job, specs):
    out = [{"id": s["id"], "comment": s["cid"], "path": s["path"], "line": s["line"], "url": "https://example.test/pull/50#r%d" % s["cid"],
            "body": "root of " + s["id"], "resolved": s["res"], "resolved_by": s["by"]} for s in map(spec, specs)]
    json.dump(out, open(os.path.join(job, "context", "prior.json"), "w"), indent=2)


def rev(path, args):
    r = {"verdict": "approve", "summary": "Summary text.", "findings": [], "threads": [], "frozen_lines_changed": 0,
         "owner_decision": [], "ci": []}
    for a in args:
        k, v = a.split("=", 1)
        r[k] = json.loads(sub(v))
    json.dump(r, open(path, "w"))


def op_args(c):
    order = {"pr_reply": ["number", "to", "body"], "pr_resolve_thread": ["thread"], "pr_threads": ["number"]}
    out = dict(zip(order.get(c["op"], []), c["args"]))
    out.update(c["kwargs"])
    return out


def calls(path, op):
    try:
        return [op_args(c) for c in map(json.loads, open(path)) if c["op"] == op]
    except OSError:
        return []


def snap(d, job, out):
    cf = os.path.join(d, "calls")
    new = sorted((r for r in load(d, "reviews").get("50", []) if r["id"] > NEWID), key=lambda r: r["id"])
    first = new[0] if new else {}
    rep, res, rd = calls(cf, "pr_reply"), calls(cf, "pr_resolve_thread"), calls(cf, "pr_threads")
    rec = {}
    try:
        rec = json.load(open(os.path.join(job, "record.json")))
    except (OSError, ValueError):
        pass
    try:
        addressed = open(os.path.join(os.path.dirname(job), "addressed")).read().split("\n")
    except OSError:
        addressed = ["<none>"]
    th = [t for lst in load(d, "threads").values() for t in lst]
    texts = [r["body"] for r in new] + [str(c.get("body")) for c in rep]
    kv = [("n50", len(new)), ("nreply", len(rep)), ("nresolve", len(res)), ("nthreads", len(rd)),
          ("replies", ";;".join("%s|%s" % (c.get("to"), c.get("body")) for c in rep)),
          ("resolves", ";;".join(str(c.get("thread")) for c in res)),
          ("world", ";".join("%s=%d" % (t["id"], bool(t["resolved"])) for t in th)),
          ("addressed", ",".join(addressed).strip(",")),
          ("rec_outcome", rec.get("outcome", "")), ("rec_threads", json.dumps(rec.get("threads"), sort_keys=True)),
          ("nfrozen", sum(1 for t in texts for line in t.split("\n") if line.startswith("Frozen lines approved")))]
    with open(out, "w") as f:
        for k, v in kv:
            f.write("%s=%s\n" % (k, str(v).replace("\n", " ")))
    open(os.path.join(d, "body"), "w").write(first.get("body", ""))


def main(a):
    if a[0] == "mk":
        mk(a[1])
    elif a[0] == "thr":
        thr(a[1], a[2], a[3:])
    elif a[0] == "prior":
        prior(a[1], a[2:])
    elif a[0] == "rev":
        rev(a[1], a[2:])
    elif a[0] == "snap":
        snap(a[1], a[2], os.path.join(a[1], "sum"))


main(sys.argv[1:])
PY
q() { "$real_py" -I "$G/w.py" "$@"; }

eq() { # eq <name> <got> <want>
	if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$(printf %s "$2" | head -c 200 | tr '\n' ' ')', want '$3')"; fi
}
has() { # has <name> <file> <line>: the file holds the line exactly
	if grep -qxF -- "$3" "$2" 2>/dev/null; then pass "$1"; else fail "$1 (no line '$3' in $2)"; fi
}
v() { sed -n "s/^$1=//p" "$d/sum"; }

newcase() { d=$G/$1; mkdir -p "$d/state"; cp -R "$G/fx" "$d/world"; q mk "$d/world"; }
# job <pr> <sha> <review file or ->: the job folder of the case ($jobdir)
job() {
	_j=$d/state/review/$1/$2; mkdir -p "$_j/context"
	[ "$3" = - ] || cp "$3" "$_j/review.json"
	printf '### frozen-line count\n\nfrozen-line count: 0\n' >"$_j/context/checks.md"
	cp "$G/diff.patch" "$_j/context/diff.patch"
	printf '{"head": "%s", "runs": [], "failing": []}\n' "$2" >"$_j/context/ci.json"
	jobdir=$_j
}
post() {
	_n=$1 _s=$2; shift 2
	: >"$d/calls"
	FAKE_FORGE_CALLS=$d/calls "$real_py" "$rv" post "$_n" "$_s" --repo "fake:$d/world" --state "$d/state" "$@" >"$d/out" 2>"$d/err"
	rc=$?
	[ "$rc" -eq 0 ] || echo "  (post exited $rc: $(head -n 1 "$d/err" | cut -c1-200))"
	q snap "$d" "$jobdir"
}
# thcase <name> <pr> <review thread statuses as JSON> <spec>...: a world with threads of PR <pr>, the job of <sha>, prior.json
thcase() {
	_name=$1 _pr=$2 _st=$3; shift 3
	newcase "$_name"
	q thr "$d/world" "$_pr" "$@"
	q rev "$d/rev.json" "threads=$_st"
	job "$_pr" "$SHA" "$d/rev.json"
	q prior "$jobdir" "$@"
}
nothread() { # nothread <name>: no thread call at all in the last post
	eq "$1: no pr threads, pr reply or pr resolve-thread call" "$(v nthreads)/$(v nreply)/$(v nresolve)" "0/0/0"
}
ADDR1='[{"id":"T1","status":"addressed"}]'
REPLY1="401|Addressed at $SHA."

# --- S16-AC-5: an addressed thread that is open: one reply naming the sha, one resolve --------------------------------------------
thcase addr-open 50 "$ADDR1" T1:401:0:-
post 50 "$SHA"
eq "S16-AC-5: addressed open thread: exit 0, posted, one review" "$rc/$(cat "$d/out")/$(v n50)" "0/posted/1"
eq "S16-AC-5: addressed open thread: one reply to its root comment naming the sha" "$(v nreply)/$(v replies)" "1/$REPLY1"
eq "S16-AC-5: addressed open thread: one resolve of the thread id" "$(v nresolve)/$(v resolves)" "1/T1"
eq "S16-AC-5: addressed open thread: the thread is resolved in the world" "$(v world)" "T1=1"
eq "S16-AC-5: addressed open thread: its id is in S/review/N/addressed" "$(v addressed)" "T1"
eq "S16-AC-5: addressed open thread: record.json holds threads replied and resolved" "$(v rec_outcome)/$(v rec_threads)" \
	'posted/{"replied": ["T1"], "resolved": ["T1"]}'
eq "S16-AC-5: addressed open thread: no reply or review line begins Frozen lines approved" "$(v nfrozen)" 0

# --- S16-AC-5: an addressed thread another author resolved: a reply only ----------------------------------------------------------
thcase addr-resolved 50 "$ADDR1" T1:401:1:acme
post 50 "$SHA"
eq "S16-AC-5: addressed thread resolved by another author: exit 0, posted" "$rc/$(cat "$d/out")" "0/posted"
eq "S16-AC-5: addressed thread resolved by another author: one reply naming the sha, no resolve call" "$(v nreply)/$(v replies)/$(v nresolve)" "1/$REPLY1/0"
eq "S16-AC-5: addressed thread resolved by another author: its id is in addressed" "$(v addressed)" "T1"
eq "S16-AC-5: addressed thread resolved by another author: record.json replied, resolved empty" "$(v rec_threads)" \
	'{"replied": ["T1"], "resolved": []}'

# --- S16-AC-5: an outstanding thread: no call, no addressed entry -----------------------------------------------------------------
thcase out-open 50 '[{"id":"T1","status":"outstanding"}]' T1:401:0:-
post 50 "$SHA"
eq "S16-AC-5: outstanding open thread: posted, no reply and no resolve call" "$rc/$(cat "$d/out")/$(v nreply)/$(v nresolve)" "0/posted/0/0"
eq "S16-AC-5: outstanding open thread: stays open, no addressed entry" "$(v world)/$(v addressed)" "T1=0/<none>"
eq "S16-AC-5: outstanding open thread: no body line about it" "$(grep -c 'still outstanding' "$d/body")" 0

# --- S16-AC-5: an outstanding thread another author resolved: a linked body line --------------------------------------------------
thcase out-resolved 50 '[{"id":"T4","status":"outstanding"},{"id":"T5","status":"outstanding"}]' T4:411:1:acme::src/b.c:77 T5:412:1:"$REV":rev:src/c.c:5
post 50 "$SHA"
eq "S16-AC-5: outstanding thread resolved by another author: posted, no reply and no resolve call" "$rc/$(cat "$d/out")/$(v nreply)/$(v nresolve)" "0/posted/0/0"
has "S16-AC-5: outstanding thread resolved by another author: a body line with path, line and url" "$d/body" \
	"- thread resolved by acme but still outstanding (src/b.c:77, https://example.test/pull/50#r411)"
eq "S16-AC-5: outstanding thread resolved by the reviewer itself: no such line, the other one only" "$(grep -c 'still outstanding' "$d/body")" 1

# --- S16-AC-5: head moved, closed, already recorded, --no-verdict: no thread call at all ------------------------------------------
thcase moved 50 "$ADDR1" T1:401:0:-
job 50 "$OLD" "$d/rev.json"
q prior "$jobdir" T1:401:0:-
post 50 "$OLD"
eq "S16-AC-5: head moved: prints head moved" "$rc/$(cat "$d/out")" "0/head moved"
nothread "S16-AC-5: head moved"
thcase closed 51 "$ADDR1" T1:401:0:-
post 51 "$SHA"
eq "S16-AC-5: closed PR: prints closed" "$rc/$(cat "$d/out")" "0/closed"
nothread "S16-AC-5: closed PR"
thcase repeat 50 "$ADDR1" T1:401:0:-
post 50 "$SHA"
post 50 "$SHA"
eq "S16-AC-5: already recorded: prints already recorded" "$rc/$(cat "$d/out")" "0/already recorded"
nothread "S16-AC-5: already recorded"
thcase noverdict 50 "$ADDR1" T1:401:0:-
rm -f "$jobdir/review.json"
post 50 "$SHA" --no-verdict
eq "S16-AC-5: --no-verdict: posted a review" "$rc/$(cat "$d/out")/$(v n50)" "0/no verdict/1"
nothread "S16-AC-5: --no-verdict"
eq "S16-AC-5: --no-verdict: the thread stays open, no addressed file" "$(v world)/$(v addressed)" "T1=0/<none>"

# --- S16-AC-5: a failing reply of one thread does not stop the next -----------------------------------------------------------------
thcase failing 50 '[{"id":"TB","status":"addressed"},{"id":"TG","status":"addressed"}]' TB:999:0:-:nolc TG:402:0:-
post 50 "$SHA"
eq "S16-AC-5: a failing reply: exit 1, one stderr line" "$rc/$(wc -l <"$d/err" | tr -d ' ')" "1/1"
eq "S16-AC-5: a failing reply: the review stays posted and recorded" "$(v n50)/$(v rec_outcome)" "1/posted"
eq "S16-AC-5: a failing reply: the next thread is replied to and resolved" "$(v resolves)/$(v world)" "TG/TB=0;TG=1"
eq "S16-AC-5: a failing reply: only the handled thread is in addressed" "$(v addressed)" "TG"
eq "S16-AC-5: a failing reply: record.json lists only the handled thread" "$(v rec_threads)" '{"replied": ["TG"], "resolved": ["TG"]}'

# --- S16-AC-5: every thread write on the GitHub backend carries the reviewer's marker token and no other ----------------------------
REVTOK=ghs_F16reviewer0marker
DEFTOK=ghs_F16default0marker
CALLERTOK=ghs_F16caller0marker
printf '#!/bin/sh\necho %s\n' "$REVTOK" >"$G/tok-rev"
printf '#!/bin/sh\necho %s\n' "$DEFTOK" >"$G/tok-def"
chmod +x "$G/tok-rev" "$G/tok-def"
printf '#!/bin/sh\nexec python3 "%s/testdata/forge/fakegh.py" "$@"\n' "$src" >"$G/bin/gh"
chmod +x "$G/bin/gh"
# (the emulator reads a thread by its node id only when it starts with PRRT_, as GitHub's do)
thcase gh 50 '[{"id":"PRRT_1","status":"addressed"}]' PRRT_1:401:0:-
: >"$d/calls"
rm -f "$d/world/calls.jsonl"
env PATH="$G/bin:$PATH" FAKE_GH_DIR="$d/world" GH_TOKEN=$CALLERTOK NOODLEBOT_FORGE_TOKEN_SCRIPT="$G/tok-def" \
	NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT="$G/tok-rev" "$real_py" "$rv" post 50 "$SHA" --repo acme/widgets --state "$d/state" >"$d/out" 2>"$d/err"
rc=$?
[ -f "$d/world/calls.jsonl" ] || : >"$d/world/calls.jsonl"
q snap "$d" "$jobdir"
eq "S16-AC-5: the GitHub backend: exit 0, posted, the thread is resolved in the world" "$rc/$(cat "$d/out")/$(v world)" "0/posted/PRRT_1=1"
# the thread writes: the reply (POST .../comments/ID/replies) and the resolve (graphql resolveReviewThread), and the token each carries
tw=$("$real_py" -I -c 'import json,sys
n, toks = 0, set()
for l in open(sys.argv[1]):
    c = json.loads(l)
    s = json.dumps(c.get("body")) + str(c.get("path"))
    if str(c.get("path")).endswith("/replies") or "resolveReviewThread" in s:
        n += 1
        toks.add(str(c["gh_token"]))
print("%d/%s" % (n, ",".join(sorted(toks))))' "$d/world/calls.jsonl")
eq "S16-AC-5: the GitHub backend: a reply and a resolve call, each with the reviewer's marker token and no other" "$tw" "2/$REVTOK"
eq "S16-AC-5: the GitHub backend: no other marker token is in a gh call" "$(grep -cF -e "$DEFTOK" -e "$CALLERTOK" "$d/world/calls.jsonl")" 0

# --- S16-AC-5 (failure paths): an addressed open thread whose resolve fails: replied, not in addressed, exit 1 ------------------------
thcase resolve-fails 50 "$ADDR1" T1:401:0:-
"$real_py" -I -c 'import json,sys
p = sys.argv[1] + "/forge.json"
f = json.load(open(p))
f["capabilities"] = ["pin", "site", "visibility"]   # resolve_threads off: pr resolve-thread is refused (CapabilityOff)
json.dump(f, open(p, "w"))' "$d/world"
post 50 "$SHA"
eq "S16-AC-5: a failing resolve: exit 1, one stderr line" "$rc/$(wc -l <"$d/err" | tr -d ' ')" "1/1"
eq "S16-AC-5: a failing resolve: the review stays posted and recorded" "$(v n50)/$(v rec_outcome)" "1/posted"
eq "S16-AC-5: a failing resolve: the thread was replied to once and stays open" "$(v nreply)/$(v replies)/$(v world)" "1/$REPLY1/T1=0"
eq "S16-AC-5: a failing resolve: its id is not in addressed" "$(v addressed)" "<none>"
eq "S16-AC-5: a failing resolve: record.json lists it as replied and not resolved" "$(v rec_threads)" '{"replied": ["T1"], "resolved": []}'

# --- S16-AC-5 (failure paths): an outstanding thread resolved by someone the forge does not name: `unknown`, still a line -------------
thcase out-unknown 50 '[{"id":"T4","status":"outstanding"}]' T4:411:1:-::src/b.c:77
post 50 "$SHA"
eq "S16-AC-5: outstanding thread resolved by nobody named: posted" "$rc/$(cat "$d/out")" "0/posted"
has "S16-AC-5: outstanding thread resolved by nobody named: the line names unknown" "$d/body" \
	"- thread resolved by unknown but still outstanding (src/b.c:77, https://example.test/pull/50#r411)"

# --- S16-AC-5 (failure paths): an addressed thread the reviewer itself resolved: a reply only, no resolve call ------------------------
thcase addr-own 50 "$ADDR1" T1:401:1:"$REV":rev
post 50 "$SHA"
eq "S16-AC-5: addressed thread resolved by the reviewer itself: exit 0, one reply naming the sha, no resolve call" \
	"$rc/$(v nreply)/$(v replies)/$(v nresolve)" "0/1/$REPLY1/0"
eq "S16-AC-5: addressed thread resolved by the reviewer itself: its id is in addressed" "$(v addressed)" "T1"

# --- S16-AC-5 (failure paths): an addressed thread of prior.json that the live `pr threads` no longer lists ----------------------------
newcase gone
q rev "$d/rev.json" "threads=$ADDR1"
job 50 "$SHA" "$d/rev.json"
q prior "$jobdir" T1:401:0:-
post 50 "$SHA"
eq "S16-AC-5: an addressed thread missing from the live list: exit 1, one stderr line" "$rc/$(wc -l <"$d/err" | tr -d ' ')" "1/1"
eq "S16-AC-5: an addressed thread missing from the live list: no reply and no resolve call" "$(v nreply)/$(v nresolve)" "0/0"
eq "S16-AC-5: an addressed thread missing from the live list: not in addressed, the review stays posted and recorded" \
	"$(v addressed)/$(v n50)/$(v rec_outcome)" "<none>/1/posted"

# --- S16-AC-5: the review is posted but reading it back fails: the addressed threads are still answered ---------------------------------
# (rb.py runs reviewer.py's main with the fake backend's `pr reviews` failing once the review is posted)
cat >"$G/rb.py" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import forge, reviewer
_open = forge.open


def _open_rb(spec=None):
    f = _open(spec)
    b = f._backend
    posted, pr_review, pr_reviews = [], b.pr_review, b.pr_reviews

    def post_review(*a, **k):
        r = pr_review(*a, **k)
        posted.append(1)
        return r

    def read_back(*a, **k):
        if posted:
            raise forge.ForgeError("fake forge: pr reviews is unavailable")
        return pr_reviews(*a, **k)
    b.pr_review, b.pr_reviews = post_review, read_back
    return f


forge.open = _open_rb
sys.exit(reviewer.main(sys.argv[2:]))
PY
thcase readback 50 "$ADDR1" T1:401:0:-
: >"$d/calls"
FAKE_FORGE_CALLS=$d/calls "$real_py" -I "$G/rb.py" "$src" post 50 "$SHA" --repo "fake:$d/world" --state "$d/state" >"$d/out" 2>"$d/err"
rc=$?
q snap "$d" "$jobdir"
eq "S16-AC-5: the read-back fails: exit 1, one stderr line naming the read-back failure" \
	"$rc/$(wc -l <"$d/err" | tr -d ' ')/$(grep -c 'reading it back failed' "$d/err")" "1/1/1"
eq "S16-AC-5: the read-back fails: the review is posted, record.json is posted with review null" "$(v n50)/$(v rec_outcome)/$(
	"$real_py" -I -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["review"]))' "$jobdir/record.json")" "1/posted/null"
eq "S16-AC-5: the read-back fails: the addressed thread is replied to once and resolved" "$(v nreply)/$(v replies)/$(v resolves)/$(v world)" "1/$REPLY1/T1/T1=1"
eq "S16-AC-5: the read-back fails: its id is in addressed" "$(v addressed)" "T1"
eq "S16-AC-5: the read-back fails: record.json holds threads replied and resolved" "$(v rec_threads)" '{"replied": ["T1"], "resolved": ["T1"]}'

[ "$fails" -eq 0 ] || { echo "reviewer-threads: $fails check(s) failed"; exit 1; }
echo "reviewer-threads: all checks passed"
