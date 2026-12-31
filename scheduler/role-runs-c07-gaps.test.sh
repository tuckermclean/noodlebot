#!/bin/sh
# C07-AC-1/AC-2/AC-3: the remaining gaps in launch evidence, through the real writers (roles.py start, role_runs.py
# launch, finish, fill) and loop.sh's role_serve. Offline, temporary state.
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
sys.path.insert(0, str(src/"harnesses"))
sys.dont_write_bytecode = True
import claude_code_target
import codex_target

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
    def __init__(self, name, unit="C03", session="parent", repository=repo, store=None, wt=None):
        base = root/(store or name)
        self.repo = repository
        self.state = base/"node"/unit
        self.state.mkdir(parents=True)
        self.wt = wt or root/name/"work"
        (self.wt/"out/node"/unit).mkdir(parents=True, exist_ok=True)
        self.record = self.wt/"out/node"/unit/"role-runs.jsonl"
        self.ledger = base/"role-runs.jsonl"
        write(self.state/"events.jsonl", [{"t": "2026-07-01T10:00:00Z", "type": "start", "session": session}])
        (self.state/"harness").write_text("claude-code\n")
        self.env = {"PATH": os.environ["PATH"], "HOME": str(root), "NOODLEBOT_STATE": str(self.state),
                    "NOODLEBOT_FORGE_REPO": repository}

    def run(self, script, *args):
        p = subprocess.run(PY_CMD + [str(src/script)] + [str(a) for a in args], env=self.env, cwd=self.wt,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=20)
        if p.returncode != 0:
            raise RuntimeError("%s %s exited %d: %s" % (script, args[0], p.returncode, p.stderr.strip()[-160:]))
        return p.stdout.strip()

    def request(self, harness="claude-code", model="requested-alias", effort="high"):
        prompt = self.wt/"prompt.md"
        prompt.write_text("Review the slice.\n")
        number = int(self.run("roles.py", "start", "--role", "slice_reviewer", "--rung", "1", "--agent",
                              "noodlebot-reviewer", "--prompt-file", prompt))
        q = self.state/"roles"/str(number)
        (q/"harness").write_text(harness + "\n")
        self.route(q, model, effort)
        return number, q

    def route(self, q, model, effort):
        (q/"route.json").write_text(json.dumps({"name": model, "pool": "fixture", "model": model,
                                                "effort": effort}) + "\n")

    def launch(self, q):
        return self.run("role_runs.py", "launch", q, "--repo", self.repo, "--unit-kind", "node",
                        "--unit-key", self.state.name)

    def finish(self, q, status):
        (q/"session.rc").write_text("0\n" if status == "ended" else "1\n")
        self.run("role_runs.py", "finish", q, "--status", status)

    def fill(self):
        self.run("role_runs.py", "fill", self.wt, self.state, "--repo", self.repo)

    def rows(self, path, lid):
        return [r for r in read(path) if r.get("launch_id") == lid]

    def both(self):
        return (("worktree", self.record), ("ledger", self.ledger))

def judgment(number, outcome, producer=None, **more):
    """The node skill's judgment line, with the request and, when given, its producing launch."""
    row = {"kind": "run", "node": "C03", "slice": 1, "role": "reviewer", "attempt": 1, "review": "slice",
           "label": "C03/s1/reviewer/1", "model_asked": "requested-alias", "effort_asked": "high", "outcome": outcome,
           "findings": None, "request_id": number}
    if producer is not None:
        row["producing_launch_id"] = producer
    row.update(more)
    return row

# --- AC-2: the ledger's buckets are the target adapter's usage of the same launch

def codex_log(written=None):
    usage = {"input_tokens": 100, "cached_input_tokens": 60, "output_tokens": 9}
    if written is not None:
        usage["cache_write_input_tokens"] = written
    return [{"type": "thread.started", "thread_id": "0197a1b2-c3d4-7e5f-8a6b-000000000002"}, {"type": "turn.started"},
            {"type": "turn.completed", "usage": usage}]

def claude_log(with_usage):
    result = {"type": "result", "subtype": "success", "session_id": "child", "result": "done", "num_turns": 1,
              "modelUsage": {"reported-v2": {"inputTokens": 10, "outputTokens": 5, "cacheReadInputTokens": 20,
                                             "cacheCreationInputTokens": 4}}}
    if with_usage:
        result["usage"] = {"input_tokens": 1, "output_tokens": 2, "cache_read_input_tokens": 3,
                           "cache_creation_input_tokens": 4}
    return [{"type": "system", "subtype": "init", "session_id": "child", "model": "reported-v2"}, result]

def usage_case(tag, harness, adapter, log, expected):
    unit = Unit("usage-" + tag)
    _, q = unit.request(harness)
    lid = unit.launch(q)
    write(q/"session.jsonl", log)
    unit.finish(q, "ended")
    unit.fill()
    u = adapter.usage(str(q), 0, None)["tokens"]
    adapted = tuple(u[k] for k in ("input", "output", "cache_read", "cache_write"))
    rows = unit.rows(unit.ledger, lid)
    got = tuple(rows[0].get(k, "absent") for k in BUCKETS) if len(rows) == 1 else None
    check("C07-AC-2 %s: ledger buckets %s equal the adapter's %s, expected %s" % (tag, got, adapted, expected),
          adapted == expected and got == adapted)

