#!/usr/bin/env python3
"""The cases of scheduler/forge-g14.test.sh, slice 2: G14-AC-3 (commit status, commit statuses, branch protection) and G14-AC-4
(the capability exits of commit status, and the reviewer profile's refusal of the six operations). Run beside g14.py.

  g14b.py <workdir> <git>    run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

<workdir> is made as g14.py's is (bin/gh: the emulator fakegh.py recording each call in <state>/calls.jsonl). The GitHub backend runs
over the emulator (state <workdir>/gh-state, repository acme/widgets), the fake forge over <workdir>/fake-state (calls recorded by
fake.py in <workdir>/fake-calls.jsonl, $FAKE_FORGE_CALLS); each through the Python interface (forge.open(spec).commit_status(sha=,
context=, state=, description=), commit_statuses(sha=), branch_protection(branch=, app=)) and the CLI (`forge.py --repo SPEC commit
status --sha S --context C --state T --description D`, `commit statuses --sha S`, `branch protection --branch B [--app SLUG]`; one
JSON value on stdout). This file does not import g14.py (that file runs its cases at import): the helpers are repeated here.

THE SHAPES THIS FILE ASSUMES OF THE FAKE WORLD (world.py's state folder, plus new files read by the fake forge and the emulator):
  statuses.json  {"<sha>": [{"context", "state", "description", "created_at", "creator": {"login", "is_bot"}}]}: the forge's per-status
                 list of a commit, newest first. The emulator pages GET commits/SHA/statuses (per_page up to 100, page=P; --paginate pages
                 of $FAKE_GH_PAGE = 2 entries) and gives each row `creator` as GitHub gives a user (login, type User|Bot).
                 POST statuses/SHA puts the new entry first with created_at "2026-05-04T12:00:00Z" and the forge's bot as creator.
  rules.json     {"<branch>": [<rule>]}: the branch's active rules as GET rules/branches/<b> gives them (type, parameters, ruleset_id; the
                 emulator pages the list too): a rule {"type": "required_status_checks", "parameters": {"required_status_checks":
                 [{"context", "integration_id"?}]}} (no integration_id: any source), a rule {"type": "pull_request", "parameters":
                 {"required_approving_review_count", "dismiss_stale_reviews_on_push", ...}} and rules without a use here ("deletion").
  apps.json      {"<slug>": {"id": N}}: GET apps/<slug> answers {"id", "slug", "name"}; 404 for a slug not listed.
  forge.json     "allow_auto_merge", "allow_squash_merge" (False: the repository does not allow it; absent: allowed; GET repos/R gives
                 both), "status_forbidden": true (POST statuses/SHA answers 403 "Resource not accessible by integration"), "forbidden":
                 a list among "rules" (GET rules/branches/B answers 403), "settings" (GET repos/R answers 403) and "apps" (GET apps/SLUG
                 answers 403); "capabilities": the fake forge's list (without "commit_status" the fake forge lacks it).
The world of setup(): statuses of SHA_S (six, newest first, five contexts' worth: the same context twice on different pages of the
emulator's two-entry pages, with different creators), none for SHA_E; rules of main (four rules, so the rules list pages too: deletion,
pull_request with 2 approvals and dismissal on push, required_status_checks with the contexts noodlebot/auto-gate (integration_id
1001), ci/build (any source) and ci/test (integration_id 2002), non_fast_forward); the Apps n00dl3b0t (1001) and other-app (2002).
THE RESULTS THE CASES FIX: commit status (and each entry of commit statuses) is {"context", "state", "description", "created_at",
"creator": {"login", "is_bot"}} (more keys are fine); commit statuses is the list of those, one per context (the object {"statuses":
[...]} is accepted too), the newest entry of each context over every page; branch protection is {"required_checks": [{"context",
"app_id", "app"}], "required_approvals": int, "dismiss_stale": bool, "allow_auto_merge": bool, "allow_squash_merge": bool}, a part the
token may not read being the string "unknown". A status the forge refuses with 403 and a fake forge without commit_status are exit 3 /
forge.CapabilityOff with `forge <name> lacks commit_status`; the reviewer profile's refusal is exit 4 / forge.Refused with
`reviewer profile refuses <op>`, before any call.
"""
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCHED = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.abspath(sys.argv[1])
REAL_GIT = sys.argv[2]
sys.path.insert(0, SCHED)
sys.path.insert(0, HERE)

