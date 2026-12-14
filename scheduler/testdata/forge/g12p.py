#!/usr/bin/env python3
"""The cases of the reviewer profile (G12 slice 2: G12-AC-2, G12-AC-3, G12-AC-5), run by scheduler/forge-g12.test.sh next to g12.py.

  g12p.py <workdir> <git> [a|b]    run the cases (group a: AC-5 and the refusals and reads of AC-2; group b: the author checks,
                                   the login and AC-3; none: all) and print one PASS:/FAIL: line per check, then "DONE".

It takes the helpers of g12.py (setup, call, report, ... : g12.py's text up to its "slice 2" marker is executed here, so the two
files cannot drift) and adds the cases of the profile. <workdir> is made as forge-g12.test.sh makes g12.py's.

WHAT THE CASES FIX (the implementer follows these; the spec's Tests bullets are the authority):
  * The profile is read from the environment at each forge.open() / CLI start: NOODLEBOT_FORGE_PROFILE (unset or empty: the default
    profile; `reviewer`; anything else is an unknown profile), NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT (run as `<script> <owner/name>`,
    prints the token), NOODLEBOT_FORGE_REVIEWER_LOGIN (the path of the file holding the reviewer's login; default
    $HOME/.config/noodlebot/reviewer-login). The cases clear forge._LOADED before each in-process call, so a backend module's caches
    (the GitHub backend's token cache) do not carry from one case to the next.
  * EXCEPTIONS (Python): the refusal is `forge.Refused` (exit 4 of the CLI; the cases look at the class name, so a subclass of
    ForgeError is fine: the CLI must catch it before ForgeError). An unknown profile is `forge.UnknownForge` or `forge.BadValue`
    (exit 2), raised at forge.open() or at the first call, before any call to a backend. A missing or failing token script is a
    ForgeError (exit 1) whose text holds `no reviewer App token`.
  * The refusals: `reviewer profile refuses <op>` (<op> as in forge.OPERATIONS, e.g. `pr create`); for reply, resolve and
    dismiss `reviewer profile refuses pr reply|pr resolve-thread|pr dismiss-review` when the item is another author's, and
    `reviewer profile has no login` when the login file is missing or empty (before any read or write: no call at all).
  * The reads of the allowlist's author checks: GitHub: the cases' emulator answers REST pulls/N/reviews and pulls/N/comments
    (in_reply_to_id) as always, and (added to fakegh.py by this slice's RED commit) a GraphQL read: POST graphql with a query
    that is no mutation and variables {"id": "PRRT_..."} answers {"data": {"node": {"id", "isResolved", "comments": {"nodes":
    [{"databaseId", "body", "author": {"login"}}, ...]}}}}: the thread's comments in order, whatever fields the query selects.
    The thread's starter is its first comment. A `pr reply --to ID` is judged by the starter of the thread that holds comment ID
    (a reply by someone else later in a thread the reviewer started is allowed; a reviewer's reply in another's thread is not).
    The fake forge needs nothing: world.py's threads.json ({"<pr>": [{"id", "resolved", "comments": [line comment ids]}]}) gives
    the thread, line_comments.json the authors; a `pr reply` finds the PR of `to` itself (the number is given).
  * WORLD of the reviewer cases (rsetup below, built by editing the fixture; PR 5): forge.json "bot" is the reviewer's login
    `rev-app[bot]` (world.bot(): the author of what the forge writes: replies, reviews); reviews 301 (acme), 302 (ada), 521 (the
    reviewer); line comments 401 (acme, thread PRRT_5a with 402 by noodlebot[bot]), 403 (acme, thread PRRT_5b, with 514 by the
    reviewer replying later), 511 (the reviewer, thread PRRT_5c) with 512 (acme replying later), 513 (the reviewer, thread
    PRRT_5d, alone).
  * The fake forge takes no token: the reviewer profile on the fake forge needs no token script (the profile errors, the
    refusals and the author checks apply to it; `no reviewer App token` is the GitHub backend's).
  * Reads under the profile are allowed and write nothing; `ci artifact` is a read (Actions read), the ops READS below are every
    read of forge.OPERATIONS: any other operation that is not in the allowlist must be refused, so a write added later fails here.
"""
import os
import sys

