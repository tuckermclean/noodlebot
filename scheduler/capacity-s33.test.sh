#!/bin/sh
# S33-AC-6: capacity.py's session count (MAX_SESSIONS) does not count, against its own pool, a unit whose live session has an
# unfinished role request: <unit>/roles/<n>/request.json with no result.json beside it. The request's result makes it count again.
# The spend exposure of its claim is unchanged. The interface is capacity.test.sh's (its header); the helpers are capacity-s19's.
#   sh scheduler/capacity-s33.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S33-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
pids=
cleanup() {
	for p in $pids; do kill "$p" 2>/dev/null; done   # the pids of the stand-in sessions this file started
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
unset NOODLEBOT_DATA NOODLEBOT_VERSION SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS SCHED_MAX SCHED_START_GAP \
	USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN USAGE_PROBE USAGE_PROBE_AGE USAGE_PROBE_EVERY \
	METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD MAX_SESSIONS COOLDOWN

home=$tmp/home
mkdir -p "$home/.config/noodlebot/profiles" "$tmp/bin"
cat >"$tmp/bin/run-session.sh" <<'SH'
#!/bin/sh
trap 'kill "$c" 2>/dev/null; exit 0' TERM INT
sleep 600 & c=$!
wait "$c"
SH
printf 'stand-in\n' >"$tmp/key"
printf 'stand-in\n' >"$home/.config/noodlebot/oauth-token"
T=$(date +%s)
prof() { n=$1; shift; printf '%s\n' "$@" >"$home/.config/noodlebot/profiles/$n"; }
prof one AUTH=api-key "TOKEN_FILE=$tmp/key" MAX_SESSIONS=1
prof other AUTH=api-key "TOKEN_FILE=$tmp/key" MAX_SESSIONS=1
prof paid AUTH=api-key "TOKEN_FILE=$tmp/key" MAX_SESSIONS=1 METERED=1 SPEND_LIMIT_USD=1.5 SPEND_RESERVE_USD=1 SPEND_UNKNOWN_USD=0.25

cap() {
	_cd=$1 _cn=$2
	shift 2
	out=$(NOODLEBOT_DATA=$_cd HOME=$home SCHED_START_GAP=60 python3 -I "$src/capacity.py" --now "$_cn" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
isnone() { case $out in none | none:*) return 0 ;; esac; return 1; }
capreason() { isnone && case $out in *"session cap"*) return 0 ;; esac; return 1; }
unit() { mkdir -p "$1/state/$2/$3/$4" && printf '%s' "$1/state/$2/$3/$4"; }
sess() { mkdir -p "$1/state/$2/$3/$4" && printf '%s\n' "$5" >"$1/state/$2/$3/$4/profile" && printf '%s' "$1/state/$2/$3/$4"; }
live() {
	sh "$tmp/bin/run-session.sh" &
	lastpid=$!
	pids="$pids $lastpid"
	printf '%s\n' "$lastpid" >"$1/session.pid"
	wait_until 5 grep -q run-session.sh "/proc/$lastpid/cmdline"
}
# request <unit> <n> [result] : roles/<n>/ with prompt.md and request.json, and a result.json when asked
request() {
	mkdir -p "$1/roles/$2" && printf 'the prompt\n' >"$1/roles/$2/prompt.md" &&
		printf '{"id": %s, "role": "tester", "rung": 1, "agent": "noodlebot:tester", "guard": "tester"}\n' "$2" >"$1/roles/$2/request.json"
	if [ "${3:-}" = result ]; then printf '{"outcome": "ended", "report": "", "routes": []}\n' >"$1/roles/$2/result.json"; fi
}

echo "== S33-AC-6: a session with an unfinished role request is not counted against its own pool"
# one live session A01 on a MAX_SESSIONS=1 pool; another key selects
r1=$tmp/r1
A=$(sess "$r1" a node A01 one) && live "$A"
O=$(unit "$r1" a node O)
cap "$r1" "$T" select --profiles one --claim "$O"
if capreason; then pass "S33-AC-6: MAX_SESSIONS=1, one live session and no request: refused, session cap (control)"
else fail "S33-AC-6: control: one live session at MAX_SESSIONS=1 and no request (out [$out], err [$err])"; fi
request "$A" 1
cap "$r1" "$T" select --profiles one --claim "$O"
if [ "$out" = one ]; then pass "S33-AC-6: the same session with roles/1/request.json and no result.json is not counted: the pool is selected"
else fail "S33-AC-6: a live session with an unfinished role request counted against its own pool's cap (out [$out], err [$err])"; fi
printf '{"outcome": "ended", "report": "", "routes": []}\n' >"$A/roles/1/result.json"
cap "$r1" "$T" select --profiles one --claim "$O"
if capreason; then pass "S33-AC-6: once roles/1/result.json exists the session counts again: refused, session cap"
else fail "S33-AC-6: a live session whose role request has a result is not counted (out [$out])"; fi

# a request with a result from the start still counts
r2=$tmp/r2
A=$(sess "$r2" a node A01 one) && live "$A"
O=$(unit "$r2" a node O)
request "$A" 1 result
cap "$r2" "$T" select --profiles one --claim "$O"
if capreason; then pass "S33-AC-6: a request that has a result from the start does not exempt the session"
else fail "S33-AC-6: a finished role request exempted its session (out [$out])"; fi

# one unfinished request among finished ones exempts; a roles/<n> with only a prompt.md (no request.json) does not
r3=$tmp/r3
A=$(sess "$r3" a node A01 one) && live "$A"
O=$(unit "$r3" a node O)
request "$A" 1 result
mkdir -p "$A/roles/2" && printf 'the prompt\n' >"$A/roles/2/prompt.md"
cap "$r3" "$T" select --profiles one --claim "$O"
if capreason; then pass "S33-AC-6: roles/2 with only a prompt.md (no request.json) does not exempt the session"
else fail "S33-AC-6: a roles folder with no request.json exempted its session (out [$out])"; fi
request "$A" 3
cap "$r3" "$T" select --profiles one --claim "$O"
if [ "$out" = one ]; then pass "S33-AC-6: one unfinished request (roles/3) among finished ones exempts the session"
else fail "S33-AC-6: an unfinished request beside a finished one did not exempt its session (out [$out], err [$err])"; fi

# the exemption is for the session's own pool: a request under pool one changes nothing for pool other
r4=$tmp/r4
A=$(sess "$r4" a node A01 one) && live "$A"
B=$(sess "$r4" a node B01 other) && live "$B"
O=$(unit "$r4" a node O)
request "$A" 1
cap "$r4" "$T" select --profiles other --claim "$O"
if capreason; then pass "S33-AC-6: A01's unfinished request (pool one) does not change pool other's count: B01 still counts, refused"
else fail "S33-AC-6: a request under pool one changed pool other's count (out [$out])"; fi
cap "$r4" "$T" select --profiles one --claim "$O"
if [ "$out" = one ]; then pass "S33-AC-6: ... and pool one is selected (A01 is its only session)"
else fail "S33-AC-6: pool one with A01's unfinished request (out [$out], err [$err])"; fi

# the claim: the unit's own claim, its session started, is not counted for another key while its request is unfinished
r5=$tmp/r5
A=$(unit "$r5" a node A01)
cap "$r5" "$T" select --profiles one --claim "$A"
live "$A"
O=$(unit "$r5" a node O)
cap "$r5" "$T" select --profiles one --claim "$O"
if capreason; then pass "S33-AC-6: A01's claim with its live session (no request) counts for another key: refused (control)"
else fail "S33-AC-6: control: a claim with a live session at MAX_SESSIONS=1 (out [$out])"; fi
request "$A" 1
cap "$r5" "$T" select --profiles one --claim "$O"
if [ "$out" = one ]; then pass "S33-AC-6: A01's claim with its live session and an unfinished request is not counted: selected"
else fail "S33-AC-6: a claim whose unit has an unfinished role request counted against the cap (out [$out], err [$err])"; fi

echo "== S33-AC-6: the spend exposure still counts"
# a metered pool: A01's claim reserves 1.00 of the 1.50 budget; with its request unfinished the cap does not hold it, the budget does
r6=$tmp/r6
A=$(unit "$r6" a node A01)
cap "$r6" "$T" select --profiles paid --claim "$A"
live "$A"
request "$A" 1
O=$(unit "$r6" a node O)
cap "$r6" "$T" select --profiles paid --claim "$O"
if isnone && case $out in *"admission budget"*) true ;; *) false ;; esac && case $out in *"session cap"*) false ;; *) true ;; esac
then pass "S33-AC-6: metered pool: the exempted unit's reservation still counts (refused on the admission budget, not the session cap)"
else fail "S33-AC-6: metered pool with an unfinished request: want a refusal on the admission budget alone (out [$out], err [$err])"; fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S33 capacity checks"
