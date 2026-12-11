#!/bin/sh
# Tests scheduler/report.py: the monthly budget line of the status issue's Usage section (T08-AC-4). Every missing behaviour is
# a FAIL line of its own; the file runs to its end.
#   sh scheduler/report-t08.test.sh   (make test)
#
# The interface this file fixes (the spec leaves the format open; the implementer follows it):
#   source    the budget is MONTHLY_USD of $HOME/.config/noodlebot/budget (the report is run with HOME set to a scratch home, as
#             capacity.py reads it); the spend is capacity.py's: the UTC month of the report's clock ($NOODLEBOT_NOW), its settled
#             and unknown charges across every metered profile of the capacity record plus the reservations held now.
#   the line  exactly one line of the Usage section, above the "Profile <n>" lines, carries the month "YYYY-MM" (the 5-hour and
#             7-day lines name a reset's date and are not it). It shows the month's settled, unknown and reserved USD, the budget
#             and what remains, each a label followed by its amount to two decimals: a label containing "settled", "unknown",
#             "reserved", "budget" and "remain"; what remains is the budget less settled + unknown + reserved.
#   no file   no such line, and the section is what it is with the file but for that line.
# Scratch: $tmp/T08. Clock: 2026-12-15 12:00 UTC (the month 2026-12); the charge of 2026-11 must not count.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_LIVE MONTHLY_USD
pyc_setup
. "$fakegh_lib/report-units.sh"
. "$fakegh_lib/report-sessions.sh"
. "$fakegh_lib/capacity-t08.sh"
TZ=UTC; export TZ
ustatus_init
t8=$tmp/T08
mkdir -p "$t8"
T=$(date -u -d '2026-12-15 12:00:00 UTC' +%s)
T0=$(date -u -d '2026-11-20 12:00:00 UTC' +%s)
DEC=2026-12-15T12:00:00
JAN=2027-01-15T12:00:00
usagejson() {
	printf '{"updated": %s, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": %s, "status": "allowed", "observed": %s}, "seven_day": {"utilization": 0.4, "resetsAt": %s, "status": "allowed", "observed": %s}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9, "seven_day_margin": 0.1}}\n' \
		"$T" "$((T + 14400))" "$((T - 7200))" "$((T + 259200))" "$((T - 600))" >"$1"
}
# mk <case> <kind> [<budget>]: the case's runtime root with the ledger of <kind> (capacity.py's own commands at the clock T) and
# usage.json; with <budget> the case's budget file holds MONTHLY_USD=<budget>
mk() {
	mkdir -p "$t8/$1/state/proj"
	usagejson "$t8/$1/state/usage.json"
	t08_ledger "$src" "$t8/$1" "$t8/$1-w" "$2" "$T" "$T0" || echo "setup of $1 failed" >&2
	[ -z "${3:-}" ] || printf 'MONTHLY_USD=%s\n' "$3" >"$t8/$1-w/home/.config/noodlebot/budget"
}
# body <case> <ISO local time>: the report at that time (that day's status issue), HOME the case's scratch home; its Usage section in sec-<case>
body() {
	env PATH="$ubin:$PATH" HOME="$t8/$1-w/home" NOODLEBOT_NOW="$2" python3 -I "$src/report.py" --repo owner/repo --state "$t8/$1/state/proj" --worktrees "$tmp/worktrees/repo" --clone "$uclone" --owner owner 2>"$t8/err-$1"
	# the report's clock is a later day than the fixture's status issue: it opens that day's status issue, which is the one read
	uq "sorted([i for i in db['issues'].values() if i['title'].startswith('noodlebot log ${2%%T*}')], key=lambda i: int(i['number']))[-1]['body']" >"$t8/body-$1"
	awk '/^## Usage$/ {f=1; print; next} f && /^## / {exit} f' "$t8/body-$1" >"$t8/sec-$1"
}
# mline <case> <month>: the lines of the Usage section that carry the month, but for the window and profile lines
mline() { grep -F -- "$2" "$t8/sec-$1" | grep -vE '^- \*\*(5-hour|7-day|Profile )' >"$t8/ml-$1"; }
has() { if grep -qiE -- "$2" "$t8/ml-$1"; then pass "$3"; else fail "$3"; fi; }
hasnt() { if [ -s "$t8/ml-$1" ] && ! grep -qiE -- "$2" "$t8/ml-$1"; then pass "$3"; else fail "$3"; fi; }
one() { if [ "$(wc -l <"$t8/ml-$1")" -eq 1 ]; then pass "$2"; else fail "$2 ($(wc -l <"$t8/ml-$1") lines carry the month)"; fi; }
# facts <case> <settled> <unknown> <reserved> <budget> <remaining> <label>
facts() {
	_a=$(printf '%s' "$2" | sed 's/\./\\./g') _b=$(printf '%s' "$3" | sed 's/\./\\./g') _c=$(printf '%s' "$4" | sed 's/\./\\./g')
	_d=$(printf '%s' "$5" | sed 's/\./\\./g') _e=$(printf '%s' "$6" | sed 's/\./\\./g')
	has "$1" "settled[^0-9]{0,24}$_a([^0-9]|\$)" "T08-AC-4: $7: the line shows settled $2"
	has "$1" "unknown[^0-9]{0,24}$_b([^0-9]|\$)" "T08-AC-4: $7: the line shows unknown $3"
	has "$1" "reserved[^0-9]{0,24}$_c([^0-9]|\$)" "T08-AC-4: $7: the line shows reserved $4"
	has "$1" "budget[^0-9]{0,24}$_d([^0-9]|\$)" "T08-AC-4: $7: the line shows the budget $5"
	has "$1" "remain[a-z]*[^0-9-]{0,24}$_e([^0-9]|\$)" "T08-AC-4: $7: the line shows what remains, $6"
}

