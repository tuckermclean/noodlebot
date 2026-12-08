#!/usr/bin/env python3
"""Find the owner's new feedback on the bot's open PRs, for the loop to hand to a session (G03).

  feedback.py --repo OWNER/NAME --state DIR --owner LOGIN --prs FILE [--limit N] [--reviewer LOGIN [--rounds-max M]]        print the PRs with new feedback
  feedback.py --repo OWNER/NAME --state DIR --owner LOGIN --prs FILE [--limit N] [--reviewer LOGIN [--rounds-max M]] mark N  advance PR N's record
  feedback.py --repo OWNER/NAME --state DIR --owner LOGIN --prs FILE add N ITEMFILE      hand over an item from outside the PR (S09)

FILE is the loop's open-prs.tsv ("<number> <branch> <headOid> <is_bot> <mergeable>"); DIR is state/<name>; all
forge access is through forge.py (every page of each list; its token script, or a GH_TOKEN in the environment).
For each open bot PR on node/<ID>-... or spec/* it reads the conversation comments, the line comments and the
reviews. Feedback is an item by the owner (login, association OWNER, not a bot): a conversation comment, a line
comment, a CHANGES_REQUESTED review, a COMMENTED review with a body; not an approval, an empty review, a comment
that is only a thumbs-up (👍, :+1:, +1), a conversation comment whose first line is
"Frozen lines approved at <7-40 hex>" (U05), anyone else's item or an owner comment recorded as an answer (its URL in
ANSWER.md or answered/*-ANSWER.md of the PR's unit: node/<ID>/ or pr/<N>/).
--reviewer LOGIN (G13) adds the reviewer App's items to the owner's: a review by LOGIN (exactly, a bot) in state CHANGES_REQUESTED whose commit is the PR's head
(column 3 of FILE), and the line comments posted with it (their `review` is its id, by LOGIN, not replies); nothing else of LOGIN's and no other bot's item.
A --rounds-max M (M >= 0; a negative M is a usage error) counts the reviewer-only sets handed over (with --reviewer, at `mark N`) in DIR/feedback/N.rounds (one line, the count) and caps at M. A set with an owner item sets
the count to 0 and removes DIR/feedback/N.held. At M (M = 0 holds every reviewer-only set from the first round) a set with no owner item leaves the reviewer's items out (no record advance) and N.held gets "head <sha>" and "rounds
<count>"; a set with an owner item lists the reviewer's items beside it. Only a missing --rounds-max means no cap; the loop passes SCHED_REVIEW_ROUNDS (default 3).
The record DIR/feedback/N holds the newest conversation, line and review ID handed to a session. A PR with
feedback newer than it prints "<N> <branch>" on stdout and gets DIR/feedback/N.md (the FEEDBACK.md: PR, branch and
per item kind, id, url, author, time, body, and for a line comment file, line, thread); `mark N` advances the record
to the items of that file. The first run (no feedback/ folder) records every open bot PR's newest IDs and prints
nothing; a PR seen later starts from an empty record. The record and file of a PR no longer open are removed, except when --limit N is given and FILE has N or more lines:
the list may then be cut short by its own limit, so no record or file of a PR missing from it is removed (G06).
`add N ITEMFILE`: ITEMFILE is a JSON object {"id", "url", "author", "time", "body"}; PR N must be an open bot PR of FILE on
node/<ID>-... or spec/*. The item is appended to the unit's FEEDBACK.md (created with its header when new; an item whose URL
the file holds is not added twice) and the unit's starts are set to 0, as the loop's own hand-over does; the record
DIR/feedback/ is not touched. Exit 0 and no output when done, 1 (a line on stderr, nothing written) otherwise. Exit 3 (busy:
a line on stderr, nothing written) while a session of the unit runs (node/<ID>/session.pid, or pr/N/session.pid): the session
owns FEEDBACK.md, and the caller tries again later.
A failing gh call is logged to stderr, prints nothing for that PR, leaves its record alone and makes the exit code 1.
"""
import argparse
import concurrent.futures
import glob
import json
import os
import re
import shutil
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import forge   # the one interface to the code forge (G04)

KINDS = ("conversation", "line", "review")
THUMBS = {"\U0001F44D", ":+1:", "+1"}


def log(msg):
    print("feedback.py: " + msg, file=sys.stderr)


def write_atomic(path, text):
    tmp = path + ".tmp%d" % os.getpid()
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, path)


