#!/bin/sh
# C07-AC-1/AC-2/AC-3: update runs, unlinked verdicts, resumed sessions, failed starts and provider cost, through the real
# writers (roles.py start, role_runs.py launch, finish, fill) and loop.sh's role_serve. Offline, temporary state.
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
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from pathlib import Path

src, root = map(Path, sys.argv[1:])
sys.path.insert(0, str(src/"harnesses"))
sys.dont_write_bytecode = True
import claude_code_target
import codex_target

repo = "acme/widgets"
cases = []
said = threading.local()   # each case's lines, printed together in the order the cases are listed
PY_CMD = [sys.executable, "-B", "-I"]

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

def start_event(session):
    return {"t": "2026-07-01T10:00:00Z", "type": "start", "session": session}

class Unit:
    """One parent unit session: its state folder, worktree record file and repository ledger."""
    def __init__(self, name, key="C03", kind="node", session="parent", folder=None, store=None, wt=None):
        base = root/(store or name)
        self.kind = kind
        self.state = base/kind/key
        self.state.mkdir(parents=True)
        self.wt = wt or root/name/"work"
        self.record = self.wt/"out/node"/(folder or key)/"role-runs.jsonl"
        self.record.parent.mkdir(parents=True, exist_ok=True)
        self.ledger = base/"role-runs.jsonl"
        write(self.state/"events.jsonl", [start_event(session)])
        (self.state/"harness").write_text("claude-code\n")
        self.env = {"PATH": os.environ["PATH"], "HOME": str(root), "NOODLEBOT_STATE": str(self.state),
                    "NOODLEBOT_FORGE_REPO": repo}

    def resume(self, session):
        with open(self.state/"events.jsonl", "a") as f:
            f.write(json.dumps(start_event(session)) + "\n")

    def run(self, script, *args):
        p = subprocess.run(PY_CMD + [str(src/script)] + [str(a) for a in args], env=self.env, cwd=self.wt,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=20)
        if p.returncode != 0:
            raise RuntimeError("%s %s exited %d: %s" % (script, args[0], p.returncode, p.stderr.strip()[-160:]))
        return p.stdout.strip()

    def request(self, *identity, harness="claude-code", role="slice_reviewer", agent="noodlebot-reviewer", billing=None):
        prompt = self.wt/"prompt.md"
        prompt.write_text("Review the slice.\n")
        number = int(self.run("roles.py", "start", "--role", role, "--rung", "1", "--agent", agent,
                              "--prompt-file", prompt, *identity))
        q = self.state/"roles"/str(number)
        (q/"harness").write_text(harness + "\n")
        self.route(q, billing)
        return number, q

    def route(self, q, billing=None):
        route = {"name": "requested-alias", "pool": "fixture", "model": "requested-alias", "effort": "high"}
        if billing:
            route["billing"] = billing
        (q/"route.json").write_text(json.dumps(route) + "\n")

    def launch(self, q):
        return self.run("role_runs.py", "launch", q, "--repo", repo, "--unit-kind", self.kind,
                        "--unit-key", self.state.name)

    def finish(self, q, status):
        (q/"session.rc").write_text("0\n" if status == "ended" else "1\n")
        self.run("role_runs.py", "finish", q, "--status", status)

    def fill(self, times=2):
        for _ in range(times):
            self.run("role_runs.py", "fill", self.wt, self.state, "--repo", repo)

    def both(self):
        return (("worktree", self.record), ("ledger", self.ledger))

def rows_of(path, lid):
    return [r for r in read(path) if r.get("launch_id") == lid]

def judgment(node, number, outcome, producer, slice=1, role="reviewer", attempt=1, review="slice", label=None,
             findings=None):
    """The node skill's judgment line: its thirteen keys and no other."""
    return {"kind": "run", "node": node, "slice": slice, "role": role, "attempt": attempt, "review": review,
            "label": label or "%s s1 reviewer a1" % node, "model_asked": "requested-alias", "effort_asked": "high",
            "outcome": outcome, "findings": findings, "request_id": number, "producing_launch_id": producer}

