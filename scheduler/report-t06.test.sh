#!/bin/sh
# Tests scheduler/report.py: the status issue's Usage section per profile (T06-AC-8, T06-AC-13's report part, T06-AC-2's
# display part). Every missing behaviour is a FAIL line of its own; the file runs to its end.
#   sh scheduler/report-t06.test.sh   (make test)
#
# The interface this file fixes (the spec leaves the format open; the implementer follows it):
#   source    the profiles are those of $NOODLEBOT_DATA/state/capacities.json (the folder above the repository's state folder),
#             each with the record's fields (see scheduler/capacity.py). With no such file, or none with a profile, the
#             Usage section is today's, but for the reading age below.
#   profile   the profile's facts are on the lines of the Usage section that name the profile as a word (normally one line,
#             a bullet): its windows ("5-hour" and "7-day" with their percentages), the age of its reading (now - the
#             window's `observed`, in hours, minutes or seconds, with a unit: "2h", "120m", "10 min"), "eligible" or
#             "available" while it can be selected else the word "cooldown" while one runs, running/max as "1/2", a soft
#             hold's reason as the record gives it, and, for a metered profile, settled, unknown, reserved and exposure
#             each as a label followed by its USD amount to two decimals, and the admission budget (label containing
#             "admission") and the provider's own cap (label containing "provider") each followed by its amount.
#   no record the 5-hour and 7-day lines of today's section carry the age of the window's `observed` in usage.json (two hours, ten minutes).
# Scratch: $tmp/T06.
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
pyc_setup
. "$fakegh_lib/report-units.sh"
. "$fakegh_lib/report-sessions.sh"
. "$fakegh_lib/capacity-t06.sh"
TZ=UTC; export TZ
ustatus_init
t6=$tmp/T06
mkdir -p "$t6"
T=$(date +%s)
# usagejson <file>: today's usage.json, its 5-hour window observed two hours ago, its 7-day window ten minutes ago
usagejson() {
	printf '{"updated": %s, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": %s, "status": "allowed", "observed": %s}, "seven_day": {"utilization": 0.4, "resetsAt": %s, "status": "allowed", "observed": %s}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9, "seven_day_margin": 0.1}}\n' \
		"$T" "$((T + 14400))" "$((T - 7200))" "$((T + 259200))" "$((T - 600))" >"$1"
}
body() {
	env PATH="$ubin:$PATH" python3 -I "$src/report.py" --repo owner/repo --state "$t6/$1/state/proj" --worktrees "$tmp/worktrees/repo" --clone "$uclone" --owner owner 2>"$t6/err-$1"
	uq "db['issues']['$ustatus']['body']" >"$t6/body-$1"
	awk '/^## Usage$/ {f=1; print; next} f && /^## / {exit} f' "$t6/body-$1" >"$t6/sec-$1"
}
mk() { mkdir -p "$t6/$1/state/proj"; usagejson "$t6/$1/state/usage.json"; }
# line <case> <profile>: the lines of the case's Usage section that name the profile
line() { grep -iw -- "$2" "$t6/sec-$1" >"$t6/l-$1-$2"; }
# has <case> <profile> <ERE> <what>
has() { if grep -qiE -- "$3" "$t6/l-$1-$2"; then pass "$4"; else fail "$4"; fi; }
hasnt() { if [ -s "$t6/l-$1-$2" ] && ! grep -qiE -- "$3" "$t6/l-$1-$2"; then pass "$4"; else fail "$4"; fi; }   # a line of the profile there, without it

# rec: the capacity record is there
mk rec
t06_ledger "$src" "$t6/rec" "$t6/rec-w" "$T"
ok "T06-AC-8 setup: capacity.py made the record of four profiles" sh -c "[ \"\$(python3 -I -c 'import json,sys; print(len(json.load(open(sys.argv[1]))[\"profiles\"]))' '$t6/rec/state/capacities.json')\" = 4 ]"
body rec
ok "T06-AC-8 setup: the report ran and has its Usage section" test -s "$t6/sec-rec"
for p in alpha paid cooly delta; do
	line rec $p
	if [ -s "$t6/l-rec-$p" ]; then pass "T06-AC-8: the Usage section has a line for profile $p"; else fail "T06-AC-8: the Usage section has no line for profile $p"; fi