GH_STATE = os.path.join(WORK, "gh-state")
FK_STATE = os.path.join(WORK, "fake-state")
FK_CALLS = os.path.join(WORK, "fake-calls.jsonl")
STATE = {"github": GH_STATE, "fake": FK_STATE}
SPEC = {"github": "acme/widgets", "fake": "fake:" + FK_STATE}
BACKENDS = ("github", "fake")
MODES = ("py", "cli")

os.environ["FAKE_GH_DIR"] = GH_STATE
os.environ["FAKE_FORGE_CALLS"] = FK_CALLS
os.environ["PATH"] = os.path.join(WORK, "bin") + ":" + os.environ["PATH"]

import forge  # noqa: E402

BV = getattr(forge, "BadValue", None)
CO = getattr(forge, "CapabilityOff", None)
RF = getattr(forge, "Refused", None)
fails = 0
BOT = "noodlebot[bot]"
ALL_CAPS = ["pin", "resolve_threads", "site", "visibility"]
SHA_S, SHA_E = "a" * 40, "b" * 40
TIME = "2026-05-04T12:00:00Z"
ADA = {"login": "ada", "is_bot": False}
CIAPP = {"login": "ci-app[bot]", "is_bot": True}
NBOT = {"login": BOT, "is_bot": True}
KEYS = ("context", "state", "description", "created_at", "creator")
# newest first: auto-gate twice (pages 1 and 2), ci/build twice (pages 1 and 3), ci/lint (page 2 only), ci/deploy (page 3 only)
STATUSES = [
    {"context": "noodlebot/auto-gate", "state": "success", "description": "gate ok", "created_at": "2026-05-03T12:05:00Z", "creator": NBOT},
    {"context": "ci/build", "state": "success", "description": "built", "created_at": "2026-05-03T12:04:00Z", "creator": CIAPP},
    {"context": "noodlebot/auto-gate", "state": "pending", "description": "gate waiting", "created_at": "2026-05-03T12:03:00Z", "creator": ADA},
    {"context": "ci/lint", "state": "failure", "description": "lint fails", "created_at": "2026-05-03T12:02:00Z", "creator": CIAPP},
    {"context": "ci/build", "state": "error", "description": "old build", "created_at": "2026-05-03T12:01:00Z", "creator": ADA},
    {"context": "ci/deploy", "state": "success", "description": "deployed", "created_at": "2026-05-03T12:00:00Z", "creator": ADA},
]
LATEST = {}
for _r in STATUSES:  # the first (newest) entry of each context wins
    LATEST.setdefault(_r["context"], _r)
RULES = {"main": [
    {"type": "deletion"},
    {"type": "pull_request", "parameters": {"required_approving_review_count": 2, "dismiss_stale_reviews_on_push": True,
                                            "require_code_owner_review": False}},
    {"type": "required_status_checks", "parameters": {"strict_required_status_checks_policy": False, "required_status_checks": [
        {"context": "noodlebot/auto-gate", "integration_id": 1001}, {"context": "ci/build"},
        {"context": "ci/test", "integration_id": 2002}]}},
    {"type": "non_fast_forward"}]}
APPS = {"n00dl3b0t": {"id": 1001}, "other-app": {"id": 2002}}


def report(ok, name, detail=""):
    global fails
    if ok:
        print("PASS: " + name)
    else:
        fails += 1
        print("FAIL: %s%s" % (name, (": " + detail) if detail else ""))
    sys.stdout.flush()


def section(fn, *a):
    try:
        fn(*a)
    except BaseException as e:  # noqa: BLE001 (a crash of a section is a FAIL line, never a crash of the harness)
        report(False, "%s: the cases ran to their end" % fn.__name__, "%s: %s" % (type(e).__name__, e))