def slice_identity(node):
    return ("--node", node, "--slice", "1", "--attempt", "1", "--review", "slice", "--label",
            "%s s1 reviewer a1" % node)

CODEX_LOG = [{"type": "thread.started", "thread_id": "0197a1b2-c3d4-7e5f-8a6b-000000000002"}, {"type": "turn.started"},
             {"type": "turn.completed", "usage": {"input_tokens": 100, "cached_input_tokens": 60, "output_tokens": 9}}]

def done(unit, q, lid, status="ended"):
    write(q/"session.jsonl", CODEX_LOG)
    unit.finish(q, status)

# --- AC-1/AC-3: an update run (state pr/<N>) records under out/node/<ID>, between foreign folders

def update_run():
    unit = Unit("update", key="42", kind="pr", folder="X01")
    wanted = []
    for tag, identity, role, agent, line in (
            ("approving resolution review",
             ("--node", "X01", "--review", "resolution", "--label", "X01 resolution review 1"), "final_reviewer",
             "noodlebot-reviewer",
             dict(outcome="approve", slice=None, attempt=None, review="resolution", label="X01 resolution review 1")),
            ("rejected implementation",
             ("--node", "X01", "--slice", "1", "--attempt", "1", "--label", "X01 s1 implementer a1"), "implementer",
             "noodlebot-implementer",
             dict(outcome="review_rejected", role="implementer", review=None, label="X01 s1 implementer a1",
                  findings=2))):
        number, q = unit.request(*identity, harness="codex", role=role, agent=agent)
        lid = unit.launch(q)
        done(unit, q, lid)
        outcome = line.pop("outcome")
        wanted.append((tag, number, lid, judgment("X01", number, outcome, lid, **line)))
    write(unit.record, [w[3] for w in wanted])
    foreign = {}
    for folder in ("A00", "Z99"):
        path = unit.wt/"out/node"/folder/"role-runs.jsonl"
        write(path, [judgment(folder, n, "approve", "%s-launch-%d" % (folder.lower(), n)) for n in (1, 2, 9)])
        foreign[folder] = (path, path.read_bytes())
    unit.fill()
    for tag, number, lid, line in wanted:
        for where, path in unit.both():
            rows = rows_of(path, lid)
            got = [(r.get("outcome"), r.get("findings")) for r in rows]
            check("C07-AC-3 update run: the %s is linked once to its launch in the %s (got %s)" % (tag, where, got),
                  got == [(line["outcome"], line["findings"])])
            check("C07-AC-1 update run: the %s's launch keeps 40 uncached input in the %s" % (tag, where),
                  len(rows) == 1 and rows[0].get("input_tokens") == 40)
        check("C07-AC-3 update run: the ledger holds one row for the %s's request" % tag,
              len([r for r in read(unit.ledger) if r.get("request_id") == number]) == 1)
    for folder, (path, before) in foreign.items():
        check("C07-AC-1 update run: the foreign folder %s is kept byte for byte" % folder, path.read_bytes() == before)
    check("C07-AC-3 update run: no foreign line reaches the ledger",
          not [r for r in read(unit.ledger) if r.get("node") in ("A00", "Z99")
               or str(r.get("producing_launch_id")).startswith(("a00-", "z99-"))])

case("C07-AC-3 update run", update_run)

