"""T12: a missing, old or partial Codex quota reading admits; a reported window holds until its reset."""

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import shlex
import sys
import time
from types import SimpleNamespace
from unittest.mock import patch

# S45's World, fake app server and helpers: its module up to where it starts running its own cases.
S45 = Path(__file__).resolve().parent.parent / "S45"
shared = {"__file__": str(S45 / "capacity-cases.py"), "__name__": "s45"}
exec(compile((S45 / "capacity-cases.py").read_text().split("\nscratch.mkdir()\n")[0], shared["__file__"], "exec"), shared)
World, quota, picked, held, normalized, read = (shared[n] for n in
                                               ("World", "quota", "picked", "held", "normalized", "read"))
src, scratch, NOW, PYTHON = (shared[n] for n in ("src", "scratch", "NOW", "PYTHON"))
import capacity   # noqa: E402  (src is on the path now)
import report     # noqa: E402
import usage      # noqa: E402

WEEK = 259200
failures = 0


def check(name, success, detail=""):
    global failures
    print(f"{'PASS' if success else 'FAIL'}: T12-{name}", flush=True)
    if not success and detail:
        print("      " + " ".join(str(detail).split())[:240], flush=True)
    failures += not success


def shaped(used=12.5, week=37, five=True, weekly=True, five_reset=NOW + 3600, week_reset=NOW + WEEK):
    """quota() as Codex shapes it: a lone weekly window is the primary (10080 minutes) and secondary is null."""
    reply = quota(used, five_reset, week, week_reset)
    for snap in (reply["rateLimits"], reply["rateLimitsByLimitId"]["codex"]):
        if not five:
            snap["primary"], snap["secondary"] = snap["secondary"], None
        elif not weekly:
            snap["secondary"] = None
    return reply


def said(result):
    return result.stdout + result.stderr


def window_said(result, phrase):
    """A capacity output line about the codex profile says PHRASE."""
    return any("codex" in line.lower() and phrase in line for line in said(result).splitlines())


def shown_current(result, percent):
    """A line prints PERCENT without saying that its window has expired."""
    return any(percent in line and "expired" not in line for line in said(result).splitlines())


def stamp(world, at):
    return datetime.fromtimestamp(at, timezone.utc).isoformat()


def views(world, at):
    """(label, profile row, throttle line) of the status issue and status.sh at time AT."""
    repo = world.state / "repo"
    repo.mkdir(parents=True, exist_ok=True)
    (world.state / "usage.json").write_text("{}")
    bin_dir = world.root / "bin"
    bin_dir.mkdir(exist_ok=True)
    clock = world.root / "clock"
    clock.write_text(str(at))
    for path, text in (
        (bin_dir / "gh", "echo '[]'"),
        (world.config / "token", "echo offline-token"),
        (bin_dir / "python3", 'while [ "$1" = -I ] || [ "$1" = -B ] || [ "$1" = -S ]; do shift; done\n'
         f'exec {shlex.quote(sys.executable)} -I -B {shlex.quote(str(S45 / "clocked.py"))} "$@"'),
    ):
        path.write_text(f"#!/bin/sh\n{text}\n")
        path.chmod(0o755)
    env = {**world.env, "PATH": f"{bin_dir}:{world.env['PATH']}", "S45_CLOCK": str(clock),
           "NOODLEBOT_NOW": stamp(world, at)}
    with patch.dict(os.environ, env, clear=True), patch.object(time, "time", return_value=at):
        issue = report.usage_lines(str(repo))
    cli = world.run(["bash", str(src / "status.sh"), "offline/repo"], env)
    for label, lines, prefix, throttle in (("status issue", issue, "- **Profile codex:**", "- **Throttle:**"),
                                           ("status.sh", cli.stdout.splitlines(), "profile codex:", "usage:")):
        yield (label, next((x for x in lines if x.startswith(prefix)), ""),
               next((x for x in lines if x.startswith(throttle)), "").lower())


def routed(world):
    ladder = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
    roles = ("orchestrator", "triage", "pickup", "tester", "implementer", "slice_reviewer", "final_reviewer",
             "difficult")
    (world.config / "models.json").write_text(json.dumps(dict(version=2, **dict.fromkeys(roles, ladder))))
    model = dict(name="cx", pool="codex", model="cx-id", tier=2, efforts=["high"], cost="subscription")
    (world.config / "catalog.json").write_text(
        json.dumps(dict(version=1, models=[model], token_mix={"input": 3, "output": 1})))


