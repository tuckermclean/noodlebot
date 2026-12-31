#!/bin/sh
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" NOODLEBOT_DATA="$tmp/data" SCHED_START_GAP=60 SCHED_THROTTLE=1 TZ=UTC
mkdir -p "$HOME/.config/noodlebot" "$NOODLEBOT_DATA" "$tmp/bin" || exit 1
printf 'org/demo\n' >"$HOME/.config/noodlebot/repos"
for cmd in gh claude codex token curl; do
    printf '#!/bin/sh\nexit 1\n' >"$tmp/bin/$cmd"
    chmod +x "$tmp/bin/$cmd"
done
export PATH="$tmp/bin:$PATH"
cp "$tmp/bin/token" "$HOME/.config/noodlebot/token"
python3 -IB - "$src" <<'PY'
import runpy
import sys
from unittest.mock import patch

# Reuse the isolated routing cases and their check() scratch directory per probe.
with patch.object(sys, "exit"):
    fixture = runpy.run_path(sys.argv[1] + "/testdata/S51/routing.py")
context = fixture["check"].__globals__
for name in ("src", "base", "snapshot", "route", "budget", "capacity", "router", "roles", "profiles", "time", "os", "Path", "json", "targets"):
    globals()[name] = context[name]

def check(label, case, *args):
    def isolated(snap):
        global state
        state = context["state"]
        case(snap, *args)
    context["check"](label, isolated)
import harness
import subprocess


def decimal_charge(snap):
    budget.write_text("MONTHLY_USD=7\n")
    rec = route(snap)
    capacity.target_event(state, rec, "settle", spent="9")
    exposure = capacity.monthly({"profiles": profiles()}, time.time())[-1]
    assert (exposure, route(snap, key="B")["target"]) == (9, None), exposure


def pickup(snap):
    import copy
    owner = copy.deepcopy(base)
    owner["roles"]["pickup"] = {"target": "meter-x"}
    snap = snapshot(roles=owner["roles"])
    def pick(n):
        path = state / "demo/pickup" / n
        path.mkdir(parents=True)
        return router.claim_target(snap, state, str(path), "pickup", 1)
    rec = pick("1")
    assert rec["target"]
    holder = dict(pid=os.getpid(), start=capacity.proc_start(os.getpid()))
    capacity.target_event(state, rec, "start", holder=holder)
    with patch("time.time", return_value=time.time() + 120):
        assert not pick("2")["target"]


def registry(snap):
    with patch.dict(harness.TARGET_ADAPTERS):
        harness.register_adapter("codex", str(src / "testdata/harness/target_synth.py"))
        assert not route(snap)["target"]


def cooldown(snap):
    req = dict(role="implementer", rung=3, attempts=2, guard="implementer")
    now = time.time()
    with patch("time.time", return_value=now):
        held = roles.transition(snap, req, "refused", scope="pool", target="meter-x")
    for elapsed, expected in [(29, None), (31, "meter-x")]:
        with patch("time.time", return_value=now + elapsed):
            assert route(snap, rung=3, blocked=held["blocked"])["target"] == expected, elapsed


def empty_key(snap):
    try:
        result = router.claim_target(snap, state, "", "implementer", 1)
    except ValueError:
        result = {}
    assert not result.get("target") and not profiles().get("meter", {}).get("claims")


def identity(snap):
    rec = route(snap)
    capacity.target_event(state, rec, "start", claim_id="wrong", key="wrong")
    row = json.loads((state / "routes.jsonl").read_text().splitlines()[-1])
    assert row.get("event") == "start" and all(row[k] == rec[k] for k in ("claim_id", "key"))


