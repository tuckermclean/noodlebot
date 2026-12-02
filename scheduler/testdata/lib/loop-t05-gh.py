#!/usr/bin/env python3
"""The fake `gh api` of the T05 loop runs (testdata/lib/loop-t05.sh): a forge in files under $T5_FORGE.
  issues.json   [{"number", "state", "labels": [names]}]      events.json   {"<n>": [raw issue events]}
  labels.json   the repository's labels (created on demand: noodlebot-priority is there at the start)
Serves the issue list (labels= and state= filters), issue events, the label list and label create. Any other call
answers an empty list. Every call is appended to $T5_FORGE/calls.log (method and path)."""
import json, os, re, sys
from urllib.parse import urlparse, parse_qs

d = os.environ["T5_FORGE"]
args = sys.argv[1:]
method, path, fields, use_input, paginate, slurp = None, None, {}, False, False, False
i = 1
while i < len(args):
    a = args[i]
    if a in ("-X", "--method"):
        method = args[i + 1]; i += 1
    elif a in ("-f", "-F", "--field", "--raw-field"):
        k, _, v = args[i + 1].partition("="); fields[k] = v; i += 1
    elif a == "--input":
        use_input = True
    elif a == "--paginate":
        paginate = True
    elif a == "--slurp":
        slurp = True
    elif a in ("-H", "--header", "-q", "--jq", "--cache"):
        i += 1
    elif not a.startswith("-"):
        path = a
    i += 1
body = json.load(sys.stdin) if use_input else (fields or None)
if method is None:
    method = "POST" if body is not None else "GET"
u = urlparse(path or ""); q = parse_qs(u.query)
if method == "GET":
    for k, v in fields.items():
        q[k] = [v]
with open(d + "/calls.log", "a") as f:
    f.write("%s %s\n" % (method, path))


def load(name, default):
    try:
        return json.load(open(os.path.join(d, name)))
    except (OSError, ValueError):
        return default


def page(items):
    per = min(int(q.get("per_page", ["30"])[0]), 100)
    if paginate:
        pages = [items[j:j + per] for j in range(0, max(len(items), 1), per)]
        print(json.dumps(pages) if slurp else "".join(json.dumps(p) for p in pages))
    else:
        n = int(q.get("page", ["1"])[0])
        print(json.dumps(items[(n - 1) * per:n * per]))


if u.path.endswith("/labels"):
    labels = load("labels.json", [{"name": "noodlebot-priority", "color": "ededed"}])
    if method == "GET":
        page(labels); sys.exit(0)
    if method == "POST":
        if body["name"].lower() in [l["name"].lower() for l in labels]:
            print(json.dumps({"message": "Validation Failed", "errors": [{"resource": "Label", "code": "already_exists", "field": "name"}]}))
            print("gh: Validation Failed (HTTP 422)", file=sys.stderr); sys.exit(1)
        labels.append({"name": body["name"], "color": body.get("color")})
        json.dump(labels, open(d + "/labels.json", "w"))
        print(json.dumps({"name": body["name"]})); sys.exit(0)
if method == "GET" and re.search(r"/issues/\d+/events$", u.path):
    print(json.dumps(load("events.json", {}).get(u.path.split("/")[-2], []))); sys.exit(0)
if method == "GET" and u.path.endswith("/issues"):
    want = q.get("labels", [None])[0]; st = q.get("state", ["open"])[0]
    if want == "noodlebot-priority":
        import time; time.sleep(float(os.environ.get("T5_SLOW", "0")))   # a slow forge: T5_SLOW seconds per priority list
    out = [{"number": i["number"], "title": "t%d" % i["number"], "state": i["state"], "user": {"login": "o"},
            "labels": [{"name": n} for n in i["labels"]]} for i in load("issues.json", [])
           if (st == "all" or i["state"] == st) and (not want or want in i["labels"])]
    page(out); sys.exit(0)
print("[]")