def role_start(world, name, env=None):
    routed(world)
    result = world.run(PYTHON + [str(src / "router.py"), "start", "--state", world.claim(name), "--kind", "triage",
                                 "--role", "tester", "--unit", f"issue/{name}"],
                       {**world.env, "SCHED_PROFILES": "codex", **(env or {})}, limit=10)
    try:
        ok = result.returncode == 0 and json.loads(result.stdout)["pool"] == "codex"
    except (KeyError, ValueError):
        ok = False
    return ok, result


def claimed(world, result, name):
    return picked(result) and world.claim(name) in world.claims()


def weekly_only():
    world = World("weekly-only")
    world.reply(shaped(five=False))
    ordinary = world.pick(NOW, "plain")
    priority = world.pick(NOW, "priority", "--priority")
    check("AC-1 a weekly-only reply admits an ordinary and a priority start",
          claimed(world, ordinary, "plain") and claimed(world, priority, "priority"), said(ordinary))
    check("AC-1 capacity output says a weekly-only reply's five-hour window is not reported",
          claimed(world, ordinary, "plain") and window_said(ordinary, "five-hour window not reported"),
          said(ordinary) or "(no capacity output)")
    record = world.record()
    check("AC-1 the weekly window's usage and reset are stored, and no five-hour window",
          normalized(record, "seven_day", 0.37, NOW + WEEK, NOW) and "five_hour" not in record.get("windows", {}),
          record.get("windows"))
    for label, row, _ in views(world, NOW + 120):
        check(f"AC-1 {label} shows the weekly reading with its age and the five-hour window as not reported",
              "7-day 37%" in row and re.search(r"read 2m ago|120\s*(s|sec)", row)
              and re.search(r"(5-hour|five-hour)[^;]*not reported", row, re.I)
              and re.search(r"\beligible\b", row), row)

    world = World("weekly-pace")
    world.reply(shaped(week=95, five=False))
    pace = {"USAGE_7D_PACE": "1"}
    ordinary = world.pick(NOW, "plain", env=pace)
    priority = world.pick(NOW, "priority", "--priority", env=pace)
    check("AC-1 the weekly pace hold applies to a weekly-only reading and a priority start passes it",
          held(ordinary, "pace|weekly|7-day") and world.claim("plain") not in world.claims()
          and claimed(world, priority, "priority"), said(ordinary) + said(priority))

    world = World("weekly-rejection")
    world.reply(shaped(five=False))
    session = Path(world.claim("old-session"))
    (session / "profile").write_text("codex\n")
    (session / "harness").write_text("codex\n")
    log = session / "session.jsonl"
    log.write_bytes((src / "testdata/harness/codex/limit-none.jsonl").read_bytes())
    os.utime(log, (NOW, NOW))
    before = world.pick(NOW + 10, "before", "--priority")
    after = world.pick(NOW + 301, "after", "--priority")
    check("AC-1 a Codex usage limit still holds a weekly-only profile through its reset",
          held(before, "usage limit until") and world.claim("before") not in world.claims()
          and claimed(world, after, "after"), said(before) + said(after))

    for label, reply, key, used, reset, other in (
        ("five-hour", shaped(week=101), "five_hour", 0.125, NOW + 3600, "seven_day"),
        ("weekly", shaped(used=101), "seven_day", 0.37, NOW + WEEK, "five_hour"),
    ):
        world = World("one-bad-" + label)
        world.reply(reply)
        result = world.pick(NOW, "plain")
        record = world.record()
        check(f"AC-1 a valid {label} window beside a malformed one is applied",
              claimed(world, result, "plain") and normalized(record, key, used, reset, NOW)
              and other not in record.get("windows", {}), said(result) + str(record.get("windows")))


def quota_paths(world):
    with patch.dict(os.environ, world.env, clear=True):
        world.state.mkdir(parents=True, exist_ok=True)
        return [Path(p) for p in usage._codex_quota_paths(str(world.state))]


