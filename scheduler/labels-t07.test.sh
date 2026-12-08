#!/bin/sh
# Tests scheduler/labels.py ensure-no-throttle (T07 change 1) against a fake `gh api` serving a repository's labels
# and recording every call: the label noodlebot-priority-no-throttle is created with a colour and a description when
# absent (in any letter case it counts as present), an "already exists" answer is success, and `ensure` does not create it.
#   sh scheduler/labels-t07.test.sh   (make test)
# Scratch: $tmp/T07.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
NT=noodlebot-priority-no-throttle
t7=$tmp/T07
mkdir -p "$t7"
mkdir -p "$tmp/bin"
# The fake gh: $tmp/labels.json is the repository's labels, $tmp/mode is "", "fail" (every call
# fails), "failpost" (creating fails with a server error) or "reject" (every create answers 422
# already_exists). Every call is appended to $tmp/calls.jsonl as {"method", "path", "body"}.
cat >"$tmp/bin/gh" <<EOF
#!/usr/bin/env python3
import json, os, sys
from urllib.parse import urlparse, parse_qs
tmp = "$tmp"
args = sys.argv[1:]
assert args and args[0] == "api", args
method, path, fields, use_input, paginate, slurp = None, None, {}, False, False, False
i = 1
while i < len(args):
    a = args[i]
    if a in ("-X", "--method"):
        method = args[i + 1]; i += 1
    elif a in ("-f", "-F", "--field", "--raw-field"):
        k, _, v = args[i + 1].partition("="); fields[k] = v; i += 1
    elif a == "--input":
        use_input = True; i += 1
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
u = urlparse(path)
q = parse_qs(u.query)
for k, v in fields.items():
    if method == "GET": q[k] = [v]
with open(tmp + "/calls.jsonl", "a") as f:
    f.write(json.dumps({"method": method, "path": u.path, "body": body}) + "\n")
mode = open(tmp + "/mode").read().strip() if os.path.exists(tmp + "/mode") else ""
if mode == "fail":
    print("gh: fake-gh-boom (HTTP 500)", file=sys.stderr); sys.exit(1)
labels = json.load(open(tmp + "/labels.json"))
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
    if mode == "failpost":
        print("gh: fake-gh-boom (HTTP 500)", file=sys.stderr); sys.exit(1)
    if mode == "invalid":
        print(json.dumps({"message": "Validation Failed", "errors": [{"resource": "Label", "code": "invalid", "field": "color"}]}))
        print("gh: Validation Failed (HTTP 422)", file=sys.stderr); sys.exit(1)
    if mode == "reject" or body["name"].lower() in [l["name"].lower() for l in labels]:
        print(json.dumps({"message": "Validation Failed", "errors": [{"resource": "Label", "code": "already_exists", "field": "name"}]}))
        print("gh: Validation Failed (HTTP 422)", file=sys.stderr); sys.exit(1)
    labels.append({"name": body["name"], "color": body.get("color")})
    json.dump(labels, open(tmp + "/labels.json", "w"))
    print(json.dumps({"name": body["name"]})); sys.exit(0)
print("gh: fake-gh: unexpected call " + method + " " + str(path), file=sys.stderr); sys.exit(1)
EOF
chmod +x "$tmp/bin/gh"

# Helper over the recorded calls.
cat >"$t7/h.py" <<'EOF2'
import json, re, sys
calls = [json.loads(l) for l in open(sys.argv[2]) if l.strip()]
posts = [c for c in calls if c["method"] == "POST" and c["path"] == "repos/o/proj/labels"]
cmd = sys.argv[1]
if cmd == "writes":
    print(len([c for c in calls if c["method"] != "GET"]))
elif cmd == "calls":
    print(len(calls))
elif cmd == "created":
    print(" ".join(sorted((c["body"] or {}).get("name", "?") for c in posts)))
elif cmd == "complete":
    ok = len(posts) == 1 and all(re.fullmatch(r"[0-9a-fA-F]{6}", str((c["body"] or {}).get("color", ""))) and
                                 str((c["body"] or {}).get("description", "")).strip() for c in posts)
    sys.exit(0 if ok else 1)
EOF2
h() { python3 "$t7/h.py" "$1" "$tmp/calls.jsonl" 2>/dev/null; }
# setup <mode> <names...>: the repository has these labels, the fake's mode.
setup() {
	mode=$1; shift
	: >"$tmp/calls.jsonl"; echo "$mode" >"$tmp/mode"
	python3 - "$tmp/labels.json" "$@" <<'EOF2'
import json, sys
json.dump([{"name": n, "color": "000000", "description": "mine"} for n in sys.argv[2:]], open(sys.argv[1], "w"))
EOF2
}
run() {
	PATH=$tmp/bin:$PATH GH_TOKEN=fake-token python3 -I "$src/labels.py" "$1" --repo o/proj >"$tmp/out" 2>"$tmp/err"; rc=$?
}

# AC-1: the repository lacks the label.
setup "" bug noodlebot noodlebot-triaged noodlebot-status noodlebot-unit noodlebot-priority
run ensure-no-throttle
ok "T07-AC-1: ensure-no-throttle exits 0 on a repository without the label" test "$rc" = 0
ok "T07-AC-1: it creates noodlebot-priority-no-throttle, and only it" test "$(h created)" = "$NT"
ok "T07-AC-1: with one POST carrying a colour and a non-empty description" h complete
ok "T07-AC-1: and no other write" test "$(h writes)" = 1

# AC-1: the label exists, in any letter case: no label write.
setup "" bug "$NT"
run ensure-no-throttle
ok "T07-AC-1: label present: exit 0" test "$rc" = 0
ok "T07-AC-1: label present: the labels were read and nothing written" test "$(h writes)" = 0 -a "$(h calls)" -ge 1
setup "" bug NOODLEBOT-PRIORITY-NO-THROTTLE
run ensure-no-throttle
ok "T07-AC-1: label present in capitals: exit 0" test "$rc" = 0
ok "T07-AC-1: label present in capitals: the labels were read and nothing written" test "$(h writes)" = 0 -a "$(h calls)" -ge 1

# AC-1: an "already exists" answer (created meanwhile) is success.
setup reject bug
run ensure-no-throttle
ok "T07-AC-1: a create answered 422 already_exists: exit 0" test "$rc" = 0
ok "T07-AC-1: a create answered 422 already_exists: the create was tried" test "$(h created)" = "$NT"
ok "T07-AC-1: a create answered 422 already_exists: no 'created label' line" test "$rc" = 0 -a -z "$(grep 'created label' "$tmp/out")"

# AC-1: ensure does not create it.
setup "" bug
run ensure
ok "T07-AC-1: ensure exits 0" test "$rc" = 0
ok "T07-AC-1: ensure creates its four labels" test "$(h created)" = "noodlebot noodlebot-status noodlebot-triaged noodlebot-unit"
ok "T07-AC-1: ensure does not create noodlebot-priority-no-throttle" test "$(h calls)" -ge 1 -a "$(h created | grep -c no-throttle)" = 0
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
