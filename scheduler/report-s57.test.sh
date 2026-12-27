#!/bin/sh
# S57 slice 2 (S57-AC-3): a Claude pool's window that is missing, or whose reset has passed, says "no current reading" in
# the status issue (scheduler/report.py) and in scheduler/status.sh, each window on its own; a fresh observation gives that
# window its percentage and reset back. Every missing behaviour is a FAIL line of its own; the file runs to its end.
#   sh scheduler/report-s57.test.sh   (make test)
#
# The text this file fixes:
#   unavailable  a window that is absent, or whose resetsAt is not after now: "<window> no current reading", and, when the
#                past window is recorded, " (last window reset <time>, read <age> ago)", the age only with an `observed`. No
#                percentage, no projection and no share of the week is shown for it.
#   where        the status issue's top lines ("- **5-hour** ..."), its profile lines, status.sh's usage: line and its
#                profile lines, <time> as that line writes the reset of a current window. With no usage.json both windows
#                are missing.
#   Claude pool  the built-in anthropic, and a named profile that is not Codex's and whose file has no BASE_URL. Any other
#                pool keeps its text as it was. The top lines and the usage: line are the view of $SCHED_PROFILE (unset:
#                anthropic).
#   clock        report.py's now() ($NOODLEBOT_NOW), in status.sh too.
set -u
export PYTHONDONTWRITEBYTECODE=1   # python3 -I ignores it: the programs run from a copy in $tmp, so none writes beside the source
real=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$real/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S57-report.XXXXXX") && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_LIVE NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_FORGE_TOKEN_SCRIPT GH_TOKEN \
	SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS SCHED_SCOPE_ISSUES CODEX_HOME USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN   # the caller's settings change no result
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
# The clock of every run: 2026-06-03 12:00 UTC, a Wednesday.
T=1780488000
TZ=UTC NOODLEBOT_NOW=2026-06-03T12:00:00
export TZ NOODLEBOT_NOW