_src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "g12.py")).read()
_head = _src.split("# ---- slice 2 (the reviewer profile", 1)[0]
exec(compile(_head, os.path.join(os.path.dirname(os.path.abspath(__file__)), "g12.py"), "exec"), globals())
SECTIONS.clear()

REV = "rev-app[bot]"
REVU = {"login": REV, "is_bot": True, "is_owner": False}
REV_TOK, DEF_TOK, CALLER_TOK = "ghs_G12reviewer0marker", "ghs_G12default0marker", "ghs_G12caller0marker"
LOGIN = os.path.join(WORK, "reviewer-login")
K_PROFILE, K_RTS, K_RLOGIN, K_DTS, K_GH = ("NOODLEBOT_FORGE_PROFILE", "NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT",
                                           "NOODLEBOT_FORGE_REVIEWER_LOGIN", "NOODLEBOT_FORGE_TOKEN_SCRIPT", "GH_TOKEN")
ALL_KEYS = (K_PROFILE, K_RTS, K_RLOGIN, K_DTS, K_GH)
COUNT = {"rev": os.path.join(WORK, "count-rev"), "def": os.path.join(WORK, "count-def")}
SCRIPTS = {}

READS = ("repo visibility", "repo default-branch", "repo clone-url", "repo url", "repo identities", "repo permissions",
         "pr list", "pr view", "pr comments", "pr reviews", "pr line-comments", "pr head-ref",
         "issue list", "issue view", "issue comments", "issue events", "label list",
         "commit checks", "ci runs", "ci logs", "ci artifact", "pr threads", "ci jobs")
ALLOW = ("pr review", "pr reply", "pr resolve-thread", "pr dismiss-review")
RK = {"repo default-branch": {}, "repo url": {"kind": "repo"}, "repo clone-url": {}, "pr list": {}, "pr view": {"number": 5},
      "pr reviews": {"number": 5}, "pr line-comments": {"number": 5}, "pr comments": {"number": 5}, "issue list": {},
      "issue view": {"number": 1}, "issue events": {"number": 1}, "label list": {}, "commit checks": {"sha": "5" * 40},
      "ci runs": {"branch": "main"}, "pr head-ref": {"number": 6},
      "pr threads": {"number": 5}, "ci jobs": {"run": 9001}}
WK = {  # a valid call of each write (the arguments of forge._CHECKS accepted)
    "pr create": {"head": "feat/x", "base": "main", "title": "t", "body": "b"}, "pr edit": {"number": 5, "title": "t2"},
    "pr close": {"number": 5}, "pr comment": {"number": 5, "body": "b"}, "issue create": {"title": "t", "body": "b"},
    "issue edit": {"number": 1, "title": "t2"}, "issue comment": {"number": 1, "body": "b"}, "issue close": {"number": 1},
    "issue reopen": {"number": 1}, "issue pin": {"number": 1}, "issue unpin": {"number": 1},
    "issue react": {"comment": 101, "reaction": "+1"}, "label ensure": {"name": "g12", "color": "ededed", "description": "d"},
    "label add": {"number": 1, "name": "bug"}, "label remove": {"number": 1, "name": "bug"}, "ci rerun": {"run": 9001},
    "ci dispatch": {"workflow": "ci.yml", "ref": "main"}, "site publish": {"target": "g12", "input": os.path.join(WORK, "site.json")},
    "branch push": {"path": CHECKOUT, "branch": "feat/x"}, "branch delete": {"branch": "ci-probe/x"}}
NAMED = ("pr create", "pr edit", "pr close", "pr comment", "issue create", "issue edit", "issue comment", "issue close",
         "label add", "label ensure", "branch push", "ci rerun")


def norm(s):
    return " ".join((s or "").split())


