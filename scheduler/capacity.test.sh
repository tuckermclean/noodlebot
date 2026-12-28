#!/bin/sh
# T06 slice S2 (T06-AC-4, -5, -6, -10, -11, -12, -13, -15): scheduler/capacity.py keeps each profile's capacity record
# (its windows and their observations, availability, cooldown, running sessions and cap, metered spend and unknown
# charges, the admission budget and a provider-reported cap or balance), selects the first eligible profile and claims
# it, counts MAX_SESSIONS across repositories, bounds admission by reservations, fails closed on missing or corrupt
# accounting, and refreshes a balance hold or a cooldown. Every check prints PASS or FAIL on a line of its own, and the
# file runs to its end whatever is missing: a missing capacity.py fails its checks, it never passes them.
#   sh scheduler/capacity.test.sh   (make test)
#
# The interface this file fixes. The spec leaves these details open; the implementer follows them.
#   python3 -I scheduler/capacity.py [--now EPOCH] COMMAND ...    (--now, when given, comes before COMMAND)
#   $NOODLEBOT_DATA/state/capacities.json          {"profiles": {NAME: {...}}}, replaced atomically under a lock
#   $NOODLEBOT_DATA/state/capacities.initialized   the marker, written when the ledger is first created
#   $HOME/.config/noodlebot/profiles/NAME          the S18 profile file; its capacity keys are lines of it: METERED (0 or 1),
#                                                  SPEND_LIMIT_USD, SPEND_UNKNOWN_USD (default 1.00), SPEND_RESERVE_USD
#                                                  (default 1.00), MAX_SESSIONS, COOLDOWN (default 300)
#   $HOME/.config/noodlebot/oauth-token            the credential of the built-in anthropic profile (AUTH=oauth)
#   readings     as usage.py reads them: $NOODLEBOT_DATA/state/REPO/{node,issue,pr,adopt}/ID/session.jsonl, attributed
#                by the folder's profile file (no file: anthropic); USAGE_5H_LIMIT (default 0.90); USAGE_7D_PACE=1
#                turns the 7-day pace hold on, as the loop does
#   live session  the folder's session.pid names a live process whose command line has run-session.sh (turn.py's rule)
#   SCHED_START_GAP  the seconds a claim counts while its folder has no live session pid (these tests set 60)
#   select --profiles A,B,... --claim KEY [--priority]
#                  stdout: the first eligible profile's name, exit 0; else "none: " and the reasons, exit 0. A selection
#                  claims the profile under KEY (the unit's folder) and, when metered, reserves SPEND_RESERVE_USD. KEY's
#                  session.pid, once it names a live session, makes that session count instead of the claim.
#   release --profile P --claim KEY
#                  drops the claim and its reservation (a failed turn or start): no charge.
#   settle --profile P --claim KEY --basis reported|unknown|none [--cost USD]
#                  reported: the reservation is released and the cost is added to settled_usd, not capped at the reserve;
#                  unknown, with or without a cost: the reservation is released and SPEND_UNKNOWN_USD is added to
#                  unknown_usd, the cost is never settled; none (the session ended with no result): SPEND_UNKNOWN_USD
#                  is added to unknown_usd.
#   hold --profile P --kind cooldown|balance [--until EPOCH]
#                  a provider-error hold: a cooldown until EPOCH (default: now + COOLDOWN), or a balance hold.
#   provider --profile P [--cap USD] [--balance USD]
#                  the provider-reported cap and balance, recorded beside the admission budget.
#   refresh --profile P
#                  clears a balance hold and a cooldown, not a rejected window nor a missing credential; one status line.
#   Status lines go to stderr, one per line, each naming its profile (the loop appends stderr to its status log).
#   The record, per profile: windows (name -> resetsAt, utilization, status, observed), hard (a window not allowed before
#   its reset, or a balance hold), available (not hard, no cooldown, credential readable), cooldown_until, running (live
#   sessions), max_sessions, metered, settled_usd, reserved_usd, unknown_usd, exposure_usd (checked to equal
#   settled + unknown + reserved), admission_limit_usd, provider_cap_usd, balance_usd. cooldown_until, provider_cap_usd
#   and balance_usd are null when there is none; windows is {} with no readings.
#   Not fixed here, as the spec leaves them open: the stream's own signal for a cost basis (usage-t06.test.sh checks only
#   that a result carries one of the two values); whether a session that ends with no result keeps its reservation as
#   well as its unknown charge (checked: the charge and exposure stay, never zero); what a balance below the reserve does.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/T06-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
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
# A stand-in for a live run-session.sh: its command line names it, and it runs until it is signalled.
cat >"$tmp/bin/run-session.sh" <<'SH'
#!/bin/sh
trap 'kill "$c" 2>/dev/null; exit 0' TERM INT
sleep 600 & c=$!
wait "$c"
SH
printf 'stand-in\n' >"$tmp/key"
printf 'stand-in\n' >"$home/.config/noodlebot/oauth-token"
T=$(date +%s)   # every reading and every --now is relative to this clock, so no case depends on when it runs
r5=$((T + 4 * 3600)) r7=$((T + 3 * 86400))

# prof <name> <lines...>: a profile file of KEY=value lines.
prof() { n=$1; shift; printf '%s\n' "$@" >"$home/.config/noodlebot/profiles/$n"; }
AUTH='AUTH=api-key'
TF="TOKEN_FILE=$tmp/key"
prof plain "$AUTH" "$TF"
prof plain2 "$AUTH" "$TF"
prof cdef "$AUTH" "$TF"
prof hardp "$AUTH" "$TF"
prof softp "$AUTH" "$TF"
prof pacep "$AUTH" "$TF"
prof nocred "$AUTH" "TOKEN_FILE=$tmp/no-such-key"
prof cool "$AUTH" "$TF" COOLDOWN=60
prof metered "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=1.00 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.25
prof quarter "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=1.00 SPEND_RESERVE_USD=0.25 SPEND_UNKNOWN_USD=0.25
prof dflt "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=5
prof unk "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=5 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.25
prof cut "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=0.50 SPEND_RESERVE_USD=0.40
prof nolimit "$AUTH" "$TF" METERED=1 SPEND_RESERVE_USD=0.40
prof infl "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=inf SPEND_RESERVE_USD=0.40
prof capd "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=5 SPEND_RESERVE_USD=0.40
prof obs "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=1.00 SPEND_RESERVE_USD=0.40 MAX_SESSIONS=3 COOLDOWN=60
prof maxs1 "$AUTH" "$TF" MAX_SESSIONS=1
prof maxs2 "$AUTH" "$TF" MAX_SESSIONS=2
prof maxs3 "$AUTH" "$TF" MAX_SESSIONS=3
prof rfsh "$AUTH" "$TF"
prof rfb "$AUTH" "$TF"
prof rejp "$AUTH" "$TF"

