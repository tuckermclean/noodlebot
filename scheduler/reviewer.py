#!/usr/bin/env python3
"""The reviewer (S16): which open PRs a review session may start on, and the refusal to prepare one that is not ready.

  reviewer.py candidates --repo R --state S [--settle SECONDS] [--bot-login LOGIN]
  reviewer.py prepare N --repo R --state S [--settle SECONDS] [--bot-login LOGIN]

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
"""
import argparse
import glob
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
    a = ap.parse_args(argv)
    try:
        return a.fn(a)
    except (forge.ForgeError, forge.UnknownForge, OSError) as e:
        log(str(e))
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