def usage(snap, case):
    folder = state / "demo/node/A"
    folder.mkdir(parents=True)
    raw = (src / "testdata/token-mix/session.jsonl").read_bytes()
    (folder / "harness").write_text("claude-code\n")
    log = folder / "session.jsonl"
    log.write_bytes(raw)
    repo = "org/demo"
    if case in ("replay", "empty"):
        offset = len(raw) if case == "replay" else 0
        if offset:
            extra = raw.splitlines(keepends=True)[-1].replace(b'"a"', b'"b"').replace(b':10,', b':4,')
            log.write_bytes(raw + raw + extra)
        (folder / "target.attempts").write_text("".join(
            json.dumps(dict(attempt=f"one:{i}", offset=pos)) + "\n"
            for i, pos in enumerate([0, offset], 1)))
    elif case == "owner":
        repo = "different/demo"
    else:
        log.unlink()
        review = state / "demo/review/1"
        for path in (review, review / "abc", review / "def"):
            path.mkdir(parents=True)
            (path / "session.jsonl").touch()
        (review / "head").write_text("def\n")
    result = subprocess.run([sys.executable, "-IB", str(src / "token_mix.py"), "--repo", repo, "--json"],
                            text=True, capture_output=True, timeout=5)
    if case == "owner" and result.returncode:
        assert "repo" in result.stderr.lower()
        return
    assert result.returncode == 0, result.stderr
    data = json.loads(result.stdout)
    counts = (data["uncached_input"], data["complete"], data["incomplete"])
    expected = {"replay": (14, 2, 0), "empty": (10, 1, 1), "owner": (0, 0, 0), "heads": (0, 0, 2)}
    assert counts == expected[case], counts


def profile_attempts(snap, replay):
    folder = state / "demo/node/A"
    folder.mkdir(parents=True)
    (folder / "harness").write_text("claude-code\n")
    (folder / "profiles").write_text("1735689600 first\n1735776000 second\n")
    first = dict(type="result", uuid="a", usage=dict(input_tokens=10,
                 cache_creation_input_tokens=4, cache_read_input_tokens=20, output_tokens=5))
    line = json.dumps(first) + "\n"
    offset = len(line.encode()) if replay else 0
    (folder / "profiles.pos").write_text(f"0\n{offset}\n")
    if replay:
        second = dict(first, uuid="b", usage=dict(first["usage"], input_tokens=4))
        line += line + json.dumps(second) + "\n"
    (folder / "session.jsonl").write_text(line)
    def counts(*options):
        output = subprocess.check_output([sys.executable, "-IB", str(src / "token_mix.py"),
                                          "--repo", "org/demo", "--json", *options], timeout=5)
        report = json.loads(output)
        return tuple(report[key] for key in ("uncached_input", "complete", "incomplete"))

    if replay:
        actual = counts("--since", "2025-01-02")
        assert actual == (4, 1, 0), actual
    else:
        actual = counts(), counts("--until", "2025-01-01"), counts("--since", "2025-01-02")
        assert actual == ((10, 1, 1), (0, 0, 1), (10, 1, 0)), actual


def weekly(snap, scenarios):
    # Six days left means one seventh of the week has elapsed. The hard limit is 85%.
    now = time.time()
    for used, pace, margin, admit in scenarios:
        window = dict(status="allowed", observed=now, resetsAt=now + 6 * 86400, utilization=used)
        context["seed"](openai={"windows": {"seven_day": window}})
        with patch("time.time", return_value=now), patch.dict(
                os.environ, USAGE_7D_PACE=pace, USAGE_7D_MARGIN=margin):
            rec = route(snap, "difficult", guard="reviewer")  # fixed to gpt-medium
        claims = profiles()["openai"].get("claims", {})
        actual = rec["target"], bool(rec["claim_id"]), len(claims)
        expected = ("gpt-medium", True, 1) if admit else (None, False, 0)
        assert actual == expected, (used, pace, margin, actual)
        if admit:
            assert claims[rec["key"]]["claim_id"] == rec["claim_id"]
            assert capacity.target_event(state, rec, "release")
        else:
            assert rec["rejected"]["gpt-medium"]


