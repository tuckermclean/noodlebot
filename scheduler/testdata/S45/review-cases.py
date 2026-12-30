"""S45 slice review regressions. Loaded by capacity-cases.py with its offline helpers."""

from contextlib import contextmanager
from datetime import datetime, timezone
from unittest.mock import patch
import fcntl
import shlex


def protocol_review():
    nullable = World("nullable-named-map")
    reply = quota()
    reply["rateLimitsByLimitId"] = None
    nullable.reply(reply)
    result = nullable.pick(NOW, "default")
    check("AC-1 nullable named map accepts the matching default snapshot",
          nullable.count() == 1 and picked(result)
          and normalized(nullable.record(), "five_hour", 0.125, NOW + 3600, NOW)
          and normalized(nullable.record(), "seven_day", 0.37, NOW + 259200, NOW))

    reply["rateLimits"]["limitId"] = "unrelated"
    wrong_default = World("nullable-unrelated-default")
    wrong_default.reply(reply)
    wrong = wrong_default.pick(NOW, "unrelated", "--priority")
    check("AC-1 nullable map still requires the default to name Codex",
          wrong_default.count() == 1 and picked(wrong) and wrong_default.claim("unrelated") in wrong_default.claims()
          and "five_hour" not in wrong_default.record().get("windows", {}))

    nested = quota()
    snapshot = nested["rateLimitsByLimitId"]["codex"]
    snapshot["unrelated"] = snapshot["primary"]
    snapshot["primary"] = None

    valid = json.dumps(quota())
    named = json.dumps(quota()["rateLimitsByLimitId"]["codex"])
    duplicate_window = named.replace('"usedPercent": 12.5', '"usedPercent": 100, "usedPercent": 12.5', 1)
    # Duplicate keys must be tested in the raw JSON sent over stdio.
    for label, response in (
        ("unrelated object cannot supply five-hour headroom", nested),
        ("duplicate JSON window field is refused",
         valid.replace(f'"codex": {named}', f'"codex": {duplicate_window}', 1)),
        ("duplicate JSON Codex map key is refused",
         valid.replace('"codex": {', f'"codex": {named}, "codex": {{', 1)),
    ):
        world = World(label.replace(" ", "-"))
        world.reply(response)
        result = world.pick(NOW, "priority", "--priority")
        check(f"AC-1 {label}", world.count() == 1 and picked(result) and world.claim("priority") in world.claims()
              and "five_hour" not in world.record().get("windows", {}))


def credential_review():
    world = World("credential-presence")
    world.reply(quota())
    flags = world.root / "credential-flags"
    creds = dict.fromkeys(("CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN",
                           "OPENAI_API_KEY", "CODEX_API_KEY", "GH_TOKEN", "GITHUB_TOKEN"), MARKERS[1])
    result = world.pick(NOW, "read", env={**creds, "S45_CREDENTIAL_FLAGS": str(flags)})
    check("AC-1 quota subprocess strips provider and forge credential flags",
          world.count() == 1 and picked(result) and json_file(flags) == dict.fromkeys(creds, False)
          and world.sanitized(result))


def wait_for(predicate, timeout=2):
    deadline = time.monotonic() + timeout
    while not predicate():
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.01)
    return True


def collected(process, timeout=4):
    try:
        out, err = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(process.args, 124, "", "")
    return subprocess.CompletedProcess(process.args, process.returncode, out, err)


@contextmanager
def gated(gate):
    processes = []
    try:
        yield processes
    finally:
        gate.touch()
        for process in processes:
            if process.poll() is None:
                process.kill()
            process.communicate()