def put(b, name, value):
    with open(os.path.join(STATE[b], name + ".json"), "w") as f:
        json.dump(value, f)


def get(b, name, empty=None):
    p = os.path.join(STATE[b], name + ".json")
    return json.load(open(p)) if os.path.exists(p) else empty


def setup(b, caps=True, **forge_edit):
    """A fresh state for backend b (see the header). caps False: the fake forge's list lacks commit_status."""
    shutil.rmtree(STATE[b], ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "fixture"), STATE[b])
    if os.path.exists(FK_CALLS):
        os.remove(FK_CALLS)
    fj = get(b, "forge")
    fj["capabilities"] = ALL_CAPS + ["auto_merge"] + (["commit_status"] if caps else [])
    fj.update(forge_edit)
    put(b, "forge", fj)
    put(b, "statuses", {SHA_S: STATUSES})
    put(b, "rules", RULES)
    put(b, "apps", APPS)


def snap(b):
    out = {}
    for n in sorted(os.listdir(STATE[b])):
        p = os.path.join(STATE[b], n)
        if n.endswith(".json") and os.path.isfile(p):
            out[n] = open(p, "rb").read()
    return out


def calls(b):
    p = os.path.join(GH_STATE, "calls.jsonl") if b == "github" else FK_CALLS
    out = [json.loads(l) for l in open(p) if l.strip()] if os.path.exists(p) else []
    # the emulator records a refused request (403, 404, 422) twice, once when it arrives and once when it answers: one call
    return [c for i, c in enumerate(out) if i == 0 or c != out[i - 1]] if b == "github" else out


def writes(res):
    return [c for c in res.calls if c.get("method") in ("POST", "PUT", "PATCH", "DELETE")]


def gpath(c):
    return (c.get("path") or "").strip("/")


class Res:
    """rc: 0 done, 1 a failed call, 2 a rejected value, 3 a capability off, 4 refused, -1 never ran. value: the result (JSON)."""

    def __init__(self, rc, b, value=None, exc="", msg="", out="", err=""):
        self.rc, self.value, self.exc, self.msg, self.out, self.err = rc, value, exc, msg, out, err
        self.calls = calls(b)

    def brief(self):
        return "rc=%s %s %r stdout=%r calls=%d" % (self.rc, self.exc, (self.msg or self.err)[:140], self.out[:40], len(self.calls))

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
        rc = 2 if (BV is not None and isinstance(e, BV)) else 3 if (CO is not None and isinstance(e, CO)) else \
            4 if (RF is not None and isinstance(e, RF)) else 1
        return Res(rc, b, exc=type(e).__name__, msg=str(e))