# cap <data root> <now> COMMAND...: capacity.py in the test's environment; sets out (stdout), err (stderr), rc.
cap() {
	_cd=$1 _cn=$2
	shift 2
	out=$(NOODLEBOT_DATA=$_cd HOME=$home SCHED_START_GAP=60 python3 -I "$src/capacity.py" --now "$_cn" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
# isnone: the last stdout was a refusal ("none", then the reasons).
isnone() { case $out in none | none:*) return 0 ;; esac; return 1; }
# nerr <text>: the number of status lines on the last stderr that contain <text>.
nerr() { printf '%s\n' "$err" | grep -c -- "$1"; }
# unit <data root> <repo> <kind> <ID>: a unit folder (a claim's key); prints its path.
unit() { mkdir -p "$1/state/$2/$3/$4" && printf '%s' "$1/state/$2/$3/$4"; }
# sess <data root> <repo> <kind> <ID> <profile>: a session folder whose profile file names the profile; prints its path.
sess() { mkdir -p "$1/state/$2/$3/$4" && printf '%s\n' "$5" >"$1/state/$2/$3/$4/profile" && printf '%s' "$1/state/$2/$3/$4"; }
# ev <folder> <5h utilization> <5h resetsAt> [5h status] [7-day utilization] [7-day resetsAt]: a rate_limit_event in the
# folder's session.jsonl, whose mtime (the reading's observation) is ten minutes before the clock.
ev() {
	mkdir -p "$1"
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"%s"},"seven_day":{"utilization":%s,"resetsAt":%s,"status":"allowed"}}}}\n' \
		"$2" "$3" "${4:-allowed}" "${5:-0.30}" "${6:-$r7}" >>"$1/session.jsonl"
	touch -d "@$((T - 600))" "$1/session.jsonl"
}
# live <folder>: starts a stand-in live session and records its pid as the folder's session.pid; sets lastpid.
live() {
	sh "$tmp/bin/run-session.sh" &
	lastpid=$!
	pids="$pids $lastpid"
	printf '%s\n' "$lastpid" >"$1/session.pid"
	wait_until 5 grep -q run-session.sh "/proc/$lastpid/cmdline"
}
# rec <record> <profile> <field path> <want>: 0 when the record's field is <want>: true, false, null, a string, a number,
# or ">=" then a number. The field path is dotted (windows.five_hour.utilization).
rec() {
	python3 -I -c '
import json, sys
path, prof, field, want = sys.argv[1:5]
try:
    v = json.load(open(path))["profiles"][prof]
    for k in field.split("."):
        v = v[k]
except Exception:
    sys.exit(1)
if want in ("true", "false"):
    ok = (v is True or v == 1) if want == "true" else (v is False or v == 0)
elif want == "null":
    ok = v is None
elif want.startswith(">="):
    ok = isinstance(v, (int, float)) and not isinstance(v, bool) and v >= float(want[2:]) - 1e-9
else:
    try:
        w = float(want)
    except ValueError:
        ok = v == want
    else:
        ok = isinstance(v, (int, float)) and not isinstance(v, bool) and abs(float(v) - w) < 1e-9
sys.exit(0 if ok else 1)
' "$@"
}
# rv <record> <profile> <field path>: the field's value as JSON, or "absent".
rv() {
	python3 -I -c '
import json, sys
try:
    v = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]
    for k in sys.argv[3].split("."):
        v = v[k]
    print(json.dumps(v, sort_keys=True))
except Exception:
    print("absent")
' "$1" "$2" "$3"
}
# haskeys <record> <profile> <key...>: 0 when the profile's record has every key.
haskeys() {
	python3 -I -c '
import json, sys
try:
    e = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]
except Exception:
    sys.exit(1)
sys.exit(0 if all(k in e for k in sys.argv[3:]) else 1)
' "$@"
}
# keys <record> <profile>: the profile's keys, space separated (for a failure message).
keys() {
	python3 -I -c '
import json, sys
try:
    print(" ".join(sorted(json.load(open(sys.argv[1]))["profiles"][sys.argv[2]])))
except Exception as e:
    print("unreadable (%s)" % type(e).__name__)
' "$1" "$2"
}
# ident <record> <profile>: 0 when exposure_usd is settled_usd + unknown_usd + reserved_usd.
ident() {
	python3 -I -c '
import json, sys
try:
    v = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]
    ok = abs(v["exposure_usd"] - (v["settled_usd"] + v["unknown_usd"] + v["reserved_usd"])) < 1e-9
except Exception:
    ok = False
sys.exit(0 if ok else 1)
' "$1" "$2"
}

echo "== T06-AC-4: the capacity record"
r1=$tmp/r1
f=$(sess "$r1" obsrepo node O1 obs)
ev "$f" 0.05 "$r5"
cap "$r1" "$T" select --profiles obs --claim "$(unit "$r1" obsrepo node C1)"
rf=$r1/state/capacities.json
if [ "$rc" = 0 ] && [ "$out" = obs ] && [ -f "$rf" ]; then
	pass "T06-AC-4: a selection writes the record at \$NOODLEBOT_DATA/state/capacities.json"
else fail "T06-AC-4: select obs did not select it or write the record (rc $rc, out [$out], err [$err])"; fi
if haskeys "$rf" obs windows available cooldown_until running max_sessions metered settled_usd reserved_usd unknown_usd \
	exposure_usd admission_limit_usd provider_cap_usd balance_usd hard; then
	pass "T06-AC-4: the record of obs has its windows, availability, cooldown, running count and cap, metered spend and unknown count, exposure, admission budget, provider cap and balance"
else fail "T06-AC-4: the record of obs lacks a field (keys: $(keys "$rf" obs))"; fi
if rec "$rf" obs windows.five_hour.utilization 0.05 && rec "$rf" obs windows.five_hour.resetsAt "$r5" &&
	rec "$rf" obs windows.five_hour.observed "$((T - 600))" && rec "$rf" obs windows.five_hour.status allowed; then
	pass "T06-AC-4: the record keeps each window's reading and its observation (the log's mtime, ten minutes before the clock)"
else fail "T06-AC-4: the record's five-hour reading is not (0.05, its reset, observed T-600): $(rv "$rf" obs windows)"; fi
if rec "$rf" obs available true && rec "$rf" obs hard false && rec "$rf" obs cooldown_until null && rec "$rf" obs running 0 &&
	rec "$rf" obs max_sessions 3 && rec "$rf" obs metered true && rec "$rf" obs admission_limit_usd 1 &&
	rec "$rf" obs settled_usd 0 && rec "$rf" obs unknown_usd 0 && rec "$rf" obs reserved_usd 0.4 && rec "$rf" obs exposure_usd 0.4; then
	pass "T06-AC-4: the record of a selected metered profile holds its cap (3), its admission budget (1.00), its reservation and its exposure (0.40)"
else fail "T06-AC-4: the record's values for obs are wrong (available $(rv "$rf" obs available), max $(rv "$rf" obs max_sessions), reserved $(rv "$rf" obs reserved_usd), exposure $(rv "$rf" obs exposure_usd))"; fi

cap "$r1" "$T" select --profiles plain2 --claim "$(unit "$r1" norepo node N1)"
if [ "$out" = plain2 ] && [ "$(rv "$rf" plain2 windows)" = "{}" ]; then
	pass "T06-AC-4: a profile with no readings is selected, and its record has no windows"
else fail "T06-AC-4: a profile with no readings: out [$out], windows $(rv "$rf" plain2 windows), err [$err]"; fi

r1c=$tmp/r1c
cap "$r1c" "$T" select --profiles metered --claim "$(unit "$r1c" x node K1)"
a1=$out
cap "$r1c" "$T" select --profiles metered --claim "$(unit "$r1c" x node K2)"
a2=$out
if [ "$a1" = metered ] && [ "$a2" = metered ] && rec "$r1c/state/capacities.json" metered reserved_usd 0.8; then
	pass "T06-AC-4: two selections of a metered profile (1.00 admission budget, 0.40 reserve) reserve 0.80 between them"
else fail "T06-AC-4: two reservations (out [$a1] [$a2], reserved $(rv "$r1c/state/capacities.json" metered reserved_usd))"; fi
cap "$r1c" "$T" select --profiles metered --claim "$(unit "$r1c" x node K3)"
if isnone && [ "$rc" = 0 ]; then
	pass "T06-AC-4: a restarted capacity.py (a new process) reads the record: the two reservations stand, so a third (1.20) is refused"
else fail "T06-AC-4: a new process did not read the reservations (rc $rc, out [$out])"; fi
cap "$r1c" "$T" hold --profile plain2 --kind cooldown --until "$((T + 900))"
cap "$r1c" "$T" select --profiles plain2 --claim "$(unit "$r1c" x node K4)"
if isnone && rec "$r1c/state/capacities.json" plain2 cooldown_until "$((T + 900))"; then
	pass "T06-AC-4: a cooldown written by one process holds the profile in the next one"
else fail "T06-AC-4: the cooldown did not hold plain2 in a new process (out [$out], cooldown $(rv "$r1c/state/capacities.json" plain2 cooldown_until))"; fi

echo "== T06-AC-5: eligibility and selection"
rA=$tmp/rA
f=$(sess "$rA" rej node H1 hardp); ev "$f" 1.00 "$r5" rejected
f=$(sess "$rA" soft node S1 softp); ev "$f" 0.50 "$r5"
f=$(sess "$rA" clean node P1 plain); ev "$f" 0.05 "$r5"
f=$(sess "$rA" pace node Q1 pacep); ev "$f" 0.10 "$r5" allowed 0.90 "$r7"
cap "$rA" "$T" select --profiles hardp --claim "$(unit "$rA" x node R1)"
if isnone && rec "$rA/state/capacities.json" hardp hard true && rec "$rA/state/capacities.json" hardp available false &&
	[ "$(rv "$rA/state/capacities.json" hardp windows.five_hour.status)" = '"rejected"' ]; then
	pass "T06-AC-5: a rejected window makes its profile ineligible (hard, not available), and its record shows the rejection"
