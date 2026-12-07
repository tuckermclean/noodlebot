"""Fixture writer of scheduler/feedback-g13.test.sh (G13): appends one raw GitHub REST object to a PR's JSON file.
  gen.py DATA review N ID STATE COMMIT USER BODY
  gen.py DATA line N ID USER PATH LINE REVIEWID INREPLY BODY      (INREPLY: 0 for none)
  gen.py DATA conv N ID USER BODY
USER is "login:type:association", e.g. "rev-app[bot]:Bot:NONE". A body is written with \\n for line breaks."""
import json
import os
import sys

data, kind, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
args = sys.argv[4:]


def user(s):
    login, typ, assoc = s.split(":")
    return {"login": login, "type": typ}, assoc


def url(k, i):
    return "https://github.com/o/r/pull/%d#%s%s" % (n, k, i)


def body(s):
    return s.replace("\\n", "\n")


if kind == "review":
    i, state, commit, u, b = args
    uu, assoc = user(u)
    name, obj = "pulls-%d-reviews.json", {"id": int(i), "html_url": url("pullrequestreview-", i), "user": uu,
        "author_association": assoc, "state": state, "body": body(b), "submitted_at": "2026-11-09T09:30:00Z", "commit_id": commit}
elif kind == "line":
    i, u, path, line, rid, rep, b = args
    uu, assoc = user(u)
    name, obj = "pulls-%d-comments.json", {"id": int(i), "html_url": url("discussion_r", i), "user": uu,
        "author_association": assoc, "body": body(b), "path": path, "line": int(line), "original_line": int(line),
        "in_reply_to_id": int(rep) or None, "pull_request_review_id": int(rid), "created_at": "2026-11-09T09:31:00Z"}
elif kind == "conv":
    i, u, b = args
    uu, assoc = user(u)
    name, obj = "issues-%d-comments.json", {"id": int(i), "html_url": url("issuecomment-", i), "user": uu,
        "author_association": assoc, "body": body(b), "created_at": "2026-11-09T09:32:00Z"}
else:
    sys.exit("unknown kind " + kind)
path = os.path.join(data, name % n)
try:
    cur = json.load(open(path))
except OSError:
    cur = []
cur.append(obj)
json.dump(cur, open(path, "w"))
