#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py), slice H: `prepare` writes prior.json and builds ci.json from `ci jobs`.
#   sh scheduler/reviewer-prior.test.sh   (make test)
#
#   S16-AC-2  `prepare N` writes <job>/context/prior.json: every thread the reviewer started (its first comment, the first id of
#             the thread's comments, was written by the reviewer's login) that `post` has not marked addressed (the thread ids
#             listed in review/<N>/addressed, one per line; the file may be absent), resolved or not, as a JSON list (indent 2)
#             of {id, comment, path, line, url, body, resolved, resolved_by} in the order `pr threads` gives them; a thread
#             another author resolved is there with resolved true and resolved_by that author; a thread whose root comment is not
#             among the line comments is skipped; `[]` when there is none. ci.json is built from `ci jobs`: no job log is read,
#             so a skipped job whose log is gone does not fail prepare.
# The fake forge's world (testdata/forge/world.py: threads.json with resolved_by, line_comments.json, forge.json logs_gone), a real
# git origin (main, feat/p10 one commit ahead), an empty clone <root>/repos/proj and the state folder <root>/state/proj. Four
# prepare runs: PR 10 (threads) twice (without and with an addressed file), PR 13 (no thread) twice (the second with a gone log). All scratch is under $tmp/S16;
# HOME is scratch and the real token script is never run.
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

# ---- the git world: C1 on main; feat/p10 = C1 + C3
g() { git -C "$w" "$@"; }
git init -q "$w" && g checkout -q -b main || { echo "FAIL: the git world was not made"; exit 1; }
printf 'one\nthree\nfour\n' >"$w/a.txt"
mkdir "$w/d" && printf 'x\n' >"$w/d/c.txt"
g add . && g commit -q -m 'base one'
g checkout -q -b feat/p10
printf 'one\ntwo\nthree\nfour\n' >"$w/a.txt"
g commit -q -a -m 'change a'
C3=$(g rev-parse HEAD)
git init -q --bare "$bare"
g push -q "$bare" main feat/p10 2>/dev/null
[ -n "$C3" ] && [ "$(git -C "$bare" rev-parse feat/p10)" = "$C3" ] || { echo "FAIL: the git world was not made"; exit 1; }

# ---- the forge's files: PRs 10 and 13 at C3 (13 has no thread), one failing run with a failing, a passing and a skipped job (whose log is gone in the last run); PR 10's threads: 1 the reviewer's open one (a reply by bob), 2 the reviewer's, resolved by acme, 3 started by eve
# (the reviewer replied), 4 the reviewer's, resolved by itself (the addressed file lists it in the second run), 5 the reviewer's
# with a root comment that is not among the line comments
"$real_py" -I - "$G/world" "$C3" <<'PY'
import json, os, sys
world, c3 = sys.argv[1:3]
BOT = "n00dl3b0t-reviewer[bot]"
def u(login, owner=False):
    return {"login": login, "is_bot": False, "is_owner": owner}
OWNER = u("acme", True)
def pr(n):
    return {"number": n, "title": "PR %d" % n, "body": "body", "state": "open", "head": "feat/p10", "head_sha": c3, "base": "main",
            "author": OWNER, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None, "closed_at": None,
            "draft": False, "fork": False}
def dump(name, value):
    with open(os.path.join(world, name + ".json"), "w") as f:
        json.dump(value, f)
fj = os.path.join(world, "forge.json")
fx = json.load(open(fj))
fx["capabilities"] = ["pin", "resolve_threads", "site", "visibility", "ci_logs"]
with open(fj, "w") as f:
    json.dump(fx, f)
dump("prs", [pr(10), pr(13)])
dump("ci_runs", [{"workflow": "ci.yml", "branch": "feat/p10", "event": "pull_request", "id": 8201, "status": "completed",
                  "conclusion": "failure", "head_sha": c3, "created_at": "2026-05-03T11:00:01Z"}])
