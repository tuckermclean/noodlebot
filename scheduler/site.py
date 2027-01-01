#!/usr/bin/env python3
"""The status site's data files, built from what the loops keep on the machine (no GitHub call).

  site.py build --data-root DIR --repos FILE --out DIR [--throttle LINE] [--now EPOCH]

Writes to --out (replacing its contents), as sorted-key JSON without spaces:
  repo.<owner>.<name>.json  one per listed repository whose state/<name>/visibility holds "public": each node has issue
                            (its recorded home issue, else the first #N on its spec's Resolves line, else null) and the
                            file has groups (the graph's groups block, W15: names filtered and cut, published IDs only)
  throttle.json             the plan's windows, the throttle line, the five-hour history
  activity.json             the last 100 status-log events, the triage issues, the deploy record
  stats.json                the public repositories' role-run counters per local day, the last 90 days (W07); only
                            when a public ledger has a line (scheduler/site-stats-schema.json names its keys and types)
  pools.json                each recorded inference pool's state, reason, reopening time, windows, running sessions,
                            spend and five-hour history, the month's metered spend, the last ten sessions and the
                            summary (W08); only when two or more pools are recorded and state/capacities.json exists
                            (scheduler/site-pools-schema.json names its keys and types), with routes (W10) when
                            state/routes.jsonl has picks: the last ten picks, newest first, each with the pool it
                            moved from, if any (scheduler/site-routes-schema.json names the keys and types of routes)
scheduler/site-schema.json names every key and type. Fields are chosen by name, never dumped; every
string read from a file goes through text() (local paths and token-shaped strings removed), then the
length cuts apply. A pr-open node has merge_ready and merge_why (report.json's merge record of its PR, its head and
mergeable from open-prs.tsv, pr/<N>'s session, FAILED and QUESTION.md; null in other states). Node states: ready.py is run over the files the loop cached (never re-implemented),
a loop's lock is read from /proc/locks as loops.sh does. site.py itself never opens session logs, session.stderr,
environment files, prompts or ~/.config/noodlebot/ (but for the --repos list); its pools.json child (capacity.py
pools, run only when state/capacities.json exists) reads the profile files, the budget file, the credential file a
profile names, and the session folders' profile, harness, session.pid and session logs under state/.
Exits 1 when the list is unreadable or --out is unwritable; a repository's own bad files give defaults.

  site.py publish --data-root DIR --repos FILE --gist ID [--throttle LINE] [--now EPOCH]
                  [--min-interval SECONDS] [--keepalive SECONDS]

Builds into DIR/site/out/ and sends what changed to the gist in one `gh api -X PATCH gists/ID --input
FILE` (GH_TOKEN is inherited from the environment, never an argument, output or file; gists are never
created). Changed files go as {"content": ...}, files no longer built as null, plus manifest.json:
{version (site-schema.json), updated (when the content last changed), seen (this publish), files
{name: sha256}}. DIR/site/published.json holds the last manifest sent, written (temp file and rename)
only after a 2xx answer. A change is sent at most every --min-interval seconds (60); with nothing
changed a manifest-only keepalive goes every --keepalive seconds (900). DIR/site/lock is held
non-blocking: a publish that finds it held does nothing and exits 0. A 404 or any other failed call
logs one stderr line `site.py: publish failed (<status>)` (status: 404 with the gist ID, HTTP code, or
`no answer: <reason>`; never the response body) and exits 1, published.json untouched. build's own
warnings during a publish go to DIR/site/build.log; a fatal build error is the one line
`publish failed (build: <reason>)`, so that line is the only stderr output.
--keepalive 0 turns the keepalive off.
"""
import argparse
import collections
import datetime
import fcntl
import glob
import hashlib
import json
import math
import os
import re
import stat
import subprocess
import sys
import time

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import harness   # the one interface to the agent harness (S08)
import forge   # the one interface to the code forge (G04)
URL = re.compile(r"https?://[^\s<>\"')\]]+")
PATH = re.compile(r"(?<![\w.~-])/[\w.@+-]+(?:/[\w.@+-]*)+")
TOKEN = re.compile(r"(?:ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|sk-ant-)[\w-]*")
RUN = re.compile(r"[A-Za-z0-9+/]{40,}")
LOOP_PREFIX = re.compile(r"^open=\[[^\]]*\] merged-prs=\[[^\]]*\]; ")
DEPLOY = re.compile(r"(deployed|not deployed|rolled back)\b")
SAFE = re.compile(r"^[A-Za-z0-9][\w.-]*$")
HOLD = re.compile(r"hold:\s*")  # the throttle line's hold prefix
LOCAL = []  # literal strings (runtime root, HOME) the filter removes


LOGFILE = [None]  # during a publish, build's warnings go to DIR/site/build.log, not stderr


def log(msg):
    print("site.py: " + msg, file=LOGFILE[0] or sys.stderr)


def fatal(msg):
    if LOGFILE[0]:  # during a publish: publish() reports it as its one stderr line
        raise RuntimeError(msg)
    log(msg)
    sys.exit(1)


def text(s):
    """The one filter: local paths, the runtime root, HOME and token-shaped strings out; URLs kept."""
    out, pos = [], 0
    for lit in LOCAL:
        s = s.replace(lit, "…")
    for m in list(URL.finditer(s)) + [None]:
        end = m.start() if m else len(s)
        part = PATH.sub("…", s[pos:end])
        out.append(RUN.sub("[redacted]", TOKEN.sub("[redacted]", part)))
        if m:
            out.append(TOKEN.sub("[redacted]", m.group(0)))
            pos = m.end()
    return "".join(out)


def cut(s, n):
    return s[:n]


