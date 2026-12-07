#!/usr/bin/env python3
"""More cases of the reviewer profile (G12 slice 2 rework), run by scheduler/forge-g12.test.sh as group c next to g12p.py.

  g12q.py <workdir> <git>    print one PASS:/FAIL: line per check, then "DONE".

It runs g12p.py's text up to its GROUPS table (the helpers, rsetup, run, refusal, ...: the two files cannot drift) and adds:
  * the thread read in GitHub's own shape (fakegh.py's last route): a bot's author is {"__typename": "Bot", "login": "<slug>"} with no
    `[bot]`, a user's {"__typename": "User", "login": ...}; REST and the login file say `<slug>[bot]`. The reviewer resolves its own
    thread (PRRT_5c, PRRT_5d) on that shape, and a User whose login is the bare slug is not the reviewer.
  * pr reply --to 514 (the reviewer's own later comment in acme's thread PRRT_5b) is refused, as are dismissals and replies of items
    that do not exist or are of another PR (fail closed: exit 4, no write, world unchanged).
  * the token cache of one process never serves one profile's token to the other (two profiles, one process, forge._LOADED kept).
"""
import os
import sys

_p = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "g12p.py")).read()
exec(compile(_p.split("\nGROUPS = {", 1)[0], os.path.join(os.path.dirname(os.path.abspath(__file__)), "g12p.py"), "exec"), globals())


def shape_world():
    rsetup("github")
    lc = get("github", "line_comments")
    lc["5"].append({"id": 515, "body": "g12 slug", "author": {"login": "rev-app", "is_bot": False, "is_owner": False}, "path": "scheduler/loop.sh",
                    "line": 9, "in_reply_to": None, "created_at": "2026-05-02T11:00:00Z", "outdated": False})
    lc["5"].append(dict(lc["5"][-1], id=516, author={"login": "noodlebot[bot]", "is_bot": True, "is_owner": False}))
    put("github", "line_comments", lc)
    th = get("github", "threads")
    th["5"].append({"id": "PRRT_5e", "resolved": False, "comments": [515]})
    th["5"].append({"id": "PRRT_5f", "resolved": False, "comments": [516]})
    put("github", "threads", th)


def thread_shape():
    ac = "G12-AC-2"
    shape_world()
    q = {"query": "query($id:ID!){node(id:$id){... on PullRequestReviewThread{id comments(first:1){nodes{databaseId author{login}}}}}}",
         "variables": {"id": "PRRT_5c"}}
    got = {}
    for tid in ("PRRT_5c", "PRRT_5f", "PRRT_5e"):
        q["variables"]["id"] = tid
        with envs({}):
            r = subprocess.run(["gh", "api", "-X", "POST", "graphql", "--input", "-"], input=json.dumps(q), capture_output=True, text=True, timeout=30)
        try:
            got[tid] = json.loads(r.stdout)["data"]["node"]["comments"]["nodes"][0]["author"]
        except (ValueError, KeyError, IndexError, TypeError):
            got[tid] = r.stdout[:80] + r.stderr[:80]
    report(got.get("PRRT_5c") == {"__typename": "Bot", "login": "rev-app"} and got.get("PRRT_5f") == {"__typename": "Bot", "login": "noodlebot"}
           and got.get("PRRT_5e") == {"__typename": "User", "login": "rev-app"},
           "%s: the emulator gives a thread's authors in GitHub's shape (Bot with the bare slug, User as is)" % ac, repr(got))
    for mode in MODES:
        for tid in ("PRRT_5c", "PRRT_5d"):
            shape_world()
            res = run("github", mode, "pr resolve-thread", {"thread": tid}, PRO())
            why = ok_result(res, mode)
            t = [x for x in get("github", "threads")["5"] if x["id"] == tid]
            if res.rc == 0 and (not t or not t[0]["resolved"]):
                why.append("the thread is not resolved")
            if res.rc == 0 and not any(c.get("path") == "graphql" and "mutation" in json.dumps(c.get("body")) for c in res.calls):
                why.append("no resolve mutation was sent")
            report(not why, "%s: %s the reviewer resolves its own thread %s read as a Bot `rev-app` (GitHub's shape; its login is rev-app[bot]), github" % (ac, mode, tid),
                   "; ".join(why))
        shape_world()
        before, n0 = snap("github"), ncalls("github")
        res = run("github", mode, "pr resolve-thread", {"thread": "PRRT_5e"}, PRO())
        why = refusal(res, mode, "github", "reviewer profile refuses pr resolve-thread", before, n0)
        report(not why, "%s: %s a User whose login is the bare slug `rev-app` is not the reviewer: resolving its thread exits 4, github" % (ac, mode), "; ".join(why))
        shape_world()
        before, n0 = snap("github"), ncalls("github")
        res = run("github", mode, "pr resolve-thread", {"thread": "PRRT_5f"}, PRO())
        why = refusal(res, mode, "github", "reviewer profile refuses pr resolve-thread", before, n0)
        report(not why, "%s: %s another Bot's thread (noodlebot) is not the reviewer's: exit 4, github" % (ac, mode), "; ".join(why))


