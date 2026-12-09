#!/bin/sh
# T06 slice S1 (T06-AC-1, T06-AC-2): usage.py's current reading of a window is its latest observation among the readings
# with the window's latest resetsAt, not its highest utilization; usage.json keeps each window's observed time; the holds
# and the projection use the current reading. An observation is the reading event's own time when it has one, else its
# session log's mtime; readings that share an observation are ordered by their position in the log. The logs carry mtimes
# set with touch -d, relative to the clock at the start, so no case depends on when it runs. Every check prints PASS or
# FAIL on a line of its own, and the file runs to its end whatever is missing.
#   sh scheduler/usage-t06.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/T06-usage.XXXXXX") && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
unset SCHED_PROFILE SCHED_HARNESS USAGE_7D_PACE USAGE_7D_MARGIN USAGE_5H_LIMIT   # the caller's settings change no result
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

T=$(date +%s)   # usage.py reads the logs whose mtime is within seven days of the clock, so every time is relative to it
now=$T
r5=$((T + 4 * 3600)) r7=$((T + 3 * 86400)) r5old=$((T - 3600))   # the 5-hour window began an hour ago; r5old is the reset before it

# iso <epoch>: the UTC time in the form a raw log's timestamp has.
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
# rel <epoch>: a time as its offset from the clock at the start (T-600 is ten minutes before it), or none: the messages
# read the same on any day.
rel() {
	case $1 in
	'' | *[!0-9]*) echo none ;;
	*) d=$(($1 - T)); if [ "$d" -ge 0 ]; then echo "T+$d"; else echo "T$d"; fi ;;
	esac
}
# ev <log> <5h util> <5h resetsAt> [5h status] [own time, epoch]: appends one rate_limit_event. The 7-day window is allowed
# at 30 % and resets at $r7. With an own time the event carries it as its timestamp.
ev() {
	mkdir -p "$(dirname "$1")"
	if [ -n "${5:-}" ]; then ts=",\"timestamp\":\"$(iso "$5")\""; else ts=""; fi
	printf '{"type":"rate_limit_event"%s,"rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"%s"},"seven_day":{"utilization":0.30,"resetsAt":%s,"status":"allowed"}}}}\n' \
		"$ts" "$2" "$3" "${4:-allowed}" "$r7" >>"$1"
}
# at <log> <epoch>: sets the log's mtime, the observation of a reading that has no own time.
at() { touch -d "@$2" "$1"; }
# run <state root> <now>: usage.py over the root; its output in $out and its status in $rc.
run() { out=$(python3 -I "$src/usage.py" --state-root "$1" --now "$2" 2>&1); rc=$?; }
# fresh <dir>: an empty folder under $tmp (the guard keeps it to a path this file made).
fresh() { case $1 in "$tmp"/?*) rm -rf "$1" ;; esac; mkdir -p "$1"; }
# uget <state root> <window> <key>: one field of a window in usage.json, as text (empty when it cannot be read);
# observed as whole seconds.
uget() {
	python3 -I -c '
import json, sys
try:
    w = json.load(open(sys.argv[1]))["windows"][sys.argv[2]]
    v = w[sys.argv[3]]
    if sys.argv[3] == "observed":
        print(int(round(float(v))))
    elif isinstance(v, float):
        print(round(v, 4))
    else:
        print(v)
except Exception:
    print("")
' "$1/usage.json" "$2" "$3"
}
# top <state root> <key>: one top-level field of usage.json, as text (empty when it cannot be read).
top() {
	python3 -I -c '
import json, sys
try:
    v = json.load(open(sys.argv[1]))[sys.argv[2]]
    print(round(v, 4) if isinstance(v, float) else v)
except Exception:
    print("")
' "$1/usage.json" "$2"
}
# below <value> <limit>: success when <value> is a number below <limit>.
below() {
	python3 -I -c '
import sys
try:
    sys.exit(0 if float(sys.argv[1]) < float(sys.argv[2]) else 1)
except ValueError:
    sys.exit(1)
' "$1" "$2"
}