def read(path, limit=None):
    """The file's text, None when missing, unreadable or a symlink (never followed)."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, encoding="utf-8", errors="replace") as f:
            return f.read(limit) if limit else f.read()
    except OSError:
        return None


def first_line(path, n=300):
    """The filtered, cut first line of a file; None when it is missing."""
    s = read(path, 4000)
    if s is None:
        return None
    lines = s.splitlines()
    return cut(text(lines[0].strip()), n) if lines else ""


def jdump(obj):
    return (json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False) + "\n").encode("utf-8")


# ---- the loop's facts

_NESTED_PIDNS = []
INIT_PIDNS = "pid:[4026531836]"  # the kernel's fixed name of the initial pid namespace (PROC_PID_INIT_INO)


def scan_fdinfo():
    """Whether held() may scan /proc/<pid>/fdinfo after a /proc/locks miss: under NOODLEBOT_PROC_LOCKS
    (tests), or outside the initial pid namespace (/proc/self/ns/pid is not INIT_PIDNS; unreadable:
    unknown, so yes). NSpid in /proc/self/status cannot tell: a /proc mounted inside the namespace shows
    one pid. In the initial namespace /proc/locks lists every lock, so the scan could find nothing and
    would only cost (thousands of fds). Computed once."""
    if os.environ.get("NOODLEBOT_PROC_LOCKS"):
        return True
    if not _NESTED_PIDNS:
        try:
            _NESTED_PIDNS.append(os.readlink("/proc/self/ns/pid") != INIT_PIDNS)
        except OSError:
            _NESTED_PIDNS.append(True)
    return _NESTED_PIDNS[0]


def held(lockfile):
    """Some process holds a lock on the file, as /proc/locks shows it (as loops.sh held() reads it).
    NOODLEBOT_PROC_LOCKS names the file read instead (tests only); with no line there, the lock lines
    in /proc/<pid>/fdinfo/<fd> of the fds with the file's inode are tried, only where scan_fdinfo() says
    so (not in the initial pid namespace, whose /proc/locks lists every lock: the scan would be pure cost).
    /proc/locks is a seq_file read by position: when other locks come and go during one read, a line can be
    skipped, and a skipped line is a false "not held". A new open fixes it, so when the list has no line for
    the file it is read again, up to three reads in all (as loops.sh held() does), before the fdinfo fallback."""
    try:
        st = os.stat(lockfile)
    except OSError:
        return False
    dev = "%d:%d" % (os.major(st.st_dev), os.minor(st.st_dev))
    mdev = []

    def match(lines):
        for line in lines:
            w = line.split()
            if len(w) < 6 or w[1] == "->":
                continue
            ldev, _, lino = w[5].rpartition(":")
            if lino != str(st.st_ino):
                continue
            try:
                a, b = ldev.split(":")
                ldev = "%d:%d" % (int(a, 16), int(b, 16))
            except ValueError:
                continue
            if ldev == dev:
                return True
            if not mdev:
                try:
                    r = subprocess.run(["findmnt", "-n", "-o", "MAJ:MIN", "-T", lockfile], capture_output=True, text=True)
                    mdev.append(r.stdout.replace(" ", "").strip() or "none")
                except OSError:
                    mdev.append("none")
            if ldev == mdev[0]:
                return True
        return False

    for _ in range(3):
        try:
            with open(os.environ.get("NOODLEBOT_PROC_LOCKS") or "/proc/locks", encoding="utf-8", errors="replace") as f:
                if match(f.read().splitlines()):
                    return True
        except OSError:
            return False
    if not scan_fdinfo():
        return False
    want = "ino:\t%d" % st.st_ino
    for fi in glob.iglob("/proc/[0-9]*/fdinfo/*"):
        try:
            with open(fi, encoding="utf-8", errors="replace") as f:
                t = f.read()
        except OSError:
            continue
        if want not in t.splitlines():
            continue
        if match(l[5:] for l in t.splitlines() if l.startswith("lock:")):
            return True
    return False


def alive(pidfile, key):
    """The pid file's process exists and is that task's session (loop.sh alive())."""
    s = read(pidfile, 64)
    if s is None or not re.fullmatch(r"[0-9]+", s.strip()):
        return False
    try:
        pid = int(s.strip())
        os.kill(pid, 0)
        with open("/proc/%d/cmdline" % pid, "rb") as f:
            cmd = f.read().replace(b"\0", b" ").decode("utf-8", "replace")
    except (OSError, ValueError, OverflowError):
        return False
    return harness.matches(cmd, key)


def feedback_alive(pidfile, node):
    """The pid file's process is a feedback session on node's PR, as loop.sh starts it: `run-session.sh <worktree>
    <state>/node/<ID> /noodlebot:node --feedback <N>` (its command line does not end in the ID; report.py sessions())."""
    s = read(pidfile, 64)
    if s is None or not re.fullmatch(r"[0-9]+", s.strip()):
        return False
    try:
        with open("/proc/%d/cmdline" % int(s.strip()), "rb") as f:
            cmd = f.read().replace(b"\0", b" ").decode("utf-8", "replace")
    except (OSError, ValueError, OverflowError):
        return False
    return re.search(r"run-session\.sh [^ ]+ [^ ]*/node/%s /noodlebot:node --feedback [0-9]+( |$)" % re.escape(node), cmd) is not None


def git_show(clone, spec):
    try:
        r = subprocess.run(["git", "-C", clone, "show", spec], capture_output=True, text=True, errors="replace")
    except OSError:
        return None
    return r.stdout if r.returncode == 0 else None


def graph_doc(src):
    """The graph's mapping, parsed from src; {} when it is unreadable or no mapping (a bad graph is an empty one)."""
    try:
        g = yaml.safe_load(src)
    except Exception:  # noqa: BLE001 - a bad graph is an empty one
        return {}
    return g if isinstance(g, dict) else {}


def graph_nodes(g):
    """The nodes of a graph mapping (graph_doc): those with an ID and a name that are strings."""
    out = []
    for n in g.get("nodes") or []:
        if isinstance(n, dict) and isinstance(n.get("id"), str) and isinstance(n.get("name"), str):
            deps = n.get("deps") or []
            out.append({"id": n["id"], "name": n["name"], "track": str(n.get("track", "")),
                        "deps": [str(d) for d in deps] if isinstance(deps, list) else [],
                        "summary": str(n.get("summary", "")),
                        "status": str(n.get("status") or "planned")})
    return out


def entry(n):
    return {"id": text(n["id"]), "name": text(n["name"]), "track": text(n["track"]),
            "deps": [text(d) for d in n["deps"]], "summary": cut(text(n["summary"]), 300)}


def rows(path):
    s = read(path)
    return [l.split(" ") for l in (s or "").splitlines() if l.strip()]


def spec_of(clone, n):
    """(size, criteria, issue) of the node's spec on origin/main, or None when it has none. issue is the number of the
    first #N on its first **Resolves:** line (scope.py's home issue), or None."""
    src = git_show(clone, "origin/main:nodes/%s-%s.md" % (n["id"], n["name"]))
    if src is None:
        return None
    size, lines = None, src.splitlines()
    for i, l in enumerate(lines):
        if l.startswith("|---") and i + 1 < len(lines):
            cells = [c.strip() for c in lines[i + 1].strip().strip("|").split("|")]
            if len(cells) >= 4:
                size = cut(text(cells[3]), 300)
            break
    crit = []
    pat = re.compile(r"^- \*\*(%s-AC-\d+)\*\* — (.*)$" % re.escape(n["id"]))
    for l in lines:
        m = pat.match(l)
        if m:
            crit.append({"id": text(m.group(1)), "text": cut(text(m.group(2).strip()), 600)})
    issue = None
    for l in lines:
        if l.startswith("**Resolves:**"):
            m = re.search(r"#([0-9]+)", l)
            issue = issue_number(m.group(1)) if m else None
            break
    return size, crit, issue