def ambiguous():
    unit = Unit("ambiguous", key="43", kind="pr", folder="X01")
    number, q = unit.request(harness="codex", role="final_reviewer")   # the request names no node: either folder could claim it
    lid = unit.launch(q)
    done(unit, q, lid)
    other = unit.wt/"out/node/Z99/role-runs.jsonl"
    write(unit.record, [judgment("X01", number, "approve", lid, slice=None, attempt=None, review="resolution")])
    write(other, [judgment("Z99", number, "review_rejected", lid, slice=None, attempt=None, review="resolution",
                           findings=2)])
    lines = [(p, p.read_text().splitlines()[0]) for p in (unit.record, other)]
    unit.fill()
    for path, line in lines:
        check("C07-AC-3 ambiguous claim: the line in %s is preserved" % path.parent.name,
              line in path.read_text().splitlines())
    judged = [r for p in (unit.record, other, unit.ledger) for r in read(p)
              if r.get("launch_id") and r.get("outcome") in ("approve", "review_rejected")]
    check("C07-AC-3 ambiguous claim: no launch takes a verdict from either line", not judged)
    check("C07-AC-3 ambiguous claim: the launch is in the ledger once", len(rows_of(unit.ledger, lid)) == 1)

case("C07-AC-3 ambiguous claim", ambiguous)

# --- AC-3: a verdict with no eligible producing launch is kept, unlinked

def unlinked(tag, statuses, outcome, findings, producer):
    """producer: from the launch IDs, the producing_launch_id the judgment names."""
    unit = Unit("unlinked-" + tag.replace(" ", "-"))
    number, q = unit.request(*slice_identity("C03"))
    lids = []
    for status in statuses:
        unit.route(q)
        lids.append(unit.launch(q))
        unit.finish(q, status)
    write(unit.record, [judgment("C03", number, outcome, producer(lids), findings=findings)])
    unit.fill()
    for where, path in unit.both():
        rows = [r for r in read(path) if r.get("request_id") == number]
        kept = [r for r in rows if r.get("outcome") == outcome and r.get("findings") == findings]
        check("C07-AC-3 %s: the %s verdict and findings are kept once, unlinked, in the %s (found %d)"
              % (tag, outcome, where, len(kept)), len(kept) == 1 and not kept[0].get("launch_id"))
        launches = [r for r in rows if r.get("launch_id")]
        check("C07-AC-3 %s: no launch row carries the verdict, a pass or findings in the %s" % (tag, where),
              not [r for r in launches if r.get("outcome") in (outcome, "approve") or r.get("findings") is not None])
        ids = [r["launch_id"] for r in launches]
        check("C07-AC-3 %s: no launch or second attempt is added in the %s" % (tag, where),
              len(ids) == len(set(ids)) and set(ids) <= set(lids) and {r.get("attempt") for r in rows} <= {None, 1}
              and (where != "ledger" or len(ids) == len(lids)))

case("C07-AC-3 refused only", lambda: unlinked("refused only", ["refused"], "approve", 3, lambda l: l[0]))
case("C07-AC-3 mistyped producer", lambda: unlinked("mistyped producer", ["ended"], "review_rejected", 2,
                                                    lambda l: l[0] + "x"))
case("C07-AC-3 abandoned", lambda: unlinked("abandoned after limit and error", ["limit", "error"], "abandoned", 1,
                                            lambda l: l[-1]))

# --- AC-3: a resumed parent session records the judgment of the original parent's request

def resumed():
    unit = Unit("resumed")
    wanted = []
    for outcome, findings in (("approve", None), ("review_rejected", 2)):
        number, q = unit.request(*slice_identity("C03"))
        lid = unit.launch(q)
        unit.finish(q, "ended")
        wanted.append((number, lid, outcome, findings))
    unit.resume("parent-2")
    write(unit.record, [judgment("C03", n, outcome, lid, findings=f) for n, lid, outcome, f in wanted])
    unit.fill()
    for number, lid, outcome, findings in wanted:
        for where, path in unit.both():
            rows = rows_of(path, lid)
            got = [(r.get("parent_session"), r.get("request_id"), r.get("outcome"), r.get("findings")) for r in rows]
            check("C07-AC-3 resumed: request %d links to the original parent and launch in the %s (got %s)"
                  % (number, where, got), got == [("parent", number, outcome, findings)])
        check("C07-AC-3 resumed: the ledger holds one row for request %d" % number,
              len([r for r in read(unit.ledger) if r.get("request_id") == number]) == 1)

