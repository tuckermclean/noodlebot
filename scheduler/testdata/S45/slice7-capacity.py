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
    check(f"AC-2/S45-AC-3 claim publication refuses {event} after ledger preparation",
          picked(seed) and prepared and status == 0 and selected.startswith("none:")
          and reason in selected and contender not in world.claims()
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
