"""Unit cases for S51. Rungs passed to the router are 1-based steps of the role's binding."""
import concurrent.futures
import json
import multiprocessing
import os
from pathlib import Path
import sys
import tempfile
import time
import traceback
from unittest.mock import patch

src = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(src))
import capacity, roles, router, targets

config = Path.home() / ".config/noodlebot/inference.json"
budget = config.with_name("budget")
base = json.loads((src / "testdata/targets/valid.json").read_text())
# Native routes can qualify offline. go-a stays unverified, even with the most allowance.
base["providers"]["meter"] = {"api": "native", "credential": {"native": True}}
base["targets"]["cheap-output"] = dict(base["targets"]["meter-x"], model="second",
    billing={"input_usd_per_mtok": 9, "output_usd_per_mtok": 3})
base["pools"]["claude"]["quota"] = {"max_utilization": {"five_hour": 50}}
base["ladder"] = [["cheap-output", "meter-x"],
                  ["meter-x", "go-a", "claude-haiku", "gpt-medium"],
                  ["meter-x", "cheap-output"], ["claude-opus"]]
base["roles"]["difficult"] = {"target": "gpt-medium"}
root = Path(os.environ["NOODLEBOT_DATA"])
fails = 0


def check(label, case, *args):
    global state, ledger, fails
    state = Path(tempfile.mkdtemp(dir=root)) / "state"
    state.mkdir()
    os.environ["NOODLEBOT_DATA"] = str(state.parent)
    ledger = state / "capacities.json"
    budget.unlink(missing_ok=True)
    try:
        case(snapshot(), *args)
        print("PASS: S51-" + label, flush=True)
    except Exception as e:
        fails += 1
        line = traceback.extract_tb(e.__traceback__)[-1]
        print(f"FAIL: S51-{label} (line {line.lineno}, {type(e).__name__} {str(e)[:180]})", flush=True)


def snapshot(**options):
    config.write_text(json.dumps(dict(base, **options)))
    return targets.load(config)


def seed(**profiles):
    ledger.write_text(json.dumps({"profiles": profiles}))


def profiles():
    return json.loads(ledger.read_text())["profiles"] if ledger.exists() else {}


def route(snap, role="implementer", rung=1, key="A", **kwargs):
    path = state / "demo/node" / key
    path.mkdir(parents=True, exist_ok=True)
    return router.claim_target(snap, state, str(path), role, rung, **kwargs)


def validate(snap):
    for good in [(0, 1), (0.25, 0)]:
        snapshot(token_mix=dict(zip(("input", "output"), good)))
    for bad in [None, {}, True, {"input": 3}, {"input": 0, "output": 0}, {"input": -1, "output": 2},
                {"input": True, "output": 1}, {"input": 3, "output": "1"}, {"input": 1, "output": float("inf")}]:
        try:
            snapshot(token_mix=bad)
        except targets.Invalid:
            continue
        raise AssertionError(bad)


def prices(snap, mix, expected):
    if mix:
        snap = snapshot(token_mix={"input": mix, "output": 1})
    config.write_text("{}")  # admission uses the validated snapshot even after an owner edit
    assert route(snap)["target"] == expected


def window(used, status="allowed", left=300):
    return {"windows": {"five_hour": {"utilization": used, "status": status,
                                     "resetsAt": time.time() + left, "observed": time.time()}}}


def mixed(snap):
    seed(claude=window(.4), openai=window(.2), go=window(.01))
    result = route(snap, "tester")
    assert result["target"] == "gpt-medium" and result["rejected"]["go-a"]
    assert [p for p, e in profiles().items() if e.get("claims")] == ["openai"]
    assert route(snap, "tester", 2, key="B")["target"] == "meter-x"


def holds(snap):
    # Hard provider rejection and a soft projection. Both leave the metered fallback in the same rung.
    seed(claude=window(.1, "rejected"), openai=window(.7, left=9000))
    pick = route(snap, "tester")
    assert pick["target"] == "meter-x" and all(pick["rejected"][t] for t in base["ladder"][1][1:])
    seed(claude=window(.51))  # pool override is tighter than the subscription's 90%
    assert not route(snap, "final_reviewer")["target"]
    seed(claude=window(.45))
    assert route(snap, "final_reviewer")["target"] == "claude-opus"


def spending(snap, limit):
    if limit == "monthly":
        budget.write_text("MONTHLY_USD=2\n")
        seed(other={"claims": {"another": {"time": time.time(), "reserve": 1}}})
    else:
        seed(meter={"settled_usd": 24})  # cap 25, reserve 1.50
    result = route(snap)
    assert not result["target"] and all(result["rejected"][t] for t in base["ladder"][0])
    assert not profiles().get("meter", {}).get("claims")


def competing(key):
    snap = targets.load(config)
    barrier.wait(timeout=5)
    return route(snap, key=key)


def race(snap):
    global barrier
    ctx = multiprocessing.get_context("fork")
    barrier = ctx.Barrier(2)
    with concurrent.futures.ProcessPoolExecutor(2, mp_context=ctx) as workers:
        picks = list(workers.map(competing, ["A", "B"]))
    winner, = [r for r in picks if r["target"]]
    claims = profiles()["meter"]["claims"]
    assert list(claims) == [winner["key"]] and claims[winner["key"]]["reserve"] == 1.5


def reviewer(role="slice_reviewer"):
    return dict(role=role, rung=1, attempts=0, guard="reviewer", history=["prior finding"])


