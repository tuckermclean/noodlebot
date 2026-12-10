#!/bin/sh
# S19 slice C rework (S19-AC-4): a resume replaces the session it resumes, so capacity.py's session count does not count a live
# session whose unit folder IS the claim key against its own profile. Without this a session idle by the usage limit on a profile
# with MAX_SESSIONS=1 is refused by its own count, stopped and restarted fresh on the same profile (its conversation lost).
#   select --profiles P --claim K   K's own live session (K/session.pid, a live run-session.sh, profile file P) is not counted: a
#                                   resume under K replaces it, a launch under K has none; the other live sessions of P (any
#                                   other folder) and the pending claims of other keys count as before, in the pid scan and in
#                                   the claims; --priority changes none of it (it never passes the session cap).
# A launch under a key that is no unit folder (the throttle, probe and pickup keys) never has a live session at its key, so nothing
# there changes. The interface is capacity.test.sh's (its header). Every check prints PASS or FAIL on a line of its own.
#   sh scheduler/capacity-s19.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S19-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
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
prof two AUTH=api-key "TOKEN_FILE=$tmp/key" MAX_SESSIONS=2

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

echo "== S19-AC-4: a resume under MAX_SESSIONS does not count its own session"
# one live session K on a MAX_SESSIONS=1 profile
r1=$tmp/r1
K=$(sess "$r1" a node K one) && live "$K"
O=$(unit "$r1" a node O)
cap "$r1" "$T" select --profiles one --claim "$K"
if [ "$out" = one ]; then pass "S19-AC-4: MAX_SESSIONS=1, one live session whose folder is the claim key: the profile is selected (a resume replaces it)"
else fail "S19-AC-4: MAX_SESSIONS=1, the key's own live session counted against its profile (out [$out], err [$err])"; fi
r1b=$tmp/r1b
K=$(sess "$r1b" a node K one) && live "$K"
O=$(unit "$r1b" a node O)
cap "$r1b" "$T" select --profiles one --claim "$O"
if capreason; then pass "S19-AC-4: ... the same live session counts against a claim under another key: refused, session cap"
else fail "S19-AC-4: another key's selection with one live session under MAX_SESSIONS=1 (out [$out])"; fi
r1c=$tmp/r1c
K=$(sess "$r1c" a node K one) && live "$K"
cap "$r1c" "$T" select --profiles one --priority --claim "$K"
if [ "$out" = one ]; then pass "S19-AC-4: --priority under the key's own folder: selected as well"
else fail "S19-AC-4: --priority under the key's own live session (out [$out], err [$err])"; fi
r1d=$tmp/r1d
K=$(sess "$r1d" a node K one) && live "$K"
O=$(unit "$r1d" a node O)
cap "$r1d" "$T" select --profiles one --priority --claim "$O"
if capreason; then pass "S19-AC-4: --priority under another key: still refused by the session cap"
else fail "S19-AC-4: --priority under another key with one live session under MAX_SESSIONS=1 (out [$out])"; fi

# others always count: two live sessions on a MAX_SESSIONS=1 profile, the key is one of them
r2=$tmp/r2
K=$(sess "$r2" a node K one) && live "$K"
M=$(sess "$r2" b node M one) && live "$M"
cap "$r2" "$T" select --profiles one --claim "$K"
if capreason; then pass "S19-AC-4: another live session of the profile (other repository) still counts: K's selection is refused at MAX_SESSIONS=1"
else fail "S19-AC-4: K's selection with another live session at the cap (out [$out])"; fi
# MAX_SESSIONS=2: K and M live: K's own does not count, M's does: one running, selected
r3=$tmp/r3
K=$(sess "$r3" a node K two) && live "$K"
M=$(sess "$r3" b node M two) && live "$M"
cap "$r3" "$T" select --profiles two --claim "$K"
if [ "$out" = two ]; then pass "S19-AC-4: MAX_SESSIONS=2, live K and M: K's selection counts M only (one running): selected"
else fail "S19-AC-4: MAX_SESSIONS=2, K's selection with live K and M (out [$out], err [$err])"; fi
r3b=$tmp/r3b
K=$(sess "$r3b" a node K two) && live "$K"
M=$(sess "$r3b" b node M two) && live "$M"
O=$(unit "$r3b" a node O)
cap "$r3b" "$T" select --profiles two --claim "$O"
if capreason; then pass "S19-AC-4: ... a third key's selection counts both live sessions: refused at MAX_SESSIONS=2"
else fail "S19-AC-4: a third key at MAX_SESSIONS=2 with two live sessions (out [$out])"; fi

# the claims: K's claim, its session started (the pid names a live session; the folder has no profile file here, so only the
# claims count it), is not counted against K's own selection and counts once for another key's
r4=$tmp/r4
K=$(unit "$r4" a node K)
cap "$r4" "$T" select --profiles two --claim "$K"
live "$K"
O=$(unit "$r4" a node O)
cap "$r4" "$T" select --profiles two --claim "$O"
if [ "$out" = two ]; then pass "S19-AC-4: K's claim with its live session counts once for another key: MAX_SESSIONS=2 admits it (not twice)"
else fail "S19-AC-4: K's claim and live session counted twice for another key (out [$out], err [$err])"; fi
r5=$tmp/r5
K=$(unit "$r5" a node K)
cap "$r5" "$T" select --profiles one --claim "$K"
live "$K"
cap "$r5" "$T" select --profiles one --claim "$K"
if [ "$out" = one ]; then pass "S19-AC-4: K's own claim with its live session (no profile file) is not counted against K's selection"
else fail "S19-AC-4: K's own claim with its live session counted against its selection (out [$out], err [$err])"; fi
r5b=$tmp/r5b
K=$(unit "$r5b" a node K)
cap "$r5b" "$T" select --profiles one --claim "$K"
live "$K"
O=$(unit "$r5b" a node O)
cap "$r5b" "$T" select --profiles one --claim "$O"
if capreason; then pass "S19-AC-4: ... and the same claim counts for another key at MAX_SESSIONS=1: refused"
else fail "S19-AC-4: another key with K's claim and live session at MAX_SESSIONS=1 (out [$out])"; fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S19 capacity checks"
