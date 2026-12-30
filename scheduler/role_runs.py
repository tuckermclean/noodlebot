#!/usr/bin/env python3
"""Fill the role-run record of a session from its dispatches (C03): the fill of change 3 and the ledger of change 4.

  role_runs.py fill <worktree> <state-dir> --repo <owner/name>

The orchestrator appends one JSON line per role run to <worktree>/out/<kind>/<key>/role-runs.jsonl (a node build:
out/node/<ID>/; a triage run: out/triage/pr-<N>/), and a slice or node line when the slice or the build ends. A worktree
with no such file is left alone: no ledger, no output. Otherwise the fill reads the session's dispatches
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
"""
import argparse
import fcntl
import glob
import json
import os
import re
import stat
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROLES = ("tester", "implementer", "reviewer")
FIGURES = ("model", "models", "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "cost_usd",
           "started", "wall_s")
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


def pool_windows(state_dir):
    """C06-AC-3: the shared pool's windows for a subscription target session: capacity.observation of the session's
    pool (launch.json) in the capacity ledger of <state-dir>/../../../, at the fill's time. Each window gets "age_s" (the
    fill's time minus its observed time, None when it has none), "scope": "shared pool" and "allowance_delta":
    "unavailable". []: the pool has no unexpired window (unavailable). capacity.py is imported here, and only for such a
    session."""
    try:
        with open(os.path.join(state_dir, "launch.json"), encoding="utf-8") as f:
            pool = json.load(f).get("pool")
    except (OSError, ValueError, AttributeError, RecursionError):
        return []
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


def fill(worktree, state_dir, repo):
    paths = sorted(p for p in glob.glob(os.path.join(glob.escape(worktree), "out", "*", "*", "role-runs.jsonl"))
                   if os.path.isfile(p))
    if not paths:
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
                if o is None or o.get("kind") != "run" or "session" in o:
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


def main(argv):
    ap = argparse.ArgumentParser(prog="role_runs.py")
    sub = ap.add_subparsers(dest="op", required=True)
    fp = sub.add_parser("fill", help="fill the role-run record of the session from its dispatches")
    fp.add_argument("worktree")
    fp.add_argument("state_dir")
    fp.add_argument("--repo", required=True, help="the repository, owner/name")
    a = ap.parse_args(argv)
    if not REPO.fullmatch(a.repo):
        ap.error("--repo takes owner/name")
    try:
        fill(a.worktree, a.state_dir, a.repo)
    except Fail as e:
        sys.stderr.write("role_runs.py: fill: %s\n" % e)
        return 1
    except OSError as e:
        sys.stderr.write("role_runs.py: fill: %s\n" % e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
