#!/bin/sh
# C07-AC-2/AC-3: launch evidence through the real writers (roles.py start, role_runs.py launch, finish, fill) with each
# harness's raw log format, and the two loop.sh functions that order and project a launch. Offline, temporary state.
src=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
python3 -B -I - "$src" "$tmp" <<'PY'
import json
import os
import re
import subprocess
import sys
from pathlib import Path

src, root = map(Path, sys.argv[1:])
repo = "acme/widgets"
failures = []
BUCKETS = ("input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens")
PY_CMD = [sys.executable, "-B", "-I"]

def check(name, condition):
    print(("PASS: " if condition else "FAIL: ") + name)
    if not condition:
        failures.append(name)

def case(name, fn):
    try:
        fn()
    except Exception as e:
        check("%s: the case could not run (%s: %s)" % (name, type(e).__name__, " ".join(str(e).split())[:200]), False)

def write(path, rows):
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))

def read(path):
    return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

class Unit:
    """One parent unit session: its state folder, worktree record file and repository ledger."""
    def __init__(self, name):
        self.state = root/name/"node/C03"
        self.state.mkdir(parents=True)
        self.wt = root/name/"work"
        (self.wt/"out/node/C03").mkdir(parents=True)
        self.record = self.wt/"out/node/C03/role-runs.jsonl"
        self.ledger = root/name/"role-runs.jsonl"
        write(self.state/"events.jsonl", [{"t": "2026-07-01T10:00:00Z", "type": "start", "session": "parent"}])
        (self.state/"harness").write_text("claude-code\n")
        self.env = {"PATH": os.environ["PATH"], "HOME": str(root), "NOODLEBOT_STATE": str(self.state),
                    "NOODLEBOT_FORGE_REPO": repo}

    def run(self, script, *args):
        p = subprocess.run(PY_CMD + [str(src/script)] + [str(a) for a in args], env=self.env, cwd=self.wt,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=20)
        if p.returncode != 0:
            raise RuntimeError("%s %s exited %d: %s" % (script, args[0], p.returncode, p.stderr.strip()[-160:]))
        return p.stdout.strip()

    def request(self, harness="claude-code"):
        prompt = self.wt/"prompt.md"
        prompt.write_text("Review the slice.\n")
        number = int(self.run("roles.py", "start", "--role", "slice_reviewer", "--rung", "1", "--agent",
                              "noodlebot-reviewer", "--prompt-file", prompt))
        q = self.state/"roles"/str(number)
        (q/"harness").write_text(harness + "\n")
        (q/"route.json").write_text(json.dumps({"name": "picked", "pool": "fixture", "model": "requested-alias",
                                                "effort": "high"}) + "\n")
        return number, q

    def launch(self, q):
        return self.run("role_runs.py", "launch", q, "--repo", repo, "--unit-kind", "node", "--unit-key", "C03")

    def finish(self, q, status):
        (q/"session.rc").write_text("0\n" if status == "ended" else "1\n")
        self.run("role_runs.py", "finish", q, "--status", status)

    def fill(self):
        self.run("role_runs.py", "fill", self.wt, self.state, "--repo", repo)

    def rows(self, path, lid):
        return [r for r in read(path) if r.get("launch_id") == lid]

def judgment(number, outcome, producer):
    return {"kind": "run", "node": "C03", "request_id": number, "role": "reviewer", "slice": 1, "attempt": 1,
            "review": number, "outcome": outcome, "producing_launch_id": producer}

def claude_log():
    usage = {"input_tokens": 10, "output_tokens": 5, "cache_read_input_tokens": 20, "cache_creation_input_tokens": 4}
    return [{"type": "system", "subtype": "init", "session_id": "child", "model": "reported-v2"},
            {"type": "assistant", "message": {"id": "msg_1", "role": "assistant", "model": "reported-v2",
                                              "content": [{"type": "text", "text": "done"}], "usage": usage}},
            {"type": "result", "subtype": "success", "result": "done", "num_turns": 1, "total_cost_usd": 0.01,
             "usage": usage, "modelUsage": {"reported-v2": {"inputTokens": 10, "outputTokens": 5,
             "cacheReadInputTokens": 20, "cacheCreationInputTokens": 4, "costUSD": 0.01}}}]

def codex_log():
    # codex exec --json names no model and no effort on any line, so neither is observed
    return [{"type": "thread.started", "thread_id": "0197a1b2-c3d4-7e5f-8a6b-000000000002"}, {"type": "turn.started"},
            {"type": "item.completed", "item": {"id": "item_0", "type": "agent_message", "text": "done"}},
            {"type": "turn.completed", "usage": {"input_tokens": 100, "cached_input_tokens": 60, "output_tokens": 9}}]