def login_context_review():
    world = World("login-context")
    # The fake matches the inherited paths only. The alternate login directory is empty.
    other_home = world.root / "second-context-marker"
    other_home.mkdir()
    high = world.root / "second-response"
    high.write_text(json.dumps(quota(95)))
    log = world.root / "second-methods"
    other = dict(CODEX_HOME=str(other_home), S45_EXPECT_CODEX_HOME=str(other_home),
                 S45_RESPONSE=str(high), S45_REQUESTS=str(log))
    world.reply(quota(5))
    initial = world.pick(NOW, "low-a")
    gate = world.root / "reply-gate"
    with gated(gate) as processes:
        refresh = world.pick(NOW + 62, "refresh-a", env={"S45_REPLY_GATE": str(gate)}, background=True)
        processes.append(refresh)
        blocked = wait_for(lambda: world.count() == 2) and refresh.poll() is None
        second = world.pick(NOW + 62, "high-b", "--priority", repo="second", env=other, background=True)
        processes.append(second)
        independent = collected(second, timeout=1.5)
        while_blocked = refresh.poll() is None
        gate.touch()
        result_a = collected(refresh)
        result_b = collected(second)
    again_a = world.pick(NOW + 63, "reuse-a", profiles="alias")
    again_b = world.pick(NOW + 63, "reuse-b", "--priority", repo="second", env=other)
    check("AC-2/S45-AC-3 login contexts have independent refresh locks and observations",
          picked(initial) and blocked and held(independent, "reserve") and while_blocked
          and picked(result_a) and held(result_b, "reserve")
          and picked(again_a, "alias") and held(again_b, "reserve")
          and world.count() == 2 and read(log).splitlines().count("account/rateLimits/read") == 1
          and all(world.claim(name, "second") not in world.claims() for name in ("high-b", "reuse-b")))
    ledger = read(world.state / "capacities.json")
    summary = str(report.profile_states(str(world.state / "repo"), NOW + 63))
    check("AC-2 login context stays out of published capacity and status",
          picked(initial) and world.count() == 2
          and all(str(path) not in ledger + summary + result_b.stdout + result_b.stderr
                  for path in (world.env["CODEX_HOME"], other_home)))