def job(i, name, concl):
    return {"id": i, "name": name, "conclusion": concl, "log": "LOGMARKER-%d the whole log text\n" % i}
dump("ci_jobs", {"8201": [job(8201, "build", "failure"), job(8202, "lint", "success"), job(8203, "optional", "skipped")]})
def lc(i, login, body, path, line, reply=None, t="12:00:00"):
    return {"id": i, "body": body, "author": u(login), "path": path, "line": line, "in_reply_to": reply,
            "created_at": "2026-05-03T%sZ" % t, "outdated": False}
dump("line_comments", {"10": [
    lc(901, BOT, "PRIOR-ONE the reviewer's open note", "a.txt", 2),
    lc(902, "bob", "a reply by bob", "a.txt", 2, 901, "12:01:00"),
    lc(903, BOT, "PRIOR-TWO the reviewer's note resolved by the owner", "d/c.txt", 1, None, "12:02:00"),
    lc(904, "eve", "OTHER-THREE eve's own thread", "a.txt", 3, None, "12:03:00"),
    lc(906, BOT, "the reviewer replies to eve", "a.txt", 3, 904, "12:04:00"),
    lc(905, BOT, "PRIOR-FOUR the reviewer's note resolved by itself", "a.txt", 4, None, "12:05:00")]})
dump("threads", {"10": [
    {"id": "PRRT_one", "resolved": False, "comments": [901, 902]},
    {"id": "PRRT_two", "resolved": True, "resolved_by": "acme", "comments": [903]},
    {"id": "PRRT_three", "resolved": False, "comments": [904, 906]},
    {"id": "PRRT_four", "resolved": True, "resolved_by": BOT, "comments": [905]},
    {"id": "PRRT_five", "resolved": False, "comments": [999]}]})
PY

mkroot() { # mkroot <dir>: <dir>/state/proj and an empty clone <dir>/repos/proj
	mkdir -p "$1/state/proj" "$1/repos" && git init -q "$1/repos/proj"
}
prep() { # prep <N> <state> [VAR=value...]: run prepare from a folder outside the repositories; $rc, $G/p.out, $G/p.err
	_n=$1 _s=$2; shift 2
	(cd "$G" && env "$@" "$real_py" "$rv" prepare "$_n" --repo "$repo" --state "$_s" --settle 0 >"$G/p.out" 2>"$G/p.err")
	rc=$?
}
# prior_check <prior.json> <wanted ids, comma separated> <resolved by of PRRT_two>: prints ok or what is wrong
prior_check() {
	"$real_py" -I - "$1" "$2" <<'PY'
import json, sys
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except OSError as e:
    print("unreadable: %s" % e); sys.exit(0)
try:
    d = json.loads(text)
except ValueError as e:
    print("does not parse: %s" % e); sys.exit(0)
want = sys.argv[2].split(",") if sys.argv[2] else []
if not isinstance(d, list):
    print("not a list: %r" % (d,)); sys.exit(0)
why = []
if text != json.dumps(d, indent=2) + "\n":
    why.append("not indent 2 with a final newline")
ids = [t.get("id") if isinstance(t, dict) else None for t in d]
if ids != want:
    why.append("ids %r, wanted %r" % (ids, want))
EXP = {"PRRT_one": (901, "a.txt", 2, "PRIOR-ONE the reviewer's open note", False, None),
       "PRRT_two": (903, "d/c.txt", 1, "PRIOR-TWO the reviewer's note resolved by the owner", True, "acme"),
       "PRRT_four": (905, "a.txt", 4, "PRIOR-FOUR the reviewer's note resolved by itself", True, "n00dl3b0t-reviewer[bot]")}
for t in d:
    if not isinstance(t, dict) or t.get("id") not in EXP:
        continue
    if set(t) != {"id", "comment", "path", "line", "url", "body", "resolved", "resolved_by"}:
        why.append("%s keys %r" % (t["id"], sorted(t))); continue
    c, path, line, body, resolved, by = EXP[t["id"]]
    got = (t["comment"], t["path"], t["line"], t["body"], t["resolved"], t["resolved_by"])
    if got != (c, path, line, body, resolved, by) or type(t["comment"]) is not int or type(t["resolved"]) is not bool:
        why.append("%s is %r" % (t["id"], got))
    if not isinstance(t["url"], str) or not t["url"].endswith("#r%d" % c):
        why.append("%s url %r" % (t["id"], t["url"]))
print("; ".join(why) or "ok")
PY
}

