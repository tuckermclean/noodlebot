"""Lock contention and the scheduler functions at the Codex launch boundary."""

from types import SimpleNamespace
from unittest.mock import patch

import capacity
import usage


def refresh_spacing(explicit):
    world = World("refresh-explicit" if explicit else "refresh-contended")
    clock = NOW
    attempts = []
    waited = False
    lock = usage.codex_quota_lock

    def delayed_lock(root):
        nonlocal clock, waited
        if not waited:
            clock += 10
            waited = True
        return lock(root)

    def unavailable(now):
        attempts.append(now)
        return None, "remote-error"

    args = SimpleNamespace(command="select", profiles="codex", claim=world.claim("read"),
                           priority=True, holder=None, kind=None)

    def select(at):
        return capacity.run(args, clock if at is None else at, str(world.state), fixed_now=at)

    with patch.dict(os.environ, world.env, clear=True), patch.object(time, "time", side_effect=lambda: clock), \
            patch.object(usage, "codex_quota_lock", side_effect=delayed_lock), \
            patch.object(usage.harness, "codex_quota", side_effect=unavailable):
        first, status = select(NOW if explicit else None)
        start = NOW if explicit else NOW + 10
        clock = NOW + 61
        select(NOW + 51 if explicit else None)
        check("AC-2 " + ("explicit clock governs refresh backoff" if explicit else
                        "refresh backoff starts at the clock sampled under the lock"),
              status == 0 and first.startswith("none:") and waited and attempts == [start])
        clock = NOW + 71
        select(NOW + 61 if explicit else None)
        check("AC-2 " + ("explicit clock permits a new attempt after the interval" if explicit else
                        "post-lock refresh allows another attempt after the interval"),
              attempts == [start, start + 61])


refresh_spacing(False)
refresh_spacing(True)

for case in ("paused", "idle", "turn-refused", "stderr-blocked"):
    world = World("launch-" + case)
    now = int(time.time())
    world.reply(quota(95 if case in ("paused", "idle") else 5, now + 3600, 0, now + 259200))
    (world.config / "profiles/alias").write_text("HARNESS=codex\nMAX_SESSIONS=1\n")
    model = dict(name="fake", pool="alias", model="fake", tier=2,
                 efforts=["high"], cost="subscription")
    (world.config / "catalog.json").write_text(json.dumps(
        dict(version=1, models=[model], token_mix={"input": 3, "output": 1})))
    if case in ("turn-refused", "stderr-blocked"):
        (world.config / "models.json").write_text('{"version":2}')
    env = {**world.env, "SCHED_START_GAP": "2"}
    shot = world.run(["bash", str(Path(__file__).with_name("slice10-loop.sh")),
                      str(src), str(world.root), case], env, limit=12)
    print(shot.stdout, end="", flush=True)
    if shot.returncode not in (0, 1) or "== S45 launch boundary complete" not in shot.stdout:
        check(f"AC-3 {case} launch boundary fixture completed ({shot.returncode})", False)
        print(shot.stderr, end="", flush=True)
    elif shot.returncode:
        print(shot.stderr, end="", flush=True)
        failures += 1

print("== S45 slice 10 capacity and launch checks complete", flush=True)

for scenario in ("reclaimed", "pid-failure", "paused-stderr", "idle-stderr", "settlement"):
    world = World("slice11-" + scenario)
    now = int(time.time())
    world.reply(quota(5, now + 3600, 0, now + 259200))
    (world.config / "profiles/alias").write_text("HARNESS=codex\nMAX_SESSIONS=1\n")
    pool = "meter" if scenario == "settlement" else "alias"
    model = dict(name="fake", pool=pool, model="fake", tier=2, efforts=["high"],
                 cost={"input_usd_per_mtok": 1, "output_usd_per_mtok": 1} if pool == "meter" else "subscription")
    (world.config / "catalog.json").write_text(json.dumps(
        dict(version=1, models=[model], token_mix={"input": 3, "output": 1})))
    if scenario in ("reclaimed", "pid-failure"):
        (world.config / "models.json").write_text('{"version":2}')
    case = "s11-" + scenario
    env = {**world.env, "SCHED_START_GAP": "2"}
    shot = world.run(["bash", str(Path(__file__).with_name("slice10-loop.sh")),
                      str(src), str(world.root), case], env, limit=16)
    print(shot.stdout, end="", flush=True)
    if shot.returncode not in (0, 1) or f"== S45 slice 11 {case} complete" not in shot.stdout:
        check(f"AC-3 {case} fixture reached completion ({shot.returncode})", False)
        print(shot.stderr, end="", flush=True)
    elif shot.returncode:
        check(f"AC-3 {case} behavior", False)
        print(shot.stderr, end="", flush=True)