case("C07-AC-3 resumed", resumed)

def control(tag, reused):
    store = "control-" + tag.replace(" ", "-")
    unit = Unit(store, store=store)
    number, q = unit.request(*slice_identity("C03"))
    lid = unit.launch(q)
    unit.finish(q, "ended")
    named, theirs = "no-such-launch", None
    if reused:
        other = Unit(store + "-other", key="C04", session="other-parent", store=store)
        other_number, other_q = other.request(*slice_identity("C04"))
        named = other.launch(other_q)
        other.finish(other_q, "ended")
        other.fill(1)
        theirs = rows_of(other.ledger, named)
        if other_number != number or len(theirs) != 1:
            raise RuntimeError("the control needs the same request id in both units")
    unit.resume("parent-2")
    write(unit.record, [judgment("C03", number, "approve", named)])
    unit.fill()
    linked = [r for p in (unit.record, unit.ledger) for r in read(p)
              if r.get("launch_id") and r.get("outcome") == "approve"]
    check("C07-AC-3 resumed control, %s: no launch is linked" % tag, not linked)
    check("C07-AC-3 resumed control, %s: the verdict is preserved in the worktree" % tag,
          any(r.get("outcome") == "approve" for r in read(unit.record)))
    if reused:
        check("C07-AC-3 resumed control, %s: the other unit's ledger row is unchanged" % tag,
              rows_of(unit.ledger, named) == theirs)

case("C07-AC-3 control reused id", lambda: control("reused request id of another unit", True))
case("C07-AC-3 control wrong producer", lambda: control("wrong producer", False))

# --- AC-3: a runner that cannot be entered is no start (role_serve with router and claims faked)

def loop_function(name):
    found = re.search(r"(?ms)^%s\(\) \{\n.*?^\}\n" % name, (src/"loop.sh").read_text())
    if not found:
        raise RuntimeError("loop.sh has no function %s" % name)
    return found.group(0)

