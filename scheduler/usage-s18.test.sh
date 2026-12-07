#!/bin/sh
# S18 inference profiles (slice 2): usage.py keeps the plan's state per profile, merges only the selected profile's
# session readings (with no setting every reading merges as today), counts an unprofiled session as anthropic, and
# attributes each reading to the attempt whose start event is the latest at or before it. Covers S18-AC-5, S18-AC-9
# and S18-AC-10. Every state is a scratch tree under $tmp/S18; each missing piece is a FAIL line of its own, and the
# file runs to its end whatever is missing.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
unset SCHED_PROFILE SCHED_HARNESS USAGE_7D_PACE USAGE_7D_MARGIN USAGE_5H_LIMIT
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
w=$tmp/S18
mkdir -p "$w" || exit 1
now=1800000000
# r5a is 1 h into the five-hour window; r5b 2 h in; r7 4 of 7 days into the week.
r5a=$((now + 4 * 3600)) r5b=$((now + 3 * 3600)) r5c=$((now + 2 * 3600)) r5d=$((now + 5 * 3600)) r7=$((now + 3 * 86400))

# run <state root> <profile or ""> <now> [env assignment...]: usage.py over the root; output in $out, status in $rc.
run() {
	_r=$1 _p=$2 _n=$3; shift 3
	if [ -n "$_p" ]; then
		out=$(env "$@" SCHED_PROFILE="$_p" python3 -I "$src/usage.py" --state-root "$_r" --now "$_n" 2>&1)
	else
		out=$(env -u SCHED_PROFILE "$@" python3 -I "$src/usage.py" --state-root "$_r" --now "$_n" 2>&1)
	fi
	rc=$?
}
reset() { rm -rf "$1" && mkdir -p "$1"; }
# field <root> <python expression on d>: one value from usage.json (empty when it cannot be read).
field() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$1/usage.json" "$2" 2>/dev/null; }
five() { field "$1" "'' if not d.get('windows',{}).get('five_hour') else d['windows']['five_hour'].get('utilization')"; }
five_at() { field "$1" "'' if not d.get('windows',{}).get('five_hour') else d['windows']['five_hour'].get('resetsAt')"; }
seven() { field "$1" "'' if not d.get('windows',{}).get('seven_day') else d['windows']['seven_day'].get('utilization')"; }
hold() { field "$1" "d.get('hold')"; }
# jhas <root> window|sample <reset>: usage.json still holds that window or that 5-hour sample somewhere (a profile
# entry's, not only the selected profile's top-level view).
jhas() {
	python3 -I -c '
import json, sys
kind, reset = sys.argv[2], int(sys.argv[3])
try:
    d = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(1)
def walk(x):
    if isinstance(x, dict):
        if kind == "window":
            for v in x.values():
                if isinstance(v, dict) and v.get("resetsAt") == reset:
                    return True
        return any(walk(v) for v in x.values())
    if isinstance(x, list):
        if kind == "sample":
            for v in x:
                if isinstance(v, list) and len(v) >= 3 and v[2] == reset:
                    return True
        return any(walk(v) for v in x)
    return False
sys.exit(0 if walk(d) else 1)' "$1/usage.json" "$2" "$3"
}
# attempt <state dir> <profile>: run-session.sh's "<time> <profile>" record and the raw log's size at that attempt's
# start (profiles.pos), so a reader pairs each start line with the attempt that wrote it.
attempt() {
	mkdir -p "$1" || return 1
	sz=$(cat "$1/session.jsonl" 2>/dev/null | wc -c | tr -dc '0-9')
	[ -n "$sz" ] || sz=0
	printf '%s %s\n' "$now" "$2" >>"$1/profiles"
	printf '%s\n' "$sz" >>"$1/profiles.pos"
}
# raw_start <state dir> <session id>: the CLI's init line, which the backend translates to a start event.
raw_start() { printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$2" >>"$1/session.jsonl"; }
# raw_usage <state dir> <5h util> <5h reset> <7d util> <7d reset> [5h status] [7d status]: one rate_limit_event.
raw_usage() {
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"%s"},"seven_day":{"utilization":%s,"resetsAt":%s,"status":"%s"}}}}\n' \
		"$2" "$3" "${6:-allowed}" "$4" "$5" "${7:-allowed}" >>"$1/session.jsonl"
}
# session <repo tree> <ID> <profile or "">: a node session dir with its raw log.
sessdir() { echo "$1/$2/node/$3"; }
profile_file() { printf '%s\n' "$2" >"$1/profile"; }

