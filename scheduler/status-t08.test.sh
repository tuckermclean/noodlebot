#!/bin/sh
# Tests scheduler/status.sh: the monthly budget line (T08-AC-4). Every missing behaviour is a FAIL line of its own; the file
# runs to its end.
#   sh scheduler/status-t08.test.sh   (make test)
#
# The interface this file fixes (the spec leaves the format open; the implementer follows it; see report-t08.test.sh):
#   source    the budget is MONTHLY_USD of $HOME/.config/noodlebot/budget (status.sh runs with HOME set to a scratch home); the
#             spend is capacity.py's, for the UTC month of the clock status.sh runs at (the real clock: this file's month is that
#             of `date -u`), over the capacity record beside the state folder.
#   the line  exactly one line of the screen carries the month "YYYY-MM"; it is above the "profile <n>:" lines and shows the
#             month's settled, unknown and reserved USD, the budget and what remains, each a label followed by its amount to two
#             decimals (labels containing "settled", "unknown", "reserved", "budget" and "remain").
#   no file   no such line, and the screen is what it is with the file but for that line.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_NOW MONTHLY_USD
. "$src/testdata/lib/capacity-t08.sh"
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
T08=$tmp/T08
mkdir -p "$T08"
T=$(date +%s)
MONTH=$(date -u +%Y-%m)
MSTART=$(date -u -d "$MONTH-01 00:00:00 UTC" +%s)
T0=$((MSTART - 3 * 86400))   # three days before the month's first second: in the month before
usagejson() {
	printf '{"updated": %s, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": %s, "status": "allowed", "observed": %s}, "seven_day": {"utilization": 0.4, "resetsAt": %s, "status": "allowed", "observed": %s}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9, "seven_day_margin": 0.1}}\n' \
		"$T" "$((T + 14400))" "$((T - 7200))" "$((T + 259200))" "$((T - 600))" >"$1"
}
# screen <case>: status.sh's output over the root as it is, its clock line (first) dropped
screen() {
	env -u NOODLEBOT_FORGE -u NOODLEBOT_FORGE_REPO -u NOODLEBOT_FORGE_TOKEN_SCRIPT -u GH_TOKEN TZ=UTC HOME="$tmp/home" PATH="$tmp/bin:$PATH" NOODLEBOT_DATA="$root" \
		bash "$nb/scheduler/status.sh" o/proj 2>&1 | sed '1d' | sed "s|$nb|\$NB|g" >"$T08/screen-$1"
	grep -F -- "$MONTH" "$T08/screen-$1" >"$T08/ml-$1"
}
# case <name> <kind> [<budget>]: the root with the ledger of <kind> (capacity.py's commands at the real clock; kind dec's
# earlier charge three days before this month) and usage.json; the budget file holds MONTHLY_USD=<budget>, or is not there
case_() {
	rm -rf "$root" "$tmp/home/.config/noodlebot/budget"
	mkdir -p "$root/state/proj"
	usagejson "$root/state/usage.json"
	_at=$T; [ "$2" != old ] || _at=$T0   # kind old: its one charge is dated in the month before
	t08_ledger "$src" "$root" "$T08/$1-w" "$2" "$_at" "$T0" || echo "setup of $1 failed" >&2
	[ -z "${3:-}" ] || printf 'MONTHLY_USD=%s\n' "$3" >"$tmp/home/.config/noodlebot/budget"
	screen "$1"
}
has() { if grep -qiE -- "$2" "$T08/ml-$1"; then pass "$3"; else fail "$3"; fi; }
hasnt() { if [ -s "$T08/ml-$1" ] && ! grep -qiE -- "$2" "$T08/ml-$1"; then pass "$3"; else fail "$3"; fi; }
one() { if [ "$(wc -l <"$T08/ml-$1")" -eq 1 ]; then pass "$2"; else fail "$2 ($(wc -l <"$T08/ml-$1") screen lines carry the month)"; fi; }
facts() {
	_a=$(printf '%s' "$2" | sed 's/\./\\./g') _b=$(printf '%s' "$3" | sed 's/\./\\./g') _c=$(printf '%s' "$4" | sed 's/\./\\./g')
	_d=$(printf '%s' "$5" | sed 's/\./\\./g') _e=$(printf '%s' "$6" | sed 's/\./\\./g')
	has "$1" "settled[^0-9]{0,24}$_a([^0-9]|\$)" "T08-AC-4: $7: the line shows settled $2"
	has "$1" "unknown[^0-9]{0,24}$_b([^0-9]|\$)" "T08-AC-4: $7: the line shows unknown $3"
	has "$1" "reserved[^0-9]{0,24}$_c([^0-9]|\$)" "T08-AC-4: $7: the line shows reserved $4"
	has "$1" "budget[^0-9]{0,24}$_d([^0-9]|\$)" "T08-AC-4: $7: the line shows the budget $5"
	has "$1" "remain[a-z]*[^0-9-]{0,24}$_e([^0-9]|\$)" "T08-AC-4: $7: the line shows what remains, $6"
}

