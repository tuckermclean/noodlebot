#!/bin/sh
# T08 slice 1 (T08-AC-1, -2, -3): scheduler/capacity.py admits no metered selection whose reservation would take the
# month's metered spend, across every metered profile, past MONTHLY_USD of $HOME/.config/noodlebot/budget. The month is the
# UTC month of --now; its spend is the settled and unknown charges dated in it plus the reservations held now. Every check
# prints PASS or FAIL on a line of its own and the file runs to its end.
#   sh scheduler/capacity-t08.test.sh   (make test)
#
# The interface this file fixes (the rest is T06's, see capacity.test.sh):
#   $HOME/.config/noodlebot/budget   KEY=value lines; MONTHLY_USD=<non-negative number>. No file: T06 as it is.
#   A refusal by the month: "monthly budget" in the select's "none: " line, even under the profile's own SPEND_LIMIT_USD.
#   A file that is present but unreadable, without a MONTHLY_USD line, or whose value is not a non-negative number
#   refuses every metered selection (a subscription profile is still selected) with exactly one status line on stderr
#   per select call, which never repeats the file's text.
#   settle dates its charge by --now; a running session is never stopped and its settled cost counts even past the budget.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/T08-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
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
	METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD MAX_SESSIONS COOLDOWN MONTHLY_USD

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
prof() { n=$1; shift; printf '%s\n' "$@" >"$home/.config/noodlebot/profiles/$n"; }
# Two metered profiles far under their own limit (reserve 3, unknown charge 2) and one subscription profile.
prof mon1 AUTH=api-key "TOKEN_FILE=$tmp/key" METERED=1 SPEND_LIMIT_USD=100 SPEND_RESERVE_USD=3 SPEND_UNKNOWN_USD=2
prof mon2 AUTH=api-key "TOKEN_FILE=$tmp/key" METERED=1 SPEND_LIMIT_USD=100 SPEND_RESERVE_USD=3 SPEND_UNKNOWN_USD=2
prof subs AUTH=api-key "TOKEN_FILE=$tmp/key"
bf=$home/.config/noodlebot/budget
budget() { rm -rf "$bf"; printf '%s\n' "$@" >"$bf"; }

# The fixed clock: mid-month, the last second of December and the first second of January.
NOW=$(date -u -d '2026-12-15 12:00:00 UTC' +%s)
DEC_END=$(date -u -d '2026-12-31 23:59:59 UTC' +%s)
JAN_START=$(date -u -d '2027-01-01 00:00:00 UTC' +%s)

cap() {
	_cd=$1 _cn=$2
	shift 2
	out=$(NOODLEBOT_DATA=$_cd HOME=$home SCHED_START_GAP=60 python3 -I "$src/capacity.py" --now "$_cn" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
cl() { mkdir -p "$1/state/repo/node/$2" && printf '%s' "$1/state/repo/node/$2"; }
# sel <root> <now> <profiles> <claim name>: a selection; sett <root> <now> <profile> <claim name> <settle args...>
sel() { cap "$1" "$2" select --profiles "$3" --claim "$(cl "$1" "$4")"; }
sett() { _r=$1 _n=$2 _p=$3 _c=$4; shift 4; cap "$_r" "$_n" settle --profile "$_p" --claim "$(cl "$_r" "$_c")" "$@"; }
isnone() { case $out in none | none:*) return 0 ;; esac; return 1; }
admitted() { [ "$rc" = 0 ] && [ "$out" = "$1" ]; }
# monthly: the last selection was refused by the month, not by a profile's own limit.
monthly() {
	isnone || return 1
	case $out in *"admission budget"*) return 1 ;; *"monthly budget"*) return 0 ;; esac
	return 1
}
nlines() { printf '%s\n' "$err" | grep -c .; }
# t <name> <cmd...>: PASS when the command succeeds; a FAIL shows the last selection's output.
t() {
	_n=$1; shift
	if "$@"; then pass "$_n"; else fail "$_n"; echo "  rc=$rc out=$out err=$err"; fi
}
numeq() { python3 -I -c 'import sys; sys.exit(0 if abs(float(sys.argv[1]) - float(sys.argv[2])) < 1e-9 else 1)' "$1" "$2" 2>/dev/null; }
rv() {   # rv <root> <profile> <field>: the profile record's top-level numeric/bool field, or absent
	python3 -I -c '
import json, sys
try:
    print(json.dumps(json.load(open(sys.argv[1] + "/state/capacities.json"))["profiles"][sys.argv[2]][sys.argv[3]]))
except Exception:
    print("absent")
' "$1" "$2" "$3"
}