class envs:
    """Set (a string) or unset (None) environment variables around a block."""

    def __init__(self, kv):
        self.kv = dict({k: None for k in ALL_KEYS}, **kv)

    def __enter__(self):
        self.old = {k: os.environ.get(k) for k in self.kv}
        for k, v in self.kv.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    def __exit__(self, *a):
        for k, v in self.old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


def mk_scripts():
    if SCRIPTS:
        return
    for name, cnt, body in (("rev-ok", "rev", "echo %s" % REV_TOK), ("def-ok", "def", "echo %s" % DEF_TOK),
                            ("rev-fail", "rev", "echo %s; echo %s >&2; exit 1" % (REV_TOK, REV_TOK)),
                            ("rev-empty", "rev", "exit 0")):
        p = os.path.join(WORK, "tok-" + name)
        with open(p, "w") as f:
            f.write('#!/bin/sh\necho "$*" >>%s\n%s\n' % (COUNT[cnt], body))
        os.chmod(p, 0o755)
        SCRIPTS[name] = p
    open(os.path.join(WORK, "site.json"), "w").write("{}")


def reset_counts():
    for p in COUNT.values():
        open(p, "w").close()


def runs(which):
    return [l.strip() for l in open(COUNT[which]) if l.strip()]


def run(b, mode, op, kw, env):
    """call() under `env` (the profile's variables; every other one of ALL_KEYS unset); rc 4 for forge.Refused, 2 for an unknown
    profile or BadValue, 1 other failures."""
    mk_scripts()
    with envs(env):
        if mode == "py":
            forge._LOADED.clear()
        res = call(b, mode, op, kw)
    if mode == "py":
        if res.exc == "Refused":
            res.rc = 4
        elif res.exc in ("UnknownForge", "BadValue"):
            res.rc = 2
    return res


def PRO(script="rev-ok", extra=None):
    mk_scripts()
    env = {K_PROFILE: "reviewer", K_RLOGIN: LOGIN}
    if script:
        env[K_RTS] = SCRIPTS[script]
    env.update(extra or {})
    return env


def write_login(content):
    if content is None:
        if os.path.exists(LOGIN):
            os.remove(LOGIN)
    else:
        open(LOGIN, "w").write(content)


def rsetup(b, login=REV + "\n", bare=False):
    setup(b)
    f = get(b, "forge")
    f["bot"] = REV
    put(b, "forge", f)
    rv = get(b, "reviews")
    rv["5"].append({"id": 521, "state": "COMMENTED", "body": "reviewer's own", "author": REVU, "submitted_at": "2026-05-02T10:00:00Z",
                    "commit": SHA1})
    put(b, "reviews", rv)
    lc = get(b, "line_comments")
    mk = lambda i, who, path, line, to: {"id": i, "body": "g12 c%d" % i, "author": who, "path": path, "line": line, "in_reply_to": to,
                                        "created_at": "2026-05-02T11:00:00Z", "outdated": False}
    acme = lc["5"][0]["author"]
    lc["5"] += [mk(511, REVU, "scheduler/forge.py", 13, None), mk(512, acme, "scheduler/forge.py", 13, 511),
                mk(513, REVU, "scheduler/loop.sh", 9, None), mk(514, REVU, "scheduler/loop.sh", 9, 403)]
    put(b, "line_comments", lc)
    th = get(b, "threads")
    for t in th["5"]:
        if t["id"] == "PRRT_5b":
            t["comments"].append(514)
    th["5"] += [{"id": "PRRT_5c", "resolved": False, "comments": [511, 512]}, {"id": "PRRT_5d", "resolved": False, "comments": [513]}]
    put(b, "threads", th)
    if bare:
        prepare_bare(b)
    write_login(login)
    reset_counts()


def snap(b):
    out = {}
    for n in sorted(os.listdir(STATE[b])):
        p = os.path.join(STATE[b], n)
        if n.endswith(".json") and os.path.isfile(p):
            out[n] = open(p, "rb").read()
    return out


def ncalls(b):
    return len(calls(b))


WRITE_NAMES = None