# dec: two metered profiles with settled, unknown and reserved charges this month, a charge of 7.77 the month before
case_ dec dec 10
ok "T08-AC-4 setup: status.sh ran over the capacity record and printed its usage: line" grep -q '^usage:' "$T08/screen-dec"
ok "T08-AC-4 setup: the screen lists the profiles" grep -q '^profile mon1:' "$T08/screen-dec"
one dec "T08-AC-4: the screen has one line that carries the month $MONTH"
facts dec 1.75 1.25 3.00 10.00 4.00 "two metered profiles"
hasnt dec '(^|[^0-9.])7\.77([^0-9]|$)' "T08-AC-4: the month's line does not carry the earlier month's charge 7.77"
first=$(grep -n '^profile ' "$T08/screen-dec" | head -n 1 | cut -d: -f1)
at=$(grep -nF "$MONTH" "$T08/screen-dec" | head -n 1 | cut -d: -f1)
if [ -n "$first" ] && [ -n "$at" ] && [ "$at" -lt "$first" ]; then pass "T08-AC-4: the monthly line is above the profile lines"; else fail "T08-AC-4: the monthly line (line '${at:-none}') is not above the first profile line (line '${first:-none}')"; fi

# nof: the same ledger, no budget file
rm -f "$tmp/home/.config/noodlebot/budget"   # the same root (the dec ledger), no budget file
screen nof
ok "T08-AC-4 setup: with no budget file status.sh printed its usage: line and the profiles" sh -c "grep -q '^usage:' '$T08/screen-nof' && grep -q '^profile mon1:' '$T08/screen-nof'"
ok "T08-AC-4: no budget file: no screen line carries the month" test ! -s "$T08/ml-nof"
ok "T08-AC-4: no budget file: the screen is the one with the file but for the monthly line" sh -c "[ -s '$T08/ml-dec' ] && grep -vxF -f '$T08/ml-dec' '$T08/screen-dec' | cmp -s - '$T08/screen-nof'"
ok "T08-AC-4: no budget file: no line shows the budget 10.00" sh -c "! grep -qE '(^|[^0-9.])10\.00([^0-9]|\$)' '$T08/screen-nof'"

# old: a charge the month before, none this month: nothing spent
case_ old old 10
one old "T08-AC-4: a month with no spend: the screen has one line that carries the month $MONTH"
facts old 0.00 0.00 0.00 10.00 10.00 "no spend this month"
hasnt old '(^|[^0-9.])1\.75([^0-9]|$)' "T08-AC-4: no spend this month: the earlier month's charge 1.75 is not in the line"

# subs: only a subscription profile has charges
case_ subs subs 10
one subs "T08-AC-4: a subscription profile alone: the screen has one line that carries the month $MONTH"
facts subs 0.00 0.00 0.00 10.00 10.00 "subscription charges only"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all T08 status checks"