def live_holds(snap, first, second):
    now = time.time()
    # Deliver the same pair in both orders, including replay of a shorter refusal.
    picks = []
    for order in ((first, second), (second, first)):
        req = dict(role="implementer", rung=3, attempts=2, guard="implementer")
        for scope, expiry in order:
            req = roles.transition(snap, req, "refused", scope=scope, target="meter-x", until=now + expiry)
            req = json.loads(json.dumps(req))
            assert (req["role"], req["rung"], req["attempts"]) == ("implementer", 3, 2)
        timeline = []
        for elapsed in (1, 275, 300):
            with patch("time.time", return_value=now + elapsed):
                rec = route(snap, req["role"], req["rung"], blocked=req["blocked"])
                timeline.append(rec["target"])
                if rec["target"]:
                    assert capacity.target_event(state, rec, "release")
                else:
                    assert not profiles().get("meter", {}).get("claims")
        picks.append(timeline)
    # Both holds live, only the longer one live, then both expired.
    both = None if "pool" in (first[0], second[0]) else "cheap-output"
    longer = None if first[0] == "pool" else "cheap-output"
    assert picks == [[both, longer, "meter-x"]] * 2, picks


def anonymous_replay(snap, filtered):
    folder = state / "demo/node/A"
    folder.mkdir(parents=True)
    (folder / "harness").write_text("claude-code\n")
    (folder / "profiles").write_text("1735689600 first\n1735776000 second\n")
    result = json.loads((src / "testdata/token-mix/session.jsonl").read_bytes().splitlines()[-1])
    del result["uuid"], result["session_id"]
    line = json.dumps(result) + "\n"
    (folder / "profiles.pos").write_text(f"0\n{len(line.encode())}\n")
    log = line + line
    options = []
    expected = (10, 4, 20, 5)
    if filtered:
        # The original falls before --since. Keep the distinct, also anonymous result.
        result["usage"]["input_tokens"] = 3
        log += json.dumps(result) + "\n"
        options = ["--since", "2025-01-02"]
        expected = (3, 4, 20, 5)
    (folder / "session.jsonl").write_text(log)
    output = subprocess.check_output([sys.executable, "-IB", str(src / "token_mix.py"),
                                      "--repo", "org/demo", "--json", *options], timeout=5)
    report = json.loads(output)
    counts = tuple(report[k] for k in ("uncached_input", "cache_writes", "cache_reads", "output"))
    assert counts == expected, counts


def schema(snap):
    readme = (src.parent / "README.md").read_text()
    paragraph = next(p for p in readme.split("\n\n") if "The file is JSON with the keys" in p)
    assert "token_mix" in paragraph and "optional" in paragraph


def reader(snap):
    import re
    readme = (src.parent / "README.md").read_text()
    assert not re.search(r"nothing reads\s+`inference.json` until cutover", readme, re.I)


def step(snap, request, event, **options):
    # Each event is followed by a resume from the saved request state.
    return json.loads(json.dumps(roles.transition(snap, request, event, **options)))


def position(request):
    return tuple(request.get(k) for k in ("role", "rung", "attempts", "guard"))


def work_request(rung=1, attempts=0, role="implementer"):
    return dict(role=role, rung=rung, attempts=attempts, guard="implementer", history=["prior finding"])


def review(snap, request, reviewer="slice_reviewer"):
    out = step(snap, request, "review", reviewer=reviewer)
    assert position(out) == (reviewer, 1, 0, "reviewer"), position(out)
    carried = {k: request[k] for k in ("role", "rung", "attempts", "guard")}
    assert out.get("work") == carried and "prior finding" in out["history"], out
    return out


def is_stopped(snap, request):
    assert request.get("status") == "stopped", request
    for event, options in [("failed", {}), ("request_changes", {}), ("waiting", {}),
                           ("review", {"reviewer": "slice_reviewer"}),
                           ("refused", {"scope": "pool", "target": "meter-x", "until": 1.0})]:
        later = step(snap, request, event, **options)
        assert later == request, (event, later)


