#!/bin/sh
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
export SCHED_HARNESS=fake
python3 - "$src" "$tmp" <<'PY'
import json
import subprocess
import sys
from pathlib import Path

src, root = map(Path, sys.argv[1:])
failures = []

def check(name, condition):
    print(("PASS: " if condition else "FAIL: ") + name)
    if not condition:
        failures.append(name)

def write(path, rows):
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))

def read(path):
    return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

def fill():
    return subprocess.call([sys.executable, "-I", src/"role_runs.py", "fill", wt, state,
                            "--repo", repo]) == 0

events = read(src/"testdata/role-runs/one/events.jsonl")
for name, session in [("widgets", "first"), ("widgets", "next"), ("tools", "first")]:
    repo = "acme/" + name
    state = root/name/"node/C03"
    state.mkdir(parents=True, exist_ok=True)
    wt = root/name/session
    folder = wt/"out/node/C03"
    folder.mkdir(parents=True)
    out = folder/"role-runs.jsonl"
    ledger = root/name/"role-runs.jsonl"
    write(state/"events.jsonl", [dict(events[0], session=session), events[1]])
    (state/"harness").write_text("fake\n")
    rows = []
    launches = []
    for number, outcome in enumerate(["request_changes", "approve", "gate_failed",
                                      "review_rejected", None, "cancelled", "violation"], 1):
        role = "reviewer" if number <= 2 else "implementer"
        request = dict(repo=repo, parent_session=session, unit_kind="node", unit_key="C03",
                       request_id=number, node="C03", slice=2, attempt=1,
                       role=role, guard=role, rung=1, label="same")
        if number == 1:
            request.update(role="difficult", rung=2)
        if outcome in ("approve", "request_changes", "gate_failed", "review_rejected"):
            rows.append(dict(request, kind="run", review=number if role=="reviewer" else None,
                             outcome=outcome, findings=2 if outcome=="request_changes" else None))
        for index in range(2 if number == 1 else 1):
            model = "beta" if index else "alpha"
            launch = dict(request, launch_id=f"{session}-{number}-{index}", pool=model,
                          harness="codex" if index else "claude", model=model,
                          model_asked=model+"-alias", effort_asked="high", effort="medium",
                          started=events[1]["started"], wall_s=60, input_tokens=100+index,
                          output_tokens=50, cache_read_tokens=20, cache_write_tokens=0,
                          cost_usd=0.5 if index else 0.25, status="ended")
            if number == 1 and not index:
                launch.update(status="refused", billing={"basis":"subscription"})
            if index:
                launch.update(billing={"basis":"metered", "price_id":"snapshot-7"})
            if number == 5:
                launch.update(output_tokens=None, cost_usd=None)
            if number >= 6:
                launch.update(status=outcome)
            launches.append(launch)
    write(state/"launches.jsonl", launches)
    write(out, rows + [dict(kind="slice", node="C03", slice=2, outcome="stopped"),
                       dict(kind="node", node="C03", outcome="stopped")])
    # Simulate interruption after worktree replacement and before ledger replacement.
    prior = ledger.read_bytes() if ledger.exists() else None
    ok = fill()
    if prior is None:
        ledger.unlink(missing_ok=True)
    else:
        ledger.write_bytes(prior)
    ok = ok and fill() and fill()
    current = [r for r in read(ledger) if r.get("session")==session and r.get("repo")==repo]
    def runs(n):
        return [r for r in current if r.get("request_id")==n and r.get("launch_id")]
    tag = f" {repo} {session}"
    check("C07-AC-1 two reviews survive local ID reuse"+tag,
          ok and [(r.get("review"), r.get("outcome")) for r in current
                  if r.get("outcome") in ("approve","request_changes")] == [(1,"request_changes"),(2,"approve")]
          and len(runs(1))==2 and all(r.get("guard")=="reviewer" and r.get("role")=="difficult"
                  and r.get("slice")==2 and r.get("rung")==2 for r in runs(1)))
    check("C07-AC-2 sideways usage and billing survive interrupted fill"+tag,
          ok and len(runs(1))==2 and all(
              any(all(row.get(k)==v for k,v in launch.items()) for row in runs(1))
              for launch in launches[:2]) and any(r.get("windows")==[] for r in runs(1)
              if r.get("model")=="alpha") and len(runs(5))==1 and
          runs(5)[0].get("cost_usd") is None and runs(5)[0].get("output_tokens") is None and
          any(r.get("dispatch")=="tu_1" and r.get("cost_usd")==0.25 for r in current))
    check("C07-AC-3 unique producing verdict and unjudged launches"+tag,
          ok and [(r.get("model"),r.get("findings")) for r in runs(1)
                  if r.get("outcome")=="request_changes"]==[("beta",2)] and
          all(len(runs(n))==1 and runs(n)[0].get("outcome")==expected
              for n,expected in enumerate(["approve","gate_failed","review_rejected",
                                            "unrecorded","cancelled","violation"],2)))
