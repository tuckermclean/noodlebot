#!/bin/sh
# Tests scheduler/preempt.py pick (T09 change 1, T09-AC-1): from candidates on stdin (a unit's state folder and its
# profile, tab separated) it prints the state folder of the session to pause, or nothing, and exits 0. The youngest
# candidate has the latest session.pid mtime (a tie goes to the later folder path); a candidate paused in the current
# window (paused.last after the profile's five_hour resetsAt - 18000 when usage.json reads a resetsAt later than now,
# else less than 18000 s before now) is skipped when another is not, is printed when it is the only candidate, and
# nothing is printed when several were all paused in the window. Every case is offline and runs no process but
# preempt.py.
#   sh scheduler/preempt.test.sh   (make test)
# Scratch: $tmp/T09.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
t9=$tmp/T09
mkdir -p "$t9"
NOW=1000000
WIN=18000
n=0

# newcase: a fresh state root $root (the --state-root) and a case counter folder.
newcase() { n=$((n + 1)); root=$t9/c$n; mkdir -p "$root"; rm -f "$root/usage.json"; }
# cand NAME MTIME [PAUSED_LAST]: the state folder $root/NAME with a session.pid of that mtime and a paused.last.
cand() {
    mkdir -p "$root/$1"
    : >"$root/$1/session.pid"
    touch -d "@$2" "$root/$1/session.pid"
    if [ $# -ge 3 ]; then echo "$3" >"$root/$1/paused.last"; fi
}
# usage PROFILE RESETSAT [PROFILE RESETSAT ...]: usage.json with each profile's five_hour window.
usage() {
    {
        printf '{"updated": %s, "windows": {}, "profiles": {' "$NOW"
        sep=
        while [ $# -ge 2 ]; do
            printf '%s"%s": {"windows": {"five_hour": {"resetsAt": %s, "utilization": 0.5, "status": "allowed", "observed": %s}}, "samples5h": []}' \
                "$sep" "$1" "$2" "$NOW"
            sep=", "
            shift 2
        done
        printf '}}\n'
    } >"$root/usage.json"
}
# pick NAME:PROFILE ...: the candidates in that order on stdin; sets $out and $rc.
pick() {
    : >"$root/in"
    for c in "$@"; do printf '%s\t%s\n' "$root/${c%%:*}" "${c#*:}" >>"$root/in"; done
    out=$(python3 -I "$src/preempt.py" pick --state-root "$root" --now "$NOW" <"$root/in" 2>"$root/err")
    rc=$?
}
# expect LABEL WANT: WANT is a candidate name or "" (nothing printed); the exit status is 0.
expect() {
    if [ -n "$2" ]; then want=$root/$2; else want=; fi
    if [ "$rc" = 0 ] && [ "$out" = "$want" ]; then pass "$1"
    else fail "$1 (want '$want', got '$out', exit $rc: $(head -c 200 "$root/err" 2>/dev/null | tr '\n' ' '))"; fi
}

if [ -f "$src/preempt.py" ]; then pass "T09-AC-1 scheduler/preempt.py exists"; else fail "T09-AC-1 scheduler/preempt.py exists"; fi

R=$((NOW + 3600))   # a reset later than now; its window opened at R - 18000 = NOW - 14400
S=$((R - WIN))

# youngest wins, whatever the input order
newcase; cand a 1000; cand b 3000; cand c 2000
pick a:anthropic b:anthropic c:anthropic; expect "T09-AC-1 youngest session.pid wins" b
pick c:anthropic b:anthropic a:anthropic; expect "T09-AC-1 youngest wins in another input order" b
pick a:anthropic; expect "T09-AC-1 a single unpaused candidate is printed" a

# a tie goes to the later folder path, in either input order
newcase; cand a 2000; cand b 2000
pick a:anthropic b:anthropic; expect "T09-AC-1 tie goes to the later path (a, b)" b
pick b:anthropic a:anthropic; expect "T09-AC-1 tie goes to the later path (b, a)" b
newcase; cand n1 5000; cand n2 4000; cand n3 5000
pick n3:anthropic n1:anthropic n2:anthropic; expect "T09-AC-1 tie of the youngest two goes to the later path" n3

# a candidate paused in the current window is skipped when another is not: with a reading
newcase; usage anthropic "$R"; cand a 1000; cand b 3000 $((S + 1))
pick a:anthropic b:anthropic; expect "T09-AC-1 youngest paused after resetsAt-18000 is skipped (reading)" a
newcase; usage anthropic "$R"; cand a 1000; cand b 3000 $((NOW - 100))
pick b:anthropic a:anthropic; expect "T09-AC-1 youngest paused a moment ago is skipped (reading)" a
# without a reading: paused less than 18000 s before now
newcase; cand a 1000; cand b 3000 $((NOW - 17999))
pick a:anthropic b:anthropic; expect "T09-AC-1 youngest paused 17999 s ago is skipped (no reading)" a
newcase; cand a 1000; cand b 3000 $((NOW - 1000))
pick a:anthropic b:anthropic; expect "T09-AC-1 youngest paused 1000 s ago is skipped (no reading)" a
# the skipped one is never chosen over an older unpaused one, even when the oldest is the only unpaused
newcase; cand a 1000; cand b 3000 $((NOW - 50)); cand c 2000 $((NOW - 50))
pick a:anthropic b:anthropic c:anthropic; expect "T09-AC-1 the one unpaused candidate of three is printed" a
# among several unpaused, the youngest of them
newcase; cand a 1000; cand b 3000 $((NOW - 50)); cand c 2000; cand d 1500
pick a:anthropic b:anthropic c:anthropic d:anthropic; expect "T09-AC-1 youngest of the unpaused candidates is printed" c

# the only candidate is printed even when paused in the window
newcase; usage anthropic "$R"; cand a 1000 $((NOW - 100))
pick a:anthropic; expect "T09-AC-1 the only candidate, paused in the window, is printed (reading)" a
newcase; cand a 1000 $((NOW - 100))
pick a:anthropic; expect "T09-AC-1 the only candidate, paused in the window, is printed (no reading)" a

# a last pause in an earlier window is eligible: with a reading (before resetsAt - 18000)
newcase; usage anthropic "$R"; cand a 1000; cand b 3000 $((S - 1))
pick a:anthropic b:anthropic; expect "T09-AC-1 youngest paused before resetsAt-18000 is eligible and printed" b
newcase; usage anthropic "$R"; cand a 1000; cand b 3000 "$S"
pick a:anthropic b:anthropic; expect "T09-AC-1 youngest paused exactly at resetsAt-18000 is eligible" b
# a pause long ago with a reading when the window had not begun: several candidates, none in window
newcase; usage anthropic "$R"; cand a 1000 $((S - 500)); cand b 3000 $((S - 1))
pick a:anthropic b:anthropic; expect "T09-AC-1 all paused in earlier windows: the youngest is printed" b
# without a reading: 18000 s or more ago
newcase; cand a 1000; cand b 3000 $((NOW - WIN))
pick a:anthropic b:anthropic; expect "T09-AC-1 youngest paused exactly 18000 s ago is eligible (no reading)" b
newcase; cand a 1000; cand b 3000 $((NOW - WIN - 1))
pick a:anthropic b:anthropic; expect "T09-AC-1 youngest paused 18001 s ago is eligible (no reading)" b

# several candidates all paused in the window: nothing, exit 0
newcase; usage anthropic "$R"; cand a 1000 $((NOW - 200)); cand b 3000 $((S + 1)); cand c 2000 $((NOW - 100))
pick a:anthropic b:anthropic c:anthropic; expect "T09-AC-1 several all paused in the window print nothing (reading)" ""
newcase; cand a 1000 $((NOW - 200)); cand b 3000 $((NOW - 17000))
pick a:anthropic b:anthropic; expect "T09-AC-1 several all paused in the window print nothing (no reading)" ""
if [ -z "$out" ]; then pass "T09-AC-1 nothing printed means an empty output"; else fail "T09-AC-1 nothing printed means an empty output (got '$out')"; fi

# no candidates: nothing, exit 0
newcase
pick; expect "T09-AC-1 no candidate prints nothing" ""
newcase; usage anthropic "$R"
pick; expect "T09-AC-1 no candidate prints nothing (with a usage.json)" ""

# a resetsAt that is not later than now counts as no reading
newcase; usage anthropic $((NOW - 1000)); cand a 1000; cand b 3000 $((NOW - 18500))
pick a:anthropic b:anthropic; expect "T09-AC-1 a past resetsAt is no reading: paused 18500 s ago is eligible" b
newcase; usage anthropic $((NOW - 1000)); cand a 1000; cand b 3000 $((NOW - 17000))
pick a:anthropic b:anthropic; expect "T09-AC-1 a past resetsAt is no reading: paused 17000 s ago is skipped" a
newcase; usage anthropic "$NOW"; cand a 1000; cand b 3000 $((NOW - 17000))
pick a:anthropic b:anthropic; expect "T09-AC-1 resetsAt equal to now is no reading: paused 17000 s ago is skipped" a

# the reading is the candidate's own profile's
newcase; usage p1 "$R"; cand a 1000; cand b 3000 $((NOW - 17000))
pick a:p1 b:p2; expect "T09-AC-1 another profile's reading is not used: p2 has none, paused 17000 s ago is skipped" a
newcase; usage p1 "$R" p2 $((NOW + 600)); cand a 1000 $((NOW - 100)); cand b 3000 $((NOW - 1000))
# p2's window began at NOW+600-18000: b's pause is in it; a (p1) was paused in its window too: nothing
pick a:p1 b:p2; expect "T09-AC-1 each candidate is judged by its own profile (both in window)" ""
newcase; usage p1 "$R" p2 $((NOW + 600)); cand a 1000 $((S - 1)); cand b 3000 $((NOW - 1000))
pick a:p1 b:p2; expect "T09-AC-1 each candidate is judged by its own profile (a eligible, b in window)" a
newcase; usage p1 "$R" p2 $((NOW + 600)); cand a 1000 $((NOW - 1000)); cand b 3000 $((NOW + 600 - WIN - 1))
pick a:p1 b:p2; expect "T09-AC-1 each candidate is judged by its own profile (b eligible, a in window)" b

# a candidate with no paused.last was never paused; the output is exactly one line holding the folder
newcase; cand a 1000 $((NOW - 100)); cand b 3000
pick a:anthropic b:anthropic
lines=$(printf '%s\n' "$out" | grep -c .)
if [ "$out" = "$root/b" ] && [ "$lines" = 1 ] && [ "$rc" = 0 ]; then pass "T09-AC-1 a candidate without paused.last is eligible; one line printed"
else fail "T09-AC-1 a candidate without paused.last is eligible; one line printed (got '$out', exit $rc)"; fi

# without --now, the clock is the real one
newcase; cand a 1000; cand b 3000 "$(date +%s)"
printf '%s\t%s\n%s\t%s\n' "$root/a" anthropic "$root/b" anthropic >"$root/in"
out=$(python3 -I "$src/preempt.py" pick --state-root "$root" <"$root/in" 2>"$root/err"); rc=$?
expect "T09-AC-1 without --now a pause just now is in the window" a

if [ "$fails" -gt 0 ]; then echo "$fails check(s) failed"; exit 1; fi
echo "all passed"
