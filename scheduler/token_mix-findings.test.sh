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


def schema(snap):
    readme = (src.parent / "README.md").read_text()
    paragraph = next(p for p in readme.split("\n\n") if "The file is JSON with the keys" in p)
    assert "token_mix" in paragraph and "optional" in paragraph


def reader(snap):
    import re
    readme = (src.parent / "README.md").read_text()
    assert not re.search(r"nothing reads\s+`inference.json` until cutover", readme, re.I)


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
sys.exit(bool(context["fails"]))
PY