done
has rec alpha '5-hour[^0-9]*62%' "T06-AC-8: alpha shows its 5-hour window, 62%"
has rec alpha '7-day[^0-9]*40%' "T06-AC-8: alpha shows its 7-day window, 40%"
has rec alpha "$t06_age_2h" "T06-AC-2: alpha shows its reading's age, 2 hours (now - observed)"
has rec delta "$t06_age_10m" "T06-AC-2: delta shows its reading's age, 10 minutes (each profile's own)"
has rec cooly "$t06_age_50m" "T06-AC-2: cooly shows its reading's age, 50 minutes"
has rec delta '95%' "T06-AC-8: delta shows its 5-hour window, 95%"
has rec alpha '(^|[^a-z])(eligible|available)([^a-z]|$)' "T06-AC-8: alpha is shown as eligible (or available)"
has rec cooly 'cooldown' "T06-AC-8: cooly is shown as in a cooldown"
hasnt rec cooly '(^|[^a-z])(eligible|available)([^a-z]|$)' "T06-AC-8: a profile in a cooldown is not shown as eligible"
has rec alpha '(^|[^0-9])1/2([^0-9]|$)' "T06-AC-8: alpha shows running/max as 1/2"
has rec paid '(^|[^0-9])0/3([^0-9]|$)' "T06-AC-8: paid shows running/max as 0/3"
has rec delta 'projected 95%' "T06-AC-8: delta shows the throttle's reason, the soft hold the record gives"
hasnt rec alpha 'exposure' "T06-AC-8: a profile that is not metered shows no exposure"
has rec paid 'settled[^0-9]{0,24}0\.60' "T06-AC-8: paid shows settled 0.60"
has rec paid 'unknown[^0-9]{0,24}0\.25' "T06-AC-8: paid shows unknown 0.25"
has rec paid 'reserved[^0-9]{0,24}0\.40' "T06-AC-8: paid shows reserved 0.40"
has rec paid 'exposure[^0-9]{0,24}1\.25' "T06-AC-8: paid shows exposure 1.25 (settled + unknown + reserved)"
has rec paid 'admission[^0-9]{0,40}5\.00' "T06-AC-13: paid labels 5.00 as the admission budget"
has rec paid 'provider[^0-9]{0,40}3\.00' "T06-AC-13: paid labels 3.00 as the provider's own cap"
hasnt rec paid 'admission[^0-9]{0,40}3\.00' "T06-AC-13: the provider's cap is not the number labelled as the admission budget"
hasnt rec paid 'provider[^0-9]{0,40}5\.00' "T06-AC-13: the admission budget is not the number labelled as the provider's cap"