def ready_ids(state, nodes, merged_ids, open_ids):
    """The IDs ready.py --all prints, run as loop.sh tick() runs it; empty when it fails."""
    g = os.path.join(state, "graph.yaml")
    cmd = [sys.executable, "-I", os.path.join(HERE, "ready.py"), "--graph", g, "--markers", os.path.join(state, "node")]
    for opt, f in (("--subjects", "subjects.txt"), ("--merged-prs", "merged-prs.txt")):
        if os.path.exists(os.path.join(state, f)):
            cmd += [opt, os.path.join(state, f)]
    cmd.append("--all")
    for i in sorted(merged_ids):
        cmd += ["--merged", i]
    for i in sorted(open_ids):
        cmd += ["--open", i]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True)
    except OSError as e:
        log("ready.py: %s" % e)
        return set()
    if r.returncode != 0:
        log("ready.py failed: %s" % r.stderr.strip()[:200])
        return set()
    return {l.split()[0] for l in r.stdout.splitlines() if l.split()}


def branch_id(branch):
    m = re.match(r"^node/([A-Z][0-9][0-9])-", branch)
    return m.group(1) if m else None


# ---- the repository file

def merge_state(state, num, head, mergeable, rec, node=None):
    """(merge_ready, merge_why) of a node's open PR (U04; report.py's merge_state says the same in the status issue).
    head and mergeable are the PR's, from open-prs.tsv; rec is its record in report.json "merge" (head, review_head,
    verdict, ci, unread, frozen, approved; frozen and approved are left out when null); the PR's own folder pr/<N> holds its session and question. The node's own session (harness
    match) and question make the node running or question, never pr-open, so they are not read here; a feedback session
    in node/<ID> (node) does not, so it is read here. A FAILED in pr/<N> makes the PR not ready ("its run failed"); a FAILED in
    node/<ID> makes the node state failed, so merge_state is not reached for it. A not-ready PR always has a reason."""
    d = os.path.join(state, "pr", num) if num.isdigit() else None
    rec = rec if isinstance(rec, dict) else {}
    field = lambda k: rec[k] if isinstance(rec.get(k), str) else None  # noqa: E731
    rh, verdict = field("review_head"), field("verdict")
    ci = field("ci") if field("head") == head else None
    same = bool(rh) and head.lower().startswith(rh.lower())
    busy = bool(d) and alive(os.path.join(d, "session.pid"), num)
    fb = bool(node) and feedback_alive(os.path.join(state, "node", node, "session.pid"), node)
    unread = rec.get("unread") is True
    failed = bool(d) and os.path.lexists(os.path.join(d, "FAILED"))
    asks = bool(d) and os.path.lexists(os.path.join(d, "QUESTION.md"))
    if not failed and not busy and not fb and not unread and not asks and same and verdict == "approve" and ci == "passed" and mergeable != "CONFLICTING":
        fz, ap = rec.get("frozen"), field("approved")
        note = None if mergeable in ("MERGEABLE", "CONFLICTING") else "the forge has not said whether it merges cleanly"
        if fz == "unreadable" or isinstance(fz, int) and not isinstance(fz, bool):
            what = ("frozen test line changes approved" if ap and head.lower().startswith(ap.lower()) else
                    "changes frozen test lines: needs your approval")
            return True, what + ("; " + note if note else "")
        return True, note
    why = []
    if failed:
        why.append("its run failed")
    if busy or fb:
        why.append("a session is running on it")
    if unread:
        why.append("its comments could not be read")
    if asks:
        why.append("its answer waits for a session" if os.path.lexists(os.path.join(d, "ANSWER.md")) else "it has an open question")
    if mergeable == "CONFLICTING":
        why.append("it conflicts with its base")
    if not same:
        why.append("its head %s has no final review" % head[:7] if not verdict else
                   "its head %s is not the reviewed head %s" % (head[:7], rh[:7]) if rh else
                   "its head %s is unreviewed (the last review names no head)" % head[:7])
    if verdict and verdict != "approve":
        why.append("the last review's verdict is %s" % verdict)
    if ci != "passed":
        why.append({"pending": "CI pending", "failed": "CI failed"}.get(ci, "no CI result") + " on its head")
    if not why:
        why.append("the last review has no verdict" if not verdict else "it is not ready")
    return False, cut(text("; ".join(why)), 300)


def issue_number(s):
    """s as an issue number when it is ASCII digits, at most 18 of them (so int() cannot fail); else None."""
    return int(s) if re.fullmatch(r"[0-9]{1,18}", s) else None


def recorded_issue(d):
    """The home issue recorded in a node folder d (state/<name>/node/<ID>): the first token of its issue file as an issue
    number, else None (no folder, no readable file, no number). The question's url reads it the same way."""
    if not d:
        return None
    tok = (read(os.path.join(d, "issue"), 200) or "").split()
    return issue_number(tok[0]) if tok else None


def group_name(v):
    """A group's or subsystem's name as published: text(), then cut to 80. None when v is not a non-blank string, is
    blank once filtered, or cannot be written as UTF-8 (an unpaired surrogate)."""
    if not isinstance(v, str) or not v.strip():
        return None
    try:
        v.encode("utf-8")  # jdump would fail on the repository's whole file
    except UnicodeEncodeError:
        return None
    s = cut(text(v), 80)
    return s if s.strip() else None


def published_groups(g, ids):
    """The groups block of the graph mapping g as the repository file publishes it (W15, change 3): the systems in order,
    each with its subsystems in order, names through group_name, and nodes as text(ID) for the IDs in ids (the published
    nodes), each ID in its first subsystem only. Left out: an entry that is not a mapping or whose name group_name gives
    None; a system whose name, as given, repeats that of an earlier entry group_name accepted (published or not); a
    subsystem whose name group_name gives None or, as given, repeats that of an earlier subsystem of its system that
    group_name accepted (published or not); a system whose subsystems, or a subsystem whose nodes, is not a list; an ID
    that is not a string, not in ids or already placed. A left-out entry places no ID. [] without a list."""
    block = g.get("groups")
    out, placed, systems = [], set(), set()
    for sy in block if isinstance(block, list) else []:
        raw = sy.get("system") if isinstance(sy, dict) else None
        name = group_name(raw)
        if name is None or raw in systems:
            continue
        systems.add(raw)
        subs = sy.get("subsystems")
        if not isinstance(subs, list):
            continue
        pub, names = [], set()
        for sb in subs:
            braw = sb.get("name") if isinstance(sb, dict) else None
            sub_name = group_name(braw)
            if sub_name is None or braw in names:
                continue
            names.add(braw)
            nodes = sb.get("nodes")
            if not isinstance(nodes, list):
                continue
            keep = []
            for i in nodes:
                if isinstance(i, str) and i in ids and i not in placed:
                    placed.add(i)
                    keep.append(text(i))
            pub.append({"name": sub_name, "nodes": keep})
        out.append({"system": name, "subsystems": pub})
    return out


