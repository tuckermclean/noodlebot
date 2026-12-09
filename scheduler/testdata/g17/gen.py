"""Fixture writer of scheduler/spec_update.test.sh (G17): appends one raw GitHub REST review to a PR's reviews file.
  gen.py DATA N ID STATE COMMIT USER SUBMITTED_AT
USER is "login:type:association", e.g. "rev-app[bot]:Bot:NONE". The reviews of a PR keep the order they are written in."""
import json
import os
import sys

data, n, i, state, commit, u, at = sys.argv[1:8]
login, typ, assoc = u.split(":")
obj = {"id": int(i), "html_url": "https://forge.example/o/r/pull/%s#pullrequestreview-%s" % (n, i),
       "user": {"login": login, "type": typ}, "author_association": assoc, "state": state, "body": "",
       "submitted_at": at, "commit_id": commit}
path = os.path.join(data, "pulls-%s-reviews.json" % n)
try:
    cur = json.load(open(path))
except OSError:
    cur = []
cur.append(obj)
json.dump(cur, open(path, "w"))
