#!/bin/sh
# Tests scheduler/priority.py sync with the two labels (T07 change 2): noodlebot-priority-no-throttle issues are listed with
# "level": "no-throttle", first, oldest mark first, then the plain priority ones, whose fields stay number, marked_at, by.
# Against a fake `gh api` serving issues and their label events, as scheduler/priority.test.sh builds it.
#   sh scheduler/priority-t07.test.sh   (make test)
# Scratch: $tmp/T07.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

t5=$tmp/T07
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
NT=noodlebot-priority-no-throttle
echo '[{"name": "noodlebot-priority", "color": "ededed"}]' >"$t5/labels.json"
# db <python expr building the dict>: write the fake forge's data.
db() { python3 -I -c "import json; json.dump($1, open('$t5/db.json', 'w'))"; }
lab() { echo "{\"event\": \"labeled\", \"label\": {\"name\": \"${3:-$PL}\"}, \"actor\": {\"login\": \"$1\"}, \"created_at\": \"$2\"}"; }
unlab() { echo "{\"event\": \"unlabeled\", \"label\": {\"name\": \"${3:-$PL}\"}, \"actor\": {\"login\": \"$1\"}, \"created_at\": \"$2\"}"; }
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

req() { mkdir -p "$state/priority-requests"; echo "$2 $3" >"$state/priority-requests/$1"; }
# levels <expected "n:level ...">: priority.json's entries in order as number:level (level "plain" when the field is absent).
levels() {
	python3 -I - "$state/priority.json" "$1" <<'EOF2'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    got = " ".join("%s:%s" % (x["number"], x.get("level", "plain")) for x in d["issues"])
except (OSError, ValueError, KeyError, TypeError):
    sys.exit(1)
sys.exit(0 if got == sys.argv[2] else 1)
EOF2
}
# entry <n> <key>: the value of a key of an entry of priority.json (empty when absent).
entry() {
	python3 -I - "$state/priority.json" "$1" "$2" <<'EOF2'
import json, sys
d = json.load(open(sys.argv[1]))
for x in d["issues"]:
    if x["number"] == int(sys.argv[2]):
        print(x.get(sys.argv[3], ""))
EOF2
}
# keys <n>: the sorted keys of an entry of priority.json, space-separated.
keys() {
	python3 -I - "$state/priority.json" "$1" <<'EOF2'
import json, sys
d = json.load(open(sys.argv[1]))
for x in d["issues"]:
    if x["number"] == int(sys.argv[2]):
        print(" ".join(sorted(x)))
EOF2
}

# Issues: 70 owner no-throttle 10:00; 71 bot no-throttle; 72 no-throttle labelled then removed; 73 both labels (owner:
# plain 07:00, no-throttle 11:00); 74 owner plain 08:00 (after every no-throttle one); 75 owner plain 06:00; 76 owner
# no-throttle 09:00 then a bot relabels at 12:00 (the latest labeled event is a bot's); 77 owner no-throttle, closed.
db '{"issues": [{"number": 70, "state": "open", "labels": ["noodlebot-priority-no-throttle"]},
                {"number": 71, "state": "open", "labels": ["noodlebot-priority-no-throttle"]},
                {"number": 72, "state": "open", "labels": []},
                {"number": 73, "state": "open", "labels": ["noodlebot-priority", "noodlebot-priority-no-throttle"]},
                {"number": 74, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 75, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 76, "state": "open", "labels": ["noodlebot-priority-no-throttle"]},
                {"number": 77, "state": "closed", "labels": ["noodlebot-priority-no-throttle"]}],
     "events": {"70": ['"$(lab owner 2026-11-30T10:00:00Z $NT)"'],
                "71": ['"$(lab mallory 2026-11-30T05:00:00Z $NT)"'],
                "72": ['"$(lab owner 2026-11-30T05:30:00Z $NT)"', '"$(unlab owner 2026-11-30T05:40:00Z $NT)"'],
                "73": ['"$(lab owner 2026-11-30T07:00:00Z)"', '"$(lab owner 2026-11-30T11:00:00Z $NT)"'],
                "74": ['"$(lab owner 2026-11-30T08:00:00Z)"'],
                "75": ['"$(lab owner 2026-11-30T06:00:00Z)"'],
                "76": ['"$(lab owner 2026-11-30T09:00:00Z $NT)"', '"$(lab mallory 2026-11-30T12:00:00Z $NT)"'],
                "77": ['"$(lab owner 2026-11-30T04:00:00Z $NT)"']}}'
