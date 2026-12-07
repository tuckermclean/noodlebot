#!/usr/bin/env python3
"""The cases of scheduler/forge-g12.test.sh. Slice 1: G12-AC-1, the reviewer's operations.

  g12.py <workdir> <git>    run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

<workdir> holds what forge-g12.test.sh made: bin/gh (the emulator, recording each call in <state>/calls.jsonl) and checkout/
(a repository with the branches main (commit one), feat/x (two) and patch-1 (three)). The GitHub backend runs over the
emulator (state <workdir>/gh-state, repository acme/widgets), the fake forge over <workdir>/fake-state (its calls are recorded
by fake.py in <workdir>/fake-calls.jsonl, $FAKE_FORGE_CALLS). Each backend is driven through the Python interface and through
the CLI. A fetch reads a local bare repository (the GitHub clone URL is redirected to it with url.<bare>.insteadOf).
Environment: GH_TOKEN and NOODLEBOT_FORGE* are unset by the caller; HOME is a scratch folder.

THE SHAPES THIS FILE ASSUMES OF THE FAKE WORLD (testdata/forge/world.py, the state folder; the fake forge and the gh emulator
both serve them; fixtures are copied from fixture/ and edited by setup() below):
  prs.json          a PR may hold "draft": bool and "fork": bool (absent = false). `pr view`/`pr list` give both as bools;
                    the emulator serves them as GitHub does (REST `draft`, head.repo.full_name != base.repo.full_name;
                    `gh pr list --json` isDraft, isCrossRepository).
  diff.json         {"<pr number>": {"<path>": [line, ...]}}: the lines (RIGHT side, new file numbering) each PR's diff
                    shows. A review comment (side RIGHT) on a path or line not listed makes the WHOLE review be refused: the
                    fake forge raises ForgeError and the emulator answers 422 (as GitHub does), and nothing is written. A PR with
                    no entry has no diff lines.
  reviews.json      a review may hold "commit": the sha it was posted at. `pr reviews` gives it as `commit` (null when absent).
                    A new review's state is APPROVED, CHANGES_REQUESTED or COMMENTED (for the events APPROVE,
                    REQUEST_CHANGES, COMMENT); its inline comments are added to line_comments.json (author: the bot) and
                    show in `pr line-comments`. A dismissed review's state is DISMISSED.
  repo.git/         the fake forge's bare repository, made by the cases; `pr head-ref` gives a ref it has.
The operations' shapes: forge.pr_review(number=, commit=, event=, body=, comments=[{"path","line","side","body"}]) returns
{"id", "state", "head", "url"} (CLI: --number --commit --event --body-file [--comments-file]); forge.pr_dismiss_review(number=,
review=, message=) returns a dict (CLI --message); forge.pr_head_ref(number=) returns the ref as a string (the CLI prints it as
a JSON string; a dict {"ref": <string>} is also taken). The cases for slice 2 (the reviewer profile) are appended above main().
"""
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCHED = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.abspath(sys.argv[1])
REAL_GIT = sys.argv[2]
sys.path.insert(0, SCHED)
sys.path.insert(0, HERE)

GH_URL = "https://github.com/acme/widgets"
GH_STATE = os.path.join(WORK, "gh-state")
FK_STATE = os.path.join(WORK, "fake-state")
FK_CALLS = os.path.join(WORK, "fake-calls.jsonl")
CHECKOUT = os.path.join(WORK, "checkout")
BARE = {"github": os.path.join(WORK, "bare-gh.git"), "fake": os.path.join(FK_STATE, "repo.git")}
STATE = {"github": GH_STATE, "fake": FK_STATE}
SPEC = {"github": "acme/widgets", "fake": "fake:" + FK_STATE}
BACKENDS = ("github", "fake")
MODES = ("py", "cli")

os.environ["FAKE_GH_DIR"] = GH_STATE
os.environ["FAKE_FORGE_CALLS"] = FK_CALLS
os.environ["PATH"] = os.path.join(WORK, "bin") + ":" + os.environ["PATH"]
os.environ.update(GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0="url.%s.insteadOf" % BARE["github"], GIT_CONFIG_VALUE_0=GH_URL,
                  GIT_ALLOW_PROTOCOL="file", GIT_CEILING_DIRECTORIES=os.path.dirname(WORK))