echo "== T08-AC-1: no budget file admits as T06 does"
rm -rf "$bf"
r=$tmp/d-none
ok=1
for i in 1 2 3 4 5; do sel "$r" "$NOW" mon1,mon2 "n$i"; [ "$rc" = 0 ] && [ "$out" = mon1 ] || ok=0; done
t "T08-AC-1: no budget file: five reservations of 3 (15) are all admitted" test "$ok" = 1

echo "== T08-AC-1, T08-AC-2: the month's spend sums settled, unknown and reserved across both metered profiles"
budget MONTHLY_USD=10
r=$tmp/d-sum
sel "$r" "$NOW" mon1,mon2 c1; t "T08-AC-1: sum: first selection (0+3) is admitted" admitted mon1
sett "$r" "$NOW" mon1 c1 --basis reported --cost 4
sel "$r" "$NOW" mon2 c2; t "T08-AC-1: sum: 4 settled on mon1, the selection on mon2 (4+3) is admitted" admitted mon2
sett "$r" "$NOW" mon2 c2 --basis unknown
sel "$r" "$NOW" mon1 c3; t "T08-AC-1: sum: 4 settled + 2 unknown + 3 reserved (9) is admitted" admitted mon1
sel "$r" "$NOW" mon2 c4
t "T08-AC-1, T08-AC-2: sum: 4 settled (mon1) + 2 unknown (mon2) + 3 reserved + 3 new (12 > 10) is refused with monthly budget, both profiles under their own limit" monthly
sel "$r" "$NOW" mon1,mon2,subs c5
t "T08-AC-1: sum: with both metered profiles refused by the month, the subscription profile is selected" admitted subs

echo "== T08-AC-1: an exact fit is admitted"
r=$tmp/d-exact
sel "$r" "$NOW" mon1 c1; sett "$r" "$NOW" mon1 c1 --basis reported --cost 7
sel "$r" "$NOW" mon2 c2; t "T08-AC-1: 7 settled + 3 reserved is exactly 10: admitted" admitted mon2
sel "$r" "$NOW" mon1 c3; t "T08-AC-1: past an exact fit the next selection is refused with monthly budget" monthly

echo "== T08-AC-2: a result settled in the month counts in it"
r=$tmp/d-settled
sel "$r" "$NOW" mon1 c1; sett "$r" "$NOW" mon1 c1 --basis reported --cost 8
sel "$r" "$NOW" mon2 c2; t "T08-AC-2: 8 settled (mon1) + 3 for mon2 (11 > 10) is refused with monthly budget" monthly

echo "== T08-AC-2: unknown charges count in the month"
r=$tmp/d-unk
ok=1
for i in 1 2 3 4; do sel "$r" "$NOW" mon1,mon2 "u$i"; [ "$rc" = 0 ] && ! isnone || ok=0; sett "$r" "$NOW" mon1 "u$i" --basis unknown; done
t "T08-AC-2: four selections each settled as unknown (0..6 spent) were admitted" test "$ok" = 1
sel "$r" "$NOW" mon2 u5; t "T08-AC-2: 8 unknown + 3 reserve (11 > 10) is refused with monthly budget" monthly

echo "== T08-AC-2: reservations count, across profiles"
r=$tmp/d-res
sel "$r" "$NOW" mon1 c1; sel "$r" "$NOW" mon2 c2; sel "$r" "$NOW" mon1 c3
t "T08-AC-2: three reservations of 3 (9) are admitted" admitted mon1
sel "$r" "$NOW" mon2 c4; t "T08-AC-2: 9 reserved + 3 (12 > 10) is refused with monthly budget" monthly

