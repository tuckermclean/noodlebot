"""Check the app-server protocol, capacity ledger and router through their offline entry points."""

from copy import deepcopy
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys
import time

src, scratch = map(Path, sys.argv[1:])
sys.path.insert(0, str(src))
import report

NOW = 1900000000
SHAPE = json.loads(Path(__file__).with_name("rate-limits.json").read_text())
PYTHON = [sys.executable, "-I", "-B"]
MARKERS = ("S45-SYNTHETIC-ACCOUNT", "S45-SYNTHETIC-CREDENTIAL")
failures = 0


def check(name, success):
    global failures
    print(f"{'PASS' if success else 'FAIL'}: S45-{name}", flush=True)
    failures += not success


def json_file(path):
    try:
        return json.loads(path.read_text())
    except (FileNotFoundError, ValueError):
        return {}


def read(path):
    return path.read_text() if path.exists() else ""


def normalized(record, key, used, reset, observed):
    window = record.get("windows", {}).get(key, {})
    return (type(window.get("utilization")) in (int, float)
            and abs(window["utilization"] - used) < 1e-9
            and window.get("resetsAt") == reset
            and window.get("observed") == observed
            and window.get("status", "allowed") == "allowed")


def held(result, pattern=None):
    return (result.returncode == 0 and result.stdout.startswith("none:")
            and (pattern is None or re.search(pattern, result.stdout, re.I) is not None))


def picked(result, name="codex"):
    return result.returncode == 0 and result.stdout.strip() == name


