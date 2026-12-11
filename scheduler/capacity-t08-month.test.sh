#!/bin/sh
# T08 slice 1 (T08-AC-2), the month's amounts: the UTC month whatever the local zone, the charges of a resumed session's
# earlier attempts, the reservations of ended sessions, and a malformed "months" entry in the ledger. A companion of
# capacity-t08.test.sh (kept apart for the file time budget). Every check prints PASS or FAIL on a line of its own.
#   sh scheduler/capacity-t08-month.test.sh   (make test)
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
prof() { n=$1; shift; printf '%s\n' "$@" >"$home/.config/noodlebot/profiles/$n"; }
printf 'stand-in\n' >"$tmp/key"
# Two metered profiles far under their own limit (reserve 3, unknown charge 2).
prof mon1 AUTH=api-key "TOKEN_FILE=$tmp/key" METERED=1 SPEND_LIMIT_USD=100 SPEND_RESERVE_USD=3 SPEND_UNKNOWN_USD=2
prof mon2 AUTH=api-key "TOKEN_FILE=$tmp/key" METERED=1 SPEND_LIMIT_USD=100 SPEND_RESERVE_USD=3 SPEND_UNKNOWN_USD=2
bf=$home/.config/noodlebot/budget
printf '%s\n' MONTHLY_USD=10 >"$bf"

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

echo "== T08-AC-2: the month is the UTC month, whatever the local time zone"
for tz in XXX-14 XXX+12; do
	TZ=$tz
	export TZ
	r=$tmp/d-tz-$tz
	sel "$r" "$DEC_END" mon1 c1; sett "$r" "$DEC_END" mon1 c1 --basis reported --cost 9
	sel "$r" "$DEC_END" mon2 c2
	t "T08-AC-2: TZ=$tz: 9 settled at 2026-12-31T23:59:59Z still counts in December: refused with monthly budget" monthly
	sel "$r" "$JAN_START" mon2 c2
	t "T08-AC-2: TZ=$tz: at 2027-01-01T00:00:00Z the December charge is not counted: admitted" admitted mon2
	unset TZ
done

echo "== T08-AC-2: a resumed session's earlier attempts count in the month"
r=$tmp/d-earlier
sel "$r" "$DEC_END" mon1 c1
t "T08-AC-2: earlier: the first selection is admitted" admitted mon1
sett "$r" "$DEC_END" mon1 c1 --basis reported --cost 1 --earlier-cost 5
sel "$r" "$DEC_END" mon2 c2
t "T08-AC-2: earlier: 1 + 5 earlier settled (6) + 3 new (9) is admitted" admitted mon2
sel "$r" "$DEC_END" mon2 c3
t "T08-AC-2: earlier: 6 settled (1 + 5 earlier) + 3 held + 3 new (12 > 10) is refused with monthly budget" monthly
sel "$r" "$JAN_START" mon2 c3
t "T08-AC-2: earlier: the earlier charges are dated by the settle's month: not counted in January" admitted mon2
r=$tmp/d-earlier-unk
sel "$r" "$DEC_END" mon1 c1; sett "$r" "$DEC_END" mon1 c1 --basis reported --cost 0 --earlier-unknown 4
sel "$r" "$DEC_END" mon2 c2
t "T08-AC-2: earlier-unknown: 4 earlier attempts charged as unknown (8) + 3 (11 > 10) is refused with monthly budget" monthly
sel "$r" "$JAN_START" mon2 c2
t "T08-AC-2: earlier-unknown: not counted in January: admitted" admitted mon2

echo "== T08-AC-2: the reservation of an ended session counts in the month it ended in"
r=$tmp/d-ended
sel "$r" "$DEC_END" mon1 c1; sett "$r" "$DEC_END" mon1 c1 --basis none
sel "$r" "$DEC_END" mon2 c2
t "T08-AC-2: ended: one ended session (2 unknown + 3 reserve) and 3 new (8) is admitted" admitted mon2
sett "$r" "$DEC_END" mon2 c2 --basis none
sel "$r" "$DEC_END" mon1 c3
t "T08-AC-2: ended: two ended sessions (4 unknown + 6 reserve) and 3 new (13 > 10) is refused with monthly budget" monthly
sel "$r" "$JAN_START" mon1 c3
t "T08-AC-2: ended: the ended reservations are dated in December: admitted at 2027-01-01T00:00:00Z" admitted mon1

echo "== T08-AC-2: a malformed months entry in the ledger makes a metered selection refuse"
for form in notdict amount; do
	r=$tmp/d-bad-$form
	sel "$r" "$NOW" mon1 c1
	python3 -I -c '
import json, sys
p = sys.argv[1] + "/state/capacities.json"
d = json.load(open(p))
d["profiles"]["mon1"]["months"] = "x" if sys.argv[2] == "notdict" else {"2026-12": {"settled_usd": "a", "unknown_usd": 0}}
json.dump(d, open(p, "w"))
' "$r" "$form"
	sel "$r" "$NOW" mon1,mon2 c2
	t "T08-AC-2: bad months ($form): the metered selection is refused" isnone
done

[ "$fails" -eq 0 ]