def race_review(which, boundary, reason):
    world = World(f"claim-race-{which}")
    reset = NOW + (85 if which == "reset" else 3600)
    world.reply(quota(5, five_reset=reset))
    initial = world.pick(NOW, "seed")
    world.reply(quota(5, five_reset=reset) if which == "S27-rejection" else "error")
    clock = world.root / "clock"
    clock.write_text(str(NOW + 62))
    gate = world.root / "reply-gate"
    names = ("refresher", "contender-one", "contender-two")
    arrivals = [world.root / name for name in names]

    def contender(name, arrival):
        return subprocess.Popen(
            PYTHON + [str(src / "testdata/S45/clocked.py"), str(src / "capacity.py"),
                      "select", "--profiles", "codex", "--claim", world.claim(name, name), "--priority"],
            env={**world.env, "S45_CLOCK": str(clock), "S45_REPLY_GATE": str(gate),
                 "S45_LOCK_ARRIVAL": str(arrival)},
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    # Hold the real ledger lock so no contender can decide early, even if it
    # bypasses a refresh in flight. Each process reports reaching a lock.
    with gated(gate) as processes:
        with (world.state / "capacities.lock").open("a") as ledger:
            fcntl.flock(ledger, fcntl.LOCK_EX)
            processes.append(contender(names[0], arrivals[0]))
            in_refresh = wait_for(lambda: world.count() == 2)
            processes.extend(contender(name, arrival) for name, arrival in zip(names[1:], arrivals[1:]))
            all_waiting = wait_for(lambda: all(path.exists() for path in arrivals))
            if which == "S27-rejection":
                # Publish the actual S27 fixture during the refresh, before its reply.
                session = Path(world.claim("rejected-session"))
                (session / "harness").write_text("codex\n")
                (session / "profile").write_text("codex\n")
                log = session / "session.jsonl"
                log.write_bytes((src / "testdata/harness/codex/limit-none.jsonl").read_bytes())
                os.utime(log, (NOW + boundary, NOW + boundary))
            gate.touch()
            at_ledger = wait_for(lambda: any(Path(str(path) + ".ledger").exists() for path in arrivals))
            pending = all(process.poll() is None for process in processes)
            clock.write_text(str(NOW + boundary))
        results = [collected(process) for process in processes]
    check(f"AC-2/S45-AC-3 {which} barrier reached and refresh shared",
          picked(initial) and in_refresh and all_waiting and at_ledger and pending and world.count() == 2)
    rejected = which == "S27-rejection"   # an expired or reset reading refuses nothing (T12)
    for name, result in zip(names, results):
        check(f"AC-2/S45-AC-3 {which} {'refuses' if rejected else 'admits'} {name} at admission",
              picked(initial) and in_refresh and all_waiting and at_ledger and pending
              and (held(result, reason) and world.claim(name, name) not in world.claims() if rejected
                   else picked(result) and world.claim(name, name) in world.claims()))


def ledger_review():
    world = World("claim-transitions")
    world.reply(quota(5))
    seeds = {command: world.pick(NOW, command) for command in ("release", "settle")}
    world.reply(quota(95))
    gate = world.root / "reply-gate"

    def keeps_reading():
        record = world.record()
        facts = record.get("quota_reading", {})
        return (record.get("available") is True and facts.get("status") == "stale"
                and facts.get("age_seconds") == 62
                and normalized(record, "five_hour", 0.05, NOW + 3600, NOW))

    with gated(gate) as processes:
        refresh = world.pick(NOW + 62, "refreshing", env={"S45_REPLY_GATE": str(gate)}, background=True)
        processes.append(refresh)
        in_refresh = wait_for(lambda: world.count() == 2)
        for command in seeds:
            extra = ["--basis", "reported", "--cost", "0"] if command == "settle" else []
            claim = world.claim(command)
            process = world.cap(NOW + 62, command, "--profile", "codex", "--claim", claim,
                                *extra, background=True)
            processes.append(process)
            result = collected(process, timeout=0.8)
            check(f"AC-2 {command} republishes committed quota during refresh",
                  picked(seeds[command]) and in_refresh and result.returncode == 0
                  and refresh.poll() is None and world.count() == 2
                  and claim not in world.claims() and keeps_reading())
        gate.touch()
        high = collected(refresh)
    for command, args in (
        ("hold", ["--kind", "cooldown", "--until", str(NOW + 100)]),
        ("provider", ["--balance", "5"]),
        ("refresh", []),
    ):
        result = world.cap(NOW + 63, command, "--profile", "codex", *args)
        record = world.record()
        check(f"AC-2 {command} preserves the published reserve hold without a quota read",
              held(high, "reserve") and result.returncode == 0 and world.count() == 2
              and record.get("available") is False and record.get("quota_reading", {}).get("status") == "current"
              and any("reserve" in reason for reason in record.get("refuse", []))
              and normalized(record, "five_hour", 0.95, NOW + 3600, NOW + 62))


def status_review():
    world = World("status-clock")
    world.reply(quota(5, five_reset=NOW + 110))
    seed = world.pick(NOW, "seed")
    repo = world.state / "repo"
    ledger = world.state / "capacities.json"
    before = read(ledger)
    (world.state / "usage.json").write_text("{}")
    token = world.config / "token"
    token.write_text("#!/bin/sh\necho offline-token\n")
    token.chmod(0o755)
    bin_dir = world.root / "bin"
    bin_dir.mkdir()
    clock = world.root / "clock"
    gh = bin_dir / "gh"
    gh.write_text("#!/bin/sh\necho '[]'\n")
    gh.chmod(0o755)
    python = bin_dir / "python3"
    wrapper = src / "testdata/S45/clocked.py"
    python.write_text(f"""#!/bin/sh
while [ "$1" = -I ] || [ "$1" = -B ] || [ "$1" = -S ]; do shift; done
exec {shlex.quote(sys.executable)} -I -B {shlex.quote(str(wrapper))} "$@"
""")
    python.chmod(0o755)
    env = {**world.env, "PATH": f"{bin_dir}:{world.env['PATH']}", "S45_CLOCK": str(clock)}
    for age, freshness in ((90, "stale"), (110, "expired")):
        clock.write_text(str(NOW + age))
        when = datetime.fromtimestamp(NOW + age, timezone.utc).isoformat()
        with patch.dict(os.environ, {"HOME": str(world.home), "CODEX_HOME": world.env["CODEX_HOME"],
                                     "NOODLEBOT_NOW": when}):
            issue = report.usage_lines(str(repo))
        cli = world.run(["bash", str(src / "status.sh"), "offline/repo"], {**env, "NOODLEBOT_NOW": when})
        screens = (
            ("status issue", next((line for line in issue if line.startswith("- **Profile codex:**")), ""),
             next((line for line in issue if line.startswith("- **Throttle:**")), "")),
            ("status.sh", next((line for line in cli.stdout.splitlines() if line.startswith("profile codex:")), ""),
             next((line for line in cli.stdout.splitlines() if line.startswith("usage:")), "")),
        )
        for label, line, throttle in screens:
            check(f"AC-2/S45-AC-3 {label} derives {freshness} quota and eligibility at display time",
                  picked(seed) and cli.returncode == 0 and read(ledger) == before and world.count() == 1
                  and freshness in line.lower()
                  and re.search(r"\beligible\b", line) and "open" in throttle.lower())


protocol_review()
credential_review()
race_review("expiry", 121, r"expired|over 120")
race_review("reset", 85, r"expired|reset")
race_review("S27-rejection", 63, r"usage limit until|provider.*reject")
login_context_review()
ledger_review()
status_review()
