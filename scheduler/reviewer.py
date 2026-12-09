#!/usr/bin/env python3
"""The reviewer (S16): which open PRs a review session may start on, and the refusal to prepare one that is not ready.

  reviewer.py candidates --repo R --state S [--settle SECONDS] [--bot-login LOGIN]
  reviewer.py prepare N --repo R --state S [--settle SECONDS] [--bot-login LOGIN]
  reviewer.py draft JOB FILE

R is a forge repo spec (forge.py); S is the loop's state folder of that repository (state/<name>). All forge access is
through forge.py under the reviewer profile (NOODLEBOT_FORGE_PROFILE=reviewer is set here, for reads too).

candidates prints one line per open PR whose head the reviewer has not reviewed, ascending by number:
"<number> TAB <head sha> TAB <state>". The state is `eligible` or the first thing the PR waits for: `outside author`
(a fork, a stranger, another bot), `bot login unknown` (a bot PR while --bot-login is missing or empty), `draft PR`,
`CI running`, `settling` (the head was first seen less than --settle seconds ago, default 600), `session live` (a live
session.pid in the PR's unit folder). A head is reviewed when S/review/N/<sha>/record.json exists or the forge lists a
review by the reviewer's login on that commit. The only file written is S/review/N/seen ("<sha> <epoch>").

prepare N refuses (exit 1, one line on stderr) a PR whose state is not `eligible`, before anything is fetched or run.
For an eligible PR the job folder is not made yet: exit 3.

draft JOB FILE validates the review JSON FILE against JOB/context/{diff.patch,prior.json,ci.json,checks.md}. Valid: it
writes JOB/review.json (a byte copy of FILE) and exits 0. Otherwise it exits 1, writes nothing and prints one line per
problem on stdout, each naming the finding, thread id, job, check or line to correct.
"""
import argparse
import glob
import json
import os
import re
import sys
import time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
os.environ["NOODLEBOT_FORGE_PROFILE"] = "reviewer"
import forge   # the one interface to the code forge (G04)


def log(msg):
    print("reviewer.py: " + msg, file=sys.stderr)


