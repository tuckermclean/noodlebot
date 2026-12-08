#!/usr/bin/env python3
"""The work scope (S20): the SCHED_SCOPE_ISSUES allowlist, a unit's home issue and its decision.

  scope.py parse [--value VALUE]
      prints "unset" when --value is absent (only unset means no scope), "scope <n> <n> ..." for the valid
      positive issue numbers in VALUE (comma- or space-separated, each with an optional '#', in the order given),
      or "hold" when it names no valid number. A setting present but empty or whitespace-only, and one with no
      valid number, hold every start; a malformed token is ignored when a valid number remains. Each of those
      says so in one line on stderr, naming SCHED_SCOPE_ISSUES.

  scope.py home --kind KIND [flags] --clone DIR --state DIR
      prints the unit's U01 home issue number, or nothing when it has none. KIND and its flags:
        triage   --issue N                  the issue
        node     --node ID                  the first **Resolves:** issue on origin/main, else the recorded Build
                                            issue in state/node/ID/issue, else none
        spec-pr  --branch BR [--node ID] [--pr N]
                                            a spec PR (below)
        node-pr  --node ID                  the node's home
        feedback --branch BR [--node ID] [--pr N]
                                            a node feedback PR (--node) -> the node's home; else a spec PR
        adopt                               state/adopt/scaffold/issue
        review   --pr N --branch BR         a node/<ID>-* PR -> the node's, a spec/* PR as a spec PR, else none
      A spec PR's home: the spec/triage-<N>-* issue; else for spec/adopt or spec/adopt-* the adoption's issue; else
      the home of --node, or of the node whose state/node/<ID>/WAITING-PR holds the PR number --pr; else none.

  scope.py decide --value VALUE --kind KIND [same flags]
      prints "in" when the unit's home issue is one of VALUE's numbers, "out" otherwise. A node whose home is its
      Build issue (no **Resolves:** line) and a unit with no home are always out; VALUE with no valid number
      ("hold") is out for every unit.

home and decide exit non-zero, printing nothing on stdout, when git itself fails; a node with no spec or no
**Resolves:** line on origin/main is a normal answer.

The scope is read per loop and applies to that repository's issues. The mapping is U01's, as the loop's
`unit_home`/`nhome_of` and report.py's `spec_info`/`home_issue` resolve it: a node's first **Resolves:** issue on
origin/main, else its recorded Build issue (out of scope), and a spec PR's home as above. issues.py, pickup.py and report.py import this module; it is stdlib only and writes no bytecode.
"""
import argparse, os, re, subprocess, sys

sys.dont_write_bytecode = True

SETTING = "SCHED_SCOPE_ISSUES"
KINDS = ("triage", "node", "spec-pr", "node-pr", "feedback", "adopt", "review")


def parse_value(value):
    """(issue numbers or None, warning or None) of the raw setting: None means unset, [] means hold every start."""
    if value is None:
        return None, None
    tokens = [t for t in re.split(r"[,\s]+", value) if t]
    issues, bad = [], []
    for t in tokens:
        m = re.fullmatch(r"#?([0-9]+)", t)
        if m and int(m.group(1)) > 0:
            issues.append(int(m.group(1)))
        else:
            bad.append(t)
    if not issues:
        if not tokens:
            return [], "%s is set but empty: every start is held" % SETTING
        return [], "%s has no valid issue number: every start is held" % SETTING
    if bad:
        return issues, "%s ignores malformed token(s): %s" % (SETTING, " ".join(bad))
    return issues, None


def git(clone, *args):
    """stdout of a git command in the clone; raises when git fails: an unreadable origin/main is an error, not no home."""
    p = subprocess.run(["git", "-C", clone] + list(args), stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL, encoding="utf-8", errors="replace")
    if p.returncode != 0:
        raise RuntimeError("git %s failed (exit %d) in %s" % (args[0], p.returncode, clone))
    return p.stdout


def recorded(state, *parts):
    """The first number in state/<parts>, or None."""
    try:
        with open(os.path.join(state, *parts), errors="replace") as f:
            line = f.readline()
    except OSError:
        return None
    m = re.search(r"[0-9]+", line)
    return int(m.group(0)) if m else None


