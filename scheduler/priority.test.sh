#!/bin/sh
# Tests scheduler/priority.py (which issues' work is priority) against a fake `gh api` serving issues and their
# label events, and the `hard` field of usage.json (scheduler/usage.py).
#   sh scheduler/priority.test.sh   (make test)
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

# Issues: 30 owner-labelled 10:00 (open); 31 labelled by a bot (open); 32 owner-labelled then unlabelled (open);
# 33 owner-labelled 09:00 (open, listed after 30); 34 owner-labelled, closed; 35 labelled by the owner then relabelled by a bot.
db '{"issues": [{"number": 30, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 31, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 33, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 34, "state": "closed", "labels": ["noodlebot-priority"]},
                {"number": 36, "state": "open", "labels": ["bug"]}],
     "events": {"30": ['"$(lab owner 2026-11-30T10:00:00Z)"'],
                "31": ['"$(lab mallory 2026-11-30T08:00:00Z)"'],
                "33": ['"$(lab owner 2026-11-30T09:00:00Z)"'],
                "34": ['"$(lab owner 2026-11-30T07:00:00Z)"'],
                "36": ['"$(lab owner 2026-11-30T06:00:00Z noodlebot)"']}}'
sync
ok "T05-AC-2: sync exits 0" test "$rc" = 0
ok "T05-AC-2: it writes priority.json" test -f "$state/priority.json"
case "$(listed)" in *30*) l=1 ;; *) l=0 ;; esac
ok "T05-AC-2: an open issue the owner labelled noodlebot-priority is listed" test "$l" = 1
ok "T05-AC-2: an issue a bot labelled is ignored" test "$rc" = 0 -a "$(listed | grep -c 31)" = 0
ok "T05-AC-2: a closed issue is not listed" test "$rc" = 0 -a "$(listed | grep -c 34)" = 0
ok "T05-AC-2: an issue with only the plain noodlebot label is not listed" test "$rc" = 0 -a "$(listed | grep -c 36)" = 0
ok "T05-AC-2: the owner's labelling order, not the list order: 33 (09:00) before 30 (10:00)" test "$(listed)" = "33 30"
ok "T05-AC-2: priority.json is {version 1, issues [{number, marked_at (the owner's latest labeled event), by label}]}, oldest first" shape "33:2026-11-30T09:00:00Z 30:2026-11-30T10:00:00Z"
ok "T05-AC-2: priority.py is: a priority issue exits 0" sh -c "python3 -I '$src/priority.py' is --state '$state' 30"
ok "T05-AC-2: priority.py is: an issue not listed exits 1" sh -c "python3 -I '$src/priority.py' is --state '$state' 31; test \$? = 1"
ok "T05-AC-2: priority.py is: a closed issue exits 1" sh -c "python3 -I '$src/priority.py' is --state '$state' 34; test \$? = 1"

# A label removed: an unlabeled event after the labeled one.
db '{"issues": [{"number": 30, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 32, "state": "open", "labels": []},
                {"number": 33, "state": "open", "labels": ["noodlebot-priority"]}],
     "events": {"30": ['"$(lab owner 2026-11-30T10:00:00Z)"', '"$(unlab owner 2026-11-30T11:00:00Z)"'],
                "32": ['"$(lab owner 2026-11-30T10:30:00Z)"', '"$(unlab owner 2026-11-30T10:40:00Z)"'],
                "33": ['"$(lab owner 2026-11-30T09:00:00Z)"']}}'
sync
ok "T05-AC-2: an issue whose label was removed (unlabeled after labeled) is ignored; the labelled one stays" test "$rc" = 0 -a "$(listed)" = 33
ok "T05-AC-2: is exits 1 for an issue whose label was removed" sh -c "python3 -I '$src/priority.py' is --state '$state' 32; test \$? = 1"

# The owner labels, a bot adds the label later: the latest labeled event is a bot's, so it is not the owner's.
db '{"issues": [{"number": 40, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 41, "state": "open", "labels": ["noodlebot-priority"]}],
     "events": {"40": ['"$(lab owner 2026-11-30T10:00:00Z)"', '"$(lab mallory 2026-11-30T11:00:00Z)"'],
                "41": ['"$(lab mallory 2026-11-30T10:00:00Z)"', '"$(lab owner 2026-11-30T11:00:00Z)"']}}'