echo "== S18-AC-5: with SCHED_PROFILE=deepseek only the deepseek sessions' readings merge; no setting merges all"
root=$w/ac5
reset "$root"
ds=$(sessdir "$root" a X01)
attempt "$ds" deepseek; raw_start "$ds" sid-a; raw_usage "$ds" 0.20 "$r5b" 0.40 "$r7"; profile_file "$ds" deepseek
an=$(sessdir "$root" b X01)
attempt "$an" anthropic; raw_start "$an" sid-b; raw_usage "$an" 0.60 "$r5a" 0.35 "$r7"; profile_file "$an" anthropic
run "$root" deepseek "$now"
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^open:'; then pass "S18-AC-5: a deepseek run with only deepseek's light reading is open"; else fail "S18-AC-5: deepseek run: rc $rc: $out"; fi
if [ "$(five "$root")" = 0.2 ] && [ "$(five_at "$root")" = "$r5b" ]; then pass "S18-AC-5: SCHED_PROFILE=deepseek merges only the deepseek session's reading (0.20 at its own reset, not the Claude session's 0.60)"; else fail "S18-AC-5: deepseek view five_hour: $(five "$root") at $(five_at "$root") (want 0.2 at $r5b)"; fi
if [ "$(seven "$root")" = 0.4 ]; then pass "S18-AC-5: SCHED_PROFILE=deepseek merges the deepseek session's 7-day reading too"; else fail "S18-AC-5: deepseek view seven_day: $(seven "$root") (want 0.4)"; fi
run "$root" "" "$now"
if [ "$(five "$root")" = 0.6 ] && [ "$(five_at "$root")" = "$r5a" ] && [ "$(seven "$root")" = 0.4 ]; then pass "S18-AC-5: with no setting every reading merges as today (the Claude window and the deepseek session's 7-day reading)"; else fail "S18-AC-5: no setting view: five_hour $(five "$root") at $(five_at "$root") seven_day $(seven "$root") (want 0.6 at $r5a, 0.4)"; fi
run "$root" anthropic "$now"
if [ "$(five "$root")" = 0.6 ] && [ "$(five_at "$root")" = "$r5a" ]; then pass "S18-AC-1/S18-AC-5: SCHED_PROFILE=anthropic behaves as today (every reading merges)"; else fail "S18-AC-1/S18-AC-5: anthropic view five_hour: $(five "$root") at $(five_at "$root") (want 0.6 at $r5a)"; fi

echo "== S18-AC-5: a rejected or stale Claude window does not hold a deepseek run"
root=$w/ac5r
reset "$root"
ds=$(sessdir "$root" a X01)
attempt "$ds" deepseek; raw_start "$ds" sid-a; raw_usage "$ds" 0.10 "$r5a" 0.20 "$r7"
an=$(sessdir "$root" b X01)
attempt "$an" anthropic; raw_start "$an" sid-b; raw_usage "$an" 1.0 "$r5a" 0.30 "$r7" rejected; profile_file "$an" anthropic
run "$root" deepseek "$now"
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^open:' && [ "$(hold "$root")" = False ]; then
	pass "S18-AC-5: a rejected Claude window does not hold the deepseek run"