else fail "T06-AC-5: a rejected window did not refuse hardp (out [$out], hard $(rv "$rA/state/capacities.json" hardp hard))"; fi
cap "$rA" "$T" select --profiles plain --claim "$(unit "$rA" x node R2)"
if [ "$out" = plain ]; then
	pass "T06-AC-5: another profile's rejected reading does not hold a clean profile"
else fail "T06-AC-5: plain was refused (out [$out], err [$err])"; fi
cap "$rA" "$T" select --profiles hardp --priority --claim "$(unit "$rA" x node R3)"
if isnone; then
	pass "T06-AC-5: a rejected window still refuses a selection made with --priority"
else fail "T06-AC-5: --priority selected a rejected profile (out [$out])"; fi
cap "$rA" "$T" select --profiles softp --claim "$(unit "$rA" x node R4)"
if isnone && rec "$rA/state/capacities.json" softp hard false; then
	pass "T06-AC-5: a soft hold (5-hour window projected past its limit) refuses a plain selection; the hold is not a hard one"
else fail "T06-AC-5: softp was selected or hard (out [$out], hard $(rv "$rA/state/capacities.json" softp hard))"; fi
cap "$rA" "$T" select --profiles softp --priority --claim "$(unit "$rA" x node R5)"
if [ "$out" = softp ]; then
	pass "T06-AC-5: --priority passes a soft hold"
else fail "T06-AC-5: --priority did not pass the soft hold (out [$out], err [$err])"; fi
export USAGE_7D_PACE=1
cap "$rA" "$T" select --profiles pacep --claim "$(unit "$rA" x node R6)"
p1=$out
cap "$rA" "$T" select --profiles pacep --priority --claim "$(unit "$rA" x node R7)"
p2=$out
unset USAGE_7D_PACE
if case $p1 in none | none:*) true ;; *) false ;; esac && [ "$p2" = pacep ]; then
	pass "T06-AC-5: the 7-day pace (USAGE_7D_PACE=1) is a soft hold: refused, and passed by --priority"
else fail "T06-AC-5: the pace hold (plain [$p1], priority [$p2])"; fi
rB=$tmp/rB
cap "$rB" "$T" hold --profile cool --kind cooldown --until "$((T + 3600))"
cap "$rB" "$T" select --profiles cool --claim "$(unit "$rB" x node R8)"
c1=$out
cap "$rB" "$T" select --profiles cool --priority --claim "$(unit "$rB" x node R9)"
c2=$out
if case $c1 in none | none:*) true ;; *) false ;; esac && case $c2 in none | none:*) true ;; *) false ;; esac &&
	rec "$rB/state/capacities.json" cool cooldown_until "$((T + 3600))" && rec "$rB/state/capacities.json" cool available false; then
	pass "T06-AC-5: a provider-error cooldown refuses the profile, also with --priority, and the record shows it unavailable"
else fail "T06-AC-5: the cooldown did not refuse cool (plain [$c1], priority [$c2])"; fi
cap "$rB" "$((T + 3700))" select --profiles cool --claim "$(unit "$rB" x node R10)"
if [ "$out" = cool ]; then
	pass "T06-AC-5: an elapsed cooldown no longer refuses the profile"
else fail "T06-AC-5: the elapsed cooldown still refuses cool (out [$out], err [$err])"; fi
cap "$rB" "$T" hold --profile cdef --kind cooldown
if rec "$rB/state/capacities.json" cdef cooldown_until "$((T + 300))"; then
	pass "T06-AC-5: a cooldown without an end lasts COOLDOWN (default 300 s) from the hold"
else fail "T06-AC-5: the default cooldown of cdef is $(rv "$rB/state/capacities.json" cdef cooldown_until), want T+300"; fi
cap "$rB" "$((T + 200))" select --profiles cdef --claim "$(unit "$rB" x node R11)"
d1=$out
cap "$rB" "$((T + 400))" select --profiles cdef --claim "$(unit "$rB" x node R12)"
if case $d1 in none | none:*) true ;; *) false ;; esac && [ "$out" = cdef ]; then
	pass "T06-AC-5: the default cooldown refuses at T+200 and has elapsed at T+400"
else fail "T06-AC-5: default cooldown (at T+200 [$d1], at T+400 [$out])"; fi
cap "$rA" "$T" select --profiles nocred --claim "$(unit "$rA" x node R13)"
n1=$out
cap "$rA" "$T" select --profiles nocred --priority --claim "$(unit "$rA" x node R14)"
n2=$out
if case $n1 in none | none:*) true ;; *) false ;; esac && case $n2 in none | none:*) true ;; *) false ;; esac; then
	pass "T06-AC-5: a missing credential refuses the profile, also with --priority"
else fail "T06-AC-5: the missing credential did not refuse nocred (plain [$n1], priority [$n2])"; fi
rAn=$tmp/rAn
cap "$rAn" "$T" select --profiles anthropic --claim "$(unit "$rAn" x node A1)"
if [ "$out" = anthropic ]; then
	pass "T06-AC-5: the built-in anthropic profile is selected with its OAuth token"
else fail "T06-AC-5: anthropic was not selected (out [$out], err [$err])"; fi
cap "$rA" "$T" select --profiles plain,plain2 --claim "$(unit "$rA" x node R15)"
o1=$out
cap "$rA" "$T" select --profiles plain2,plain --claim "$(unit "$rA" x node R16)"
o2=$out
if [ "$o1" = plain ] && [ "$o2" = plain2 ]; then
	pass "T06-AC-5: the first eligible profile in the given order is selected"
else fail "T06-AC-5: the order was not kept (plain,plain2 gave [$o1]; plain2,plain gave [$o2])"; fi
cap "$rA" "$T" select --profiles hardp,softp --claim "$(unit "$rA" x node R17)"
if isnone && printf '%s' "$out" | grep -q hardp && printf '%s' "$out" | grep -q softp; then
	pass "T06-AC-5: none names the refused profiles and their reasons"
else fail "T06-AC-5: none did not name hardp and softp: [$out]"; fi
cap "$rA" "$T" select --profiles nolimit --claim "$(unit "$rA" x node R18)"
q1=$out
cap "$rA" "$T" select --profiles infl --claim "$(unit "$rA" x node R19)"
q2=$out
if case $q1 in none | none:*) true ;; *) false ;; esac && case $q2 in none | none:*) true ;; *) false ;; esac; then
	pass "T06-AC-5: a metered profile with no finite SPEND_LIMIT_USD (unset, or inf) is ineligible"
else fail "T06-AC-5: a metered profile with no finite limit was selected (unset [$q1], inf [$q2])"; fi

echo "== T06-AC-5: --priority passes a soft hold and nothing else"
# The session cap, the admission budget and an unusable ledger refuse a priority selection as they refuse a plain one.
rPr=$tmp/rPr
cap "$rPr" "$T" select --profiles maxs1 --claim "$(unit "$rPr" x node PR1)"
pr1=$out
cap "$rPr" "$T" select --profiles maxs1 --priority --claim "$(unit "$rPr" x node PR2)"
if [ "$pr1" = maxs1 ] && isnone; then
	pass "T06-AC-5: --priority does not pass the session cap: with one pending claim under MAX_SESSIONS=1 a priority selection is refused"
else fail "T06-AC-5: a priority selection under a full MAX_SESSIONS (first [$pr1], priority [$out])"; fi
cap "$rPr" "$T" release --profile maxs1 --claim "$(unit "$rPr" x node PR1)"
cap "$rPr" "$T" select --profiles maxs1 --priority --claim "$(unit "$rPr" x node PR2)"
if [ "$out" = maxs1 ]; then
	pass "T06-AC-5: the same priority selection is admitted once the claim is released: the session cap refused it, not --priority"
else fail "T06-AC-5: the priority selection was refused with the cap free (out [$out], err [$err])"; fi
rPl=$tmp/rPl
live "$(sess "$rPl" alpha node A1 maxs1)"
cap "$rPl" "$T" select --profiles maxs1 --priority --claim "$(unit "$rPl" x node PL1)"
if isnone && rec "$rPl/state/capacities.json" maxs1 running 1; then
	pass "T06-AC-5: --priority does not pass the session cap of a live session either: one live session under MAX_SESSIONS=1 refuses it"