sync
ok "T05-AC-2: the latest labeled event decides: a bot's relabel after the owner's is ignored, the owner's after a bot's counts" test "$rc" = 0 -a "$(listed)" = 41

# An issue closes: dropped from the list at the next sync.
db '{"issues": [{"number": 50, "state": "open", "labels": ["noodlebot-priority"]},
                {"number": 51, "state": "open", "labels": ["noodlebot-priority"]}],
     "events": {"50": ['"$(lab owner 2026-11-30T10:00:00Z)"'], "51": ['"$(lab owner 2026-11-30T11:00:00Z)"']}}'
sync
ok "T05-AC-2: two open issues: both listed in the owner's order" test "$rc" = 0 -a "$(listed)" = "50 51"
db '{"issues": [{"number": 50, "state": "closed", "labels": ["noodlebot-priority"]},
                {"number": 51, "state": "open", "labels": ["noodlebot-priority"]}],
     "events": {"50": ['"$(lab owner 2026-11-30T10:00:00Z)"'], "51": ['"$(lab owner 2026-11-30T11:00:00Z)"']}}'
sync
ok "T05-AC-2: an issue that closes is dropped at the next sync" test "$rc" = 0 -a "$(listed)" = 51

# A forge failure keeps the last list and exits non-zero.
cp "$state/priority.json" "$t5/last.json"
echo fail >"$t5/mode"
sync
ok "T05-AC-2: a forge failure exits non-zero" test "$rc" != 0
ok "T05-AC-2: a forge failure keeps the last priority.json unchanged" cmp -s "$state/priority.json" "$t5/last.json"
ok "T05-AC-2: a forge failure is reported on stderr" test -s "$t5/err"
ok "T05-AC-2: is still answers from the kept list after a failed sync" sh -c "python3 -I '$src/priority.py' is --state '$state' 51"
rm -f "$t5/mode"
db '{"issues": [], "events": {}}'
sync
ok "T05-AC-2: with no labelled issue sync exits 0 and the list is empty" test "$rc" = 0 -a "$(listed)" = empty
ok "T05-AC-2: is exits 1 on an empty list" sh -c "python3 -I '$src/priority.py' is --state '$state' 51; test \$? = 1"

# --- T05-AC-1: sync ensures its own label ---
db '{"issues": [], "events": {}}'
echo '[{"name": "bug", "color": "d73a4a"}, {"name": "noodlebot", "color": "fbca04"}]' >"$t5/labels.json"
sync
ok "T05-AC-1: sync exits 0 when the repository lacks the label" test "$rc" = 0
ok "T05-AC-1: it creates noodlebot-priority with one label write, with a colour and a description" test "$(nposts)" = 1 -a "$(postbody)" = "True noodlebot-priority True True"
ok "T05-AC-1: the label now exists in the repository" grep -q noodlebot-priority "$t5/labels.json"
sync
ok "T05-AC-1: the next sync makes no label write" test "$rc" = 0 -a "$(nposts)" = 0
echo '[{"name": "NoodleBot-Priority", "color": "ededed"}]' >"$t5/labels.json"
sync
ok "T05-AC-1: a differently-cased existing label counts as present: no write" test "$rc" = 0 -a "$(nposts)" = 0
echo '[{"name": "bug", "color": "d73a4a"}]' >"$t5/labels.json"
echo reject >"$t5/mode"
sync
ok "T05-AC-1: an already-exists answer to the create is success" test "$rc" = 0
rm -f "$t5/mode"
echo '[{"name": "noodlebot-priority", "color": "ededed"}]' >"$t5/labels.json"

# --- T05-AC-3: usage.json's `hard` ---
unset USAGE_7D_PACE USAGE_7D_MARGIN USAGE_5H_LIMIT
now=1800000000
ev() {
	mkdir -p "$(dirname "$1")"
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"%s"},"seven_day":{"utilization":%s,"resetsAt":%s,"status":"%s"}}}}\n' \
		"$2" "$3" "${6:-allowed}" "$4" "$5" "${7:-allowed}" >>"$1"
}
r5=$((now + 4 * 3600)) r7=$((now + 3 * 86400))
us=$t5/usage
# usage <pace 0|1> <5h util> <7d util> [5h status] [7d status]: fresh readings, one usage.py run; $out, $rc.
usage() {
	rm -rf "$us"; mkdir -p "$us"
	ev "$us/a/node/X01/session.jsonl" "$2" $r5 "$3" $r7 "${4:-allowed}" "${5:-allowed}"
	out=$(USAGE_7D_PACE=$1 python3 -I "$src/usage.py" --state-root "$us" --now $now 2>&1); rc=$?
}
hard() { python3 -I -c "import json; d=json.load(open('$us/usage.json')); print(d['hard'] if 'hard' in d else 'absent')" 2>/dev/null; }
held() { python3 -I -c "import json; print(json.load(open('$us/usage.json'))['hold'])" 2>/dev/null; }