def observed(harness, log, model, tokens):
    unit = Unit("observed-%s-%s" % (harness, "log" if log else "empty"))
    _, q = unit.request(harness)
    lid = unit.launch(q)
    write(q/"session.jsonl", log)
    unit.finish(q, "ended")
    unit.fill()
    rows = unit.rows(unit.ledger, lid)
    row = rows[0] if len(rows) == 1 else {}
    what = "log" if log else "empty log"
    check("C07-AC-2 %s %s: requested model and effort are kept as requested" % (harness, what),
          row.get("model_asked") == "requested-alias" and row.get("effort_asked") == "high")
    check("C07-AC-2 %s %s: observed model is %s, not the request" % (harness, what, model or "unknown"),
          len(rows) == 1 and "model" in row and row["model"] == model)
    check("C07-AC-2 %s %s: unreported effort stays unknown" % (harness, what),
          len(rows) == 1 and "effort" in row and row["effort"] is None)
    check("C07-AC-2 %s %s: four token buckets are %s" % (harness, what, "/".join(map(str, tokens))),
          len(rows) == 1 and all(k in row for k in BUCKETS) and tuple(row[k] for k in BUCKETS) == tokens)

case("C07-AC-2 claude-code log", lambda: observed("claude-code", claude_log(), "reported-v2", (10, 5, 20, 4)))
case("C07-AC-2 codex log", lambda: observed("codex", codex_log(), None, (40, 9, 60, None)))
for h in ("claude-code", "codex"):
    case("C07-AC-2 %s empty log" % h, lambda: observed(h, [], None, (None,) * 4))

def late_violation(second_finish):
    how = "a later violation finish" if second_finish else "a violation whose second finish is lost"
    unit = Unit("violation-%d" % second_finish)
    number, q = unit.request()
    lid = unit.launch(q)
    write(q/"session.jsonl", claude_log())
    unit.finish(q, "ended")
    write(unit.record, [judgment(number, "approve", lid)])
    unit.fill()
    (q/"violation").write_text("wrote a forbidden path\n")
    (q/"result.json").write_text(json.dumps({"outcome": "failed", "report": "", "routes": [],
                                             "reason": "role violation: wrote a forbidden path"}) + "\n")
    (q/"status").write_text("running\n")
    if second_finish:
        unit.finish(q, "violation")
    unit.fill()
    unit.fill()
    for where, path in (("worktree", unit.record), ("ledger", unit.ledger)):
        rows = unit.rows(path, lid)
        check("C07-AC-3 %s after an earlier fill leaves one violation row in the %s" % (how, where),
              len(rows) == 1 and rows[0].get("status") == "violation" and rows[0].get("outcome") == "violation")

case("C07-AC-3 late violation", lambda: late_violation(True))
case("C07-AC-3 lost violation finish", lambda: late_violation(False))

def mismatched_producer():
    unit = Unit("mismatch")
    made = {}
    for status in ("refused", "ended", "cancelled"):
        number, q = unit.request()
        lid = unit.launch(q)
        unit.finish(q, status)
        made[status] = (number, lid)
    write(unit.record, [judgment(made[s][0], "approve", "no-such-launch") for s in ("refused", "ended")])
    unit.fill()
    unit.fill()
    for where, path in (("worktree", unit.record), ("ledger", unit.ledger)):
        for status, what in (("refused", "a refused-only launch"), ("ended", "an ended launch")):
            number, lid = made[status]
            paired = [r for r in read(path) if r.get("request_id") == number and r.get("launch_id")
                      and r.get("outcome") == "approve"]
            check("C07-AC-3 a mismatched producer pairs no approve with %s (%s)" % (what, where), not paired)
    refused = unit.rows(unit.ledger, made["refused"][1])
    cancelled = unit.rows(unit.ledger, made["cancelled"][1])
    check("C07-AC-3 refused and cancelled launches stay distinguishable",
          len(refused) == 1 and len(cancelled) == 1 and refused[0].get("status") == "refused"
          and refused[0].get("outcome") != "cancelled" and cancelled[0].get("status") == "cancelled"
          and cancelled[0].get("outcome") == "cancelled")

case("C07-AC-3 mismatched producer", mismatched_producer)