echo "== T06-AC-1: the latest observation wins, not the highest utilization"
root=$tmp/c1; fresh "$root"
ev "$root/o/node/OLD/session.jsonl" 0.80 $r5; at "$root/o/node/OLD/session.jsonl" $((T - 2400))
ev "$root/n/node/NEW/session.jsonl" 0.05 $r5; at "$root/n/node/NEW/session.jsonl" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ]; then
	pass "T06-AC-1: a newer log's lower reading (0.05, same reset) is the current one; the older log's 0.80 does not win"
else fail "T06-AC-1: a newer log's lower reading lost to an older log's high one (rc $rc, five_hour utilization $(uget "$root" five_hour utilization), want 0.05): $out"; fi
if [ "$(rel "$(uget "$root" five_hour observed)")" = T-600 ]; then
	pass "T06-AC-2: usage.json keeps the current reading's observed (the newer log's mtime)"
else fail "T06-AC-2: usage.json observed of the current reading is $(rel "$(uget "$root" five_hour observed)"), want T-600 (the newer log's mtime)"; fi
if printf '%s' "$out" | grep -q '^open:' && [ "$(top "$root" hold)" = False ]; then
	pass "T06-AC-2: the hold is computed from the current reading: open, no hold"
else fail "T06-AC-2: the hold came from the older log's reading: $out"; fi
if below "$(top "$root" projected5h)" 0.9; then
	pass "T06-AC-2: the 5-hour projection is computed from the current reading (below the 90 % limit)"
else fail "T06-AC-2: the 5-hour projection came from the older log's reading: $(top "$root" projected5h)"; fi

echo "== T06-AC-1: the current reading carries its own status"
root=$tmp/c2; fresh "$root"
ev "$root/o/node/OLD/session.jsonl" 1.00 $r5 rejected; at "$root/o/node/OLD/session.jsonl" $((T - 2400))
ev "$root/n/node/NEW/session.jsonl" 0.02 $r5 allowed; at "$root/n/node/NEW/session.jsonl" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour status)" = allowed ] && printf '%s' "$out" | grep -q '^open:'; then
	pass "T06-AC-1: a newer allowed 0.02 at the same reset replaces an older log's rejected 1.00, status included: open"
else fail "T06-AC-1: the older log's rejected status still holds (five_hour status $(uget "$root" five_hour status)): $out"; fi

echo "== T06-AC-1: a later reading in the same log, lower and with the same reset, is the current one"
root=$tmp/c3; fresh "$root"
f=$root/s/node/S1/session.jsonl
ev "$f" 0.80 $r5; ev "$f" 0.05 $r5; at "$f" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ] && printf '%s' "$out" | grep -q '^open:'; then
	pass "T06-AC-1: a reset that does not move resetsAt shows: the later 0.05 in the same log is the current one"
else fail "T06-AC-1: the later lower reading of the same log lost to its earlier high one (five_hour utilization $(uget "$root" five_hour utilization), want 0.05): $out"; fi
root=$tmp/c4; fresh "$root"
f=$root/s/node/S1/session.jsonl
ev "$f" 1.00 $r5 rejected; ev "$f" 0.02 $r5 allowed; at "$f" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour status)" = allowed ] && printf '%s' "$out" | grep -q '^open:'; then
	pass "T06-AC-1: the later reading's status is the current one: a rejected 1.00 then an allowed 0.02 in one log is open"
else fail "T06-AC-1: an earlier rejected status in the same log still holds (five_hour status $(uget "$root" five_hour status)): $out"; fi

echo "== T06-AC-1: a reading of an older reset is ignored, even when it is the newest observation"
root=$tmp/c5; fresh "$root"
ev "$root/p/node/P1/session.jsonl" 0.05 $r5; at "$root/p/node/P1/session.jsonl" $((T - 1800))
ev "$root/q/node/Q1/session.jsonl" 0.95 $r5old; at "$root/q/node/Q1/session.jsonl" $((T - 300))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour resetsAt)" = "$r5" ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ]; then
	pass "T06-AC-1: the newest log's reading of the previous reset (0.95) is ignored: the window keeps its reset and the 0.05"
else fail "T06-AC-1: a reading of an older reset was taken (reset $(rel "$(uget "$root" five_hour resetsAt)"), utilization $(uget "$root" five_hour utilization), want the window's own reset and 0.05): $out"; fi