def failed_start(tag, mode):
    """mode: the runner's file mode, or None for no runner. It marks its entry and exits 1."""
    here = root/("here-" + tag.replace(" ", "-"))
    here.mkdir()
    for entry in src.iterdir():
        if entry.name != "run-session.sh":
            (here/entry.name).symlink_to(entry)
    if mode is not None:
        (here/"run-session.sh").write_text("#!/bin/sh\n: >\"$2/spawned\"\nexit 1\n")
        (here/"run-session.sh").chmod(mode)
    unit = Unit("serve-" + tag.replace(" ", "-"))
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
fresh_log() { return 0; }
%s
role_serve '%s' '%s' node/C03 '%s'
wait
""" % (here, repo, loop_function("role_serve"), q, unit.state, unit.wt)
    subprocess.run(["bash", "-c", script], env=unit.env, cwd=unit.wt, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                   text=True, timeout=20)
    unit.fill()
    rows = [r for r in read(unit.ledger) if r.get("request_id") == number]
    starts = [r for r in rows if r.get("launch_id")]
    if mode == 0o755:
        check("C07-AC-3 control: a runner that is entered and exits 1 counts one launch",
              (q/"spawned").exists() and len(starts) == 1)
        return
    error = (q/"session.stderr").read_text() if (q/"session.stderr").exists() else ""
    check("C07-AC-3 %s counts no start after the fill (counted %d)" % (tag, len(starts)),
          not (q/"spawned").exists() and not starts)
    check("C07-AC-3 %s keeps its failure evidence, apart from any launch" % tag,
          "run-session.sh" in error and any(not r.get("launch_id") for r in rows))

for tag, mode in (("a missing runner", None), ("a non-executable runner", 0o644), ("an entered runner", 0o755)):
    case("C07-AC-3 " + tag, lambda tag=tag, mode=mode: failed_start(tag, mode))

# --- AC-2: each launch keeps the adapter's provider-reported amount once, apart from any charge

def claude_log(cost, repeat):
    result = {"type": "result", "subtype": "success", "session_id": "child", "result": "done", "num_turns": 1,
              "usage": {"input_tokens": 1, "output_tokens": 2, "cache_read_input_tokens": 3,
                        "cache_creation_input_tokens": 4}}
    if cost is not None:
        result["total_cost_usd"] = cost
    return [{"type": "system", "subtype": "init", "session_id": "child", "model": "reported-v2"}] + [result] * repeat

def count_key(value, key):
    if isinstance(value, dict):
        return sum((k == key) + count_key(v, key) for k, v in value.items())
    if isinstance(value, list):
        return sum(count_key(v, key) for v in value)
    return 0

def cost_case(tag, harness, adapter, log, expected, basis):
    """basis: the route's billing basis, or None for a route with no billing object."""
    unit = Unit("cost-" + tag.replace(" ", "-").replace(",", ""))
    billing = basis and {"target": "fixture-target", "basis": basis, "reason": None, "rates": None}
    number, q = unit.request(*slice_identity("C03"), harness=harness, billing=billing)
    lid = unit.launch(q)
    write(q/"session.jsonl", log)
    unit.finish(q, "ended")
    amount = adapter.usage(str(q), 0, None)["provider_usd"]
    if (amount is None) != (expected is None) or (amount is not None and Decimal(amount) != Decimal(expected)):
        raise RuntimeError("the adapter reports %r, expected %r" % (amount, expected))
    record = rows_of(q/"launches.jsonl", lid)
    write(unit.record, [judgment("C03", number, "approve", lid)])
    unit.fill()
    for where, rows in (("launch record", record), ("worktree", rows_of(unit.record, lid)),
                        ("ledger", rows_of(unit.ledger, lid))):
        r = rows[0] if len(rows) == 1 else {}
        held = r.get("billing") if isinstance(r.get("billing"), dict) else {}
        got = held.get("provider_usd", "absent")
        check("C07-AC-2 %s: the %s has billing.provider_usd %r once (got %r)" % (tag, where, amount, got),
              got == amount and count_key(r, "provider_usd") == 1)
        check("C07-AC-2 %s: the %s keeps cost_usd null and the basis %s" % (tag, where, basis),
              bool(r) and r.get("cost_usd", "absent") is None and held.get("basis") == basis)
        if basis == "subscription" and where != "launch record":
            check("C07-AC-2 %s: the %s keeps the windows separate from the amount" % (tag, where),
                  isinstance(r.get("windows"), list) and not count_key(r["windows"], "provider_usd"))

for tag, harness, adapter, log, expected, basis in (
        ("claude 0.05", "claude-code", claude_code_target, claude_log(0.05, 1), "0.05", "subscription"),
        ("claude explicit 0", "claude-code", claude_code_target, claude_log(0, 1), "0", None),
        ("claude 0.05, result repeated", "claude-code", claude_code_target, claude_log(0.05, 2), "0.05",
         "target-priced"),
        ("claude no cost", "claude-code", claude_code_target, claude_log(None, 1), None, "subscription"),
        ("claude invalid cost", "claude-code", claude_code_target, claude_log(-1, 1), None, "subscription"),
        ("codex no cost", "codex", codex_target, CODEX_LOG, None, "subscription")):
    case("C07-AC-2 " + tag, lambda args=(tag, harness, adapter, log, expected, basis): cost_case(*args))

failed = False
with ThreadPoolExecutor(max_workers=8) as pool:   # the cases share no state: each has its own folders
    for lines in pool.map(lambda c: run_case(*c), cases):
        print("\n".join(lines), flush=True)
        failed = failed or any(line.startswith("FAIL: ") for line in lines)
sys.exit(failed)
PY