def cycles(snap):
    req = work_request()
    for number, reviewer in enumerate(("slice_reviewer", "final_reviewer", "slice_reviewer"), 1):
        req = step(snap, review(snap, req, reviewer), "request_changes")
        assert position(req) == ("implementer", number + 1, number, "implementer"), (number, position(req))
        assert "prior finding" in req["history"]
    req = step(snap, review(snap, req), "request_changes")
    assert position(req) == ("difficult", 1, 0, "implementer"), position(req)
    assert req.get("status") != "stopped" and "prior finding" in req["history"], req


def direct_findings(snap):
    req = step(snap, work_request(2, 1), "request_changes")
    assert position(req) == ("implementer", 3, 2, "implementer"), position(req)
    bare = step(snap, dict(role="slice_reviewer", rung=1, attempts=0, guard="reviewer"), "request_changes")
    assert position(bare) == ("implementer", 2, 1, "implementer"), position(bare)


def rejected_fallback(snap, reviewed):
    req = step(snap, work_request(4, 3), "failed")
    assert position(req) == ("difficult", 1, 0, "implementer"), position(req)
    if reviewed:
        req = review(snap, req)
    req = step(snap, req, "request_changes")
    assert "prior finding" in req["history"]
    is_stopped(snap, req)


def reviewer_failure(snap):
    req = step(snap, review(snap, work_request(2, 1)), "failed")
    assert position(req) == ("slice_reviewer", 2, 1, "reviewer"), position(req)
    assert req.get("work") == dict(role="implementer", rung=2, attempts=1, guard="implementer"), req
    req = step(snap, req, "request_changes")
    assert position(req) == ("implementer", 3, 2, "implementer"), position(req)


def difficult_review(snap, reviewer):
    req = review(snap, work_request(2, 1), reviewer)
    work = req["work"]
    for _ in range(snap.roles[reviewer].attempts):
        req = step(snap, req, "failed")
    assert position(req) == ("difficult", 1, 0, "reviewer") and req.get("work") == work, req
    req = step(snap, req, "request_changes")
    assert position(req) == ("implementer", 3, 2, "implementer"), position(req)
    # The reviewer's difficult is spent: exhausting that reviewer again stops.
    again = review(snap, req, reviewer)
    for _ in range(snap.roles[reviewer].attempts):
        again = step(snap, again, "failed")
    is_stopped(snap, again)
    # The implementer has not used its own difficult.
    req = step(snap, step(snap, req, "failed"), "failed")
    assert position(req) == ("difficult", 1, 0, "implementer"), position(req)


def review_holds(snap):
    req = step(snap, review(snap, work_request(3, 2)), "failed")
    kept = position(req), req.get("work"), req["history"]
    req = step(snap, req, "waiting")
    assert (position(req), req.get("work"), req["history"]) == kept, req
    for scope in ("target", "pool"):
        req = step(snap, req, "refused", scope=scope, target="meter-x", until=time.time() + 60)
        assert (position(req), req.get("work"), req["history"]) == kept, req
    assert req["blocked"]
    held = req["blocked"]
    req = step(snap, req, "request_changes")
    assert position(req) == ("implementer", 4, 3, "implementer") and req["blocked"] == held, req


def legacy_wrapper(snap, command):
    # The frozen S45 routed start replaces capacity.py with this unguarded wrapper (testdata/S45/slice3-loop.sh).
    sch = state.parent / "scheduler"
    sch.mkdir()
    for script in src.glob("*.py"):
        (sch / script.name).write_bytes(script.read_bytes())
    (sch / "capacity.py").rename(sch / "capacity-real.py")
    (sch / "capacity.py").write_text(
        "import os\nfrom pathlib import Path\nimport runpy\nimport sys\n\n"
        'script = Path(__file__).with_name("capacity-real.py")\n'
        "sys.argv[0] = str(script)\n"
        'sys.argv[1:1] = ["--now", Path(os.environ["S45_CLOCK"]).read_text().strip()]\n'
        'runpy.run_path(str(script), run_name="__main__")\n')
    clock = state.parent / "clock"
    clock.write_text("%d\n" % time.time())
    result = subprocess.run([sys.executable, "-IB", str(sch / "router.py"), command, "--help"], capture_output=True,
                            text=True, timeout=5, env=dict(os.environ, S45_CLOCK=str(clock)))
    assert result.returncode == 0, (result.returncode, result.stderr.strip()[-120:])
    assert result.stdout.startswith("usage: router.py " + command), result.stdout[:80]