echo "== T06-AC-1: a reading event with its own time is compared by that time"
root=$tmp/c6; fresh "$root"
f=$root/x/node/X1/session.jsonl
# The first line is the later observation (20 min ago); the second, written after it, has the earlier own time (50 min ago).
ev "$f" 0.05 $r5 allowed $((T - 1200)); ev "$f" 0.80 $r5 allowed $((T - 3000)); at "$f" $((T - 300))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ]; then
	pass "T06-AC-1: the reading with the later own time (0.05) is current, although the 0.80 with the earlier own time comes after it in the log"
else fail "T06-AC-1: a reading event's own time was not used (five_hour utilization $(uget "$root" five_hour utilization), want 0.05): $out"; fi
root=$tmp/c7; fresh "$root"
ev "$root/p/node/P1/session.jsonl" 0.60 $r5; at "$root/p/node/P1/session.jsonl" $((T - 900))
ev "$root/q/node/Q1/session.jsonl" 0.05 $r5 allowed $((T - 1200)); at "$root/q/node/Q1/session.jsonl" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.6 ]; then
	pass "T06-AC-1: a reading with an own time (20 min ago) is compared by that time, not by its log's mtime (10 min ago): the 0.6 observed 15 min ago is current"
else fail "T06-AC-1: the own time of a reading was replaced by its log's mtime (five_hour utilization $(uget "$root" five_hour utilization), want 0.6): $out"; fi

echo "== T06-AC-1: with equal times the higher utilization wins"
root=$tmp/c8a; fresh "$root"
ev "$root/e/node/E1/session.jsonl" 0.60 $r5; at "$root/e/node/E1/session.jsonl" $((T - 900))
ev "$root/f/node/F1/session.jsonl" 0.05 $r5; at "$root/f/node/F1/session.jsonl" $((T - 900))
run "$root" $now
ra=$(uget "$root" five_hour utilization)
root=$tmp/c8b; fresh "$root"
ev "$root/e/node/E1/session.jsonl" 0.05 $r5; at "$root/e/node/E1/session.jsonl" $((T - 900))
ev "$root/f/node/F1/session.jsonl" 0.60 $r5; at "$root/f/node/F1/session.jsonl" $((T - 900))
run "$root" $now
rb=$(uget "$root" five_hour utilization)
if [ "$ra" = 0.6 ] && [ "$rb" = 0.6 ]; then
	pass "T06-AC-1: two readings with the same mtime and reset: 0.6 is current whichever log holds it"
else fail "T06-AC-1: equal times did not give the higher utilization (0.6 in one log: $ra; in the other: $rb)"; fi

echo "== T06-AC-1: a re-read old log does not re-assert its high reading over a newer one"
root=$tmp/c9; fresh "$root"
ev "$root/o/node/OLD/session.jsonl" 0.80 $r5; at "$root/o/node/OLD/session.jsonl" $((T - 2400))
run "$root" $now
ev "$root/n/node/NEW/session.jsonl" 0.05 $r5; at "$root/n/node/NEW/session.jsonl" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ]; then
	pass "T06-AC-1: the newer log's lower reading replaces the older log's 0.80 on the next run"
else fail "T06-AC-1: the older log's 0.80 still holds after a newer lower reading (five_hour utilization $(uget "$root" five_hour utilization), want 0.05): $out"; fi
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ]; then
	pass "T06-AC-1: the old log, read again with the newer one present, does not re-assert its 0.80"
else fail "T06-AC-1: the old log, read again, re-asserted its high reading (five_hour utilization $(uget "$root" five_hour utilization), want 0.05): $out"; fi

echo "== T06-AC-1: a re-read old log does not re-assert its high reading when the newer log is gone"
root=$tmp/c9b; fresh "$root"
ev "$root/o/node/OLD/session.jsonl" 0.80 $r5; at "$root/o/node/OLD/session.jsonl" $((T - 2400))
run "$root" $now
ev "$root/n/node/NEW/session.jsonl" 0.05 $r5; at "$root/n/node/NEW/session.jsonl" $((T - 600))
run "$root" $now
rm -f "$root/n/node/NEW/session.jsonl"
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ] && [ "$(rel "$(uget "$root" five_hour observed)")" = T-600 ] &&
	printf '%s' "$out" | grep -q '^open:'; then
	pass "T06-AC-1: with the newer log gone, the old log read again alone does not replace the kept 0.05 (observed T-600) with its 0.80"
