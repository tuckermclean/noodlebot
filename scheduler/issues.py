#!/usr/bin/env python3
"""Issues the owner hands to the bot: open issues labelled `noodlebot`, triaged with /noodlebot:triage.

  issues.py next --repo OWNER/NAME --state DIR [--owner LOGIN] [--no-priority] [--scope VALUE]
                                                                 print the first issue to triage, or nothing
  issues.py done --repo OWNER/NAME --number N                    swap `noodlebot` for `noodlebot-triaged`

`next` skips an issue unless the repository owner added the label (checked in the issue's events,
so a collaborator, a template or a workflow cannot hand work to the bot), and skips one whose
$NOODLEBOT_DATA/state/<repo>/issue/<N>/ holds FAILED or an unanswered QUESTION.md. Of the issues left, it prints the first one
<state>/priority.json lists (T05: the owner's priority marks, oldest first), else the oldest; a missing or unreadable
priority.json means no priority, and so does --no-priority (the loop's start queue off: SCHED_RAMP=0).
--scope VALUE (S20) is the raw SCHED_SCOPE_ISSUES: the loop passes it only when the variable is set, so an absent
option is today's path. A present option is fail-closed (scope.py's parse rules: empty, whitespace-only or no valid
number holds every candidate) and skips an issue outside the allowlist, which stays open, labelled and queued for a
later scope.
`next` also writes every non-PR issue it read to <state>/issues.json (number, title, whether the owner labelled it; a held issue is written with "labelled": null, gh is not asked about it). The forge is reached through forge.py (the token script named by $NOODLEBOT_FORGE_TOKEN_SCRIPT, or a GH_TOKEN in the environment); stdlib only.
"""
import argparse, json, os, sys, tempfile, time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import forge   # the one interface to the code forge (G04)

LABEL, DONE = "noodlebot", "noodlebot-triaged"


def labelled_by(f, n):
    """Login of whoever last added LABEL to issue n, or None."""
    who = None
    for e in f.issue_events(number=n):
        if e["event"] == "labeled" and e["label"] == LABEL:
            who = e["actor"]
    return who


def held(state, n):
    d = os.path.join(state, "issue", str(n))
    ex = lambda f: os.path.exists(os.path.join(d, f))
    return ex("FAILED") or (ex("QUESTION.md") and not ex("ANSWER.md"))


def priority(state):
    """The issue numbers <state>/priority.json lists, in its order (oldest mark first); [] when it is missing or unreadable."""
    try:
        with open(os.path.join(state, "priority.json")) as f:
            d = json.load(f)
        return [x["number"] for x in d["issues"] if isinstance(x, dict) and isinstance(x.get("number"), int)]
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return []


def write_cache(state, seen):
    """$state/issues.json, the open issues read, for the API: a temporary file renamed. A failure is logged and goes no further."""
    tmp = None
    try:
        fd, tmp = tempfile.mkstemp(prefix=".issues.json.", dir=state)
        with os.fdopen(fd, "w") as f:
            json.dump({"updated": int(time.time()), "issues": seen}, f)
        os.chmod(tmp, 0o644)
        os.replace(tmp, os.path.join(state, "issues.json"))
    except OSError as e:
        print("issues.py: could not write issues.json: %s" % e, file=sys.stderr)
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass


def main():
    p = argparse.ArgumentParser()
    p.add_argument("cmd", choices=["next", "done"])
    p.add_argument("--repo", required=True)
    p.add_argument("--state", default="")
    p.add_argument("--owner", default="")
    p.add_argument("--number", type=int)
    p.add_argument("--no-priority", action="store_true")   # priority.json is not read
    p.add_argument("--scope")   # the raw SCHED_SCOPE_ISSUES; absent when the loop would not pass it (only unset)
    a = p.parse_args()
    owner = a.owner or a.repo.split("/")[0]
    if a.cmd == "next":
        allow = None
        if a.scope is not None:
            try:
                import scope   # only when --scope is passed: an unset setting never needs it, so a copy without scope.py still runs
            except ImportError as e:
                raise RuntimeError("--scope needs scope.py next to issues.py (%s)" % e)
            allow = scope.parse_value(a.scope)[0]
        f = forge.open(a.repo)
        issues = f.issue_list(label=LABEL, state="open", oldest_first=True)
        # allow: None = the option is absent (today's path, no scope consulted); [] = hold every candidate
        first, seen, ok = None, [], set()   # ok: the issues waiting for a triage, in scope
        for i in issues:
            if i["is_pr"]:
                continue
            if held(a.state, i["number"]):
                seen.append({"number": i["number"], "title": i["title"], "labelled": None})   # not asked: it is not a candidate
                continue
            try:
                lab = labelled_by(f, i["number"]) == owner
            except forge.ForgeError as e:
                if first is None:
                    raise
                print("issues.py: %s" % e, file=sys.stderr)   # after the issue to print: only the cache loses this entry
                continue
            seen.append({"number": i["number"], "title": i["title"], "labelled": lab})
            if lab and (allow is None or i["number"] in allow):
                ok.add(i["number"])
                if first is None:
                    first = i["number"]
        if a.state:
            write_cache(a.state, seen)
            if not a.no_priority:
                first = next((n for n in priority(a.state) if n in ok), first)   # the oldest-marked priority issue goes first
        if first is not None:
            print(first)
    else:
        f = forge.open(a.repo)
        try:
            f.label_ensure(name=DONE, color="c5def5", description="Triaged by the noodlebot (see its comment)")
        except forge.ForgeError as e:
            if e.status != 422:  # an existing label (422) is no failure
                raise
        f.label_add(number=a.number, name=DONE)
        try:
            f.label_remove(number=a.number, name=LABEL)
        except forge.ForgeError as e:
            if e.status != 404 and "404" not in str(e) and "Label does not exist" not in str(e):
                raise


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print("issues.py: %s" % e, file=sys.stderr)
        sys.exit(1)