def admission_refusal(snap, case):
    until = time.time() + 600
    claim = {"time": time.time(), "reserve": 1.5, "claim_id": "old", "metered": True}
    entry, reason = {
        "duplicate": ({"claims": {str(state / "demo/node/A"): claim}}, "session already claimed"),
        "cooldown": ({"cooldown_until": until}, capacity.cooldown_text(until)),
        "provider cap": ({"provider_cap_usd": 1}, "provider cap below admission budget"),
    }[case]
    context["seed"](meter=entry)
    before = profiles()
    result = route(snap)
    assert not result["target"] and not result["claim_id"], result
    assert result["rejected"] == {name: reason for name in ("cheap-output", "meter-x")}, result["rejected"]
    assert profiles() == before, profiles()


def event_times(snap, action):
    with patch("time.time", return_value=time.time() - 3600):
        rec = route(snap)
    assert rec["target"], rec
    for event in ("start", action):
        earliest = router.utc_text(time.time())
        assert capacity.target_event(state, rec, event, **({"spent": "2"} if event == "settle" else {}))
        latest = router.utc_text(time.time())
        rows = [json.loads(line) for line in (state / "routes.jsonl").read_text().splitlines()]
        row, = [r for r in rows if r.get("claim_id") == rec["claim_id"] and r.get("event") == event]
        assert earliest <= str(row.get("time")) <= latest, (event, row.get("time"), earliest)


def write_oversized(side):
    mix = {"input": 3, "output": 1, side: 10 ** 400}
    (Path.home() / ".config/noodlebot/inference.json").write_text(json.dumps(dict(base, token_mix=mix)))


def oversized_report(snap, side):
    write_oversized(side)
    result = subprocess.run([sys.executable, "-IB", str(src / "token_mix.py"), "--json"], capture_output=True,
                            text=True, timeout=5)
    assert result.returncode == 0 and "Traceback" not in result.stderr, result.stderr.strip()[-120:]
    data = json.loads(result.stdout)
    assert data["configured"] is None and data["default"] is False, data["configured"] is None
    assert [data[k] for k in ("runs", "uncached_input", "cache_writes", "cache_reads", "output")] == [0] * 5


def oversized_load(snap, side):
    write_oversized(side)
    try:
        targets.load(Path.home() / ".config/noodlebot/inference.json")
    except targets.Invalid as e:
        assert any("token_mix." + side in line for line in e.problems), e.problems
    else:
        raise AssertionError("targets.load accepted a token_mix value too large for a finite number")


check("AC-1/AC-3 F1 decimal settlement", decimal_charge)
check("AC-1/AC-3 F2 live foreground pickup", pickup)
check("AC-1 F3 dispatch adapter restrictions", registry)
check("AC-2 F4 implicit cooldown", cooldown)
for number, case in enumerate(("replay", "empty", "owner", "heads"), 5):
    check(f"AC-4 F{min(number, 7)} {case}", usage, case)
check("AC-3 F8 empty key", empty_key)
check("AC-3 F8 event identity", identity)
check("AC-1 F9 optional schema", schema)
check("AC-4 F9 offline reader", reader)
check("S51-AC-4 replay without session_id", profile_attempts, True)
check("S51-AC-4 equal profile offsets retain both dates", profile_attempts, False)
check("AC-1/S51-AC-3 seven-day pace blocks a claim only when enabled", weekly,
      [(0.85, "0", "0.10", False), (0.80, "0", "0.10", True), (0.80, "1", "0.10", False)])
check("AC-1/S51-AC-3 seven-day pace uses the configured margin", weekly,
      [(0.20, "1", "0.10", True), (0.20, "1", "0.03", False)])