import forge  # noqa: E402

BV = getattr(forge, "BadValue", None)
fails = 0
SECTIONS = []


def report(ok, name, detail=""):
    global fails
    if ok:
        print("PASS: " + name)
    else:
        fails += 1
        print("FAIL: %s%s" % (name, (": " + detail) if detail else ""))
    sys.stdout.flush()


def section(fn):
    try:
        fn()
    except BaseException as e:  # noqa: BLE001 (a crash of a section is a FAIL line, never a crash of the harness)
        report(False, "%s: the cases ran to their end" % fn.__name__, "%s: %s" % (type(e).__name__, e))


def git(*a, cwd=None):
    r = subprocess.run([REAL_GIT] + list(a), capture_output=True, text=True, cwd=cwd or CHECKOUT)
    return r.stdout.strip() if r.returncode == 0 else ""


SHA1, SHA2, SHA3 = (git("rev-parse", b) for b in ("main", "feat/x", "patch-1"))


def put(b, name, value):
    with open(os.path.join(STATE[b], name + ".json"), "w") as f:
        json.dump(value, f)


def get(b, name, empty=None):
    p = os.path.join(STATE[b], name + ".json")
    return json.load(open(p)) if os.path.exists(p) else empty


DIFF = {"5": {"scheduler/forge.py": [10, 11, 12, 13, 14]},
        "6": {"scheduler/forge.py": [10, 11, 12, 13, 14], "scheduler/loop.sh": [40, 41]},
        "8": {"README.md": [1, 2, 3]}}
GOOD = [{"path": "scheduler/forge.py", "line": 11, "side": "RIGHT", "body": "g12 inline one"},
        {"path": "scheduler/loop.sh", "line": 40, "side": "RIGHT", "body": "g12 inline two"}]
OUT_LINE = {"path": "scheduler/forge.py", "line": 99, "side": "RIGHT", "body": "g12-outside-line-body"}
OUT_PATH = {"path": "docs/elsewhere.md", "line": 3, "side": "RIGHT", "body": "g12-outside-path-body"}


def setup(b):
    """A fresh state for backend b: the fixture; PR 5 (open, not draft), PR 6 (open, draft, head feat/two at SHA2), PR 8 (open,
    a fork's, head patch-1 at SHA3), PRs 4 and 7 without draft and fork keys; the diff of PRs 5, 6 and 8."""
    shutil.rmtree(STATE[b], ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "fixture"), STATE[b])
    for p in (FK_CALLS,):
        if os.path.exists(p):
            os.remove(p)
    prs = get(b, "prs")
    for p in prs:
        if p["number"] == 5:
            p.update(draft=False, fork=False)
        if p["number"] == 6:
            p.update(draft=True, fork=False, head_sha=SHA2)
    prs.append({"number": 8, "title": "Fork patch", "body": "From a fork.", "state": "open", "head": "patch-1", "head_sha": SHA3,
                "base": "main", "author": {"login": "eve", "is_bot": False, "is_owner": False}, "mergeable": "MERGEABLE",
                "created_at": "2026-05-03T10:00:00Z", "merged_at": None, "closed_at": None, "draft": False, "fork": True})
    put(b, "prs", prs)
    put(b, "diff", DIFF)


def prepare_bare(b):
    """The bare repository the PR heads are fetched from: refs/pull/<N>/head for PRs 6 and 8 and the branch feat/two."""
    shutil.rmtree(BARE[b], ignore_errors=True)
    git("init", "-q", "--bare", BARE[b])
    for ref, sha in (("refs/pull/6/head", SHA2), ("refs/heads/feat/two", SHA2), ("refs/pull/8/head", SHA3), ("refs/heads/main", SHA1)):
        git("push", "-q", BARE[b], "%s:%s" % (sha, ref))


def calls(b):
    p = os.path.join(GH_STATE, "calls.jsonl") if b == "github" else FK_CALLS
    return [json.loads(l) for l in open(p) if l.strip()] if os.path.exists(p) else []


def writes(res):
    """The calls of the GitHub backend that change the forge (the fake forge's recorded calls have no method)."""
    return [c for c in res.calls if c.get("method") in ("POST", "PUT", "PATCH", "DELETE")]