class World:
    def __init__(self, name):
        self.root = scratch / name
        self.home = self.root / "home"
        self.data = self.root / "data"
        self.state = self.data / "state"
        self.config = self.home / ".config/noodlebot"
        profiles = self.config / "profiles"
        profiles.mkdir(parents=True)
        (profiles / "alias").write_text("HARNESS=codex\n")
        (profiles / "meter").write_text(
            "AUTH=api-key\nMETERED=1\nSPEND_LIMIT_USD=1\nSPEND_RESERVE_USD=1\n"
            f"TOKEN_FILE={self.root / 'meter-key'}\n")
        (self.root / "meter-key").write_text("stand-in\n")
        (self.config / "oauth-token").write_text("stand-in\n")
        codex_home = self.root / "codex-home"
        codex_home.mkdir()
        (codex_home / "fake-login").write_text("chatgpt\n")
        self.response = self.root / "response"
        self.log = self.root / "methods"
        self.env = dict(HOME=str(self.home), NOODLEBOT_DATA=str(self.data),
                        PATH=f"{scratch / 'bin'}:{os.environ['PATH']}", TZ="UTC",
                        CODEX_HOME=str(codex_home), S45_EXPECT_CODEX_HOME=str(codex_home),
                        OPENAI_API_KEY=MARKERS[1], S45_REQUESTS=str(self.log), S45_RESPONSE=str(self.response),
                        S45_FAKE_CODEX=str(src / "testdata/harness/codex/codex"),
                        SCHED_THROTTLE="1", USAGE_5H_LIMIT="0.90", SCHED_START_GAP="0")

    def reply(self, result):
        temp = self.response.with_suffix(".tmp")
        temp.write_text(result if isinstance(result, str) else json.dumps(result))
        temp.replace(self.response)

    def methods(self):
        return read(self.log).splitlines()

    def count(self):
        return self.methods().count("account/rateLimits/read")

    def record(self, profile="codex"):
        return json_file(self.state / "capacities.json").get("profiles", {}).get(profile, {})

    def claims(self, profile="codex"):
        return self.record(profile).get("claims", {})

    def cap(self, now, *args, env=None, background=False):
        command = PYTHON + [str(src / "capacity.py"), "--now", str(now), *args]
        child_env = {**self.env, **(env or {})}
        if background:
            return subprocess.Popen(command, env=child_env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        return self.run(command, child_env)

    def run(self, command, env, limit=6):
        try:
            return subprocess.run(command, env=env, capture_output=True, text=True, timeout=limit)
        except subprocess.TimeoutExpired:
            return subprocess.CompletedProcess(command, 124, "", "")

    def claim(self, name, repo="repo"):
        path = self.state / repo / "node" / name
        path.mkdir(parents=True, exist_ok=True)
        return str(path)

    def pick(self, now, name, *flags, profiles="codex", repo="repo", env=None, background=False):
        return self.cap(now, "select", "--profiles", profiles, "--claim", self.claim(name, repo),
                        *flags, env=env, background=background)

    def sanitized(self, *results):
        values = [r.stdout + r.stderr for r in results]
        values += [p.read_text(errors="replace") for p in self.root.rglob("*")
                   if p.is_file() and p != self.response]
        return not any(marker in value for marker in MARKERS for value in values)


def quota(used=12.5, five_reset=NOW + 3600, week_used=37, week_reset=NOW + 259200):
    shape = deepcopy(SHAPE)
    for snap in (shape["rateLimits"], shape["rateLimitsByLimitId"]["codex"]):
        snap["primary"].update(usedPercent=used, resetsAt=five_reset)
        snap["secondary"].update(usedPercent=week_used, resetsAt=week_reset)
    return shape


def quota_cases():
    for label, shape, five, weekly in valid_replies():
        world = World(label)
        shape["accountId"], shape["token"] = MARKERS
        for snapshot in shape.get("rateLimitsByLimitId", {}).values():
            snapshot["accountId"], snapshot["token"] = MARKERS
        world.reply(shape)
        result = world.pick(NOW, "read")
        record = world.record()
        want_week = (normalized(record, "seven_day", 0.37, NOW + 259200, NOW)
                     if weekly else "seven_day" not in record.get("windows", {}))
        check(f"AC-1 {label} yields normalized usage, reset and observation",
              picked(result) and normalized(record, "five_hour", five, NOW + 3600, NOW) and want_week)
        check(f"AC-1 {label} only initializes and reads subscription quota",
              world.methods() in (["initialize", "account/rateLimits/read"],
                                  ["initialize", "initialized", "account/rateLimits/read"]))
        check(f"AC-1 {label} keeps diagnostics and state free of account and credential markers",
              world.count() == 1 and world.sanitized(result))

    for label, shape in invalid_replies():
        world = World(label)
        world.reply(shape)
        result = world.pick(NOW, "read", "--priority")
        check(f"AC-1 {label} establishes no five-hour headroom",
              world.count() == 1 and picked(result) and world.claim("read") in world.claims()
              and not world.record().get("windows", {}).get("five_hour") and world.sanitized(result))
        if label == "timeout":
            world.reply(quota())
            restored = world.pick(NOW + 61, "after-timeout")
            check("AC-1 app-server reply after timeout restores the read",
                  picked(restored) and world.count() == 2
                  and normalized(world.record(), "five_hour", 0.125, NOW + 3600, NOW + 61))


def valid_replies():
    named = quota()
    named["rateLimits"]["primary"]["usedPercent"] = 99
    selected = named["rateLimitsByLimitId"]["codex"]
    selected["primary"], selected["secondary"] = selected["secondary"], selected["primary"]
    named["rateLimitsByLimitId"]["unrelated"] = {**named["rateLimits"], "limitId": "unrelated"}
    yield "named-reversed-windows", named, 0.125, True
    old = quota(0)
    del old["rateLimitsByLimitId"]
    yield "matching-default", old, 0, True
    no_week = quota()
    no_week["rateLimitsByLimitId"]["codex"]["secondary"] = None
    yield "five-hour-only", no_week, 0.125, False


def invalid_replies():
    unrelated = quota()
    unrelated["rateLimits"]["limitId"] = "other"
    unrelated["rateLimitsByLimitId"] = {"other": unrelated["rateLimits"]}
    yield "unrelated-limit", unrelated
    omitted = quota()
    omitted["rateLimitsByLimitId"] = {}
    yield "named-map-skips-codex", omitted

    for label, updates in (
        ("duplicate-five-hour", {"secondary": SHAPE["rateLimits"]["primary"]}),
        ("wrong-duration", {"primary": {**SHAPE["rateLimits"]["primary"], "windowDurationMins": 60}}),
        ("missing-five-hour", {"primary": None}),
    ):
        shape = quota()
        shape["rateLimitsByLimitId"]["codex"].update(updates)
        yield label, shape

    for label, field, value in (
        ("missing-use", "usedPercent", None),
        ("boolean-use", "usedPercent", True),
        ("nonfinite-use", "usedPercent", float("nan")),
        ("negative-use", "usedPercent", -1),
        ("over-100-use", "usedPercent", 101),
        ("reset-is-now", "resetsAt", NOW),
        ("nonnumeric-reset", "resetsAt", "later"),
    ):
        shape = quota()
        window = shape["rateLimitsByLimitId"]["codex"]["primary"]
        if value is None:
            del window[field]
        else:
            window[field] = value
        yield label, shape

    yield "malformed", "malformed"
    yield "remote-error", "error"
    yield "timeout", "timeout"


def capacity_cases():
    missing = World("missing")
    missing.reply("error")
    refusal = missing.pick(NOW, "missing")
    summary = dict(report.profile_states(str(missing.state / "repo"), NOW)).get("codex", "")
    check("AC-2 missing quota is visible and admits",
          picked(refusal) and missing.claim("missing") in missing.claims()
          and missing.record().get("available") is True
          and re.search(r"missing|no .*read|unknown|unavailable", summary, re.I)
          and re.search(r"\beligible\b", summary))

    world = World("age")
    world.reply(quota())
    first = world.pick(NOW, "initial")
    check("AC-2 capacity publishes the current reading with its reset and observation",
          picked(first) and normalized(world.record(), "five_hour", 0.125, NOW + 3600, NOW))

    world.reply("error")
    reused = world.pick(NOW + 60, "reuse", profiles="alias", repo="second")
    check("AC-2 a second repository and alias share the observation within 60 seconds",
          picked(reused, "alias") and world.count() == 1
          and normalized(world.record("alias"), "five_hour", 0.125, NOW + 3600, NOW))

    stale = world.pick(NOW + 61, "failed-refresh")
    again = world.pick(NOW + 120, "after-failure", repo="second")
    summary = dict(report.profile_states(str(world.state / "repo"), NOW + 120)).get("codex", "")
    check("AC-2 a failed refresh preserves a still-usable reading, displays age and stale, and backs off",
          picked(stale) and picked(again) and world.count() == 2
          and normalized(world.record(), "five_hour", 0.125, NOW + 3600, NOW)
          and re.search(r"(read 2m ago|120\s*(s|sec))", summary, re.I)
          and "stale" in (summary + json.dumps(world.record())).lower()
          and world.sanitized(stale, again))

    expired = world.pick(NOW + 121, "expired", "--priority")
    summary = dict(report.profile_states(str(world.state / "repo"), NOW + 121)).get("codex", "")
    check("AC-2 quota older than 120 seconds is visibly expired and still admits below its limit",
          picked(expired) and world.claim("expired") in world.claims()
          and world.record().get("available") is True and "expired" in summary.lower())

    world.reply(quota(20))
    recovered = world.pick(NOW + 182, "recovered")
    check("AC-2 a fresh valid read restores eligibility after expiration",
          picked(recovered) and normalized(world.record(), "five_hour", 0.20, NOW + 3600, NOW + 182))

    reset = World("reset")
    reset.reply(quota(five_reset=NOW + 20))
    before = reset.pick(NOW, "before")
    after = reset.pick(NOW + 21, "after", "--priority")
    check("AC-2 the five-hour reset expires a reading even during refresh backoff",
          picked(before) and picked(after) and reset.count() == 1
          and reset.claim("after") in reset.claims())


def concurrent_case():
    world = World("concurrent")
    world.reply(quota())
    initial = world.pick(NOW, "initial")
    unrelated = world.pick(NOW, "unrelated", profiles="anthropic")
    gate = world.root / "reply-gate"
    world.reply(quota(90))
    first = world.pick(NOW + 61, "first", env={"S45_REPLY_GATE": str(gate)}, background=True)
    others = []
    unlocked = False
    try:
        deadline = time.monotonic() + 2
        while world.count() < 2 and first.poll() is None and time.monotonic() < deadline:
            time.sleep(0.02)
        blocked = world.count() == 2 and first.poll() is None
        if blocked:
            # This mutation must finish while the quota server is blocked waiting for the test's gate.
            release = world.cap(NOW + 61, "release", "--profile", "anthropic",
                                "--claim", world.claim("unrelated"), background=True)
            others.append(release)
            try:
                unlocked = release.wait(timeout=1.5) == 0 and first.poll() is None
            except subprocess.TimeoutExpired:
                pass
        selectors = [world.pick(NOW + 61, "other", profiles="alias", repo=f"r{i}", background=True)
                     for i in range(3)]
        others.extend(selectors)
        # Let every selector reach the contention point. A correct implementation may
        # wait on the in-flight refresh or use the previous still-usable observation.
        deadline = time.monotonic() + 1
        while blocked and world.count() == 2 and any(p.poll() is None for p in selectors):
            if time.monotonic() >= deadline:
                break
            time.sleep(0.02)
        gate.touch()
        output, _ = first.communicate(timeout=6)
        normal = all(p.wait(timeout=6) == 0 for p in selectors)
        check("AC-2 concurrent selectors across repositories and aliases share one refresh",
              picked(initial) and blocked and normal and world.count() == 2)
        check("AC-2 unrelated ledger writes complete while the quota refresh is in flight",
              picked(unrelated, "anthropic") and unlocked
              and world.claim("unrelated") not in world.claims("anthropic"))
        after = world.pick(NOW + 62, "after-refresh", "--priority", profiles="alias", repo="r4")
        check("AC-3 no selector claims Codex after the reserve hold engages",
              output.startswith("none:") and first.returncode == 0 and held(after)
              and world.claim("first") not in world.claims()
              and world.claim("after-refresh", "r4") not in world.claims("alias"))
    except subprocess.TimeoutExpired:
        for name in (
            "AC-2 concurrent selectors across repositories and aliases share one refresh",
            "AC-2 ledger writes complete while the quota refresh is in flight",
            "AC-3 no selector claims Codex after the reserve hold engages",
        ):
            check(name + " (fixture deadline)", False)
    finally:
        gate.touch()
        for process in [first, *others]:
            if process.poll() is None:
                process.kill()
            process.communicate()


def rejection_case():
    world = World("provider-rejection")
    now = int(time.time())
    world.reply(quota(5, now + 3600, 0, week_reset=now + 259200))
    session = Path(world.claim("old-session"))
    (session / "profile").write_text("codex\n")
    (session / "harness").write_text("codex\n")
    (session / "session.jsonl").write_bytes(
        (src / "testdata/harness/codex/limit-none.jsonl").read_bytes())
    os.utime(session / "session.jsonl", (now, now))
    before = world.pick(now + 60, "before-reset", "--priority", env={"SCHED_THROTTLE": "0"})
    after = world.pick(now + 301, "after-reset", "--priority", env={"SCHED_THROTTLE": "0"})
    check("AC-3 throttle off preserves the independent S27 provider rejection until reset",
          held(before, r"usage limit until") and picked(after)
          and world.claim("before-reset") not in world.claims())


def admission_cases():
    missing = World("missing-priority")
    missing.reply("error")
    before = missing.pick(NOW, "priority", "--priority")
    after = missing.pick(NOW, "throttle-off", "--priority", env={"SCHED_THROTTLE": "0"})
    check("AC-3 missing headroom admits priority and throttle off permits the same route",
          picked(before) and picked(after) and missing.claim("priority") in missing.claims())

    reserve = World("reserve")
    reserve.reply(quota(90))
    ordinary = reserve.pick(NOW, "plain")
    priority = reserve.pick(NOW, "priority", "--priority")
    check("AC-3 actual usage at the 90% reserve holds ordinary and priority starts before the claim",
          held(ordinary) and held(priority) and not reserve.claims())
    off = reserve.pick(NOW, "throttle-off", "--priority", env={"SCHED_THROTTLE": "0"})
    check("AC-3 disabling the throttle bypasses the reserve hold",
          reserve.count() == 1 and picked(off) and reserve.claim("throttle-off") in reserve.claims())

    for name, used, reset, weekly in (("projection", 80, 14400, 0), ("weekly-pace", 5, 3600, 95)):
        world = World(name)
        world.reply(quota(used, NOW + reset, weekly))
        ordinary = world.pick(NOW, "plain", env={"USAGE_7D_PACE": "1"})
        priority = world.pick(NOW, "priority", "--priority", env={"USAGE_7D_PACE": "1"})
        reason = r"project" if name == "projection" else r"pace"
        check(f"AC-3 {name} remains a soft hold below the actual five-hour reserve",
              held(ordinary, reason) and picked(priority) and world.claim("plain") not in world.claims())

    router = World("router")
    ladder = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
    roles = ("orchestrator", "triage", "pickup", "tester", "implementer",
             "slice_reviewer", "final_reviewer", "difficult")
    (router.config / "models.json").write_text(json.dumps(dict(version=2, **dict.fromkeys(roles, ladder))))
    models = [
        dict(name="cx", pool="codex", model="cx-id", tier=2, efforts=["high"], cost="subscription"),
        dict(name="pay", pool="meter", model="pay-id", tier=2, efforts=["high"], cost={"input_usd_per_mtok": 1, "output_usd_per_mtok": 1}),
    ]
    (router.config / "catalog.json").write_text(json.dumps(dict(version=1, models=models, token_mix={"input": 3, "output": 1})))
    # router.py uses the real clock. Give the snapshot synthetic resets relative
    # to this clock, and use a missing read for the failover case on a new root.
    now = int(time.time())
    router.reply(quota(5, now + 3600, 0, week_reset=now + 259200))
    router.env["SCHED_PROFILES"] = "codex,meter"

    catalog_check = router.run(PYTHON + [str(src / "catalog.py"), "check",
                                       str(router.config / "catalog.json")], router.env)
    check("AC-3 router fixture catalog is valid", catalog_check.returncode == 0)

    def route(name, env, priority=False):
        claim = router.claim(name, repo="router")
        args = ["start", "--state", claim, "--kind", "triage", "--role", "triage",
                "--unit", f"issue/{name}"]
        if priority:
            args.append("--priority")
        return router.run(PYTHON + [str(src / "router.py"), *args], env)

    def pool(result, want):
        try:
            return result.returncode == 0 and json.loads(result.stdout)["pool"] == want
        except (KeyError, ValueError):
            return False

    meter_only = {**router.env, "SCHED_PROFILES": "meter", "NOODLEBOT_DATA": str(router.root / "meter-control")}
    first_meter = route("meter-control", meter_only)
    second_meter = route("meter-control-blocked", meter_only)
    check("AC-3 router control reserves the metered budget and refuses a second reservation",
          pool(first_meter, "meter") and second_meter.returncode == 1
          and "admission budget" in second_meter.stdout)

    headroom = route("headroom", router.env)
    check("AC-3 ordinary Codex routing with headroom keeps the subscription first",
          pool(headroom, "codex") and router.count() == 1)

    fallback = router.root / "fallback"
    router.reply(quota(95, now + 3600, 0, week_reset=now + 259200))
    env = {**router.env, "NOODLEBOT_DATA": str(fallback), "CODEX_HOME": str(router.root / "other-login"),
           "S45_EXPECT_CODEX_HOME": str(router.root / "other-login")}
    Path(env["CODEX_HOME"]).mkdir()
    (Path(env["CODEX_HOME"]) / "fake-login").write_text("chatgpt\n")
    pay = route("fallback", env, priority=True)
    capped = route("meter-budget", env, priority=True)
    ledger = json_file(fallback / "state/capacities.json").get("profiles", {})
    reservations = ledger.get("meter", {}).get("claims", {})
    check("AC-3 a priority route without Codex headroom falls back and respects the metered budget",
          pool(pay, "meter") and not ledger.get("codex", {}).get("claims")
          and list(reservations) == [router.claim("fallback", repo="router")]
          and next(iter(reservations.values()))["reserve"] == 1
          and capped.returncode == 1 and "admission budget" in capped.stdout)


scratch.mkdir()
(scratch / "bin").mkdir()
binary = scratch / "bin/codex"
binary.write_text("""#!/bin/sh
case ${1:-} in
exec) echo unexpected-model-turn >>"$S45_REQUESTS" ;;
esac
exec "$S45_FAKE_CODEX" "$@"
""")
binary.chmod(0o755)
if os.environ.get("S45_SLICE_3") == "1":
    runpy.run_path(str(Path(__file__).with_name("slice3-capacity.py")), init_globals=globals())
    runpy.run_path(str(Path(__file__).with_name("slice5-capacity.py")), init_globals=globals())
    runpy.run_path(str(Path(__file__).with_name("slice7-capacity.py")), init_globals=globals())
    print("== S45 slice 3 capacity checks complete", flush=True)
    sys.exit(bool(failures))
quota_cases()
capacity_cases()
concurrent_case()
admission_cases()
rejection_case()
runpy.run_path(str(Path(__file__).with_name("review-cases.py")), init_globals=globals())
print("== S45 protocol, capacity and router checks complete", flush=True)
sys.exit(bool(failures))