else fail "T06-AC-5: a priority selection with a live session at the cap (out [$out], running $(rv "$rPl/state/capacities.json" maxs1 running))"; fi
rPb=$tmp/rPb
cap "$rPb" "$T" select --profiles metered --claim "$(unit "$rPb" x node PB1)"
pb1=$out
cap "$rPb" "$T" select --profiles metered --claim "$(unit "$rPb" x node PB2)"
pb2=$out
cap "$rPb" "$T" select --profiles metered --priority --claim "$(unit "$rPb" x node PB3)"
if [ "$pb1" = metered ] && [ "$pb2" = metered ] && isnone && rec "$rPb/state/capacities.json" metered exposure_usd 0.8; then
	pass "T06-AC-5: --priority does not pass the admission budget: with 0.80 reserved of 1.00 a priority selection (0.80 + 0.40) is refused"
else fail "T06-AC-5: a priority selection past the admission budget (first [$pb1], second [$pb2], priority [$out], exposure $(rv "$rPb/state/capacities.json" metered exposure_usd))"; fi
cap "$rPb" "$T" settle --profile metered --claim "$(unit "$rPb" x node PB1)" --basis reported --cost 2.00
cap "$rPb" "$T" select --profiles metered --priority --claim "$(unit "$rPb" x node PB4)"
if isnone; then
	pass "T06-AC-5: --priority does not pass the admission budget once it is spent (settled 2.00 against 1.00)"
else fail "T06-AC-5: a priority selection was admitted with the budget spent (out [$out])"; fi
rPk=$tmp/rPk
cap "$rPk" "$T" select --profiles plain --claim "$(unit "$rPk" x node PK0)"
printf 'not json {\n' >"$rPk/state/capacities.json"
cap "$rPk" "$T" select --profiles metered --priority --claim "$(unit "$rPk" x node PK1)"
if isnone && [ "$(nerr metered)" = 1 ]; then
	pass "T06-AC-5: --priority does not pass a corrupt ledger: a metered profile is refused, with one status line"
else fail "T06-AC-5: a priority selection of a metered profile on a corrupt ledger (out [$out], status lines naming metered: $(nerr metered))"; fi

echo "== T06-AC-6: MAX_SESSIONS across repositories"
rM=$tmp/rM
live "$(sess "$rM" alpha node A1 maxs2)"
ap=$lastpid
live "$(sess "$rM" beta issue 7 maxs2)"
live "$(sess "$rM" gamma pr 9 plain)"
cap "$rM" "$T" select --profiles maxs2 --claim "$(unit "$rM" x node M1)"
if isnone && rec "$rM/state/capacities.json" maxs2 running 2; then
	pass "T06-AC-6: two live sessions of the profile in two repositories fill MAX_SESSIONS=2; a third profile's session is not counted"
else fail "T06-AC-6: two live sessions across repositories did not fill the cap (out [$out], running $(rv "$rM/state/capacities.json" maxs2 running))"; fi
kill "$ap" 2>/dev/null
wait "$ap" 2>/dev/null
cap "$rM" "$T" select --profiles maxs2 --claim "$(unit "$rM" x node M2)"
if [ "$out" = maxs2 ]; then
	pass "T06-AC-6: a session that has ended is no longer counted"
else fail "T06-AC-6: the session that ended still fills the cap (out [$out])"; fi
rM3=$tmp/rM3
live "$(sess "$rM3" alpha node A1 maxs3)"
live "$(sess "$rM3" beta issue 7 maxs3)"
cap "$rM3" "$T" select --profiles maxs3 --claim "$(unit "$rM3" x node M3)"
if [ "$out" = maxs3 ]; then
	pass "T06-AC-6: with MAX_SESSIONS=3 and two live sessions, one more is selected"
else fail "T06-AC-6: MAX_SESSIONS=3 refused a third session (out [$out], err [$err])"; fi
rP=$tmp/rP
cap "$rP" "$T" select --profiles maxs1 --claim "$(unit "$rP" x node K1)"
q1=$out
cap "$rP" "$T" select --profiles maxs1 --claim "$(unit "$rP" x node K2)"
if [ "$q1" = maxs1 ] && isnone; then
	pass "T06-AC-6: a pending claim counts: after one selection, the second is refused under MAX_SESSIONS=1"
else fail "T06-AC-6: the pending claim was not counted (first [$q1], second [$out])"; fi
cap "$rP" "$T" release --profile maxs1 --claim "$(unit "$rP" x node K1)"
cap "$rP" "$T" select --profiles maxs1 --claim "$(unit "$rP" x node K2)"
if [ "$rc" = 0 ] && [ "$out" = maxs1 ]; then
	pass "T06-AC-6: a release drops the claim, so the next selection is admitted"
else fail "T06-AC-6: the release did not free the slot (out [$out], err [$err])"; fi
rC=$tmp/rC
c1=$(unit "$rC" alpha node C1)
cap "$rC" "$T" select --profiles maxs2 --claim "$c1"
pending=$out
printf '%s\n' maxs2 >"$c1/profile"
live "$c1"
cap "$rC" "$T" select --profiles maxs2 --claim "$(unit "$rC" x node C2)"
k2=$out
cap "$rC" "$T" select --profiles maxs2 --claim "$(unit "$rC" x node C3)"
if [ "$pending" = maxs2 ] && [ "$k2" = maxs2 ] && isnone; then
	pass "T06-AC-6: a claim whose session pid has appeared counts once: one live session and one more claim fill MAX_SESSIONS=2"
else fail "T06-AC-6: the claim of a live session was counted twice or not at all (first [$pending], second [$k2], third [$out])"; fi
rG=$tmp/rG
cap "$rG" "$T" select --profiles maxs1 --claim "$(unit "$rG" x node G1)"
g1=$out
cap "$rG" "$((T + 10))" select --profiles maxs1 --claim "$(unit "$rG" x node G2)"
g2=$out
cap "$rG" "$((T + 120))" select --profiles maxs1 --claim "$(unit "$rG" x node G2)"
g3=$out
if [ "$g1" = maxs1 ] && case $g2 in none | none:*) true ;; *) false ;; esac; then
	if [ "$g3" = maxs1 ]; then
		pass "T06-AC-6: a claim with no session pid counts until the start gap (60 s) passes, then it expires"
	else fail "T06-AC-6: the claim did not expire after the start gap (at T+120: [$g3])"; fi
else fail "T06-AC-6: the pending claim did not count within the gap (first [$g1], at T+10 [$g2])"; fi
rQ=$tmp/rQ
pa=
for i in 1 2 3 4; do
	NOODLEBOT_DATA=$rQ HOME=$home SCHED_START_GAP=60 python3 -I "$src/capacity.py" --now "$T" select --profiles maxs1 \
		--claim "$(unit "$rQ" x node Q$i)" >"$tmp/par.$i" 2>/dev/null &
	pa="$pa $!"
done
wait $pa
won=$(cat "$tmp/par.1" "$tmp/par.2" "$tmp/par.3" "$tmp/par.4" | grep -cx maxs1)
refused=$(cat "$tmp/par.1" "$tmp/par.2" "$tmp/par.3" "$tmp/par.4" | grep -c '^none')
if [ "$won" = 1 ] && [ "$refused" = 3 ]; then
	pass "T06-AC-6: four selections at once under MAX_SESSIONS=1: exactly one is admitted, the others are refused"
else fail "T06-AC-6: concurrent selections admitted $won (want 1) and refused $refused (want 3)"; fi

echo "== T06-AC-6: a release drops a metered claim's reservation, charges nothing and frees the budget"
rRl=$tmp/rRl
rlf=$rRl/state/capacities.json
cap "$rRl" "$T" select --profiles cut --claim "$(unit "$rRl" x node RL1)"
rl1=$out
cap "$rRl" "$T" select --profiles cut --claim "$(unit "$rRl" x node RL2)"
rl2=$out
cap "$rRl" "$T" release --profile cut --claim "$(unit "$rRl" x node RL1)"
rlrc=$rc
if [ "$rl1" = cut ] && case $rl2 in none | none:*) true ;; *) false ;; esac && [ "$rlrc" = 0 ] && rec "$rlf" cut reserved_usd 0 &&
	rec "$rlf" cut unknown_usd 0 && rec "$rlf" cut settled_usd 0 && rec "$rlf" cut exposure_usd 0; then
	pass "T06-AC-6: a release of a metered claim leaves reserved 0, unknown 0 and settled 0: its reservation is dropped and nothing is charged"
