#!/bin/sh
# S57 slice 1 (S57-AC-2, and S57-AC-1's replay through the reader): Claude's current usage event (rate_limit_event, both
# windows in unifiedWindows, its time in the top-level written_at) reaches the pool that ran the session, the built-in
# anthropic one and a named Claude profile, with each window's utilization, reset and observation, before the next
# admission check. Each window alone holds at high usage and admits at low usage; an event without a window gives that
# window no new observation. The fixtures are in testdata/s57/ (its README says what each one changes); usage.py and
# capacity.py run with --now just after the event, and the logs' mtimes are the real clock's, so that a reading dated by
# its log's mtime shows. Every check prints PASS or FAIL on a line of its own, and the file runs to its end.
#   sh scheduler/usage-s57.test.sh   (make test)
set -u
export PYTHONDONTWRITEBYTECODE=1   # python3 -I ignores it, so every call here passes -B too
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S57-usage.XXXXXX") && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
unset NOODLEBOT_DATA NOODLEBOT_VERSION SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS SCHED_MAX SCHED_START_GAP \
	USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN USAGE_PROBE USAGE_PROBE_AGE USAGE_PROBE_EVERY   # the caller's settings change no result
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

fx=$src/testdata/s57
W=1798403676            # current.jsonl's written_at, 2026-12-27T20:34:36.219Z, in whole seconds
now=$((W + 60))         # the admission check, a minute after it
later=$((W + 660))      # and a minute after the *-later.jsonl events
r5=1798407000 r7=1798502400
T=$(date +%s)

home=$tmp/home
mkdir -p "$home/.config/noodlebot/profiles"
printf 'stand-in\n' >"$home/.config/noodlebot/oauth-token"
printf 'AUTH=oauth\n' >"$home/.config/noodlebot/profiles/claude2"   # a named Claude pool: no BASE_URL, no HARNESS

# log <data root> <ID> <profile> <seconds the log's mtime is before the clock> <fixture...>: a session folder of the
# profile, whose raw log is an init line and the fixtures' events.
log() {
	_d=$1/state/r/node/$2 _p=$3 _age=$4
	shift 4
	mkdir -p "$_d"
	printf '%s\n' "$_p" >"$_d/profile"
	printf '{"type":"system","subtype":"init","session_id":"s57"}\n' >"$_d/session.jsonl"
	for _f in "$@"; do cat "$fx/$_f.jsonl" >>"$_d/session.jsonl"; done
	touch -d "@$((T - _age))" "$_d/session.jsonl"
}
# usage <data root> <now> <profile>: usage.py over the root's state with the weekly pace on; its line in $out.
usage() { out=$(HOME=$home SCHED_PROFILE=$3 USAGE_7D_PACE=1 python3 -I -B "$src/usage.py" --state-root "$1/state" --now "$2" 2>&1); }
# admit <data root> <now> <profile>: capacity.py's admission of a new session on the profile, the weekly pace on; in $out
# the profile's name, or "none: " and the reasons.
admit() {
	mkdir -p "$1/state/x/node/N-$3"
	out=$(NOODLEBOT_DATA=$1 HOME=$home SCHED_START_GAP=60 USAGE_7D_PACE=1 python3 -I -B "$src/capacity.py" --now "$2" \
		select --profiles "$3" --claim "$1/state/x/node/N-$3" 2>&1)
}
# win <usage.json or capacities.json> <profile> <window>: "<utilization>|<resetsAt>|<observed>", observed as milliseconds
# from current.jsonl's written_at (0 is that time to the millisecond); "absent" when the window cannot be read.
win() {
	python3 -I -B -c '
import json, sys
try:
    w = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]["windows"][sys.argv[3]]
    print("%s|%s|%d" % (w["utilization"], w["resetsAt"], round((w["observed"] - 1798403676.219) * 1000)))
except Exception:
    print("absent")
' "$1" "$2" "$3"
}
# is <got> <want> <text>: one check of a window's reading.
is() { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3: got $1, want $2 (utilization|resetsAt|ms from written_at)"; fi; }
# held <text of the window's own hold> <text of the other window's>: $out is a refusal for the first and not the second.
held() {
	case $out in none:* | hold:*) ;; *) return 1 ;; esac
	case $out in *"$2"*) return 1 ;; *"$1"*) return 0 ;; esac
	return 1
}
H5='5-hour window projected' H7='7-day window'

