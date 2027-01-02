#!/bin/sh
# C07-AC-2/AC-3: the handoff closes the launch the route names, and a routed subscription launch records its billing basis
# from the picked catalog entry. Through loop.sh's role_serve and role_end, the real router.py pick and role_runs.py, with
# the runner and the claims faked. Offline, temporary state.
src=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
python3 -B -I - "$src" "$tmp" <<'PY'
import json
import os
import re
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from pathlib import Path

src, root = map(Path, sys.argv[1:])
repo = "acme/widgets"
cases = []
said = threading.local()   # each case's lines, printed together in the order the cases are listed
PY_CMD = [sys.executable, "-B", "-I"]
TOKENS = ("input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens")

def check(name, condition):
    said.lines.append(("PASS: " if condition else "FAIL: ") + name)

def run_case(name, fn):
    said.lines = []
    try:
        fn()
    except Exception as e:
        check("%s: the case could not run (%s: %s)" % (name, type(e).__name__, " ".join(str(e).split())[:200]), False)
    return said.lines

def case(name, fn):
    cases.append((name, fn))

def write(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))

def read(path):
    return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

class Unit:
    """One parent unit session: its state folder, its HOME, its worktree and the repository ledger."""
    def __init__(self, name):
        self.data = root/name/"data"
        base = self.data/"state/rt"
        self.state = base/"node/C03"
        self.state.mkdir(parents=True)
        self.wt = root/name/"work"
        (self.wt/"out/node/C03").mkdir(parents=True)
        self.ledger = base/"role-runs.jsonl"
        write(self.state/"events.jsonl", [{"t": "2026-07-01T10:00:00Z", "type": "start", "session": "parent"}])
        (self.state/"harness").write_text("claude-code\n")
        self.home = root/name/"home"
        (self.home/".config/noodlebot/profiles").mkdir(parents=True)
        self.env = {"PATH": os.environ["PATH"], "HOME": str(self.home), "NOODLEBOT_STATE": str(self.state),
                    "NOODLEBOT_DATA": str(self.data), "NOODLEBOT_FORGE_REPO": repo}

    def run(self, script, *args):
        p = subprocess.run(PY_CMD + [str(src/script)] + [str(a) for a in args], env=self.env, cwd=self.wt,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=20)
        if p.returncode != 0:
            raise RuntimeError("%s %s exited %d: %s" % (script, args[0], p.returncode, p.stderr.strip()[-160:]))
        return p.stdout.strip()

    def request(self):
        prompt = self.wt/"prompt.md"
        prompt.write_text("Review the slice.\n")
        number = int(self.run("roles.py", "start", "--role", "slice_reviewer", "--rung", "1", "--agent",
                              "noodlebot-reviewer", "--prompt-file", prompt))
        q = self.state/"roles"/str(number)
        (q/"harness").write_text("claude-code\n")
        return number, q

    def route(self, q):
        (q/"route.json").write_text(json.dumps({"name": "requested-alias", "pool": "fixture", "harness": "claude-code",
                                                "model": "requested-alias", "effort": "high", "rung": 0}) + "\n")

    def launch(self, q):
        return self.run("role_runs.py", "launch", q, "--repo", repo, "--unit-kind", "node", "--unit-key", "C03")

    def fill(self, times=2):
        for _ in range(times):
            self.run("role_runs.py", "fill", self.wt, self.state, "--repo", repo)

    def rows(self, lid):
        return [r for r in read(self.ledger) if r.get("launch_id") == lid]

def loop_text():
    return (src/"loop.sh").read_text()

def role_functions():
    """Every role_* function of loop.sh, so that a helper the closing step adds comes with them."""
    found = re.findall(r"(?ms)^role_\w+\(\) \{[^\n]*\}$|^role_\w+\(\) \{\n.*?^\}$", loop_text())
    return "\n".join(found)

def loop_function(name):
    found = re.search(r"(?ms)^%s\(\) \{\n.*?^\}\n" % name, loop_text())
    if not found:
        raise RuntimeError("loop.sh has no function %s" % name)
    return found.group(0)

def driver(unit, here, body):
    """bash with loop.sh's role functions; what they call outside the role code is faked after them."""
    script = """
here='%s' repo='%s' root='%s' state='%s' cap_order='' implicit_codex=0 units='' version=t saw='' quiet_s=60
declare -A role_said=() role_pending=() role_survived=() cap_said_t=()
%s
%s
cap_release() { :; }
cap_sel_in() { cap_prof=$1; }
cap_end() { :; }
held_models() { :; }
role_wait() { echo "waited: $4" >&2; }
role_put() { printf '%%s\\n' "$2" >"$1"; }
role_publish_notes() { :; }
refusal_end() { return 1; }
limit_exit() { return 1; }
limit_hold() { :; }
alive() { return 1; }
stop_group() { return 0; }
hev() { case $1 in report) echo report ;; *) return 1 ;; esac; }
say() { :; }
note() { :; }
task_name() { echo C03; }
quota_context_record() { :; }
fresh_log() { return 0; }
%s
""" % (here, repo, unit.data, unit.state.parent.parent, role_functions(), loop_function("router_call"), body)
    p = subprocess.run(["bash", "-c", script], env=unit.env, cwd=unit.wt, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, text=True, timeout=40)
    if p.returncode != 0:
        raise RuntimeError("the driver exited %d: %s" % (p.returncode, p.stderr.strip()[-160:]))