else fail "S18-AC-5: deepseek run held by a Claude rejection: rc $rc: $out"; fi
if [ "$(five "$root")" = 0.1 ]; then pass "S18-AC-5: the deepseek view is its own reading, not the rejected Claude window's"; else fail "S18-AC-5: deepseek view five_hour: $(five "$root") (want 0.1)"; fi
run "$root" "" "$now"
if printf '%s' "$out" | grep -q '^hold: five-hour window rejected'; then pass "S18-AC-5: with no setting the rejected Claude window holds as today"; else fail "S18-AC-5: no setting with a rejected Claude window: $out"; fi
# A stale Claude window is past its reset: it does not hold the deepseek run (and never holds today either).
root=$w/ac5s
reset "$root"
an=$(sessdir "$root" b X01)
attempt "$an" anthropic; raw_start "$an" sid-b; raw_usage "$an" 0.99 "$((now - 60))" 0.30 "$r7" rejected; profile_file "$an" anthropic
run "$root" deepseek "$now"
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^open:' && [ "$(hold "$root")" = False ]; then
	pass "S18-AC-5: a stale Claude window does not hold the deepseek run"
else fail "S18-AC-5: deepseek run held by a stale Claude window: rc $rc: $out"; fi

echo "== S18-AC-5: an unprofiled session counts as anthropic"
root=$w/unprof
reset "$root"
# No profile file and no profiles record, and its start has no attempt: the session is anthropic's.
unp=$(sessdir "$root" c Z01)
mkdir -p "$unp"; raw_start "$unp" sid-u; raw_usage "$unp" 0.20 "$r5a" 0.30 "$r7" rejected
run "$root" deepseek "$now"
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^open:' && [ -z "$(five "$root")" ]; then
	pass "S18-AC-5: an unprofiled session's reading does not reach the deepseek run"
else fail "S18-AC-5: deepseek run over an unprofiled session: rc $rc: $out (five_hour $(five "$root"))"; fi
run "$root" "" "$now"
if printf '%s' "$out" | grep -q '^hold: five-hour window rejected'; then pass "S18-AC-5: with no setting the unprofiled session counts as anthropic and its rejection holds"; else fail "S18-AC-5: no setting over an unprofiled session: $out"; fi
run "$root" anthropic "$now"
if [ "$(five "$root")" = 0.2 ]; then pass "S18-AC-5: an unprofiled session counts as anthropic under SCHED_PROFILE=anthropic too"; else fail "S18-AC-5: anthropic view over an unprofiled session: $(five "$root") (want 0.2)"; fi

echo "== S18-AC-9: a persisted rejected or pace-held Claude window does not hold a deepseek run, and its entry survives"
root=$w/persist
reset "$root"
an=$(sessdir "$root" b X01)
attempt "$an" anthropic; raw_start "$an" sid-b; raw_usage "$an" 1.0 "$r5a" 0.30 "$r7" rejected; profile_file "$an" anthropic
run "$root" "" "$now"
if printf '%s' "$out" | grep -q '^hold: five-hour window rejected' && [ "$(five "$root")" = 1.0 ]; then
	pass "S18-AC-9: the Claude run persists a rejected five-hour window"
else fail "S18-AC-9: the Claude rejected run: $out (five_hour $(five "$root"))"; fi
run "$root" deepseek "$now"
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^open:' && [ "$(hold "$root")" = False ] && [ -z "$(five "$root")" ]; then
	pass "S18-AC-9: a persisted rejected Claude window does not hold the deepseek run (the top-level view is deepseek's, empty)"
else fail "S18-AC-9: deepseek held by the persisted Claude rejection: rc $rc: $out (five_hour $(five "$root"))"; fi
if jhas "$root" window "$r5a"; then pass "S18-AC-9: the deepseek run does not overwrite Claude's persisted window"; else fail "S18-AC-9: Claude's persisted window is gone after the deepseek run"; fi
run "$root" "" "$now"
if printf '%s' "$out" | grep -q '^hold: five-hour window rejected' && [ "$(five "$root")" = 1.0 ]; then
	pass "S18-AC-9: with no setting the persisted Claude rejection holds again"
