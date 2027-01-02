#!/bin/sh
# C09 ladder-counts: `attempt_stats.py --full [--json] [--repo R --since D --until D]` and daily() on fixture ledgers
# built in a scratch HOME and runtime root, with TZ=XXX-2 (UTC+2) and fixed dates. Covers C09-AC-1, AC-2 and AC-3; every
# expected figure is worked out by hand beside its fixture. A missing --full is a FAIL line for every case, never a
# crash. Scratch under $tmp.
src=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
AS=${ATTEMPT_STATS:-$src/attempt_stats.py}

cat >"$tmp/check.py" <<'PY'
import importlib.util
import json
import os
import subprocess
import sys
import time

SCRIPT, TMP = sys.argv[1:3]
HOME, DATA = os.path.join(TMP, "home"), os.path.join(TMP, "data")
ENV = {"PATH": os.environ["PATH"], "HOME": HOME, "NOODLEBOT_DATA": DATA, "TZ": "XXX-2"}
REPOS = ["o/c1", "o/c2", "o/a", "o/r", "o/e", "o/p", "o1/shared", "o2/shared"]
D10, D11, D12 = "2026-03-10", "2026-03-11", "2026-03-12"
NOON = D11 + "T10:00:00Z"
TOKENS = ("input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens")
fails = 0


def run(repo, node, slice_, attempt, role, outcome, **kw):
    """A routed launch row. By default a subscription launch with zero tokens that ended."""
    logical = {"difficult": "implementer", "slice_reviewer": "reviewer"}.get(role, role)
    rid = kw.pop("rid", "%s-%s-%s-%s" % (node, slice_, role, attempt))
    lid = kw.pop("lid", rid + "-l1")
    tokens = kw.pop("tokens", (0, 0, 0, 0))
    row = {"kind": "run", "repo": repo, "parent_session": "ps-" + repo, "session": "ps-" + repo, "unit_kind": "node",
           "unit_key": node, "node": node, "request_id": rid, "launch_id": lid, "role": role, "logical_role": logical,
           "guard": logical, "slice": slice_, "attempt": attempt,
           "review": "slice" if logical == "reviewer" else None, "label": None, "started": NOON, "model": "m1",
           "pool": "p1", "status": "ended", "outcome": outcome, "cost_usd": None,
           "billing": {"basis": "subscription"}}
    row.update(zip(TOKENS, tokens))
    row.update(kw)
    return row


def old(repo, session, node, slice_, role, outcome, **kw):
    """A historical row: no request, launch, billing or pool."""
    row = {"kind": "run", "session": session, "dispatch": "d-" + session, "matched": True, "node": node,
           "slice": slice_, "attempt": 1, "review": None, "label": None, "role": role, "outcome": outcome,
           "started": NOON, "model": "mh", "cost_usd": None}
    if repo:
        row["repo"] = repo
    row.update(zip(TOKENS, (0, 0, 0, 0)))
    row.update(kw)
    return row


def unmatched(repo, session, node):
    return old(repo, session, node, 1, "implementer", "green", matched=False, dispatch=None, started=None,
               model=None, cost_usd=99.0)


def slice_row(repo, node, slice_, outcome, cost):
    return {"kind": "slice", "repo": repo, "session": "ps-" + repo, "node": node, "slice": slice_,
            "outcome": outcome, "passed_at": 2 if outcome == "passed" else None, "cost_usd": cost}


def ledger(name, rows):
    d = os.path.join(DATA, "state", name)
    os.makedirs(d)
    with open(os.path.join(d, "role-runs.jsonl"), "w") as f:
        f.write("".join(json.dumps(r) + "\n" for r in rows))