# ---- PR 10, no addressed file: every thread the reviewer started, and ci.json with the gone log
R1=$G/r1
mkroot "$R1"
S1=$R1/state/proj
: >"$G/calls1"
prep 10 "$S1" "FAKE_FORGE_CALLS=$G/calls1"
job=$(sed -n 1p "$G/p.out"); job=${job%/}
job=${job:-$G/no-job-made}
ctx=$job/context
[ "$rc" -eq 0 ] && pass "S16-AC-2: prepare of PR 10 exits 0" \
	|| fail "S16-AC-2: prepare of PR 10 exits 0 (rc=$rc: $(head -n 1 "$G/p.err"))"
out=$(prior_check "$ctx/prior.json" "PRRT_one,PRRT_two,PRRT_four")
[ "$out" = ok ] && pass "S16-AC-2: prior.json holds the reviewer's threads in the forge's order, resolved or not, with id, comment, path, line, url, body, resolved and resolved_by" \
	|| fail "S16-AC-2: prior.json holds the reviewer's threads in the forge's order, resolved or not, with id, comment, path, line, url, body, resolved and resolved_by ($out)"
"$real_py" -I - "$ctx/prior.json" <<'PY' >"$G/o.txt" 2>&1
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    t = [x for x in d if x.get("id") == "PRRT_two"]
    print("ok" if len(t) == 1 and t[0].get("resolved") is True and t[0].get("resolved_by") == "acme" else "PRRT_two is %r" % (t,))
except (OSError, ValueError, AttributeError) as e:
    print("unreadable: %s" % e)
PY
[ "$(cat "$G/o.txt")" = ok ] && pass "S16-AC-2: a thread of the reviewer's that another author (acme) resolved is in prior.json with resolved true and resolved_by acme" \
	|| fail "S16-AC-2: a thread of the reviewer's that another author (acme) resolved is in prior.json with resolved true and resolved_by acme ($(cat "$G/o.txt"))"
if grep -q -e OTHER-THREE -e PRRT_three -e PRRT_five "$ctx/prior.json" 2>/dev/null; then
	fail "S16-AC-2: prior.json holds no thread another author started (even one the reviewer replied to) and none whose root comment is unknown"
elif [ -f "$ctx/prior.json" ]; then
	pass "S16-AC-2: prior.json holds no thread another author started (even one the reviewer replied to) and none whose root comment is unknown"
else fail "S16-AC-2: prior.json holds no thread another author started (even one the reviewer replied to) and none whose root comment is unknown (no prior.json)"; fi
if grep -q '"op": "ci_jobs"' "$G/calls1" && ! grep -q '"op": "ci_logs"' "$G/calls1"; then
	pass "S16-AC-2: prepare builds ci.json from ci jobs: it asked for the run's jobs and read no job log"
else fail "S16-AC-2: prepare builds ci.json from ci jobs: it asked for the run's jobs and read no job log (ci_jobs calls $(grep -c '"op": "ci_jobs"' "$G/calls1"), ci_logs calls $(grep -c '"op": "ci_logs"' "$G/calls1"))"; fi

