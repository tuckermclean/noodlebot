"""Fixture writer of scheduler/loop-g13*.test.sh (G13): adds a reviewer item to the fake gh's raw GitHub JSON of the loop fixture
(testdata/lib/loop-g03.sh, repository o/up, files $GD/fb/pulls-<N>-reviews.json and pulls-<N>-comments.json).
  loopfb.py review N ID STATE COMMIT BODY [LOGIN]
  loopfb.py line N ID REVIEWID PATH LINE BODY [LOGIN]
LOGIN defaults to the reviewer App's rev-app[bot] (a Bot)."""
import json
import os
import sys

GD = os.environ["GD"]
kind, n, iid = sys.argv[1], sys.argv[2], int(sys.argv[3])
base = "https://github.com/o/up/pull/" + n


def add(name, rec):
    p = "%s/fb/%s.json" % (GD, name)
    try:
        items = json.load(open(p))
    except OSError:
        items = []
    items.append(rec)
    json.dump(items, open(p + ".tmp", "w"))
    os.replace(p + ".tmp", p)


if kind == "review":
    state, commit, body = sys.argv[4:7]
    login = sys.argv[7] if len(sys.argv) > 7 else "rev-app[bot]"
    add("pulls-%s-reviews" % n, {"id": iid, "user": {"login": login, "type": "Bot"}, "author_association": "NONE", "body": body,
                                 "state": state, "commit_id": commit, "submitted_at": "2026-11-10T10:00:00Z",
                                 "html_url": base + "#pullrequestreview-%d" % iid})
else:
    rid, path, line, body = sys.argv[4:8]
    login = sys.argv[8] if len(sys.argv) > 8 else "rev-app[bot]"
    add("pulls-%s-comments" % n, {"id": iid, "user": {"login": login, "type": "Bot"}, "author_association": "NONE", "body": body,
                                  "path": path, "line": int(line), "original_line": int(line), "in_reply_to_id": None,
                                  "pull_request_review_id": int(rid), "created_at": "2026-11-10T10:00:00Z",
                                  "html_url": base + "#discussion_r%d" % iid})
