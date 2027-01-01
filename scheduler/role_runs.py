#!/usr/bin/env python3
"""Fill the role-run record of a session from its dispatches (C03): the fill of change 3 and the ledger of change 4.

  role_runs.py fill <worktree> <state-dir> --repo <owner/name>

The orchestrator appends one JSON line per role run to <worktree>/out/<kind>/<key>/role-runs.jsonl (a node build:
out/node/<ID>/; a triage run: out/triage/pr-<N>/), and a slice or node line when the slice or the build ends. Without
such a file, no C03 dispatch lines are filled. The fill reads the session's dispatches
(`harness.py dispatches <state-dir>`) and its session id (the last start event of `harness.py events <state-dir>`),
then:

  - gives each run line not yet filled (no "session" key) the first untaken dispatch with its label, in order: "repo",
    "session", "dispatch" (its id), "matched" true, and its "model", "models", the four token counts, "cost_usd",
    "started" and "wall_s". With no such dispatch those keys are null and "matched" is false. A dispatch is taken when a
    filled line of any of the worktree's files, or a ledger line that is not "unrecorded", holds its id;
  - gives a run line filled from a target session's dispatch (C06-AC-3) its "billing" object and, for a subscription, its
    "windows" (the shared pool's observed windows, each with "age_s"); a historical dispatch gives neither key;
  - gives each slice and node line not yet filled (no "session" key) "repo" and "session", and a slice line also
    "cost_usd" (the sum over the run lines of its slice in the same file, null when any of them is unknown) and
    "runs_unknown" (how many of those run lines have an unknown cost). A line that has a "session" was filled before:
    the file keeps it as it is, and the ledger gets it, keyed by its own session, only if the ledger lacks it;
  - gives each dispatch that no line names a line of its own in the ledger: "outcome": "unrecorded", its "role" from the
    agent's name (tester, implementer or reviewer, else null), its label and figures. A run line later filled from that
    dispatch replaces the unrecorded line where it stands;
  - appends each filled run, slice and node line to the repository's ledger <state-dir>/../../role-runs.jsonl once: a
    run line by its session and label, a slice or node line by its session, kind, node and slice.

Each file is rewritten to a new file renamed over the old one, and left byte-identical when nothing in it changes. The
ledger is changed under an exclusive lock (<ledger>.lock). Exit 0 when the fill is done; 1, with one line on stderr,
when it cannot be (the session or the dispatches cannot be read: nothing is changed then). Standard library only.

C07 also records routed role sessions. `launch` persists a unique request launch before route.json is reused; `finish`
closes that launch with its status and duration, and `close` closes only launches still "started" after their session
(a finish that failed, a runner that was killed); `fill` does so again for a request that is over. `fill` expands judged
requests into one line per launch and includes waiting requests and launches that have no judgment. These records use the
same locked repository ledger and replay keys.
A worktree line belongs to a request of the state folder by the producing launch, unit, node or PR it names (bound); any
other line stays as it is. A judgment that no launch can take is kept as one line of its own, "status": "unlinked".
"""
import argparse
import datetime
import fcntl
import glob
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import time
import uuid

sys.dont_write_bytecode = True   # the modules loaded from HERE leave no __pycache__ in a deployed checkout
HERE = os.path.dirname(os.path.abspath(__file__))
ROLES = ("tester", "implementer", "reviewer")
FIGURES = ("model", "models", "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "cost_usd",
           "started", "wall_s")
STATUSES = ("ended", "failed", "refused", "limit", "error", "cancelled", "violation")   # how a launch can end
REPO = re.compile(r"[^/\s]+/[^/\s]+")


class Fail(Exception):
    """A fill that cannot be done; its message is the one line on stderr."""


def parse(raw):
    """The JSON object a line holds, or None: a blank line, or one that is no object (kept as it is)."""
    try:
        obj = json.loads(raw.decode("utf-8"))
    except ValueError:   # a UnicodeDecodeError too
        return None
    return obj if isinstance(obj, dict) else None


def read_file(path):
    """(the file's bytes, its lines as dicts {raw, obj, old}): raw is a line's bytes with its newline, obj its object
    (None for a line that is no object) and old a copy of obj as read. A file that is not there reads as (b"", [])."""
    try:
        with open(path, "rb") as f:
            data = f.read()
    except FileNotFoundError:
        return b"", []
    parts = data.split(b"\n")
    raws = [p + b"\n" for p in parts[:-1]] + ([parts[-1]] if parts[-1] else [])
    lines = []
    for raw in raws:
        obj = parse(raw)
        if obj is None and raw.strip():
            sys.stderr.write("role_runs.py: %s: a line that is no JSON object is kept as it is\n" % path)
        lines.append({"raw": raw, "obj": obj, "old": parse(raw)})
    return data, lines


def render(lines):
    """The file's bytes: each line as it was read, a changed or new object written as one compact JSON line."""
    out = []
    for e in lines:
        if e["obj"] is not None and (e["raw"] is None or e["obj"] != e["old"]):
            out.append(json.dumps(e["obj"], separators=(",", ":")).encode("ascii") + b"\n")
        else:
            out.append(e["raw"])
    return b"".join(out)