echo "== T08-AC-2: charges are counted by their UTC month; the next month starts at 0"
r=$tmp/d-month
sel "$r" "$DEC_END" mon1 c1; sett "$r" "$DEC_END" mon1 c1 --basis reported --cost 9
sel "$r" "$DEC_END" mon2 c2
t "T08-AC-2: 9 settled in December, the last second 2026-12-31T23:59:59Z still counts: refused with monthly budget" monthly
sel "$r" "$JAN_START" mon2 c2
t "T08-AC-2: at 2027-01-01T00:00:00Z the December charge is not counted: the selection succeeds" admitted mon2
sel "$r" "$JAN_START" mon1 c3; sel "$r" "$JAN_START" mon1 c4
t "T08-AC-2: January starts at 0: three reservations (9) are admitted" admitted mon1
sel "$r" "$JAN_START" mon2 c5; t "T08-AC-2: the fourth reservation in January (12 > 10) is refused with monthly budget" monthly
sett "$r" "$JAN_START" mon2 c2 --basis reported --cost 8
sett "$r" "$JAN_START" mon1 c3 --basis none
sett "$r" "$JAN_START" mon1 c4 --basis none
sel "$r" "$JAN_START" mon2 c6; t "T08-AC-2: January charges (8 settled + 4 unknown) count in January: refused with monthly budget" monthly

echo "== T08-AC-3: a running session is not stopped and its cost is settled into the month"
r=$tmp/d-run
s=$r/state/repo/node/S1
mkdir -p "$s" && printf 'mon1\n' >"$s/profile"
sh "$tmp/bin/run-session.sh" &
lastpid=$!
pids="$pids $lastpid"
printf '%s\n' "$lastpid" >"$s/session.pid"
wait_until 5 grep -q run-session.sh "/proc/$lastpid/cmdline"
cap "$r" "$NOW" select --profiles mon1 --claim "$s"; t "T08-AC-3: the session's selection is admitted" admitted mon1
sel "$r" "$NOW" mon2 c2; sett "$r" "$NOW" mon2 c2 --basis reported --cost 4
sel "$r" "$NOW" mon2 c3; t "T08-AC-3: 4 settled + 3 running + 3 new (10) reaches the budget exactly and is admitted" admitted mon2
sel "$r" "$NOW" mon1,mon2 c4; t "T08-AC-3: past the budget a further selection is refused with monthly budget" monthly
t "T08-AC-3: the running session is not stopped" kill -0 "$lastpid"
t "T08-AC-3: its claim is untouched (still running)" numeq "$(rv "$r" mon1 running)" 1
t "T08-AC-3: its claim is untouched (its reservation of 3 still held)" numeq "$(rv "$r" mon1 reserved_usd)" 3
cap "$r" "$NOW" release --profile mon2 --claim "$(cl "$r" c3)"
cap "$r" "$NOW" settle --profile mon1 --claim "$s" --basis reported --cost 20
t "T08-AC-3: the running session's settle records its cost of 20 on the profile" numeq "$(rv "$r" mon1 settled_usd)" 20
sel "$r" "$NOW" mon2 c5; t "T08-AC-3: its cost counts in the month even past the budget: the following selection is refused" monthly

echo "== T08-AC-1: an unreadable or invalid budget file fails closed, with one status line per select"
for form in dir noline nan negative; do
	case $form in
	dir) rm -rf "$bf"; mkdir "$bf" ;;
	noline) budget '# the monthly budget' 'OTHER_KEY=marker-xyz-91' ;;
	nan) budget 'MONTHLY_USD=zz-marker-77' ;;
	negative) budget 'MONTHLY_USD=-5' ;;
	esac
	r=$tmp/d-$form
	sel "$r" "$NOW" mon1,mon2,subs f1
	t "T08-AC-1: $form: the subscription profile is still selected" admitted subs
	t "T08-AC-1: $form: one status line for a selection naming two metered profiles" test "$(nlines)" = 1
	case $err in *marker*) echo "  err=$err"; fail "T08-AC-1: $form: the status line repeats the file's text" ;; *) pass "T08-AC-1: $form: the status line does not repeat the file's text" ;; esac
	sel "$r" "$NOW" mon1,mon2 f2
	t "T08-AC-1: $form: every metered profile is refused" isnone
	t "T08-AC-1: $form: one status line for that selection too" test "$(nlines)" = 1
	case $out in *marker*) fail "T08-AC-1: $form: the refusal repeats the file's text" ;; *) pass "T08-AC-1: $form: the refusal does not repeat the file's text" ;; esac
done
rm -rf "$bf"

[ "$fails" -eq 0 ]