def sent_writes(b, res):
    """The writes among the recorded calls: GitHub: a POST/PUT/PATCH/DELETE (a graphql call without `mutation` is a read); the fake
    forge: a call of an operation that is not a read."""
    if b == "github":
        return [c for c in res.calls if c.get("method") in ("POST", "PUT", "PATCH", "DELETE")
                and not (c.get("path") == "graphql" and "mutation" not in json.dumps(c.get("body")))]
    wr = {method_of(o) for o in forge.OPERATIONS if o not in READS}
    return [c for c in res.calls if c.get("op") in wr]


def refusal(res, mode, b, text, before, n0, no_call=False):
    """Why a call was not refused as the profile requires: exit 4, `text` on stderr (the exception's message), nothing on stdout,
    no write sent (no call at all when no_call), the world unchanged."""
    why = []
    if res.rc != 4:
        why.append("not refused (exit 4): %s" % res.brief())
        return why
    if mode == "cli" and res.out.strip():
        why.append("stdout not empty: %r" % res.out[:60])
    if norm(text) not in norm(res.text):
        why.append("the message lacks %r: %r" % (text, res.text[:120]))
    if len(res.calls) > n0 and no_call:
        why.append("%d call(s) were made, want none" % (len(res.calls) - n0))
    sw = sent_writes(b, res)
    if sw:
        why.append("a write was sent: %r" % (sw[0],))
    if snap(b) != before:
        why.append("the world changed")
    return why


# ---- G12-AC-5: the choice of the profile --------------------------------------------------------------------------------
def ac5_unknown():
    ac = "G12-AC-5"
    for b in BACKENDS:
        for mode in MODES:
            for val, op, kw in (("Reviewer", "repo default-branch", {}), ("default", "repo default-branch", {}),
                                ("x", "repo default-branch", {}), (" reviewer", "repo default-branch", {}),
                                ("x", "pr comment", {"number": 5, "body": "g12 never"})):
                rsetup(b)
                before, n0 = snap(b), ncalls(b)
                env = {K_PROFILE: val, K_RTS: SCRIPTS["rev-ok"], K_DTS: SCRIPTS["def-ok"], K_RLOGIN: LOGIN}
                res = run(b, mode, op, kw, env)
                why = []
                if res.rc != 2:
                    why.append("not exit 2 (usage / unknown profile): %s" % res.brief())
                if norm("unknown forge profile %s" % val) not in norm(res.text):
                    why.append("the message lacks `unknown forge profile %s`: %r" % (val, res.text[:120]))
                if mode == "cli" and res.out.strip():
                    why.append("stdout not empty")
                if res.exc in ("Refused",):
                    why.append("a refusal, not an unknown profile")
                if ncalls(b) != n0:
                    why.append("a call was made (%d)" % (ncalls(b) - n0))
                if runs("rev") or runs("def"):
                    why.append("a token script ran (rev %d, default %d)" % (len(runs("rev")), len(runs("def"))))
                if snap(b) != before:
                    why.append("the world changed")
                report(not why, "%s: %s NOODLEBOT_FORGE_PROFILE=%r (%s) exits 2 with `unknown forge profile %s` before any call, %s" % (
                    ac, mode, val, op, val, b), "; ".join(why))