def replace(path, data):
    """Replace the file at path by data: a new temporary file in its folder, renamed over it, with the mode it had."""
    try:
        mode = stat.S_IMODE(os.stat(path).st_mode)
    except FileNotFoundError:
        mode = 0o644
    fd, tmp = tempfile.mkstemp(prefix=os.path.basename(path) + ".", suffix=".tmp", dir=os.path.dirname(path) or ".")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def harness(op, state_dir):
    """The objects `harness.py <op> <state-dir>` prints, one JSON object per line. The harness runs as a child with this
    interpreter, isolated (-I); the backend is the one the state folder names, else the one SCHED_HARNESS selects. A
    nonzero exit is a Fail. `events` is read with --no-write: the state folder is not written."""
    args = ["events", "--no-write"] if op == "events" else [op]
    p = subprocess.run([sys.executable, "-I", os.path.join(HERE, "harness.py")] + args + [state_dir],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        why = (p.stderr.decode("utf-8", "replace").strip().splitlines() or [""])[-1]
        raise Fail("harness.py %s %s exited %d%s" % (op, state_dir, p.returncode, ": " + why if why else ""))
    objs = []
    for line in p.stdout.decode("utf-8", "replace").splitlines():
        if line.strip():
            try:
                obj = json.loads(line)
            except ValueError:
                continue
            if isinstance(obj, dict):
                objs.append(obj)
    return objs


def session_of(events):
    """The session id of the last start event: a resume keeps it. None when no start event names one."""
    session = None
    for e in events:
        if e.get("type") == "start" and isinstance(e.get("session"), str) and e["session"]:
            session = e["session"]
    return session


def role_of(agent):
    """tester, implementer or reviewer: the part of a dispatch's agent name after its last ":" or "-" (noodlebot:tester,
    noodlebot-tester, widgets-tester), else None."""
    name = re.split(r"[:-]", agent)[-1] if isinstance(agent, str) else ""
    return name if name in ROLES else None


def known(cost):
    return isinstance(cost, (int, float)) and not isinstance(cost, bool)


def pool_windows(state_dir, pool_override=None):
    """C06-AC-3: the shared pool's windows for a subscription target session: capacity.observation of the session's
    pool (launch.json) in the capacity ledger of <state-dir>/../../../, at the fill's time. Each window gets "age_s" (the
    fill's time minus its observed time, None when it has none), "scope": "shared pool" and "allowance_delta":
    "unavailable". []: the pool has no unexpired window (unavailable). capacity.py is imported here, and only for such a
    session."""
    pool = pool_override
    if not isinstance(pool, str) or not pool:
        for name in ("launch.json", "route.json"):
            try:
                with open(os.path.join(state_dir, name), encoding="utf-8") as f:
                    pool = json.load(f).get("pool")
                break
            except (OSError, ValueError, AttributeError, RecursionError):
                pass
    if not isinstance(pool, str) or not pool:
        return []
    import time
    if HERE not in sys.path:   # this script runs isolated (-I): capacity.py is found through its own folder
        sys.path.insert(0, HERE)
    import capacity
    now = int(time.time())
    led, _ = capacity.load(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(state_dir)))))
    out = []
    for w in capacity.observation(led, pool, now):
        seen = w.get("observed")
        age = now - seen if isinstance(seen, (int, float)) and not isinstance(seen, bool) else None
        out.append(dict(w, age_s=age, scope="shared pool", allowance_delta="unavailable"))
    return out


def billing_keys(d, state_dir):
    """The keys a line filled from dispatch d takes for its target billing (C06-AC-3): "billing", the dispatch's billing
    object, and for a subscription also "windows" (pool_windows). {} for a dispatch with no billing object: a historical line
    gains no key, so the old lines and the new ones stay apart."""
    b = d.get("billing")
    if not isinstance(b, dict):
        return {}
    return {"billing": b, "windows": pool_windows(state_dir)} if b.get("basis") == "subscription" else {"billing": b}


def write_json(path, value):
    """Replace PATH with one JSON object, so readers see the prior or the complete next record."""
    replace(path, (json.dumps(value, separators=(",", ":")) + "\n").encode("utf-8"))


def request_doc(path):
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError, RecursionError):
        return {}
    return doc if isinstance(doc, dict) else {}