def repo_file(root, repo, running, hold, home):
    owner, name = repo.split("/")
    state = os.path.join(root, "state", name)
    clone = os.path.join(root, "repos", name)
    graph = graph_doc(read(os.path.join(state, "graph.yaml")) or "")
    nodes = graph_nodes(graph)
    merged_rows = [(r[0], r[1]) for r in rows(os.path.join(state, "merged-prs.tsv")) if len(r) >= 2 and r[0].isdigit()]
    open_rows = [r for r in rows(os.path.join(state, "open-prs.tsv")) if len(r) >= 5 and r[0].isdigit()]
    subjects = (read(os.path.join(state, "subjects.txt")) or "").splitlines()
    merged_prs = set((read(os.path.join(state, "merged-prs.txt")) or "").split())   # spec PRs merged: not waiting-pr (as api.py)
    merged_ids = {branch_id(b) for _, b in merged_rows} - {None}
    open_ids = {branch_id(r[1]) for r in open_rows} - {None}
    for n in nodes:
        if any(s.startswith("%s %s:" % (n["id"], n["name"])) for s in subjects):
            merged_ids.add(n["id"])
    ready = ready_ids(state, nodes, merged_ids, open_ids) if nodes else set()
    report = read(os.path.join(state, "report.json"))
    status_issue = None
    try:
        v = json.loads(report)["issue"]
        status_issue = v if isinstance(v, int) and not isinstance(v, bool) else None
    except Exception:  # noqa: BLE001
        pass

    try:
        merges = json.loads(report)["merge"]
        merges = merges if isinstance(merges, dict) else {}
    except Exception:  # noqa: BLE001
        merges = {}
    adopted = {n["id"] for n in nodes if n["status"] in ("imported", "pinned")}
    out_nodes = []
    for n in nodes:
        i = n["id"]
        d = os.path.join(state, "node", i) if SAFE.match(i) else None
        has = (lambda m: d is not None and os.path.lexists(os.path.join(d, m)))  # noqa: E731
        o = {"id": text(i), "name": text(n["name"]), "track": text(n["track"]), "deps": [text(x) for x in n["deps"]],
             "unlocks": [text(m["id"]) for m in nodes if i in m["deps"]], "summary": cut(text(n["summary"]), 300),
             "size": None, "has_spec": False, "criteria": [], "starts": 0, "state": "waiting", "pr": None,
             "issue": None, "started": None, "text": None, "url": None, "mergeable": None, "merge_ready": None,
             "merge_why": None, "waiting_for": []}
        sp = spec_of(clone, n) if SAFE.match(i) else None
        if sp is not None:
            o["has_spec"], (o["size"], o["criteria"], o["issue"]) = True, sp
        record = recorded_issue(d)
        if record is not None:   # the recorded home issue comes before the spec's Resolves number
            o["issue"] = record
        s = read(os.path.join(d, "starts"), 32) if d else None
        if s and s.strip().isdigit():
            o["starts"] = int(s.strip())
        if n["status"] in ("imported", "pinned"):   # done by declaration (the graph's status field)
            o["state"] = n["status"]
        elif i in merged_ids:
            o["state"] = "merged"
            nums = [int(p) for p, b in merged_rows if b.startswith("node/%s-" % i)]
            if nums:
                o["pr"] = max(nums)
            else:
                for sub in subjects:
                    m = re.match(r"^%s %s:.*\(#(\d+)\)\s*$" % (re.escape(i), re.escape(n["name"])), sub)
                    if m:
                        o["pr"] = int(m.group(1))
                        break
        elif d and alive(os.path.join(d, "session.pid"), i):
            o["state"] = "running"
            try:
                o["started"] = int(os.stat(os.path.join(d, "session.pid")).st_mtime)
            except OSError:
                pass
        elif has("FAILED"):
            o["state"], o["text"] = "failed", first_line(os.path.join(d, "FAILED"))
        elif has("QUESTION.md") and not has("ANSWER.md"):
            o["state"], o["text"] = "question", first_line(os.path.join(d, "QUESTION.md"))
            num = recorded_issue(d)
            if num is None:
                num = status_issue
            if num is not None:
                o["url"] = forge.web_url(repo, "issue", num)
        elif has("QUESTION.md"):
            o["state"] = "answered"
        elif has("WAITING-PR") and (read(os.path.join(d, "WAITING-PR"), 32) or "").strip() not in merged_prs:
            o["state"] = "waiting-pr"
            w = (read(os.path.join(d, "WAITING-PR"), 32) or "").strip()
            o["pr"] = int(w) if w.isdigit() else None
        elif any(r[1].startswith("node/%s-" % i) for r in open_rows):
            r = next(r for r in open_rows if r[1].startswith("node/%s-" % i))
            o["state"], o["pr"], o["mergeable"] = "pr-open", int(r[0]), cut(text(r[4]), 60)
            o["merge_ready"], o["merge_why"] = merge_state(state, r[0], r[2], r[4], merges.get(r[0]), i)
        elif i in ready:
            o["state"] = "held" if hold else "ready"
        else:
            o["waiting_for"] = [text(x) for x in n["deps"] if x not in merged_ids and x not in adopted]
        out_nodes.append(o)

    open_prs = [{"number": int(r[0]), "branch": cut(text(r[1]), 300), "mergeable": cut(text(r[4]), 60), "bot": r[3] == "true"}
                for r in open_rows]
    spec_prs = []
    main_doc = graph_doc(git_show(clone, "origin/main:docs/graph.yaml") or "")
    base = {n["id"]: n for n in graph_nodes(main_doc)} or {n["id"]: n for n in nodes}
    for r in open_rows:
        if not r[1].startswith("spec/"):
            continue
        raw = git_show(clone, "origin/%s:docs/graph.yaml" % r[1])
        if raw is None:
            spec_prs.append({"number": int(r[0]), "branch": cut(text(r[1]), 300), "added": [], "changed": [], "removed": []})
            continue
        new = graph_nodes(graph_doc(raw))
        ids = {n["id"] for n in new}
        added = [entry(n) for n in new if n["id"] not in base]
        changed = []
        for n in new:
            b = base.get(n["id"])
            if b is None:
                continue
            diff = {k: (n[k] if n[k] != b[k] else None) for k in ("name", "track", "deps", "summary")}
            if any(v is not None for v in diff.values()):
                e = entry(n)
                changed.append({"id": e["id"], **{k: (e[k] if diff[k] is not None else None) for k in diff}})
        spec_prs.append({"number": int(r[0]), "branch": cut(text(r[1]), 300), "added": added, "changed": changed,
                         "removed": [text(i) for i in base if i not in ids]})
    stop = os.path.exists(os.path.join(home, "STOP")) or os.path.exists(os.path.join(home, "STOP-" + name))
    groups = published_groups(graph, {n["id"] for n in nodes})
    return {"repo": repo, "name": name, "running": running, "stop": stop, "nodes": out_nodes,
            "open_prs": open_prs, "spec_prs": spec_prs, "groups": groups}