# ---- PR 10 again in a second root, the addressed file lists PRRT_one and PRRT_four (and an id of no thread)
R2=$G/r2
mkroot "$R2"
S2=$R2/state/proj
mkdir -p "$S2/review/10"
printf 'PRRT_one\nPRRT_four\nPRRT_nosuch\n' >"$S2/review/10/addressed"
prep 10 "$S2"
job2=$(sed -n 1p "$G/p.out"); job2=${job2%/}
job2=${job2:-$G/no-job-made}
if [ "$rc" -eq 0 ]; then
	out=$(prior_check "$job2/context/prior.json" "PRRT_two")
	[ "$out" = ok ] && pass "S16-AC-2: a thread id listed in review/<N>/addressed is not in prior.json (the others stay)" \
		|| fail "S16-AC-2: a thread id listed in review/<N>/addressed is not in prior.json (the others stay) ($out)"
else fail "S16-AC-2: a thread id listed in review/<N>/addressed is not in prior.json (the others stay) (prepare failed: rc=$rc: $(head -n 1 "$G/p.err"))"; fi

# ---- PR 13: no thread -> prior.json is []
R3=$G/r3
mkroot "$R3"
S3=$R3/state/proj
prep 13 "$S3"
job3=$(sed -n 1p "$G/p.out"); job3=${job3%/}
job3=${job3:-$G/no-job-made}
if [ "$rc" -eq 0 ]; then
	out=$(prior_check "$job3/context/prior.json" "")
	[ "$out" = ok ] && [ "$(tr -d ' \n' <"$job3/context/prior.json")" = "[]" ] && pass "S16-AC-2: a PR without a thread gets a prior.json that is the empty list" \
		|| fail "S16-AC-2: a PR without a thread gets a prior.json that is the empty list ($out)"
else fail "S16-AC-2: a PR without a thread gets a prior.json that is the empty list (prepare failed: rc=$rc: $(head -n 1 "$G/p.err"))"; fi

# ---- PR 13 with the skipped job's log gone: ci.json is built from `ci jobs`, no log is read, prepare does not fail
"$real_py" -I - "$G/world/forge.json" <<'PY'
import json, sys
fx = json.load(open(sys.argv[1]))
fx["logs_gone"] = [8203]
json.dump(fx, open(sys.argv[1], "w"))
PY
R4=$G/r4
mkroot "$R4"
S4=$R4/state/proj
prep 13 "$S4"
job4=$(sed -n 1p "$G/p.out"); job4=${job4%/}
job4=${job4:-$G/no-job-made}
ctx=$job4/context
[ "$rc" -eq 0 ] && pass "S16-AC-2: prepare exits 0 when a skipped job's log is gone" \
	|| fail "S16-AC-2: prepare exits 0 when a skipped job's log is gone (rc=$rc: $(head -n 1 "$G/p.err"))"
# ci.json from `ci jobs`
"$real_py" -I - "$ctx/ci.json" <<'PY' >"$G/o.txt" 2>&1
import json, sys
try:
    text = open(sys.argv[1], encoding="utf-8").read()
    d = json.loads(text)
except (OSError, ValueError) as e:
    print("unreadable: %s" % e); sys.exit(0)
runs = d.get("runs") or []
jobs = [(j.get("id"), j.get("name"), j.get("conclusion")) for r in runs for j in r.get("jobs") or []]
why = []
if jobs != [(8201, "build", "failure"), (8202, "lint", "success"), (8203, "optional", "skipped")]:
    why.append("jobs %r" % (jobs,))
if "LOGMARKER" in text:
    why.append("holds log text")
if [(f.get("run"), f.get("job")) for f in d.get("failing") or []] != [(8201, 8201)]:
    why.append("failing %r" % (d.get("failing"),))
print("; ".join(why) or "ok")
PY
[ "$(cat "$G/o.txt")" = ok ] && pass "S16-AC-2: ci.json lists all three jobs of the run, the skipped one whose log is gone too, and failing names the failed job only" \
	|| fail "S16-AC-2: ci.json lists all three jobs of the run, the skipped one whose log is gone too, and failing names the failed job only ($(cat "$G/o.txt"))"

[ "$fails" -eq 0 ] || exit 1
echo "reviewer-prior.test.sh: all passed"