def late_judgment():
    unit = Unit("late")
    number, q = unit.request()
    lid = unit.launch(q)
    unit.finish(q, "ended")
    unit.fill()
    before = unit.rows(unit.ledger, lid)
    check("C07-AC-3 a fill before the judgment leaves one unrecorded row",
          len(before) == 1 and before[0].get("outcome") == "unrecorded")
    write(unit.record, [judgment(number, "green", lid)])
    unit.fill()
    unit.fill()
    for where, path in (("worktree", unit.record), ("ledger", unit.ledger)):
        rows = unit.rows(path, lid)
        check("C07-AC-3 a late green judgment leaves one green row for its launch in the %s" % where,
              len(rows) == 1 and rows[0].get("outcome") == "green")

case("C07-AC-3 late judgment", late_judgment)

def duplicate_judgment():
    unit = Unit("duplicate")
    number, q = unit.request()
    lid = unit.launch(q)
    unit.finish(q, "ended")
    write(unit.record, [judgment(number, "green", lid)] * 2)
    unit.fill()
    unit.fill()
    for where, path in (("worktree", unit.record), ("ledger", unit.ledger)):
        rows = unit.rows(path, lid)
        check("C07-AC-3 duplicate identical judgments give one row in the %s" % where,
              len(rows) == 1 and rows[0].get("outcome") == "green")

case("C07-AC-3 duplicate judgment", duplicate_judgment)

def loop_function(name):
    found = re.search(r"(?ms)^%s\(\) \{\n.*?^\}\n" % name, (src/"loop.sh").read_text())
    if not found:
        raise RuntimeError("loop.sh has no function %s" % name)
    return found.group(0)

def bash(unit, script):
    p = subprocess.run(["bash", "-c", script], env=unit.env, cwd=unit.wt, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, text=True, timeout=20)
    return p

# role_serve with the router, claims and runner faked; role_runs.py is the real one.
here = root/"here"
here.mkdir()
for entry in src.iterdir():
    if entry.name != "run-session.sh":
        (here/entry.name).symlink_to(entry)
(here/"run-session.sh").write_text("#!/bin/sh\n: >\"$2/spawned\"\n")
(here/"run-session.sh").chmod(0o755)

def serve(fresh_rc):
    unit = Unit("serve-%d" % fresh_rc)
    number, q = unit.request()
    (unit.state/"models.json").write_text('{"version":2,"slice_reviewer":{"ladder":[{}]}}')
    (q/"route.json").unlink()
    script = """
here='%s' repo='%s' cap_order='' implicit_codex=0 units='' version=t saw=''
declare -A role_said=()
router_call() { rt_out='{"name":"picked","pool":"fixture","model":"requested-alias","effort":"high"}'; }
cap_release() { :; }
cap_sel_in() { cap_prof=$1; }
held_models() { :; }
role_wait() { echo "waited: $4" >&2; }
role_put() { printf '%%s\\n' "$2" >"$1"; }
say() { :; }
task_name() { echo C03; }
quota_context_record() { :; }
fresh_log() { return %d; }
%s
role_serve '%s' '%s' node/C03 '%s'
rc=$?
wait
exit $rc
""" % (here, repo, fresh_rc, loop_function("role_serve"), q, unit.state, unit.wt)
    p = bash(unit, script)
    if p.returncode != fresh_rc:
        raise RuntimeError("role_serve returned %d: %s" % (p.returncode, p.stderr.strip()[-160:]))
    unit.fill()
    starts = [r for r in read(unit.ledger) if r.get("request_id") == number and r.get("launch_id")]
    return starts, (q/"spawned").exists()

def prelaunch_failure():
    starts, spawned = serve(0)
    check("C07-AC-3 control: a served request that spawns records one start", spawned and len(starts) == 1)
    starts, spawned = serve(1)
    check("C07-AC-3 a launch that fails before the process is spawned counts no start", not spawned and not starts)

case("C07-AC-3 launch failing before spawn", prelaunch_failure)

def handoff_projection():
    unit = Unit("handoff")
    _, q = unit.request()
    lid = unit.launch(q)
    p = bash(unit, "hev() { echo report; }\n%s\nrole_finish '%s' ended ended\n" % (loop_function("role_finish"), q))
    if p.returncode != 0:
        raise RuntimeError("role_finish returned %d: %s" % (p.returncode, p.stderr.strip()[-160:]))
    result = json.loads((q/"result.json").read_text())
    check("C07-AC-3 the terminal result's route carries the producing launch_id",
          bool(lid) and result["routes"][-1].get("launch_id") == lid)

case("C07-AC-3 terminal handoff", handoff_projection)
sys.exit(bool(failures))
PY