for tag, written, expected in (("codex no cache_write", None, (40, 9, 60, None)),
                               ("codex cache_write 0", 0, (40, 9, 60, 0)),
                               ("codex cache_write 5", 5, (35, 9, 60, 5)),
                               ("codex cache_write 41 ambiguous", 41, (None, 9, None, None))):
    case("C07-AC-2 " + tag, lambda: usage_case(tag, "codex", codex_target, codex_log(written), expected))
for tag, with_usage in (("claude modelUsage only", False), ("claude modelUsage and usage", True)):
    case("C07-AC-2 " + tag, lambda: usage_case(tag, "claude-code", claude_code_target, claude_log(with_usage),
                                               (10, 5, 20, 4)))

# --- AC-3: a role session that cannot be executed is no start (role_serve with router, claims and runner faked)

def loop_function(name):
    found = re.search(r"(?ms)^%s\(\) \{\n.*?^\}\n" % name, (src/"loop.sh").read_text())
    if not found:
        raise RuntimeError("loop.sh has no function %s" % name)
    return found.group(0)

here = root/"here"
here.mkdir()
for entry in src.iterdir():
    if entry.name != "run-session.sh":
        (here/entry.name).symlink_to(entry)
(here/"run-session.sh").write_text("#!/bin/sh\n: >\"$2/spawned\"\n")
(here/"run-session.sh").chmod(0o755)

def serve(size):
    unit = Unit("serve-%d" % size)
    number, q = unit.request()
    (unit.state/"models.json").write_text('{"version":2,"slice_reviewer":{"ladder":[{}]}}')
    (q/"route.json").unlink()
    (q/"prompt.md").write_text("a" * size)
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
    subprocess.run(["bash", "-c", script], env=unit.env, cwd=unit.wt, stdout=subprocess.PIPE,
                   stderr=subprocess.PIPE, text=True, timeout=20)
    unit.fill()
    mine = [r for r in read(unit.ledger) if r.get("request_id") == number]
    error = (q/"session.stderr").read_text() if (q/"session.stderr").exists() else ""
    return mine, (q/"spawned").exists(), error

def startup(size):
    rows, spawned, error = serve(size)
    starts = [r for r in rows if r.get("launch_id")]
    if size < 131072:
        check("C07-AC-3 control: a %d-byte prompt enters the runner and counts one start" % size,
              spawned and len(starts) == 1)
        return
    check("C07-AC-3 a %d-byte prompt that never enters the runner counts no start" % size,
          not spawned and not starts)
    check("C07-AC-3 the %d-byte startup failure is kept, apart from any launch" % size,
          "rgument list too long" in error and any(not r.get("launch_id") for r in rows))

for size in (131071, 131072, 195679):
    case("C07-AC-3 startup with a %d-byte prompt" % size, lambda: startup(size))

# --- AC-2/AC-3: each launch keeps its own requested route

def routes():
    unit = Unit("routes")
    number, q = unit.request(model="first", effort="low")
    one = unit.launch(q)
    unit.finish(q, "refused")
    unit.route(q, "second", "high")
    two = unit.launch(q)
    unit.finish(q, "ended")
    write(unit.record, [judgment(number, "approve", two, model_asked="second", effort_asked="high")])
    unit.fill()
    unit.fill()
    for where, path in unit.both():
        for lid, which, asked in ((one, "refused", ("first", "low")), (two, "successful", ("second", "high"))):
            rows = unit.rows(path, lid)
            got = [(r.get("model_asked"), r.get("effort_asked")) for r in rows]
            check("C07-AC-2 the %s launch keeps %s/%s in the %s (got %s)" % (which, asked[0], asked[1], where, got),
                  got == [asked])

case("C07-AC-2 routes of one request", routes)

# --- AC-3: a child that finishes after an abandoned judgment keeps its end and usage

def abandoned(judged):
    how = "after an abandoned judgment" if judged else "with no judgment (control)"
    unit = Unit("abandoned-%d" % judged)
    number, q = unit.request("codex")
    lid = unit.launch(q)
    (q/"status").write_text("running\n")
    if judged:
        write(unit.record, [judgment(number, "abandoned", lid)])
    unit.fill()
    write(q/"session.jsonl", codex_log())
    unit.finish(q, "ended")
    (q/"status").write_text("ended\n")
    unit.fill()
    unit.fill()
    for where, path in unit.both():
        if not judged and where == "worktree":
            continue
        rows = unit.rows(path, lid)
        r = rows[0] if len(rows) == 1 else {}
        check("C07-AC-3 a child that ends %s is ended with end and duration in the %s" % (how, where),
              r.get("status") == "ended" and r.get("ended") is not None and r.get("wall_s") is not None)
        check("C07-AC-2 a child that ends %s keeps its usage in the %s" % (how, where),
              tuple(r.get(k) for k in BUCKETS) == (40, 9, 60, None))