def end(unit, q):
    driver(unit, src, "role_end '%s' '%s'" % (q, unit.wt))
    if not (q/"result.json").exists():
        raise RuntimeError("role_end wrote no result.json")

# --- AC-2/AC-3: the runner left the launch open; after the handoff it is closed

USAGE = {"input_tokens": 1, "output_tokens": 2, "cache_read_input_tokens": 3, "cache_creation_input_tokens": 4}
INIT = {"type": "system", "subtype": "init", "session_id": "child", "model": "reported-v2"}
RESULT = {"type": "result", "subtype": "success", "session_id": "child", "result": "done", "num_turns": 1,
          "usage": USAGE, "total_cost_usd": 0.5}

def failed_finish(unit, q):
    """run-session.sh's finish while the lock path cannot be opened: the real finish fails and the row stays open."""
    lock = q/"launches.jsonl.lock"
    lock.unlink()
    lock.mkdir()
    try:
        unit.run("role_runs.py", "finish", q, "--status", "ended")
    except RuntimeError:
        lock.rmdir()
        return
    raise RuntimeError("the finish did not fail on an unopenable lock")

def unclosed(tag, rc, log, fail_finish):
    """rc: session.rc, or None for a killed runner. log: session.jsonl's lines, or None for none."""
    unit = Unit("close-" + tag.replace(" ", "-"))
    _, q = unit.request()
    unit.route(q)
    lid = unit.launch(q)
    if log is not None:
        write(q/"session.jsonl", log)
    if fail_finish:
        failed_finish(unit, q)
    if rc is not None:
        (q/"session.rc").write_text("%d\n" % rc)
    end(unit, q)
    unit.fill()
    rows = unit.rows(lid)
    row = rows[0] if len(rows) == 1 else {}
    status = "ended" if rc == 0 else "failed"
    check("C07-AC-3 %s: the launch is one row with status %s (%s)" % (tag, status, [r.get("status") for r in rows]),
          len(rows) == 1 and row.get("status") == status)
    check("C07-AC-2 %s: the closed launch has ended and wall_s" % tag,
          bool(row.get("ended")) and type(row.get("wall_s")) in (int, float))
    if log is not None and RESULT in log:
        check("C07-AC-2 %s: the usage comes from the log" % tag, [row.get(k) for k in TOKENS] == [1, 2, 3, 4])
    else:
        check("C07-AC-2 %s: usage with no evidence stays null" % tag,
              len(rows) == 1 and all(row.get(k) is None for k in TOKENS + ("cost_usd",)))
    time.sleep(1.1)   # "ended" has whole seconds: a second close would move it
    end(unit, q)
    unit.fill()
    again = unit.rows(lid)
    keys = ("status", "ended", "wall_s", "cost_usd") + TOKENS
    check("C07-AC-2 %s: a replayed handoff and fill keep one closed row with the same end and usage" % tag,
          bool(row.get("ended")) and len(again) == 1 and [again[0].get(k) for k in keys] == [row.get(k) for k in keys])

for tag, rc, log, fail_finish in (("finish failed with rc 0", 0, [INIT, RESULT], True),
                                  ("finish failed with rc 1", 1, [INIT, RESULT], True),
                                  ("a killed runner", None, [INIT], False),
                                  ("a preflight refusal with rc 2", 2, None, False)):
    case("C07-AC-3 " + tag, lambda tag=tag, rc=rc, log=log, ff=fail_finish: unclosed(tag, rc, log, ff))

def refusal_then_relaunch():
    unit = Unit("relaunch")
    _, q = unit.request()
    unit.route(q)
    first = unit.launch(q)
    unit.run("role_runs.py", "finish", q, "--status", "refused")
    before = read(q/"launches.jsonl")
    unit.route(q)
    second = unit.launch(q)
    (q/"session.rc").write_text("1\n")
    end(unit, q)
    unit.fill()
    one, two = unit.rows(first), unit.rows(second)
    check("C07-AC-3 control: a refusal and a relaunch keep two rows, the refused one as it was",
          len(one) == 1 and len(two) == 1 and one[0].get("status") == "refused"
          and one[0].get("ended") == before[0]["ended"])
    check("C07-AC-3 the handoff closes the relaunch the route names",
          len(two) == 1 and two[0].get("status") == "failed" and bool(two[0].get("ended")))