# ---- the throttle file

def thin(samples, n=60):
    if len(samples) <= n:
        return samples
    return [samples[round(k * (len(samples) - 1) / (n - 1))] for k in range(n)]


def throttle_file(root, line, now):
    usage = {}
    try:
        with open(os.path.join(root, "state", "usage.json"), encoding="utf-8") as f:
            usage = json.load(f)
        if not isinstance(usage, dict):
            usage = {}
    except (OSError, ValueError):
        pass
    num = lambda v: v if isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) else None  # noqa: E731
    integ = lambda v: int(v) if num(v) is not None else None  # noqa: E731
    wins = []
    w = usage.get("windows")
    for k in sorted(w) if isinstance(w, dict) else []:
        v = w[k]
        if isinstance(v, dict):
            reset = num(v.get("resetsAt"))
            expired = reset is not None and reset <= now
            st = None if expired else v.get("status")
            try:
                observed = integ(v.get("observed"))
            except OverflowError:
                observed = None
            wins.append({"name": text(str(k)), "utilization": None if expired else num(v.get("utilization")),
                         "resets_at": integ(reset), "status": cut(text(st), 60) if isinstance(st, str) else None,
                         "observed_at": observed})
    samples = []
    sm = usage.get("samples5h")
    five = w.get("five_hour") if isinstance(w, dict) else None
    reset = num(five.get("resetsAt")) if isinstance(five, dict) else None
    if reset is not None and reset > now and isinstance(sm, list):
        for s in sm:
            if isinstance(s, list) and len(s) >= 3 and num(s[0]) is not None and num(s[1]) is not None and \
                    s[2] == reset and s[0] < reset and s[0] <= now:
                samples.append({"t": int(s[0]), "u": s[1]})
    is_held, reason = False, None
    if line is not None:
        m = HOLD.match(line)
        if m:
            is_held, reason = True, line[m.end():].strip()
        else:
            reason = line[6:] if line.startswith("open: ") else line
        reason = cut(text(reason), 300)
    return {"windows": wins, "updated": integ(usage.get("updated")), "held": is_held, "reason": reason,
            "history": thin(samples)}


# ---- the pools file (W08)

def text_all(v):
    """Every string in a JSON value through text()."""
    if isinstance(v, str):
        return text(v)
    if isinstance(v, list):
        return [text_all(x) for x in v]
    if isinstance(v, dict):
        return {k: text_all(x) for k, x in v.items()}
    return v


def pool_history(usage, name, now):
    """A pool's five-hour samples from usage.json profiles.<name>.samples5h, filtered as throttle_file does for a
    profile's current five_hour window and thinned; [] when it has no current window."""
    num = lambda v: v if isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) else None  # noqa: E731
    profs = usage.get("profiles")
    prof = profs.get(name) if isinstance(profs, dict) else None
    if not isinstance(prof, dict):
        return []
    wins = prof.get("windows")
    five = wins.get("five_hour") if isinstance(wins, dict) else None
    reset = num(five.get("resetsAt")) if isinstance(five, dict) else None
    if reset is None or reset <= now or not isinstance(prof.get("samples5h"), list):
        return []
    samples = []
    for s in prof["samples5h"]:
        if isinstance(s, list) and len(s) >= 3 and num(s[0]) is not None and num(s[1]) is not None and \
                s[2] == reset and s[0] < reset and s[0] <= now:
            samples.append({"t": int(s[0]), "u": s[1]})
    return thin(samples)


def usage_json(root):
    try:
        with open(os.path.join(root, "state", "usage.json"), encoding="utf-8") as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def session_value(path):
    """A session folder's one-word file, stripped: "" when the path is no regular file (never opened, so a FIFO
    cannot block), None when it holds 4000 characters or more."""
    try:
        if not stat.S_ISREG(os.lstat(path).st_mode):
            return ""
    except OSError:
        return ""
    s = read(path, 4000) or ""
    return s.strip() if len(s) < 4000 else None


def recent_sessions(root, repos, harnesses):
    """At most ten unit sessions (pool, harness, kind, started), newest first, over every listed repository's
    state/<name>/{node,issue,pr,adopt}/* folders (role subfolders excluded), with no repository, unit or path.
    A session whose profile file is not a profile name of at most 64 characters is left out; a harness file that
    names no harness gives the pool's harness."""
    import capacity  # here: only needed once capacity.py pools has answered
    kinds = (("node", "node"), ("issue", "triage"), ("pr", "update"), ("adopt", "adopt"))
    found = []
    for repo in repos:
        name = repo.split("/")[1]
        for folder, kind in kinds:
            base = os.path.join(root, "state", name, folder)
            try:
                units = sorted(os.listdir(base))
            except OSError:
                continue
            for uid in units:
                d = os.path.join(base, uid)
                if not os.path.isdir(d):
                    continue
                started = None
                for n in ("profile", "starts", "session.pid", "session.jsonl"):
                    try:
                        started = int(os.stat(os.path.join(d, n)).st_mtime)
                        break
                    except OSError:
                        continue
                if started is None:
                    continue
                p = session_value(os.path.join(d, "profile"))
                if p is None or (p and (len(p) > 64 or not capacity.NAME.match(p))):
                    continue
                pool = p or "anthropic"
                h = session_value(os.path.join(d, "harness"))
                named = h if h in harness.BACKENDS else harnesses.get(pool)
                found.append(((-started, pool, named or "", kind, d),
                              {"pool": pool, "harness": named, "kind": kind, "started": started}))
    found.sort(key=lambda e: e[0])
    return [e[1] for e in found[:10]]