else fail "T06-AC-6: the release of a metered claim (rc $rlrc; reserved $(rv "$rlf" cut reserved_usd), unknown $(rv "$rlf" cut unknown_usd), settled $(rv "$rlf" cut settled_usd), exposure $(rv "$rlf" cut exposure_usd))"; fi
cap "$rRl" "$T" select --profiles cut --claim "$(unit "$rRl" x node RL2)"
if [ "$out" = cut ]; then
	pass "T06-AC-6: the next selection after the release is admitted: the budget (0.50) fits one reservation (0.40) again, as it did not before"
else fail "T06-AC-6: the release did not free the budget (out [$out], err [$err])"; fi

echo "== T06-AC-10 and T06-AC-5: the spending ceiling"
rS=$tmp/rS
cap "$rS" "$T" select --profiles metered --claim "$(unit "$rS" x node S1)"
s1=$out
if [ "$s1" = metered ] && rec "$rS/state/capacities.json" metered reserved_usd 0.4 && rec "$rS/state/capacities.json" metered exposure_usd 0.4; then
	pass "T06-AC-10: a metered selection reserves SPEND_RESERVE_USD (0.40), and the exposure is that reservation"
else fail "T06-AC-10: the reservation of a metered selection (out [$s1], reserved $(rv "$rS/state/capacities.json" metered reserved_usd))"; fi
cap "$rS" "$T" select --profiles metered --claim "$(unit "$rS" x node S2)"
s2=$out
cap "$rS" "$T" select --profiles metered --claim "$(unit "$rS" x node S3)"
if [ "$s2" = metered ] && isnone && rec "$rS/state/capacities.json" metered exposure_usd 0.8; then
	pass "T06-AC-10: the admission check adds the new reserve: 0.40 and 0.40 fit a 1.00 budget, a third (1.20) does not"
else fail "T06-AC-10: admission of the reservations (second [$s2], third [$out], exposure $(rv "$rS/state/capacities.json" metered exposure_usd))"; fi
cap "$rS" "$T" settle --profile metered --claim "$(unit "$rS" x node S1)" --basis reported --cost 0.10
if [ "$rc" = 0 ] && rec "$rS/state/capacities.json" metered settled_usd 0.1 && rec "$rS/state/capacities.json" metered reserved_usd 0.4 &&
	rec "$rS/state/capacities.json" metered exposure_usd 0.5 && ident "$rS/state/capacities.json" metered; then
	pass "T06-AC-10: a settled result releases its reservation and adds its actual cost (0.10) to settled; exposure is settled + unknown + reserved"
else fail "T06-AC-10: the settlement of a known cost (rc $rc, settled $(rv "$rS/state/capacities.json" metered settled_usd), reserved $(rv "$rS/state/capacities.json" metered reserved_usd))"; fi
cap "$rS" "$T" settle --profile metered --claim "$(unit "$rS" x node S2)" --basis reported --cost 2.00
if [ "$rc" = 0 ] && rec "$rS/state/capacities.json" metered settled_usd 2.1 && rec "$rS/state/capacities.json" metered reserved_usd 0 &&
	ident "$rS/state/capacities.json" metered; then
	pass "T06-AC-10: a session may spend more than its reservation: its cost (2.00) is settled, not capped at 0.40"
else fail "T06-AC-10: an overspend was capped or not settled (settled $(rv "$rS/state/capacities.json" metered settled_usd), reserved $(rv "$rS/state/capacities.json" metered reserved_usd))"; fi
cap "$rS" "$T" select --profiles metered --claim "$(unit "$rS" x node S4)"
if isnone; then
	pass "T06-AC-5: at the admission budget (settled 2.10 against 1.00) no session is admitted, so no new call starts"
else fail "T06-AC-5: a session was admitted past the admission budget (out [$out])"; fi
rq=$tmp/rQ2
cap "$rq" "$T" select --profiles quarter --claim "$(unit "$rq" x node Q1)"
q1=$out
cap "$rq" "$T" select --profiles quarter --claim "$(unit "$rq" x node Q2)"
q2=$out
cap "$rq" "$T" select --profiles quarter --claim "$(unit "$rq" x node Q3)"
q3=$out
cap "$rq" "$T" select --profiles quarter --claim "$(unit "$rq" x node Q4)"
q4=$out
cap "$rq" "$T" select --profiles quarter --claim "$(unit "$rq" x node Q5)"
q5=$out
if [ "$q1$q2$q3$q4" = quarterquarterquarterquarter ] && isnone && [ -n "$q5" ] && case $q5 in none | none:*) true ;; *) false ;; esac; then
	pass "T06-AC-10: a reservation that fits exactly (four of 0.25 in 1.00) is admitted; a fifth is not"
else fail "T06-AC-10: the admission boundary was not kept (fifth [$q5])"; fi
ru=$tmp/rU
cap "$ru" "$T" select --profiles unk --claim "$(unit "$ru" x node U1)"
u1=$out
cap "$ru" "$T" settle --profile unk --claim "$(unit "$ru" x node U1)" --basis unknown --cost 5.00
if [ "$u1" = unk ] && [ "$rc" = 0 ] && rec "$ru/state/capacities.json" unk unknown_usd 0.25 && rec "$ru/state/capacities.json" unk settled_usd 0 &&
	ident "$ru/state/capacities.json" unk; then
	pass "T06-AC-11: an unknown-basis result with a numeric cost (5.00) is charged SPEND_UNKNOWN_USD (0.25) and never settles the spend"
else fail "T06-AC-11: the unknown basis with a cost (unknown $(rv "$ru/state/capacities.json" unk unknown_usd), settled $(rv "$ru/state/capacities.json" unk settled_usd))"; fi
cap "$ru" "$T" select --profiles unk --claim "$(unit "$ru" x node U2)"
cap "$ru" "$T" settle --profile unk --claim "$(unit "$ru" x node U2)" --basis unknown
if rec "$ru/state/capacities.json" unk unknown_usd 0.5 && rec "$ru/state/capacities.json" unk settled_usd 0; then
	pass "T06-AC-5: a metered result with no authoritative cost is charged SPEND_UNKNOWN_USD (0.25), not 0, and counted in unknown"
else fail "T06-AC-5: an unknown result without a cost was not charged SPEND_UNKNOWN_USD (unknown $(rv "$ru/state/capacities.json" unk unknown_usd))"; fi
cap "$ru" "$T" select --profiles unk --claim "$(unit "$ru" x node U3)"
cap "$ru" "$T" settle --profile unk --claim "$(unit "$ru" x node U3)" --basis none
if rec "$ru/state/capacities.json" unk unknown_usd 0.75 && rec "$ru/state/capacities.json" unk exposure_usd ">=0.25" &&
	rec "$ru/state/capacities.json" unk settled_usd 0; then
	pass "T06-AC-10: a session that ends with no result is charged as unknown (0.25) and its exposure is never released to zero"
else fail "T06-AC-10: a session with no result (unknown $(rv "$ru/state/capacities.json" unk unknown_usd), exposure $(rv "$ru/state/capacities.json" unk exposure_usd))"; fi
rdf=$tmp/rD
cap "$rdf" "$T" select --profiles dflt --claim "$(unit "$rdf" x node D1)"
cap "$rdf" "$T" settle --profile dflt --claim "$(unit "$rdf" x node D1)" --basis unknown
if [ "$rc" = 0 ] && rec "$rdf/state/capacities.json" dflt unknown_usd 1 && rec "$rdf/state/capacities.json" dflt settled_usd 0; then
	pass "T06-AC-5: without SPEND_UNKNOWN_USD the unknown charge is 1.00"
else fail "T06-AC-5: the default unknown charge is $(rv "$rdf/state/capacities.json" dflt unknown_usd), want 1"; fi
rdr=$tmp/rR1
cap "$rdr" "$T" select --profiles dflt --claim "$(unit "$rdr" x node D2)"
if rec "$rdr/state/capacities.json" dflt reserved_usd 1; then
	pass "T06-AC-5: without SPEND_RESERVE_USD a selection reserves 1.00"
else fail "T06-AC-5: the default reserve is $(rv "$rdr/state/capacities.json" dflt reserved_usd), want 1"; fi
rK=$tmp/rK
cap "$rK" "$T" select --profiles cut --claim "$(sess "$rK" x node X1 cut)"
k1=$out
live "$rK/state/x/node/X1"
kpid=$lastpid
cap "$rK" "$T" select --profiles cut --claim "$(unit "$rK" x node X2)"
if [ "$k1" = cut ] && isnone && kill -0 "$kpid" 2>/dev/null && rec "$rK/state/capacities.json" cut running 1; then
	pass "T06-AC-10: a running session's reservation counts at the next admission, and the running session is not cut off (still live, running 1)"