def refusal(snap, scope, expected):
    req = dict(role="implementer", rung=3, attempts=2, guard="implementer", history=["prior finding"])
    until = time.time() + 60
    held = roles.transition(snap, req, "refused", scope=scope, target="meter-x", until=until)
    held = json.loads(json.dumps(held))  # restart from the request state
    assert (held["role"], held["rung"], held["attempts"]) == ("implementer", 3, 2)
    result = route(snap, held["role"], held["rung"], blocked=held["blocked"])
    assert result["target"] == expected
    if not expected:
        wait = roles.transition(snap, held, "waiting")
        assert (wait["role"], wait["rung"], wait["attempts"]) == ("implementer", 3, 2)
        assert wait["blocked"] == held["blocked"]
        with patch("time.time", return_value=until + 1):
            assert route(snap, wait["role"], wait["rung"], blocked=wait["blocked"])["target"] == "meter-x"


def verdicts(snap):
    seed(claude=window(.2), openai=window(.2))
    changes = roles.transition(snap, reviewer(), "request_changes")
    assert changes["role"] == "implementer" and changes["guard"] == "implementer"
    retry = roles.transition(snap, reviewer(), "failed")
    assert (retry["role"], retry["rung"], retry["attempts"]) == ("slice_reviewer", 2, 1)
    assert route(snap, retry["role"], retry["rung"])["target"] == "claude-opus"
    assert route(snap, "tester", key="B")["target"] == "claude-haiku"
    for last in [retry, reviewer("final_reviewer")]:  # fixed binding gets a single work attempt
        extra = roles.transition(snap, last, "failed")
        assert (extra["role"], extra["rung"], extra["guard"]) == ("difficult", 1, "reviewer")
        assert "prior finding" in extra["history"]
        assert route(snap, extra["role"], extra["rung"], key=last["role"], guard=extra["guard"])["target"] == "gpt-medium"
        assert roles.transition(snap, extra, "failed")["status"] == "stopped"


def missing_guard(snap):
    seed(claude=window(.2), openai=window(.2))
    assert not route(snap, "difficult", 1, key="final_reviewer")["target"]
    assert not profiles()["openai"].get("claims")


def lifecycle(snap):
    key = "A/roles/1"
    previous = None
    for action in ["cancel", "release", "settle"]:
        rec = route(snap, key=key, blocked={"meter-x": "provider refusal"})
        assert (rec["role"], rec["rung"], rec["target"], rec["pool"], rec["harness"]) == (
            "implementer", 1, "cheap-output", "meter", "codex")
        assert rec["rejected"]["meter-x"] and rec["reason"]
        assert rec["claim_id"] and profiles()["meter"]["claims"][rec["key"]]["reserve"] == 1.5
        if previous:
            old, event = previous
            assert old["claim_id"] != rec["claim_id"]
            capacity.target_event(state, old, event)  # late delivery from the same role directory
            assert rec["key"] in profiles()["meter"]["claims"]
        capacity.target_event(state, rec, "start", model="actual", effort="medium")
        for _ in range(2):
            capacity.target_event(state, rec, action, **({"spent": 2} if action == "settle" else {}))
        entry = profiles()["meter"]
        assert rec["key"] not in entry.get("claims", {})
        assert entry.get("settled_usd", 0) == (2 if action == "settle" else 0)
        assert capacity.monthly({"profiles": profiles()}, time.time())[-1] == (2 if action == "settle" else 0)
        evidence = [json.loads(line) for line in (state / "routes.jsonl").read_text().splitlines()]
        rows = [r for r in evidence if r.get("claim_id") == rec["claim_id"]]
        assert any(all(r.get(k) == rec[k] for k in ("key", "role", "rung", "pool", "target", "harness", "rejected", "reason"))
                   for r in rows)
        assert any((r.get("model"), r.get("effort")) == ("actual", "medium") for r in rows)
        previous = rec, action


def waiting(snap):
    unit = state / "demo/node/A"
    role = unit / "roles/1"
    role.mkdir(parents=True)
    (role / "request.json").write_text(json.dumps(reviewer()))
    holder = {"pid": os.getpid(), "start": capacity.proc_start(os.getpid())}
    seed(meter={"claims": {str(unit): {"time": time.time(), "reserve": 1.5, "holder": holder}}})
    budget.write_text("MONTHLY_USD=2\n")
    assert not route(snap, "slice_reviewer", key="A/roles/1")["target"]
    budget.write_text("MONTHLY_USD=3\n")
    rec = route(snap, "slice_reviewer", key="A/roles/1")
    assert rec["target"] == "meter-x"
    capacity.target_event(state, rec, "cancel")
    assert set(profiles()["meter"]["claims"]) == {str(unit)}


check("AC-1 valid and invalid token_mix", validate)
check("AC-1 default 3 to 1 blend", prices, None, "meter-x")
check("AC-1 configured 1 to 1 reverses the choice", prices, 1, "cheap-output")
check("AC-1 equal blended prices keep declaration order", prices, 2, "cheap-output")
check("AC-1 role suffix, capability and subscription order", mixed)
check("AC-1 hard and soft holds, fixed target and pool override", holds)
check("AC-1 monthly budget includes other pools", spending, "monthly")
check("AC-1 pool exposure plus reserve", spending, "pool")
check("AC-1 conflicting concurrent claims", race)
check("AC-2 target refusal keeps the peer eligible", refusal, "target", "cheap-output")
check("AC-2 pool refusal waits without spending an attempt", refusal, "pool", None)
check("AC-2 findings, failed verdict, guarded difficult and stop", verdicts)
check("AC-2 difficult without the original guard admits nothing", missing_guard)
check("AC-3 retry evidence and exactly-once cancellation, release and settlement", lifecycle)
check("AC-3 waiting orchestrator keeps its reservation but frees its slot", waiting)
sys.exit(bool(fails))