# Restart the fill process after a refusal on the difficult fallback.
fallback = dict(launches[0], request_id=8, rung=1, role="difficult", guard="implementer",
                launch_id="fallback-first", attempt=3)
write(state/"launches.jsonl", launches + [fallback])
started = fill()
retry = dict(launches[1], request_id=8, rung=1, role="difficult", guard="implementer",
             launch_id="fallback-retry", attempt=3)
write(state/"launches.jsonl", launches + [fallback, retry])
replayed = fill() and fill()
children = [row for row in read(ledger) if row.get("request_id")==8 and row.get("launch_id")]
check("C07-AC-1 difficult rung 1 retains original guard through restart",
      started and replayed and [row["launch_id"] for row in children]==["fallback-first","fallback-retry"]
      and all(row.get("role")=="difficult" and row.get("guard")=="implementer"
              and row.get("rung")==1 and row.get("slice")==2 and row.get("attempt")==3
              for row in children))
# Dispatch a real request. Only the judgment supplies the slice and attempt.
import os
repo = "acme/fallback"
state = root/"fallback/node/C03"
state.mkdir(parents=True)
wt = root/"fallback/work"
folder = wt/"out/node/C03"
folder.mkdir(parents=True)
ledger = root/"fallback/role-runs.jsonl"
write(state/"events.jsonl", [dict(events[0], session="restart")])
(state/"harness").write_text("fake\n")
prompt = folder/"prompt.md"
prompt.write_text("Review slice 4 after exhaustion.\n")
log = root/"dispatch.log"
env = dict(os.environ, NOODLEBOT_STATE=str(state), FAKE_HARNESS_LOG=str(log),
           FAKE_HARNESS_SCRIPT=str(src/"testdata/harness/normal.events"))
cmd = [sys.executable, "-B", "-I"]
number = subprocess.check_output(cmd + [src/"roles.py", "start", "--role", "difficult",
    "--rung", "1", "--as", "reviewer", "--agent", "noodlebot-reviewer",
    "--prompt-file", prompt], env=env, cwd=wt, text=True).strip()
child = state/"roles"/number
request = json.loads((child/"request.json").read_text())
env.pop("SCHED_PROFILE", None)
(child/"route.json").write_text(json.dumps({"model":"fixture-review","effort":"high","pool":"fixture"}))
dispatch = subprocess.call(cmd + [src/"harness.py", "exec-start", root/"pid", wt, child,
                                  "PROMPT", child/"prompt.md", root/"plugin"], env=env)
write(state/"launches.jsonl", [dict(repo=repo, parent_session="restart", unit_kind="node",
      unit_key="C03", request_id=request["id"], role=request["role"], guard=request["guard"],
      rung=request["rung"], launch_id="actual", harness="fake", started=events[1]["started"],
      wall_s=60, status="ended")])
write(folder/"role-runs.jsonl", [dict(kind="run", node="C03", request_id=int(number),
      role="reviewer", slice=4, attempt=3, outcome="approve")])
def retained():
    rows = [r for r in read(ledger) if r.get("launch_id")=="actual"]
    return len(rows)==1 and all(rows[0].get(k)==v for k,v in
        dict(role="difficult", guard="reviewer", rung=1, slice=4, attempt=3).items())

initial = fill() and retained()
restart = fill() and retained()
check("C07-AC-1 dispatched difficult reviewer retains guard and slice after restart",
      dispatch==0 and log.exists() and "agent=noodlebot-reviewer role=reviewer" in log.read_text()
      and initial and restart)
sys.exit(bool(failures))
PY