else fail "T06-AC-10: the running session's exposure was not counted or it was cut off (first [$k1], second [$out], running $(rv "$rK/state/capacities.json" cut running))"; fi

echo "== T06-AC-10: a session that ended with no result keeps its reservation as exposure; unknown charges count at admission"
prof noresult "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=0.70 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.10
prof unkonly "$AUTH" "$TF" METERED=1 SPEND_LIMIT_USD=0.70 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.20
rNr=$tmp/rNr
nrf=$rNr/state/capacities.json
cap "$rNr" "$T" select --profiles noresult --claim "$(unit "$rNr" x node NR1)"
nr1=$out
cap "$rNr" "$T" settle --profile noresult --claim "$(unit "$rNr" x node NR1)" --basis none
cap "$rNr" "$T" select --profiles noresult --claim "$(unit "$rNr" x node NR2)"
if [ "$nr1" = noresult ] && isnone && rec "$nrf" noresult unknown_usd 0.1 && rec "$nrf" noresult exposure_usd 0.5; then
	pass "T06-AC-10: a session ended with no result keeps its reservation (0.40) beside its unknown charge (0.10): the next selection (0.50 + 0.40 against 0.70) is refused"
else fail "T06-AC-10: a no-result session's reservation did not refuse the next selection (first [$nr1], second [$out], unknown $(rv "$nrf" noresult unknown_usd), exposure $(rv "$nrf" noresult exposure_usd))"; fi
rNs=$tmp/rNs
cap "$rNs" "$T" select --profiles noresult --claim "$(unit "$rNs" x node NS1)"
cap "$rNs" "$T" settle --profile noresult --claim "$(unit "$rNs" x node NS1)" --basis reported --cost 0.05
cap "$rNs" "$T" select --profiles noresult --claim "$(unit "$rNs" x node NS2)"
if [ "$out" = noresult ]; then
	pass "T06-AC-10: a settled result (0.05) instead releases its reservation: the same profile admits the next selection (0.05 + 0.40 within 0.70)"
else fail "T06-AC-10: a settled result did not release its reservation (out [$out], err [$err])"; fi
rNx=$tmp/rNx
nxf=$rNx/state/capacities.json
cap "$rNx" "$T" select --profiles unk --claim "$(unit "$rNx" x node NX1)"
nxb=$(rv "$nxf" unk exposure_usd)
cap "$rNx" "$T" settle --profile unk --claim "$(unit "$rNx" x node NX1)" --basis none
if [ "$nxb" = 0.4 ] && rec "$nxf" unk exposure_usd ">=$nxb"; then
	pass "T06-AC-10: the exposure after a session ended with no result is not lower than before it (0.40 before)"
else fail "T06-AC-10: the exposure fell when a session ended with no result (before $nxb, after $(rv "$nxf" unk exposure_usd))"; fi
if rec "$nxf" unk exposure_usd 0.65 && rec "$nxf" unk reserved_usd 0.4 && rec "$nxf" unk unknown_usd 0.25 && ident "$nxf" unk; then
	pass "T06-AC-10: it keeps the whole reservation (0.40) as exposure and adds the unknown charge (0.25): 0.65"
else fail "T06-AC-10: the exposure after a no-result session is not reservation + unknown charge (exposure $(rv "$nxf" unk exposure_usd), reserved $(rv "$nxf" unk reserved_usd), unknown $(rv "$nxf" unk unknown_usd))"; fi
rUo=$tmp/rUo
uof=$rUo/state/capacities.json
cap "$rUo" "$T" select --profiles unkonly --claim "$(unit "$rUo" x node UO1)"
uo1=$out
cap "$rUo" "$T" settle --profile unkonly --claim "$(unit "$rUo" x node UO1)" --basis unknown --cost 0.01
cap "$rUo" "$T" select --profiles unkonly --claim "$(unit "$rUo" x node UO2)"
uo2=$out
cap "$rUo" "$T" settle --profile unkonly --claim "$(unit "$rUo" x node UO2)" --basis unknown
cap "$rUo" "$T" select --profiles unkonly --claim "$(unit "$rUo" x node UO3)"
if [ "$uo1" = unkonly ] && [ "$uo2" = unkonly ] && isnone && rec "$uof" unkonly unknown_usd 0.4 && rec "$uof" unkonly settled_usd 0 &&
	rec "$uof" unkonly reserved_usd 0 && rec "$uof" unkonly exposure_usd 0.4; then
	pass "T06-AC-10: unknown charges alone can refuse: two unknown results (2 x 0.20, nothing settled or reserved) leave 0.40, and a third selection (0.40 + 0.40 against 0.70) is refused"
else fail "T06-AC-10: unknown charges did not count at admission (first [$uo1], second [$uo2], third [$out], unknown $(rv "$uof" unkonly unknown_usd), exposure $(rv "$uof" unkonly exposure_usd))"; fi

echo "== T06-AC-5: a metered result with no authoritative cost is charged as unknown, never settled as 0"
rNc=$tmp/rNc
ncf=$rNc/state/capacities.json
cap "$rNc" "$T" select --profiles unk --claim "$(unit "$rNc" x node NC1)"
cap "$rNc" "$T" settle --profile unk --claim "$(unit "$rNc" x node NC1)" --basis reported
nc1=$rc
if [ "$nc1" = 0 ] && rec "$ncf" unk unknown_usd 0.25 && rec "$ncf" unk settled_usd 0 && rec "$ncf" unk reserved_usd 0 && ident "$ncf" unk; then
	pass "T06-AC-5: a reported result with no cost is not authoritative: it is charged SPEND_UNKNOWN_USD (0.25) as unknown, and settles nothing"
else fail "T06-AC-5: settle --basis reported with no --cost (rc $nc1; unknown $(rv "$ncf" unk unknown_usd), settled $(rv "$ncf" unk settled_usd), reserved $(rv "$ncf" unk reserved_usd))"; fi
cap "$rNc" "$T" select --profiles unk --claim "$(unit "$rNc" x node NC2)"
cap "$rNc" "$T" settle --profile unk --claim "$(unit "$rNc" x node NC2)" --basis reported --cost -0.5
nc2=$rc
if [ "$nc2" = 0 ] && rec "$ncf" unk unknown_usd 0.5 && rec "$ncf" unk settled_usd 0 && rec "$ncf" unk reserved_usd 0; then
	pass "T06-AC-5: a negative cost is not authoritative either: it is charged as unknown, and never lowers the settled spend"
else fail "T06-AC-5: settle --basis reported --cost -0.5 (rc $nc2; unknown $(rv "$ncf" unk unknown_usd), settled $(rv "$ncf" unk settled_usd))"; fi

echo "== T06-AC-12: fail closed on missing or corrupt accounting"
rFu=$tmp/rFu
cap "$rFu" "$T" select --profiles metered --claim "$(unit "$rFu" x node F1)"
if [ "$out" = metered ] && [ -f "$rFu/state/capacities.json" ] && [ -f "$rFu/state/capacities.initialized" ]; then
	pass "T06-AC-12: a true first use (no ledger, no marker) initializes the ledger and writes the marker"
else fail "T06-AC-12: the first use did not select and initialize (out [$out], ledger $( [ -f "$rFu/state/capacities.json" ] && echo yes || echo no ), marker $( [ -f "$rFu/state/capacities.initialized" ] && echo yes || echo no ))"; fi
rF0=$tmp/rF0
cap "$rF0" "$T" select --profiles plain --claim "$(unit "$rF0" x node P0)"
ledger=$rF0/state/capacities.json
cp "$ledger" "$tmp/ledger.good" 2>/dev/null
printf 'not json {\n' >"$ledger"
cp "$ledger" "$tmp/ledger.bad" 2>/dev/null
cap "$rF0" "$T" select --profiles metered --claim "$(unit "$rF0" x node M1)"
if isnone && [ "$(nerr metered)" = 1 ] && cmp -s "$ledger" "$tmp/ledger.bad"; then
	pass "T06-AC-12: a corrupt ledger makes a metered profile ineligible, with one status line, and is left as it is"