echo "== S57-AC-2: the event's time is its written_at"
log "$tmp/t" E anthropic 60 current
t=$(python3 -I -B "$src/harness.py" events --no-write "$tmp/t/state/r/node/E" 2>/dev/null | python3 -I -B -c '
import json, sys
print([e.get("t") for e in map(json.loads, sys.stdin) if e.get("type") == "usage"])')
if [ "$t" = "['2026-12-27T20:34:36.219Z']" ]; then
	pass "S57-AC-2: the usage event of the current format carries its written_at, verbatim"
else fail "S57-AC-2: the usage event of the current format carries t $t, want its written_at ['2026-12-27T20:34:36.219Z']"; fi

for p in anthropic claude2; do
	if [ "$p" = anthropic ]; then o=claude2; else o=anthropic; fi
	echo "== S57-AC-1/S57-AC-2: $p: the current format gives both windows, and low usage admits"
	r=$tmp/low-$p
	log "$r" A "$p" 60 current
	admit "$r" "$now" "$p"   # the first reader of the log: nothing has read it before this admission check
	if [ "$out" = "$p" ]; then pass "S57-AC-2: $p: both windows low: admitted"; else fail "S57-AC-2: $p: both windows low, not admitted: $out"; fi
	is "$(win "$r/state/capacities.json" "$p" five_hour)" "0.28|$r5|0" "S57-AC-2: $p: the admission check has the 5-hour window, observed at written_at"
	is "$(win "$r/state/capacities.json" "$p" seven_day)" "0.15|$r7|0" "S57-AC-2: $p: the admission check has the 7-day window, observed at written_at"
	usage "$r" "$now" "$p"
	case $out in open:*) pass "S57-AC-2: $p: usage.py is open on both windows low" ;; *) fail "S57-AC-2: $p: usage.py on both windows low: $out" ;; esac
	is "$(win "$r/state/usage.json" "$p" five_hour)" "0.28|$r5|0" "S57-AC-1: $p: usage.json has the 5-hour window, observed at written_at"
	is "$(win "$r/state/usage.json" "$p" seven_day)" "0.15|$r7|0" "S57-AC-1: $p: usage.json has the 7-day window, observed at written_at"

	echo "== S57-AC-2: $p: each window alone holds at high usage, and only its own pool"
	for c in five seven; do
		if [ "$c" = five ]; then own=$H5 not=$H7; else own=$H7 not=$H5; fi
		r=$tmp/$c-$p
		log "$r" A "$p" 60 "high-$c"
		log "$r" B "$o" 60 current
		admit "$r" "$now" "$p"
		if held "$own" "$not"; then pass "S57-AC-2: $p: high-$c alone refuses the admission"; else fail "S57-AC-2: $p: high-$c alone: $out"; fi
		admit "$r" "$now" "$o"
		if [ "$out" = "$o" ]; then pass "S57-AC-2: $p's high-$c does not hold $o"; else fail "S57-AC-2: $p's high-$c reached $o: $out"; fi
		usage "$r" "$now" "$p"
		if held "$own" "$not"; then pass "S57-AC-2: $p: high-$c alone holds in usage.py"; else fail "S57-AC-2: $p: high-$c alone in usage.py: $out"; fi
	done
done

echo "== S57-AC-2: the latest written_at decides the admission, not the log written to last"
r=$tmp/order
log "$r" OLD anthropic 60 high-both-earlier   # its session went on after the reading: the later mtime
log "$r" NEW anthropic 600 current
admit "$r" "$now" anthropic
if [ "$out" = anthropic ]; then
	pass "S57-AC-2: a low reading written 30 minutes after a high one admits, although the high one's log has the later mtime"
else fail "S57-AC-2: an earlier high reading outranked a low one written 30 minutes after it: $out"; fi

echo "== S57-AC-2: an event without a window gives that window no new observation, and its last reading still holds"
r=$tmp/no-seven
log "$r" A anthropic 60 high-seven five-only-later
admit "$r" "$later" anthropic
if held "$H7" "$H5"; then pass "S57-AC-2: no 7-day window in the last event: its last reading still holds"; else fail "S57-AC-2: no 7-day window in the last event: $out"; fi
is "$(win "$r/state/capacities.json" anthropic five_hour)" "0.3|$r5|600000" "S57-AC-2: the 5-hour window of that event is its new observation"
is "$(win "$r/state/capacities.json" anthropic seven_day)" "0.97|$r7|0" "S57-AC-2: the 7-day window it omits keeps its value and its observation"
r=$tmp/no-five
log "$r" A anthropic 60 high-five seven-only-later
admit "$r" "$later" anthropic
if held "$H5" "$H7"; then pass "S57-AC-2: no 5-hour window in the last event: its last reading still holds"; else fail "S57-AC-2: no 5-hour window in the last event: $out"; fi
is "$(win "$r/state/capacities.json" anthropic seven_day)" "0.16|$r7|600000" "S57-AC-2: the 7-day window of that event is its new observation"
is "$(win "$r/state/capacities.json" anthropic five_hour)" "0.85|$r5|0" "S57-AC-2: the 5-hour window it omits keeps its value and its observation"

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all usage S57 checks"