# none: no capacity record, today's section with the age of the usage.json windows
mk none
body none
ok "T06-AC-8 setup: with no capacity record the report ran and has its Usage section" test -s "$t6/sec-none"
ok "T06-AC-8: no capacity record: the 5-hour line is today's (62%)" grep -qE '^- \*\*5-hour\*\*.* 62%, resets ' "$t6/sec-none"
ok "T06-AC-8: no capacity record: the 7-day line is today's (40%)" grep -qE '^- \*\*7-day\*\*.* 40%, resets ' "$t6/sec-none"
ok "T06-AC-8: no capacity record: the throttle line is today's" grep -qxF -- '- **Throttle:** open (new sessions start)' "$t6/sec-none"
ok "T06-AC-8: no capacity record: no profile is listed" sh -c "! grep -qiwE 'alpha|paid|cooly|delta' '$t6/sec-none'"
ok "T06-AC-2: no capacity record: the 5-hour line shows the reading's age, 2 hours" sh -c "grep '^- \*\*5-hour\*\*' '$t6/sec-none' | grep -qiE '$t06_age_2h'"
ok "T06-AC-2: no capacity record: the 7-day line shows the reading's age, 10 minutes" sh -c "grep '^- \*\*7-day\*\*' '$t6/sec-none' | grep -qiE '$t06_age_10m'"
# empty: a record with no profile is no capacity record
mk empty
printf '{"profiles": {}}\n' >"$t6/empty/state/capacities.json"
body empty
ok "T06-AC-8: a record with no profile gives today's section, as no record does" cmp -s "$t6/sec-empty" "$t6/sec-none"
# refused: a profile capacity.py refuses is not shown eligible, whatever the record's fields say alone (review of S4)
elig='(^|[^a-z])(eligible|available)([^a-z]|$)'
hasnt rec paid "$elig" "T06-AC-13: paid, whose provider cap 3.00 is below the admission budget 5.00, is not shown eligible"
hasnt rec delta "$elig" "T06-AC-8: delta, under a soft hold, is not shown eligible"
mk ref
t06_extra "$src" "$t6/ref" "$t6/ref-w" "$T" tight roomy busy
body ref
ok "T06-AC-8 setup: the report ran over a record of tight, roomy and busy" test -s "$t6/sec-ref"
for p in tight roomy busy; do line ref $p; done
has ref roomy "$elig" "T06-AC-8: roomy, a metered profile whose exposure and reserve fit its budget, is shown eligible"
hasnt ref tight "$elig" "T06-AC-13: tight, whose exposure 1.60 plus reserve 0.50 exceeds its budget 2.00, is not shown eligible"
hasnt ref busy "$elig" "T06-AC-8: busy, at MAX_SESSIONS 1 through a pending claim, is not shown eligible"
# throttle: with every profile refused the Throttle line is not open; with one eligible it is not holding, whatever usage.json holds
throttle() { grep -F -- '- **Throttle:**' "$t6/sec-$1" >"$t6/thr-$1"; }
mk none-ok
t06_extra "$src" "$t6/none-ok" "$t6/none-ok-w" "$T" tight busy
body none-ok
throttle none-ok
ok "T06-AC-8: every profile refused: the Throttle line is there and does not say open" sh -c "[ -s '$t6/thr-none-ok' ] && ! grep -qi 'open' '$t6/thr-none-ok'"
mk one-ok
t06_extra "$src" "$t6/one-ok" "$t6/one-ok-w" "$T" tight roomy
sed 's/"hold": false, "reason": ""/"hold": true, "reason": "5-hour window projected 95% at the reset"/' "$t6/one-ok/state/usage.json" >"$t6/one-ok/state/u.tmp" && mv "$t6/one-ok/state/u.tmp" "$t6/one-ok/state/usage.json"
body one-ok
throttle one-ok
ok "T06-AC-8: one profile eligible: the Throttle line is there and does not say holding" sh -c "[ -s '$t6/thr-one-ok' ] && ! grep -qi 'holding' '$t6/thr-one-ok'"
# lapsed: a cooldown set at T-3600 until T-2700 was over when the report is made, though the record was last written before its end;
# the cooldown is read at the report's time, not taken from the record's stored reason (T06-AC-8, review of S4)
mk lapsed
t06_lapsed "$src" "$t6/lapsed" "$t6/lapsed-w" "$((T - 3600))"
body lapsed
ok "T06-AC-8 setup: the report ran over a record of lapsed, whose cooldown has ended" test -s "$t6/sec-lapsed"
line lapsed lapsed
has lapsed lapsed "$elig" "T06-AC-8: lapsed, whose cooldown ended before the report, is shown eligible"
hasnt lapsed lapsed 'cooldown' "T06-AC-8: lapsed, whose cooldown ended before the report, is not shown as in a cooldown"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all T06 report checks"
