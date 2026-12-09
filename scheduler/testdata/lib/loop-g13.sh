# Shared by loop-g13*.test.sh (source after loop-prelude.sh): G03's fixture (testdata/lib/loop-g03.sh) plus the reviewer App's
# items (G13). The reviewer is rev-app[bot]; the loop reads its login from ~/.config/noodlebot/reviewer-login. A review's
# commit is the PR's head: the tip of the PR's branch in $tmp/remote6.git, which the fake gh serves as the PR's headRefOid.
. "$src/testdata/lib/loop-g03.sh"
G13=$tmp/G13; mkdir -p "$G13"
# g13_login: the file of the reviewer's login; g13_nologin removes it (the loop reads it each time a feedback.py run starts).
g13_login() { echo "${1:-rev-app[bot]}" >"$HOME/.config/noodlebot/reviewer-login"; }
g13_nologin() { rm -f "$HOME/.config/noodlebot/reviewer-login"; }
# g13_br <PR>: its branch. g13_head <PR>: its current head. g13_move <PR>: the PR's head moves (a new commit on its branch).
g13_br() { awk -v n="$1" '$1 == n { print $2 }' "$GD/prs.tsv"; }
g13_head() { g03_tip "$(g13_br "$1")"; }
g13_move() { mvref "$(g13_br "$1")"; }
# g13_seen_head <PR> <sha>: the loop's open-PR list names that head (so a listing run made later judges by it).
g13_seen_head() { awk -v n="$1" -v h="$2" '$1 == n && $3 == h { f = 1 } END { exit !f }' "$state/open-prs.tsv" 2>/dev/null; }
# g13_cr <PR> <id> <body> [<commit>]: the reviewer's REQUEST_CHANGES review (at the PR's head by default).
g13_cr() { python3 -I "$src/testdata/g13/loopfb.py" review "$1" "$2" CHANGES_REQUESTED "${4:-$(g13_head "$1")}" "$3"; }
# g13_inline <PR> <id> <review id> <body>: an inline comment posted with that review.
g13_inline() { python3 -I "$src/testdata/g13/loopfb.py" line "$1" "$2" "$3" src/a.py 7 "$4"; }
# g13_done <unit dir>: its session is over and its FEEDBACK.md moved to answered/.
g13_done() { [ ! -e "$1/session.pid" ] && [ ! -e "$1/FEEDBACK.md" ]; }
# g13_fbfile <PR> <name>: a file of the PR's feedback record.
g13_fbfile() { cat "$state/feedback/$1.$2" 2>/dev/null; }
