#!/usr/bin/env python3
"""The cases of scheduler/forge-g14.test.sh, slice 3: G14-AC-5 (the forms of the arguments of the gate's operations, checked by
forge.py before any backend is called) and G14-AC-7 (what a session's CLI, scheduler/forge-cli.sh, refuses). Run beside g14.py.

  g14d.py <workdir> <git>    run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

<workdir> is made as g14.py's is (bin/gh: the emulator fakegh.py recording each call in <state>/calls.jsonl; the GitHub backend over it,
state <workdir>/gh-state, repository acme/widgets; the fake forge over <workdir>/fake-state, its calls recorded by fake.py in
<workdir>/fake-calls.jsonl, $FAKE_FORGE_CALLS). This file does not import g14.py (that file runs its cases at import): the helpers are
repeated here. Everything here is about WHERE a value is refused, not about a backend: BadValue is raised by forge.py's `_check`
(forge._CHECKS) before the backend is touched, so the cases run the Python interface against both backends (the GitHub one proving
that no call reaches the emulator), and the CLI against the fake forge (against the GitHub one with the first bad value only), and
the boundary values that must NOT be refused only through the interface on the fake forge. No sweep of every combination.
This file does not pin the order of BadValue against the capability check (the spec gives none), nor the existing operations' forms.

G14-AC-5 (one PASS/FAIL line per operation option, backend and mode, over a list of values; a failure names the values):
  --sha (commit status, commit statuses), --head (pr auto-merge): 7 to 40 hex characters; refused: 6 and 41 characters, a non-hex
      character, empty, a trailing newline.   --context (commit status): [A-Za-z0-9._/-]{1,100}; refused: 101 characters, empty, a
      space, a colon, a newline, a non-ASCII letter.   --state: success|failure|pending|error; refused: other words, another case,
      empty, a trailing space.   --description: at most 140 characters, no control character; refused: 141 characters, a tab, a
      newline, DEL, a unit separator (and NUL through the interface).   --app (branch protection): [a-z0-9][a-z0-9-]{0,99}; refused:
      101 characters, an upper-case letter, a leading '-', empty, '_', '.', a space.   --branch (branch protection): forge._branch's
      form (as `branch push` takes it); refused: a leading '-', '..', a '.lock' suffix, '@', 'HEAD', empty, a space, '/.x', a trailing
      '.', an empty segment.
  A refused value: the interface raises forge.BadValue naming `--<option>`; the CLI exits 2 with ONE stderr line naming `--<option>`
  and nothing on stdout; no call reaches either backend and the fake world does not change. A value in the form is not refused (the
  call may fail or succeed for other reasons, but not with BadValue / exit 2).

G14-AC-7 (the session mark): scheduler/forge-cli.sh (`sh forge-cli.sh --repo SPEC ...`; no token script, HOME scratch) refuses `pr
auto-merge` and `commit status --context noodlebot/auto-gate` with exit 4, stderr `session refuses <op>`, no call sent, the fake world
unchanged, whether the caller left NOODLEBOT_FORGE_SESSION unset, set it to 0, to "" or to another word (the CLI sets it to 1); through
it `commit status --context ci/x` and `pr auto-merge-off` work (exit 0, a JSON result). `python3 -I forge.py` called directly without
the mark (as the loop calls it) does all four. With NOODLEBOT_FORGE_SESSION=1 set for forge.py itself, the two are refused the same way
(the mark is what forge.py reads; the order against argument checking is not pinned).

THE SHAPES THIS FILE ASSUMES OF THE FAKE WORLD: those of g14.py's and g14b.py's headers: the fixture's PR 5 (open, head 5*40, auto-merge
off, not yet mergeable) and PR 6 (auto-merge on by noodlebot[bot]); forge.json "capabilities" naming auto_merge and commit_status.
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


# ---- G14-AC-5 ------------------------------------------------------------------------------------------------------------------
H = lambda n: "a" * n  # noqa: E731
SHA_BAD = [H(6), H(41), "g" * 7, "", H(39) + "z", "abcdef1\n"]  # the CLI runs the first CLI_N[option] values
SHA_GOOD = [H(7), H(40), "0123456"]
CTX_BAD = ["c" * 101, "a b", "ci/x\n", "", "ci:x", "café"]
CTX_GOOD = ["c" * 100, "ci/x", "a.b_c-d/e", "noodlebot/auto-gate"]
STATE_BAD = ["done", "SUCCESS", "", "success "]
STATE_GOOD = ["success", "failure", "pending", "error"]
DESC_BAD = ["d" * 141, "a\tb", "a\nb", "a\x7fb", "a\x1fb", "é" * 141, "a\x00b"]
DESC_GOOD = ["d" * 140, "ok", "waiting for the gate", "é" * 140]
APP_BAD = ["a" * 101, "N00dl3b0t", "-abc", "", "a_b", "a.b", "a b"]
CLI_N = {"sha": 3, "head": 3, "context": 3, "state": 2, "description": 4, "app": 3, "branch": 5}
APP_GOOD = ["a" * 100, "n00dl3b0t", "0abc", "a-b"]
BR_BAD = ["-x", "a..b", "x.lock", "@", "HEAD", "", "a b", "a/.b", "main.", "a//b"]
BR_GOOD = ["main", "feature/x-1.2"]
BASE = {
    "commit status": {"sha": SHA5, "context": "ci/x", "state": "success", "description": "ok"},
    "commit statuses": {"sha": SHA5},
    "branch protection": {"branch": "main", "app": "n00dl3b0t"},
    "pr auto-merge": {"number": 5, "head": SHA5},
}
FORMS = [  # (op, option, bad values, good values)
    ("commit status", "sha", SHA_BAD, SHA_GOOD), ("commit status", "context", CTX_BAD, CTX_GOOD),
    ("commit status", "state", STATE_BAD, STATE_GOOD), ("commit status", "description", DESC_BAD, DESC_GOOD),
    ("commit statuses", "sha", SHA_BAD, SHA_GOOD), ("branch protection", "app", APP_BAD, APP_GOOD),
    ("branch protection", "branch", BR_BAD, BR_GOOD), ("pr auto-merge", "head", SHA_BAD, SHA_GOOD),
]


def show(v):
    return repr(v if len(v) < 12 else "<%d chars %r...>" % (len(v), v[:6]))


def refused_why(res, mode, option):
    why = []
    if res.rc != 2 or res.exc == "AttributeError":
        return ["not a rejected value (%s): %s" % ("BadValue" if mode == "py" else "exit 2", res.brief())]
    if mode == "py" and res.exc != "BadValue":
        why.append("raised %s, want BadValue" % res.exc)
    if "--" + option.replace("_", "-") not in res.text:
        why.append("the message does not name --%s: %r" % (option, res.text[:100]))
    if mode == "cli":
        lines = [l for l in res.err.splitlines() if l.strip()]
        if len(lines) != 1:
            why.append("%d stderr lines, want one" % len(lines))
        if res.out.strip():
            why.append("stdout not empty: %r" % res.out[:40])
    return why


def bad_case(b, mode, op, option, values):
    setup(b)
    before = snap(b)
    bad = []
    for v in values:
        if mode == "cli" and "\x00" in v:
            continue  # an argument cannot hold NUL
        reset_calls(b)
        kw = dict(BASE[op], **{option: v})
        res = call_py(b, op, kw) if mode == "py" else call_cli(b, op, kw)
        why = refused_why(res, mode, option)
        if res.calls:
            why.append("%d call(s) reached the backend: %s" % (len(res.calls), json.dumps(res.calls[0])[:80]))
        if snap(b) != before:
            why.append("the world changed")
            before = snap(b)
        if why:
            bad.append("%s: %s" % (show(v), "; ".join(why)))
    report(not bad, "G14-AC-5: %s `%s` with a --%s outside its form: BadValue / exit 2 naming the option, no call to the %s backend" % (
        mode, op, option.replace("_", "-"), b), " | ".join(bad))


def good_case(op, option, values):
    b = "fake"
    setup(b)
    bad = []
    for v in values:
        res = call_py(b, op, dict(BASE[op], **{option: v}))
        if res.rc == 2 or res.exc == "AttributeError":
            bad.append("%s refused: %s" % (show(v), res.brief()))
    report(not bad, "G14-AC-5: py `%s` with a --%s in its form (the limits included) is not refused as a bad value" % (
        op, option.replace("_", "-")), " | ".join(bad))


def ac5():
    for op, option, bads, goods in FORMS:
        for b in BACKENDS:
            section(bad_case, b, "py", op, option, bads)
        section(bad_case, "fake", "cli", op, option, bads[:CLI_N[option]])
        section(bad_case, "github", "cli", op, option, bads[:1])
        section(good_case, op, option, goods)


# ---- G14-AC-7 ------------------------------------------------------------------------------------------------------------------
GATE = {"commit status": {"sha": SHA5, "context": "noodlebot/auto-gate", "state": "pending", "description": "waiting"}}
STATUS_OTHER = {"sha": SHA5, "context": "ci/x", "state": "success", "description": "ok"}
AUTO_ON = {"number": 5, "head": SHA5}


def cli_sh(b, op, kw, mark):
    """forge-cli.sh as a session runs it: no token script, NOODLEBOT_FORGE_SESSION as the caller set it (None: unset)."""
    env = {} if mark is None else {"NOODLEBOT_FORGE_SESSION": mark}
    return run(b, ["sh", FORGE_CLI, "--repo", SPEC[b]] + op.split(" ", 1) + cli_args(kw), env)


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


def session_refusals(b):
    for label, op, kw in (("pr auto-merge", "pr auto-merge", AUTO_ON),
                          ("commit status --context noodlebot/auto-gate", "commit status", GATE["commit status"])):
        for mark in ((None, "0", "", "banana") if b == "fake" else (None,)):  # the mark is the CLI's, not a backend's: one on GitHub
            setup(b)
            before = snap(b)
            res = cli_sh(b, op, kw, mark)
            report(not (why := refused_session(res, op, before, b)),
                   "G14-AC-7: forge-cli.sh `%s` with NOODLEBOT_FORGE_SESSION %s exits 4 `session refuses %s`, no call sent, world unchanged, %s" % (
                       label, "unset" if mark is None else "set to %r" % mark, op, b), "; ".join(why))


def session_works(b):
    for mark in ((None, "0") if b == "fake" else (None,)):
        setup(b)
        res = cli_sh(b, "commit status", STATUS_OTHER, mark)
        why = []
        if res.rc != 0 or not isinstance(res.value, dict) or res.value.get("context") != "ci/x" or res.value.get("state") != "success":
            why.append("commit status ci/x: %s %r" % (res.brief(), res.out[:80]))
        setup(b)
        res = cli_sh(b, "pr auto-merge-off", {"number": 6}, mark)
        if res.rc != 0 or res.value != {"number": 6, "auto_merge": None}:
            why.append("pr auto-merge-off: %s %r" % (res.brief(), res.out[:80]))
        report(not why, "G14-AC-7: forge-cli.sh `commit status --context ci/x` and `pr auto-merge-off` work, NOODLEBOT_FORGE_SESSION %s, %s" % (
            "unset" if mark is None else "set to %r" % mark, b), "; ".join(why))


def direct_works(b):
    setup(b)
    why = []
    res = call_cli(b, "pr auto-merge", AUTO_ON)
    am = res.value.get("auto_merge") if isinstance(res.value, dict) else None
    if res.rc != 0 or not isinstance(am, dict) or am.get("method") != "squash":
        why.append("pr auto-merge: %s %r" % (res.brief(), res.out[:80]))
    res = call_cli(b, "pr auto-merge-off", {"number": 5})
    if res.rc != 0 or res.value != {"number": 5, "auto_merge": None}:
        why.append("pr auto-merge-off: %s %r" % (res.brief(), res.out[:80]))
    for kw in (GATE["commit status"], STATUS_OTHER):
        res = call_cli(b, "commit status", kw)
        if res.rc != 0 or not isinstance(res.value, dict) or res.value.get("context") != kw["context"]:
            why.append("commit status %s: %s %r" % (kw["context"], res.brief(), res.out[:80]))
    report(not why, "G14-AC-7: python3 -I forge.py called directly (no mark) does pr auto-merge, pr auto-merge-off and commit status for "
           "noodlebot/auto-gate and ci/x, %s" % b, "; ".join(why))


def direct_with_mark(b):
    for label, op, kw in (("pr auto-merge", "pr auto-merge", AUTO_ON),
                          ("commit status --context noodlebot/auto-gate", "commit status", GATE["commit status"])):
        setup(b)
        before = snap(b)
        res = call_cli(b, op, kw, {"NOODLEBOT_FORGE_SESSION": "1"})
        report(not (why := refused_session(res, op, before, b)),
               "G14-AC-7: forge.py with NOODLEBOT_FORGE_SESSION=1 refuses `%s`: exit 4 `session refuses %s`, no call sent, %s" % (label, op, b),
               "; ".join(why))


def ac7():
    for b in BACKENDS:
        section(session_refusals, b)
        section(session_works, b)
    section(direct_works, "fake")  # forge.py's own refusal and the loop's calls do not depend on the backend
    section(direct_with_mark, "fake")


def main():
    section(ac5)
    section(ac7)
    print("DONE")


main()
