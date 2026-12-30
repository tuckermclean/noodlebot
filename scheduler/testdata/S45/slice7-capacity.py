"""Exercise a late quota change and reporting across login contexts."""

from types import SimpleNamespace
from unittest.mock import patch

import capacity
import usage


def claim_publication(event):
    world = World("publication-" + event)
    world.reply(quota(5))
    seed = world.pick(NOW, "seed")
    contender = world.claim("contender")
    rejected = Path(world.claim("producer"))
    (rejected / "profile").write_text("codex\n")
    (rejected / "harness").write_text("codex\n")
    now = NOW + 10
    prepared = False
    dump = json.dump

    def after_serializing(document, stream, *args, **kwargs):
        nonlocal now, prepared
        dump(document, stream, *args, **kwargs)
        claims = document.get("profiles", {}).get("codex", {}).get("claims", {})
        if contender not in claims or prepared:
            return
        prepared = True
        if event == "expiry":
            now = NOW + 121
        else:
            log = rejected / "session.jsonl"
            log.write_bytes((src / "testdata/harness/codex/limit-none.jsonl").read_bytes())
            os.utime(log, (now, now))

    args = SimpleNamespace(command="select", profiles="codex", claim=contender,
                           priority=True, holder=None, kind=None)
    with patch.dict(os.environ, world.env, clear=True), patch.object(time, "time", side_effect=lambda: now), \
            patch.object(json, "dump", side_effect=after_serializing):
        selected, status = capacity.run(args, now, str(world.state))
    check(f"AC-2 publication fixture prepared the {event} contender",
          picked(seed) and prepared)
    reason = "expired" if event == "expiry" else "usage limit"
    lapsed = event == "expiry"   # an expired reading refuses nothing (T12)
    check(f"AC-2/S45-AC-3 claim publication {'admits' if lapsed else 'refuses'} {event} after ledger preparation",
          picked(seed) and prepared and status == 0
          and (selected == "codex" and contender in world.claims() if lapsed
               else selected.startswith("none:") and reason in selected and contender not in world.claims())
          and world.claim("seed") in world.claims())


def report_shared_cap():
    world = World("report-shared-cap")
    (world.config / "profiles/codex").write_text("HARNESS=codex\nMAX_SESSIONS=1\n")
    target_env = {"CODEX_HOME": str(world.root / "target-login"), "SCHED_THROTTLE": "0"}
    with patch.dict(os.environ, {**world.env, **target_env}, clear=True):
        context = usage.codex_quota_context()
    target = world.state / "target"
    target.mkdir(parents=True)
    (target / "codex-quota-policy").write_text(f"{context} 0 0.75 0.10 0\n")
    historical = world.pick(NOW, "history", env=target_env)
    world.reply(quota(5))
    start = world.pick(NOW + 1, "running", "--holder", str(os.getpid()))
    refused = world.pick(NOW + 2, "blocked")
    cap_is_full = picked(historical) and picked(start) and held(refused, "session cap 1 reached")
    check("AC-2 reporting fixture filled the shared session cap", cap_is_full)
    # The third loop has never selected a profile, and the target last
    # selected it before the shared cap filled. Both report the live cap.
    unseen = world.state / "unseen"
    unseen.mkdir()
    (unseen / "codex-quota-policy").write_text(f"{'a' * 64} 0 0.75 0.10 0\n")
    for label, state in (("without history", unseen), ("with older history", target)):
        rows = report.profile_list(str(state), NOW + 2)
        check(f"AC-2 login overlay {label} preserves the current shared session cap",
              cap_is_full
              and len(rows) == 1 and rows[0][0] == "codex"
              and "ineligible" in rows[0][1] and any("session cap 1 reached" in r for r in rows[0][2]))


for event in ("expiry", "provider rejection"):
    claim_publication(event)
report_shared_cap()
print("== S45 slice 7 capacity checks complete", flush=True)


def pending_at_publication():
    world = World("pending-at-publication")
    (world.config / "profiles/codex").write_text("HARNESS=codex\nMAX_SESSIONS=1\n")
    world.env["SCHED_START_GAP"] = "2"
    world.reply(quota(5))
    first = world.claim("first")
    now = NOW
    dump = json.dump

    def slow_preparation(document, stream, *args, **kwargs):
        nonlocal now
        dump(document, stream, *args, **kwargs)
        if first in document.get("profiles", {}).get("codex", {}).get("claims", {}):
            now = NOW + 3

    args = SimpleNamespace(command="select", profiles="codex", claim=first,
                           priority=False, holder=None, kind=None)
    with patch.dict(os.environ, world.env, clear=True), patch.object(time, "time", side_effect=lambda: now), \
            patch.object(json, "dump", side_effect=slow_preparation):
        selected, status = capacity.run(args, NOW, str(world.state))
    ready = (status == 0 and selected == "codex" and now == NOW + 3
             and first in world.claims() and not (Path(first) / "session.pid").exists())
    check("AC-3 pending-slot control published the first claim without a PID after the fake gap", ready)
    second = world.pick(now, "second", repo="next")
    check("AC-3 newly published pending slot blocks a second claim at the pool cap",
          ready and held(second, r"session cap 1 reached: 0 running, 1 pending")
          and first in world.claims() and world.claim("second", "next") not in world.claims())


def report_provider_reset():
    world = World("report-provider-reset")
    (world.config / "profiles/codex").write_text("HARNESS=codex\nCOOLDOWN=30\n")
    world.reply(quota(5))
    target = world.state / "repo"
    initial = world.pick(NOW, "login-history")
    with patch.dict(os.environ, world.env, clear=True):
        context = usage.codex_quota_context()
    (target / "codex-quota-policy").write_text(f"{context} 1 0.90 0.10 0\n")
    other_home = world.root / "other-login"
    other_home.mkdir()
    other = {"CODEX_HOME": str(other_home), "S45_EXPECT_CODEX_HOME": str(other_home)}
    producer = Path(world.claim("producer", "other"))
    (producer / "profile").write_text("codex\n")
    (producer / "harness").write_text("codex\n")
    log = producer / "session.jsonl"
    log.write_bytes((src / "testdata/harness/codex/limit-none.jsonl").read_bytes())
    os.utime(log, (NOW + 10, NOW + 10))
    world.reply(quota(7))
    reason = f"usage limit until {NOW + 40}"
    blocked = world.pick(NOW + 11, "held", repo="other", env=other)
    _, before, reasons = next(iter(report.profile_list(str(target), NOW + 39)), ("", "", []))
    control = (picked(initial) and held(blocked, reason)
               and world.record().get("quota_context") not in (None, context)
               and "5-hour 5%" in before and "quota current" in before
               and "ineligible" in before and reason in reasons)
    check("AC-2 login overlay control renders below-reserve history and the live provider refusal", control)
    _, after, reasons = next(iter(report.profile_list(str(target), NOW + 41)), ("", "", []))
    check("AC-2 login overlay renders eligibility after the provider reset",
          control and "5-hour 5%" in after and "quota current" in after
          and "; eligible;" in after and not reasons)


pending_at_publication()
report_provider_reset()
print("== S45 slice 9 capacity checks complete", flush=True)


runpy.run_path(str(Path(__file__).with_name("slice10-capacity.py")), init_globals=globals())
