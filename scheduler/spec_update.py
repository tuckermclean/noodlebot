#!/usr/bin/env python3
"""Whether a bot spec PR that needs an update gets one, for the loop's hold before next_update runs it (G17).

  spec_update.py --repo OWNER/NAME --state DIR --owner LOGIN [--reviewer LOGIN] [--feedback] check N HEAD

HEAD is the PR's head commit. Prints one line on stdout and exits 0:
  update               approved at its head with nothing outstanding: may be updated
  hold feedback        DIR/pr/N/FEEDBACK.md is pending, or --feedback (new feedback this tick)
  hold question        DIR/pr/N/QUESTION.md exists, answered (ANSWER.md) or not
  hold not approved    no APPROVED review at HEAD by the owner (LOGIN, not a bot) or by the reviewer (--reviewer, exactly
                       that login and a bot), or a CHANGES_REQUESTED review at HEAD by either submitted after the newest
                       such approval
The files and --feedback are checked first, without a forge call. The reviews are read through forge.py (every page of
pr_reviews); they are ordered by submitted_at, then by id. A failed read, or any error while reading or deciding, prints
nothing on stdout, logs one line on stderr and exits 1. A usage error exits 2.
"""
import argparse
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import forge   # the one interface to the code forge (G04)


def log(msg):
    print("spec_update.py: " + msg, file=sys.stderr)


def approved(reviews, owner, reviewer, head):
    """True when the newest APPROVED review at HEAD by the owner or the reviewer has no CHANGES_REQUESTED review at HEAD
    by either submitted after it. `reviews` are forge.py's review dicts (author, state, commit, submitted_at, id)."""
    def counts(r):
        login, bot = r["author"]["login"], r["author"]["is_bot"]
        return (login == owner and not bot) or (bool(reviewer) and login == reviewer and bot)

    def order(r):
        return (r["submitted_at"] or "", r["id"])

    at_head = [r for r in reviews if r["commit"] == head and counts(r)]
    approvals = [r for r in at_head if r["state"] == "APPROVED"]
    if not approvals:
        return False
    last = max(approvals, key=order)
    return not any(r["state"] == "CHANGES_REQUESTED" and order(r) > order(last) for r in at_head)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True)
    ap.add_argument("--state", required=True)
    ap.add_argument("--owner", required=True)
    ap.add_argument("--reviewer", default="")
    ap.add_argument("--feedback", action="store_true")
    ap.add_argument("cmd", nargs="*")
    a = ap.parse_args()
    if len(a.cmd) != 3 or a.cmd[0] != "check" or not a.cmd[1].isdigit() or not a.cmd[2]:
        ap.error("usage: check N HEAD")
    n, head = int(a.cmd[1]), a.cmd[2]
    unit = os.path.join(a.state, "pr", str(n))
    if a.feedback or os.path.exists(os.path.join(unit, "FEEDBACK.md")):
        print("hold feedback")
        return 0
    if os.path.exists(os.path.join(unit, "QUESTION.md")):
        print("hold question")
        return 0
    try:
        ok = approved(forge.open(a.repo).pr_reviews(n), a.owner, a.reviewer, head)
    except Exception as e:   # a failed read decides nothing: nothing on stdout
        log("PR %d: cannot read its reviews: %s" % (n, " ".join(str(e).split()) or type(e).__name__))
        return 1
    print("update" if ok else "hold not approved")
    return 0


if __name__ == "__main__":
    sys.exit(main())