def read_record(state, n):
    rec = {k: 0 for k in KINDS}
    try:
        with open(os.path.join(state, "feedback", str(n)), encoding="utf-8") as f:
            for line in f:
                k, _, v = line.partition(" ")
                if k in rec and v.strip().isdigit():
                    rec[k] = int(v)
    except OSError:
        pass
    return rec


def record_text(rec):
    return "".join("%s %d\n" % (k, rec[k]) for k in KINDS)


def write_record(state, n, rec):
    write_atomic(os.path.join(state, "feedback", str(n)), record_text(rec))


def unit_dir(state, n, branch):
    if branch.startswith("spec/"):
        return os.path.join(state, "pr", str(n))
    m = re.match(r"node/([A-Z][0-9][0-9])-", branch)
    return os.path.join(state, "node", m.group(1)) if m else None


def answer_urls(udir):
    """The URLs of the comments recorded as answers in the unit's ANSWER.md files: only the line report.py writes
    ("The owner's answer, posted by <login> on GitHub at <time>: <URL>", or "answer: <URL>"), never a URL in the
    answer's own text."""
    return {m.group(1) for m in re.finditer(
        r"^(?:The owner's answer, posted by .* at [^\n]*?|answer): ([A-Za-z][A-Za-z0-9+.-]*://\S+)[ \t]*$", answer_text(udir), re.M)}


def answer_text(udir):
    text = ""
    for p in [os.path.join(udir, "ANSWER.md")] + glob.glob(os.path.join(udir, "answered", "*-ANSWER.md")):
        try:
            with open(p, encoding="utf-8", errors="replace") as f:
                text += f.read() + "\n"
        except OSError:
            pass
    return text


def is_owner(item, owner):
    u = item["author"]
    return u["login"] == owner and u["is_owner"] and not u["is_bot"]


def only_thumbs(body):
    return (body or "").strip().replace("️", "") in THUMBS


APPROVAL = re.compile(r"Frozen lines approved at [0-9a-fA-F]{7,40}")


def approval(body):
    """True for a comment whose first line is the frozen-lines approval (U05): not feedback."""
    lines = (body or "").strip().splitlines()
    return bool(lines) and APPROVAL.fullmatch(lines[0].strip()) is not None


def fetch_pr(pool, f, n):
    """Start the three reads of PR n on the pool: the futures of its conversation comments, line comments, reviews."""
    return [pool.submit(read, number=n) for read in (f.pr_comments, f.pr_line_comments, f.pr_reviews)]


def read_pr(futures):
    """(items, newest ids) from the futures of fetch_pr (a failed read raises here): items are all candidate
    feedback dicts, newest the max id of each kind."""
    conv, line, rev = [f.result() for f in futures]
    newest = {
        "conversation": max([c["id"] for c in conv] or [0]),
        "line": max([c["id"] for c in line] or [0]),
        "review": max([c["id"] for c in rev] or [0]),
    }
    byid = {c["id"]: c for c in line}
    items = []
    for c in conv:
        items.append({"kind": "conversation", "raw": c, "time": c["created_at"] or ""})
    for c in line:
        root, seen = c, set()
        while root["in_reply_to"] in byid and root["id"] not in seen:
            seen.add(root["id"])
            root = byid[root["in_reply_to"]]
        items.append({"kind": "line", "raw": c, "time": c["created_at"] or "", "file": c["path"] or "",
                      "line": c["line"] or "", "thread": root["id"]})
    for r in rev:
        if r["state"] == "CHANGES_REQUESTED" or (r["state"] == "COMMENTED" and r["body"].strip()):
            items.append({"kind": "review", "raw": r, "time": r["submitted_at"] or ""})
    return items, newest


def new_items(items, rec, owner, answers):
    out = []
    for it in items:
        c = it["raw"]
        if c["id"] <= rec[it["kind"]] or not is_owner(c, owner) or only_thumbs(c["body"]):
            continue
        if it["kind"] == "conversation" and approval(c["body"]):
            continue
        if it["kind"] != "review" and c["url"] and c["url"] in answers:
            continue
        out.append(it)
    return out