def own_later_reply():
    ac = "G12-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            rsetup(b)
            before, n0 = snap(b), ncalls(b)
            res = run(b, mode, "pr reply", {"number": 5, "to": 514, "body": "g12 reply"}, PRO())
            why = refusal(res, mode, b, "reviewer profile refuses pr reply", before, n0)
            report(not why, "%s: %s `pr reply --to 514` (the reviewer's own later comment in acme's thread PRRT_5b) exits 4 `reviewer profile refuses pr reply`, nothing sent, %s" % (ac, mode, b),
                   "; ".join(why))


def fail_closed():
    ac = "G12-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            for op, kw, what in (("pr dismiss-review", {"number": 5, "review": 999, "message": "g12 m"}, "dismissing a review that does not exist"),
                                 ("pr dismiss-review", {"number": 6, "review": 521, "message": "g12 m"}, "dismissing the reviewer's review of PR 5 as of PR 6"),
                                 ("pr reply", {"number": 5, "to": 611, "body": "g12 reply"}, "replying to a comment of another PR (the reviewer's own there)"),
                                 ("pr reply", {"number": 5, "to": 99999, "body": "g12 reply"}, "replying to an unknown comment")):
                rsetup(b)
                lc = get(b, "line_comments")
                lc["6"] = lc.get("6", []) + [{"id": 611, "body": "g12 c611", "author": REVU, "path": "scheduler/forge.py", "line": 11, "in_reply_to": None,
                                              "created_at": "2026-05-02T11:00:00Z", "outdated": False}]
                put(b, "line_comments", lc)
                before, n0 = snap(b), ncalls(b)
                res = run(b, mode, op, kw, PRO())
                why = refusal(res, mode, b, "reviewer profile refuses %s" % op, before, n0)
                report(not why, "%s: %s `%s` %s under the reviewer profile (login file present) exits 4, no write, world unchanged, %s" % (ac, mode, op, what, b),
                       "; ".join(why))


def two_profiles():
    ac = "G12-AC-3"
    mk_scripts()
    for first, second in (("def", "rev"), ("rev", "def")):
        rsetup("github")
        envof = {"def": {K_DTS: SCRIPTS["def-ok"]}, "rev": PRO()}
        tok = {"def": DEF_TOK, "rev": REV_TOK}
        forge._LOADED.clear()
        seen = []
        for which in (first, second, first):
            n0 = ncalls("github")
            with envs(envof[which]):
                r = call_py("github", "pr view", {"number": 5})
            cs = calls("github")[n0:]
            seen.append((which, r.rc, {c["gh_token"] for c in cs}))
        bad = [s for s in seen if s[1] != 0 or s[2] != {tok[s[0]]}]
        report(not bad, "%s: one process, forge._LOADED kept: a %s call, then a %s call, then %s again: each call's gh sees its own profile's token" % (ac, first, second, first),
               "; ".join("%s rc=%s tokens=%r" % s for s in bad))
        report(len(runs("rev")) == 1 and len(runs("def")) == 1, "%s: one process: each token script ran once (%s first)" % (ac, first),
               "rev %d, default %d" % (len(runs("rev")), len(runs("def"))))


SECTIONS += [thread_shape, own_later_reply, fail_closed, two_profiles]


def main():
    work = os.path.join(WORK, "cwd")
    os.makedirs(work, exist_ok=True)
    os.chdir(work)
    import time
    mk_scripts()
    for fn in SECTIONS:
        t = time.time()
        section(fn)
        print("# %s %.1fs" % (fn.__name__, time.time() - t))
    print("DONE")


main()
sys.exit(0)