for longer in ("pool", "target"):
    for shorter in ("pool", "target"):
        check(f"AC-2 {longer} +300 and {shorter} +275 in both orders", live_holds,
              (longer, 300), (shorter, 275))
check("AC-4 identical Claude result without uuid or session_id", anonymous_replay, False)
check("AC-4 anonymous replay across --since keeps fresh usage", anonymous_replay, True)
check("AC-2 repeated review cycles advance rung and attempts", cycles)
check("AC-2 findings without a review step advance the implementer", direct_findings)
check("AC-2 a finding after the difficult fallback stops", rejected_fallback, False)
check("AC-2 a reviewed difficult fallback rejected stops", rejected_fallback, True)
check("AC-2 reviewer failure moves only the reviewer ladder", reviewer_failure)
for name in ("slice_reviewer", "final_reviewer"):
    check(f"AC-2 {name} difficult keeps the work and is not repeated", difficult_review, name)
check("AC-2 waiting and refusal in review keep the position", review_holds)
for command in ("start", "pick"):
    check(f"AC-1 router.py {command} does not load capacity.py on import", legacy_wrapper, command)
for case in ("duplicate", "cooldown", "provider cap"):
    check(f"AC-1 {case} refusal reserves nothing", admission_refusal, case)
for action in ("release", "settle"):
    check(f"AC-3 start and {action} rows carry their own event time", event_times, action)
for side in ("input", "output"):
    check(f"AC-4 oversized token_mix {side} is unavailable in the report", oversized_report, side)
    check(f"AC-1 oversized token_mix {side} is rejected by targets.load", oversized_load, side)

def denied(snap, reason, **options):
    before = (state / "capacities.json").read_bytes()
    result = route(snap, **options)
    assert not result["target"] and not result["claim_id"], result
    assert result["rejected"] == {name: reason for name in ("cheap-output", "meter-x")}, result["rejected"]
    assert (state / "capacities.json").read_bytes() == before, (state / "capacities.json").read_bytes()


def admits(snap, **options):
    # The control: with the one refusing input gone, the same request is admitted.
    result = route(snap, **options)
    assert result["target"] and result["claim_id"], result


def corrupt_ledger(snap):
    (state / "capacities.json").write_text("{corrupt")
    denied(snap, "capacities.json is unreadable or corrupt")
    context["seed"]()
    admits(snap)


def unusable_budget(snap):
    context["seed"]()
    budget.write_text("MONTHLY_USD=unusable\n")
    denied(snap, "MONTHLY_USD in the monthly budget file %s must be a finite number, zero or more" % budget)
    budget.unlink()
    admits(snap)


def pool_refusal(snap, entry, passing, reason):
    context["seed"](meter=entry)
    denied(snap, reason)
    context["seed"](meter=passing)
    admits(snap)


def unsupported(snap, request, option):
    context["seed"]()
    denied(snap, "unsupported session kind or guard", **request, **option)
    admits(snap, **request)


def unknown_settlement(snap):
    now = time.time()
    month = capacity.month_of(now)
    context["seed"](meter={"unknown_usd": 3, "months": {month: {"settled_usd": 0, "unknown_usd": 4}}})
    with patch("time.time", return_value=now):
        rec = route(snap)
        assert rec["target"] and (rec["reserve"], rec["unknown_usd"]) == (1.5, 2), rec
        assert capacity.target_event(state, rec, "settle")
        entry = profiles()["meter"]
        assert rec["key"] not in entry["claims"], entry
        assert entry.get("ended") == [{"claim": rec["key"], "time": now, "reserve": 1.5}], entry
        assert (entry["unknown_usd"], entry.get("settled_usd", 0)) == (5, 0), entry
        assert entry["months"] == {month: {"settled_usd": 0, "unknown_usd": 6}}, entry["months"]
        before = (state / "capacities.json").read_bytes()
        assert capacity.target_event(state, rec, "settle") is False
        assert (state / "capacities.json").read_bytes() == before, profiles()