def ac5_default():
    ac = "G12-AC-5"
    for b in BACKENDS:
        for mode in MODES:
            for label, prof in (("unset", None), ("empty", "")):
                rsetup(b)
                n0 = ncalls(b)
                env = {K_PROFILE: prof, K_RTS: SCRIPTS["rev-ok"], K_DTS: SCRIPTS["def-ok"], K_RLOGIN: LOGIN}
                res = run(b, mode, "pr comment", {"number": 5, "body": "g12 default-profile comment"}, env)
                why = ok_result(res, mode)
                mine = [c for c in (read(b, "py", "pr comments", {"number": 5}) or []) if c["body"] == "g12 default-profile comment"]
                if res.rc == 0 and len(mine) != 1:
                    why.append("the comment is not in the world (%d)" % len(mine))
                if b == "github":
                    cs = res.calls[n0:]
                    if not cs or {c["gh_token"] for c in cs} != {DEF_TOK}:
                        why.append("gh saw the tokens %r, want the default script's" % ({c["gh_token"] for c in cs},))
                    if len(runs("def")) != 1 or runs("rev"):
                        why.append("token script runs: default %d (want 1), reviewer %d (want 0)" % (len(runs("def")), len(runs("rev"))))
                report(not why, "%s: %s NOODLEBOT_FORGE_PROFILE %s is the default profile (a write is not refused, the default token script is used), %s" % (
                    ac, mode, label, b), "; ".join(why))
    rsetup("github")
    res = run("github", "cli", "pr comment", {"number": 5, "body": "g12 caller"}, {K_RTS: SCRIPTS["rev-ok"], K_DTS: SCRIPTS["def-ok"], K_GH: CALLER_TOK})
    toks = {c["gh_token"] for c in res.calls}
    report(res.rc == 0 and toks == {CALLER_TOK} and not runs("def") and not runs("rev"),
           "G12-AC-5: the default profile is unchanged: a caller's GH_TOKEN is used as given, no token script runs", res.brief() + " %r" % (toks,))


# ---- G12-AC-2: every write outside the allowlist is refused ------------------------------------------------------------------
def generic_kw(op):
    out = {}
    for name, kind in forge._ARGS[op].items():
        if kind.endswith("!"):
            out[name] = {"int": 5, "text": "t", "path": CHECKOUT, "json": []}.get(kind[:-1], "main")
    return out


def ac2_refused():
    ac = "G12-AC-2"
    writes = [o for o in forge.OPERATIONS if o not in READS and o not in ALLOW]
    report(all(n in writes for n in NAMED), "%s: the writes the spec names are operations of the table and not reads or allowed" % ac,
           str([n for n in NAMED if n not in writes]))
    for b in BACKENDS:
        for mode in MODES:
            rsetup(b)
            before = snap(b)
            allres = []
            for op in writes:
                n0 = ncalls(b)
                res = run(b, mode, op, WK.get(op) or generic_kw(op), PRO())
                allres.append(res)
                why = refusal(res, mode, b, "reviewer profile refuses %s" % op, before, n0, no_call=True)
                if len(res.calls) != n0:
                    why.append("%d call(s) sent" % (len(res.calls) - n0))
                report(not why, "%s: %s `%s` under the reviewer profile exits 4 `reviewer profile refuses %s`, nothing sent, %s" % (
                    ac, mode, op, op, b), "; ".join(why))
            report(snap(b) == before and ncalls(b) == 0, "%s: %s after all %d refused writes the %s world is unchanged and no call was recorded" % (
                ac, mode, len(writes), b))


def ac2_reads():
    ac = "G12-AC-2"
    for b in BACKENDS:
        rsetup(b, bare=True)
        why = []
        for op, kw in RK.items():
            res = run(b, "py", op, kw, PRO())
            if res.rc != 0:
                why.append("%s: %s" % (op, res.brief()))
        if b == "github":
            toks = {c["gh_token"] for c in calls(b)}
            if toks != {REV_TOK}:
                why.append("gh saw the tokens %r" % (toks,))
        report(not why, "%s: py %d reads under the reviewer profile succeed, %s" % (ac, len(RK), b), "; ".join(why))
        for op in ("repo default-branch", "pr view", "pr list", "pr head-ref"):
            rsetup(b, bare=True)
            res = run(b, "cli", op, RK[op], PRO())
            why = ok_result(res, "cli")
            if b == "github" and {c["gh_token"] for c in res.calls} != {REV_TOK}:
                why.append("gh saw the tokens %r" % ({c["gh_token"] for c in res.calls},))
            report(not why, "%s: cli `%s` under the reviewer profile succeeds, %s" % (ac, op, b), "; ".join(why))


