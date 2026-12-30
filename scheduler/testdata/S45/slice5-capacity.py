"""S45 admission and usage regressions at the capacity and harness boundaries."""

from unittest.mock import patch

import capacity
import usage


def final_claim(event):
    world = World("final-claim-" + event)
    world.reply(quota(5))
    seeded = world.pick(NOW, "seed")
    now = NOW + 10
    contender = world.claim("contender")
    logdir = Path(world.claim("rejected"))
    if event == "role rejection":
        logdir = logdir / "roles/1"
        logdir.mkdir(parents=True)
    (logdir / "harness").write_text("codex\n")
    (logdir / "profile").write_text("codex\n")

    def reject():
        log = logdir / "session.jsonl"
        log.write_bytes((src / "testdata/harness/codex/limit-none.jsonl").read_bytes())
        os.utime(log, (now, now))

    if event == "role rejection":
        reject()
    snapshots = 0
    crossed = False
    accounting = capacity.accounting

    def after_second_snapshot(*args):
        nonlocal now, snapshots, crossed
        result = accounting(*args)
        snapshots += 1
        if snapshots == 2:
            crossed = True
            if event == "expiry":
                now = NOW + 121
            elif event == "rejection":
                reject()
        return result

    from types import SimpleNamespace

    args = SimpleNamespace(command="select", profiles="codex", claim=contender,
                           priority=True, holder=None, kind=None)
    with patch.dict(os.environ, world.env, clear=True), patch.object(time, "time", side_effect=lambda: now), \
            patch.object(capacity, "accounting", side_effect=after_second_snapshot):
        selected, status = capacity.run(args, now, str(world.state))
    reason = "expired" if event == "expiry" else "usage limit"
    boundary = "after the second snapshot" if event != "role rejection" else "before the loop records a cooldown"
    lapsed = event == "expiry"   # an expired reading refuses nothing (T12)
    check(f"AC-2/S45-AC-3 final claim {'admits' if lapsed else 'refuses'} {event} {boundary}",
          picked(seeded) and (event == "role rejection" or crossed) and status == 0
          and (selected == "codex" and contender in world.claims() if lapsed
               else selected.startswith("none:") and reason in selected and contender not in world.claims())
          and world.claim("seed") in world.claims())


def missing_usage_helper():
    world = World("without-usage-helper")
    world.reply(quota(5))
    release = world.pick(NOW, "release")
    settle = world.pick(NOW, "settle")
    runner = world.root / "without-usage.py"
    runner.write_text("""import sys
sys.modules['usage'] = None
sys.path.insert(0, sys.argv.pop(1))
import capacity
sys.exit(capacity.main())
""")

    def cap(*args):
        return world.run(PYTHON + [str(runner), str(src), "--now", str(NOW + 1), *args],
                         {**world.env, "SCHED_THROTTLE": "0"})

    claim = world.claim("new")
    selected = cap("select", "--profiles", "codex", "--claim", claim)
    check("AC-3 missing usage helper preserves throttle-off Codex claim writes",
          picked(selected) and claim in world.claims())
    for command, seed, extra in (("release", release, []), ("settle", settle, ["--basis", "none"])):
        old = world.claim(command)
        before = old in world.claims()
        result = cap(command, "--profile", "codex", "--claim", old, *extra)
        check(f"AC-3 missing usage helper preserves Codex {command} writes",
              picked(seed) and before and result.returncode == 0 and old not in world.claims())
    result = cap("hold", "--profile", "codex", "--kind", "cooldown", "--until", str(NOW + 60))
    check("AC-3 missing usage helper preserves Codex provider cooldown writes",
          result.returncode == 0 and world.record().get("cooldown_until") == NOW + 60)


def resumed_observations():
    world = World("resumed-observations")
    logdir = Path(world.claim("resumed"))
    (logdir / "harness").write_text("codex\n")
    (logdir / "profile").write_text("codex\n")
    with patch.dict(os.environ, world.env, clear=True):
        first = usage.codex_quota_context()
    with patch.dict(os.environ, {"CODEX_HOME": str(world.root / "other-login")}, clear=True):
        second = usage.codex_quota_context()

    # Feed normalized events at the harness boundary, as Codex returns no
    # numeric utilization in its rejection messages. Its events lack timestamps.
    log = logdir / "session.jsonl"
    marks = logdir / "codex-quota-contexts"
    reset = NOW + 3600
    for when, context, used in ((NOW, first, 0.25), (NOW + 60, second, 0.75)):
        with marks.open("a") as stream:
            stream.write(f"{when} {context}\n")
        with log.open("a") as stream:
            for event in ({"type": "start", "session": f"attempt-{when}", "profile": "codex"},
                          {"type": "usage", "windows": {
                              "five_hour": {"reset": reset, "utilization": used}}}):
                stream.write(json.dumps({**event, "t": None}) + "\n")
        os.utime(log, (when + 1, when + 1))

    with patch.object(time, "time", return_value=NOW + 62), \
            patch.object(usage.harness, "events", side_effect=lambda d, **_: [
                json.loads(line) for line in (Path(d) / "session.jsonl").read_text().splitlines()]):
        for label, context, used in (("original", first, 0.25), ("resumed", second, 0.75)):
            reading = usage.readings(str(world.state), NOW + 62, context)
            five = reading.get("codex", {}).get("five_hour", {})
            check(f"AC-2/S45-AC-3 appended logs retain the {label} attempt's quota observation",
                  first != second and five.get("utilization") == used and five.get("resetsAt") == reset
                  and (label != "original" or five.get("observed", NOW + 60) < NOW + 60))


def projection_equality():
    # Binary-exact fractions put the projection at the threshold while
    # actual utilization is strictly below it.
    five = {"utilization": 0.375, "resetsAt": NOW + usage.FIVE_H // 2, "status": "allowed"}
    hard, soft, _, projected, _ = usage.holds({"five_hour": five}, [], NOW, 0.75, 0.10, False)
    check("AC-3 a projection equal to the limit produces a soft hold",
          projected == 0.75 and not hard and any("projected" in reason for reason in soft))


for event in ("expiry", "rejection", "role rejection"):
    final_claim(event)
missing_usage_helper()
resumed_observations()
projection_equality()