class Res:
    """rc: 0 done, 1 a failed call, 2 a rejected value (BadValue / exit 2), -1 never ran. value: the result (JSON)."""

    def __init__(self, rc, b, value=None, exc="", msg="", out="", err=""):
        self.rc, self.value, self.exc, self.msg, self.out, self.err = rc, value, exc, msg, out, err
        self.calls = calls(b)

    def brief(self):
        return "rc=%s %s %r stdout=%r calls=%d" % (self.rc, self.exc, (self.msg or self.err)[:100], self.out[:40], len(self.calls))

    @property
    def text(self):
        return self.msg if self.exc else self.err


def method_of(op):
    return op.replace(" ", "_").replace("-", "_")


def call_py(b, op, kw):
    try:
        v = getattr(forge.open(SPEC[b]), method_of(op))(**kw)
        return Res(0, b, value=json.loads(json.dumps(v, default=str)))
    except BaseException as e:  # noqa: BLE001 (a missing method is a failed case, never a crash of the harness)
        return Res(2 if (BV is not None and isinstance(e, BV)) else 1, b, exc=type(e).__name__, msg=str(e))


def cli_args(kw):
    a = []
    for k, v in kw.items():
        if k == "comments":
            p = os.path.join(WORK, "comments.json")
            json.dump(v, open(p, "w"))
            a += ["--comments-file", p]
        elif k == "body":
            p = os.path.join(WORK, "body.txt")
            open(p, "w").write(v)
            a += ["--body-file", p]
        else:
            for x in (v if isinstance(v, list) else [v]):
                a += ["--" + k.replace("_", "-"), str(x)]
    return a