# the items of the author checks: (op, kwargs, what it names)
FOREIGN = [("pr reply", {"number": 5, "to": 401, "body": "g12 reply"}, "a reply to a thread acme started"),
           ("pr reply", {"number": 5, "to": 403, "body": "g12 reply"}, "a reply to a thread acme started, the reviewer replying later"),
           ("pr reply", {"number": 5, "to": 402, "body": "g12 reply"}, "a reply to a comment of a thread acme started"),
           ("pr resolve-thread", {"thread": "PRRT_5a"}, "resolving a thread acme started"),
           ("pr resolve-thread", {"thread": "PRRT_5b"}, "resolving a thread acme started, the reviewer replying later"),
           ("pr dismiss-review", {"number": 5, "review": 301, "message": "g12 m"}, "dismissing acme's review"),
           ("pr dismiss-review", {"number": 5, "review": 302, "message": "g12 m"}, "dismissing ada's review")]


def ac2_foreign():
    ac = "G12-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            for op, kw, what in FOREIGN:
                rsetup(b)
                before, n0 = snap(b), ncalls(b)
                res = run(b, mode, op, kw, PRO())
                why = refusal(res, mode, b, "reviewer profile refuses %s" % op, before, n0)
                report(not why, "%s: %s `%s` under the reviewer profile, %s: exit 4 before the write, %s" % (ac, mode, op, what, b), "; ".join(why))


def own_check(b, op, kw, res):
    why = []
    if op == "pr reply":
        new = [c for c in (read(b, "py", "pr line-comments", {"number": 5}) or []) if c["body"] == "g12 reply"]
        if len(new) != 1 or new[0]["author"]["login"] != REV or new[0]["in_reply_to"] != kw["to"]:
            why.append("the reply is not in the world as the reviewer's: %r" % (new,))
    elif op == "pr resolve-thread":
        t = [x for x in get(b, "threads")["5"] if x["id"] == kw["thread"]]
        if not t or not t[0]["resolved"]:
            why.append("the thread is not resolved")
    elif op == "pr dismiss-review":
        r = [x for x in get(b, "reviews")["5"] if x["id"] == kw["review"]]
        if not r or r[0]["state"] != "DISMISSED":
            why.append("the review is not dismissed")
    return why


OWN = [("pr reply", {"number": 5, "to": 511, "body": "g12 reply"}, "a reply to a thread the reviewer started"),
       ("pr reply", {"number": 5, "to": 512, "body": "g12 reply"}, "a reply to acme's later comment of a thread the reviewer started"),
       ("pr resolve-thread", {"thread": "PRRT_5c"}, "resolving a thread the reviewer started (acme replied later)"),
       ("pr resolve-thread", {"thread": "PRRT_5d"}, "resolving a thread the reviewer started"),
       ("pr dismiss-review", {"number": 5, "review": 521, "message": "g12 m"}, "dismissing the reviewer's own review")]


def ac2_own():
    ac = "G12-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            for op, kw, what in OWN:
                rsetup(b)
                res = run(b, mode, op, kw, PRO())
                why = ok_result(res, mode) + (own_check(b, op, kw, res) if res.rc == 0 else [])
                if b == "github" and res.rc == 0 and not sent_writes(b, res):
                    why.append("no write was sent")
                report(not why, "%s: %s `%s` under the reviewer profile, %s: allowed and done, %s" % (ac, mode, op, what, b), "; ".join(why))
            rsetup(b)
            res = run(b, mode, "pr review", {"number": 6, "commit": SHA2, "event": "COMMENT", "body": "g12 r", "comments": [GOOD[0]]}, PRO())
            why = ok_result(res, mode)
            rv = [r for r in (get(b, "reviews") or {}).get("6", []) if r["body"] == "g12 r"]
            if res.rc == 0 and (len(rv) != 1 or rv[0]["author"]["login"] != REV):
                why.append("the review is not in the world as the reviewer's")
            report(not why, "%s: %s `pr review` under the reviewer profile is allowed and done, %s" % (ac, mode, b), "; ".join(why))