def reviewer_items(items, rec, reviewer, head):
    """The reviewer's items (G13): its CHANGES_REQUESTED reviews at `head` newer than the record, with the line comments
    posted with them (not replies); each is marked "by_reviewer"."""
    def mine(c):
        return c["author"]["login"] == reviewer and c["author"]["is_bot"]
    ids = {it["raw"]["id"] for it in items if it["kind"] == "review" and it["raw"]["state"] == "CHANGES_REQUESTED"
           and mine(it["raw"]) and it["raw"]["commit"] == head and it["raw"]["id"] > rec["review"]}
    out = []
    for it in items:
        c = it["raw"]
        if ((it["kind"] == "review" and c["id"] in ids) or
                (it["kind"] == "line" and c.get("review") in ids and mine(c) and c["in_reply_to"] is None)):
            out.append(dict(it, by_reviewer=True))
    return out


def read_count(path):
    try:
        with open(path, encoding="utf-8") as f:
            return int(f.readline().strip())
    except (OSError, ValueError):
        return 0


def feedback_md(n, branch, items):
    out = ["# Feedback", "", "PR: %d" % n, "Branch: %s" % branch, ""]
    for it in items:
        c = it["raw"]
        out += ["kind: " + it["kind"], "id: %d" % c["id"], "url: " + (c["url"] or ""),
                "author: " + (c["author"]["login"] or ""), "time: " + it["time"]]
        if it["kind"] == "line":
            out += ["file: %s" % it["file"], "line: %s" % it["line"], "thread: %d" % it["thread"]]
        # continuation lines are indented, so no line of a body looks like an item's field
        out += ["body: " + "\n  ".join(c["body"].strip().splitlines()), ""]
    return "\n".join(out)


def mark(state, n, rounds_max=None):
    """Advance the record to DIR/feedback/N.next, the IDs written together with N.md (not parsed from its bodies).
    The rounds count comes first, then the record: a failure leaves a duplicate, never a loss."""
    rec = read_record(state, n)
    kind = ""
    try:
        with open(os.path.join(state, "feedback", "%d.next" % n), encoding="utf-8") as f:
            for line in f:
                k, _, v = line.partition(" ")
                if k in rec and v.strip().isdigit():
                    rec[k] = max(rec[k], int(v))
                elif k == "set":
                    kind = v.strip()
    except OSError:
        return
    if rounds_max is not None and kind in ("reviewer", "owner"):
        rpath = os.path.join(state, "feedback", "%d.rounds" % n)
        if kind == "reviewer":
            write_atomic(rpath, "%d\n" % (read_count(rpath) + 1))
        else:
            write_atomic(rpath, "0\n")
            try:
                os.remove(os.path.join(state, "feedback", "%d.held" % n))
            except OSError:
                pass
    write_record(state, n, rec)


