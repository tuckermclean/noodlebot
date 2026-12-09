# Shared by loop-g17*.test.sh (source after loop-prelude.sh): G13's fixture (testdata/lib/loop-g13.sh: G03's plus the reviewer
# App) plus the owner's reviews at a PR's head (G17) and the file that turns the spec-PR update hold on.
. "$src/testdata/lib/loop-g13.sh"
# g17_owner_review <PR> <id> <state> [<body>]: a review of the owner "o" (type User, association OWNER) of that state, at the PR's head.
g17_owner_review() {
	GD=$GD python3 -I -c '
import json, os, sys
gd, n, iid, state, body, head = os.environ["GD"], sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
p = "%s/fb/pulls-%s-reviews.json" % (gd, n)
try:
    items = json.load(open(p))
except OSError:
    items = []
items.append({"id": iid, "user": {"login": "o", "type": "User"}, "author_association": "OWNER", "body": body, "state": state,
              "commit_id": head, "submitted_at": "2026-11-10T10:00:00Z",
              "html_url": "https://github.com/o/up/pull/%s#pullrequestreview-%d" % (n, iid)})
json.dump(items, open(p + ".tmp", "w"))
os.replace(p + ".tmp", p)' "$1" "$2" "$3" "${4:-}" "$(g13_head "$1")"
}
# g17_gate: the owner's setup file of the spec-PR update hold (the loop reads it each tick).
g17_gate() { : >"$HOME/.config/noodlebot/spec-update-approved"; }