# dec: two metered profiles with settled, unknown and reserved charges in 2026-12, a charge of 7.77 in 2026-11
mk dec dec 10
body dec "$DEC"
ok "T08-AC-4 setup: the ledger of the month was made by capacity.py (two profiles)" sh -c "[ \"\$(python3 -I -c 'import json,sys; print(len(json.load(open(sys.argv[1]))[\"profiles\"]))' '$t8/dec/state/capacities.json')\" = 2 ]"
ok "T08-AC-4 setup: the report ran and has its Usage section" test -s "$t8/sec-dec"
mline dec 2026-12
one dec "T08-AC-4: the Usage section has one line that carries the month 2026-12"
facts dec 1.75 1.25 3.00 10.00 4.00 "two metered profiles, 2026-12"
hasnt dec '(^|[^0-9.])7\.77([^0-9]|$)' "T08-AC-4: the month's line does not carry the November charge 7.77"
first=$(grep -n '^- \*\*Profile ' "$t8/sec-dec" | head -n 1 | cut -d: -f1)
at=$(grep -nF 2026-12 "$t8/sec-dec" | grep -vE '^[0-9]+:- \*\*(5-hour|7-day|Profile )' | head -n 1 | cut -d: -f1)
if [ -n "$first" ] && [ -n "$at" ] && [ "$at" -lt "$first" ]; then pass "T08-AC-4: the monthly line is above the per-profile lines"; else fail "T08-AC-4: the monthly line (line '${at:-none}') is not above the first Profile line (line '${first:-none}')"; fi

# nof: the same ledger, no budget file
mkdir -p "$t8/nof/state/proj" "$t8/nof-w/home"
usagejson "$t8/nof/state/usage.json"
cp -p "$t8"/dec/state/capacities.* "$t8/nof/state/"   # the same ledger, a home with no budget file
body nof "$DEC"
ok "T08-AC-4 setup: with no budget file the report ran and has its Usage section" test -s "$t8/sec-nof"
mline nof 2026-12
ok "T08-AC-4: no budget file: no line of the Usage section carries the month" test ! -s "$t8/ml-nof"
ok "T08-AC-4: no budget file: the section is the one with the file but for the monthly line" sh -c "[ -s '$t8/ml-dec' ] && grep -vxF -f '$t8/ml-dec' '$t8/sec-dec' | cmp -s - '$t8/sec-nof'"
ok "T08-AC-4: no budget file: no line shows the budget 10.00" sh -c "! grep -qE '(^|[^0-9.])10\.00([^0-9]|\$)' '$t8/sec-nof'"

# jan: a charge in December, the report in January: nothing spent that month
mk jan old 10
body jan "$JAN"
mline jan 2027-01
one jan "T08-AC-4: a month with no spend: the Usage section has one line that carries the month 2027-01"
facts jan 0.00 0.00 0.00 10.00 10.00 "no spend in 2027-01"
hasnt jan '(^|[^0-9.])1\.75([^0-9]|$)' "T08-AC-4: no spend in 2027-01: the December charge 1.75 is not in the line"

# subs: only a subscription profile has charges (its settled 9.00 is no spend)
mk subs subs 10
body subs "$DEC"
mline subs 2026-12
one subs "T08-AC-4: a subscription profile alone: the Usage section has one line that carries the month 2026-12"
facts subs 0.00 0.00 0.00 10.00 10.00 "subscription charges only"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all T08 report checks"