def read_text(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except (OSError, ValueError):
        return None


def write_atomic(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp%d" % os.getpid()
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, path)


def alive(pidfile):
    text = read_text(pidfile)
    try:
        pid = int((text or "").split()[0])
        if pid <= 0:
            return False
        os.kill(pid, 0)
    except PermissionError:
        return True
    except (IndexError, ValueError, OSError):
        return False
    return True


def unit_dirs(state, pr):
    head = pr.get("head") or ""
    n = pr["number"]
    dirs = [os.path.join(state, "pr", str(n))]
    m = re.match(r"node/([^/]+?)-", head)
    if m:
        dirs.append(os.path.join(state, "node", m.group(1)))
    m = re.match(r"spec/triage-(\d+)-", head)
    if m:
        dirs.append(os.path.join(state, "issue", m.group(1)))
    if head.startswith("spec/adopt"):
        dirs += sorted(glob.glob(os.path.join(state, "adopt", "*")))
    return dirs


def reviewed(fg, state, pr, login):
    n, sha = pr["number"], pr["head_sha"]
    if os.path.exists(os.path.join(state, "review", str(n), sha, "record.json")):
        return True
    return any(((r.get("author") or {}).get("login") == login and r.get("commit") == sha) for r in fg.pr_reviews(number=n))


def author_state(pr, bot_login):
    a = pr.get("author") or {}
    if pr.get("fork"):
        return "outside author"
    if a.get("is_bot"):
        if not bot_login:
            return "bot login unknown"
        return None if a.get("login") == bot_login else "outside author"
    return None if a.get("is_owner") else "outside author"


def settled(state, pr, settle):
    path = os.path.join(state, "review", str(pr["number"]), "seen")
    parts = (read_text(path) or "").split()
    now = int(time.time())
    if len(parts) == 2 and parts[0] == pr["head_sha"] and parts[1].isdigit():
        return now - int(parts[1]) >= settle
    write_atomic(path, "%s %d\n" % (pr["head_sha"], now))
    return settle <= 0


def pr_state(fg, state, pr, settle, bot_login):
    s = author_state(pr, bot_login)
    if s:
        return s
    if pr.get("draft"):
        return "draft PR"
    if any(r.get("status") != "completed" for r in fg.ci_runs(sha=pr["head_sha"])):
        return "CI running"
    if not settled(state, pr, settle):
        return "settling"
    if any(alive(os.path.join(d, "session.pid")) for d in unit_dirs(state, pr)):
        return "session live"
    return "eligible"


def candidates(a):
    """[(number, head sha, state)] of the open PRs not reviewed at their head, ascending."""
    fg = forge.open(a.repo)
    login = forge._reviewer_login()
    out = []
    for pr in sorted(fg.pr_list(state="open"), key=lambda p: p["number"]):
        if reviewed(fg, a.state, pr, login):
            continue
        out.append((pr["number"], pr["head_sha"], pr_state(fg, a.state, pr, a.settle, a.bot_login)))
    return out


def cmd_candidates(a):
    for n, sha, s in candidates(a):
        print("%d\t%s\t%s" % (n, sha, s))
    return 0


def cmd_prepare(a):
    found = {n: s for n, _, s in candidates(a)}
    state = found.get(a.number)
    if state is None:
        log("PR %d is not an open PR awaiting review" % a.number)
        return 1
    if state != "eligible":
        log("PR %d is not eligible: %s" % (a.number, state))
        return 1
    log("prepare is not implemented yet")
    return 3


# --- draft: the review JSON against the job folder

SEVERITIES = ("blocker", "major", "minor", "nit")
REQUIRED = ("verdict", "summary", "findings", "threads", "frozen_lines_changed", "owner_decision", "ci")


def diff_lines(text):
    """{path: set of new-side line numbers inside a hunk (added or context lines)} of a unified diff."""
    out = {}
    path = None
    left_old = left_new = 0
    new_no = 0
    for ln in (text or "").split("\n"):
        if left_old > 0 or left_new > 0:
            c = ln[:1]
            if c == "\\":
                continue
            if path is not None and c in (" ", "+", ""):
                if c != "":
                    out[path].add(new_no)
                new_no += 1
                left_new -= 1
                if c != "+":
                    left_old -= 1
                continue
            if c == "-":
                left_old -= 1
                continue
            left_old = left_new = 0
        if ln.startswith("diff --git "):
            path = None
        elif ln.startswith("+++ "):
            name = ln[4:].split("\t")[0]
            path = name[2:] if name.startswith("b/") else None
            if path is not None:
                out.setdefault(path, set())
        else:
            m = re.match(r"@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", ln)
            if m and path is not None:
                left_old = int(m.group(1) if m.group(1) is not None else 1)
                left_new = int(m.group(3) if m.group(3) is not None else 1)
                new_no = int(m.group(2))
    return out


def failed_checks(text):
    """Names of the sections of checks.md whose `exit:` line is not 0 (sections without one are informational)."""
    out = []
    name = None
    for ln in (text or "").split("\n"):
        if ln.startswith("### "):
            name = ln[4:].strip()
        elif name is not None and ln.startswith("exit:"):
            if ln[5:].strip() != "0":
                out.append(name)
            name = None
    return out


def load_json(path, default=None):
    text = read_text(path)
    if text is None:
        return default
    try:
        return json.loads(text)
    except ValueError:
        return default


def scalar(v):
    return isinstance(v, str) or is_int(v)


def is_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def validate(rev, diff, prior, ci, checks):
    """The list of problems of review JSON `rev` (empty when valid)."""
    if not isinstance(rev, dict):
        return ["review: the JSON is not an object"]
    probs = ["review: key %s is missing" % k for k in REQUIRED if k not in rev]
    verdict = rev.get("verdict")
    if "verdict" in rev and verdict not in ("approve", "request_changes"):
        probs.append("verdict: %r is neither approve nor request_changes" % (verdict,))
    for k, t in (("summary", str), ("findings", list), ("threads", list), ("owner_decision", list), ("ci", list)):
        if k in rev and not isinstance(rev[k], t):
            probs.append("%s: must be a %s" % (k, "string" if t is str else "list"))
    if isinstance(rev.get("owner_decision"), list) and not all(isinstance(x, str) and x.strip() for x in rev["owner_decision"]):
        probs.append("owner_decision: every entry must be non-empty text")
    fl = rev.get("frozen_lines_changed")
    if "frozen_lines_changed" in rev and not ((is_int(fl) and fl >= 0) or fl == "unreadable"):
        probs.append("frozen_lines_changed: must be a count or \"unreadable\"")
    findings = [f for f in rev.get("findings", []) if isinstance(f, dict)] if isinstance(rev.get("findings"), list) else []
    if isinstance(rev.get("findings"), list) and len(findings) != len(rev["findings"]):
        probs.append("findings: every finding must be an object")
    texts = [("summary", rev.get("summary"))]
    heavy = False
    for i, f in enumerate(findings, 1):
        tag = "finding %d" % i
        sev = f.get("severity")
        if sev not in SEVERITIES:
            probs.append("%s: severity %r is not one of %s" % (tag, sev, "|".join(SEVERITIES)))
        elif "job" in f and not scalar(f.get("job")):
            probs.append("%s: job must be a number or text" % tag)
        if sev in ("blocker", "major"):
            heavy = True
        if not isinstance(f.get("body"), str) or not f.get("body"):
            probs.append("%s: body is missing" % tag)
        texts.append((tag + " body", f.get("body")))
        if "path" in f:
            path, line = f.get("path"), f.get("line")
            if not isinstance(path, str) or not is_int(line):
                probs.append("%s: path and line must be a string and an integer" % tag)
            elif f.get("outside_diff") is not True and line not in diff.get(path, ()):
                probs.append("%s: %r line %d is not on a diff line (mark it outside_diff)" % (tag, path, line))
    for what, t in texts:
        if isinstance(t, str) and any(x.lstrip().startswith("Frozen lines approved") for x in t.splitlines()):
            probs.append("%s: a line begins \"Frozen lines approved\", which only the owner's approval writes" % what)
    status = {}
    count = {}
    prior_ids = {t.get("id") for t in prior if isinstance(t, dict) and isinstance(t.get("id"), str)}
    for t in rev.get("threads", []) if isinstance(rev.get("threads"), list) else []:
        if isinstance(t, dict) and isinstance(t.get("id"), str):
            count[t["id"]] = count.get(t["id"], 0) + 1
            if t["id"] not in prior_ids:
                probs.append("thread %r: not a thread of prior.json" % t["id"])
            elif t.get("status") in ("addressed", "outstanding"):
                status[t["id"]] = t["status"]
            else:
                probs.append("thread %r: status must be addressed or outstanding" % t["id"])
        else:
            probs.append("threads: an entry has no id")
    for tid, k in count.items():
        if k > 1:
            probs.append("thread %r: listed more than once in threads (repeated; each thread id takes one status)" % tid)
    for t in prior:
        tid = t.get("id") if isinstance(t, dict) else None
        if isinstance(tid, str) and tid not in status and not any(
                isinstance(x, dict) and x.get("id") == tid for x in rev.get("threads", []) if isinstance(rev.get("threads"), list)):
            probs.append("thread %r: no status (addressed or outstanding)" % tid)
    failing = {}
    failing_entries = ci.get("failing") if isinstance(ci, dict) else None
    if not isinstance(failing_entries, list):
        probs.append("ci.json: failing is missing or not a list (the failing CI jobs cannot be read)")
        failing_entries = []
    for x in failing_entries:
        if isinstance(x, dict) and scalar(x.get("job")):
            failing[x.get("job")] = x
        else:
            probs.append("ci.json: a failing entry has no job id of number or text")
    named = {f.get("job") for f in findings if f.get("severity") in ("blocker", "major") and "job" in f and scalar(f.get("job"))}
    for j in sorted(named, key=str):
        if j not in failing:
            probs.append("job %r: a finding names a job that is not failing" % (j,))
    for i, e in enumerate(rev.get("ci", []) if isinstance(rev.get("ci"), list) else [], 1):
        if not isinstance(e, dict):
            probs.append("ci entry %d: not an object" % i)
            continue
        who = "ci entry %d (check %r, run %r, job %r)" % (i, e.get("check"), e.get("run"), e.get("job"))
        for k in ("check", "run", "job"):
            if e.get(k) is None or (isinstance(e.get(k), str) and not e.get(k)):
                probs.append("%s: %s is missing" % (who, k))
        if not isinstance(e.get("reason"), str) or not e["reason"].strip():
            probs.append("%s: reason is missing" % who)
        j = e.get("job")
        if j is None or j == "":
            continue
        if not scalar(j):
            probs.append("%s: job must be a number or text" % who)
            continue
        named.add(j)
        if j not in failing:
            probs.append("%s: job %r is not a failing job of ci.json" % (who, j))
        elif e.get("run") not in (None, "") and e.get("run") != failing[j].get("run"):
            probs.append("%s: job %r ran in run %r, not %r" % (who, j, failing[j].get("run"), e.get("run")))
        elif e.get("check") not in (None, "") and e.get("check") != failing[j].get("check"):
            probs.append("%s: job %r has check %r in ci.json, not %r" % (who, j, failing[j].get("check"), e.get("check")))
    for j, x in sorted(failing.items(), key=lambda kv: str(kv[0])):
        if j not in named:
            probs.append("job %r: failing CI job (check %r, run %r) is named neither in ci nor by a blocker or major finding"
                         % (j, x.get("check"), x.get("run")))
    if not any(f.get("severity") == "blocker" for f in findings):
        for c in failed_checks(checks):
            probs.append("check %r: failed (exit not 0) and no blocker finding" % c)
    outstanding = [k for k, v in status.items() if v == "outstanding"]
    if verdict in ("approve", "request_changes"):
        want = "request_changes" if heavy or outstanding else "approve"
        if verdict != want:
            probs.append("verdict: %s does not follow the findings (blocker/major findings or outstanding threads: %s)"
                         % (verdict, "yes" if want == "request_changes" else "none"))
    return probs


def cmd_draft(a):
    rev_bytes = None
    try:
        with open(a.file, "rb") as f:
            rev_bytes = f.read()
        rev = json.loads(rev_bytes.decode("utf-8"))
    except (OSError, ValueError, RecursionError) as e:
        print("review: %s does not parse as JSON: %s" % (a.file, e))
        return 1
    ctx = os.path.join(a.job, "context")
    probs = []
    got = {}
    for name in ("ci.json", "prior.json", "checks.md", "diff.patch"):
        text = read_text(os.path.join(ctx, name))
        if text is None:
            probs.append("%s: missing or unreadable in the job's context folder" % name)
        elif name.endswith(".json"):
            try:
                text = json.loads(text)
            except (ValueError, RecursionError):
                probs.append("%s: does not parse as JSON" % name)
                continue
            if name == "prior.json" and not isinstance(text, list):
                probs.append("prior.json: must be a list")
                continue
            if name == "ci.json" and not isinstance(text, dict):
                probs.append("ci.json: must be an object")
                continue
        got[name] = text
    if probs:
        for p in probs:
            print(p)
        return 1
    probs = validate(rev, diff_lines(got["diff.patch"]), got["prior.json"], got["ci.json"], got["checks.md"])
    probs = [" ".join(p.splitlines()) for p in probs]
    if probs:
        for p in probs:
            print(p)
        return 1
    dest = os.path.join(a.job, "review.json")
    tmp = dest + ".tmp%d" % os.getpid()
    with open(tmp, "wb") as f:
        f.write(rev_bytes)
    os.replace(tmp, dest)
    return 0


def main(argv):
    ap = argparse.ArgumentParser(prog="reviewer.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name, fn in (("candidates", cmd_candidates), ("prepare", cmd_prepare)):
        p = sub.add_parser(name)
        if name == "prepare":
            p.add_argument("number", type=int)
        p.add_argument("--repo", required=True)
        p.add_argument("--state", required=True)
        p.add_argument("--settle", type=int, default=600)
        p.add_argument("--bot-login", default="")
        p.set_defaults(fn=fn)
    p = sub.add_parser("draft")
    p.add_argument("job")
    p.add_argument("file")
    p.set_defaults(fn=cmd_draft)
    a = ap.parse_args(argv)
    try:
        return a.fn(a)
    except (forge.ForgeError, forge.UnknownForge, OSError) as e:
        log(str(e))
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
