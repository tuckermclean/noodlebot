#!/bin/sh
# Tests scheduler/spec_update.py (G17-AC-1, G17-AC-2): `check N HEAD` prints `update` for a bot spec PR approved at its head
# (the newest APPROVED review at HEAD by the owner, or by the --reviewer login, a bot, with no CHANGES_REQUESTED review at HEAD
# by either submitted after it) with nothing outstanding, else `hold <reason>`: feedback (pr/N/FEEDBACK.md or --feedback),
# question (pr/N/QUESTION.md, answered or not), not approved; a failed review read prints nothing and exits non-zero.
# Over a fake `gh api --paginate` serving raw GitHub JSON written by scheduler/testdata/g17/gen.py into the scratch folder.
#   sh scheduler/spec_update.test.sh   (make test)
set -u
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_FORGE NOODLEBOT_FORGE_PROFILE NOODLEBOT_FORGE_REPO
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

G=$tmp/G17
data=$G/data
st=$G/state
mkdir -p "$G/bin" "$data" "$st"
export FB_DATA=$data
cat >"$G/bin/gh" <<'EOS'
#!/bin/sh
# fake gh: only `gh api --paginate repos/o/r/pulls/N/reviews`, served from $FB_DATA; it fails while $FB_DATA/fail exists.
[ "$1" = api ] && [ "$2" = --paginate ] && [ $# -eq 3 ] || { echo "fake gh: unexpected: $*" >&2; exit 2; }
case $3 in
repos/o/r/pulls/*/reviews) ;;
*) echo "fake gh: unexpected path $3" >&2; exit 2 ;;
esac
[ -f "$FB_DATA/fail" ] && { echo "fake gh: HTTP 502" >&2; exit 1; }
f=$(echo "${3#repos/o/r/}" | tr / -)
if [ -f "$FB_DATA/$f.json" ]; then cat "$FB_DATA/$f.json"; else echo '[]'; fi
EOS
chmod +x "$G/bin/gh"
export PATH=$G/bin:$PATH
export GH_TOKEN=fake

OWN='owner:User:OWNER'
REV='rev-app[bot]:Bot:NONE'
OTHERBOT='other-app[bot]:Bot:NONE'
OTHERUSER='bob:User:CONTRIBUTOR'
T1=2026-11-09T10:00:01Z T2=2026-11-09T10:00:02Z T3=2026-11-09T10:00:03Z T4=2026-11-09T10:00:04Z
# rv N ID STATE COMMIT USER TIME: one review of PR N ("h<N>" is its head)
rv() { python3 -I "$src/testdata/g17/gen.py" "$data" "$@" || { echo "FAIL: fixture writer failed: $*"; fails=$((fails + 1)); }; }
# chk LABEL WANT N [OPTION...]: `check N h<N>` prints exactly WANT
chk() {
	c_l=$1; c_w=$2; c_n=$3; shift 3
	c_got=$(python3 -I "$src/spec_update.py" --repo o/r --state "$st" --owner owner "$@" check "$c_n" "h$c_n" 2>/dev/null)
	if [ "$c_got" = "$c_w" ]; then pass "$c_l"; else fail "$c_l (wanted '$c_w', got '$c_got')"; fi
}
RVO='--reviewer rev-app[bot]'

# --- G17-AC-1: the approval at the head
rv 1 101 APPROVED h1 "$OWN" $T1
chk "G17-AC-1: an APPROVED review at the head by the owner gives update" update 1
rv 2 201 APPROVED h2 "$REV" $T1
chk "G17-AC-1: an APPROVED review at the head by the reviewer login (--reviewer) gives update" update 2 $RVO
chk "G17-AC-1: the reviewer's approval without --reviewer is a hold" 'hold not approved' 2
chk "G17-AC-1: the reviewer's approval with --reviewer naming another login is a hold" 'hold not approved' 2 --reviewer 'other-app[bot]'
rv 3 301 APPROVED oldhead "$OWN" $T1
chk "G17-AC-1: an APPROVED review at an older head is a hold" 'hold not approved' 3
rv 4 401 APPROVED h4 "$OTHERUSER" $T1
chk "G17-AC-1: an APPROVED review at the head by another user is a hold" 'hold not approved' 4 $RVO
rv 5 501 APPROVED h5 "$OTHERBOT" $T1
chk "G17-AC-1: an APPROVED review at the head by another bot is a hold" 'hold not approved' 5 $RVO
chk "G17-AC-1: a PR with no review at all is a hold" 'hold not approved' 6
rv 7 701 COMMENTED h7 "$OWN" $T1
rv 7 702 CHANGES_REQUESTED h7 "$OWN" $T2
chk "G17-AC-1: reviews at the head that are not an approval are a hold" 'hold not approved' 7
rv 8 801 APPROVED h8 "$OWN" $T1
rv 8 802 CHANGES_REQUESTED h8 "$OWN" $T2
chk "G17-AC-1: an owner approval followed by an owner CHANGES_REQUESTED at the head is a hold" 'hold not approved' 8 $RVO
rv 9 901 APPROVED h9 "$OWN" $T1
rv 9 902 CHANGES_REQUESTED h9 "$REV" $T2
chk "G17-AC-1: an owner approval followed by a reviewer CHANGES_REQUESTED at the head is a hold" 'hold not approved' 9 $RVO
rv 10 1001 APPROVED h10 "$REV" $T1
rv 10 1002 CHANGES_REQUESTED h10 "$REV" $T2
chk "G17-AC-1: a reviewer approval followed by a reviewer CHANGES_REQUESTED at the head is a hold" 'hold not approved' 10 $RVO
rv 11 1101 APPROVED h11 "$REV" $T1
rv 11 1102 CHANGES_REQUESTED h11 "$OWN" $T2
chk "G17-AC-1: a reviewer approval followed by an owner CHANGES_REQUESTED at the head is a hold" 'hold not approved' 11 $RVO
rv 12 1201 CHANGES_REQUESTED h12 "$OWN" $T1
rv 12 1202 APPROVED h12 "$OWN" $T2
chk "G17-AC-1: a CHANGES_REQUESTED at the head before the approval does not hold" update 12
# reviews are ordered by submitted_at, not by their place in the answer
rv 13 1301 APPROVED h13 "$OWN" $T2
rv 13 1302 CHANGES_REQUESTED h13 "$OWN" $T1
chk "G17-AC-1: a CHANGES_REQUESTED submitted before the approval does not hold, whatever its place in the answer" update 13
rv 17 1701 CHANGES_REQUESTED h17 "$OWN" $T2
rv 17 1702 APPROVED h17 "$OWN" $T1
chk "G17-AC-1: a CHANGES_REQUESTED submitted after the approval holds, whatever its place in the answer" 'hold not approved' 17
rv 14 1401 APPROVED h14 "$OWN" $T1
rv 14 1402 CHANGES_REQUESTED oldhead "$OWN" $T2
chk "G17-AC-1: a CHANGES_REQUESTED at an older head after the approval does not hold" update 14
rv 15 1501 APPROVED h15 "$OWN" $T1
rv 15 1502 CHANGES_REQUESTED h15 "$OWN" $T2
rv 15 1503 APPROVED h15 "$OWN" $T3
chk "G17-AC-1: an approval after the CHANGES_REQUESTED at the head gives update" update 15
rv 16 1601 APPROVED h16 "$OWN" $T1
rv 16 1602 CHANGES_REQUESTED h16 "$OTHERUSER" $T2
chk "G17-AC-1: a CHANGES_REQUESTED at the head by another user does not hold" update 16 $RVO
rv 18 1801 APPROVED h18 'rev-app[bot]:User:NONE' $T1
chk "G17-AC-1: an APPROVED review at the head by a User whose login is the reviewer's is a hold" 'hold not approved' 18 $RVO
rv 19 1901 APPROVED h19 'owner:Bot:NONE' $T1
chk "G17-AC-1: an APPROVED review at the head by a Bot whose login is the owner's is a hold" 'hold not approved' 19 $RVO

# --- G17-AC-2: with an approval at the head, what is outstanding holds, and the reason is named
mkdir -p "$st/pr/1"
: >"$st/pr/1/FEEDBACK.md"
chk "G17-AC-2: a pending FEEDBACK.md holds with the reason feedback" 'hold feedback' 1
rm -f "$st/pr/1/FEEDBACK.md"
chk "G17-AC-2: the --feedback flag holds with the reason feedback" 'hold feedback' 1 --feedback
chk "G17-AC-2: control, with nothing outstanding the approved PR gives update" update 1
: >"$st/pr/1/QUESTION.md"
chk "G17-AC-2: a QUESTION.md holds with the reason question" 'hold question' 1
: >"$st/pr/1/ANSWER.md"
chk "G17-AC-2: an answered QUESTION.md holds with the reason question" 'hold question' 1

# a failed review read: nothing on stdout, a non-zero exit (control: the same call without the failure gives update)
: >"$data/fail"
out=$(python3 -I "$src/spec_update.py" --repo o/r --state "$st" --owner owner check 2 h2 2>/dev/null) && rc=0 || rc=$?
rm -f "$data/fail"
ctl=$(python3 -I "$src/spec_update.py" --repo o/r --state "$st" --owner owner --reviewer 'rev-app[bot]' check 2 h2 2>/dev/null)
if [ -z "$out" ] && [ "$rc" -ne 0 ] && [ "$ctl" = update ]; then pass "G17-AC-2: a failed review read prints nothing and exits non-zero"
else fail "G17-AC-2: a failed review read prints nothing and exits non-zero (stdout '$out', exit $rc, control '$ctl')"; fi

if [ "$fails" -ne 0 ]; then echo "$fails failed"; exit 1; fi
echo "all passed"