else fail "S18-AC-9: the Claude entry did not survive the deepseek run: $out (five_hour $(five "$root"))"; fi
# The pace hold is soft but it is still a hold; it belongs to Claude's entry and must not hold the deepseek run.
root=$w/pace
reset "$root"
an=$(sessdir "$root" b X01)
attempt "$an" anthropic; raw_start "$an" sid-b; raw_usage "$an" 0.05 "$r5a" 0.75 "$r7"; profile_file "$an" anthropic
run "$root" "" "$now" USAGE_7D_PACE=1
if printf '%s' "$out" | grep -q '^hold: 7-day window 75% used at 57% of the week'; then pass "S18-AC-9: the Claude run persists a pace hold"; else fail "S18-AC-9: the Claude pace run: $out"; fi
run "$root" deepseek "$now" USAGE_7D_PACE=1
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^open:' && [ "$(hold "$root")" = False ]; then
	pass "S18-AC-9: a persisted pace-held Claude window does not hold the deepseek run"
else fail "S18-AC-9: deepseek held by the persisted Claude pace: rc $rc: $out"; fi
run "$root" "" "$now" USAGE_7D_PACE=1
if printf '%s' "$out" | grep -q '^hold: 7-day window 75% used at 57% of the week'; then pass "S18-AC-9: with no setting the persisted pace hold is back"; else fail "S18-AC-9: the Claude pace entry did not survive: $out"; fi

echo "== S18-AC-9: each profile's windows, samples and holds stay in their own entry"
root=$w/entries
reset "$root"
# Claude's five-hour window resets later (r5d) than deepseek's (r5c): with no setting the merge shows Claude's, with
# deepseek selected it shows deepseek's own.
an=$(sessdir "$root" a X01)
attempt "$an" anthropic; raw_start "$an" sid-a; raw_usage "$an" 0.30 "$r5d" 0.40 "$r7"; profile_file "$an" anthropic
ds=$(sessdir "$root" b X01)
attempt "$ds" deepseek; raw_start "$ds" sid-b; raw_usage "$ds" 0.50 "$r5c" 0.35 "$r7"; profile_file "$ds" deepseek
run "$root" deepseek "$now"
if [ "$(five "$root")" = 0.5 ] && [ "$(five_at "$root")" = "$r5c" ]; then pass "S18-AC-9: the deepseek view is deepseek's own window"; else fail "S18-AC-9: deepseek view: $(five "$root") at $(five_at "$root") (want 0.5 at $r5c)"; fi
if jhas "$root" sample "$r5c"; then pass "S18-AC-9: the deepseek run keeps its own 5-hour sample"; else fail "S18-AC-9: no deepseek 5-hour sample in usage.json"; fi
run "$root" "" "$now"
if [ "$(five "$root")" = 0.3 ] && [ "$(five_at "$root")" = "$r5d" ]; then pass "S18-AC-9: with no setting the top-level view merges every reading (Claude's later window wins)"; else fail "S18-AC-9: no-setting view: $(five "$root") at $(five_at "$root") (want 0.3 at $r5d)"; fi
if jhas "$root" window "$r5c" && jhas "$root" window "$r5d"; then pass "S18-AC-9: usage.json keeps both profiles' five-hour windows"; else fail "S18-AC-9: a profile's window is missing from usage.json"; fi
if jhas "$root" sample "$r5d"; then pass "S18-AC-9: the Claude run keeps its own 5-hour sample"; else fail "S18-AC-9: no Claude 5-hour sample in usage.json"; fi
# The logs go away (a fresh start truncates them): each entry's persisted readings still stand.
rm -rf "$root/a" "$root/b"
run "$root" deepseek "$now"
if [ "$(five "$root")" = 0.5 ] && [ "$(five_at "$root")" = "$r5c" ]; then pass "S18-AC-9: the deepseek entry keeps its persisted windows after its log is gone"; else fail "S18-AC-9: deepseek persisted view: $(five "$root") (want 0.5)"; fi
run "$root" "" "$now"
if [ "$(five "$root")" = 0.3 ] && [ "$(five_at "$root")" = "$r5d" ]; then pass "S18-AC-9: the Claude entry keeps its persisted windows after its log is gone"; else fail "S18-AC-9: Claude persisted view: $(five "$root") (want 0.3)"; fi