case("C07-AC-3 refusal then relaunch", refusal_then_relaunch)

# --- AC-2: a routed launch takes its billing basis from the picked catalog entry's cost (no billing is injected)

def routed(tag, pool, name, cost, window):
    unit = Unit("bill-" + tag.replace(" ", "-"))
    config = unit.home/".config/noodlebot"
    (config/"profiles"/pool).write_text("AUTH=none\n" + ("" if cost == "subscription" else "METERED=1\nSPEND_LIMIT_USD=100\n"))
    (config/"catalog.json").write_text(json.dumps({"version": 1, "token_mix": {"input": 3, "output": 1}, "models": [
        {"name": name, "pool": pool, "model": "fake-id-alpha", "efforts": ["high"], "tier": 4, "cost": cost}]}))
    rung = {"ladder": [{"tiers": [4, 4], "effort": "high"}]}
    roles = ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer",
             "difficult")
    (config/"models.json").write_text(json.dumps(dict({r: rung for r in roles}, version=2)))
    now = int(time.time())
    if window:
        (unit.data/"state/capacities.json").write_text(json.dumps({"profiles": {pool: {"windows": {"five_hour": {
            "utilization": 0.25, "resetsAt": now + 3600, "observed": now - 60, "status": "allowed"}}}}}))
    here = root/("here-" + tag.replace(" ", "-"))
    here.mkdir()
    for entry in src.iterdir():
        if entry.name != "run-session.sh":
            (here/entry.name).symlink_to(entry)
    # the runner: a log on its stdout, then the same finish and session.rc as run-session.sh's ordinary end
    (here/"run-session.sh").write_text("""#!/bin/sh
cat <<'LOG'
%s
%s
LOG
python3 -B -I '%s' finish "$2" --status ended >/dev/null && echo 0 >"$2/session.rc"
""" % (json.dumps(INIT), json.dumps(RESULT), src/"role_runs.py"))
    (here/"run-session.sh").chmod(0o755)
    number, q = unit.request()
    driver(unit, here, "role_serve '%s' '%s' node/C03 '%s' || exit 1\nwait\n" % (q, unit.state, unit.wt))
    end(unit, q)
    unit.fill()
    rows = [r for r in read(unit.ledger) if r.get("request_id") == number and r.get("launch_id")]
    if len(rows) != 1 or rows[0].get("status") != "ended" or rows[0].get("pool") != pool:
        raise RuntimeError("the routed launch is not one ended row on its pool: %s"
                           % [(r.get("status"), r.get("pool")) for r in rows])
    return rows[0]

def count_key(value, key):
    if isinstance(value, dict):
        return sum((k == key) + count_key(v, key) for k, v in value.items())
    if isinstance(value, list):
        return sum(count_key(v, key) for v in value)
    return 0

def subscription(tag, window):
    row = routed(tag, "poolalpha", "cat-alpha", "subscription", window)
    billing = row.get("billing") or {}
    check("C07-AC-2 %s: the routed launch has billing.basis subscription (%s)" % (tag, billing.get("basis")),
          billing.get("basis") == "subscription")
    windows = row.get("windows")
    if window:
        seen = windows[0] if isinstance(windows, list) and len(windows) == 1 else {}
        check("C07-AC-2 %s: it has the pool's observed window with its age" % tag,
              seen.get("window") == "five_hour" and seen.get("utilization") == 0.25
              and type(seen.get("age_s")) in (int, float) and 60 <= seen["age_s"] < 600)
    else:
        check("C07-AC-2 %s: its windows are []" % tag, windows == [])
    check("C07-AC-2 %s: the provider's amount is kept once and cost_usd is null" % tag,
          count_key(row, "provider_usd") == 1 and Decimal(str(billing.get("provider_usd"))) == Decimal("0.5")
          and "cost_usd" in row and row["cost_usd"] is None)

def metered():
    row = routed("metered", "subscription-pool", "subscription-model",
                 {"input_usd_per_mtok": 1, "output_usd_per_mtok": 2}, True)
    check("C07-AC-2 control: a metered entry named \"subscription\" gets no subscription basis and no windows",
          (row.get("billing") or {}).get("basis") != "subscription" and "windows" not in row)

case("C07-AC-2 subscription with a window", lambda: subscription("subscription with a window", True))
case("C07-AC-2 subscription with no window", lambda: subscription("subscription with no window", False))
case("C07-AC-2 metered control", metered)

failed = False
with ThreadPoolExecutor(max_workers=8) as pool:   # the cases share no state: each has its own folders
    for lines in pool.map(lambda c: run_case(*c), cases):
        print("\n".join(lines), flush=True)
        failed = failed or any(line.startswith("FAIL: ") for line in lines)
sys.exit(int(failed))
PY