case("C07-AC-3 finish after abandoned", lambda: abandoned(True))
case("C07-AC-3 finish without judgment", lambda: abandoned(False))

# --- AC-3: a refused launch confers no approval

def approval(tag, statuses, producer):
    """producer: the index of the launch the approval names, a literal ID, or None for no producing ID."""
    unit = Unit("approval-" + tag.replace(" ", "-"))
    number, q = unit.request()
    lids = []
    for status in statuses:
        unit.route(q, "requested-alias", "high")
        lids.append(unit.launch(q))
        unit.finish(q, status)
    named = lids[producer] if isinstance(producer, int) else producer
    write(unit.record, [judgment(number, "approve", named)])
    unit.fill()
    unit.fill()
    for where, path in unit.both():
        approved = [r.get("launch_id") for r in read(path) if r.get("launch_id") and r.get("outcome") == "approve"]
        if isinstance(producer, int) and statuses[producer] == "ended":
            check("C07-AC-3 %s: only the successful launch is approved in the %s" % (tag, where),
                  approved == [lids[producer]])
        else:
            check("C07-AC-3 %s: no launch is approved in the %s" % (tag, where), not approved)
    refused = [r for r in read(unit.ledger) if r.get("status") == "refused"]
    check("C07-AC-3 %s: the refusal stays recorded, without approval" % tag,
          len(refused) == 1 and refused[0].get("outcome") != "approve")

case("C07-AC-3 refused only, named", lambda: approval("refused only, named", ["refused"], 0))
case("C07-AC-3 refused only, unnamed", lambda: approval("refused only, no producer", ["refused"], None))
case("C07-AC-3 refused then success", lambda: approval("refusal then success", ["refused", "ended"], 1))
case("C07-AC-3 mismatched producer", lambda: approval("mismatched producer", ["refused", "ended"], "no-such-launch"))

# --- AC-1/AC-3: a fill writes only for requests of its own state folder

def pending(store):
    """Another parent's finished request 1 whose judgment is in its worktree, not yet filled."""
    owner = Unit(store + "-owner", store=store)
    number, q = owner.request()
    lid = owner.launch(q)
    owner.finish(q, "ended")
    write(owner.record, [judgment(number, "approve", lid)])
    return owner, lid

def mentions(path):
    return [r for r in read(path) if "request_id" in r]

def foreign(tag, same_repo, filled):
    store = "scope-" + tag.replace(" ", "-")
    owner, lid = pending(store)
    if filled:
        owner.fill()
    line = owner.record.read_bytes()
    held = owner.ledger.read_bytes() if owner.ledger.exists() else b""
    other = Unit(store + "-other", unit="C04", session="other-parent", wt=owner.wt,
                 repository=repo if same_repo else "other/gadgets", store=store if same_repo else store + "-repo2")
    other.fill()
    other.fill()
    check("C07-AC-1 %s: the other parent's worktree line is kept byte for byte" % tag,
          owner.record.read_bytes() == line)
    if same_repo:
        now = other.ledger.read_bytes() if other.ledger.exists() else b""
        check("C07-AC-3 %s: the shared ledger gains no row for a request that is not this fill's" % tag, now == held)
    else:
        check("C07-AC-1 %s: nothing of the judgment reaches the other repository's ledger" % tag,
              not mentions(other.ledger))
    if not filled:
        owner.fill()
        rows = owner.rows(owner.ledger, lid)
        check("C07-AC-3 %s: the owner's later fill still records its approval once" % tag,
              len(rows) == 1 and rows[0].get("outcome") == "approve")

case("C07-AC-3 sibling unit", lambda: foreign("same repository sibling", True, False))
case("C07-AC-1 other repository", lambda: foreign("another repository", False, False))
case("C07-AC-3 sibling, filled row", lambda: foreign("sibling over a filled row", True, True))
case("C07-AC-1 repository, filled row", lambda: foreign("another repository over a filled row", False, True))

def real_wait():
    unit = Unit("waiting")
    number, q = unit.request()
    (q/"route.json").unlink()
    (q/"status").write_text("waiting: no model can take it\n")
    stranger = json.dumps(judgment(7, "approve", "launch-of-another-parent"))
    unit.record.write_text(stranger + "\n" + json.dumps(judgment(number, "approve")) + "\n")
    unit.fill()
    unit.fill()
    for where, path in unit.both():
        mine = [r for r in read(path) if r.get("request_id") == number]
        check("C07-AC-3 a real waiting request records its wait once in the %s" % where,
              len(mine) == 1 and mine[0].get("status") == "waiting" and not mine[0].get("launch_id"))
    check("C07-AC-1 beside a real wait, another parent's line is kept byte for byte",
          stranger in unit.record.read_text().splitlines())
    check("C07-AC-3 beside a real wait, another parent's judgment reaches no ledger row",
          not [r for r in read(unit.ledger) if r.get("request_id") == 7])

case("C07-AC-3 real waiting request", real_wait)
sys.exit(bool(failures))
PY