def fixtures():
    os.makedirs(os.path.join(HOME, ".config", "noodlebot"))
    with open(os.path.join(HOME, ".config", "noodlebot", "repos"), "w") as f:
        f.write("".join(r + "\n" for r in REPOS))

    # AC-1: one slice across local midnight (23:00 on the 10th, 01:00 on the 11th), an undated row, a shared ledger.
    ledger("c1", [
        run("o/c1", "N1", 1, 1, "implementer", "gate_failed", started=D10 + "T21:00:00Z"),
        run("o/c1", "N1", 1, 2, "implementer", "green", started=D10 + "T23:00:00Z"),
        slice_row("o/c1", "N1", 1, "passed", 0.5),
        unmatched("o/c1", "u1", "N9"),
    ])
    ledger("shared", [
        old(None, "amb", "N1", 1, "implementer", "green"),  # no label, two owners: nobody's
        run("o1/shared", "N2", 1, 1, "implementer", "green"),
    ])

    # AC-2. Slice 1: attempts 1-5 fail, then the difficult fallback (also numbered 5) passes.
    rows = []
    for n, out in enumerate(("gate_failed", "review_rejected", "abandoned", "gate_failed", "review_rejected"), 1):
        kw = {"model": "m2x", "pool": "p2x"} if n == 2 else {}
        rows.append(run("o/c2", "N1", 1, n, "implementer", out, **kw))
    rows.append(run("o/c2", "N1", 1, 5, "difficult", "green", model="md", pool="pd"))
    rows.append(slice_row("o/c2", "N1", 1, "passed", 1.0))
    # Slice 2: attempts 1-6 fail and it stops.
    for n in range(1, 7):
        kw = {"model": "m6", "pool": "p6"} if n == 6 else {}
        rows.append(run("o/c2", "N1", 2, n, "implementer", "gate_failed", **kw))
    rows.append(slice_row("o/c2", "N1", 2, "stopped", 1.0))
    rows += [
        # one request: refused on mr, retried on ms
        run("o/c2", "N1", 3, 1, "tester", "unrecorded", rid="R3", lid="R3-a", model="mr", pool="pr",
            status="refused", started=D11 + "T09:00:00Z"),
        run("o/c2", "N1", 3, 1, "tester", "red_ok", rid="R3", lid="R3-b", model="ms", pool="ps"),
        run("o/c2", "N1", 4, 1, "tester", "red_invalid", model="mt", pool="pt"),
        run("o/c2", "N1", 5, 1, "implementer", "unrecorded", model="mu", pool="pu"),
        run("o/c2", "N1", 6, 1, "implementer", "unrecorded", model="mi", pool="pi", status="cancelled"),
        # slice reviews of slice 1 attempt 2, slice 2 attempt 6 and the unjudged slice 5 attempt 1
        run("o/c2", "N1", 1, 2, "slice_reviewer", "request_changes", model="mv", pool="pv"),
        run("o/c2", "N1", 2, 6, "slice_reviewer", "approve", model="mv", pool="pv"),
        run("o/c2", "N1", 5, 1, "slice_reviewer", "request_changes", model="mv", pool="pv"),
    ]
    ledger("c2", rows)

    # AC-3: the mixed fixture.
    metered = {"basis": "metered"}
    sub = run("o/a", "N1", 1, 1, "implementer", "green", tokens=(100, 10, 5, 1), cost_usd=0.9)
    hist = old("o/a", "h1", "N1", 4, "tester", "red_ok", cost_usd=2.0, input_tokens=7, output_tokens=1)
    conflict = old("o/a", "h2", "N1", 5, "tester", "red_ok", cost_usd=4.0, input_tokens=7, output_tokens=1)
    ledger("a", [
        sub, sub,  # the same identity twice counts once
        run("o/a", "N1", 2, 1, "implementer", "unrecorded", rid="R2", lid="R2-a", status="refused",
            billing=metered, cost_usd=0.25, tokens=(20, 2, 0, 0), started=D11 + "T09:00:00Z"),
        run("o/a", "N1", 2, 1, "implementer", "green", rid="R2", lid="R2-b", billing=metered, cost_usd=1.0,
            tokens=(30, 3, 0, 0)),
        run("o/a", "N1", 1, 1, "slice_reviewer", "approve", billing=metered, cost_usd=0.5, tokens=(40, 4, 0, 0)),
        run("o/a", "N1", 3, 1, "implementer", "unrecorded", billing=metered, model=None,
            tokens=(None, None, None, None), started=D12 + "T10:00:00Z"),
        hist, hist,
        conflict, dict(conflict, outcome="red_invalid"),
        unmatched("o/a", "u2", "N9"),
        slice_row("o/a", "N1", 1, "passed", 3.0),
        slice_row("o/a", "N1", 2, "passed", None),
    ])
    ledger("r", [run("o/r", "N1", 1, 1, "slice_reviewer", "approve")])
    ledger("p", [run("o/p", "N1", 1, 1, "implementer", "green", model=None, pool=None,
                     tokens=(None, None, None, None))])


