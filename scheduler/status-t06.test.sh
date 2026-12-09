#!/bin/sh
# Tests scheduler/status.sh: one line per profile of the capacity record, and the reading's age (T06-AC-8, T06-AC-13's
# status.sh part, T06-AC-2's display part). Every missing behaviour is a FAIL line of its own; the file runs to its end.
#   sh scheduler/status-t06.test.sh   (make test)
#
# The interface this file fixes (the spec leaves the format open; the implementer follows it):
#   source    the profiles are those of $NOODLEBOT_DATA/state/capacities.json (see scheduler/capacity.py). With no such file,
#             or none with a profile, the screen is today's, but for the reading age below.
#   profile   exactly one line of the screen names the profile as a word; it carries the facts the report-t06 test names:
#             the windows ("5-hour" and "7-day" with their percentages), the reading's age (now - the window's `observed`, in
#             hours, minutes or seconds, with a unit: "2h", "120m", "10 min"), "eligible" or "available" while it can be
#             selected else "cooldown" while one runs, running/max as "1/2", a soft hold's reason, and for a metered profile
#             settled, unknown, reserved and exposure (a label and its USD amount to two decimals), the admission budget
#             (label containing "admission") and the provider's own cap (label containing "provider").
#   no record the usage: line carries the age of each window's `observed` in usage.json (the 5-hour one two hours, the 7-day ten minutes).
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
. "$src/testdata/lib/capacity-t06.sh"
# status.sh runs from a copy of the scheduler, over a runtime root of its own, with a fake forge (a gh that lists no PRs)
# and a fake token script; TZ=UTC: it prints the windows' resets in local time.
nb=$tmp/nb root=$tmp/root
mkdir -p "$nb/scheduler" "$tmp/bin" "$tmp/home/.config/noodlebot"
for f in "$src"/*; do case $f in *.test.sh) ;; *) [ -f "$f" ] && cp "$f" "$nb/scheduler/" ;; esac; done
[ -f "$src/harness.py" ] && { mkdir -p "$nb/scheduler/harnesses"; cp "$src"/harnesses/*.py "$nb/scheduler/harnesses/"; }
[ -f "$src/forge.py" ] && { mkdir -p "$nb/scheduler/forges"; cp "$src"/forges/*.py "$nb/scheduler/forges/"; }
printf '#!/bin/sh\necho fake-token\n' >"$tmp/home/.config/noodlebot/token"
chmod +x "$tmp/home/.config/noodlebot/token"
printf '#!/bin/sh\necho "[]"\nexit 0\n' >"$tmp/bin/gh"
chmod +x "$tmp/bin/gh"
T06=$tmp/T06
mkdir -p "$T06"
T=$(date +%s)
usagejson() {
	printf '{"updated": %s, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": %s, "status": "allowed", "observed": %s}, "seven_day": {"utilization": 0.4, "resetsAt": %s, "status": "allowed", "observed": %s}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9, "seven_day_margin": 0.1}}\n' \
		"$T" "$((T + 14400))" "$((T - 7200))" "$((T + 259200))" "$((T - 600))" >"$1"
}
# screen <case>: status.sh's output over the root as it is, its clock line (first) dropped
screen() {
	env -u NOODLEBOT_FORGE -u NOODLEBOT_FORGE_REPO -u NOODLEBOT_FORGE_TOKEN_SCRIPT -u GH_TOKEN TZ=UTC HOME="$tmp/home" PATH="$tmp/bin:$PATH" NOODLEBOT_DATA="$root" \
		bash "$nb/scheduler/status.sh" o/proj 2>&1 | sed '1d' | sed "s|$nb|\$NB|g" >"$T06/screen-$1"
}
fresh() { rm -rf "$root"; mkdir -p "$root/state/proj"; usagejson "$root/state/usage.json"; }
# line <case> <profile>: the screen's lines that name the profile
line() { grep -iw -- "$2" "$T06/screen-$1" >"$T06/l-$1-$2"; }
has() { if grep -qiE -- "$3" "$T06/l-$1-$2"; then pass "$4"; else fail "$4"; fi; }
hasnt() { if [ -s "$T06/l-$1-$2" ] && ! grep -qiE -- "$3" "$T06/l-$1-$2"; then pass "$4"; else fail "$4"; fi; }   # a line of the profile there, without it

fresh
t06_ledger "$src" "$root" "$T06/rec-w" "$T"
screen rec
ok "T06-AC-8 setup: status.sh ran over the capacity record and printed its usage: line" grep -q '^usage:' "$T06/screen-rec"
for p in alpha paid cooly delta; do
	line rec $p
	if [ "$(wc -l <"$T06/l-rec-$p")" -eq 1 ]; then pass "T06-AC-8: the screen has one line for profile $p"; else fail "T06-AC-8: the screen has $(wc -l <"$T06/l-rec-$p") lines for profile $p, not one"; fi
done
has rec alpha '5-hour[^0-9]*62%' "T06-AC-8: alpha's line shows its 5-hour window, 62%"
has rec alpha '7-day[^0-9]*40%' "T06-AC-8: alpha's line shows its 7-day window, 40%"
has rec alpha "$t06_age_2h" "T06-AC-2: alpha's line shows its reading's age, 2 hours (now - observed)"
has rec delta "$t06_age_10m" "T06-AC-2: delta's line shows its reading's age, 10 minutes"
has rec cooly "$t06_age_50m" "T06-AC-2: cooly's line shows its reading's age, 50 minutes"
has rec delta '95%' "T06-AC-8: delta's line shows its 5-hour window, 95%"
has rec alpha '(^|[^a-z])(eligible|available)([^a-z]|$)' "T06-AC-8: alpha is shown as eligible (or available)"
has rec cooly 'cooldown' "T06-AC-8: cooly is shown as in a cooldown"
hasnt rec cooly '(^|[^a-z])(eligible|available)([^a-z]|$)' "T06-AC-8: a profile in a cooldown is not shown as eligible"
has rec alpha '(^|[^0-9])1/2([^0-9]|$)' "T06-AC-8: alpha shows running/max as 1/2"
has rec paid '(^|[^0-9])0/3([^0-9]|$)' "T06-AC-8: paid shows running/max as 0/3"
has rec delta 'projected 95%' "T06-AC-8: delta's line shows the throttle's reason, the soft hold the record gives"
hasnt rec alpha 'exposure' "T06-AC-8: a profile that is not metered shows no exposure"
has rec paid 'settled[^0-9]{0,24}0\.60' "T06-AC-8: paid shows settled 0.60"
has rec paid 'unknown[^0-9]{0,24}0\.25' "T06-AC-8: paid shows unknown 0.25"
has rec paid 'reserved[^0-9]{0,24}0\.40' "T06-AC-8: paid shows reserved 0.40"
has rec paid 'exposure[^0-9]{0,24}1\.25' "T06-AC-8: paid shows exposure 1.25 (settled + unknown + reserved)"
has rec paid 'admission[^0-9]{0,40}5\.00' "T06-AC-13: paid labels 5.00 as the admission budget"
has rec paid 'provider[^0-9]{0,40}3\.00' "T06-AC-13: paid labels 3.00 as the provider's own cap"
hasnt rec paid 'admission[^0-9]{0,40}3\.00' "T06-AC-13: the provider's cap is not the number labelled as the admission budget"
hasnt rec paid 'provider[^0-9]{0,40}5\.00' "T06-AC-13: the admission budget is not the number labelled as the provider's cap"

# none: no capacity record, today's screen with the age of the usage.json windows
fresh
screen none
ok "T06-AC-8 setup: with no capacity record status.sh printed its usage: line" grep -q '^usage:' "$T06/screen-none"
ok "T06-AC-8: no capacity record: the usage: line is today's (5-hour 62%, 7-day 40%, throttle open)" sh -c "grep '^usage: ' '$T06/screen-none' | grep -qE '5-hour 62%.*7-day 40%.*throttle open'"
ok "T06-AC-8: no capacity record: no profile is listed" sh -c "! grep -qiwE 'alpha|paid|cooly|delta' '$T06/screen-none'"
ok "T06-AC-2: no capacity record: the usage: line shows the 5-hour reading's age, 2 hours" sh -c "grep '^usage: ' '$T06/screen-none' | grep -qiE '$t06_age_2h'"
ok "T06-AC-2: no capacity record: the usage: line shows the 7-day reading's age, 10 minutes" sh -c "grep '^usage: ' '$T06/screen-none' | grep -qiE '$t06_age_10m'"
# empty: a record with no profile is no capacity record
fresh
printf '{"profiles": {}}\n' >"$root/state/capacities.json"
screen empty
ok "T06-AC-8: a record with no profile gives today's screen, as no record does" cmp -s "$T06/screen-empty" "$T06/screen-none"
# refused: a profile capacity.py refuses is not shown eligible, whatever the record's fields say alone (review of S4)
elig='(^|[^a-z])(eligible|available)([^a-z]|$)'
hasnt rec paid "$elig" "T06-AC-13: paid, whose provider cap 3.00 is below the admission budget 5.00, is not shown eligible"
hasnt rec delta "$elig" "T06-AC-8: delta, under a soft hold, is not shown eligible"
fresh
t06_extra "$src" "$root" "$T06/ref-w" "$T" tight roomy busy
screen ref
ok "T06-AC-8 setup: status.sh ran over a record of tight, roomy and busy" grep -q '^usage:' "$T06/screen-ref"
for p in tight roomy busy; do line ref $p; done
has ref roomy "$elig" "T06-AC-8: roomy, a metered profile whose exposure and reserve fit its budget, is shown eligible"
hasnt ref tight "$elig" "T06-AC-13: tight, whose exposure 1.60 plus reserve 0.50 exceeds its budget 2.00, is not shown eligible"
hasnt ref busy "$elig" "T06-AC-8: busy, at MAX_SESSIONS 1 through a pending claim, is not shown eligible"
# throttle: with a record the usage: line's throttle word follows the profiles, as the report's Throttle line does, whatever usage.json holds
usageline() { grep '^usage:' "$T06/screen-$1" >"$T06/usage-$1"; }
fresh
t06_extra "$src" "$root" "$T06/none-ok-w" "$T" tight busy
screen noneok
usageline noneok
ok "T06-AC-8: every profile refused: the usage: line is there and does not say open" sh -c "[ -s '$T06/usage-noneok' ] && ! grep -qiw 'open' '$T06/usage-noneok'"
fresh
t06_extra "$src" "$root" "$T06/one-ok-w" "$T" tight roomy
sed 's/"hold": false, "reason": ""/"hold": true, "reason": "5-hour window projected 95% at the reset"/' "$root/state/usage.json" >"$root/state/u.tmp" && mv "$root/state/u.tmp" "$root/state/usage.json"
screen oneok
usageline oneok
ok "T06-AC-8: one profile eligible: the usage: line is there and does not say HOLDING" sh -c "[ -s '$T06/usage-oneok' ] && ! grep -qi 'holding' '$T06/usage-oneok'"
# lapsed: a cooldown that ended before status.sh ran is not shown, though the record was last written before its end
fresh
t06_lapsed "$src" "$root" "$T06/lapsed-w" "$((T - 3600))"
screen lapsed
ok "T06-AC-8 setup: status.sh ran over a record of lapsed, whose cooldown has ended" grep -q '^usage:' "$T06/screen-lapsed"
line lapsed lapsed
has lapsed lapsed "$elig" "T06-AC-8: lapsed, whose cooldown ended before status.sh ran, is shown eligible"
hasnt lapsed lapsed 'cooldown' "T06-AC-8: lapsed, whose cooldown ended before status.sh ran, is not shown as in a cooldown"
# one line per profile: with every profile refused the usage: line's holding text does not name them again (the screen of noneok above)
for p in tight busy; do
	line noneok $p
	if [ "$(wc -l <"$T06/l-noneok-$p")" -eq 1 ]; then pass "T06-AC-8: every profile refused: the screen has one line for profile $p"; else fail "T06-AC-8: every profile refused: the screen has $(wc -l <"$T06/l-noneok-$p") lines for profile $p, not one"; fi
	ok "T06-AC-8: every profile refused: the one line naming $p is its own 'profile $p:' line" grep -q "^profile $p:" "$T06/l-noneok-$p"
done
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all T06 status checks"