def node_home(node, clone, state):
    """(home or None, build): the node's first **Resolves:** issue on origin/main, else its recorded Build issue."""
    if not node:
        return None, False
    names = sorted(l for l in git(clone, "ls-tree", "--name-only", "origin/main", "nodes/").splitlines()
                   if re.match(r"^nodes/%s-.*\.md$" % re.escape(node), l))
    if names:
        for line in git(clone, "show", "origin/main:" + names[0]).splitlines():
            if line.startswith("**Resolves:**"):
                m = re.search(r"#([0-9]+)", line)
                if m:
                    return int(m.group(1)), False
                break
    n = recorded(state, "node", node, "issue")
    return n, n is not None


def spec_home(branch):
    """The spec/triage-<N>-* branch's issue N, or None."""
    m = re.match(r"spec/triage-([0-9]+)-", branch or "")
    return int(m.group(1)) if m else None


def waiting_node(state, pr):
    """The node (the first by ID) whose state/node/<ID>/WAITING-PR holds the PR number alone, or None."""
    if pr is None:
        return None
    root = os.path.join(state, "node")
    try:
        nodes = sorted(os.listdir(root))
    except FileNotFoundError:
        return None
    for node in nodes:
        try:
            with open(os.path.join(root, node, "WAITING-PR"), errors="replace") as f:
                if f.read().strip() == str(pr):
                    return node
        except (FileNotFoundError, NotADirectoryError):
            pass
    return None


def spec_pr_home(a):
    """(home or None, build) of a spec PR: its branch's issue, else the adoption's, else its node's."""
    n = spec_home(a.branch)
    if n is not None:
        return n, False
    if a.branch == "spec/adopt" or (a.branch or "").startswith("spec/adopt-"):
        return recorded(a.state, "adopt", "scaffold", "issue"), False
    return node_home(a.node or waiting_node(a.state, a.pr), a.clone, a.state)


def resolve(a):
    """(home issue or None, build): the unit's U01 home; build says it is a node's recorded Build issue (always out)."""
    k = a.kind
    if k == "triage":
        return a.issue, False
    if k == "adopt":
        return recorded(a.state, "adopt", "scaffold", "issue"), False
    if k in ("node", "node-pr"):
        return node_home(a.node, a.clone, a.state)
    if k == "spec-pr":
        return spec_pr_home(a)
    if k == "feedback":
        return node_home(a.node, a.clone, a.state) if a.node else spec_pr_home(a)
    if k == "review":
        m = re.match(r"node/([A-Z][0-9][0-9])-", a.branch or "")
        if m:
            return node_home(m.group(1), a.clone, a.state)
        return spec_pr_home(a) if (a.branch or "").startswith("spec/") else (None, False)
    return None, False


def listed(issues, home, build):
    """Whether a unit with this home is in scope: a unit with no home and a node's Build issue never are."""
    return bool(issues) and home is not None and not build and home in issues


def decide(issues, kind, clone, state, issue=None, node="", branch="", pr=None):
    """`decide` for a caller that imports this module: True when the unit is in scope; raises when git fails."""
    if not issues:
        return False
    a = argparse.Namespace(kind=kind, clone=clone, state=state, issue=issue, node=node, branch=branch, pr=pr)
    return listed(issues, *resolve(a))


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    sp = sub.add_parser("parse")
    sp.add_argument("--value", default=None)
    for name in ("home", "decide"):
        q = sub.add_parser(name)
        q.add_argument("--kind", required=True, choices=KINDS)
        q.add_argument("--issue", type=int)
        q.add_argument("--node", default="")
        q.add_argument("--branch", default="")
        q.add_argument("--pr", type=int)
        q.add_argument("--clone", required=True)
        q.add_argument("--state", required=True)
        if name == "decide":
            q.add_argument("--value", required=True)
    a = p.parse_args()
    if a.cmd == "parse":
        issues, warning = parse_value(a.value)
        if issues is None:
            print("unset")
        elif not issues:
            print("hold")
        else:
            print("scope " + " ".join(str(n) for n in issues))
        if warning:
            print("scope.py: %s" % warning, file=sys.stderr)
        return 0
    home, build = resolve(a)
    if a.cmd == "home":
        if home is not None:
            print(home)
        return 0
    print("in" if listed(parse_value(a.value)[0], home, build) else "out")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        print("scope.py: %s" % e, file=sys.stderr)
        sys.exit(1)