check("AC-1 corrupt ledger admits nothing", corrupt_ledger)
check("AC-1 unusable monthly budget admits nothing", unusable_budget)
# The cap is 25 and the reserve 1.50: an exposure of 23.50 just fits.
for name, field, amount in (("unknown charges", "unknown_usd", lambda usd: usd),
                            ("ended reservations", "ended", lambda usd: [{"reserve": usd, "time": 0}])):
    check(f"AC-1 pool exposure counts {name}", pool_refusal, {field: amount(24)}, {field: amount(23.5)},
          "pool spend cap 25.00 would be exceeded")
check("AC-1 balance hold admits nothing", pool_refusal, {"balance_hold": True}, {"balance_hold": False},
      "balance hold")
check("AC-1 balance below the cap admits nothing", pool_refusal, {"balance_usd": 24}, {"balance_usd": 25},
      "balance below admission budget")
check("AC-1 unsupported session kind admits nothing", unsupported, {}, {"kind": "unsupported"})
check("AC-1 unsupported guard admits nothing", unsupported, {"role": "triage"}, {"guard": "unsupported"})
check("AC-3 unknown charge retains the reservation once", unknown_settlement)
def live_reservation(snap):
    holder = dict(pid=os.getpid(), start=capacity.proc_start(os.getpid()))
    def held(usd):
        return {"claims": {"another": {"time": time.time(), "reserve": usd, "holder": holder}}}
    # No session cap on the pool: only the reservation in the spend exposure can refuse.
    pool = {k: v for k, v in base["pools"]["meter"].items() if k != "max_sessions"}
    snap = snapshot(pools=dict(base["pools"], meter=pool))
    assert "max_sessions" not in snap.pools["meter"].settings
    pool_refusal(snap, held(24), held(23.5), "pool spend cap 25.00 would be exceeded")


def failed_write(snap):
    context["seed"]()

    def unwritable(*args, **options):
        raise OSError("disk full")

    with patch.object(router.target_capacity, "write", unwritable):
        denied(snap, "capacities.json cannot be written")
    assert not any(entry.get("claims") for entry in profiles().values()), profiles()
    admits(snap)


def resumed_report(cut=False):
    folder = state / "demo/node/A"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "harness").write_text("claude-code\n")

    def result(uuid, inputs, outputs):
        models = {"m": dict(inputTokens=inputs, outputTokens=outputs, cacheReadInputTokens=0,
                            cacheCreationInputTokens=0)}
        usage = dict(input_tokens=inputs, output_tokens=outputs, cache_read_input_tokens=0,
                     cache_creation_input_tokens=0)
        return json.dumps(dict(type="result", uuid=uuid, session_id="one", usage=usage, modelUsage=models)) + "\n"

    first = result("a", 10, 5)
    log = first + result("b", 14, 7)
    if cut:
        log += json.dumps(dict(type="assistant", message={"id": "msg2"})) + "\n"
    (folder / "session.jsonl").write_text(log)
    (folder / "target.attempts").write_text("".join(
        json.dumps(dict(attempt=f"one:{i}", offset=pos)) + "\n" for i, pos in enumerate([0, len(first)], 1)))
    output = subprocess.check_output([sys.executable, "-IB", str(src / "token_mix.py"),
                                      "--repo", "org/demo", "--json"], timeout=5)
    return json.loads(output)


def cumulative_resume(snap):
    report = resumed_report()
    counts = tuple(report[k] for k in ("uncached_input", "output", "complete", "incomplete"))
    assert counts == (14, 7, 2, 0), counts


def cut_resume(snap):
    report = resumed_report(cut=True)
    counts = tuple(report[k] for k in ("uncached_input", "output", "complete", "incomplete"))
    assert counts == (10, 5, 1, 1), counts
    report = resumed_report()
    assert (report["complete"], report["incomplete"]) == (2, 0), report