def pick(d, *keys):
    """d's named keys (null for one it lacks): a field is chosen by name, never dumped (W08-AC-6)."""
    return {k: d.get(k) for k in keys}


def pool_fields(p, usage, now):
    """One pool of pools.json: the pools command's fields by name at each level (site-pools-schema.json's keys), and
    the pool's five-hour history."""
    spend = p.get("spend")
    return dict(pick(p, "name", "harness", "state", "reason", "reopens", "running", "max_sessions"),
                windows=[pick(w, "name", "utilization", "resets_at", "status") for w in p.get("windows") or []],
                spend=None if spend is None else pick(spend, "settled_usd", "unknown_usd", "reserved_usd", "limit_usd"),
                history=pool_history(usage, p.get("name"), now))


def pools_file(root, repos, now):
    """The pools.json document (W08-AC-3, -4; its routes, W10, when the ledger has picks), or None when
    state/capacities.json is absent, the capacity.py pools call fails (one log line) or the record holds fewer than two
    pools."""
    if not os.path.exists(os.path.join(root, "state", "capacities.json")):
        return None
    cmd = [sys.executable, "-I", os.path.join(HERE, "capacity.py"), "--now", str(now), "pools"]
    env = dict(os.environ)
    env["NOODLEBOT_DATA"] = root
    # the weekly pace hold on as loop.sh's select has it: USAGE_7D_PACE unset or empty means 1 (W08-AC-1, -4)
    env["USAGE_7D_PACE"] = env.get("USAGE_7D_PACE") or "1"
    try:
        r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=20)
        if r.returncode != 0:
            log("pools.json: capacity.py pools failed (exit %d)" % r.returncode)
            return None
        data = json.loads(r.stdout)
        pools = data["pools"]
        if not isinstance(pools, list):
            raise ValueError("pools")
    except (OSError, ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as e:
        log("pools.json: capacity.py pools: %s: %s" % (type(e).__name__, text(str(e))))
        return None
    if len(pools) < 2:
        return None
    usage = usage_json(root)
    harnesses = {p.get("name"): p.get("harness") for p in pools if isinstance(p, dict)}
    out_pools = [pool_fields(p, usage, now) for p in pools]
    month = None   # the month's metered spend and budget, only when a pool is metered (W08 Contract)
    if data.get("month") is not None and any(p.get("spend") is not None for p in pools):
        month = pick(data["month"], "month", "spend_usd", "budget_usd")
    reopens = [p.get("reopens") for p in pools
               if p.get("state") in ("soft_hold", "hard_hold") and isinstance(p.get("reopens"), int)
               and not isinstance(p.get("reopens"), bool)]
    doc = {"pools": out_pools, "month": month, "recent": recent_sessions(root, repos, harnesses),
           "summary": {"open": [p.get("name") for p in pools if p.get("state") == "eligible"],
                       "reopens": min(reopens) if reopens else None}}
    routes = route_trail(root)
    if routes:   # W10: the key only when the ledger has picks, so without them pools.json is as W08 wrote it
        doc["routes"] = routes
    return text_all(doc)


# ---- the routes (W10)

ROUTES_TAIL = 1000   # the ledger's last lines read: the ten picks and the earlier picks of their units are among them
ROUTES_SHOWN = 10


def route_trail(root):
    """pools.json's routes (W10): the last ten picks of state/routes.jsonl, newest first, each with its time, role,
    rung, model, pool and moved_from, the pool the same unit's previous pick chose when that differs, else null.
    A "none" decision and a line that is no decision record are left out. The ledger is read at its end, and only when
    it is a regular file, so a FIFO, a directory or a link is never opened and the build cannot block. A missing or
    unreadable ledger, or one with no pick, gives []."""
    path = os.path.join(root, "state", "routes.jsonl")
    try:
        if not stat.S_ISREG(os.lstat(path).st_mode):
            return []
    except OSError:
        return []
    picks, last = [], {}   # the tail's picks, oldest first; each unit's pool at its latest pick
    for line in tail_lines(path, ROUTES_TAIL):
        try:
            rec = json.loads(line)
        except (ValueError, RecursionError):
            continue
        chosen = rec.get("pick") if isinstance(rec, dict) else None
        if not isinstance(chosen, dict):   # "none", or a line that is no decision
            continue
        unit, when, role, rung = rec.get("unit"), rec.get("time"), rec.get("role"), rec.get("rung")
        pool, model = chosen.get("pool"), chosen.get("model")
        if not (isinstance(when, str) and isinstance(role, str) and isinstance(rung, int) and not isinstance(rung, bool)
                and isinstance(pool, str) and pool and isinstance(model, str) and model
                and (unit is None or isinstance(unit, str))):
            continue
        earlier = last.get(unit) if unit is not None else None
        if unit is not None:
            last[unit] = pool
        picks.append({"time": when, "role": role, "rung": rung, "model": model, "pool": pool,
                      "moved_from": earlier if earlier != pool else None})
    return picks[-ROUTES_SHOWN:][::-1]


# ---- the activity file

def tail_lines(path, n):
    """The last n lines of a file, reading from its end."""
    try:
        with open(path, "rb") as f:
            size = f.seek(0, 2)
            block, data = 65536, b""
            while True:
                start = max(0, size - len(data) - block)
                f.seek(start)
                data = f.read(size - start)
                if start == 0 or data.count(b"\n") > n:
                    break
                block *= 2
    except OSError:
        return []
    lines = data.decode("utf-8", "replace").splitlines()
    return lines[-n:]


def event(repo, line):
    t, _, rest = line.partition(" ")
    return {"time": cut(text(t), 40), "repo": repo, "text": cut(text(LOOP_PREFIX.sub("", rest)), 300)}


def triage(root, repo):
    owner, name = repo.split("/")
    base = os.path.join(root, "state", name, "issue")
    try:
        nums = sorted(int(d) for d in os.listdir(base) if d.isdigit() and os.path.isdir(os.path.join(base, d)))
    except OSError:
        return []
    out = []
    for n in nums:
        d = os.path.join(base, str(n))
        has = lambda m: os.path.lexists(os.path.join(d, m))  # noqa: E731
        state, txt = "idle", None
        if alive(os.path.join(d, "session.pid"), str(n)):
            state = "running"
        elif has("FAILED"):
            state, txt = "failed", first_line(os.path.join(d, "FAILED"))
        elif has("QUESTION.md") and not has("ANSWER.md"):
            state, txt = "question", first_line(os.path.join(d, "QUESTION.md"))
        elif has("QUESTION.md"):
            state = "answered"
        w = (read(os.path.join(d, "WAITING-PR"), 32) or "").strip()
        out.append({"repo": repo, "number": n, "url": forge.web_url(repo, "issue", n),
                    "state": state, "text": txt, "spec_pr": int(w) if w.isdigit() else None})
    return out


def activity_file(root, repos):
    events, deploys, tri, version = [], [], [], None
    for idx, repo in enumerate(repos):
        try:
            version = activity_repo(root, repo, idx, events, deploys, tri, version)
        except Exception as e:  # noqa: BLE001 - one repository's bad files give defaults
            log("%s: activity: %s: %s" % (repo, type(e).__name__, e))
    return finish_activity(root, events, deploys, tri, version)


def activity_repo(root, repo, idx, events, deploys, tri, version):
    name = repo.split("/")[1]
    state = os.path.join(root, "state", name)
    log_path = os.path.join(state, "status.log")
    for ln, line in enumerate(tail_lines(log_path, 100)):
        if line.strip():
            events.append(((line.partition(" ")[0], -idx, ln), event(repo, line)))
    mine = collections.deque(maxlen=10)
    try:  # the deploy events: the whole log, line by line
        with open(log_path, encoding="utf-8", errors="replace") as f:
            for ln, line in enumerate(f):
                line = line.rstrip("\n")
                if DEPLOY.match(LOOP_PREFIX.sub("", line.partition(" ")[2])):
                    mine.append(((line.partition(" ")[0], -idx, ln), event(repo, line)))
    except OSError:
        pass
    deploys += mine
    tri += triage(root, repo)
    if version is None:
        version = first_line(os.path.join(state, "version"))
    return version


def finish_activity(root, events, deploys, tri, version):
    events.sort(key=lambda e: e[0], reverse=True)
    dep = sorted(deploys, key=lambda e: e[0], reverse=True)[:10]
    prev = (read(os.path.join(root, "deploy", "previous"), 4000) or "").split("\n")[0].strip()
    rej = [l.strip()[:12] for l in (read(os.path.join(root, "deploy", "rejected")) or "").splitlines() if l.strip()]
    return {"events": [e for _, e in events[:100]], "triage": tri,
            "deploy": {"version": version, "previous": text(prev[:12]) if prev else None,
                       "rejected": [text(r) for r in rej], "events": [e for _, e in dep]}}


# ---- the stats file (W07)

STATS_DAYS = 90  # the local days of stats.json, today included


def stats_row(repo, day, role, model, f):
    """One repository's counters of one role and model on one local day, from C04's Figures f (attempt_stats.py).
    Only counts and the model name go in; the model name is the one string a ledger gives, filtered and cut."""
    import attempt_stats
    if role == "implementer":
        attempts = {str(n): {"total": f.total[n], "green": f.green[n]} for n in attempt_stats.ATTEMPTS}
        fail = {"total": f.attempts, **{r: f.fail[r] for r in attempt_stats.FAIL_REASONS}}
        slices = {"count": f.slices, "passed": f.passed, "reached_4": f.reached4, "stopped": f.stopped}
        cost = {"known": f.known, "unknown": f.passed - f.known, "usd": f.cost}
        reviews = {"count": 0, "request_changes": 0}
    else:
        attempts = {str(n): {"total": 0, "green": 0} for n in attempt_stats.ATTEMPTS}
        fail = {"total": 0, **{r: 0 for r in attempt_stats.FAIL_REASONS}}
        slices = {"count": 0, "passed": 0, "reached_4": 0, "stopped": 0}
        cost = {"known": 0, "unknown": 0, "usd": 0}
        reviews = {"count": f.reviews, "request_changes": f.request_changes}
    return {"repo": repo, "day": day.isoformat(), "role": role, "model": cut(text(model), 60), "attempts": attempts,
            "fail": fail, "slices": slices, "cost": cost, "reviews": reviews}


def stats_file(root, repos, published, now):
    """stats.json: the counters of each public repository's role-run ledger per local day of the last STATS_DAYS days,
    per role and model. The formulas are attempt_stats' (count_repo), run for one day at a time over the parsed ledger,
    so the days add up to its figures over any range. None when no public ledger has a line. The ledgers are read as
    attempt_stats.stats() reads them (links, ownership, unreadable files)."""
    import attempt_stats   # here, not at the top: without it only stats.json is missing, and publish still runs
    snapshots, owners, unreadable = attempt_stats.open_ledgers(
        {r: attempt_stats.ledger_path(root, r) for r in repos}, set(published))
    today = datetime.datetime.fromtimestamp(now).date()
    days = [today - datetime.timedelta(days=k) for k in range(STATS_DAYS - 1, -1, -1)]
    lined, rows = False, []
    for key, (items, skipped) in snapshots.items():
        owned, _ = attempt_stats.group_owned(items, owners[key])
        for repo in sorted((set(published) & owners[key]) - unreadable):
            lined = lined or bool(items or skipped)
            if not owned.get(repo):
                continue
            for day in days:
                groups = {}
                attempt_stats.count_repo(groups, repo, owned[repo], day, day)
                for (r, role, model), f in groups.items():
                    if r == repo and model != attempt_stats.ALL and role in ("implementer", "reviewer") \
                            and (f.attempts or f.slices or f.reviews):
                        rows.append(stats_row(repo, day, role, model, f))
    if not lined:
        return None
    rows.sort(key=lambda r: (r["repo"], r["day"], r["role"], r["model"]))
    return jdump({"rows": rows})


# ---- the command

def read_repos(path):
    try:
        with open(path, encoding="utf-8") as f:
            raw = f.read().splitlines()
    except OSError as e:
        fatal("cannot read the repository list: %s" % e)
    repos = []
    for line in raw:
        line = re.sub(r"\s+", "", line.split("#")[0])
        if re.fullmatch(r"[\w.-]+/[\w.-]+", line) and line not in repos:
            repos.append(line)
    return repos


def write_out(out, files):
    try:
        os.makedirs(out, exist_ok=True)
        for name, data in files.items():
            with open(os.path.join(out, name + ".tmp"), "wb") as f:
                f.write(data)
        for name in files:
            os.replace(os.path.join(out, name + ".tmp"), os.path.join(out, name))
        for e in os.listdir(out):
            p = os.path.join(out, e)
            if e not in files and (os.path.isfile(p) or os.path.islink(p)):
                os.unlink(p)
    except OSError as e:
        fatal("cannot write %s: %s" % (out, e))


def build(a):
    root = os.path.abspath(a.data_root)
    home = os.environ.get("HOME", "")
    for p in {root, os.path.realpath(root), home, os.path.realpath(home) if home else ""}:
        if len(p) > 1 and p not in LOCAL:
            LOCAL.append(p)
    LOCAL.sort(key=len, reverse=True)
    published, repos = [], read_repos(a.repos)
    for repo in repos:
        v = read(os.path.join(root, "state", repo.split("/")[1], "visibility"), 64)
        if v is not None and v.strip() == "public":
            published.append(repo)
    throttle = a.throttle
    files = {}
    for repo in published:
        try:
            lock = os.path.join(root, "state", repo.split("/")[1], "loop.lock")
            data = repo_file(root, repo, held(lock), bool(throttle and HOLD.match(throttle)), home)
            files["repo.%s.%s.json" % tuple(repo.split("/"))] = jdump(data)
        except Exception as e:  # noqa: BLE001 - one repository's bad files do not stop the others
            log("%s: %s: %s" % (repo, type(e).__name__, e))
    try:
        files["throttle.json"] = jdump(throttle_file(root, throttle, a.now if a.now is not None else time.time()))
    except Exception as e:  # noqa: BLE001
        log("throttle.json: %s: %s" % (type(e).__name__, e))
        files["throttle.json"] = jdump({"windows": [], "updated": None, "held": False, "reason": None, "history": []})
    files["activity.json"] = jdump(activity_file(root, published))
    try:
        counters = stats_file(root, repos, published, a.now if a.now is not None else time.time())
        if counters is not None:
            files["stats.json"] = counters
    except Exception as e:  # noqa: BLE001 - a bad ledger gives no stats.json; the other files are built as before
        log("stats.json: %s: %s" % (type(e).__name__, e))
    try:
        pools = pools_file(root, repos, a.now if a.now is not None else time.time())
        if pools is not None:
            files["pools.json"] = jdump(pools)
    except Exception as e:  # noqa: BLE001 - a bad capacity record gives no pools.json; the other files are built as before
        log("pools.json: %s: %s" % (type(e).__name__, e))
    write_out(a.out, files)
    return files


# ---- publish

def forge_patch(a, gist, body_path):
    """One publish of the gist through the forge; None on success, else the one line to log (never the response body)."""
    try:
        spec = os.environ.get("NOODLEBOT_FORGE_REPO") or read_repos(a.repos)[0]
        forge.open(spec).site_publish(target=gist, input=body_path)
    except forge.ForgeError as e:
        if e.status == 404:
            return "publish failed (404): gist %s not found or not writable with this token" % gist
        if e.status:
            return "publish failed (HTTP %s)" % e.status
        m = re.search(r"\(exit (\d+)\)", str(e))
        return "publish failed (no answer: %s)" % ("exit " + m.group(1) if m else str(e).rsplit(": ", 1)[-1][:60])
    except (IndexError, ValueError) as e:  # no repository to name the forge by, or an unknown forge
        return "publish failed (no answer: %s)" % type(e).__name__
    return None


def publish(a):
    root = os.path.abspath(a.data_root)
    site = os.path.join(root, "site")
    build_now = a.now if a.now is not None else time.time()
    now = int(build_now)
    try:
        os.makedirs(site, exist_ok=True)
        lk = open(os.path.join(site, "lock"), "a")
        fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0
    except OSError as e:
        log("cannot lock %s: %s" % (site, e))
        return 1
    a.out = os.path.join(site, "out")
    a.now = build_now
    try:
        LOGFILE[0] = open(os.path.join(site, "build.log"), "w", encoding="utf-8")
    except OSError:
        LOGFILE[0] = open(os.devnull, "w")
    try:
        files = build(a)
    except RuntimeError as e:
        err = "publish failed (build: %s)" % e
        files = None
    finally:
        LOGFILE[0].close()
        LOGFILE[0] = None
    if files is None:
        log(err)
        return 1
    hashes = {n: hashlib.sha256(d).hexdigest() for n, d in files.items()}
    prev = None
    try:
        with open(os.path.join(site, "published.json"), encoding="utf-8") as f:
            prev = json.load(f)
        old, seen, updated = prev["files"], int(prev["seen"]), int(prev["updated"])
        if not isinstance(old, dict):
            raise ValueError("files")
    except (OSError, ValueError, KeyError, TypeError):
        prev, old, seen, updated = None, {}, None, None
    send = {n: {"content": files[n].decode("utf-8")} for n in files if old.get(n) != hashes[n]}
    send.update({n: None for n in old if n not in files})
    if send:
        if seen is not None and now - seen < a.min_interval:
            return 0
        updated = now
    elif seen is None or a.keepalive <= 0 or now - seen < a.keepalive:
        return 0
    with open(os.path.join(HERE, "site-schema.json"), encoding="utf-8") as f:
        version = json.load(f)["version"]
    manifest = {"version": version, "updated": updated, "seen": now, "files": hashes}
    mdata = jdump(manifest)
    send["manifest.json"] = {"content": mdata.decode("utf-8")}
    body = os.path.join(site, "request.json")
    try:
        with open(body, "w", encoding="utf-8") as f:
            json.dump({"files": send}, f, ensure_ascii=False)
        err = forge_patch(a, a.gist, body)
    except OSError as e:
        err = "publish failed (no answer: cannot write the request)"
    finally:
        try:
            os.unlink(body)
        except OSError:
            pass
    if err:
        log(err)
        return 1
    try:
        tmp = os.path.join(site, "published.json.tmp")
        with open(tmp, "wb") as f:
            f.write(mdata)
        os.replace(tmp, os.path.join(site, "published.json"))
    except OSError as e:
        log("cannot write published.json: %s" % e)
        return 1
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--data-root", required=True)
    b.add_argument("--repos", required=True)
    b.add_argument("--out", required=True)
    b.add_argument("--throttle")
    b.add_argument("--now", type=int)
    p = sub.add_parser("publish")
    p.add_argument("--data-root", required=True)
    p.add_argument("--repos", required=True)
    p.add_argument("--gist", required=True)
    p.add_argument("--throttle")
    p.add_argument("--now", type=int)
    p.add_argument("--min-interval", type=int, default=60)
    p.add_argument("--keepalive", type=int, default=900)
    a = ap.parse_args()
    if a.cmd == "publish":
        if not re.fullmatch(r"[A-Za-z0-9]+", a.gist):
            log("bad gist ID")
            return 1
        return publish(a)
    build(a)
    return 0


if __name__ == "__main__":
    sys.exit(main())