else fail "T06-AC-12: a corrupt ledger (out [$out], status lines naming metered: $(nerr metered), ledger changed: $(cmp -s "$ledger" "$tmp/ledger.bad" || echo yes))"; fi
cap "$rF0" "$T" select --profiles plain --claim "$(unit "$rF0" x node P1)"
if [ "$out" = plain ]; then
	pass "T06-AC-12: a non-metered profile proceeds without the spending record, while the ledger is corrupt"
else fail "T06-AC-12: the non-metered profile did not proceed (out [$out], err [$err])"; fi
cp "$tmp/ledger.good" "$ledger" 2>/dev/null
cap "$rF0" "$T" select --profiles metered --claim "$(unit "$rF0" x node M2)"
if [ "$out" = metered ]; then
	pass "T06-AC-12: the metered profile is selectable again once the ledger is readable"
else fail "T06-AC-12: the metered profile stayed ineligible after the ledger was readable (out [$out], err [$err])"; fi
rF1=$tmp/rF1
mkdir -p "$rF1/state/capacities.json"
cap "$rF1" "$T" select --profiles metered --claim "$(unit "$rF1" x node M1)"
if isnone && [ "$(nerr metered)" = 1 ] && [ -d "$rF1/state/capacities.json" ]; then
	pass "T06-AC-12: a ledger that cannot be read (a folder in its place) makes the metered profile ineligible, with one status line"
else fail "T06-AC-12: an unreadable ledger (out [$out], status lines naming metered: $(nerr metered))"; fi
rF2=$tmp/rF2
cap "$rF2" "$T" select --profiles plain --claim "$(unit "$rF2" x node P0)"
chmod 555 "$rF2/state"
if [ -w "$rF2/state" ]; then
	fail "T06-AC-12: the state folder could not be made read-only here (it stays writable), so the unwritable record cannot be tested"
else
	cap "$rF2" "$T" select --profiles metered --claim "$(unit "$rF2" x node M1)"
	if isnone && [ "$(nerr metered)" = 1 ]; then
		pass "T06-AC-12: a record that cannot be written makes the metered profile ineligible, with one status line, and starts nothing"
	else fail "T06-AC-12: an unwritable record (out [$out], status lines naming metered: $(nerr metered))"; fi
fi
chmod 755 "$rF2/state"
rF3=$tmp/rF3
cap "$rF3" "$T" select --profiles plain --claim "$(unit "$rF3" x node P0)"
rm -f "$rF3/state/capacities.json"
cap "$rF3" "$T" select --profiles metered --claim "$(unit "$rF3" x node M1)"
if isnone && [ "$(nerr metered)" = 1 ] && [ ! -e "$rF3/state/capacities.json" ]; then
	pass "T06-AC-12: a ledger deleted after its marker was written is ineligible for a metered profile, with one status line, and is not recreated"
else fail "T06-AC-12: a deleted ledger (out [$out], status lines naming metered: $(nerr metered), ledger back: $([ -e "$rF3/state/capacities.json" ] && echo yes || echo no))"; fi

echo "== T06-AC-12: a ledger that is corrupt or missing after its marker is left as it is, and a metered profile starts nothing until it is readable"
rF4=$tmp/rF4
f4=$rF4/state/capacities.json
cap "$rF4" "$T" select --profiles plain --claim "$(unit "$rF4" x node P0)"
printf 'not json {\n' >"$f4"
cp "$f4" "$tmp/ledger4.bad" 2>/dev/null
cap "$rF4" "$T" select --profiles plain --claim "$(unit "$rF4" x node P1)"
f4p=$out
if [ "$f4p" = plain ] && cmp -s "$f4" "$tmp/ledger4.bad"; then
	pass "T06-AC-12: a non-metered selection proceeds on a corrupt ledger and leaves it byte for byte as it was"
else fail "T06-AC-12: a non-metered selection on a corrupt ledger (out [$f4p], ledger changed: $(cmp -s "$f4" "$tmp/ledger4.bad" || echo yes))"; fi
cap "$rF4" "$T" select --profiles metered --claim "$(unit "$rF4" x node M1)"
if isnone && [ "$(nerr metered)" = 1 ] && cmp -s "$f4" "$tmp/ledger4.bad"; then
	pass "T06-AC-12: the metered profile is still refused after that selection, with one status line: the corrupt ledger was not replaced by an empty one"
else fail "T06-AC-12: the metered profile after a non-metered selection on a corrupt ledger (out [$out], status lines naming metered: $(nerr metered), ledger changed: $(cmp -s "$f4" "$tmp/ledger4.bad" || echo yes))"; fi
rF5=$tmp/rF5
f5=$rF5/state/capacities.json
cap "$rF5" "$T" select --profiles plain --claim "$(unit "$rF5" x node P0)"
rm -f "$f5"
cap "$rF5" "$T" select --profiles plain --claim "$(unit "$rF5" x node P1)"
f5p=$out
if [ "$f5p" = plain ] && [ ! -e "$f5" ]; then
	pass "T06-AC-12: a non-metered selection proceeds while the ledger is missing after its marker, and does not recreate the ledger"
else fail "T06-AC-12: a non-metered selection on a ledger deleted after its marker (out [$f5p], ledger back: $([ -e "$f5" ] && echo yes || echo no))"; fi
cap "$rF5" "$T" select --profiles metered --claim "$(unit "$rF5" x node M1)"
if isnone && [ "$(nerr metered)" = 1 ] && [ ! -e "$f5" ]; then
	pass "T06-AC-12: the metered profile is still refused after that selection, with one status line, and the ledger stays missing"
else fail "T06-AC-12: the metered profile after a non-metered selection with the ledger deleted (out [$out], status lines naming metered: $(nerr metered), ledger back: $([ -e "$f5" ] && echo yes || echo no))"; fi

echo "== T06-AC-13: the admission budget and the provider's own cap"
rPC=$tmp/rPC
cap "$rPC" "$T" provider --profile capd --cap 2
cap "$rPC" "$T" select --profiles capd --claim "$(unit "$rPC" x node C1)"
if isnone && rec "$rPC/state/capacities.json" capd provider_cap_usd 2 && rec "$rPC/state/capacities.json" capd admission_limit_usd 5; then
	pass "T06-AC-13: a provider cap (2.00) below the admission budget (5.00) makes the profile ineligible; both numbers are recorded"
else fail "T06-AC-13: the provider cap did not refuse capd (out [$out], cap $(rv "$rPC/state/capacities.json" capd provider_cap_usd), limit $(rv "$rPC/state/capacities.json" capd admission_limit_usd))"; fi
cap "$rPC" "$T" provider --profile capd --cap 10
cap "$rPC" "$T" select --profiles capd --claim "$(unit "$rPC" x node C2)"
if [ "$out" = capd ]; then
	pass "T06-AC-13: a provider cap above the admission budget does not refuse the profile"
else fail "T06-AC-13: a cap above the budget refused capd (out [$out], err [$err])"; fi
cap "$rPC" "$T" provider --profile capd --balance 0.5
if rec "$rPC/state/capacities.json" capd balance_usd 0.5 && rec "$rPC/state/capacities.json" capd admission_limit_usd 5; then
	pass "T06-AC-13: a provider-reported balance is recorded apart from the admission budget, which it leaves as it was"
else fail "T06-AC-13: the balance is not recorded apart from the budget (balance $(rv "$rPC/state/capacities.json" capd balance_usd), limit $(rv "$rPC/state/capacities.json" capd admission_limit_usd))"; fi

echo "== T06-AC-15: refresh clears a balance hold and a cooldown"
rR=$tmp/rR
cap "$rR" "$T" hold --profile rfsh --kind cooldown --until "$((T + 3600))"
cap "$rR" "$T" select --profiles rfsh --claim "$(unit "$rR" x node R1)"
r1o=$out
cp "$tmp/key" "$tmp/key.before"
cap "$rR" "$T" refresh --profile rfsh
rfo=$rc rfe=$err
cap "$rR" "$T" select --profiles rfsh --claim "$(unit "$rR" x node R2)"
if case $r1o in none | none:*) true ;; *) false ;; esac && [ "$rfo" = 0 ] && [ "$out" = rfsh ] && cmp -s "$tmp/key" "$tmp/key.before" &&
	[ "$(printf '%s\n' "$rfe" | grep -c rfsh)" = 1 ]; then
	pass "T06-AC-15: refresh clears a cooldown: the profile is eligible again, with one status line, and its credential is unchanged"
