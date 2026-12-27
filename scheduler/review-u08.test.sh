#!/bin/bash
# U08-AC-1: the S17 review pass publishes the candidate states it computes, and the report reads them. One real loop on
# the S17 fakes (testdata/lib/loop-s17.sh), SCHED_SCOPE_ISSUES=5, a settle time no run reaches:
#   PR 51 (spec/triage-5-x, in scope)  CI running, later finished: settling
#   PR 52 (spec/triage-5-y, in scope)  settling; its head then moves, after the loop stopped
#   PR 53 (spec/triage-7-x, out of scope)
# THE CONTRACT: state/<name>/review/<N>/candidate is ONE line `<head sha> <state>` (reviewer.py candidates' word
# verbatim), written by rename (a new file over the old, never rewritten in place), never for an out-of-scope PR. The
# report uses it only at the PR's current head (see report-u08.test.sh for the status text).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
unset TMPDIR USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s17.sh"

s17new u8 || { echo "FAIL: setup: u8 run"; exit 1; }
rm -f "$S17/u8/home/.config/noodlebot/units"
A=$(s17branch u8 spec/triage-5-x a.txt 'spec a' 'spec a')
B=$(s17branch u8 spec/triage-5-y b.txt 'spec b' 'spec b')
C=$(s17branch u8 spec/triage-7-x c.txt 'spec c' 'spec c')
[ -n "$A" ] && [ -n "$B" ] && [ -n "$C" ] || { echo "FAIL: setup: branch commits"; exit 1; }
s17pr u8 51 spec/triage-5-x "$A" "$S17_BOT" 1
s17pr u8 52 spec/triage-5-y "$B" "$S17_BOT" 1
s17pr u8 53 spec/triage-7-x "$C" "$S17_BOT" 1
s17ci u8 9001 spec/triage-5-x "$A" in_progress ''
s17ci u8 9002 spec/triage-5-y "$B"
s17ci u8 9003 spec/triage-7-x "$C"

st=$(s17state u8)
is() { [ "$(cat "$st/review/$1/candidate" 2>/dev/null)" = "$2" ]; } # <pr> <line>
one_line() { [ -f "$st/review/$1/candidate" ] && [ "$(wc -l <"$st/review/$1/candidate")" = 1 ]; }

s17loop u8 SCHED_RAMP=0 SCHED_REVIEW_SETTLE=100000 SCHED_SCOPE_ISSUES=5
s17okw u8 "U08-AC-1: the pass publishes '<head> CI running' for an in-scope PR whose CI runs" 8 is 51 "$A CI running"
s17okw u8 "U08-AC-1: and '<head> settling' for an in-scope PR that settles" 8 is 52 "$B settling"
s17ok u8 "U08-AC-1: the snapshot is one line" one_line 52
ln "$st/review/51/candidate" "$S17/u8/witness" 2>/dev/null
s17ci u8 9001 spec/triage-5-x "$A" completed success
s17okw u8 "U08-AC-1: a later pass publishes the new state at the same head" 8 is 51 "$A settling"
s17ok u8 "U08-AC-1: the new state replaced the file by rename (the old file still reads 'CI running')" test "$(cat "$S17/u8/witness" 2>/dev/null)" = "$A CI running"
s17ticks 2 u8 || fail "U08-AC-1: setup: the loop ran 2 more ticks"
s17ok u8 "U08-AC-1: an out-of-scope PR gets no snapshot and no review folder, while the in-scope ones have one" sh -c "[ -f '$st/review/51/candidate' ] && [ -f '$st/review/52/candidate' ] && [ ! -e '$st/review/53' ]"
s17stop u8

# the report reads the published snapshots; PR 52's head has moved since its snapshot was taken
B2=$(s17commit u8 spec/triage-5-y b2.txt 'more' 'more')
s17pr u8 52 spec/triage-5-y "$B2" "$S17_BOT" 1
s17ci u8 9004 spec/triage-5-y "$B2"
sed -i "s/$B/$B2/" "$st/open-prs.tsv"
rm -f "$st/report.json"
env HOME="$S17/u8/home" PATH="$S17/bin:$PATH" NOODLEBOT_DATA="$S17/u8/data" python3 -I "$src/report.py" \
	--repo "fake:$S17/u8/forge" --state "$st" --clone "$S17/u8/data/repos/forge" --owner o >"$S17/u8/report.out" 2>&1
rc=$?
python3 -I - "$S17/u8/forge/issues.json" >"$S17/u8/body" <<'PY'
import json, sys
for i in json.load(open(sys.argv[1], encoding="utf-8")):
    if str(i.get("title", "")).startswith("noodlebot log"):
        print(i.get("body") or "")
PY
shows() { grep -E "PR #$1([^0-9]|\$)" "$S17/u8/body" | grep -F 'waiting for a review' | grep -qF -- "$2"; }
s17ok u8 "U08-AC-1: setup: report.py exits 0 and writes the status body" test "$rc" = 0 -a -s "$S17/u8/body"
s17ok u8 "U08-AC-1: the report shows PR 51's published reason at its current head (settling)" shows 51 settling
s17ok u8 "U08-AC-1: the report ignores PR 52's snapshot of its old head: queued" shows 52 queued

[ "$fails" = 0 ] || { echo "FAIL: $fails check(s) failed"; exit 1; }
echo "PASS: review-u08"
