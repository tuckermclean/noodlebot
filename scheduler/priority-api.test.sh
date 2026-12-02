#!/bin/sh
# Tests scheduler/priority.py sync applying the API's mark and unmark records (T05 change 2 and T05-AC-10), against the
# fake `gh api` of priority.test.sh (copied here, with one more route: GET .../issues/<n>, the issue's own state).
# THE RECORD (written by api.py, tested in api-t05.test.sh): state/priority-requests/<issue>, one line, "mark <UTC ISO time>"
# or "unmark <UTC ISO time>"; the latest request of an issue is the one in the file.
#   sh scheduler/priority-api.test.sh   (make test)
# Scratch: $tmp/T05.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

t5=$tmp/T05
state=$t5/state
mkdir -p "$state" "$t5/bin"
# The fake gh: $t5/db.json is {"issues": [{"number", "state", "labels": [names]}], "events": {"<n>": [...]}};
# $t5/labels.json is the repository's labels ([{"name", "color"}]); $t5/mode is "" , "fail" (every call fails) or
# "reject" (every label create answers 422 already_exists). It serves issue lists (the labels= and state=
# filters), issue events, the label list (paged) and label create; every call is appended to $t5/calls.jsonl.
cat >"$t5/bin/gh" <<EOF2
#!/usr/bin/env python3
import json, os, re, sys
from urllib.parse import urlparse, parse_qs
t5 = "$t5"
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
u = urlparse(path); q = parse_qs(u.query)
if method == "GET":
    for k, v in fields.items():
        q[k] = [v]
with open(t5 + "/calls.jsonl", "a") as f:
    f.write(json.dumps({"method": method, "path": u.path, "body": body}) + "\\n")
mode = open(t5 + "/mode").read().strip() if os.path.exists(t5 + "/mode") else ""
if mode == "fail":
    print("gh: fake-gh-boom (HTTP 500)", file=sys.stderr); sys.exit(1)
labels = json.load(open(t5 + "/labels.json"))
if method == "GET" and u.path.endswith("/labels"):
    per = min(int(q.get("per_page", ["30"])[0]), 100)
    if paginate:
        pages = [labels[j:j + per] for j in range(0, max(len(labels), 1), per)]
        print(json.dumps(pages) if slurp else "".join(json.dumps(p) for p in pages))
    else:
        page = int(q.get("page", ["1"])[0])
        print(json.dumps(labels[(page - 1) * per:page * per]))
    sys.exit(0)
if method == "POST" and u.path.endswith("/labels"):
    if mode == "reject" or body["name"].lower() in [l["name"].lower() for l in labels]:
        print(json.dumps({"message": "Validation Failed", "errors": [{"resource": "Label", "code": "already_exists", "field": "name"}]}))
        print("gh: Validation Failed (HTTP 422)", file=sys.stderr); sys.exit(1)
    labels.append({"name": body["name"], "color": body.get("color")})
    json.dump(labels, open(t5 + "/labels.json", "w"))
    print(json.dumps({"name": body["name"]})); sys.exit(0)
db = json.load(open(t5 + "/db.json"))
if method == "GET" and re.search(r"/issues/\\d+/events$", u.path):
    print(json.dumps(db["events"].get(u.path.split("/")[-2], []))); sys.exit(0)
if method == "GET" and re.search(r"/issues/\\d+$", u.path):
    for i in db["issues"]:
        if str(i["number"]) == u.path.split("/")[-1]:
            print(json.dumps({"number": i["number"], "title": "t%d" % i["number"], "state": i["state"], "user": {"login": "owner"},
                              "labels": [{"name": n} for n in i["labels"]]})); sys.exit(0)
    print("gh: Not Found (HTTP 404)", file=sys.stderr); sys.exit(1)
if method == "GET" and u.path.endswith("/issues"):
    want = q.get("labels", [None])[0]; st = q.get("state", ["open"])[0]
    out = [{"number": i["number"], "title": "t%d" % i["number"], "state": i["state"],
            "labels": [{"name": n} for n in i["labels"]]} for i in db["issues"]
           if (st == "all" or i["state"] == st) and (not want or want in i["labels"])]
    print(json.dumps(out)); sys.exit(0)