def add(state, prs_file, n, item_file):
    """Hand the item in item_file over to PR n's unit (S09); returns the exit code."""
    try:
        with open(item_file, encoding="utf-8") as f:
            it = json.load(f)
        item = {"kind": "conversation", "time": str(it.get("time") or ""),
                "raw": {"id": int(it["id"]), "url": str(it.get("url") or ""),
                        "author": {"login": str(it.get("author") or "")}, "body": str(it.get("body") or "")}}
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
        log("cannot read the item %s: %s" % (item_file, e))
        return 1
    branch = None
    try:
        with open(prs_file, encoding="utf-8") as f:
            for line in f:
                p = line.split()
                if len(p) >= 4 and p[0] == str(n) and p[3] == "true":
                    branch = p[1]
    except OSError as e:
        log("cannot read %s: %s" % (prs_file, e))
        return 1
    udir = unit_dir(state, n, branch) if branch else None
    if udir is None:
        log("PR %s is not an open bot PR on node/<ID>-... or spec/..." % n)
        return 1
    if os.path.exists(os.path.join(udir, "session.pid")) or os.path.exists(os.path.join(state, "pr", str(n), "session.pid")):
        log("busy: a session of the unit of PR %s runs; nothing written" % n)
        return 3
    path = os.path.join(udir, "FEEDBACK.md")
    text = feedback_md(n, branch, [item])
    try:
        with open(path, encoding="utf-8") as f:
            old = f.read()
    except OSError:
        old = None
    if old is None:
        new = text
    elif item["raw"]["url"] and ("\nurl: " + item["raw"]["url"] + "\n") in "\n" + old:
        return 0   # already handed over
    else:
        new = old.rstrip("\n") + "\n\n" + text.split("\n\n", 2)[2]
    os.makedirs(udir, exist_ok=True)
    write_atomic(path, new)
    write_atomic(os.path.join(udir, "starts"), "0\n")
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True)
    ap.add_argument("--state", required=True)
    ap.add_argument("--owner", required=True)
    ap.add_argument("--prs", required=True)
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--reviewer", default="")
    ap.add_argument("--rounds-max", type=int, default=None)
    ap.add_argument("cmd", nargs="*")
    a = ap.parse_args()
    if a.rounds_max is not None and a.rounds_max < 0:
        ap.error("--rounds-max M must not be negative")
    fdir = os.path.join(a.state, "feedback")
    if a.cmd and a.cmd[0] == "add":
        if len(a.cmd) != 3 or not a.cmd[1].isdigit():
            ap.error("usage: add N ITEMFILE")
        return add(a.state, a.prs, int(a.cmd[1]), a.cmd[2])
    if a.cmd:
        if len(a.cmd) != 2 or a.cmd[0] != "mark" or not a.cmd[1].isdigit():
            ap.error("usage: [mark N]")
        mark(a.state, int(a.cmd[1]), a.rounds_max if a.reviewer else None)
        return 0
    prs = []
    nlines = 0
    try:
        with open(a.prs, encoding="utf-8") as f:
            for line in f:
                nlines += 1
                p = line.split()
                if len(p) >= 4 and p[0].isdigit():
                    prs.append((int(p[0]), p[1], p[3] == "true", p[2]))
    except OSError as e:
        log("cannot read %s: %s" % (a.prs, e))
        return 1
    first = not os.path.isdir(fdir)
    open_nums = {str(n) for n, _, _, _ in prs}
    if first:
        # built aside and renamed only when every read succeeded, so a failed first run is still a first run
        fdir = os.path.join(a.state, "feedback.new")
        shutil.rmtree(fdir, ignore_errors=True)
        os.makedirs(fdir)
    elif not (a.limit > 0 and nlines >= a.limit):
        for name in os.listdir(fdir):
            if name.split(".")[0] not in open_nums:
                try:
                    os.remove(os.path.join(fdir, name))
                except OSError:
                    pass
    rc = 0
    todo = []
    for n, branch, is_bot, head in prs:
        udir = unit_dir(a.state, n, branch) if is_bot else None
        if udir is not None:
            todo.append((n, branch, udir, head))
    # the reads of all PRs run at once (a small pool); the results are used in file order
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=4) if todo else None
    fg = forge.open(a.repo) if todo else None   # opened once, shared by the pool's threads
    fetched = {n: fetch_pr(pool, fg, n) for n, _, _, _ in todo}
    for n, branch, udir, head in todo:
        try:
            items, newest = read_pr(fetched[n])
            if first:
                write_atomic(os.path.join(fdir, str(n)), record_text(newest))
                continue
            rec = read_record(a.state, n)
            found = new_items(items, rec, a.owner, answer_urls(udir))
            kind = "owner"
            if a.reviewer:
                rev = reviewer_items(items, rec, a.reviewer, head)
                if rev and not found:
                    kind = "reviewer"
                    if a.rounds_max is not None and read_count(os.path.join(fdir, "%d.rounds" % n)) >= a.rounds_max:
                        write_atomic(os.path.join(fdir, "%d.held" % n), "head %s\nrounds %d\n"
                                     % (head, read_count(os.path.join(fdir, "%d.rounds" % n))))
                        rev = []
                found = found + rev
            if found:
                nxt = read_record(a.state, n)
                for it in found:
                    nxt[it["kind"]] = max(nxt[it["kind"]], it["raw"]["id"])
                # N.next first, then N.md: the pair is only complete once N.md is there
                write_atomic(os.path.join(fdir, "%d.next" % n), record_text(nxt) + "set %s\n" % kind)
                write_atomic(os.path.join(fdir, "%d.md" % n), feedback_md(n, branch, found))
                print("%d %s" % (n, branch))
            else:
                for ext in (".md", ".next"):
                    try:
                        os.remove(os.path.join(fdir, "%d%s" % (n, ext)))
                    except OSError:
                        pass
        except Exception as e:   # one malformed item only skips that PR
            log("PR %d: %s" % (n, e))
            rc = 1
    if pool:
        pool.shutdown()
    if first:
        if rc:
            shutil.rmtree(fdir, ignore_errors=True)
        else:
            os.rename(fdir, os.path.join(a.state, "feedback"))
    sys.stdout.flush()
    return rc


if __name__ == "__main__":
    sys.exit(main())