usage 0 0.40 0.30
ok "T05-AC-3: the 5-hour projection alone holds" test "$rc" = 0 -a "$(held)" = True
ok "T05-AC-3: hard is false for a hold from the 5-hour projection alone" test "$(hard)" = False
ok "T05-AC-3: the printed line is unchanged (5-hour projection)" test "$out" = "hold: 5-hour window projected to reach 200% before it resets (limit 90%)"
usage 1 0.05 0.75
ok "T05-AC-3: the 7-day pace alone holds" test "$rc" = 0 -a "$(held)" = True
ok "T05-AC-3: hard is false for a hold from the 7-day pace alone" test "$(hard)" = False
ok "T05-AC-3: the printed line is unchanged (7-day pace)" test "$out" = "hold: 7-day window 75% used at 57% of the week (more than 10% ahead of pace)"
usage 1 0.40 0.75
ok "T05-AC-3: both soft reasons hold" test "$rc" = 0 -a "$(held)" = True
ok "T05-AC-3: hard is false for a hold from both" test "$(hard)" = False
ok "T05-AC-3: the printed line is unchanged (both)" test "$out" = "hold: 5-hour window projected to reach 200% before it resets (limit 90%); 7-day window 75% used at 57% of the week (more than 10% ahead of pace)"
usage 0 0.20 0.30 rejected
ok "T05-AC-3: a rejected 5-hour window holds" test "$rc" = 0 -a "$(held)" = True
ok "T05-AC-3: hard is true when a window is rejected" test "$(hard)" = True
ok "T05-AC-3: the printed line is unchanged (rejected)" test "$out" = "hold: five-hour window rejected; 5-hour window projected to reach 100% before it resets (limit 90%)"
usage 0 0.05 0.30 allowed rejected
ok "T05-AC-3: hard is true when the 7-day window is rejected" test "$(hard)" = True
usage 1 0.40 0.75 rejected
ok "T05-AC-3: hard is true when a window is rejected together with the soft reasons" test "$(hard)" = True
ok "T05-AC-3: the printed line is unchanged (rejected with soft reasons)" test "$out" = "hold: five-hour window rejected; 5-hour window projected to reach 200% before it resets (limit 90%); 7-day window 75% used at 57% of the week (more than 10% ahead of pace)"
usage 0 0.05 0.30 allowed_warning
ok "T05-AC-3: a 5-hour allowed_warning window holds" test "$rc" = 0 -a "$(held)" = True
ok "T05-AC-3: hard is true for a 5-hour allowed_warning hold" test "$(hard)" = True
ok "T05-AC-3: the printed line is unchanged (5-hour allowed_warning)" test "$out" = "hold: five-hour window allowed_warning"
usage 0 0.05 0.30 allowed allowed_warning
ok "T05-AC-3: a 7-day allowed_warning alone is no hold" test "$rc" = 0 -a "$(held)" = False
ok "T05-AC-3: hard is absent for a 7-day allowed_warning alone" test "$(hard)" = absent
usage 0 0.05 0.30
ok "T05-AC-3: no hold: hold is false" test "$rc" = 0 -a "$(held)" = False
ok "T05-AC-3: hard is absent with no hold" test "$(hard)" = absent
ok "T05-AC-3: the printed line is unchanged (open)" test "$out" = "open: 5-hour 5%, projected 25% at its reset; 7-day 30% at 57% of the week"
# A hold that ends clears hard: the same state folder, readings now past their reset.
out=$(USAGE_7D_PACE=0 python3 -I "$src/usage.py" --state-root "$us" --now $((now + 6 * 3600)) 2>&1)
ok "T05-AC-3: hard stays absent on a later open run" test "$(hard)" = absent

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all priority checks"