print("gh: fake-gh: unexpected call " + method + " " + str(path), file=sys.stderr); sys.exit(1)
EOF2
chmod +x "$t5/bin/gh"
PL=noodlebot-priority
echo '[{"name": "noodlebot-priority", "color": "ededed"}]' >"$t5/labels.json"
# db <python expr building the dict>: write the fake forge's data.
db() { python3 -I -c "import json; json.dump($1, open('$t5/db.json', 'w'))"; }
lab() { echo "{\"event\": \"labeled\", \"label\": {\"name\": \"${3:-$PL}\"}, \"actor\": {\"login\": \"$1\"}, \"created_at\": \"$2\"}"; }
unlab() { echo "{\"event\": \"unlabeled\", \"label\": {\"name\": \"$PL\"}, \"actor\": {\"login\": \"$1\"}, \"created_at\": \"$2\"}"; }
sync() { rm -f "$t5/calls.jsonl"; PATH=$t5/bin:$PATH GH_TOKEN=fake-token python3 -I "$src/priority.py" sync --repo owner/repo --state "$state" --owner owner >"$t5/out" 2>"$t5/err"; rc=$?; }
# listed: the issue numbers of priority.json, in order, space-separated ("none" when the file is absent).
listed() {
	python3 -I - "$state/priority.json" <<'EOF2'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    print("none"); sys.exit(0)
if isinstance(d, dict):
    d = d.get("issues", d.get("priority", []))
def num(x):
    if isinstance(x, dict):
        x = x.get("number", x.get("issue"))
    return str(x)
print(" ".join(num(x) for x in d) or "empty")
EOF2
}
# shape <expected "n:marked_at ...">: priority.json is {"version": 1, "issues": [{"number", "marked_at", "by": "label"}, ...]}, oldest first.
shape() {
	python3 -I - "$state/priority.json" "$1" <<'EOF2'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(1)
if not isinstance(d, dict) or d.get("version") != 1 or not isinstance(d.get("issues"), list):
    sys.exit(1)
got = []
for x in d["issues"]:
    if not isinstance(x, dict) or x.get("by") != "label" or set(x) != {"number", "marked_at", "by"}:
        sys.exit(1)
    got.append("%s:%s" % (x["number"], x["marked_at"]))
sys.exit(0 if " ".join(got) == sys.argv[2] else 1)
EOF2
}
# calls_to <method>: the number of recorded calls with that method (label writes are POSTs to .../labels).
nposts() { python3 -I -c "
import json
c=[json.loads(l) for l in open('$t5/calls.jsonl') if l.strip()]
print(len([x for x in c if x['method'] != 'GET']))" 2>/dev/null; }
postbody() { python3 -I -c "
import json
c=[json.loads(l) for l in open('$t5/calls.jsonl') if l.strip()]
p=[x for x in c if x['method'] == 'POST']
b=p[0]['body'] or {}
print(p[0]['path'].endswith('/labels'), b.get('name'), bool(b.get('color')), bool(b.get('description')))" 2>/dev/null; }


# req <issue> <mark|unmark> <time>: the API's request record
reqdir=$state/priority-requests
req() { mkdir -p "$reqdir"; echo "$2 $3" >"$reqdir/$1"; }
# shape <expected "n:marked_at:by ...">: priority.json as the spec says, entries oldest first
shape() {
	python3 -I - "$state/priority.json" "$1" <<'EOF2'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(1)
if not isinstance(d, dict) or d.get("version") != 1 or not isinstance(d.get("issues"), list):
    sys.exit(1)
got = []
for x in d["issues"]:
    if not isinstance(x, dict) or set(x) != {"number", "marked_at", "by"}:
        sys.exit(1)
    got.append("%s:%s:%s" % (x["number"], x["marked_at"], x["by"]))
sys.exit(0 if " ".join(got) == sys.argv[2] else 1)
EOF2
}

# Issue 30: the owner's label at 10:00. Issues 60 and 61: open, no label. 62: open, no label, API-marked, closes later.
open_db() {
	db '{"issues": [{"number": 30, "state": "open", "labels": ["noodlebot-priority"]},
	                {"number": 60, "state": "open", "labels": []},
	                {"number": 61, "state": "open", "labels": []},
	                {"number": 62, "state": "'"$1"'", "labels": []}],
	     "events": {"30": ['"$(lab owner 2026-11-30T10:00:00Z)"']}}'
}
open_db open
req 60 mark 2026-11-30T09:00:00Z
req 61 mark 2026-11-30T11:00:00Z
sync
ok "T05-AC-10 (priority.py): sync exits 0 with API request records" test "$rc" = 0
ok "T05-AC-10 (priority.py): an API mark appears with \"by\": \"api\" and its time, ordered by time among the label marks: 60 (09:00), 30 (10:00, label), 61 (11:00)" shape "60:2026-11-30T09:00:00Z:api 30:2026-11-30T10:00:00Z:label 61:2026-11-30T11:00:00Z:api"
ok "T05-AC-10 (priority.py): priority.py is exits 0 for an API-marked issue" sh -c "python3 -I '$src/priority.py' is --state '$state' 60"

