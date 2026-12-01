#!/usr/bin/env python3
"""Which issues' work is priority: open issues the owner labelled `noodlebot-priority`.

  priority.py sync --repo OWNER/NAME --state DIR --owner LOGIN   write DIR/priority.json, creating the label when missing
  priority.py is --state DIR <issue>                              exit 0 when the issue is priority, 1 when not

`sync` lists the open issues labelled `noodlebot-priority`, keeps those whose label the owner added (the latest
`labeled` event for it, by the owner, with no `unlabeled` after it) and writes
{"version": 1, "issues": [{"number", "marked_at", "by": "label"}, ...]}, oldest mark first; entries the API
marked ("by": "api") are kept. A forge failure keeps the last file, is reported on stderr and exits non-zero.
The forge is reached through forge.py; stdlib only.
"""
import argparse, json, os, sys, tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import forge   # the one interface to the code forge (G04)

LABEL = "noodlebot-priority"
DESC = "The owner's mark: this issue's work starts while the throttle holds"


def marked(f, n):
    """(login, created_at) of the label's latest `labeled` event, or None when it was removed since."""
    cur = None
    for e in f.issue_events(number=n):
        if (e.get("label") or "").lower() != LABEL:
            continue
        if e["event"] == "labeled":
            cur = (e["actor"], e["created_at"])
        elif e["event"] == "unlabeled":
            cur = None
    return cur


def load(state):
    try:
        d = json.load(open(os.path.join(state, "priority.json")))
        return [x for x in d["issues"] if isinstance(x, dict) and "number" in x]
    except (OSError, ValueError, KeyError, TypeError):
        return []


def sync(a):
    f = forge.open(a.repo)
    if LABEL not in {(l["name"] or "").lower() for l in f.label_list()}:
        f.label_ensure(name=LABEL, color="d93f0b", description=DESC)   # an "already exists" answer is success
    out = []
    for i in f.issue_list(label=LABEL, state="open"):
        if i.get("is_pr"):
            continue
        m = marked(f, i["number"])
        if m and m[0] == a.owner:
            out.append({"number": i["number"], "marked_at": m[1], "by": "label"})
    out.sort(key=lambda x: (x["marked_at"] or "", x["number"]))
    have = {x["number"] for x in out}
    out += [x for x in load(a.state) if x.get("by") == "api" and x["number"] not in have]
    os.makedirs(a.state, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".priority.json.", dir=a.state)
    try:
        with os.fdopen(fd, "w") as fh:
            json.dump({"version": 1, "issues": out}, fh)
        os.chmod(tmp, 0o644)
        os.replace(tmp, os.path.join(a.state, "priority.json"))
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def main():
    p = argparse.ArgumentParser()
    p.add_argument("cmd", choices=["sync", "is"])
    p.add_argument("issue", nargs="?", type=int)
    p.add_argument("--repo")
    p.add_argument("--state", required=True)
    p.add_argument("--owner", default="")
    a = p.parse_args()
    if a.cmd == "is":
        if a.issue is None:
            p.error("is needs an issue number")
        return 0 if any(x["number"] == a.issue for x in load(a.state)) else 1
    if not a.repo:
        p.error("sync needs --repo")
    a.owner = a.owner or a.repo.split("/")[0]
    sync(a)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        print("priority.py: %s" % e, file=sys.stderr)
        sys.exit(1)
