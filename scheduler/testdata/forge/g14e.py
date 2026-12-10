#!/usr/bin/env python3
"""The cases of scheduler/forge-g14.test.sh, the slice 2 fix: G14-AC-3, `branch protection` lists a required check once. Run beside g14b.py.

  g14e.py <workdir> <git>    run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

The world and the backends are g14b.py's (see its header: rules.json {"<branch>": [<rule>]} paged by the emulator two to a page, apps.json,
forge.json; the GitHub backend over the emulator, the fake forge over fake.py; the Python interface and the CLI). The rules of main here,
in the order the forge lists them (three pages of two):
  deletion; ruleset 1 required_status_checks [ci/build (integration_id 1001), ci/lint (any source)]; pull_request; ruleset 2
  required_status_checks [ci/build (1001), ci/test (2002)]; ruleset 3 [ci/test (1001)]; ruleset 4 [ci/lint (any source), ci/build (1001)].
THE RESULT THE CASE FIXES: required_checks holds each (context, app_id) pair once, in the order of its first appearance across the rules:
ci/build 1001, ci/lint (none), ci/test 2002, ci/test 1001 (the same context with another id is another requirement: it stays); with --app
n00dl3b0t (id 1001) the `app` of the entries of id 1001 is n00dl3b0t, null for the others.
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
APPS = {"n00dl3b0t": {"id": 1001}, "other-app": {"id": 2002}}
RULES = {"main": [
    {"type": "deletion"},
    {"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "ci/build", "integration_id": 1001}, {"context": "ci/lint"}]}},
    {"type": "pull_request", "parameters": {"required_approving_review_count": 1, "dismiss_stale_reviews_on_push": False}},
    {"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "ci/build", "integration_id": 1001}, {"context": "ci/test", "integration_id": 2002}]}},
    {"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "ci/test", "integration_id": 1001}]}},
    {"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "ci/lint"}, {"context": "ci/build", "integration_id": 1001}]}}]}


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
    put(b, "statuses", {})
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


def call(b, mode, op, kw):
    return (call_py if mode == "py" else call_cli)(b, op, kw)




def want_checks(app):
    return [{"context": c, "app_id": i, "app": (app if i == 1001 else None)}
            for c, i in (("ci/build", 1001), ("ci/lint", None), ("ci/test", 2002), ("ci/test", 1001))]


def once_case(b, mode):
    name = "G14-AC-3: %s branch protection lists a required check once (first appearance, one per context and app id), %s" % (mode, b)
    setup(b)
    put(b, "rules", RULES)
    res = call(b, mode, "branch protection", {"branch": "main", "app": "n00dl3b0t"})
    why = []
    if res.rc != 0 or res.exc == "AttributeError":
        why.append("failed: %s" % res.brief())
    elif not isinstance(res.value, dict) or res.value.get("required_checks") != want_checks("n00dl3b0t"):
        why.append("required_checks is %r, want %r" % (res.value.get("required_checks") if isinstance(res.value, dict) else res.value,
                                                       want_checks("n00dl3b0t")))
    report(not why, name, "; ".join(why))


def main():
    for b in BACKENDS:
        for mode in MODES:
            section(once_case, b, mode)
    print("DONE")


main()