def cli(*args):
    return subprocess.run([sys.executable, "-I", "-B", SCRIPT] + list(args), env=ENV, capture_output=True, text=True,
                          timeout=20)


def full(repo=None, since=D10, until=D12):
    p = cli("--full", "--json", "--since", since, "--until", until, *(["--repo", repo] if repo else []))
    if p.returncode != 0:
        raise AssertionError("--full --json exit %d: %s" % (p.returncode, p.stderr.strip()[:160]))
    return json.loads(p.stdout)


def total(obj, repo):
    return obj["totals"].get(repo, {})


def add(rows):
    out = {}
    for r in rows:
        for k, v in r["counts"].items():
            out[k] = out.get(k, 0) + v
    return out


def same(got, want, what=""):
    if isinstance(want, dict):
        if not isinstance(got, dict) or set(got) != set(want):
            raise AssertionError("%s: got %r want %r" % (what, got, want))
        for k in want:
            same(got[k], want[k], "%s.%s" % (what, k))
    elif isinstance(want, float) and isinstance(got, (int, float)):
        if abs(got - want) > 1e-9:
            raise AssertionError("%s: got %r want %r" % (what, got, want))
    elif got != want:
        raise AssertionError("%s: got %r want %r" % (what, got, want))


def has(counts, want, absent=()):
    """Each wanted key has its value; no key equal to, or under, an absent name exists."""
    same({k: counts.get(k) for k in want}, want, "counts")
    bad = [k for k in counts for a in absent if k == a or k.startswith(a + ".")]
    if bad:
        raise AssertionError("unexpected keys %r" % bad)


def model_counts(obj, model, role=None):
    return add([r for r in obj["days"] if r["model"] == model and role in (None, r["role"])])


def check(name, fn):
    global fails
    try:
        fn()
    except Exception as e:  # a missing --full or field is this check's failure
        fails += 1
        print("FAIL: %s\n    %s: %s" % (name, type(e).__name__, str(e)[:240]))
    else:
        print("PASS: %s" % name)


def midnight():
    o = full("o/c1")
    assert o["version"] == 2, o["version"]
    by_day = {d: add([r for r in o["days"] if r["date"] == d]) for d in (D10, D11, D12)}
    has(by_day[D10], {"launches": 1, "work.1.gate_failed": 1}, ("slice", "reached"))
    has(by_day[D11], {"launches": 1, "work.2.green": 1, "slice.passed": 1, "slice.cost_usd": 0.5,
                      "reached.1": 1, "reached.2": 1})


def one_day_sums():
    a, b, both = full("o/c1", D10, D10), full("o/c1", D11, D11), full("o/c1", D10, D11)
    same(add(a["days"] + b["days"]), add(both["days"]), "days")
    same(total(both, "o/c1"), add(both["days"]), "totals")
    # linked over the whole history before filtering: the slice is on its last day with the earlier attempt's reach
    has(total(b, "o/c1"), {"slice.passed": 1, "reached.1": 1, "slice.cost_usd": 0.5})


def rows_and_totals():
    o = full()
    keys = [(r["date"], r["repo"], r["role"], r["model"], r["pool"]) for r in o["days"]]
    assert keys and len(keys) == len(set(keys)), "days rows are not unique: %r" % keys
    for repo in REPOS:
        same(total(o, repo), add([r for r in o["days"] if r["repo"] == repo]), repo)
    same(total(o, "all"), add(o["days"]), "all")
    # a recorded token count of 0 is known, so the token keys may be 0; no other key may
    zero = [(r["repo"], k) for r in o["days"] for k, v in r["counts"].items() if v == 0 and k not in TOKENS]
    zero += [(n, k) for n, c in o["totals"].items() for k, v in c.items() if v == 0 and k not in TOKENS]
    assert not zero, "zero-valued keys %r" % zero[:5]


def undated():
    o = full("o/c1")
    has(total(o, "o/c1"), {"launches": 2, "work": 2, "slice.passed": 1}, ("cost.historical_usd",))
    same(o["coverage"]["o/c1"]["undated"], 1, "undated")


def ambiguous():
    o = full()
    has(total(o, "o1/shared"), {"launches": 1, "work": 1})
    same(total(o, "o2/shared"), {}, "o2/shared")