def call_cli(b, op, kw):
    args = cli_args(kw)
    r = subprocess.run([sys.executable, "-I", os.path.join(SCHED, "forge.py"), "--repo", SPEC[b]] + op.split(" ", 1) + args,
                       capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
    try:
        v = json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        v = None
    return Res(r.returncode, b, value=v, out=r.stdout, err=r.stderr)


def call(b, mode, op, kw):
    return (call_py if mode == "py" else call_cli)(b, op, kw)


def read(b, mode, op, kw):
    """A read-back through the same interface; None when it fails."""
    res = call(b, mode, op, kw)
    return res.value if res.rc == 0 else None


def ok_result(res, mode):
    why = []
    if res.rc != 0:
        why.append("failed: %s" % res.brief())
    if mode == "cli" and res.rc == 0 and not res.out.strip():
        why.append("no JSON on stdout")
    return why


def failed_call(res, mode, mention):
    """A failed call (exit 1, never BadValue / exit 2): nothing on stdout, a message that names one of `mention`."""
    why = []
    if res.rc != 1 or res.exc == "AttributeError" or "usage:" in res.text:
        why.append("not a failed call of an operation that exists: %s" % res.brief())
        return why
    if mode == "cli" and res.out.strip():
        why.append("stdout not empty: %r" % res.out[:60])
    if not any(m in res.text for m in mention):
        why.append("the message names none of %s: %r" % (mention, res.text[:140]))
    return why


def bad_value(res, mode, opt):
    """A rejected value: BadValue / exit 2 naming the option, nothing on stdout, no call at all."""
    why = []
    if res.rc != 2:
        why.append("not rejected as a bad value: %s" % res.brief())
        return why
    if opt.replace("_", "-") not in res.text and opt not in res.text:
        why.append("message does not name %s: %r" % (opt, res.text[:100]))
    if mode == "cli" and res.out.strip():
        why.append("stdout not empty")
    if res.calls:
        why.append("a call was made (%d)" % len(res.calls))
    return why


def ids(lst):
    return sorted(r["id"] for r in (lst or []))


def rec_ref(v):
    return v.get("ref") if isinstance(v, dict) else v


# ---- G12-AC-1: pr review, read back by pr reviews / pr line-comments ------------------------------------------------------
STATE_OF = {"APPROVE": "APPROVED", "REQUEST_CHANGES": "CHANGES_REQUESTED", "COMMENT": "COMMENTED"}


def review_case(b, mode, event, commit, comments, label):
    ac = "G12-AC-1"
    setup(b)
    rv0 = read(b, mode, "pr reviews", {"number": 6})
    lc0 = read(b, mode, "pr line-comments", {"number": 6})
    kw = {"number": 6, "commit": commit, "event": event, "body": "g12 body for %s" % event}
    if comments is not None:
        kw["comments"] = comments
    setup(b)  # the same fresh state, so the recorded calls are the review's alone
    res = call(b, mode, "pr review", kw)
    why = ok_result(res, mode)
    v = res.value
    new_id = None
    if res.rc == 0:
        if not isinstance(v, dict) or not all(k in v for k in ("id", "state", "head", "url")):
            why.append("the result is not {id, state, head, url}: %r" % (v,))
        else:
            new_id = v["id"]
            if v["head"] != commit:
                why.append("head %r, want %r" % (v["head"], commit))
            if v["state"] != STATE_OF[event]:
                why.append("state %r, want %s" % (v["state"], STATE_OF[event]))
            if not isinstance(v["url"], str) or not v["url"]:
                why.append("no url")
    rv = read(b, mode, "pr reviews", {"number": 6})
    lc = read(b, mode, "pr line-comments", {"number": 6})
    new = [r for r in (rv or []) if r["id"] not in ids(rv0)]
    if res.rc == 0 and (rv is None or len(new) != 1):
        why.append("pr reviews holds %d new reviews, want 1" % len(new))
    elif res.rc == 0:
        r = new[0]
        if r.get("commit") != commit:
            why.append("pr reviews: commit %r, want %r" % (r.get("commit"), commit))
        if r.get("state") != STATE_OF[event]:
            why.append("pr reviews: state %r, want %s" % (r.get("state"), STATE_OF[event]))
        if new_id is not None and r["id"] != new_id:
            why.append("pr reviews: id %r is not the returned %r" % (r["id"], new_id))
        if r.get("body") != "g12 body for %s" % event:
            why.append("pr reviews: body %r" % (r.get("body"),))
    newlc = [c for c in (lc or []) if c["id"] not in ids(lc0)]
    want = sorted((c["path"], c["line"], c["body"]) for c in (comments or []))
    if res.rc == 0 and sorted((c["path"], c["line"], c["body"]) for c in newlc) != want:
        why.append("pr line-comments: new %s, want %s" % (sorted((c["path"], c["line"], c["body"]) for c in newlc), want))
    if b == "github" and res.rc == 0:
        posts = [c for c in res.calls if c.get("method") == "POST" and (c.get("path") or "").endswith("/pulls/6/reviews")]
        if len(posts) != 1 or len(writes(res)) != 1:
            why.append("%d POST pulls/6/reviews and %d writes in all, want one call" % (len(posts), len(writes(res))))
        else:
            body = posts[0].get("body") or {}
            if body.get("commit_id") != commit or body.get("event") != event or len(body.get("comments") or []) != len(comments or []):
                why.append("the call's body: commit_id %r event %r comments %d" % (body.get("commit_id"), body.get("event"), len(body.get("comments") or [])))
    report(not why, "%s: %s pr review %s at %s %s, %s: one review at the given head, read back" % (
        ac, mode, event, "the PR's head" if commit == SHA2 else "an older head", label, b), "; ".join(why))


def ac1_review():
    for b in BACKENDS:
        for mode in MODES:
            review_case(b, mode, "REQUEST_CHANGES", SHA2, GOOD, "with two inline comments")
            review_case(b, mode, "APPROVE", SHA2, None, "without inline comments")
            review_case(b, mode, "COMMENT", SHA2, [GOOD[0]], "with one inline comment")
            review_case(b, mode, "REQUEST_CHANGES", SHA1, [GOOD[0]], "with one inline comment")


def ac1_outside():
    ac = "G12-AC-1"
    for b in BACKENDS:
        for mode in MODES:
            for label, bad in (("a line outside the diff", OUT_LINE), ("a path outside the diff", OUT_PATH)):
                setup(b)
                rv0 = read(b, mode, "pr reviews", {"number": 6})
                lc0 = read(b, mode, "pr line-comments", {"number": 6})
                setup(b)
                res = call(b, mode, "pr review", {"number": 6, "commit": SHA2, "event": "COMMENT", "body": "g12 half",
                                                 "comments": [GOOD[0], bad, GOOD[1]]})
                why = failed_call(res, mode, [bad["body"], bad["path"]])
                if res.rc == 0:
                    why.append("the call succeeded: %r" % (res.value,))
                if res.exc and BV is not None and res.exc == BV.__name__:
                    why.append("a BadValue, not a failed call")
                rv = read(b, mode, "pr reviews", {"number": 6})
                lc = read(b, mode, "pr line-comments", {"number": 6})
                if rv is None or ids(rv) != ids(rv0):
                    why.append("reviews after: %s, before %s (a review is left)" % (ids(rv), ids(rv0)))
                if lc is None or ids(lc) != ids(lc0):
                    why.append("line comments after: %s, before %s (half posted)" % (ids(lc), ids(lc0)))
                report(not why, "%s: %s pr review with %s fails the call naming the comment and leaves no review, %s" % (ac, mode, label, b), "; ".join(why))


# ---- G12-AC-1: pr dismiss-review ------------------------------------------------------------------------------------------
def ac1_dismiss():
    ac = "G12-AC-1"
    for b in BACKENDS:
        for mode in MODES:
            setup(b)
            before = read(b, mode, "pr reviews", {"number": 5})
            setup(b)
            res = call(b, mode, "pr dismiss-review", {"number": 5, "review": 301, "message": "g12 stale"})
            why = ok_result(res, mode)
            after = read(b, mode, "pr reviews", {"number": 5}) or []
            st = {r["id"]: r["state"] for r in after}
            if st.get(301) != "DISMISSED":
                why.append("review 301 is %r, want DISMISSED" % st.get(301))
            if st.get(302) != "APPROVED":
                why.append("review 302 is %r, want APPROVED (untouched)" % st.get(302))
            if ids(after) != ids(before):
                why.append("the reviews changed: %s -> %s" % (ids(before), ids(after)))
            if b == "github" and res.rc == 0:
                w = writes(res)
                if len(w) != 1 or not (w[0].get("path") or "").endswith("/pulls/5/reviews/301/dismissals") \
                        or (w[0].get("body") or {}).get("message") != "g12 stale":
                    why.append("the GitHub call: %s" % [(c.get("method"), c.get("path"), c.get("body")) for c in w])
            report(not why, "%s: %s pr dismiss-review dismisses that review and no other, %s" % (ac, mode, b), "; ".join(why))
            setup(b)
            before = read(b, mode, "pr reviews", {"number": 5})
            setup(b)
            res = call(b, mode, "pr dismiss-review", {"number": 5, "review": 999, "message": "g12 none"})
            why = failed_call(res, mode, ["999", "review"])
            after = read(b, mode, "pr reviews", {"number": 5})
            if after != before:
                why.append("the reviews changed")
            report(not why, "%s: %s pr dismiss-review of a review that does not exist fails the call, %s" % (ac, mode, b), "; ".join(why))


# ---- G12-AC-1: draft and fork on pr view and pr list ----------------------------------------------------------------------
WANT_FLAGS = {4: (False, False), 5: (False, False), 6: (True, False), 7: (False, False), 8: (False, True)}


def ac1_flags():
    ac = "G12-AC-1"
    for b in BACKENDS:
        for mode in MODES:
            setup(b)
            why = []
            for n, (d, f) in WANT_FLAGS.items():
                res = call(b, mode, "pr view", {"number": n})
                v = res.value if res.rc == 0 else {}
                if res.rc != 0 or v.get("draft") is not d or v.get("fork") is not f:
                    why.append("view #%d: draft %r fork %r, want %s %s (%s)" % (n, (v or {}).get("draft"), (v or {}).get("fork"), d, f,
                                                                               res.brief() if res.rc else "ok"))
            report(not why, "%s: %s pr view gives draft and fork as booleans, %s" % (ac, mode, b), "; ".join(why[:3]))
            for label, kw in (("all keys", {"state": "all"}), ("fields number,draft,fork", {"state": "all", "fields": ["number", "draft", "fork"]})):
                setup(b)
                res = call(b, mode, "pr list", kw)
                why = ok_result(res, mode)
                rows = {r.get("number"): r for r in (res.value or [])} if res.rc == 0 and isinstance(res.value, list) else {}
                for n, (d, f) in WANT_FLAGS.items():
                    r = rows.get(n)
                    if r is None or r.get("draft") is not d or r.get("fork") is not f:
                        why.append("#%d: draft %r fork %r, want %s %s" % (n, (r or {}).get("draft", "missing"), (r or {}).get("fork", "missing"), d, f))
                report(not why, "%s: %s pr list (%s) gives draft and fork as booleans, %s" % (ac, mode, label, b), "; ".join(why[:3]))


# ---- G12-AC-1: pr head-ref ------------------------------------------------------------------------------------------------
def fetch(b, ref):
    """git fetch <the clone URL> <ref> in a new empty repository; the fetched commit, else the error."""
    d = os.path.join(WORK, "fetch-" + b)
    shutil.rmtree(d, ignore_errors=True)
    git("init", "-q", d, cwd=WORK)
    try:
        url = forge.open(SPEC[b]).repo_clone_url()
    except BaseException as e:  # noqa: BLE001
        return None, "repo clone-url: %s" % e
    r = subprocess.run([REAL_GIT, "-C", d, "fetch", "-q", url, ref], capture_output=True, text=True)
    if r.returncode:
        return None, "git fetch %s %s: %s" % (url, ref, r.stderr.strip()[:120])
    return git("rev-parse", "FETCH_HEAD", cwd=d), ""


def ac1_headref():
    ac = "G12-AC-1"
    for b in BACKENDS:
        for mode in MODES:
            for n, sha, what in ((6, SHA2, "a PR"), (8, SHA3, "a fork's PR")):
                setup(b)
                prepare_bare(b)
                res = call(b, mode, "pr head-ref", {"number": n})
                why = ok_result(res, mode)
                ref = rec_ref(res.value) if res.rc == 0 else None
                if res.rc == 0 and (not isinstance(ref, str) or not ref):
                    why.append("not a ref string: %r" % (res.value,))
                elif res.rc == 0:
                    got, err = fetch(b, ref)
                    if got != sha:
                        why.append("git fetch %s gives %r (%s), want the PR's head %s" % (ref, got, err, sha))
                    if b == "github" and ref != "refs/pull/%d/head" % n:
                        why.append("the GitHub ref is %r, want refs/pull/%d/head" % (ref, n))
                report(not why, "%s: %s pr head-ref gives a ref git fetch reads %s's head from, %s" % (ac, mode, what, b), "; ".join(why))
            setup(b)
            prepare_bare(b)
            res = call(b, mode, "pr head-ref", {"number": 99})
            why = failed_call(res, mode, ["99", "not found", "pull"])
            report(not why, "%s: %s pr head-ref of a PR that does not exist fails the call, %s" % (ac, mode, b), "; ".join(why))


# ---- G12-AC-1: the accepted form of every new argument --------------------------------------------------------------------
NEW_OPS = ("pr review", "pr dismiss-review", "pr head-ref")
BAD = [  # (operation, plain arguments, option, hostile values)
    ("pr review", {"number": 6, "commit": SHA2, "event": "COMMENT", "body": "b"}, "commit",
     ["zz", "abc", "a" * 65, "../x", "abcd/ef", "x?y=1", "x#y", "%2e%2e", "-x", ""]),
    ("pr review", {"number": 6, "commit": SHA2, "event": "COMMENT", "body": "b"}, "event",
     ["approve", "MERGE", "APPROVE ", "../x", "x?y=1", "PENDING", ""]),
    ("pr review", {"number": 6, "commit": SHA2, "event": "COMMENT", "body": "b"}, "number", ["1/../2", "x", 0, -1, "1?x=1", "../x"]),
    ("pr dismiss-review", {"number": 5, "review": 301, "message": "m"}, "review", ["301/../x", "x", 0, -1, "1?x=1", "../x", "a/b"]),
    ("pr dismiss-review", {"number": 5, "review": 301, "message": "m"}, "number", ["5/../x", "x", 0, -1, "1?x=1", "../x"]),
    ("pr head-ref", {"number": 6}, "number", ["6/../x", "x", 0, -1, "1?x=1", "../x", "a/b"]),
]


def ac1_forms():
    ac = "G12-AC-1"
    args = getattr(forge, "_ARGS", {})
    checks = getattr(forge, "_CHECKS", {})
    for op in NEW_OPS:
        report(op in getattr(forge, "OPERATIONS", []), "%s: forge.OPERATIONS lists %s" % (ac, op))
    for op in NEW_OPS:
        for name, kind in args.get(op, {}).items():
            if kind.rstrip("!") in ("str", "list"):
                report((op, name) in checks, "%s: forge._CHECKS has an accepted form for %s --%s (the sweep of G11-AC-3 reads it)" % (ac, op, name))
    chk = checks.get(("pr review", "commit"))
    sha_form = checks.get(("commit checks", "sha"))
    report(chk is not None and sha_form is not None and all(bool(chk(v)) == bool(sha_form(v)) for v in
                                                           ["abcd", "ABCDEF12", "a" * 40, "a" * 64, "abc", "a" * 65, "g" * 8, "", "../x", None, 12]),
           "%s: pr review --commit has commit checks --sha's form (4 to 64 hex digits)" % ac)
    ev = checks.get(("pr review", "event"))
    report(ev is not None and all(bool(ev(v)) == (v in STATE_OF) for v in list(STATE_OF) + ["approve", "MERGE", "", "../x", None]),
           "%s: pr review --event accepts APPROVE, REQUEST_CHANGES and COMMENT and nothing else" % ac)
    for op, plain, opt, values in BAD:
        for b in BACKENDS:
            for mode in MODES:
                bad_ones = []
                for v in (values if mode == "py" else values[:2] + values[-1:]):  # the CLI: a few (each is a process)
                    setup(b)
                    kw = dict(plain, **{opt: v})
                    res = call(b, mode, op, kw)
                    why = bad_value(res, mode, opt)
                    if why:
                        bad_ones.append("%r: %s" % (v, why[0]))
                report(not bad_ones, "%s: %s %s --%s rejects hostile values before any call (BadValue / exit 2), %s" % (
                    ac, mode, op, opt.replace("_", "-"), b), "; ".join(bad_ones[:3]))


# ---- G12-AC-1: the README rows of the new operations ----------------------------------------------------------------------
def readme_row(op):
    try:
        text = open(os.path.join(SCHED, "forges", "README.md"), encoding="utf-8").read()
    except OSError:
        return None
    m = re.search(r"^## Operations\s*$(.*?)(?=^## |\Z)", text, re.M | re.S)
    for l in (m.group(1) if m else "").splitlines():
        l = l.strip()
        if l.startswith("|"):
            cells = [c.strip() for c in l.strip("|").split("|")]
            if cells and cells[0].strip("`") == op:
                return cells
    return None


def ac1_readme():
    # G04-AC-8's check (readme_check.py) for each new row: four cells, each a link to https://... or `none: capability off`
    for op in NEW_OPS:
        row = readme_row(op)
        report(row is not None and len(row) == 5, "G12-AC-1: the README's operations table has a row for `%s`" % op)
        bad = []
        for col, cell in zip(("GitHub", "GitLab", "Gitea", "Forgejo"), (row[1:] if row and len(row) == 5 else [""] * 4)):
            if not (re.search(r"\]\(https://[^)\s]+\)", cell) or cell.startswith("none: capability off")):
                bad.append("%s: %r" % (col, cell[:60]))
        report(row is not None and not bad, "G12-AC-1: the `%s` row has four filled cells, each a link to https://... or `none: capability off`" % op,
               "; ".join(bad))


SECTIONS += [ac1_forms, ac1_review, ac1_outside, ac1_dismiss, ac1_flags, ac1_headref, ac1_readme]


# ---- slice 2 (the reviewer profile: G12-AC-2, G12-AC-3, G12-AC-5) appends its cases above this line -----------------------
def main():
    work = os.path.join(WORK, "cwd")
    os.makedirs(work, exist_ok=True)
    os.chdir(work)
    import time
    for fn in SECTIONS:
        t = time.time()
        section(fn)
        print("# %s %.1fs" % (fn.__name__, time.time() - t))
    print("DONE")


main()
sys.exit(0)