# an issue marked both ways is listed once, at the earlier mark
req 30 mark 2026-11-30T09:30:00Z
sync
ok "T05-AC-10 (priority.py): an issue marked by the API (09:30) and the label (10:00) is listed once" test "$rc" = 0 -a "$(listed | tr ' ' '\n' | grep -c '^30$')" = 1 -a "$(listed | wc -w)" = 3
ok "T05-AC-10 (priority.py): ... with the API's time (09:30) as its marked_at, so 60 (09:00) is first" sh -c "python3 -I - '$state/priority.json' <<'EOF3'
import json, sys
d = json.load(open(sys.argv[1]))['issues']
m = {x['number']: x['marked_at'] for x in d}
sys.exit(0 if [x['number'] for x in d] == [60, 30, 61] and m[30] == '2026-11-30T09:30:00Z' and len(d) == 3 else 1)
EOF3"
req 30 mark 2026-11-30T11:30:00Z
sync
ok "T05-AC-10 (priority.py): an issue marked by the label (10:00) and later by the API (11:30) is listed once, at the label's time" sh -c "python3 -I - '$state/priority.json' <<'EOF3'
import json, sys
d = json.load(open(sys.argv[1]))['issues']
m = {x['number']: x['marked_at'] for x in d}
sys.exit(0 if [x['number'] for x in d] == [60, 30, 61] and m[30] == '2026-11-30T10:00:00Z' and len(d) == 3 else 1)
EOF3"
rm -f "$reqdir/30"

# an API-marked issue is dropped once it closes
req 62 mark 2026-11-30T12:00:00Z
sync
ok "T05-AC-10 (priority.py): an open API-marked issue (62) is listed" test "$rc" = 0 -a "$(listed | grep -c 62)" = 1
open_db closed
sync
ok "T05-AC-10 (priority.py): an API-marked issue is dropped once it closes (the fake forge reports 62 closed); the others stay" test "$rc" = 0 -a "$(listed)" = "60 30 61"
open_db open

# an unmark removes it
req 60 unmark 2026-11-30T13:00:00Z
sync
ok "T05-AC-10 (priority.py): an unmark removes the API mark (60); the rest stay in order" test "$rc" = 0 -a "$(listed)" = "30 61 62"
ok "T05-AC-10 (priority.py): priority.py is exits 1 for the unmarked issue" sh -c "python3 -I '$src/priority.py' is --state '$state' 60; test \$? = 1"
req 60 mark 2026-11-30T14:00:00Z
sync
ok "T05-AC-10 (priority.py): a mark after the unmark counts again, at its own time" shape "30:2026-11-30T10:00:00Z:label 61:2026-11-30T11:00:00Z:api 62:2026-11-30T12:00:00Z:api 60:2026-11-30T14:00:00Z:api"

# a DELETE ends a label's mark; the label added again counts again (change 7): label 10:00, unmark 11:00, relabel 12:00
rm -rf "$reqdir"
db '{"issues": [{"number": 70, "state": "open", "labels": ["noodlebot-priority"]}],
     "events": {"70": ['"$(lab owner 2026-11-30T10:00:00Z)"']}}'
sync
ok "T05-AC-10 (priority.py, change 7): the owner's label at 10:00 lists #70 by label" shape "70:2026-11-30T10:00:00Z:label"
req 70 unmark 2026-11-30T11:00:00Z
sync
ok "T05-AC-10 (priority.py, change 7): an unmark at 11:00 after the label (10:00) drops #70 although the label is still on" test "$rc" = 0 -a "$(listed)" = empty
db '{"issues": [{"number": 70, "state": "open", "labels": ["noodlebot-priority"]}],
     "events": {"70": ['"$(lab owner 2026-11-30T10:00:00Z), $(lab owner 2026-11-30T12:00:00Z)"']}}'
sync
ok "T05-AC-10 (priority.py, change 7): the label added again at 12:00 (a new labeled event, after the unmark) lists #70 again, at 12:00" test "$rc" = 0 && shape "70:2026-11-30T12:00:00Z:label"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