else fail "T06-AC-1: the old log, read again with the newer log gone, re-asserted its high reading (five_hour utilization $(uget "$root" five_hour utilization), observed $(rel "$(uget "$root" five_hour observed)"), want 0.05 at T-600): $out"; fi

echo "== T06-AC-2: usage.json keeps each window's observed"
root=$tmp/c10; fresh "$root"
ev "$root/k/node/K1/session.jsonl" 0.05 $r5; at "$root/k/node/K1/session.jsonl" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(rel "$(uget "$root" five_hour observed)")" = T-600 ] && [ "$(rel "$(uget "$root" seven_day observed)")" = T-600 ]; then
	pass "T06-AC-2: each window keeps its observed: the log's mtime for the 5-hour and for the 7-day window"
else fail "T06-AC-2: observed of the windows (five_hour $(rel "$(uget "$root" five_hour observed)"), seven_day $(rel "$(uget "$root" seven_day observed)"); want T-600 for both): $out"; fi
root=$tmp/c11; fresh "$root"
f=$root/k/node/K1/session.jsonl
ev "$f" 0.05 $r5 allowed $((T - 1200)); at "$f" $((T - 300))
run "$root" $now
if [ $rc = 0 ] && [ "$(rel "$(uget "$root" five_hour observed)")" = T-1200 ]; then
	pass "T06-AC-2: a reading with its own time keeps that time as its observed, not the log's later mtime"
else fail "T06-AC-2: observed of a reading with its own time is $(rel "$(uget "$root" five_hour observed)"), want T-1200 (its own time)"; fi
root=$tmp/c12; fresh "$root"
f=$root/k/node/K1/session.jsonl
ev "$f" 0.05 $r5; at "$f" $((T - 600))
run "$root" $now
rm -f "$f"
run "$root" $now
if [ $rc = 0 ] && [ "$(rel "$(uget "$root" five_hour observed)")" = T-600 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ]; then
	pass "T06-AC-2: usage.json keeps a window's observed after its log is gone, not the time of the run that found it gone"
else fail "T06-AC-2: after its log is gone the window shows observed $(rel "$(uget "$root" five_hour observed)") and utilization $(uget "$root" five_hour utilization), want T-600 and 0.05: $out"; fi

echo "== T06-AC-1: a window an older usage.json kept with no observation ranks below any reading"
# usage.json as it was written before it kept each window's observed: the window has a reset, a utilization and a status.
oldw='{"resetsAt": '$r5', "utilization": 0.80, "status": "allowed"}'
root=$tmp/c13; fresh "$root"
printf '{"updated": %s, "windows": {"five_hour": %s}, "samples5h": [], "profiles": {"anthropic": {"windows": {"five_hour": %s}, "samples5h": []}}}\n' \
	"$T" "$oldw" "$oldw" >"$root/usage.json"
ev "$root/n/node/NEW/session.jsonl" 0.05 $r5; at "$root/n/node/NEW/session.jsonl" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ] && [ "$(rel "$(uget "$root" five_hour observed)")" = T-600 ] &&
	printf '%s' "$out" | grep -q '^open:'; then
	pass "T06-AC-1: a window kept with no observed (an older usage.json) ranks below any reading: the log's 0.05 (observed T-600) replaces its 0.80"
else fail "T06-AC-1: a window with no observed outranked a reading (five_hour utilization $(uget "$root" five_hour utilization), observed $(rel "$(uget "$root" five_hour observed)"), want 0.05 at T-600): $out"; fi
root=$tmp/c13b; fresh "$root"
printf '{"updated": %s, "windows": {"five_hour": %s}, "samples5h": []}\n' "$T" "$oldw" >"$root/usage.json"
ev "$root/n/node/NEW/session.jsonl" 0.05 $r5; at "$root/n/node/NEW/session.jsonl" $((T - 600))
run "$root" $now
if [ $rc = 0 ] && [ "$(uget "$root" five_hour utilization)" = 0.05 ] && [ "$(rel "$(uget "$root" five_hour observed)")" = T-600 ] &&
	printf '%s' "$out" | grep -q '^open:'; then
	pass "T06-AC-1: so does a window of a usage.json from before the profiles (top-level windows, no observed): the log's 0.05 replaces its 0.80"