def claimed_elsewhere(snap):
    claim = {"time": time.time(), "reserve": 0, "claim_id": "old", "metered": False}
    context["seed"](openai={"claims": {str(state / "demo/node/A"): claim}})
    denied(snap, "session already claimed")
    context["seed"](openai={"claims": {"another": claim}})
    admits(snap)


def subscription_settlement(snap):
    rec = route(snap, "difficult", guard="reviewer")  # fixed to the subscription target gpt-medium
    assert (rec["target"], rec["metered"]) == ("gpt-medium", False), rec
    assert capacity.target_event(state, rec, "settle", spent="2")
    entry = profiles()["openai"]
    assert rec["key"] not in entry["claims"], entry
    charged = entry.get("settled_usd", 0), entry.get("unknown_usd", 0), entry.get("months", {}), entry.get("ended", [])
    assert charged == (0, 0, {}, []), charged
    # The control: a metered claim settled with the same amount is charged.
    metered = route(snap, key="B")
    assert capacity.target_event(state, metered, "settle", spent="2")
    assert profiles()["meter"]["settled_usd"] == 2, profiles()["meter"]


def missing_operation(snap):
    context["seed"]()
    adapter = harness._targets()._target_module("codex")
    with patch.object(adapter, "handoff", None):
        denied(snap, "missing target operation")
    admits(snap)


def expired_rejection(snap):
    def rejected(left):
        context["seed"](openai={"windows": {"five_hour": {
            "status": "rejected", "utilization": 0.1, "observed": time.time() - 600, "resetsAt": time.time() + left}}})

    options = dict(role="difficult", guard="reviewer")
    rejected(300)
    before = (state / "capacities.json").read_bytes()
    result = route(snap, **options)
    assert not result["target"] and not result["claim_id"], result
    assert result["rejected"] == {"gpt-medium": "five-hour window rejected"}, result["rejected"]
    assert (state / "capacities.json").read_bytes() == before, profiles()
    rejected(-1)
    admits(snap, **options)


def recorded_refusal(snap):
    context["seed"](meter={"balance_hold": True})
    denied(snap, "balance hold")
    log = state / "routes.jsonl"
    assert log.exists(), "no route record"
    row, = [json.loads(line) for line in log.read_text().splitlines()]
    assert (row["target"], row["claim_id"], row["reason"]) == (None, None, "balance hold"), row
    assert row["rejected"] == {name: "balance hold" for name in ("cheap-output", "meter-x")}, row
    context["seed"]()
    admits(snap)
    assert len(log.read_text().splitlines()) == 2


def negative_spend(snap):
    now = time.time()
    month = capacity.month_of(now)
    context["seed"]()
    with patch("time.time", return_value=now):
        rec = route(snap)
        assert rec["target"] and (rec["reserve"], rec["unknown_usd"]) == (1.5, 2), rec
        assert capacity.target_event(state, rec, "settle", spent="-1")
    entry = profiles()["meter"]
    assert rec["key"] not in entry["claims"], entry
    assert entry.get("ended") == [{"claim": rec["key"], "time": now, "reserve": 1.5}], entry
    assert (entry.get("unknown_usd", 0), entry.get("settled_usd", 0)) == (2, 0), entry
    assert entry["months"] == {month: {"settled_usd": 0, "unknown_usd": 2}}, entry["months"]


check("AC-1 pool exposure counts a live claim's reservation", live_reservation)
check("AC-1 failed ledger write admits nothing", failed_write)
check("AC-4 resumed cumulative usage counts each use once", cumulative_resume)
check("AC-3 session claimed in another pool is refused", claimed_elsewhere)
check("AC-3 settling a subscription claim charges no USD", subscription_settlement)
check("AC-1 adapter missing an operation is refused", missing_operation)
check("AC-1 rejected window past its reset no longer holds", expired_rejection)
check("AC-3 a decision that admits nothing is recorded", recorded_refusal)
check("AC-3 negative spend is unknown", negative_spend)
check("AC-4 resumed attempt cut off after its result is incomplete", cut_resume)
sys.exit(bool(context["fails"]))
PY