def unavailable():
    now = int(time.time())
    healthy = World("role-control")
    healthy.reply(shaped(five_reset=now + 3600, week_reset=now + WEEK))
    ok, result = role_start(healthy, "role")
    check("AC-2 control: a role start routes to Codex on a healthy reading", ok, said(result))

    empty = scratch / "no-codex"
    empty.mkdir()
    for label in ("no usable window", "timeout", "remote error", "unavailable CLI", "unreadable cache",
                  "corrupt cache", "failed quota lock"):
        world = World("unavailable-" + label.replace(" ", "-"))
        env = None
        world.reply("error")
        if label == "no usable window":
            world.reply(shaped(used=101, week=101, five_reset=now + 3600, week_reset=now + WEEK))
        elif label == "timeout":
            world.reply("timeout")
        elif label == "unavailable CLI":
            env = {"PATH": f"{empty}:/usr/bin:/bin"}
        elif label == "unreadable cache":
            quota_paths(world)[0].mkdir()
        elif label == "corrupt cache":
            quota_paths(world)[0].write_text("{not json")
        elif label == "failed quota lock":
            quota_paths(world)[1].mkdir()
        ordinary = world.pick(now, "plain", env=env)
        priority = world.pick(now, "priority", "--priority", env=env)
        ok, role = role_start(world, "role", env)
        check(f"AC-2 {label} admits ordinary, priority and role starts",
              claimed(world, ordinary, "plain") and claimed(world, priority, "priority") and ok,
              said(ordinary) + said(role))
        output = said(ordinary) + said(priority)
        check(f"AC-2 {label}: capacity output says missing or expired and claims no hold",
              re.search(r"missing|expired|unavailable", output, re.I) and "no usable five-hour headroom" not in output, output)

    world = World("failed-refresh")
    world.reply(shaped())
    args = SimpleNamespace(command="select", profiles="codex", claim=world.claim("refresh"),
                           priority=False, holder=None, kind=None)
    with patch.dict(os.environ, world.env, clear=True), \
            patch.object(usage, "refresh_codex_quota", side_effect=OSError("synthetic")):
        selected, status = capacity.run(args, NOW, str(world.state), fixed_now=NOW)
    check("AC-2 a failed refresh with no cache admits a start",
          status == 0 and selected == "codex" and world.claim("refresh") in world.claims(), selected)

    world = World("past-reset")
    world.reply(shaped(used=95, five_reset=now - 50, week_reset=now + WEEK))
    seed = world.pick(now - 100, "seed", "--priority", env={"SCHED_THROTTLE": "0"})
    world.reply("error")
    ordinary = world.pick(now, "plain")
    priority = world.pick(now, "priority", "--priority")
    ok, role = role_start(world, "role")
    check("AC-2 a reading past its reset admits ordinary, priority and role starts",
          picked(seed) and claimed(world, ordinary, "plain") and claimed(world, priority, "priority") and ok,
          said(ordinary) + said(role))
    check("AC-2 capacity output says the five-hour window past its reset is expired, with no current percentage",
          claimed(world, ordinary, "plain") and window_said(ordinary, "five-hour window expired")
          and not shown_current(ordinary, "95%") and not shown_current(priority, "95%"),
          said(ordinary) or "(no capacity output)")

    missing = World("status-missing")
    missing.reply("error")
    missing.pick(now, "plain")
    for name, shown, at in (("missing", missing, now), ("past-reset", world, now)):
        for label, row, throttle in views(shown, at):
            check(f"AC-2 {label} shows the {name} reading with no current headroom and no refusal",
                  re.search("missing|expired", row, re.I) and re.search(r"\beligible\b", row) and "open" in throttle
                  and not re.search(r"5-hour 95% \(resets", row) and "no usable" not in row + throttle,
                  row + " | " + throttle)