def reader():
    want = full("o/c1")
    code = ("import importlib.util,json,sys\n"
            "s=importlib.util.spec_from_file_location('a',sys.argv[1]);m=importlib.util.module_from_spec(s)\n"
            "s.loader.exec_module(m)\n"
            "print(json.dumps(m.daily(sys.argv[2],['o/c1'],sys.argv[3],sys.argv[4],ownership_repos=sys.argv[5:])))\n")
    p = subprocess.run([sys.executable, "-I", "-B", "-c", code, SCRIPT, DATA, D10, D12] + REPOS, env=ENV,
                       capture_output=True, text=True, timeout=20)
    assert p.returncode == 0, p.stderr.strip().splitlines()[-1:]
    same(json.loads(p.stdout), want, "daily")


def v1():
    p = cli("--json", "--repo", "o/c1", "--since", D10, "--until", D12)
    assert p.returncode == 0, p.stderr
    o = json.loads(p.stdout)
    assert o["version"] == 1 and o["groups"], o


def ladder():
    o = full("o/c2")
    t = total(o, "o/c2")
    want = {"work.1.gate_failed": 2, "work.2.review_rejected": 1, "work.2.gate_failed": 1, "work.3.abandoned": 1,
            "work.3.gate_failed": 1, "work.4.gate_failed": 2, "work.5.review_rejected": 1, "work.5.gate_failed": 1,
            "work.6.gate_failed": 1, "work.difficult.green": 1}
    got = {k: v for k, v in t.items() if k.startswith("work.") and k.split(".")[1] != "1" or k == "work.1.gate_failed"}
    same(got, want, "work keys")  # no work.5.green, work.6 apart from 5 and difficult
    has(model_counts(o, "md"), {"work.difficult.green": 1, "reached.difficult": 1}, ("work.5", "reached.5"))
    assert {r["role"] for r in o["days"]} == {"tester", "implementer", "reviewer"}, {r["role"] for r in o["days"]}


def reach_stop():
    o = full("o/c2")
    got = {k: v for k, v in total(o, "o/c2").items() if k.split(".")[0] in ("reached", "stopped")}
    want = {"reached.%d" % n: 2 for n in range(1, 6)}
    want.update({"reached.6": 1, "reached.difficult": 1, "stopped.6": 1})
    same(got, want, "reach and stop")
    has(model_counts(o, "m6"), {"reached.6": 1, "stopped.6": 1})
    # slice figures sit on the first implementer attempt's model
    has(model_counts(o, "m1"), {"slice.passed": 1, "slice.stopped": 1, "slice.cost_usd": 1.0})


def retry():
    o = full("o/c2")
    has(model_counts(o, "mr"), {"launches": 1, "refusals": 1}, ("work", "retries", "missing_verdicts"))
    has(model_counts(o, "ms"), {"launches": 1, "retries": 1, "work": 1, "work.1.red_ok": 1}, ("refusals",))
    has(model_counts(o, "mt"), {"work": 1, "work.1.red_invalid": 1})
    has(total(o, "o/c2"), {"retries": 1, "refusals": 1, "work": 14, "launches": 20})


def unjudged():
    o = full("o/c2")
    has(model_counts(o, "mu"), {"launches": 1, "missing_verdicts": 1}, ("work",))
    has(model_counts(o, "mi"), {"launches": 1, "interrupted": 1}, ("work", "missing_verdicts"))
    has(total(o, "o/c2"), {"interrupted": 1, "missing_verdicts": 1})


def reviews():
    o = full("o/c2")
    has(model_counts(o, "mv"), {"reviews": 3, "verdict.request_changes": 2, "verdict.approve": 1}, ("work",))
    assert {r["role"] for r in o["days"] if r["model"] == "mv"} == {"reviewer"}
    got = sorted((r["date"], r["repo"], r["model"], r["pool"], r["reviews"], r.get("request_changes", 0))
                 for r in o["reviewed"])
    same(got, [(D11, "o/c2", "m2x", "p2x", 1, 1), (D11, "o/c2", "m6", "p6", 1, 0),
               (D11, "o/c2", "mu", "pu", 1, 1)], "reviewed")