else fail "T06-AC-1: a window of a pre-profile usage.json with no observed outranked a reading (five_hour utilization $(uget "$root" five_hour utilization), observed $(rel "$(uget "$root" five_hour observed)"), want 0.05 at T-600): $out"; fi

echo "== T06-AC-11: the result event carries cost_basis (reported or unknown)"
# result_of <state dir>: "<cost_basis>|<cost>" of the session's result event, as harness.py events --no-write gives it.
result_of() {
	python3 -I "$src/harness.py" events --no-write "$1" 2>/dev/null | python3 -I -c '
import json, sys
for line in sys.stdin:
    try:
        e = json.loads(line)
    except ValueError:
        continue
    if isinstance(e, dict) and e.get("type") == "result":
        print("%s|%s" % (e.get("cost_basis"), e.get("cost")))
        break
else:
    print("no result")
'
}
cbroot=$tmp/cb; fresh "$cbroot"
d=$cbroot/x/node/X1; mkdir -p "$d"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"cb-1","timestamp":"2026-11-09T09:00:00Z"}' \
	'{"type":"result","subtype":"success","timestamp":"2026-11-09T09:00:10Z","result":"done","total_cost_usd":0.5,"num_turns":2,"is_error":false}' >"$d/session.jsonl"
x=$(result_of "$d")
case $x in reported\|0.5 | unknown\|0.5) pass "T06-AC-11: a result with a numeric cost carries a cost_basis of reported or unknown ($x)" ;;
*) fail "T06-AC-11: the result event carries no cost_basis of reported or unknown (got $x)" ;; esac
d=$cbroot/x/node/X2; mkdir -p "$d"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"cb-2","timestamp":"2026-11-09T09:01:00Z"}' \
	'{"type":"result","subtype":"error_max_turns","timestamp":"2026-11-09T09:01:10Z","result":"stopped","num_turns":40,"is_error":true}' >"$d/session.jsonl"
x=$(result_of "$d")
case $x in reported\|None | unknown\|None) pass "T06-AC-11: a result with no cost carries a cost_basis of reported or unknown, and its cost is null ($x)" ;;
*) fail "T06-AC-11: a result with no cost carries no cost_basis of reported or unknown (got $x)" ;; esac

echo "== T06-AC-11: a numeric cost is reported and no cost is unknown, as the harness translates a result"
d=$cbroot/x/node/X3; mkdir -p "$d"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"cb-3","timestamp":"2026-11-09T09:02:00Z"}' \
	'{"type":"result","subtype":"success","timestamp":"2026-11-09T09:02:10Z","result":"done","total_cost_usd":0.5,"num_turns":2,"is_error":false}' >"$d/session.jsonl"
x=$(result_of "$d")
if [ "$x" = 'reported|0.5' ]; then
	pass "T06-AC-11: a result with a numeric total_cost_usd (0.5) carries cost_basis reported and that cost ($x)"
else fail "T06-AC-11: a result with a numeric cost does not carry cost_basis reported and its cost (got $x, want reported|0.5)"; fi
d=$cbroot/x/node/X4; mkdir -p "$d"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"cb-4","timestamp":"2026-11-09T09:03:00Z"}' \
	'{"type":"result","subtype":"error_max_turns","timestamp":"2026-11-09T09:03:10Z","result":"stopped","num_turns":40,"is_error":true}' >"$d/session.jsonl"
x=$(result_of "$d")
if [ "$x" = 'unknown|None' ]; then
	pass "T06-AC-11: a result with no cost carries cost_basis unknown and a null cost ($x)"
else fail "T06-AC-11: a result with no cost does not carry cost_basis unknown and a null cost (got $x, want unknown|None)"; fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all usage T06 checks"