else fail "T06-AC-15: refresh of a cooldown (before [$r1o], refresh rc [$rfo], after [$out], status lines naming rfsh [$(printf '%s\n' "$rfe" | grep -c rfsh)])"; fi
cap "$rR" "$T" hold --profile rfb --kind balance
cap "$rR" "$T" select --profiles rfb --claim "$(unit "$rR" x node R3)"
b1=$out
cap "$rR" "$T" refresh --profile rfb
rbe=$err
cap "$rR" "$T" select --profiles rfb --claim "$(unit "$rR" x node R4)"
if case $b1 in none | none:*) true ;; *) false ;; esac && [ "$out" = rfb ] && [ "$(printf '%s\n' "$rbe" | grep -c rfb)" = 1 ]; then
	pass "T06-AC-15: refresh clears a balance hold, with one status line"
else fail "T06-AC-15: refresh of a balance hold (before [$b1], after [$out])"; fi
f=$(sess "$rR" rej node J1 rejp); ev "$f" 1.00 "$r5" rejected
cap "$rR" "$T" refresh --profile rejp
cap "$rR" "$T" select --profiles rejp --claim "$(unit "$rR" x node R5)"
if isnone && rec "$rR/state/capacities.json" rejp hard true && [ "$(rv "$rR/state/capacities.json" rejp windows.five_hour.status)" = '"rejected"' ]; then
	pass "T06-AC-15: refresh does not clear a rejected usage window: the profile stays refused until the window resets"
else fail "T06-AC-15: refresh cleared a rejected window (out [$out])"; fi
cap "$rR" "$T" refresh --profile nocred
cap "$rR" "$T" select --profiles nocred --claim "$(unit "$rR" x node R6)"
if isnone && rec "$rR/state/capacities.json" nocred available false; then
	pass "T06-AC-15: refresh does not supply a missing credential: the profile stays refused"
else fail "T06-AC-15: refresh made a profile without its credential eligible (out [$out])"; fi

echo "== T06-AC-4: an unusable usage.py keeps the stored windows, and is said once per selection"
# A scheduler copy whose usage.py cannot be imported: capacity.py then reads no window and makes no usage hold.
nu=$tmp/T06nousage
mkdir -p "$nu/sched/harnesses" "$nu/data/state"
cp "$src/capacity.py" "$nu/sched/capacity.py"
cp "$src"/harnesses/*.py "$nu/sched/harnesses/"
[ -f "$src/harness.py" ] && cp "$src/harness.py" "$nu/sched/harness.py"
printf 'raise ValueError("fake")\n' >"$nu/sched/usage.py"
# The ledger holds a rejected 5-hour window and a sample for each of two profiles; the first (no credential) is refused,
# so the selection tries both.
nuw='{"five_hour":{"resetsAt":'$r5',"utilization":1.0,"status":"rejected","observed":'$((T - 600))'}}'
nus='[['$((T - 600))',1.0,'$r5']]'
printf '{"profiles":{"nocred":{"windows":%s,"samples5h":%s},"plain":{"windows":%s,"samples5h":%s}}}\n' \
	"$nuw" "$nus" "$nuw" "$nus" >"$nu/data/state/capacities.json"
nuo=$(NOODLEBOT_DATA=$nu/data HOME=$home SCHED_START_GAP=60 python3 -I "$nu/sched/capacity.py" --now "$T" \
	select --profiles nocred,plain --claim "$(unit "$nu/data" x node N1)" 2>"$nu/err.txt")
nurc=$? nuerr=$(cat "$nu/err.txt" 2>/dev/null)
nuj=$(python3 -I -c '
import json, sys
led = json.load(open(sys.argv[1]))["profiles"]
want = json.loads(sys.argv[2])
for n in ("nocred", "plain"):
    en = led.get(n, {})
    if en.get("windows") != want:
        print("windows of %s: %s" % (n, json.dumps(en.get("windows"))))
        sys.exit(1)
    if en.get("samples5h") != json.loads(sys.argv[3]):
        print("samples5h of %s: %s" % (n, json.dumps(en.get("samples5h"))))
        sys.exit(1)
print("kept")
' "$nu/data/state/capacities.json" "$nuw" "$nus" 2>&1)
# T06 Q4 (fail closed): a stored rejected window not yet reset still holds, so neither profile is selected.
nuh='five-hour window rejected'
if [ "$nurc" = 0 ] && [ "$nuo" = "none: nocred: credential missing or unreadable; $nuh; plain: $nuh" ] && [ "$nuj" = kept ]; then
	pass "T06-AC-4: with usage.py unusable a selection leaves every profile's stored windows and 5-hour samples as they were"
else fail "T06-AC-4: an unusable usage.py changed the stored windows or samples (rc [$nurc], out [$nuo], $nuj)"; fi
nun=$(printf '%s\n' "$nuerr" | grep -c 'no usage window is read')
if [ "$nun" = 1 ]; then
	pass "T06-AC-4: with usage.py unusable a selection of two profiles says that no usage window is read on one line"
else fail "T06-AC-4: lines saying that no usage window is read: $nun, want 1 (stderr [$nuerr])"; fi

echo "== T06-AC-4: with usage.py unusable a stored rejected window not yet reset still holds (owner Q4, fail closed)"
# nsel <plain's stored windows, JSON> <extra select flags> <profiles>: a fresh ledger in the no-usage scheduler copy with
# those windows on plain (and none on rfsh), then the selection; sets nuo and nurc.
nsel() {
	nn=$((${nn:-0} + 1))
	printf '{"profiles":{"plain":{"windows":%s,"samples5h":[]}}}\n' "$1" >"$nu/data/state/capacities.json"
	nuo=$(NOODLEBOT_DATA=$nu/data HOME=$home SCHED_START_GAP=60 python3 -I "$nu/sched/capacity.py" --now "$T" \
		select --profiles "$3" $2 --claim "$(unit "$nu/data" x node Q$nn)" 2>/dev/null)
	nurc=$?
}
nrej='{"five_hour":{"resetsAt":'$r5',"utilization":1.0,"status":"rejected","observed":'$((T - 600))'}}'
nsel "$nrej" "" plain
if [ "$nurc" = 0 ] && [ "$nuo" = "none: plain: $nuh" ]; then
	pass "T06-AC-4: with usage.py unusable a profile whose stored window is rejected and not yet reset is refused, the reason naming the window"
else fail "T06-AC-4: unusable usage.py, stored rejected window: want [none: plain: $nuh], got rc [$nurc], out [$nuo]"; fi
nsel "$nrej" "" plain,rfsh
if [ "$nurc" = 0 ] && [ "$nuo" = rfsh ]; then
	pass "T06-AC-4: with usage.py unusable the refused profile is passed over and the profile with no stored window is selected"
else fail "T06-AC-4: unusable usage.py, plain held and rfsh without a window: want [rfsh], got rc [$nurc], out [$nuo]"; fi
nsel '{"five_hour":{"resetsAt":'$((T - 100))',"utilization":1.0,"status":"rejected","observed":'$((T - 9000))'}}' "" plain
if [ "$nurc" = 0 ] && [ "$nuo" = plain ]; then
	pass "T06-AC-4: with usage.py unusable a stored rejected window that has already reset holds nothing"
else fail "T06-AC-4: unusable usage.py, rejected window already reset: want [plain], got rc [$nurc], out [$nuo]"; fi
nsel '{"five_hour":{"resetsAt":'$r5',"utilization":0.1,"status":"allowed","observed":'$((T - 600))'}}' "" plain
if [ "$nurc" = 0 ] && [ "$nuo" = plain ]; then
	pass "T06-AC-4: with usage.py unusable a stored allowed window holds nothing"
else fail "T06-AC-4: unusable usage.py, stored allowed window: want [plain], got rc [$nurc], out [$nuo]"; fi
nsel "$nrej" --priority plain
if [ "$nurc" = 0 ] && [ "$nuo" = "none: plain: $nuh" ]; then
	pass "T06-AC-4: with usage.py unusable a stored rejected window not yet reset is a hard hold that --priority does not pass"
else fail "T06-AC-4: unusable usage.py, --priority with a stored rejected window: want [none: plain: $nuh], got rc [$nurc], out [$nuo]"; fi

S45_SLICE_3=1 python3 -I -B "$src/testdata/S45/capacity-cases.py" "$src" "$tmp/S45-capacity" ||
	fail "S45-AC-2/S45-AC-3 slice 3 capacity checks"

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all capacity checks"
