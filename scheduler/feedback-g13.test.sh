#!/bin/sh
# Tests scheduler/feedback.py (G13-AC-1, G13-AC-2, G13-AC-4): with --reviewer LOGIN the reviewer App's REQUEST_CHANGES review
# at a bot PR's current head and its inline comments are feedback; nothing else of the reviewer's and no other bot's item is;
# without --reviewer the feedback is the owner's alone; with --rounds-max M the reviewer-only sets are counted at `mark N`
# (feedback/N.rounds), a further reviewer review at M is held back (feedback/N.held) until an owner item resets the count.
# Over a fake `gh api --paginate` serving raw GitHub JSON written by scheduler/testdata/g13/gen.py into the scratch folder.
#   sh scheduler/feedback-g13.test.sh   (make test)
set -u
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_FORGE NOODLEBOT_FORGE_PROFILE NOODLEBOT_FORGE_REPO
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

G=$tmp/G13
data=$G/data
mkdir -p "$G/bin" "$data"
export FB_DATA=$data
cat >"$G/bin/gh" <<'EOS'
#!/bin/sh
# fake gh: only `gh api --paginate repos/o/r/(issues|pulls)/N/(comments|reviews)`, served from $FB_DATA.
[ "$1" = api ] && [ "$2" = --paginate ] && [ $# -eq 3 ] || { echo "fake gh: unexpected: $*" >&2; exit 2; }
case $3 in
repos/o/r/issues/*/comments | repos/o/r/pulls/*/comments | repos/o/r/pulls/*/reviews) ;;
*) echo "fake gh: unexpected path $3" >&2; exit 2 ;;
esac
f=$(echo "${3#repos/o/r/}" | tr / -)
if [ -f "$FB_DATA/$f.json" ]; then cat "$FB_DATA/$f.json"; else echo '[]'; fi
EOS
chmod +x "$G/bin/gh"
export PATH=$G/bin:$PATH
export GH_TOKEN=fake

gen() { python3 -I "$src/testdata/g13/gen.py" "$data" "$@" || { echo "FAIL: fixture writer failed: $*"; fails=$((fails + 1)); }; }
REV='rev-app[bot]:Bot:NONE'
OWN='owner:User:OWNER'
LOGIN='rev-app[bot]'
prs=$G/prs.tsv
# a PR line: number, branch, head "h<number>" (or the given one), is_bot
: >"$prs"
addpr() { printf '%s node/N%s-x %s %s MERGEABLE\n' "$1" "$1" "${3:-h$1}" "${2:-true}" >>"$prs"; }
setpr() { grep -v "^$1 " "$prs" >"$prs.n"; mv "$prs.n" "$prs"; addpr "$@"; }

# --- fixtures of the first run: one PR per case
# 51: the reviewer's REQUEST_CHANGES at the head, two inline comments, and a reply by the reviewer in the first thread
addpr 51
gen review 51 5101 CHANGES_REQUESTED h51 "$REV" 'fix the thing\nand the other'
gen line 51 5111 "$REV" a.py 7 5101 0 'inline one'
gen line 51 5112 "$REV" b.py 9 5101 0 'inline two'
gen line 51 5113 "$REV" a.py 7 5101 5111 'reply by the reviewer'
# 52: REQUEST_CHANGES at an older head, with inline comments
addpr 52
gen review 52 5201 CHANGES_REQUESTED oldhead "$REV" 'stale findings'
gen line 52 5211 "$REV" a.py 3 5201 0 'stale inline'
# 53: APPROVED at the head (with a body), with an inline comment
addpr 53
gen review 53 5301 APPROVED h53 "$REV" 'looks good'
gen line 53 5311 "$REV" a.py 3 5301 0 'approved inline'
# 54: COMMENTED at the head (with a body), with an inline comment
addpr 54
gen review 54 5401 COMMENTED h54 "$REV" 'some remarks'
gen line 54 5411 "$REV" a.py 3 5401 0 'commented inline'
# 55: the reviewer's reply in a thread of its own, no REQUEST_CHANGES
addpr 55
gen review 55 5500 COMMENTED h55 "$REV" ''
gen line 55 5501 "$REV" a.py 3 5500 0 'first'
gen line 55 5502 "$REV" a.py 3 5500 5501 'reply'
# 56: other bots' REQUEST_CHANGES at the head with inline comments, and one whose login is close to LOGIN
addpr 56
gen review 56 5601 CHANGES_REQUESTED h56 'n00dl3b0t[bot]:Bot:NONE' 'noodlebot review'
gen line 56 5611 'n00dl3b0t[bot]:Bot:NONE' a.py 3 5601 0 'noodlebot inline'
gen review 56 5602 CHANGES_REQUESTED h56 'rev-ap[bot]:Bot:NONE' 'near login'
gen line 56 5612 'rev-ap[bot]:Bot:NONE' a.py 3 5602 0 'near login inline'
gen review 56 5603 CHANGES_REQUESTED h56 'rev-app2[bot]:Bot:NONE' 'near login two'
gen conv 56 5621 'other-app[bot]:Bot:NONE' 'a bot comment'
# 57: a non-bot user whose login equals LOGIN
addpr 57
gen review 57 5701 CHANGES_REQUESTED h57 "$LOGIN:User:NONE" 'a user review'
gen line 57 5711 "$LOGIN:User:NONE" a.py 3 5701 0 'a user inline'
# 58: the owner's PR (not the bot's): the reviewer's REQUEST_CHANGES at its head
addpr 58 false
gen review 58 5801 CHANGES_REQUESTED h58 "$REV" 'review of the owner PR'
gen line 58 5811 "$REV" a.py 3 5801 0 'owner PR inline'
# 59: an owner comment, and the reviewer's REQUEST_CHANGES at the head
addpr 59
gen conv 59 5901 "$OWN" 'OWNER-WORDS please rename'
gen review 59 5902 CHANGES_REQUESTED h59 "$REV" 'reviewer beside the owner'

newstate() { mkdir -p "$1/feedback"; }   # a record folder exists: not the first run; every record is empty
fbx() { s=$1; shift; python3 -I "$src/feedback.py" --repo o/r --state "$s" --owner owner --prs "$prs" "$@"; }
printed_in() { printf '%s\n' "$1" | cut -d' ' -f1 | tr '\n' ' '; }

sA=$G/stateA
newstate "$sA"
outA=$(fbx "$sA" --reviewer "$LOGIN" 2>"$G/errA"); rcA=$?
pA=" $(printed_in "$outA")"
hasA() { case "$pA" in *" $1 "*) return 0 ;; esac; return 1; }
md() { echo "$sA/feedback/$1.md"; }
quietA() { [ "$rcA" = 0 ] && ! hasA "$1" && [ ! -e "$(md "$1")" ]; }
mdhas() { grep -qxF -e "$2" "$(md "$1")" 2>/dev/null; }
count() { c=$(grep -cxF -e "$2" "$(md "$1")" 2>/dev/null); [ "$c" = "$3" ]; }

ok "G13-AC-1: the run with --reviewer reads every PR and exits 0" test "$rcA" = 0
ok "G13-AC-1: the reviewer's REQUEST_CHANGES at the head prints the PR" hasA 51
ok "G13-AC-1: FEEDBACK.md holds the review (kind, id, url, author, body)" sh -c '
  f=$1; grep -qxF "kind: review" "$f" && grep -qxF "id: 5101" "$f" && grep -qxF "url: https://github.com/o/r/pull/51#pullrequestreview-5101" "$f" &&
  grep -qxF "author: rev-app[bot]" "$f" && grep -qxF "body: fix the thing" "$f" && grep -qxF "  and the other" "$f"' x "$(md 51)"
ok "G13-AC-1: ... and the first inline comment (kind, id, url, author, body, file, line, thread)" sh -c '
  f=$1; grep -qxF "kind: line" "$f" && grep -qxF "id: 5111" "$f" && grep -qxF "url: https://github.com/o/r/pull/51#discussion_r5111" "$f" &&
  grep -qxF "author: rev-app[bot]" "$f" && grep -qxF "body: inline one" "$f" && grep -qxF "file: a.py" "$f" &&
  grep -qxF "line: 7" "$f" && grep -qxF "thread: 5111" "$f"' x "$(md 51)"
ok "G13-AC-1: ... and the second inline comment (file b.py, line 9, thread 5112)" sh -c '
  f=$1; grep -qxF "id: 5112" "$f" && grep -qxF "body: inline two" "$f" && grep -qxF "file: b.py" "$f" &&
  grep -qxF "line: 9" "$f" && grep -qxF "thread: 5112" "$f"' x "$(md 51)"
ok "G13-AC-1: the review is listed once" count 51 "kind: review" 1
ok "G13-AC-1: ... with the two inline comments, each once" count 51 "kind: line" 2
ok "G13-AC-2: the reviewer's reply in a thread is not in FEEDBACK.md" sh -c '! grep -qxF "id: 5113" "$1"' x "$(md 51)"
ok "G13-AC-1: the PR's file has the PR and branch header" sh -c 'grep -qxF "PR: 51" "$1" && grep -qxF "Branch: node/N51-x" "$1"' x "$(md 51)"

ok "G13-AC-2: a REQUEST_CHANGES at an older head (and its inline comment) prints nothing" quietA 52
ok "G13-AC-2: a reviewer approval (and its inline comment) prints nothing" quietA 53
ok "G13-AC-2: a reviewer COMMENTED review with a body (and its inline comment) prints nothing" quietA 54
ok "G13-AC-2: a reviewer's reply in a thread prints nothing" quietA 55
ok "G13-AC-2: other bots' items (n00dl3b0t among them, and logins close to LOGIN) print nothing" quietA 56
ok "G13-AC-2: a non-bot user whose login equals LOGIN prints nothing" quietA 57
ok "G13-AC-2: the owner's PR (not the bot's) gets nothing from the reviewer" quietA 58
ok "G13-AC-2: an owner comment with the reviewer's REQUEST_CHANGES prints the PR" hasA 59
ok "G13-AC-2: ... FEEDBACK.md holds the owner's comment (id 5901)" mdhas 59 "id: 5901"
ok "G13-AC-2: ... and the reviewer's review at the head (id 5902)" mdhas 59 "id: 5902"

# the record advances past the reviewer's items as for the owner's, and a second listing after mark lists nothing
fbx "$sA" --reviewer "$LOGIN" mark 51 2>/dev/null
ok "G13-AC-1: after mark 51 the record holds the review and the newest inline comment" sh -c '
  grep -qxF "review 5101" "$1" && grep -qxF "line 5112" "$1"' x "$sA/feedback/51"
fbx "$sA" --reviewer "$LOGIN" mark 59 2>/dev/null
out2=$(fbx "$sA" --reviewer "$LOGIN" 2>/dev/null); rc2=$?
ok "G13-AC-1: a second listing after mark lists neither 51 nor 59" sh -c '[ "$1" = 0 ] && case " $(printf "%s\n" "$2" | cut -d" " -f1 | tr "\n" " ")" in *" 51 "* | *" 59 "*) exit 1 ;; esac' x "$rc2" "$out2"
ok "G13-AC-1: ... and no FEEDBACK.md of 51 is left" test ! -e "$sA/feedback/51.md"

# without --reviewer: exactly the owner's feedback
sB=$G/stateB
newstate "$sB"
outB=$(fbx "$sB" 2>/dev/null); rcB=$?
ok "G13-AC-2: without --reviewer only the PR with an owner item is printed" sh -c '[ "$1" = 0 ] && [ "$2" = "59 node/N59-x" ]' x "$rcB" "$outB"
ok "G13-AC-2: ... its FEEDBACK.md holds the owner's comment" grep -qxF "id: 5901" "$sB/feedback/59.md"
ok "G13-AC-2: ... and not the reviewer's review" sh -c '! grep -qxF "id: 5902" "$1"' x "$sB/feedback/59.md"
ok "G13-AC-2: ... and no FEEDBACK.md of a reviewer-only PR" test ! -e "$sB/feedback/51.md"

# --- AC-4: the rounds cap, PR 61 with --rounds-max 2
prs=$G/prsC.tsv; : >"$prs"   # the rounds cases have PRs of their own
sC=$G/stateC
newstate "$sC"
rc() { fbx "$sC" --reviewer "$LOGIN" --rounds-max 2 "$@"; }
rounds() { { read -r c <"$sC/feedback/$1.rounds"; } 2>/dev/null; echo "${c:-0}"; }
recl() { grep -qxF -e "$2" "$sC/feedback/$1" 2>/dev/null; }
listed() { out=$(rc 2>"$G/errC"); rcC=$?; [ "$rcC" = 0 ] && [ "$(printf '%s\n' "$out" | grep -c "^$1 ")" = 1 ] && [ -s "$sC/feedback/$1.md" ]; }
notlisted() { out=$(rc 2>"$G/errC"); rcC=$?; [ "$rcC" = 0 ] && [ -z "$out" ] && [ ! -e "$sC/feedback/$1.md" ]; }
addpr 61 true h61a
gen review 61 6101 CHANGES_REQUESTED h61a "$REV" 'round one'
gen line 61 6111 "$REV" a.py 5 6101 0 'round one inline'
ok "G13-AC-4: round 1, a reviewer-only set is listed" listed 61
ok "G13-AC-4: round 1, a repeated listing before mark lists it again" listed 61
rc mark 61 2>/dev/null
ok "G13-AC-4: after mark the count is 1 (the two listings did not count twice)" test "$(rounds 61)" = 1
ok "G13-AC-4: after round 1 there is no hold" test ! -e "$sC/feedback/61.held"
ok "G13-AC-4: round 1, nothing new is listed after mark" notlisted 61
setpr 61 true h61b
gen review 61 6102 CHANGES_REQUESTED h61b "$REV" 'round two'
ok "G13-AC-4: round 2, a reviewer-only set at the new head is listed" listed 61
rc mark 61 2>/dev/null
ok "G13-AC-4: after mark the count is 2" test "$(rounds 61)" = 2
setpr 61 true h61c
gen review 61 6103 CHANGES_REQUESTED h61c "$REV" 'round three'
gen line 61 6113 "$REV" a.py 6 6103 0 'round three inline'
ok "G13-AC-4: at the cap the reviewer's new REQUEST_CHANGES is not listed (nothing printed, no FEEDBACK.md)" notlisted 61
ok "G13-AC-4: ... the record does not advance past it" sh -c 'grep -qxF "review 6102" "$1" && grep -qxF "line 6111" "$1"' x "$sC/feedback/61"
ok "G13-AC-4: ... feedback/61.held names the head" recl 61.held "head h61c"
ok "G13-AC-4: ... and the count" recl 61.held "rounds 2"
ok "G13-AC-4: ... and the count stays 2" test "$(rounds 61)" = 2
ok "G13-AC-4: ... still held and not listed on the next listing" notlisted 61
rc mark 61 2>/dev/null
ok "G13-AC-4: a mark after the held run leaves the count at 2" test "$(rounds 61)" = 2
gen conv 61 6120 "$OWN" 'OWNER-WORDS now do it'
ok "G13-AC-4: an owner comment lists the PR" listed 61
ok "G13-AC-4: ... FEEDBACK.md holds the owner's comment" grep -qxF "id: 6120" "$sC/feedback/61.md"
ok "G13-AC-4: ... and the reviewer's review at the head" grep -qxF "id: 6103" "$sC/feedback/61.md"
ok "G13-AC-4: ... and its inline comment" grep -qxF "id: 6113" "$sC/feedback/61.md"
rc mark 61 2>/dev/null
ok "G13-AC-4: after mark of a set with an owner item the count is 0" test "$(rounds 61)" = 0
ok "G13-AC-4: ... and the hold is gone" test ! -e "$sC/feedback/61.held"
ok "G13-AC-4: ... and the record advanced past the reviewer's review" recl 61 "review 6103"
setpr 61 true h61d
gen review 61 6104 CHANGES_REQUESTED h61d "$REV" 'round again'
ok "G13-AC-4: after the owner item the reviewer's next REQUEST_CHANGES is listed again" listed 61
rc mark 61 2>/dev/null
ok "G13-AC-4: ... and counts 1" test "$(rounds 61)" = 1

# without --rounds-max nothing is capped: four successive reviewer-only rounds are all listed
prs=$G/prsD.tsv; : >"$prs"
sD=$G/stateD
newstate "$sD"
rd() { fbx "$sD" --reviewer "$LOGIN" "$@"; }
n=1
while [ "$n" -le 4 ]; do
  h=h62-$n
  if [ "$n" = 1 ]; then addpr 62 true "$h"; else setpr 62 true "$h"; fi
  gen review 62 "620$n" CHANGES_REQUESTED "$h" "$REV" "round $n"
  outD=$(rd 2>/dev/null)
  ok "G13-AC-4: without --rounds-max round $n is listed" sh -c '[ "$1" = "62 node/N62-x" ] && [ -s "$2" ]' x "$outD" "$sD/feedback/62.md"
  rd mark 62 2>/dev/null
  n=$((n + 1))
done
ok "G13-AC-4: without --rounds-max there is no hold" test ! -e "$sD/feedback/62.held"

# --- a review's inline comments are matched by its id (added at the slice 1 review): PR 71 holds three reviews by the
# reviewer, each with an inline comment; only the REQUEST_CHANGES at the head (7003) and its comment (7013) are feedback
prs=$G/prsE.tsv; : >"$prs"
sE=$G/stateE
newstate "$sE"
addpr 71
gen review 71 7001 CHANGES_REQUESTED oldhead "$REV" 'old request'
gen line 71 7011 "$REV" a.py 3 7001 0 'old inline'
gen review 71 7002 COMMENTED h71 "$REV" 'remarks at the head'
gen line 71 7012 "$REV" a.py 4 7002 0 'commented inline'
gen review 71 7003 CHANGES_REQUESTED h71 "$REV" 'request at the head'
gen line 71 7013 "$REV" a.py 5 7003 0 'requested inline'
outE=$(fbx "$sE" --reviewer "$LOGIN" 2>/dev/null); rcE=$?
mE=$sE/feedback/71.md
ok "G13-AC-1: PR 71 with three reviews by the reviewer is printed once" sh -c '[ "$1" = 0 ] && [ "$2" = "71 node/N71-x" ]' x "$rcE" "$outE"
ok "G13-AC-1: PR 71 lists the REQUEST_CHANGES at the head (7003)" grep -qxF "id: 7003" "$mE"
ok "G13-AC-1: PR 71 lists the inline comment of that review (7013)" grep -qxF "id: 7013" "$mE"
ok "G13-AC-2: PR 71 does not list the REQUEST_CHANGES at an older head (7001)" sh -c '! grep -qxF "id: 7001" "$1"' x "$mE"
ok "G13-AC-2: PR 71 does not list the inline comment of that older review (7011)" sh -c '! grep -qxF "id: 7011" "$1"' x "$mE"
ok "G13-AC-2: PR 71 does not list the COMMENTED review at the head (7002)" sh -c '! grep -qxF "id: 7002" "$1"' x "$mE"
ok "G13-AC-2: PR 71 does not list the inline comment of that COMMENTED review (7012)" sh -c '! grep -qxF "id: 7012" "$1"' x "$mE"

# --- AC-4 at --rounds-max 0 (owner decision on PR 326): 0 caps like any M; only a missing --rounds-max means no cap. PR 63.
prs=$G/prsF.tsv; : >"$prs"
sF=$G/stateF
newstate "$sF"
rcF() { fbx "$sF" --reviewer "$LOGIN" --rounds-max 0 "$@"; }
roundsF() { c=; { read -r c <"$sF/feedback/$1.rounds"; } 2>/dev/null; echo "${c:-0}"; }
reclF() { grep -qxF -e "$2" "$sF/feedback/$1" 2>/dev/null; }
listedF() { out=$(rcF 2>"$G/errF"); rcf=$?; [ "$rcf" = 0 ] && [ "$(printf '%s\n' "$out" | grep -c "^$1 ")" = 1 ] && [ -s "$sF/feedback/$1.md" ]; }
notlistedF() { out=$(rcF 2>"$G/errF"); rcf=$?; [ "$rcf" = 0 ] && [ -z "$out" ] && [ ! -e "$sF/feedback/$1.md" ]; }
addpr 63 true h63a
gen review 63 6301 CHANGES_REQUESTED h63a "$REV" 'first round'
gen line 63 6311 "$REV" a.py 5 6301 0 'first round inline'
ok "G13-AC-4: at --rounds-max 0 the reviewer's first REQUEST_CHANGES is not listed (nothing printed, no FEEDBACK.md)" notlistedF 63
ok "G13-AC-4: at --rounds-max 0 the record does not advance past it" sh -c '! grep -qxF "review 6301" "$1" 2>/dev/null && ! grep -qxF "line 6311" "$1" 2>/dev/null' x "$sF/feedback/63"
ok "G13-AC-4: at --rounds-max 0 feedback/63.held names the head" reclF 63.held "head h63a"
ok "G13-AC-4: at --rounds-max 0 feedback/63.held names the count 0" reclF 63.held "rounds 0"
ok "G13-AC-4: at --rounds-max 0 it is still held and not listed on the next listing" notlistedF 63
rcF mark 63 2>/dev/null
ok "G13-AC-4: at --rounds-max 0 a mark after the held run leaves the count at 0" test "$(roundsF 63)" = 0
gen conv 63 6320 "$OWN" 'OWNER-WORDS now do it'
ok "G13-AC-4: at --rounds-max 0 an owner comment lists the PR" listedF 63
ok "G13-AC-4: at --rounds-max 0 ... FEEDBACK.md holds the owner's comment" grep -qxF "id: 6320" "$sF/feedback/63.md"
ok "G13-AC-4: at --rounds-max 0 ... and the reviewer's review at the head" grep -qxF "id: 6301" "$sF/feedback/63.md"
ok "G13-AC-4: at --rounds-max 0 ... and its inline comment" grep -qxF "id: 6311" "$sF/feedback/63.md"
rcF mark 63 2>/dev/null
ok "G13-AC-4: at --rounds-max 0 after mark of a set with an owner item the count is 0" test "$(roundsF 63)" = 0
ok "G13-AC-4: at --rounds-max 0 ... and the hold is gone" test ! -e "$sF/feedback/63.held"
ok "G13-AC-4: at --rounds-max 0 ... and the record advanced past the reviewer's review" reclF 63 "review 6301"
# a negative --rounds-max is a usage error (argparse, status 2); the loop never passes one
fbx "$sF" --reviewer "$LOGIN" --rounds-max -1 >/dev/null 2>"$G/errF"; rcneg=$?
ok "G13-AC-4: a negative --rounds-max is a usage error (status 2)" test "$rcneg" = 2

# --- AC-4, a death in between leaves a duplicate, never a loss: `mark` writes the rounds file and removes the hold before
# it advances the record, so a failing rounds write leaves the record where it was and mark exits non-zero. PR 64.
prs=$G/prsG.tsv; : >"$prs"
sG=$G/stateG
newstate "$sG"
rcG() { fbx "$sG" --reviewer "$LOGIN" --rounds-max 2 "$@"; }
addpr 64
gen review 64 6401 CHANGES_REQUESTED h64 "$REV" 'a reviewer-only set'
outG=$(rcG 2>"$G/errG"); rcg=$?
ok "G13-AC-4 (mark order): a reviewer-only set of PR 64 is listed" sh -c '[ "$1" = 0 ] && [ "$2" = "64 node/N64-x" ] && [ -s "$3" ]' x "$rcg" "$outG" "$sG/feedback/64.md"
mkdir "$sG/feedback/64.rounds"   # the rounds file cannot be written: os.replace onto a directory fails
rcG mark 64 >/dev/null 2>&1; rcm=$?
ok "G13-AC-4 (mark order): a failing rounds write makes mark exit non-zero" test "$rcm" != 0
ok "G13-AC-4 (mark order): ... and the record does not name the review (nothing is lost)" sh -c '! grep -qx "review 6401" "$1" 2>/dev/null' x "$sG/feedback/64"

if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "all passed"