def retained():
    world = World("retained-reserve")
    world.reply(shaped(used=95))
    seed = world.pick(NOW, "seed", "--priority", env={"SCHED_THROTTLE": "0"})
    world.reply(shaped(week=40, five=False))
    omitted = world.pick(NOW + 61, "omitted", "--priority")
    record = world.record()
    check("AC-3 a later reply that omits the five-hour window keeps it and takes the newer weekly value",
          picked(seed) and held(omitted, "reserve") and normalized(record, "five_hour", 0.95, NOW + 3600, NOW)
          and normalized(record, "seven_day", 0.40, NOW + WEEK, NOW + 61), str(record.get("windows")))
    world.reply("error")
    for label, at in (("when a later read fails", NOW + 122), ("when its reading is over 120 s old", NOW + 600)):
        ordinary = world.pick(at, "plain")
        priority = world.pick(at, "priority", "--priority")
        check(f"AC-3 the five-hour reserve refuses every start {label}",
              held(ordinary, "reserve") and held(priority, "reserve")
              and not {world.claim("plain"), world.claim("priority")} & set(world.claims()),
              said(ordinary) + said(priority))
    for label, row, _ in views(world, NOW + 600):
        check(f"AC-3 {label} shows the retained reading, its age and the reserve hold",
              "5-hour 95%" in row and "read 10m ago" in row and "ineligible" in row and "reserve" in row, row)
    quota_paths(world)[1].unlink()
    quota_paths(world)[1].mkdir()
    locked = world.pick(NOW + 700, "locked", "--priority")
    check("AC-3 a failed quota lock still applies the committed reading", held(locked, "reserve"), said(locked))
    ended = world.pick(NOW + 3601, "ended", "--priority")
    check("AC-3 the five-hour reserve ends at the window's reset", claimed(world, ended, "ended"), said(ended))

    world = World("newer-value")
    world.reply(shaped(used=95))
    first = world.pick(NOW, "first")
    world.reply(shaped(used=5))
    later = world.pick(NOW + 61, "later")
    check("AC-3 a newer value for a window replaces the held one",
          held(first, "reserve") and claimed(world, later, "later")
          and normalized(world.record(), "five_hour", 0.05, NOW + 3600, NOW + 61), said(later))

    for name, first, omit, reason, env, end in (
        ("projection", shaped(used=80, week=0, five_reset=NOW + 14400), shaped(week=0, five=False), "project", None,
         NOW + 14401),
        ("weekly pace", shaped(used=5, week=95), shaped(used=5, weekly=False), "pace|weekly|7-day",
         {"USAGE_7D_PACE": "1"}, NOW + WEEK + 1),
    ):
        world = World("retained-" + name.replace(" ", "-"))
        world.reply(first)
        seed = world.pick(NOW, "seed", "--priority", env=env)
        for label, reply, at in (("when a later reply omits it", omit, NOW + 61),
                                 ("when a later read fails and it is over 120 s old", "error", NOW + 182)):
            world.reply(reply)
            ordinary = world.pick(at, "plain", env=env)
            priority = world.pick(at, "priority", "--priority", env=env)
            check(f"AC-3 the {name} hold refuses ordinary starts {label}",
                  picked(seed) and held(ordinary, reason) and world.claim("plain") not in world.claims()
                  and claimed(world, priority, "priority"), said(ordinary) + said(priority))
        ended = world.pick(end, "ended", env=env)
        check(f"AC-3 the {name} hold ends at the window's reset", claimed(world, ended, "ended"), said(ended))


    world = World("past-five-live-week")
    world.reply(shaped(used=95))
    seed = world.pick(NOW, "seed", "--priority", env={"SCHED_THROTTLE": "0"})
    world.reply(shaped(five=False))
    after = world.pick(NOW + 3601, "after")
    check("AC-1 a fresh weekly reading after the five-hour reset admits a start with no expired reading in capacity output",
          picked(seed) and claimed(world, after, "after") and "Codex quota reading" not in said(after), said(after))
    check("AC-2 capacity output says the past five-hour window is expired beside a fresh weekly reading",
          claimed(world, after, "after") and window_said(after, "five-hour window expired")
          and not shown_current(after, "95%"), said(after) or "(no capacity output)")
    for label, row, throttle in views(world, NOW + 3601):
        check(f"AC-1 {label} reads a fresh weekly reading as current, not expired by the past five-hour window",
              "7-day 37%" in row and "read 0m ago" in row and "Codex quota current, read 0s ago" in row
              and "Codex quota expired" not in row and re.search(r"\beligible\b", row) and "open" in throttle,
              row + " | " + throttle)

scratch.mkdir()
(scratch / "bin").mkdir()
binary = scratch / "bin/codex"
binary.write_text("""#!/bin/sh
case ${1:-} in
features) echo 'hooks stable true'; exit 0 ;;
esac
exec "$S45_FAKE_CODEX" "$@"
""")
binary.chmod(0o755)
for case in (weekly_only, unavailable, retained):
    try:
        case()
    except Exception as error:   # reported as a failure of its own; the other groups still run
        check(f"{case.__name__} cases ran to their end", False, repr(error))
print("== T12 capacity checks complete", flush=True)
sys.exit(bool(failures))