echo "== S18-AC-10: a reading belongs to the latest start at or before it, and a reused state folder is not re-attributed"
root=$w/attr
reset "$root"
d=$(sessdir "$root" a X01)
attempt "$d" deepseek; raw_start "$d" sid-old; raw_usage "$d" 0.20 "$r5a" 0.30 "$r7"
attempt "$d" anthropic; raw_start "$d" sid-new; raw_usage "$d" 0.60 "$r5a" 0.35 "$r7"
profile_file "$d" anthropic
run "$root" deepseek "$now"
if [ "$(five "$root")" = 0.2 ] && [ "$(seven "$root")" = 0.3 ]; then
	pass "S18-AC-10: two starts in one log: each reading belongs to its start's profile, and the current profile file does not re-attribute the older attempt"
else fail "S18-AC-10: deepseek view of the two-attempt log: five_hour $(five "$root") seven_day $(seven "$root") (want 0.2 0.3)"; fi
run "$root" "" "$now"
if [ "$(five "$root")" = 0.6 ]; then pass "S18-AC-10: with no setting the resumed log's later reading merges as today (0.60)"; else fail "S18-AC-10: no-setting view of the two-attempt log: $(five "$root") (want 0.6)"; fi
run "$root" anthropic "$now"
if [ "$(five "$root")" = 0.6 ]; then pass "S18-AC-10: SCHED_PROFILE=anthropic merges the resumed log as today"; else fail "S18-AC-10: anthropic view of the two-attempt log: $(five "$root") (want 0.6)"; fi
# A reused state folder's older attempt keeps its profile and its persisted readings.
rm -f "$d/session.jsonl"
run "$root" deepseek "$now"
if [ "$(five "$root")" = 0.2 ]; then pass "S18-AC-10: a reused state folder's older attempt keeps its persisted deepseek reading"; else fail "S18-AC-10: deepseek persisted view of the old attempt: $(five "$root") (want 0.2)"; fi
# A reading before any start belongs to the session's profile file (else anthropic).
root=$w/prestart
reset "$root"
d=$(sessdir "$root" a X01)
mkdir -p "$d"; raw_usage "$d" 0.70 "$r5a" 0.30 "$r7"
attempt "$d" deepseek; raw_start "$d" sid-late; raw_usage "$d" 0.10 "$r5a" 0.20 "$r7"
profile_file "$d" anthropic
run "$root" deepseek "$now"
if [ "$(five "$root")" = 0.1 ]; then pass "S18-AC-10: a reading before the first start is the profile file's (anthropic), so the deepseek view holds only the post-start reading"; else fail "S18-AC-10: deepseek view of the pre-start reading: $(five "$root") (want 0.1)"; fi
run "$root" "" "$now"
if [ "$(five "$root")" = 0.7 ]; then pass "S18-AC-10: with no setting the pre-start reading merges as today"; else fail "S18-AC-10: no-setting view of the pre-start reading: $(five "$root") (want 0.7)"; fi

echo "== T01 with no setting: the existing single-account behavior is unchanged"
root=$w/t01
reset "$root"
ev1=$(sessdir "$root" a X01)
attempt "$ev1" anthropic; raw_start "$ev1" sid-1; raw_usage "$ev1" 0.40 "$r5a" 0.30 "$r7"; profile_file "$ev1" anthropic
run "$root" "" "$now"
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q '^hold: 5-hour window projected'; then pass "T01: with no setting the 5-hour projection still holds"; else fail "T01: no-setting projection: rc $rc: $out"; fi
if [ "$(field "$root" "len(d.get('samples5h') or [])")" -ge 1 ] 2>/dev/null; then pass "T01: with no setting usage.json keeps the 5-hour samples"; else fail "T01: no-setting samples: $(field "$root" "d.get('samples5h')")"; fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S18 usage checks"
