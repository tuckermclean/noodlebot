"""Offline S45 review checks using the existing quota worlds."""

from datetime import datetime, timezone
import shlex
from unittest.mock import patch

import capacity


def second_login(world, used):
    home = world.root / "other-login"
    home.mkdir()
    response = world.root / "other-response"
    response.write_text(json.dumps(quota(used)))
    return {"CODEX_HOME": str(home), "S45_EXPECT_CODEX_HOME": str(home),
            "S45_RESPONSE": str(response), "S45_REQUESTS": str(world.root / "other-methods")}


def projection_history():
    world = World("same-login-windows")
    world.reply(quota(5, week_used=95))
    pace = {"USAGE_7D_PACE": "1"}
    seed = world.pick(NOW, "seed", "--priority", env=pace)
    partial = quota(5)
    for snapshot in (partial["rateLimits"], partial["rateLimitsByLimitId"]["codex"]):
        snapshot["secondary"] = None
    world.reply(partial)
    later = world.pick(NOW + 61, "later", env=pace)
    check("AC-2/S45-AC-3 same login retains its weekly reading after a partial refresh",
          picked(seed) and world.count() == 2 and held(later, "weekly|7-day")
          and world.claim("later") not in world.claims())

    world = World("alternating-projections")
    world.reply(quota(5))
    seed = world.pick(NOW, "seed")
    other = second_login(world, 74)
    b = world.pick(NOW + 600, "login-b", env=other)
    world.reply(quota(75))
    a = world.pick(NOW + 601, "login-a")
    b_again = world.pick(NOW + 602, "login-b-again", env=other)
    check("AC-2/S45-AC-3 equal-reset samples stay with their login across alternating decisions",
          picked(seed) and picked(b) and held(a, "projected") and picked(b_again)
          and world.claim("login-a") not in world.claims())


def legacy_history():
    world = World("legacy-history")
    world.reply(quota(74, week_used=0))
    state = world.state
    existing = world.claim("existing")
    logdir = Path(world.claim("unattributed-log"))
    (logdir / "profile").write_text("codex\n")
    (logdir / "harness").write_text("codex\n")
    (logdir / "session.jsonl").touch()
    os.utime(logdir / "session.jsonl", (NOW + 599, NOW + 599))
    reset = NOW + 3600
    record = {"settled_usd": 2.0, "unknown_usd": 1.0,
              "claims": {existing: {"time": NOW, "reserve": 0}},
              "windows": {"five_hour": {"resetsAt": reset, "utilization": 0.05, "status": "allowed"}},
              "samples5h": [[NOW, 0.05, reset]]}
    (state / "capacities.json").write_text(json.dumps({"profiles": {"codex": record}}))
    # Supply a normalized usage event at the harness boundary. No login was
    # recorded for this older session, so its warning cannot hold any login.
    events = [{"type": "usage", "status": "allowed", "windows": {
        "five_hour": {"resetsAt": reset + 60, "utilization": 0.95, "status": "allowed_warning"}}}]
    now = NOW + 600
    args = capacity_args(world.claim("new"))
    with patch.dict(os.environ, world.env, clear=True), patch.object(time, "time", return_value=now), \
            patch.object(capacity.usage.harness, "events", return_value=events):
        selected, status = capacity.run(args, now, str(state), fixed_now=now)
    actual = world.record()
    check("AC-2/S45-AC-3 legacy samples and unattributed log readings do not suppress new login headroom",
          status == 0 and selected == "codex" and existing in world.claims()
          and actual.get("settled_usd") == 2.0 and actual.get("unknown_usd") == 1.0)


def capacity_args(claim, priority=False):
    # Same arguments used by normal capacity select, with optional priority
    # to isolate mandatory holds from projection.
    from types import SimpleNamespace

    return SimpleNamespace(command="select", profiles="codex", claim=claim,
                           kind=None, holder=None, priority=priority)