# the copy of the scheduler, a scratch HOME with the profiles' files, a fake token script
src=$tmp/nb/scheduler root=$tmp/root home=$tmp/home
mkdir -p "$src/harnesses" "$src/forges" "$root/state/proj" "$tmp/sbin" "$home/.config/noodlebot/profiles"
for f in "$real"/*; do case $f in *.test.sh) ;; *) [ -f "$f" ] && cp "$f" "$src/" ;; esac; done
cp "$real"/harnesses/*.py "$src/harnesses/"
cp "$real"/forges/*.py "$src/forges/"
: >"$root/state/proj/status.log"
printf '#!/bin/sh\necho fake-token\n' >"$home/.config/noodlebot/token"
chmod +x "$home/.config/noodlebot/token"
printf 'AUTH=oauth\n' >"$home/.config/noodlebot/profiles/work"   # a named Claude pool
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nBASE_URL=https://endpoint.invalid/v1\n' "$tmp" >"$home/.config/noodlebot/profiles/deepseek"
printf 'HARNESS=codex\n' >"$home/.config/noodlebot/profiles/cx"
printf '#!/bin/sh\necho "[]"\nexit 0\n' >"$tmp/sbin/gh"   # status.sh's forge: no open PRs
chmod +x "$tmp/sbin/gh"
pyc_setup
. "$fakegh_lib/report-units.sh"
ustatus_init

# The windows of a case: F current, E past its reset (the 5-hour one's reset is the clock's own second; the 7-day one, a day
# past, has no observation time), - absent.
win5() {
	case $1 in
	F) printf '"five_hour": {"utilization": 0.62, "resetsAt": %s, "status": "allowed", "observed": %s}' $((T + 14400)) $((T - 7200)) ;;
	E) printf '"five_hour": {"utilization": 0.62, "resetsAt": %s, "status": "allowed", "observed": %s}' "$T" $((T - 7200)) ;;
	esac
}
win7() {
	case $1 in
	F) printf '"seven_day": {"utilization": 0.4, "resetsAt": %s, "status": "allowed", "observed": %s}' $((T + 259200)) $((T - 600)) ;;
	E) printf '"seven_day": {"utilization": 0.4, "resetsAt": %s, "status": "allowed"}' $((T - 86400)) ;;
	esac
}
# run <case> <5-hour> <7-day> [<SCHED_PROFILE>]: usage.json and every profile's record with those windows, then the report
# (its Usage section in sec-<case>) and status.sh (screen-<case>).
run() {
	_w=$(win5 "$2")
	[ "$2" = - ] || [ "$3" = - ] || _w="$_w, "
	_w="{$_w$(win7 "$3")}"
	printf '{"updated": %s, "windows": %s, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9, "seven_day_margin": 0.1}}\n' "$T" "$_w" >"$root/state/usage.json"
	_r="{\"available\": true, \"cooldown_until\": null, \"refuse\": [], \"soft\": [], \"running\": 0, \"max_sessions\": null, \"metered\": false, \"windows\": $_w}"
	printf '{"profiles": {"anthropic": %s, "work": %s, "deepseek": %s, "cx": %s}}\n' "$_r" "$_r" "$_r" "$_r" >"$root/state/capacities.json"
	views "$1" "${4:-}"
}
views() {
	env HOME="$home" SCHED_PROFILE="$2" PATH="$ubin:$PATH" python3 -I -B "$src/report.py" --repo owner/repo --state "$root/state/proj" --worktrees "$tmp/worktrees/repo" --clone "$uclone" --owner owner 2>"$tmp/err-$1"
	_rc=$?
	if [ "$_rc" -eq 0 ] && [ ! -s "$tmp/err-$1" ]; then pass "S57-AC-3 setup: the report of case $1 ran"; else fail "S57-AC-3 setup: the report of case $1: exit $_rc, [$(cat "$tmp/err-$1")]"; fi
	uq "db['issues']['$ustatus']['body']" | awk '/^## Usage$/ {f=1; print; next} f && /^## / {exit} f' >"$tmp/sec-$1"
	env HOME="$home" SCHED_PROFILE="$2" PATH="$tmp/sbin:$PATH" NOODLEBOT_DATA="$root" bash "$src/status.sh" o/proj >"$tmp/screen-$1" 2>&1
}
# is <file> <start of the line> <the line> <what>: the file has that whole line; else what it has instead
is() {
	if grep -qxF -- "$3" "$1"; then pass "S57-AC-3: $4"; else fail "S57-AC-3: $4: want [$3], got [$(grep -F -- "$2" "$1")]"; fi
}

# The text of a window in each view. The views of a current window are the ones report.py and status.sh had before S57.
none='no current reading'
issue5() {
	case $1 in
	F) echo '- **5-hour** `████████████░░░░░░░░` 62%, resets 2026-06-03 16:00 UTC, read 2h ago (projected 50% at the reset)' ;;
	E) echo "- **5-hour** $none (last window reset 2026-06-03 12:00 UTC, read 2h ago)" ;;
	-) echo "- **5-hour** $none" ;;
	esac
}
issue7() {
	case $1 in
	F) echo '- **7-day** `████████░░░░░░░░░░░░` 40%, resets 2026-06-06 12:00 UTC, read 10m ago (50% of the week gone)' ;;
	E) echo "- **7-day** $none (last window reset 2026-06-02 12:00 UTC)" ;;
	-) echo "- **7-day** $none" ;;
	esac
}
prof() { # <5-hour> <7-day>: a Claude pool's text
	case $1 in
	F) printf '5-hour 62%% (resets 2026-06-03 16:00 UTC, read 2h ago); ' ;;
	E) printf '5-hour %s (last window reset 2026-06-03 12:00 UTC, read 2h ago); ' "$none" ;;
	-) printf '5-hour %s; ' "$none" ;;
	esac
	case $2 in
	F) printf '7-day 40%% (resets 2026-06-06 12:00 UTC, read 10m ago); ' ;;
	E) printf '7-day %s (last window reset 2026-06-02 12:00 UTC); ' "$none" ;;
	-) printf '7-day %s; ' "$none" ;;
	esac
	echo 'eligible; running 0'
}
usageline() { # <5-hour> <7-day>
	case $1 in
	F) printf 'usage:   5-hour 62%% (resets Wed 16:00, read 2h ago), projected 50%%, ' ;;
	E) printf 'usage:   5-hour %s (last window reset Wed 12:00, read 2h ago), ' "$none" ;;
	-) printf 'usage:   5-hour %s, ' "$none" ;;
	esac
	case $2 in
	F) printf '7-day 40%% (resets Sat 12:00, read 10m ago); ' ;;
	E) printf '7-day %s (last window reset Tue 12:00); ' "$none" ;;
	-) printf '7-day %s; ' "$none" ;;
	esac
	echo 'throttle open'
}
top() { # <case> <5-hour> <7-day> <what>: the lines of the selected profile's view
	is "$tmp/sec-$1" '**5-hour**' "$(issue5 "$2")" "$4: the status issue's 5-hour line"
	is "$tmp/sec-$1" '**7-day**' "$(issue7 "$3")" "$4: the status issue's 7-day line"
	is "$tmp/screen-$1" 'usage:' "$(usageline "$2" "$3")" "$4: status.sh's usage: line"
}
profile() { # <case> <profile> <text> <what>
	is "$tmp/sec-$1" "**Profile $2:**" "- **Profile $2:** $3" "$4: the status issue's line of profile $2"
	is "$tmp/screen-$1" "profile $2:" "profile $2: $3" "$4: status.sh's line of profile $2"
}

# One state folder, its readings changing from case to case: both windows expire, then one of them is observed again.
while read -r c w5 w7 what; do
	run "$c" "$w5" "$w7"
	top "$c" "$w5" "$w7" "$what"
	for p in anthropic work; do profile "$c" "$p" "$(prof "$w5" "$w7")" "$what"; done
done <<'CASES'
fresh F F both windows current
old E E both windows past their reset
new7 E F a fresh 7-day observation, the 5-hour window past its reset
new5 F E a fresh 5-hour observation, the 7-day window past its reset
no5 - F no 5-hour window
no7 F - no 7-day window
none - - neither window
CASES

# Another pool's profile line is as it was: past its reset a window keeps its percentage, and one with no window has no readings.
for p in deepseek cx; do
	profile old $p '5-hour 62% (resets 2026-06-03 12:00 UTC, read 2h ago); 7-day 40% (resets 2026-06-02 12:00 UTC); eligible; running 0' "both windows past their reset, not a Claude pool (unchanged)"
	profile none $p 'no readings; eligible; running 0' "neither window, not a Claude pool (unchanged)"
done

# The top lines are the selected profile's: a named Claude pool's as the built-in one's, another pool's as they were.
run work E E work
top work E E "both windows past their reset, SCHED_PROFILE a named Claude pool"
run ds E E deepseek
what="both windows past their reset, SCHED_PROFILE not a Claude pool (unchanged)"
is "$tmp/sec-ds" '**5-hour**' '- **5-hour** `████████████░░░░░░░░` 62%, resets 2026-06-03 12:00 UTC, read 2h ago (projected 50% at the reset)' "$what: the status issue's 5-hour line"
is "$tmp/sec-ds" '**7-day**' '- **7-day** `████████░░░░░░░░░░░░` 40%, resets 2026-06-02 12:00 UTC (50% of the week gone)' "$what: the status issue's 7-day line"
is "$tmp/screen-ds" 'usage:' 'usage:   5-hour 62% (resets Wed 12:00, read 2h ago), projected 50%, 7-day 40% (resets Tue 12:00); throttle open' "$what: status.sh's usage: line"

# An empty BASE_URL= line is an unset one to the backend (scheduler/harnesses/claude_code.py, scheduler/models.py), so that named
# profile runs on Anthropic: a Claude pool.
printf 'AUTH=oauth\nBASE_URL=\n' >"$home/.config/noodlebot/profiles/blank"
while read -r c w5 w7 what; do
	_w=$(win5 "$w5")
	[ "$w5" = - ] || [ "$w7" = - ] || _w="$_w, "
	_w="{$_w$(win7 "$w7")}"
	printf '{"profiles": {"blank": {"available": true, "cooldown_until": null, "refuse": [], "soft": [], "running": 0, "max_sessions": null, "metered": false, "windows": %s}}}\n' "$_w" >"$root/state/capacities.json"
	views "$c" ''
	profile "$c" blank "$(prof "$w5" "$w7")" "$what, a named profile with an empty BASE_URL"
done <<'CASES'
blankold E E both windows past their reset
blanknone - - neither window
CASES

# No usage.json, and no capacity record either: both windows are missing. What the usage: line says of the throttle is left open.
rm "$root/state/usage.json" "$root/state/capacities.json"
views nofile ''
is "$tmp/sec-nofile" '**5-hour**' "$(issue5 -)" "no usage.json: the status issue's 5-hour line"
is "$tmp/sec-nofile" '**7-day**' "$(issue7 -)" "no usage.json: the status issue's 7-day line"
if grep -qE "^usage:   5-hour $none, 7-day $none(;|\$)" "$tmp/screen-nofile"; then pass "S57-AC-3: no usage.json: status.sh's usage: line"; else fail "S57-AC-3: no usage.json: status.sh's usage: line: want both windows '$none', got [$(grep '^usage:' "$tmp/screen-nofile")]"; fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S57 display checks"
