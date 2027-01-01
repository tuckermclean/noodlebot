#!/bin/sh
# C07-AC-1/AC-3: the unit kind and key of a request are the last two parts of its state folder
# (<root>/<repo...>/<kind>/<key>), also when the runtime root or the repository is named like a kind. Through the real
# writers (roles.py start, role_runs.py launch, finish, fill). Offline, temporary state.
src=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
python3 -B -I - "$src" "$tmp" <<'PY'
import json
import os
import subprocess
import sys
from pathlib import Path

src, root = map(Path, sys.argv[1:])
repo = "acme/widgets"
PY_CMD = [sys.executable, "-B", "-I"]
failed = False

def check(name, condition):
    global failed
    failed = failed or not condition
    print(("PASS: " if condition else "FAIL: ") + name, flush=True)

def case(name, fn):
    try:
        fn()
    except Exception as e:
        check("%s: the case could not run (%s: %s)" % (name, type(e).__name__, " ".join(str(e).split())[:200]), False)

def write(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))

def read(path):
    return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

class Unit:
    """One parent unit session whose state folder is <name>/<layout>: its worktree and repository ledger."""
    def __init__(self, name, layout):
        self.state = root/name/layout
        self.state.mkdir(parents=True)
        self.kind, self.key = self.state.parts[-2:]
        self.wt = root/name/"work"
        self.wt.mkdir()
        self.ledger = self.state.parent.parent/"role-runs.jsonl"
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

    def request(self, *identity):
        """roles.py start: the request's number, folder and stored request.json."""
        prompt = self.wt/"prompt.md"
        prompt.write_text("Review the work.\n")
        number = int(self.run("roles.py", "start", "--role", "final_reviewer", "--rung", "1", "--agent",
                              "noodlebot-reviewer", "--prompt-file", prompt, *identity))
        q = self.state/"roles"/str(number)
        return number, q, json.loads((q/"request.json").read_text())

# --- AC-1: the stored identity of a dispatch

def identity(tag, name, layout, node=None, pr=None):
    unit = Unit(name, layout)
    request = unit.request()[2]
    got = (request.get("unit_kind"), request.get("unit_key"))
    check("C07-AC-1 %s: the unit is %s/%s (got %s/%s)" % ((tag, unit.kind, unit.key) + got), got == (unit.kind, unit.key))
    got = (request.get("node"), request.get("pr"))
    check("C07-AC-1 %s: the request has node %r and pr %r (got node %r, pr %r)" % ((tag, node, pr) + got),
          got == (node, pr) and type(got[1]) is type(pr))
    return request

for args in (
        ("control node unit", "c-node", "state/acme/widgets/node/C03", "C03", None),
        ("control PR unit", "c-pr", "state/acme/widgets/pr/42", None, 42),
        ("control issue unit", "c-issue", "state/acme/widgets/issue/7", None, None),
        ("control adopt unit", "c-adopt", "state/acme/widgets/adopt/gizmo", None, None),
        ("repository named node, PR unit", "repo-node", "state/node/pr/42", None, 42),
        ("runtime root under node, PR unit", "root-node", "node/state/acme/widgets/pr/42", None, 42),
        ("runtime root under pr, issue unit", "root-pr", "pr/state/acme/widgets/issue/7", None, None),
        ("repository named pr, issue unit", "repo-pr", "state/pr/issue/7", None, None),
        ("repository named issue, adopt unit", "repo-issue", "state/issue/adopt/gizmo", None, None)):
    case("C07-AC-1 " + args[0], lambda args=args: identity(*args))

def distinct():
    keys = []
    for number in (42, 43):
        request = Unit("distinct-%d" % number, "state/node/pr/%d" % number).request()[2]
        keys.append((request.get("unit_kind"), request.get("unit_key")))
    check("C07-AC-1 repository named node: PRs 42 and 43 keep distinct unit keys (got %s)" % keys,
          keys == [("pr", "42"), ("pr", "43")])

case("C07-AC-1 distinct PRs", distinct)

# --- AC-3: an update run of repository `node` records a resolution review without --node

def update_run():
    unit = Unit("update", "state/node/pr/42")
    label = "X01 resolution review 1"
    number, q, _ = unit.request("--review", "resolution", "--label", label)
    (q/"harness").write_text("codex\n")
    (q/"route.json").write_text(json.dumps({"name": "requested-alias", "pool": "fixture", "model": "requested-alias",
                                            "effort": "high"}) + "\n")
    lid = unit.run("role_runs.py", "launch", q, "--repo", repo, "--unit-kind", unit.kind, "--unit-key", unit.key)
    write(q/"session.jsonl", [{"type": "thread.started", "thread_id": "0197a1b2-c3d4-7e5f-8a6b-000000000002"},
                              {"type": "turn.started"},
                              {"type": "turn.completed", "usage": {"input_tokens": 100, "cached_input_tokens": 60,
                                                                   "output_tokens": 9}}])
    (q/"session.rc").write_text("0\n")
    unit.run("role_runs.py", "finish", q, "--status", "ended")
    record = unit.wt/"out/node/X01/role-runs.jsonl"
    write(record, [{"kind": "run", "node": "X01", "slice": None, "role": "reviewer", "attempt": None,
                    "review": "resolution", "label": label, "model_asked": "requested-alias", "effort_asked": "high",
                    "outcome": "request_changes", "findings": 2, "request_id": number, "producing_launch_id": lid}])
    for fill in ("fill", "second fill"):
        unit.run("role_runs.py", "fill", unit.wt, unit.state, "--repo", repo)
        for where, path in (("worktree", record), ("ledger", unit.ledger)):
            rows = [r for r in read(path) if r.get("request_id") == number]
            got = [(r.get("launch_id") == lid, r.get("outcome"), r.get("findings")) for r in rows]
            check("C07-AC-3 update run, %s: the verdict and findings are linked once to the launch in the %s "
                  "(got launch matched, outcome, findings %s)" % (fill, where, got),
                  got == [(True, "request_changes", 2)])

case("C07-AC-3 update run", update_run)
sys.exit(failed)
PY