def ac2_nologin():
    ac = "G12-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            for lname, content in (("missing", None), ("empty", "")):
                for op, kw, what in (OWN[0], OWN[3], OWN[4]):
                    rsetup(b, login=content)
                    before, n0 = snap(b), ncalls(b)
                    res = run(b, mode, op, kw, PRO())
                    why = refusal(res, mode, b, "reviewer profile has no login", before, n0, no_call=True)
                    report(not why, "%s: %s `%s` with the login file %s exits 4 `reviewer profile has no login` before anything is read or sent, %s" % (
                        ac, mode, op, lname, b), "; ".join(why))
    # the default path: $HOME/.config/noodlebot/reviewer-login when NOODLEBOT_FORGE_REVIEWER_LOGIN is not set
    d = os.path.join(os.environ["HOME"], ".config", "noodlebot")
    os.makedirs(d, exist_ok=True)
    for b in BACKENDS:
        rsetup(b, login=None)
        env = PRO()
        env[K_RLOGIN] = None
        res = run(b, "cli", "pr dismiss-review", OWN[4][1], env)
        report(res.rc == 4 and "reviewer profile has no login" in norm(res.text), "%s: the login file defaults to ~/.config/noodlebot/reviewer-login (missing: no login), %s" % (
            "G12-AC-2", b), res.brief())
        open(os.path.join(d, "reviewer-login"), "w").write(REV + "\n")
        res = run(b, "cli", "pr dismiss-review", OWN[4][1], env)
        r = [x for x in get(b, "reviews")["5"] if x["id"] == 521]
        report(res.rc == 0 and r and r[0]["state"] == "DISMISSED", "%s: the login file defaults to ~/.config/noodlebot/reviewer-login (present: the review is the reviewer's), %s" % (
            "G12-AC-2", b), res.brief())
        os.remove(os.path.join(d, "reviewer-login"))


# ---- G12-AC-3: the token -------------------------------------------------------------------------------------------------------
CHILD = r'''
import json, sys
sys.path.insert(0, sys.argv[1])
import forge
spec, steps = sys.argv[2], json.loads(sys.argv[3])
for op, kw in steps:
    try:
        r = getattr(forge.open(spec), op.replace(" ", "_").replace("-", "_"))(**kw)
        print(json.dumps(r, default=str))
    except BaseException as e:
        n = type(e).__name__
        print("%s: %s" % (n, e), file=sys.stderr)
        sys.exit(4 if n == "Refused" else 2 if n in ("UnknownForge", "BadValue") else 1)
'''


def child(b, steps, env):
    """The Python interface in a process of its own (its output is scanned for the token)."""
    mk_scripts()
    with envs(env):
        r = subprocess.run([sys.executable, "-I", "-c", CHILD, SCHED, SPEC[b], json.dumps(steps)], capture_output=True, text=True,
                           timeout=60, stdin=subprocess.DEVNULL)
    return Res(r.returncode, b, out=r.stdout, err=r.stderr, exc="child" if r.returncode else "", msg=r.stderr if r.returncode else "")


def leaks(tok, res, b):
    """Where the token shows up besides GH_TOKEN of the emulator's records: argv, output, the home folder, git configuration and the
    world's files."""
    bad = []
    if any(tok in json.dumps(c.get("argv")) for c in res.calls):
        bad.append("an argv")
    if tok in res.out or tok in res.err or tok in res.msg:
        bad.append("the output")
    for root in (os.environ["HOME"], os.path.join(CHECKOUT, ".git")):
        for dp, dn, fn in os.walk(root):
            for f in fn:
                try:
                    if tok.encode() in open(os.path.join(dp, f), "rb").read():
                        bad.append(os.path.join(dp, f)[len(WORK):])
                except OSError:
                    pass
    for n, v in snap(b).items():
        if tok.encode() in v:
            bad.append("the world's " + n)
    return bad


