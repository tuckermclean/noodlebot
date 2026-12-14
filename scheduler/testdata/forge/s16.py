#!/usr/bin/env python3
"""The cases of scheduler/forge-s16.test.sh (S16, slice G): the forge reads `pr threads` and `ci jobs`.

  s16.py <workdir>     run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

They support S16-AC-5 (the reviewer's thread handling reads every thread of a PR: `pr threads`) and S16-AC-2 (ci.json lists the jobs
of a run without reading their logs: `ci jobs`). <workdir> holds what forge-s16.test.sh made: bin/gh (the emulator
testdata/forge/fakegh.py, recording each call in <state>/calls.jsonl). The GitHub backend runs over the emulator (state
<workdir>/gh-state, repository acme/widgets), the fake forge over <workdir>/fake-state (its calls are recorded by fake.py in
<workdir>/fake-calls.jsonl, $FAKE_FORGE_CALLS). Each backend is driven through the Python interface and through the CLI. The helpers
are copied from g12.py / g12p.py (this file imports neither). GH_TOKEN and NOODLEBOT_FORGE* are unset by the caller; HOME is scratch.

THE OPERATIONS (the spec's words; both backends, Python interface and CLI):
  forge.pr_threads(number=)   CLI: pr threads --number N. A list, in the forge's order and every page, of
                              {"id": <thread node id>, "resolved": bool, "resolved_by": <login or null>, "comments": [<comment database ids, int>]}
                              (exactly these four keys). Read-only. No capability. A PR number with no thread gives [].
  forge.ci_jobs(run=, attempt=None)   CLI: ci jobs --run N [--attempt N]. A list, in the same order as `ci logs`, of
                              {"id", "name", "conclusion", "html_url"} (exactly these four keys: no "log"), the same jobs and html_url as
                              `ci logs` gives, with NO request for a log (on the GitHub backend no recorded call has a /logs path; the
                              fake forge's recorded calls hold no ci_logs), so a job whose log is gone or refused is still listed.
                              An unknown run, or an attempt the run has not, is a failed call (ForgeError, exit 1). No capability.
THE SHAPES THIS FILE ASSUMES OF THE FAKE WORLD (world.py, the state folder, served by fake.py and fakegh.py; fixtures are copied from
fixture/ and edited by setup() below, which is the only place a case's state is made):
  threads.json      {"<pr number>": [{"id", "resolved", "comments": [comment ids], "resolved_by": <login>}]} ("resolved_by" is optional;
                    absent = nobody resolved it = null). The comment ids are given as they are: a comment need not be in line_comments.json.
                    A PR number with no entry has no thread. `pr threads` gives them in the file's order.
  GitHub emulator   POST graphql with a query that selects `reviewThreads` of the pull request (variables name its number; no mutation)
                    answers {"data": {"repository": {"pullRequest": {"reviewThreads": {"pageInfo": {"hasNextPage", "endCursor"},
                    "nodes": [{"id", "isResolved", "resolvedBy": {"__typename", "login"} or null, "comments": {"pageInfo"?, "nodes":
                    [{"databaseId"}]}}]}}}}}} from threads.json; as GitHub's GraphQL gives an Actor's login, a resolved_by that ends in
                    `[bot]` is {"__typename": "Bot", "login": <without the suffix>} and any other {"__typename": "User", ...}: the
                    backend gives a bot back with the suffix (`rev-app[bot]`), as a thread's author is. When forge.json holds
                    "graphql_page": N the emulator answers N threads per page (hasNextPage/endCursor, `after` continues), whatever the
                    query's `first`; the backend reads every page. Comments beyond 100 in a thread are not cut (paged or all given).
  forge.json        also "logs_gone" / "refuse_logs" (true or a list of job ids), as in world.py's G08 notes: they fail a job's log read only.
  ci_attempts.json  {"<run>": {"<attempt>": [jobs]}}: the fixture holds attempts 1 and 2 of run 9001 (jobs 7201, 7202 / 7001, 7002); the
                    run's own jobs (no --attempt) are attempt 2's. Runs 9002 and 9004 have jobs in ci_jobs.json only.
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


def put(b, name, value):
    with open(os.path.join(STATE[b], name + ".json"), "w") as f:
        json.dump(value, f)


def get(b, name, empty=None):
    p = os.path.join(STATE[b], name + ".json")
    return json.load(open(p)) if os.path.exists(p) else empty


def setup(b):
    """A fresh state for backend b: the fixture (PRs 4 to 7, runs 9001 to 9005 with their jobs and attempts) and no recorded call."""
    shutil.rmtree(STATE[b], ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "fixture"), STATE[b])
    if os.path.exists(FK_CALLS):
        os.remove(FK_CALLS)
    f = get(b, "forge")
    f["capabilities"] = list(forge.CAPABILITIES)  # `ci logs` (the reference of the `ci jobs` cases) needs ci_logs
    put(b, "forge", f)


def calls(b):
    p = os.path.join(GH_STATE, "calls.jsonl") if b == "github" else FK_CALLS
    return [json.loads(l) for l in open(p) if l.strip()] if os.path.exists(p) else []


def snap(b):
    out = {}
    for n in sorted(os.listdir(STATE[b])):
        p = os.path.join(STATE[b], n)
        if n.endswith(".json") and os.path.isfile(p) and n != "calls.jsonl":
            out[n] = open(p, "rb").read()
    return out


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
    if res.rc != 0:
        why.append("failed: %s" % res.brief())
    if mode == "cli" and res.rc == 0 and not res.out.strip():
        why.append("no JSON on stdout")
    return why


def failed_call(res, mode, mention):
    """A failed call (exit 1, never BadValue / exit 2 / a missing operation): nothing on stdout, a message that names one of `mention`."""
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


def sent_writes(b, res):
    """The writes among the recorded calls: GitHub: a POST/PUT/PATCH/DELETE (a graphql call without `mutation` is a read); the fake
    forge: a call of an operation that is not one of the two reads."""
    if b == "github":
        return [c for c in res.calls if c.get("method") in ("POST", "PUT", "PATCH", "DELETE")
                and not (c.get("path") == "graphql" and "mutation" not in json.dumps(c.get("body")))]
    return [c for c in res.calls if c.get("op") not in ("pr_threads", "ci_jobs")]


# ---- pr threads (S16-AC-5) ------------------------------------------------------------------------------------------------
REV = "rev-app[bot]"
# PR 5: five threads in the forge's order: unresolved, resolved by a user, resolved by a bot, resolved with nobody named, unresolved
T5 = [{"id": "PRRT_s5a", "resolved": False, "comments": [801, 802]},
      {"id": "PRRT_s5b", "resolved": True, "resolved_by": "acme", "comments": [803]},
      {"id": "PRRT_s5c", "resolved": True, "resolved_by": REV, "comments": [804, 805, 806]},
      {"id": "PRRT_s5d", "resolved": True, "comments": [807]},
      {"id": "PRRT_s5e", "resolved": False, "comments": [808]}]
T6 = [{"id": "PRRT_s6a", "resolved": False, "comments": [809]}]
BIG = {"id": "PRRT_s7big", "resolved": False, "comments": list(range(1000, 1130))}  # 130 comments: more than a page of 100
WANT_KEYS = {"id", "resolved", "resolved_by", "comments"}


def want_threads(lst):
    return [{"id": t["id"], "resolved": t["resolved"], "resolved_by": t.get("resolved_by"), "comments": t["comments"]} for t in lst]


def tsetup(b, page=None, extra=None):
    setup(b)
    th = {"5": T5, "6": T6}
    th.update(extra or {})
    put(b, "threads", th)
    if page is not None:
        f = get(b, "forge")
        f["graphql_page"] = page
        put(b, "forge", f)


def thread_why(res, mode, want):
    why = ok_result(res, mode)
    v = res.value
    if res.rc == 0:
        if not isinstance(v, list):
            why.append("not a list: %r" % (v,))
        elif v != want:
            bad = [("%s" % (x.get("id") if isinstance(x, dict) else x)) for x in v if x not in want] or "order or length"
            why.append("%d threads, want %d (differs at %s): %r" % (len(v), len(want), bad, str(v)[:200]))
        elif not all(set(t) == WANT_KEYS for t in v):
            why.append("keys %r" % sorted(set().union(*[set(t) for t in v])))
        elif not all(type(c) is int for t in v for c in t["comments"]):
            why.append("a comment id is not an int")
    return why


def pr_threads_list():
    ac = "S16-AC-5"
    for b in BACKENDS:
        for mode in MODES:
            tsetup(b)
            res = call(b, mode, "pr threads", {"number": 5})
            report(not thread_why(res, mode, want_threads(T5)),
                   "%s: %s pr threads lists each thread's id, resolved, resolved_by (null, a login, a bot's login with [bot]) and comment ids, %s" % (
                       ac, mode, b), "; ".join(thread_why(res, mode, want_threads(T5))))
            tsetup(b)
            res = call(b, mode, "pr threads", {"number": 6})
            report(not thread_why(res, mode, want_threads(T6)), "%s: %s pr threads gives only the given PR's threads, %s" % (ac, mode, b),
                   "; ".join(thread_why(res, mode, want_threads(T6))))
            tsetup(b)
            res = call(b, mode, "pr threads", {"number": 4})
            report(not thread_why(res, mode, []), "%s: %s pr threads of a PR with no thread (and of an unknown number) gives [], %s" % (ac, mode, b),
                   "; ".join(thread_why(res, mode, [])))
            if b == "fake":  # the fake forge does no PR check; GitHub's answer for a PR it does not hold is its own
                tsetup(b)
                res = call(b, mode, "pr threads", {"number": 9999})
                report(not thread_why(res, mode, []), "%s: %s pr threads of a PR number the forge does not hold gives [], %s" % (ac, mode, b),
                       "; ".join(thread_why(res, mode, [])))


def pr_threads_pages():
    ac = "S16-AC-5"
    for b in BACKENDS:
        for mode in MODES:
            for page in (1, 2):
                tsetup(b, page=page)
                res = call(b, mode, "pr threads", {"number": 5})
                why = thread_why(res, mode, want_threads(T5))
                if b == "github" and res.rc == 0:
                    n = len([c for c in res.calls if c.get("path") == "graphql" and "reviewThreads" in json.dumps(c.get("body"))])
                    want = -(-len(T5) // page)
                    if n < want:
                        why.append("%d reviewThreads request(s), want at least %d (one per page of %d)" % (n, want, page))
                report(not why, "%s: %s pr threads reads every page (forge.json graphql_page %d: %d threads), %s" % (ac, mode, page, len(T5), b),
                       "; ".join(why))
            tsetup(b, extra={"7": [BIG, {"id": "PRRT_s7b", "resolved": False, "comments": [1]}]})
            res = call(b, mode, "pr threads", {"number": 7})
            want = want_threads([BIG, {"id": "PRRT_s7b", "resolved": False, "comments": [1]}])
            why = thread_why(res, mode, want)
            report(not why, "%s: %s pr threads does not cut a thread's comments beyond 100 (130 given), %s" % (ac, mode, b), "; ".join(why))


def pr_threads_readonly():
    ac = "S16-AC-5"
    for b in BACKENDS:
        for mode in MODES:
            tsetup(b, page=2)
            before = snap(b)
            res = call(b, mode, "pr threads", {"number": 5})
            why = ok_result(res, mode)
            if res.rc == 0 and not res.calls:
                why.append("no call recorded (the backend was not asked)")
            sw = sent_writes(b, res)
            if sw:
                why.append("a write: %r" % (sw[0],))
            if snap(b) != before:
                why.append("the world changed")
            report(not why, "%s: %s pr threads is a read: nothing written, the world unchanged, %s" % (ac, mode, b), "; ".join(why))


# ---- ci jobs (S16-AC-2) ----------------------------------------------------------------------------------------------------
JOB_KEYS = {"id", "name", "conclusion", "html_url"}
FIRST_IDS = {(9001, None): [7001, 7002], (9001, 1): [7201, 7202], (9001, 2): [7001, 7002], (9002, None): [7003], (9004, None): [7101, 7102, 7103]}


def kw_of(run, attempt):
    return {"run": run} if attempt is None else {"run": run, "attempt": attempt}


def project(jobs):
    return [{k: j.get(k) for k in ("id", "name", "conclusion", "html_url")} for j in jobs]


def ci_jobs_same_as_logs():
    ac = "S16-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            for (run, att), want_ids in FIRST_IDS.items():
                setup(b)
                ref = call(b, "py", "ci logs", kw_of(run, att))
                res = call(b, mode, "ci jobs", kw_of(run, att))
                why = ok_result(res, mode)
                if ref.rc != 0:
                    why.append("(ci logs of the same call failed: %s)" % ref.brief())
                v = res.value
                if res.rc == 0 and ref.rc == 0:
                    if not isinstance(v, list) or [j.get("id") for j in v if isinstance(j, dict)] != want_ids:
                        why.append("ids %r, want %s" % ([j.get("id") for j in v if isinstance(j, dict)] if isinstance(v, list) else v, want_ids))
                    elif v != project(ref.value):
                        why.append("not ci logs' id, name, conclusion and html_url in its order: %r vs %r" % (v, project(ref.value)))
                    elif not all(set(j) == JOB_KEYS for j in v):
                        why.append("keys %r (want exactly %s)" % (sorted(set().union(*[set(j) for j in v])), sorted(JOB_KEYS)))
                    elif not all(isinstance(j["html_url"], str) and j["html_url"] for j in v):
                        why.append("an empty html_url")
                report(not why, "%s: %s ci jobs --run %d%s lists the jobs of ci logs (id, name, conclusion, html_url, same order), no log key, %s" % (
                    ac, mode, run, "" if att is None else " --attempt %d" % att, b), "; ".join(why))


def ci_jobs_no_log_request():
    ac = "S16-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            for att in (None, 1):
                setup(b)
                res = call(b, mode, "ci jobs", kw_of(9001, att))
                why = ok_result(res, mode)
                if res.rc == 0 and not res.calls:
                    why.append("no call recorded (the backend was not asked)")
                logs = [c for c in res.calls if "/logs" in (c.get("path") or "") or "/logs" in " ".join(c.get("argv") or [])] if b == "github" \
                    else [c for c in res.calls if c.get("op") == "ci_logs"]
                if logs:
                    why.append("%d request(s) for a log: %r" % (len(logs), logs[0].get("path") or logs[0].get("op")))
                if sent_writes(b, res):
                    why.append("a write: %r" % (sent_writes(b, res)[0],))
                report(not why, "%s: %s ci jobs%s asks for no job log and writes nothing, %s" % (
                    ac, mode, "" if att is None else " --attempt 1", b), "; ".join(why))


def ci_jobs_gone_logs():
    ac = "S16-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            for flag, val in (("logs_gone", True), ("refuse_logs", True), ("refuse_logs", [7002])):
                setup(b)
                f = get(b, "forge")
                f[flag] = val
                put(b, "forge", f)
                res = call(b, mode, "ci jobs", {"run": 9001})
                why = ok_result(res, mode)
                if res.rc == 0:
                    got = [j.get("id") for j in res.value] if isinstance(res.value, list) else res.value
                    if got != [7001, 7002]:
                        why.append("ids %r, want [7001, 7002]" % (got,))
                lg = call(b, "py", "ci logs", {"run": 9001})
                if lg.rc == 0:
                    why.append("ci logs of the run succeeded: the case does not hold a gone or refused log")
                report(not why, "%s: %s ci jobs still lists the jobs when forge.json has %s=%s (ci logs of the run fails), %s" % (
                    ac, mode, flag, json.dumps(val), b), "; ".join(why))


def ci_jobs_failures():
    ac = "S16-AC-2"
    for b in BACKENDS:
        for mode in MODES:
            setup(b)
            res = call(b, mode, "ci jobs", {"run": 99999})
            why = failed_call(res, mode, ["99999", "not found", "Not Found"])
            report(not why, "%s: %s ci jobs of an unknown run fails the call, %s" % (ac, mode, b), "; ".join(why))
            setup(b)
            res = call(b, mode, "ci jobs", {"run": 9001, "attempt": 3})
            why = failed_call(res, mode, ["attempt", "3", "Not Found", "not found"])
            report(not why, "%s: %s ci jobs --attempt of an attempt the run has not fails the call, %s" % (ac, mode, b), "; ".join(why))
            setup(b)
            res = call(b, mode, "ci jobs", {"run": 9002, "attempt": 1})
            why = failed_call(res, mode, ["attempt", "1", "Not Found", "not found"])
            report(not why, "%s: %s ci jobs --attempt of a run with no attempts fails the call, %s" % (ac, mode, b), "; ".join(why))


def no_capability():
    ac = "S16-AC-5/S16-AC-2"
    for mode in MODES:
        for op, kw, ids in (("pr threads", {"number": 5}, [t["id"] for t in T5]), ("ci jobs", {"run": 9001}, [7001, 7002])):
            tsetup("fake")
            f = get("fake", "forge")
            f["capabilities"] = []
            put("fake", "forge", f)
            res = call("fake", mode, op, kw)
            why = ok_result(res, mode)
            if res.rc == 0 and [x.get("id") for x in res.value] != ids:
                why.append("ids %r, want %s" % ([x.get("id") for x in res.value], ids))
            report(not why, "%s: %s %s needs no capability (a forge with every capability off still answers), fake" % (ac, mode, op), "; ".join(why))


# ---- the accepted form of each argument, the registry and the README --------------------------------------------------------
BAD = [  # (operation, plain arguments, option, hostile values)
    ("pr threads", {"number": 5}, "number", ["5/../x", "x", 0, -1, "1?x=1", "../x", "a/b", ""]),
    ("ci jobs", {"run": 9001}, "run", ["9001/../x", "x", 0, -1, "1?x=1", "../x", "a/b", ""]),
    ("ci jobs", {"run": 9001, "attempt": 1}, "attempt", ["1/../x", "x", 0, -1, "1?x=1", "../x", "a/b", ""]),
]
NEW_OPS = ("pr threads", "ci jobs")


def forms():
    ac = "S16-AC-5/S16-AC-2"
    args, checks = getattr(forge, "_ARGS", {}), getattr(forge, "_CHECKS", {})
    for op in NEW_OPS:
        report(op in getattr(forge, "OPERATIONS", []), "%s: forge.OPERATIONS lists %s" % (ac, op))
    report(args.get("pr threads") == {"number": "int!"}, "%s: forge._ARGS: pr threads takes number (int!) and nothing else" % ac, repr(args.get("pr threads")))
    report(args.get("ci jobs") == {"run": "int!", "attempt": "int"}, "%s: forge._ARGS: ci jobs takes run (int!) and attempt (int)" % ac,
           repr(args.get("ci jobs")))
    cap = dict((o[0], o[1]) for o in getattr(forge, "_OPS", []))
    report(all(op in cap and cap[op] is None for op in NEW_OPS), "%s: pr threads and ci jobs need no capability" % ac)
    reads = getattr(forge, "_READS", ())
    report(all(op in reads for op in NEW_OPS), "%s: forge._READS (the reviewer profile's reads) holds pr threads and ci jobs" % ac)
    for key in (("pr threads", "number"), ("ci jobs", "run"), ("ci jobs", "attempt")):
        report(key in checks, "%s: forge._CHECKS has an accepted form for %s --%s (the sweep of G11-AC-3 reads it)" % (ac, key[0], key[1]))
    chk = checks.get(("ci jobs", "attempt"))
    ref = checks.get(("ci logs", "attempt"))
    report(chk is not None and ref is not None and all(bool(chk(v)) == bool(ref(v)) for v in [1, 2, 99, 0, -1, True, "1", None, 1.5]),
           "%s: ci jobs --attempt has ci logs --attempt's form (an int of 1 or more)" % ac)
    for key in (("pr threads", "number"), ("ci jobs", "run")):
        chk = checks.get(key)
        report(chk is not None and all(bool(chk(v)) == ok for v, ok in [(1, True), (5, True), (9001, True), (0, False), (-1, False), ("5", True), ("0", False),
                                                                      (True, False), (None, False), (1.5, False), ("5/../x", False)]),
               "%s: %s --%s accepts a positive integer (or its digits) and nothing else" % (ac, key[0], key[1]))
    r = subprocess.run([sys.executable, "-I", os.path.join(SCHED, "forge.py"), "ops"], capture_output=True, text=True, timeout=60)
    try:
        listed = json.loads(r.stdout)
    except ValueError:
        listed = []
    report(all(op in listed for op in NEW_OPS), "%s: `forge.py ops` lists pr threads and ci jobs" % ac, r.stdout[:80])
    for op, plain, opt, values in BAD:
        for b in BACKENDS:
            for mode in MODES:
                bad_ones = []
                for v in (values if mode == "py" else values[:2] + values[-2:]):  # the CLI: a few (each is a process)
                    setup(b)
                    res = call(b, mode, op, dict(plain, **{opt: v}))
                    why = bad_value(res, mode, opt)
                    if why:
                        bad_ones.append("%r: %s" % (v, why[0]))
                report(not bad_ones, "%s: %s %s --%s rejects hostile values before any call (BadValue / exit 2), %s" % (
                    ac, mode, op, opt, b), "; ".join(bad_ones[:3]))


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


def readme():
    # G04-AC-8's check (readme_check.py) for each new row: four cells, each a link to https://... or `none: capability off`
    for op in NEW_OPS:
        row = readme_row(op)
        report(row is not None and len(row) == 5, "S16-AC-5/S16-AC-2: the README's operations table has a row for `%s`" % op)
        bad = []
        for col, cell in zip(("GitHub", "GitLab", "Gitea", "Forgejo"), (row[1:] if row and len(row) == 5 else [""] * 4)):
            if not (re.search(r"\]\(https://[^)\s]+\)", cell) or cell.startswith("none: capability off")):
                bad.append("%s: %r" % (col, cell[:60]))
        report(row is not None and not bad, "S16-AC-5/S16-AC-2: the `%s` row has four filled cells, each a link to https://... or `none: capability off`" % op,
               "; ".join(bad))


# ---- the reviewer profile ---------------------------------------------------------------------------------------------------
REV_TOK = "ghs_S16reviewer0marker"
LOGIN = os.path.join(WORK, "reviewer-login")
K_PROFILE, K_RTS, K_RLOGIN, K_DTS, K_GH = ("NOODLEBOT_FORGE_PROFILE", "NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT",
                                           "NOODLEBOT_FORGE_REVIEWER_LOGIN", "NOODLEBOT_FORGE_TOKEN_SCRIPT", "GH_TOKEN")


class envs:
    """Set (a string) or unset (None) environment variables around a block."""

    def __init__(self, kv):
        self.kv = dict({k: None for k in (K_PROFILE, K_RTS, K_RLOGIN, K_DTS, K_GH)}, **kv)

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


def reviewer_env():
    p = os.path.join(WORK, "tok-rev")
    with open(p, "w") as f:
        f.write("#!/bin/sh\necho %s\n" % REV_TOK)
    os.chmod(p, 0o755)
    open(LOGIN, "w").write(REV + "\n")
    return {K_PROFILE: "reviewer", K_RLOGIN: LOGIN, K_RTS: p}


def profile():
    ac = "S16-AC-5/S16-AC-2"
    env = reviewer_env()
    for b in BACKENDS:
        for mode in MODES:
            for op, kw in (("pr threads", {"number": 5}), ("ci jobs", {"run": 9001})):
                tsetup(b)
                with envs(env):
                    if mode == "py":
                        forge._LOADED.clear()
                    res = call(b, mode, op, kw)
                why = ok_result(res, mode)
                if res.exc == "Refused" or "reviewer profile refuses" in res.text:
                    why.append("refused: %s" % res.text[:80])
                if b == "github" and res.rc == 0:
                    toks = {c.get("gh_token") for c in res.calls}
                    if toks != {REV_TOK}:
                        why.append("gh saw the tokens %r, want the reviewer's marker" % (toks,))
                report(not why, "%s: %s `%s` under the reviewer profile is allowed%s, %s" % (
                    ac, mode, op, " and uses the reviewer's token" if b == "github" else "", b), "; ".join(why))


SECTIONS += [forms, readme, no_capability, pr_threads_list, pr_threads_pages, pr_threads_readonly, ci_jobs_same_as_logs, ci_jobs_no_log_request,
             ci_jobs_gone_logs, ci_jobs_failures, profile]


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