def call_cli(b, op, kw):
    args = []
    for k, v in kw.items():
        args += ["--" + k.replace("_", "-"), str(v)]
    r = subprocess.run([sys.executable, "-I", os.path.join(SCHED, "forge.py"), "--repo", SPEC[b]] + op.split(" ", 1) + args,
                       capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
    try:
        v = json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        v = None
    return Res(r.returncode, b, value=v, out=r.stdout, err=r.stderr)


def call(b, mode, op, kw):
    return (call_py if mode == "py" else call_cli)(b, op, kw)


def ok_result(res, mode):
    why = []
    if res.rc != 0 or res.exc == "AttributeError":
        why.append("failed: %s" % res.brief())
    if mode == "cli" and res.rc == 0 and not res.out.strip():
        why.append("no JSON on stdout")
    return why


def cap_off(res, mode, backend, capability):
    why = []
    if res.rc != 3 or res.exc == "AttributeError":
        return ["not a capability refusal (exit 3): %s" % res.brief()]
    if "forge %s lacks %s" % (backend, capability) not in res.text:
        why.append("the message is not `forge %s lacks %s`: %r" % (backend, capability, res.text[:140]))
    if mode == "cli" and res.out.strip():
        why.append("stdout not empty: %r" % res.out[:60])
    return why


def rows_of(v):
    """commit statuses' rows: a list, or an object {"statuses": [...]}; None when it is neither."""
    if isinstance(v, dict) and isinstance(v.get("statuses"), list):
        v = v["statuses"]
    return v if isinstance(v, list) and all(isinstance(r, dict) for r in v) else None


def row_why(r, want, label):
    why = []
    for k in KEYS:
        if r.get(k, "<MISSING>") != want[k]:
            why.append("%s %s is %r, want %r" % (label, k, r.get(k, "<MISSING>"), want[k]))
    return why


def statuses_of(b, mode, sha):
    res = call(b, mode, "commit statuses", {"sha": sha})
    return res, (rows_of(res.value) if res.rc == 0 else None)


# ---- G14-AC-3: commit status -----------------------------------------------------------------------------------------------
def status_set_case(b, mode, sha, context, state, description):
    name = "G14-AC-3: %s commit status --sha <%s> --context %s --state %s sets one status and prints it, read back by commit statuses, %s" % (
        mode, "a commit with statuses" if sha == SHA_S else "a commit with none", context, state, b)
    setup(b)
    want = {"context": context, "state": state, "description": description, "created_at": TIME, "creator": NBOT}
    res = call(b, mode, "commit status", {"sha": sha, "context": context, "state": state, "description": description})
    why = ok_result(res, mode)
    if res.rc == 0:
        if not isinstance(res.value, dict):
            why.append("the result is not an object: %r" % (res.value,))
        else:
            why += row_why(res.value, want, "result")
    res2, rows = statuses_of(b, mode, sha)
    got = {r.get("context"): r for r in rows or []}
    if rows is None:
        why.append("commit statuses gives no list afterwards: %s" % res2.brief())
    elif context not in got:
        why.append("commit statuses does not give the context %s afterwards" % context)
    else:
        why += row_why(got[context], want, "commit statuses")
    if b == "github":
        ws = writes(res)
        if len(ws) != 1 or ws[0].get("method") != "POST" or not gpath(ws[0]).endswith("statuses/" + sha) or \
                "commits/" in gpath(ws[0]):
            why.append("want one POST to statuses/<sha>, got %r" % ([(c.get("method"), c.get("path")) for c in ws],))
        else:
            body = ws[0].get("body") or {}
            for k, v in (("state", state), ("context", context), ("description", description)):
                if body.get(k) != v:
                    why.append("the POST body %s is %r, want %r" % (k, body.get(k), v))
    report(not why, name, "; ".join(why))


def statuses_case(b, mode):
    name = "G14-AC-3: %s commit statuses gives the latest status of each context over every page, with its own creator, %s" % (mode, b)
    setup(b)
    res, rows = statuses_of(b, mode, SHA_S)
    why = ok_result(res, mode)
    if res.rc == 0:
        if rows is None:
            why.append("not a list of statuses: %r" % (str(res.value)[:120],))
        else:
            ctx = sorted(r.get("context") for r in rows)
            if ctx != sorted(LATEST):
                why.append("the contexts are %r, want one row each of %r" % (ctx, sorted(LATEST)))
            for r in rows:
                if r.get("context") in LATEST:
                    why += row_why(r, LATEST[r["context"]], r["context"])
    if b == "github" and any(gpath(c).endswith("/status") for c in res.calls):
        why.append("the combined status (no creator) was read")
    report(not why, name, "; ".join(why[:6]))
    setup(b)
    res, rows = statuses_of(b, mode, SHA_E)
    why = ok_result(res, mode)
    if res.rc == 0 and rows != []:
        why.append("a commit without statuses gives %r, want an empty list" % (res.value,))
    report(not why, "G14-AC-3: %s commit statuses of a commit without statuses is an empty list, %s" % (mode, b), "; ".join(why))


def status_forbidden_case(b, mode):
    if b == "github":
        name = "G14-AC-4: %s commit status refused by the forge with 403, github: exit 3 `forge github lacks commit_status`, nothing changed, no result" % mode
        setup(b, status_forbidden=True)
    else:
        name = "G14-AC-4: %s commit status on a fake forge without the commit_status capability: exit 3 `forge fake lacks commit_status`, nothing changed, no result" % mode
        setup(b, caps=False)
    before = snap(b)
    res = call(b, mode, "commit status", {"sha": SHA_E, "context": "noodlebot/auto-gate", "state": "pending", "description": "d"})
    why = cap_off(res, mode, b, "commit_status")
    if res.rc == 3 and res.value is not None:
        why.append("a result was given: %r" % (res.value,))
    if snap(b) != before:
        why.append("the world changed")
    if b == "github" and len(writes(res)) > 1:
        why.append("more than the one refused call was sent")
    report(not why, name, "; ".join(why))


# ---- G14-AC-3: branch protection ---------------------------------------------------------------------------------------------
def checks_want(app_of):
    """app_of: the value of `app` for the checks whose rule names an App (1001 and 2002) given as {id: value}."""
    out = []
    for ctx, iid in (("noodlebot/auto-gate", 1001), ("ci/build", None), ("ci/test", 2002)):
        out.append({"context": ctx, "app_id": iid, "app": app_of.get(iid) if iid is not None else None})
    return sorted(out, key=lambda c: c["context"])


def bp_case(b, mode, label, app=None, **forge_edit):
    """branch protection of main: `app` the --app slug (None: not given); the other arguments set the world (forge_edit) and, as
    `want`, what is expected."""
    want = forge_edit.pop("want")
    name = "G14-AC-3: %s branch protection %s, %s" % (mode, label, b)
    setup(b, **forge_edit)
    before = snap(b)
    kw = {"branch": "main"}
    if app is not None:
        kw["app"] = app
    res = call(b, mode, "branch protection", kw)
    why = ok_result(res, mode)
    if res.rc == 0:
        v = res.value
        if not isinstance(v, dict) or set(v) != set(want):
            why.append("the result's keys are %r, want %r" % (sorted(v) if isinstance(v, dict) else v, sorted(want)))
        else:
            for k in want:
                got = v[k]
                if k == "required_checks" and isinstance(got, list):
                    got = sorted(got, key=lambda c: str(c.get("context")) if isinstance(c, dict) else "")
                if got != want[k]:
                    why.append("%s is %r, want %r" % (k, got, want[k]))
    if snap(b) != before:
        why.append("the world changed")
    if b == "github":
        if writes(res):
            why.append("a write was sent")
        apps_calls = [c for c in res.calls if gpath(c).startswith("apps/")]
        if app is None and apps_calls:
            why.append("an App was read without --app")
        if app is not None and "rules" not in forge_edit.get("forbidden", []) and [gpath(c) for c in apps_calls] != ["apps/" + app]:
            why.append("want one read of apps/%s, got %r" % (app, [gpath(c) for c in apps_calls]))
        if not any(gpath(c) == "repos/acme/widgets/rules/branches/main" for c in res.calls):
            why.append("the branch's rules (rules/branches/main) were not read")
    report(not why, name, "; ".join(why))


def full(app_of, **kw):
    out = {"required_checks": checks_want(app_of), "required_approvals": 2, "dismiss_stale": True, "allow_auto_merge": True,
           "allow_squash_merge": True}
    out.update(kw)
    return out


def bp_all(b, mode):
    bp_case(b, mode, "--app n00dl3b0t: each check's app_id, the slug for the check of that App, null for another App and any source, "
            "the approvals, dismissal and the repository's settings", app="n00dl3b0t", want=full({1001: "n00dl3b0t"}))
    bp_case(b, mode, "without --app: app null for every check, the App ids still given", want=full({}))
    bp_case(b, mode, "with the settings of a repository that allows neither auto-merge nor squash merges", allow_auto_merge=False,
            allow_squash_merge=False, app="other-app", want=full({2002: "other-app"}, allow_auto_merge=False, allow_squash_merge=False))
    bp_case(b, mode, "--app n00dl3b0t when the App's id cannot be read (403): app \"unknown\" for the checks that name an App, null for any source",
            app="n00dl3b0t", forbidden=["apps"], want=full({1001: "unknown", 2002: "unknown"}))
    bp_case(b, mode, "--app nosuch-app when the App does not exist (id cannot be read): app \"unknown\" for the checks that name an App",
            app="nosuch-app", want=full({1001: "unknown", 2002: "unknown"}))
    bp_case(b, mode, "when the rules cannot be read (403): required_checks, required_approvals and dismiss_stale are \"unknown\", the settings are read",
            forbidden=["rules"], want={"required_checks": "unknown", "required_approvals": "unknown", "dismiss_stale": "unknown",
                                       "allow_auto_merge": True, "allow_squash_merge": True})
    bp_case(b, mode, "when the repository's settings cannot be read (403): allow_auto_merge and allow_squash_merge are \"unknown\", the rules are read",
            forbidden=["settings"], app="n00dl3b0t", want=full({1001: "n00dl3b0t"}, allow_auto_merge="unknown", allow_squash_merge="unknown"))


# ---- G14-AC-4: the reviewer profile refuses the six operations ------------------------------------------------------------------
SIX = (("pr auto-merge", {"number": 5, "head": "5" * 40}), ("pr auto-merge-off", {"number": 6}),
       ("commit status", {"sha": SHA_E, "context": "ci/x", "state": "success", "description": "d"}),
       ("pr files", {"number": 5}), ("commit statuses", {"sha": SHA_S}), ("branch protection", {"branch": "main", "app": "n00dl3b0t"}))
PROFILE_KEYS = ("NOODLEBOT_FORGE_PROFILE", "NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT", "NOODLEBOT_FORGE_REVIEWER_LOGIN",
                "NOODLEBOT_FORGE_TOKEN_SCRIPT", "GH_TOKEN")


def reviewer_env():
    tok = os.path.join(WORK, "tok-rev")
    login = os.path.join(WORK, "reviewer-login")
    with open(tok, "w") as f:
        f.write("#!/bin/sh\necho ghs_G14reviewer0marker\n")
    os.chmod(tok, 0o755)
    with open(login, "w") as f:
        f.write("rev-app[bot]\n")
    return {"NOODLEBOT_FORGE_PROFILE": "reviewer", "NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT": tok, "NOODLEBOT_FORGE_REVIEWER_LOGIN": login}


def reviewer_case(b, mode):
    setup(b)
    before = snap(b)
    env = reviewer_env()
    old = {k: os.environ.get(k) for k in PROFILE_KEYS}
    try:
        for k in PROFILE_KEYS:
            os.environ.pop(k, None)
        os.environ.update(env)
        for op, kw in SIX:
            if mode == "py" and hasattr(forge, "_LOADED"):
                forge._LOADED.clear()
            res = call(b, mode, op, kw)
            why = []
            if res.rc != 4 or res.exc == "AttributeError":
                why.append("not refused (exit 4): %s" % res.brief())
            else:
                if " ".join(("reviewer profile refuses %s" % op).split()) not in " ".join(res.text.split()):
                    why.append("the message lacks `reviewer profile refuses %s`: %r" % (op, res.text[:120]))
                if mode == "cli" and res.out.strip():
                    why.append("stdout not empty: %r" % res.out[:60])
            if res.calls:
                why.append("%d call(s) were sent, want none" % len(res.calls))
            if snap(b) != before:
                why.append("the world changed")
            report(not why, "G14-AC-4: %s `%s` under the reviewer profile exits 4 `reviewer profile refuses %s`, no call sent, world unchanged, %s" % (
                mode, op, op, b), "; ".join(why))
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


def ac3():
    for b in BACKENDS:
        for mode in MODES:
            section(status_set_case, b, mode, SHA_E, "noodlebot/auto-gate", "pending", "waiting for the gate")
            section(status_set_case, b, mode, SHA_S, "ci/build", "failure", "the build broke")
            section(statuses_case, b, mode)
            section(bp_all, b, mode)


def ac4():
    for b in BACKENDS:
        for mode in MODES:
            section(status_forbidden_case, b, mode)
            section(reviewer_case, b, mode)


def main():
    section(ac3)
    section(ac4)
    print("DONE")


main()
