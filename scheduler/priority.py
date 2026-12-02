#!/usr/bin/env python3
"""Which issues' work is priority: open issues the owner labelled `noodlebot-priority`.

  priority.py sync --repo OWNER/NAME --state DIR --owner LOGIN [--no-label]
                                       write DIR/priority.json, creating the label when missing (--no-label: no label call,
                                       for a loop that ensured it earlier in its run)
  priority.py is --state DIR <issue>   exit 0 when the issue is priority, 1 when not

`sync` lists the open issues labelled `noodlebot-priority`, keeps those whose label the owner added (the latest
`labeled` event for it, by the owner, with no `unlabeled` after it) and writes
{"version": 1, "issues": [{"number", "marked_at", "by": "label"}, ...]}, oldest mark first.
The API's records (DIR/priority-requests/<issue>, one line `mark <UTC time>` or `unmark <UTC time>`) join the list as
"by": "api" marks, an issue marked both ways once, at its earlier mark; an API-marked issue is dropped once it closes, and an
unmark made after a label's mark ends that mark too. A forge failure keeps the last file, is reported on stderr and exits non-zero.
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


def requests(state):
    """{issue: (word, time)} of the API's request records under DIR/priority-requests; unreadable ones are ignored."""
    d = os.path.join(state, "priority-requests")
    out = {}
    try:
        names = os.listdir(d)
    except OSError:
        return out
    for n in names:
        if not n.isdigit():
            continue
        try:
            w = open(os.path.join(d, n)).read().split()
        except OSError:
            continue
        if len(w) == 2 and w[0] in ("mark", "unmark"):
            out[int(n)] = (w[0], w[1])
    return out


def sync(a):
    f = forge.open(a.repo)
    if not a.no_label and LABEL not in {(l["name"] or "").lower() for l in f.label_list()}:
        f.label_ensure(name=LABEL, color="d93f0b", description=DESC)   # an "already exists" answer is success
    out = []
    for i in f.issue_list(label=LABEL, state="open"):
        if i.get("is_pr"):
            continue
        m = marked(f, i["number"])
        if m and m[0] == a.owner:
            out.append({"number": i["number"], "marked_at": m[1], "by": "label"})
    open_nums = None   # the open issues, listed once and only when an API mark needs its issue's state
    for n, (word, t) in requests(a.state).items():
        mine = [x for x in out if x["number"] == n]
        if word == "unmark":
            if mine and t > mine[0]["marked_at"]:   # the owner ended it over the API after the label's mark
                out.remove(mine[0])
            continue
        if mine:
            if t < mine[0]["marked_at"]:
                mine[0].update(marked_at=t, by="api")
            continue
        if open_nums is None:
            open_nums = {i["number"] for i in f.issue_list(state="open") if not i.get("is_pr")}
        if n in open_nums:
            out.append({"number": n, "marked_at": t, "by": "api"})
    out.sort(key=lambda x: (x["marked_at"] or "", x["number"]))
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
    p.add_argument("--no-label", action="store_true")
    a = p.parse_intermixed_args()  # an optional positional before options: 3.12.3 plain parse_args rejects it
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