def launch_request(q, repo, unit_kind, unit_key):
    """Persist one routed start under a unique launch id before run-session.sh can reuse route.json."""
    q = os.path.abspath(q)
    request = request_doc(os.path.join(q, "request.json"))
    route = request_doc(os.path.join(q, "route.json"))
    if not route:
        raise Fail("the role request has no readable route")
    launch_id = uuid.uuid4().hex
    started_epoch = time.time()
    started = datetime.datetime.fromtimestamp(started_epoch, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    doc = {"repo": request.get("repo") or repo, "parent_session": request.get("parent_session"),
           "unit_kind": request.get("unit_kind") or unit_kind, "unit_key": request.get("unit_key") or unit_key,
           "request_id": request.get("request_id", request.get("id")), "launch_id": launch_id,
           "role": request.get("role"), "logical_role": request.get("logical_role"),
           "guard": request.get("guard"), "rung": request.get("rung"),
           "node": request.get("node"), "pr": request.get("pr"), "slice": request.get("slice"),
           "attempt": request.get("attempt"), "review": request.get("review"),
           "label": request.get("label"), "reviewed_work": request.get("reviewed_work"),
           "started": started, "_started_epoch": started_epoch, "ended": None, "wall_s": None,
           "route": route, "harness": route.get("harness"), "pool": route.get("pool"),
           "target": route.get("target"), "model_asked": route.get("model"), "model": None, "models": None,
           "effort_asked": route.get("effort"), "effort": None,
           "input_tokens": None, "output_tokens": None, "cache_read_tokens": None,
           "cache_write_tokens": None, "cost_usd": None, "billing": route.get("billing"), "status": "started"}
    path = os.path.join(q, "launches.jsonl")
    lock = os.open(path + ".lock", os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with open(path, "ab") as f:
            f.write(json.dumps(doc, separators=(",", ":")).encode("ascii") + b"\n")
            f.flush()
            os.fsync(f.fileno())
        route["launch_id"] = launch_id
        write_json(os.path.join(q, "route.json"), route)
    finally:
        os.close(lock)
    print(launch_id)


def usage_evidence(q, route_harness):
    """The four token buckets, and the provider's own amount as "provider_usd", as the target adapter's usage() reads the
    launch's log (all of it: each start has a fresh one). The adapter is the one of the folder's harness file, else of the
    route. {} without an adapter or evidence."""
    try:
        with open(os.path.join(q, "harness"), encoding="utf-8") as f:
            name = f.read().strip()
    except OSError:
        name = ""
    if HERE not in sys.path:   # this script runs isolated (-I), as in pool_windows
        sys.path.insert(0, HERE)
    import harness_targets
    name = name or route_harness
    if name not in harness_targets.TARGET_ADAPTERS:
        return {}
    evidence, _ = harness_targets._usage_of(name, q, 0, None)
    if evidence is None:
        return {}
    return dict({k + "_tokens": evidence["tokens"].get(k) for k in ("input", "output", "cache_read", "cache_write")},
                provider_usd=evidence.get("provider_usd"))


def observed(q):
    """The models the child's own raw log reports (Claude Code stream-json or codex exec --json). What it does not report
    is absent here, so it stays unknown; neither log reports an effort, and the request is never taken as an
    observation."""
    _, lines = read_file(os.path.join(q, "session.jsonl"))
    models, out = [], {}

    def add(model):
        if isinstance(model, str) and model and not model.startswith("<") and model not in models:
            models.append(model)

    for e in lines:
        o = e["obj"]
        if not o:
            continue
        kind = o.get("type")
        if kind == "system" and o.get("subtype") == "init":
            add(o.get("model"))
        elif kind == "assistant" and isinstance(o.get("message"), dict) and not o.get("parent_tool_use_id"):
            add(o["message"].get("model"))
        elif kind == "result" and isinstance(o.get("modelUsage"), dict):
            out["models"] = sorted(o["modelUsage"]) or None
    if models:
        out["model"] = models[-1]
        out["models"] = out.get("models") or models
    return out


def record_end(q, row, status, at, logged=True):
    """Close one launch row: its status, its end at AT (None: not known, the end and duration stay null) and, when the request's
    log is this launch's (logged), the models and usage the log shows."""
    if at is not None and row.get("ended") is None:
        row["ended"] = datetime.datetime.fromtimestamp(at, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    started = row.pop("_started_epoch", None)
    if at is not None and known(started) and row.get("wall_s") is None:
        row["wall_s"] = max(0, round(at - started, 3))
    row["status"] = status
    usage = {}
    if logged:
        row.update(observed(q))
        usage = usage_evidence(q, row.get("harness"))
    # the provider's amount is evidence only: it sets no basis and no cost_usd
    amount = usage.pop("provider_usd", None)
    if row.get("billing") is None or isinstance(row["billing"], dict):
        row["billing"] = dict(row.get("billing") or {}, provider_usd=amount)
    row.update(usage)


def close_launches(q, status=None):
    """Close the launches of a request that are still "started" although their session is over; a closed one is never touched.
    The launch route.json names gets STATUS, else the outcome routes.json has for it, and stays open with neither (it may
    still run). Any other one was restarted from: it gets its outcome of routes.json, else "failed", never "ended" by
    default. The log and session.rc are those of the current route, or of the last one once route.json is gone: another
    launch keeps its end and usage null."""
    q = os.path.abspath(q)
    path = os.path.join(q, "launches.jsonl")

    def still_open(lines):
        return [e["obj"] for e in lines if e["obj"] and e["obj"].get("status") == "started"]

    if not still_open(read_file(path)[1]):
        return
    lock = os.open(path + ".lock", os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        data, lines = read_file(path)
        try:
            with open(os.path.join(q, "routes.json"), encoding="utf-8") as f:
                routes = json.load(f)
        except (OSError, ValueError, RecursionError):
            routes = []
        routes = [r for r in routes if isinstance(r, dict)] if isinstance(routes, list) else []
        outcomes = {r["launch_id"]: "cancelled" if r.get("outcome") == "stopped" else r.get("outcome")
                    for r in routes if r.get("launch_id")}
        named = request_doc(os.path.join(q, "route.json")).get("launch_id")
        routed = os.path.exists(os.path.join(q, "route.json"))
        current = named if routed or not routes else routes[-1].get("launch_id")
        for row in still_open(lines):
            launch_id = row.get("launch_id")
            end = outcomes.get(launch_id)
            if launch_id == named:
                end = status or end
                if end is None:
                    continue
            at = None
            if launch_id == current:
                at = time.time()
                try:   # the runner's own end, when it wrote one for this launch
                    wrote = os.stat(os.path.join(q, "session.rc")).st_mtime
                    if known(row.get("_started_epoch")) and wrote >= row["_started_epoch"]:
                        at = wrote
                except OSError:
                    pass
            record_end(q, row, end if end in STATUSES else "failed", at, launch_id == current)
        out = render(lines)
        if out != data:
            replace(path, out)
    finally:
        os.close(lock)


def finish_launch(q, status):
    """Close the latest actual launch once; missing usage stays null and never gets estimated here."""
    path = os.path.join(os.path.abspath(q), "launches.jsonl")
    lock = os.open(path + ".lock", os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        data, lines = read_file(path)
        found = None
        route = request_doc(os.path.join(q, "route.json"))
        wanted = route.get("launch_id")
        for e in reversed(lines):
            o = e["obj"]
            if o and o.get("launch_id") == wanted and o.get("status") in ("started", "ended", "failed"):
                found = o
                break
        if found is None:
            for e in reversed(lines):
                o = e["obj"]
                if o and o.get("status") in ("started", "ended", "failed"):
                    found = o
                    break
        if found is None:
            return
        record_end(q, found, status, time.time())
        out = render(lines)
        if out != data:
            replace(path, out)
    finally:
        os.close(lock)


def launch_rows(state_dir):
    """The durable per-request routed launches; a historical direct file is also accepted as an input."""
    out = []
    candidates = [os.path.join(state_dir, "launches.jsonl")]
    candidates.extend(sorted(glob.glob(os.path.join(glob.escape(state_dir), "roles", "*", "launches.jsonl"))))
    candidates.extend(sorted(glob.glob(os.path.join(glob.escape(state_dir), "roles", "*", "launches", "*", "launch.json"))))
    seen = set()
    for path in candidates:
        _, lines = read_file(path)
        for e in lines:
            o = e["obj"]
            if not o or not isinstance(o.get("launch_id"), str) or not o["launch_id"]:
                continue
            key = (o.get("repo"), o.get("parent_session"), o.get("unit_kind"), o.get("unit_key"),
                   o.get("request_id"), o["launch_id"])
            if key not in seen:
                out.append({k: v for k, v in o.items() if k != "_started_epoch"})
                seen.add(key)
    return out


def role_requests(state_dir):
    """The request identity and current durable status, including requests which never obtained a route."""
    out = []
    for path in sorted(glob.glob(os.path.join(glob.escape(state_dir), "roles", "*", "request.json"))):
        request = request_doc(path)
        if not request:
            continue
        q = os.path.dirname(path)
        try:
            with open(os.path.join(q, "status"), encoding="utf-8") as f:
                status = f.readline().strip()
        except OSError:
            status = "waiting: not served yet"
        result = request_doc(os.path.join(q, "result.json"))
        out.append((request, status, result))
    return out


def c07_key(row, repo, session, unit_kind, unit_key):
    """One request identity across a repo, parent session and unit; local request ids alone are not keys."""
    return (row.get("repo") or repo, row.get("parent_session") or row.get("session") or session,
            row.get("unit_kind") or unit_kind, str(row.get("unit_key") or unit_key or ""),
            row.get("request_id", row.get("id")))


def producing_launch(judgment_producer, matching):
    """The launch a judgment belongs to: the one it names, or with none named the last one. Never a launch that was
    turned away, and no other than the one it names."""
    able = [l for l in matching if l.get("status") not in ("refused", "limit", "error")]
    if judgment_producer:
        return next((l for l in able if l.get("launch_id") == judgment_producer), None)
    return able[-1] if able else None


def bound(o, path, own, elsewhere):
    """The key of the one request of this state folder that a worktree line is about, or None: the line is another
    parent's, or more than one request fits. own: per request key, the nodes, PRs and launch IDs it is known by;
    elsewhere: the launch IDs the ledger has under other requests. Nothing the line or its folder names may disagree with
    the request, and the producing launch, the unit, the node or the PR it names must agree."""
    kind, name = os.path.normpath(path).split(os.sep)[-3:-1]
    nodes = {str(n) for n in (o.get("node"), name if kind == "node" else None) if n}
    prs = {str(n) for n in (o.get("pr"), name[3:] if kind == "triage" and name.startswith("pr-") else None) if n}
    says = (o.get("repo"), o.get("parent_session") or o.get("session"), o.get("unit_kind"), o.get("unit_key"))
    producer = o.get("producing_launch_id") if isinstance(o.get("producing_launch_id"), str) else None
    fits = []
    for key, (own_nodes, own_prs, launch_ids) in own.items():
        if (o["request_id"] != key[4] or any(s and str(s) != str(k) for s, k in zip(says, key))
                or own_nodes and nodes - own_nodes or own_prs and prs - own_prs
                or producer in elsewhere and producer not in launch_ids):
            continue
        if producer in launch_ids or says[2] and says[3] or nodes & own_nodes or prs & own_prs:
            fits.append(key)
    return fits[0] if len(fits) == 1 else None


def judged_row(launch, judgment, matching, repo, session):
    """One launch's record under its request's judgment; only the producing launch takes the verdict and findings."""
    row = dict(launch)
    row.update({k: v for k, v in judgment.items()
                if k not in ("dispatch", "matched", "outcome", "findings", "launch_id")})
    row["kind"] = "run"
    row["repo"] = launch.get("repo") or judgment.get("repo") or repo
    row["session"] = launch.get("parent_session") or judgment.get("parent_session") or session
    row["parent_session"] = row["session"]
    row["request_id"] = launch.get("request_id", judgment.get("request_id"))
    for k in ("model_asked", "effort_asked"):   # each launch keeps its own route, whatever the judged one asked
        if k in launch:
            row[k] = launch[k]
    for k in ("role", "guard", "rung", "unit_kind", "unit_key", "node", "pr", "slice", "attempt", "review", "label",
              "reviewed_work"):
        if launch.get(k) is not None:
            row[k] = launch[k]
    if not row.get("logical_role") and judgment.get("role") is not None:
        row["logical_role"] = judgment["role"]
    row["status"] = launch.get("status") or "unrecorded"
    final = producing_launch(judgment.get("producing_launch_id"), matching)
    if final is not None and final["launch_id"] == launch["launch_id"] and judgment.get("outcome") is not None:
        row["outcome"] = judgment["outcome"]
        if "findings" in judgment:
            row["findings"] = judgment["findings"]
    return row


def merged_row(prior, row):
    """A launch's ledger line brought up to date. A judgment the ledger holds survives a worktree that lost it (the
    guard restores the worktree); cancellation and violation replace it."""
    out = dict(prior)
    out.update(row)
    if "windows" in prior:
        out["windows"] = prior["windows"]
    if row.get("outcome") in ("cancelled", "violation"):
        out.pop("findings", None)
    elif row.get("outcome") in (None, "unrecorded") and prior.get("outcome") not in (None, "unrecorded", "cancelled",
                                                                                    "violation"):
        out["outcome"] = prior["outcome"]
        if "findings" in prior:
            out["findings"] = prior["findings"]
    return out


def fill_role_evidence(worktree, state_dir, repo):
    """Expand judged role requests into one line per launch, and retain waits that had no launch."""
    paths = sorted(p for p in glob.glob(os.path.join(glob.escape(worktree), "out", "*", "*", "role-runs.jsonl"))
                   if os.path.isfile(p))
    events = harness("events", state_dir)
    session = session_of(events)
    if session is None:
        return
    unit_kind, unit_key = os.path.abspath(state_dir).split(os.sep)[-2:]
    for q in sorted(glob.glob(os.path.join(glob.escape(state_dir), "roles", "*"))):
        # a request that is over, or waits for its next route, has no session: a launch left open is closed from its records
        if os.path.exists(os.path.join(q, "result.json")) or not os.path.exists(os.path.join(q, "route.json")):
            try:
                close_launches(q)
            except OSError as e:
                sys.stderr.write("role_runs.py: %s: its open launch is left as it is: %s\n" % (q, e))
    launches = launch_rows(state_dir)
    requests = role_requests(state_dir)
    for request, status, result in requests:
        request.setdefault("repo", repo)
        request.setdefault("parent_session", session)
        request.setdefault("unit_kind", unit_kind)
        request.setdefault("unit_key", unit_key)
        request.setdefault("request_id", request.get("id"))
        if not request.get("node") and request.get("unit_kind") == "node":
            request["node"] = request.get("unit_key")
    wait_by_key = {}
    for request, status, result in requests:
        if result.get("reason", "").startswith("role violation:"):
            status = "violation"
        key = c07_key(request, repo, session, unit_kind, unit_key)
        if not any(c07_key(l, repo, session, unit_kind, unit_key) == key for l in launches):
            wait_by_key[key] = (request, status, result)
    # Only the requests this state folder has are this fill's: another parent's line stays as it is and reaches no ledger.
    own, by_key = {}, {}
    for launch in launches:
        by_key.setdefault(c07_key(launch, repo, session, unit_kind, unit_key), []).append(launch)
    for source in [request for request, _, _ in requests] + launches:
        key = c07_key(source, repo, session, unit_kind, unit_key)
        nodes, prs, launch_ids = own.setdefault(key, (set(), set(), set()))
        nodes.update(str(n) for n in (source.get("node"), key[3] if key[2] == "node" else None) if n)
        prs.update(str(n) for n in (source.get("pr"), key[3] if key[2] == "pr" else None) if n)
        launch_ids.update([source["launch_id"]] if source.get("launch_id") else [])
        if key[2:4] == ("pr", unit_key):
            try:   # the loop's record of the node an update run is for
                with open(os.path.join(state_dir, "node"), encoding="utf-8") as f:
                    nodes.update(f.read().split())
            except OSError:
                pass

    ledger = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(state_dir))), "role-runs.jsonl")
    fd = os.open(ledger + ".lock", os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        archive = []
        expanded = set()
        file_by_key = {}
        file_updates = []
        files = [(path,) + read_file(path) for path in paths]
        led_data, led = read_file(ledger)
        elsewhere = {e["obj"]["launch_id"] for e in led if e["obj"] and e["obj"].get("launch_id")
                     and c07_key(e["obj"], repo, session, unit_kind, unit_key) not in own}
        claims = {}
        for path, _, lines in files:
            for e in lines:
                o = e["obj"]
                e["key"] = (bound(o, path, own, elsewhere) if o and o.get("kind") == "run" and "request_id" in o else None)
                claims.setdefault(e["key"], set()).add(path)
        # The latest judgment of each request that a launch can take, a later one that none can (loose), and the rows an
        # earlier fill already made for its launches.
        judgments, loose, earlier = {}, {}, {}
        for _, _, lines in files:
            for e in lines:
                o, key = e["obj"], e["key"]
                if key is None or len(claims[key]) > 1:
                    e["key"] = None   # lines in two folders claim the request: neither is taken
                elif o.get("launch_id"):
                    earlier[(key, o["launch_id"])] = o
                elif "session" not in o or o.get("outcome") is not None:
                    producer = o.get("producing_launch_id")
                    # a line an earlier fill found no launch for gets none that started later, unless it names it
                    if (producer or "session" not in o) and producing_launch(producer, by_key.get(key, [])):
                        judgments[key] = o
                        loose.pop(key, None)
                    else:
                        loose[key] = o
        waited = set()
        for path, data, lines in files:
            updated = []
            for e in lines:
                o, key = e["obj"], e["key"]
                if key is None:
                    updated.append(e)
                    continue
                file_by_key.setdefault(key, updated)
                matching = by_key.get(key, [])
                identity = dict(zip(("repo", "session", "unit_kind", "unit_key", "request_id"), key), parent_session=key[1])
                if o.get("launch_id") and not any(l["launch_id"] == o["launch_id"] for l in matching):
                    updated.append(e)
                    archive.append(o)
                elif matching:
                    if any((key, l["launch_id"]) in expanded for l in matching):
                        continue   # this request's launches are listed already: a repeat adds nothing
                    judgment = judgments.get(key)
                    for launch in matching:
                        prior = earlier.get((key, launch["launch_id"]))
                        if judgment is None:
                            # the launch record is newer than an earlier fill's copy of it, which may predate its end
                            row = dict(prior or {})
                            row.update({k: v for k, v in launch.items() if v is not None or k not in row}, kind="run")
                        else:
                            row = judged_row(launch, judgment, matching, repo, session)
                            if prior and "windows" in prior:
                                row["windows"] = prior["windows"]
                        row.setdefault("repo", repo)
                        row.setdefault("session", row.get("parent_session") or session)
                        row["parent_session"] = row["session"]
                        billing = row.get("billing")
                        if isinstance(billing, dict) and billing.get("basis") == "subscription":
                            row.setdefault("windows", pool_windows(state_dir, launch.get("pool")))
                        archive.append(row)
                        updated.append({"raw": None, "obj": row, "old": None})
                        expanded.add((key, launch["launch_id"]))
                    if key in loose:
                        row = dict(loose[key], **identity, status="unlinked")
                        archive.append(row)
                        updated.append({"raw": None, "obj": row, "old": None})
                elif key not in waited:   # one line per request with no launch: its latest judgment, else its wait
                    waited.add(key)
                    req, req_status, result = wait_by_key[key]
                    row = dict(loose.get(key, o), **identity)
                    row["status"] = "waiting" if req_status.startswith("waiting") or not req_status else req_status
                    for k in ("role", "guard", "rung", "node", "pr", "slice", "attempt", "review", "label", "reviewed_work"):
                        if k not in row and req.get(k) is not None:
                            row[k] = req[k]
                    row.pop("attempt", None)
                    archive.append(row)
                    updated.append({"raw": None, "obj": row, "old": None})
            file_updates.append((path, data, updated))
        # Launches without an orchestrator judgment remain visible with their route status.
        for launch in launches:
            key = c07_key(launch, repo, session, unit_kind, unit_key)
            if (key, launch.get("launch_id")) in expanded:
                continue
            row = dict(launch)
            row["kind"] = "run"
            row["repo"] = launch.get("repo") or repo
            row["session"] = launch.get("parent_session") or session
            row["parent_session"] = row["session"]
            if row.get("status") in ("stopped", "cancelled"):
                row["status"] = "cancelled"
                row["outcome"] = "cancelled"
            elif row.get("status") == "violation":
                row["outcome"] = "violation"
            elif row.get("status") == "ended":
                row["outcome"] = "unrecorded"
            if isinstance(row.get("billing"), dict) and row["billing"].get("basis") == "subscription":
                row.setdefault("windows", launch.get("windows", pool_windows(state_dir, launch.get("pool"))))
            archive.append(row)
            if key in file_by_key:
                file_by_key[key].append({"raw": None, "obj": row, "old": None})
            expanded.add((key, launch.get("launch_id")))

        # A request's launch list can grow after an earlier fill. Keep the judgment on its producing
        # launch and refresh terminal status for every launch before writing either archive.
        request_state = {c07_key(request, repo, session, unit_kind, unit_key): (status, result)
                         for request, status, result in requests}
        launch_by_key = {}
        for launch in launches:
            key = c07_key(launch, repo, session, unit_kind, unit_key)
            launch_by_key.setdefault(key, {})[launch.get("launch_id")] = launch
        groups = {}
        for row in archive:
            if row.get("kind") == "run" and "request_id" in row and row.get("launch_id"):
                groups.setdefault(c07_key(row, repo, session, unit_kind, unit_key), []).append(row)
        for key, rows in groups.items():
            source = next((row for row in reversed(rows)
                           if row.get("outcome") not in (None, "unrecorded", "cancelled", "violation")), None)
            outcome = source.get("outcome") if source else None
            findings = source.get("findings") if source else None
            has_findings = source is not None and "findings" in source
            producing = source.get("producing_launch_id") if source else None
            matching = [launch for launch in launches if c07_key(launch, repo, session, unit_kind, unit_key) == key]
            final = producing_launch(producing, matching)
            # a cancellation or violation also lands on a turned-away launch that was named, or was the last with none
            closing = final or next((l for l in reversed(matching)
                                     if not producing or l.get("launch_id") == producing), None)
            status, result = request_state.get(key, ("", {}))
            cancelled = result.get("outcome") == "stopped" or status == "stopped"
            violated = result.get("reason", "").startswith("role violation:")
            for row in rows:
                launch = launch_by_key.get(key, {}).get(row.get("launch_id"))
                if launch is None:
                    continue   # its launch record is gone: the row is all that is left of it
                current_status = launch.get("status") or row.get("status") or "unrecorded"
                is_final = final is not None and row.get("launch_id") == final.get("launch_id")
                is_closing = closing is not None and row.get("launch_id") == closing.get("launch_id")
                if cancelled and (is_closing or current_status not in ("refused", "limit", "error")):
                    row["status"] = "cancelled"
                    row["outcome"] = "cancelled"
                    row.pop("findings", None)
                elif current_status in ("stopped", "cancelled"):
                    row["status"] = "cancelled"
                    row["outcome"] = "cancelled"
                    row.pop("findings", None)
                elif current_status == "violation" or violated and is_closing:
                    row["status"] = "violation"
                    row["outcome"] = "violation"
                    row.pop("findings", None)
                else:
                    row["status"] = current_status
                    if is_final and outcome is not None:
                        row["outcome"] = outcome
                        if has_findings:
                            row["findings"] = findings
                    elif current_status not in ("refused", "limit", "error"):
                        row["outcome"] = "unrecorded"
                        row.pop("findings", None)
                    else:
                        row.pop("outcome", None)
                        row.pop("findings", None)

        for path, data, updated in file_updates:
            rendered = render(updated)
            if rendered != data:
                replace(path, rendered)

        # Requests which never had an orchestrator judgment and never had a launch still leave wait evidence.
        for key, (req, status, result) in wait_by_key.items():
            if any(c07_key(row, repo, session, unit_kind, unit_key) == key for row in archive):
                continue
            state = "waiting" if status.startswith("waiting") else status
            row = {k: req.get(k) for k in ("repo", "parent_session", "unit_kind", "unit_key", "request_id", "role", "logical_role",
                    "guard", "rung", "node", "pr", "slice", "attempt", "review", "label", "reviewed_work") if req.get(k) is not None}
            row.update(kind="run", session=req.get("parent_session") or session, status=state)
            row.pop("attempt", None)
            if result.get("outcome") == "stopped":
                row["outcome"] = "cancelled"
            if state in ("stopped", "cancelled"):
                row["status"] = "cancelled"
                row["outcome"] = "cancelled"
            elif state == "failed" and result.get("reason", "").startswith("role violation:"):
                row["status"] = "violation"
                row["outcome"] = "violation"
            archive.append(row)

        # The line without a launch of a request whose judgment a launch has taken since goes: a request has one verdict.
        settled = {c07_key(row, repo, session, unit_kind, unit_key) for row in archive if row.get("launch_id")
                   and row.get("outcome") not in (None, "unrecorded", "cancelled", "violation")} - set(loose)
        keys, kept = {}, []
        for e in led:
            o = e["obj"]
            if o and (o.get("launch_id") or "request_id" in o):
                key = c07_key(o, repo, session, unit_kind, unit_key)
                if not o.get("launch_id") and o.get("outcome") is not None and key in settled:
                    continue
                keys[key + (o.get("launch_id"),)] = e
            kept.append(e)
        new = []
        for row in archive:
            key = c07_key(row, repo, session, unit_kind, unit_key) + (row.get("launch_id"),)
            prior = keys.get(key)
            if prior is None:
                keys[key] = {"raw": None, "obj": dict(row), "old": None}
                new.append(keys[key])
            else:
                merged = merged_row(prior["obj"], row)
                if merged != prior["obj"]:
                    prior["raw"], prior["obj"] = None, merged
        out = render(kept + new)
        if out != led_data:
            replace(ledger, out)
    finally:
        os.close(fd)


def fill(worktree, state_dir, repo):
    paths = sorted(p for p in glob.glob(os.path.join(glob.escape(worktree), "out", "*", "*", "role-runs.jsonl"))
                   if os.path.isfile(p))
    if not paths:
        fill_role_evidence(worktree, state_dir, repo)
        return
    session = session_of(harness("events", state_dir))
    if session is None:
        raise Fail("no start event names a session in %s" % state_dir)
    disp = [d for d in harness("dispatches", state_dir) if isinstance(d.get("id"), str)]
    ledger = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(state_dir))), "role-runs.jsonl")
    fd = os.open(ledger + ".lock", os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        files = []
        for p in paths:
            data, lines = read_file(p)
            files.append((p, data, lines))
        led_data, led = read_file(ledger)

        # the dispatches a line names: filled lines of the worktree's files, and ledger lines but the unrecorded ones
        named = set()
        for _, _, lines in files:
            named.update(e["obj"]["dispatch"] for e in lines if e["obj"] and isinstance(e["obj"].get("dispatch"), str))
        for e in led:
            o = e["obj"]
            if o and o.get("outcome") != "unrecorded" and isinstance(o.get("dispatch"), str):
                named.add(o["dispatch"])

        taken = set(named)
        for _, _, lines in files:
            for e in lines:
                o = e["obj"]
                if o is None or o.get("kind") != "run" or "session" in o or "request_id" in o:
                    continue
                label = o.get("label")
                cand = [d for d in disp if d.get("label") == label and d["id"] not in taken]
                d = cand[0] if isinstance(label, str) and cand else None
                if d is not None:
                    taken.add(d["id"])
                o["repo"] = repo
                o["session"] = session
                o["dispatch"] = d["id"] if d is not None else None
                o["matched"] = d is not None
                for k in FIGURES:
                    o[k] = d.get(k) if d is not None else None
                if d is not None:
                    o.update(billing_keys(d, state_dir))

        for _, _, lines in files:
            runs = [e["obj"] for e in lines if e["obj"] and e["obj"].get("kind") == "run"]
            for e in lines:
                o = e["obj"]
                if o is None or o.get("kind") not in ("slice", "node") or "session" in o:
                    continue   # a slice or node line an earlier session stamped is left as it is
                o["repo"], o["session"] = repo, session
                if o["kind"] == "slice":
                    mine = [r for r in runs if r.get("slice") == o.get("slice")]
                    unknown = [r for r in mine if not known(r.get("cost_usd"))]
                    o["cost_usd"] = None if unknown else round(sum(r["cost_usd"] for r in mine), 10)
                    o["runs_unknown"] = len(unknown)

        # the ledger: what it holds already, then what the filled lines and the unnamed dispatches add
        keys, other, unrec = set(), set(), set()
        for e in led:
            o = e["obj"]
            if o is None:
                continue
            if o.get("kind") == "run":
                if o.get("outcome") == "unrecorded":
                    unrec.add((o.get("session"), o.get("dispatch")))
                else:
                    keys.add((o.get("session"), o.get("label")))
            elif o.get("kind") in ("slice", "node"):
                other.add((o.get("session"), o.get("kind"), o.get("node"), o.get("slice")))

        new = []
        for _, _, lines in files:
            for e in lines:
                o = e["obj"]
                if o is None:
                    continue
                if o.get("kind") == "run" and "request_id" in o:
                    continue   # keyed by request and launch: fill_role_evidence writes it
                if o.get("kind") == "run" and "session" in o:
                    key = (o["session"], o.get("label"))
                    if key in keys:
                        continue
                    keys.add(key)
                    line = {"raw": None, "obj": dict(o), "old": None}
                    want = ("unrecorded", o["session"], o.get("label"), o.get("dispatch"))
                    at = [i for i, x in enumerate(led) if x["obj"] is not None
                          and (x["obj"].get("outcome"), x["obj"].get("session"), x["obj"].get("label"),
                               x["obj"].get("dispatch")) == want]
                    if at and o.get("dispatch") is not None:
                        led[at[0]] = line
                    else:
                        new.append(line)
                elif o.get("kind") in ("slice", "node"):
                    key = (o.get("session"), o["kind"], o.get("node"), o.get("slice"))
                    if key in other:
                        continue
                    other.add(key)
                    new.append({"raw": None, "obj": dict(o), "old": None})

        for d in disp:
            if d["id"] in taken or (session, d["id"]) in unrec:
                continue
            line = {"kind": "run", "outcome": "unrecorded", "role": role_of(d.get("agent")), "repo": repo,
                    "session": session, "dispatch": d["id"], "label": d.get("label")}
            for k in FIGURES:
                line[k] = d.get(k)
            line.update(billing_keys(d, state_dir))
            unrec.add((session, d["id"]))
            new.append({"raw": None, "obj": line, "old": None})

        for p, data, lines in files:
            out = render(lines)
            if out != data:
                replace(p, out)
        out = render(led + new)
        if out != led_data:
            replace(ledger, out)
    finally:
        os.close(fd)
    fill_role_evidence(worktree, state_dir, repo)


def main(argv):
    ap = argparse.ArgumentParser(prog="role_runs.py")
    sub = ap.add_subparsers(dest="op", required=True)
    fp = sub.add_parser("fill", help="fill the role-run record of the session from its dispatches")
    fp.add_argument("worktree")
    fp.add_argument("state_dir")
    fp.add_argument("--repo", required=True, help="the repository, owner/name")
    lp = sub.add_parser("launch", help="record a routed role request launch before its route file is reused")
    lp.add_argument("request_dir")
    lp.add_argument("--repo", default="")
    lp.add_argument("--unit-kind", default="")
    lp.add_argument("--unit-key", default="")
    ep = sub.add_parser("finish", help="finish a routed role request launch")
    ep.add_argument("request_dir")
    ep.add_argument("--status", choices=STATUSES, default="ended")
    cp = sub.add_parser("close", help="close a role request's launches that are still open after their session")
    cp.add_argument("request_dir")
    cp.add_argument("--status", choices=STATUSES, help="how the launch that route.json names ended")
    a = ap.parse_args(argv)
    if a.op == "fill" and not REPO.fullmatch(a.repo):
        ap.error("--repo takes owner/name")
    try:
        if a.op == "fill":
            fill(a.worktree, a.state_dir, a.repo)
        elif a.op == "launch":
            launch_request(a.request_dir, a.repo, a.unit_kind, a.unit_key)
        elif a.op == "close":
            close_launches(a.request_dir, a.status)
        else:
            finish_launch(a.request_dir, a.status)
    except Fail as e:
        sys.stderr.write("role_runs.py: fill: %s\n" % e)
        return 1
    except OSError as e:
        sys.stderr.write("role_runs.py: fill: %s\n" % e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