sync
ok "T07-AC-2: sync exits 0" test "$rc" = 0
ok "T07-AC-2: it writes priority.json" test -f "$state/priority.json"
ok "T07-AC-2: an open issue the owner labelled noodlebot-priority-no-throttle is listed with level no-throttle" test "$(entry 70 level)" = no-throttle
ok "T07-AC-2: its marked_at is the no-throttle labeled event's time" test "$(entry 70 marked_at)" = 2026-11-30T10:00:00Z
ok "T07-AC-2: a no-throttle label a bot added is ignored (71 is not listed)" test "$rc" = 0 -a "$(listed | grep -c 71)" = 0
ok "T07-AC-2: a no-throttle label that was removed is ignored (72 is not listed)" test "$rc" = 0 -a "$(listed | grep -c 72)" = 0
ok "T07-AC-2: a closed no-throttle issue is not listed (77)" test "$rc" = 0 -a "$(listed | grep -c 77)" = 0
ok "T07-AC-2: an issue with both labels is listed once, at the no-throttle level, at the no-throttle mark" test "$rc" = 0 -a "$(listed | tr ' ' '\n' | grep -c '^73$')" = 1 -a "$(entry 73 level)" = no-throttle -a "$(entry 73 marked_at)" = 2026-11-30T11:00:00Z
ok "T07-AC-2: order: no-throttle entries first, oldest mark first (70 10:00, 73 11:00), then plain ones oldest first (75 06:00, 74 08:00)" levels "70:no-throttle 73:no-throttle 75:plain 74:plain"
ok "T07-AC-2: a plain entry marked 08:00 stays after a no-throttle one marked 10:00" test "$(listed)" = "70 73 75 74"
ok "T07-AC-2: a plain entry's fields are exactly number, marked_at and by" test "$(keys 74)" = "by marked_at number" -a "$(keys 75)" = "by marked_at number"
ok "T07-AC-2: priority.py is exits 0 for a no-throttle issue" sh -c "python3 -I '$src/priority.py' is --state '$state' 70"
ok "T07-AC-2: priority.py is exits 1 for an issue whose no-throttle label a bot added" sh -c "python3 -I '$src/priority.py' is --state '$state' 71; test \$? = 1"

# The plain label exists already: no label write for the new label (sync creates neither).
sync
ok "T07-AC-2: with noodlebot-priority in the repository, sync makes no label write (none for the new label)" test "$rc" = 0 -a "$(nposts)" = 0
ok "T07-AC-2: no call names noodlebot-priority-no-throttle as a label to create" test "$rc" = 0 -a "$(grep -c '"POST"' "$t5/calls.jsonl")" = 0

# The plain entries alone: the file is what T05 wrote (no level key anywhere).
db '{"issues": [{"number": 80, "state": "open", "labels": ["noodlebot-priority"]}],
     "events": {"80": ['"$(lab owner 2026-11-30T10:00:00Z)"']}}'
sync
ok "T07-AC-2: with no no-throttle issue, priority.json has T05's shape (no level field)" test "$rc" = 0 && shape "80:2026-11-30T10:00:00Z"

# An API unmark after the no-throttle mark drops the issue; one before it does not.
db '{"issues": [{"number": 90, "state": "open", "labels": ["noodlebot-priority-no-throttle"]},
                {"number": 91, "state": "open", "labels": ["noodlebot-priority-no-throttle"]}],
     "events": {"90": ['"$(lab owner 2026-11-30T10:00:00Z $NT)"'], "91": ['"$(lab owner 2026-11-30T10:00:00Z $NT)"']}}'
req 90 unmark 2026-11-30T11:00:00Z
req 91 unmark 2026-11-30T09:00:00Z
sync
ok "T07-AC-2: an API unmark after the no-throttle mark drops the issue (90); an unmark before it does not (91)" test "$rc" = 0 -a "$(listed)" = 91
ok "T07-AC-2: the issue that stays (91) is still at the no-throttle level" levels "91:no-throttle"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