def ac3_source():
    ac = "G12-AC-3"
    steps = [["repo default-branch", {}], ["pr view", {"number": 5}],
             ["pr review", {"number": 6, "commit": SHA2, "event": "COMMENT", "body": "g12 t", "comments": [GOOD[0]]}]]
    for mode in ("cli", "py"):
        rsetup("github")
        env = PRO(extra={K_DTS: SCRIPTS["def-ok"], K_GH: CALLER_TOK})
        if mode == "cli":
            rs = [run("github", "cli", op, kw, env) for op, kw in steps]
            res = rs[-1]
            res.out, res.err = "".join(r.out for r in rs), "".join(r.err for r in rs)
            rcs = [r.rc for r in rs]
        else:
            res = child("github", steps, env)
            rcs = [res.rc]
        cs = res.calls
        why = []
        if any(rcs):
            why.append("a call failed: %s %s" % (rcs, res.brief()))
        if len(cs) < 3 or {c["gh_token"] for c in cs} != {REV_TOK}:
            why.append("gh saw the tokens %r, want only the reviewer script's (%d calls)" % ({c["gh_token"] for c in cs}, len(cs)))
        if not runs("rev") or set(runs("rev")) != {"acme/widgets"}:
            why.append("the reviewer script ran with %r, want <owner/name>" % (runs("rev"),))
        if runs("def"):
            why.append("the default token script ran %d time(s)" % len(runs("def")))
        for tok in (REV_TOK,):
            if leaks(tok, res, "github"):
                why.append("the token is in %s" % leaks(tok, res, "github"))
        report(not why, "G12-AC-3: %s the reviewer profile's calls (reads and a review) use the reviewer script's token, never the default script's or a caller's GH_TOKEN, and it is in no argv, output, log or file" % mode,
               "; ".join(why))


def ac3_missing():
    ac = "G12-AC-3"
    variants = (("no script", None), ("an empty script variable", ""), ("a script that does not exist", os.path.join(WORK, "no-such-script")),
                ("a failing script", "rev-fail"), ("a script printing nothing", "rev-empty"))
    for label, v in variants:
        for mode in ("cli", "py"):
            for op, kw in (("repo default-branch", {}), ("pr review", {"number": 6, "commit": SHA2, "event": "APPROVE", "body": "g12 n"})):
                rsetup("github")
                before = snap("github")
                env = PRO(script=None, extra={K_DTS: SCRIPTS["def-ok"], K_GH: CALLER_TOK})
                if v is not None:
                    env[K_RTS] = SCRIPTS.get(v, v)
                res = run("github", mode, op, kw, env) if mode == "cli" else child("github", [[op, kw]], env)
                why = []
                if res.rc != 1:
                    why.append("not exit 1: %s" % res.brief())
                if "no reviewer App token" not in norm(res.text if mode == "cli" else res.err):
                    why.append("the message lacks `no reviewer App token`: %r" % ((res.text if mode == "cli" else res.err)[:120],))
                if res.calls:
                    why.append("%d gh call(s) were made (%r)" % (len(res.calls), {c["gh_token"] for c in res.calls}))
                if runs("def"):
                    why.append("the default token script ran")
                if leaks(REV_TOK, res, "github"):
                    why.append("the script's token is in %s" % leaks(REV_TOK, res, "github"))
                if snap("github") != before:
                    why.append("the world changed")
                report(not why, "G12-AC-3: %s `%s` with %s exits 1 `no reviewer App token`, no call with the default token or GH_TOKEN, the default script not run" % (mode, op, label),
                       "; ".join(why))


def ac3_fake():
    for mode in MODES:
        rsetup("fake")
        res = run("fake", mode, "pr view", {"number": 5}, PRO(script=None, extra={K_DTS: SCRIPTS["def-ok"]}))
        report(res.rc == 0 and not runs("def"), "G12-AC-3: %s the reviewer profile on the fake forge needs no token script (its token applies to GitHub; no default script runs)" % mode, res.brief())


GROUPS = {"a": [ac5_unknown, ac5_default, ac2_refused, ac2_reads], "b": [ac2_foreign, ac2_own, ac2_nologin, ac3_source, ac3_missing, ac3_fake]}
SECTIONS += GROUPS.get(sys.argv[3] if len(sys.argv) > 3 else "", GROUPS["a"] + GROUPS["b"])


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