def claim_boundary(which, reason):
    world = World("late-" + which)
    reset = NOW + (70 if which == "reset" else 3600)
    world.reply(quota(5, five_reset=reset))
    seeded = world.pick(NOW, "seed")
    now = NOW + 10
    claim = world.claim("contender")
    rejection = Path(world.claim("new-rejection"))
    (rejection / "harness").write_text("codex\n")
    (rejection / "profile").write_text("codex\n")
    accounting = capacity.accounting
    crossed = False

    def after_snapshot(*args):
        nonlocal crossed, now
        if not crossed:
            crossed = True
            if which in ("expiry", "reset"):
                now = NOW + (121 if which == "expiry" else 70)
            elif which == "rejection":
                log = rejection / "session.jsonl"
                log.write_bytes((src / "testdata/harness/codex/limit-none.jsonl").read_bytes())
                os.utime(log, (now, now))
            else:
                # Model a committed atomic publication from another loop.
                # Keep the app-server reuse interval intact.
                newer = capacity.usage.read_codex_quota(str(world.state))
                newer["observed"] = now
                newer["windows"]["five_hour"].update(utilization=0.95, observed=now)
                capacity.usage._write_codex_quota(str(world.state), newer)
        return accounting(*args)

    with patch.dict(os.environ, world.env, clear=True), patch.object(time, "time", side_effect=lambda: now), \
            patch.object(capacity, "accounting", side_effect=after_snapshot):
        selected, status = capacity.run(capacity_args(claim, priority=True), now, str(world.state))
    lapsed = which in ("expiry", "reset")   # an expired or reset reading refuses nothing (T12)
    check(f"AC-2/S45-AC-3 claim {'admits' if lapsed else 'refuses'} {which} change after the first snapshot",
          picked(seeded) and crossed and status == 0
          and (selected == "codex" and claim in world.claims() if lapsed
               else selected.startswith("none:") and re.search(reason, selected, re.I) and claim not in world.claims()))


def status_contexts():
    world = World("alternating-status")
    world.reply(quota(5))
    other = second_login(world, 95)
    repo = world.state / "repo"
    (world.state / "usage.json").parent.mkdir(parents=True)
    (world.state / "usage.json").write_text("{}")
    bin_dir = world.root / "bin"
    bin_dir.mkdir()
    for path, reply in ((bin_dir / "gh", "[]"), (world.config / "token", "offline-token")):
        path.write_text(f"#!/bin/sh\nprintf '%s\\n' {shlex.quote(reply)}\n")
        path.chmod(0o755)
    clock = world.root / "clock"
    wrapper = src / "testdata/S45/clocked.py"
    python = bin_dir / "python3"
    python.write_text(f"""#!/bin/sh
while [ "$1" = -I ] || [ "$1" = -B ] || [ "$1" = -S ]; do shift; done
exec {shlex.quote(sys.executable)} -I -B {shlex.quote(str(wrapper))} "$@"
""")
    python.chmod(0o755)
    a = world.pick(NOW, "open")
    b = world.pick(NOW + 1, "held", env=other)
    for offset, writer_label, writer in ((2, "A", {}), (3, "B", other)):
        now = NOW + offset
        touch = world.cap(now, "release", "--profile", "codex", "--claim", world.claim("absent"), env=writer)
        clock.write_text(str(now))
        when = datetime.fromtimestamp(now, timezone.utc).isoformat()
        ledger = world.state / "capacities.json"
        before = read(ledger)
        for label, context, percent, expect_hold in (("A", {}, "5%", False), ("B", other, "95%", True)):
            env = {**world.env, **context, "PATH": f"{bin_dir}:{world.env['PATH']}",
                   "S45_CLOCK": str(clock), "NOODLEBOT_NOW": when}
            with patch.dict(os.environ, env, clear=True):
                issue = "\n".join(report.usage_lines(str(repo)))
            cli = world.run(["bash", str(src / "status.sh"), "offline/repo"], env)
            for view, output, prefix, throttle in (
                ("status issue", issue, "- **Profile codex:**", "- **Throttle:**"),
                ("status.sh", cli.stdout, "profile codex:", "usage:"),
            ):
                lines = output.splitlines()
                row = next((line.split(prefix, 1)[1] for line in lines if line.startswith(prefix)), "")
                summary = next((line for line in lines if line.startswith(throttle)), "").lower()
                check(f"AC-2 {view} shows login {label} after login {writer_label} writes",
                      picked(a) and held(b, "reserve") and touch.returncode == cli.returncode == 0
                      and read(ledger) == before and "quota current" in row and f"5-hour {percent} " in row
                      and (("ineligible" in row and "hold" in summary) if expect_hold
                           else (re.search(r"\beligible\b", row) and "open" in summary)))


projection_history()
legacy_history()
for change, reason in (("expiry", "expired"), ("reset", "expired|reset"),
                       ("rejection", "usage limit"), ("reserve", "reserve")):
    claim_boundary(change, reason)
status_contexts()