def text():
    p = cli("--full", "--repo", "o/c2", "--since", D10, "--until", D12)
    assert p.returncode == 0, "exit %d: %s" % (p.returncode, p.stderr.strip())
    for word in ("o/c2", "difficult", "retries"):
        assert word in p.stdout, "no %r in the table" % word


def launch_totals():
    t = total(full("o/a"), "o/a")
    has(t, {"launches": 7, "retries": 1, "refusals": 1, "missing_verdicts": 1, "work": 4, "reviews": 1,
            "input_tokens": 204, "output_tokens": 21, "cache_read_tokens": 5, "cache_write_tokens": 1,
            "usage_unknown": 1})
    has(t, {"cost.metered_usd": 1.75, "cost.historical_usd": 6.0, "cost.subscription": 1, "cost.unknown": 1})


def slice_costs():
    has(total(full("o/a"), "o/a"), {"slice.passed": 2, "slice.cost_usd": 3.0, "slice.cost_known": 1,
                                   "slice.cost_unknown": 1})


def unknowns():
    o = full("o/a")
    assert {r["pool"] for r in o["days"] if r["model"] == "mh"} == {"unknown"}, "historical pool"
    has(model_counts(o, "unknown"), {"launches": 1, "usage_unknown": 1, "cost.unknown": 1},
        TOKENS + ("cost.metered_usd", "work"))


def coverage_mixed():
    want = {"last_activity": D12, "undated": 1, "missing": 4, "conflicting": 1}
    same(full("o/a")["coverage"]["o/a"], want, "in range")
    later = full("o/a", "2026-04-01", "2026-04-02")
    same(later["coverage"]["o/a"], want, "outside the range")
    same(later["days"], [], "days outside the range")


def coverage_kinds():
    o = full()
    same(o["coverage"]["o/e"], {"last_activity": None, "undated": 0, "missing": 0, "conflicting": 0}, "empty")
    same(total(o, "o/e"), {}, "empty totals")
    same(o["coverage"]["o/r"], {"last_activity": D11, "undated": 0, "missing": 0, "conflicting": 0}, "reviewer only")
    has(total(o, "o/r"), {"launches": 1, "reviews": 1}, ("work", "slice"))
    same(o["coverage"]["o/p"], {"last_activity": D11, "undated": 0, "missing": 1, "conflicting": 0}, "partial")
    has(total(o, "o/p"), {"launches": 1, "work": 1, "usage_unknown": 1}, TOKENS)


time.tzset()
fixtures()
for name, fn in (
        ("C09-AC-1 a slice crossing local midnight counts once, on its last run day", midnight),
        ("C09-AC-1 one-day ranges add up to the full range and totals are the sums of days", one_day_sums),
        ("C09-AC-1 one days row per date, repo, role, model and pool; totals exact, no zero keys", rows_and_totals),
        ("C09-AC-1 an undated row is in no dated total and is counted as undated", undated),
        ("C09-AC-1 an ambiguously owned row contributes nothing", ambiguous),
        ("C09-AC-1 daily() returns the object of --full --json", reader),
        ("C09-AC-1 without --full the output is still version 1", v1),
        ("C09-AC-2 five ordinary failures, a difficult pass and attempt 6 stay distinct", ladder),
        ("C09-AC-2 reach and stop counts per attempt and difficult; slices on the first attempt", reach_stop),
        ("C09-AC-2 a refusal and a retry are one retry and one work verdict", retry),
        ("C09-AC-2 an unjudged or interrupted exit adds no work", unjudged),
        ("C09-AC-2 reviews count on the reviewer and link to the exact reviewed attempt", reviews),
        ("C09-AC-2 the --full text table names the repository, difficult and retries", text),
        ("C09-AC-3 launch, token and cost totals reconcile by hand", launch_totals),
        ("C09-AC-3 completed slice costs keep unknown apart", slice_costs),
        ("C09-AC-3 unknown dimensions, usage and cost are kept without zeroes", unknowns),
        ("C09-AC-3 coverage reads the whole history and counts missing and conflicting", coverage_mixed),
        ("C09-AC-3 empty, reviewer-only and partially observed repositories differ", coverage_kinds)):
    check(name, fn)
print("%d failure(s)" % fails)
sys.exit(1 if fails else 0)
PY

python3 -I -B "$tmp/check.py" "$AS" "$tmp"
