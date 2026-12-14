#!/usr/bin/env python3
"""The cases of scheduler/forge-g14.test.sh, the slice 3 fix: G14-AC-7, the session's refusal of `commit status` for the gate's context
covers the context in ANY letter case (the context form [A-Za-z0-9._/-]{1,100} allows upper case, and GitHub's commit-status context is
case-insensitive, so `Noodlebot/Auto-Gate` would set the gate's own status). Run beside g14.py.

  g14f.py <workdir> <git>    run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

<workdir> is made as g14d.py's is (its helpers are repeated here, not imported). Through forge-cli.sh (the session mark set by the CLI)
`commit status` with `Noodlebot/Auto-Gate`, `NOODLEBOT/AUTO-GATE` or `noodlebot/AUTO-gate` exits 4, stderr `session refuses commit
status`, no call sent, the fake world unchanged (the fake forge for every variant, the GitHub backend for one: no gh call recorded);
`ci/x`, `noodlebot/auto-gat`, `noodlebot//auto-gate` and `./noodlebot/auto-gate` still work through it; `python3 -I forge.py` called
directly (no mark) does the case variants like any context. Same fake-world shapes as g14d.py.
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

os.environ["FAKE_GH_DIR"] = GH_STATE
os.environ["FAKE_FORGE_CALLS"] = FK_CALLS
os.environ["PATH"] = os.path.join(WORK, "bin") + ":" + os.environ["PATH"]

import forge  # noqa: E402

BV = getattr(forge, "BadValue", None)
CO = getattr(forge, "CapabilityOff", None)
RF = getattr(forge, "Refused", None)
fails = 0
ALL_CAPS = ["pin", "resolve_threads", "site", "visibility", "auto_merge", "commit_status"]
SHA5 = "5" * 40
FORGE_PY = os.path.join(SCHED, "forge.py")
FORGE_CLI = os.path.join(SCHED, "forge-cli.sh")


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


def setup(b):
    shutil.rmtree(STATE[b], ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "fixture"), STATE[b])
    reset_calls(b)
    fj = get(b, "forge")
    fj["capabilities"] = ALL_CAPS
    put(b, "forge", fj)
    prs = get(b, "prs")
    for p in prs:
        if p["number"] == 5:
            p.update(auto_merge=None, labels=[])
        if p["number"] == 6:
            p.update(auto_merge={"method": "squash", "enabled_by": "noodlebot[bot]"}, labels=[])
    put(b, "prs", prs)


def reset_calls(b):
    for p in (FK_CALLS, os.path.join(GH_STATE, "calls.jsonl")):
        if os.path.exists(p):
            os.remove(p)


def snap(b):
    out = {}
    for n in sorted(os.listdir(STATE[b])):
        p = os.path.join(STATE[b], n)
        if n.endswith(".json") and os.path.isfile(p):
            out[n] = open(p, "rb").read()
    return out


def calls(b):
    p = os.path.join(GH_STATE, "calls.jsonl") if b == "github" else FK_CALLS
    return [json.loads(l) for l in open(p) if l.strip()] if os.path.exists(p) else []


class Res:
    """rc: 0 done, 1 a failed call, 2 a rejected value, 3 a capability off, 4 refused, -1 never ran."""

    def __init__(self, rc, b, value=None, exc="", msg="", out="", err=""):
        self.rc, self.value, self.exc, self.msg, self.out, self.err = rc, value, exc, msg, out, err
        self.calls = calls(b)

    def brief(self):
        return "rc=%s %s %r stdout=%r calls=%d" % (self.rc, self.exc, (self.msg or self.err)[:100], self.out[:40], len(self.calls))

    @property
    def text(self):
        return " ".join((self.msg if self.exc else self.err).split())


def method_of(op):
    return op.replace(" ", "_").replace("-", "_")


def call_py(b, op, kw):
    try:
        v = getattr(forge.open(SPEC[b]), method_of(op))(**kw)
        return Res(0, b, value=json.loads(json.dumps(v, default=str)))
    except BaseException as e:  # noqa: BLE001
        rc = 2 if (BV is not None and isinstance(e, BV)) else 3 if (CO is not None and isinstance(e, CO)) else \
            4 if (RF is not None and isinstance(e, RF)) else 1
        return Res(rc, b, exc=type(e).__name__, msg=str(e))


def cli_args(kw):
    return ["--%s=%s" % (k.replace("_", "-"), v) for k, v in kw.items()]  # --opt=VALUE: a value may start with '-'


def run(b, argv, env_extra=None, drop=()):
    env = {k: v for k, v in os.environ.items() if not k.startswith("NOODLEBOT_FORGE") and k not in ("GH_TOKEN",) and k not in drop}
    env.update(env_extra or {})
    r = subprocess.run(argv, capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL, env=env)
    try:
        v = json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        v = None
    return Res(r.returncode, b, value=v, out=r.stdout, err=r.stderr)


def call_cli(b, op, kw, env_extra=None):
    return run(b, [sys.executable, "-I", FORGE_PY, "--repo", SPEC[b]] + op.split(" ", 1) + cli_args(kw), env_extra)


def cli_sh(b, op, kw, mark):
    """forge-cli.sh as a session runs it: no token script, NOODLEBOT_FORGE_SESSION as the caller set it (None: unset)."""
    env = {} if mark is None else {"NOODLEBOT_FORGE_SESSION": mark}
    return run(b, ["sh", FORGE_CLI, "--repo", SPEC[b]] + op.split(" ", 1) + cli_args(kw), env)

# ---- G14-AC-7, the gate context in any letter case -----------------------------------------------------------------------------------
VARIANTS = ["Noodlebot/Auto-Gate", "NOODLEBOT/AUTO-GATE", "noodlebot/AUTO-gate"]
OTHERS = ["ci/x", "noodlebot/auto-gat", "noodlebot//auto-gate", "./noodlebot/auto-gate"]


def status_kw(context):
    return {"sha": SHA5, "context": context, "state": "pending", "description": "waiting"}


def refused_session(res, op, before, b):
    why = []
    if res.rc != 4:
        why.append("not refused (exit 4): %s" % res.brief())
    elif "session refuses %s" % op not in res.text:
        why.append("stderr lacks `session refuses %s`: %r" % (op, res.text[:100]))
    if res.out.strip():
        why.append("stdout not empty: %r" % res.out[:40])
    if res.calls:
        why.append("%d call(s) sent, want none" % len(res.calls))
    if snap(b) != before:
        why.append("the world changed")
    return why


def refusals(b, mark, contexts):
    for ctx in contexts:
        setup(b)
        before = snap(b)
        res = cli_sh(b, "commit status", status_kw(ctx), mark)
        report(not (why := refused_session(res, "commit status", before, b)),
               "G14-AC-7: forge-cli.sh `commit status --context %s` with NOODLEBOT_FORGE_SESSION %s exits 4 `session refuses commit status`, "
               "no call sent, world unchanged, %s" % (ctx, "unset" if mark is None else "set to %r" % mark, b), "; ".join(why))


def others_work(b):
    for ctx in OTHERS:
        setup(b)
        res = cli_sh(b, "commit status", status_kw(ctx), None)
        ok = res.rc == 0 and isinstance(res.value, dict) and res.value.get("context") == ctx and res.value.get("state") == "pending"
        report(ok, "G14-AC-7: forge-cli.sh `commit status --context %s` still works (exit 0, a JSON result), %s" % (ctx, b),
               "" if ok else "%s %r" % (res.brief(), res.out[:80]))


def direct_variants(b):
    setup(b)
    why = []
    for ctx in VARIANTS:
        res = call_cli(b, "commit status", status_kw(ctx))
        if res.rc != 0 or not isinstance(res.value, dict) or res.value.get("context") != ctx:
            why.append("%s: %s %r" % (ctx, res.brief(), res.out[:80]))
    report(not why, "G14-AC-7: python3 -I forge.py called directly (no mark) does `commit status` for the case variants of the gate's "
           "context like any context, %s" % b, "; ".join(why))


def main():
    section(refusals, "fake", None, VARIANTS)
    section(refusals, "fake", "0", VARIANTS[1:2])
    section(refusals, "github", None, VARIANTS[:1])
    section(others_work, "fake")
    section(direct_variants, "fake")
    print("DONE")


main()
