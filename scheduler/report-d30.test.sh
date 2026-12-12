#!/bin/sh
# Tests scheduler/report-t04.test.sh: it gives the fixture's status issue and report.py one clock, so it passes in any
# time zone at any hour (D30-AC-1).
#   sh scheduler/report-d30.test.sh   (make test)
#
# Runs scheduler/report-t04.test.sh (the file, unchanged) once under TZ=UTC as the reference and once under each of
# America/Los_Angeles, Pacific/Kiritimati, Etc/GMT-14 (UTC+14) and Etc/GMT+12 (UTC-12). A run is good when it exits 0
# and prints no FAIL: line. The precondition is that at least one of the four zones is on a date other than UTC's
# (date +%F under that TZ): if none is, the zone data (tz database) is missing, an unknown zone reads as UTC and a run
# would pass vacuously, so the test fails and says so. Each zone's date is read before and after its run; a run whose
# date changed (a midnight crossed during it) is made once more, and the check counts only a run whose dates agree.
# The runs take about 1.5 s each. No sleep, no harness and no fake of its own: the file it runs has them.
# Scratch: one mktemp folder per run under $tmp; TMPDIR puts the file's own mktemp folders there too.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
zones='America/Los_Angeles Pacific/Kiritimati Etc/GMT-14 Etc/GMT+12'
utc_date=$(TZ=UTC date +%F)
# The precondition: which zone is on another date than UTC depends on the UTC hour (Etc/GMT-14 is a day ahead for UTC
# hours 10-23, Etc/GMT+12 a day behind for UTC hours 0-11, so one of the two always is).
diff_zone=''
diff_date=''
for z in $zones; do
	d=$(TZ=$z date +%F)
	if [ "$d" != "$utc_date" ]; then diff_zone=$z; diff_date=$d; break; fi
done
if [ -n "$diff_zone" ]; then
	pass "D30-AC-1: precondition: $diff_zone is on $diff_date to UTC's $utc_date, so the four zones cover a date change (the zone relied on is named)"
else
	fail "D30-AC-1: precondition: none of the four zones is on a date other than UTC's $utc_date; the zone data (tz database) is missing, so a zone reading UTC would pass vacuously"
fi
# run_zone <zone> [note]: run the file under that zone; PASS when it exits 0 and prints no FAIL: line.
run_zone() {
	_z=$1
	_note=${2:-}
	_n=0
	while :; do
		_n=$((_n + 1))
		_d1=$(TZ=$_z date +%F)
		_c=$(mktemp -d "$tmp/run.XXXXXX") && [ -d "$_c" ] || exit 1
		TMPDIR=$_c TZ=$_z sh "$src/report-t04.test.sh" >"$_c/out" 2>&1
		_rc=$?
		_d2=$(TZ=$_z date +%F)
		if [ "$_d1" = "$_d2" ]; then break; fi
		if [ "$_n" -ge 2 ]; then
			fail "D30-AC-1: report-t04.test.sh under TZ=$_z$_note: the zone's date changed during both runs ($_d1 then $_d2); no valid run"
			return
		fi
	done
	_f=$(grep -c '^FAIL:' "$_c/out")
	_label="D30-AC-1: report-t04.test.sh under TZ=$_z$_note (local date $_d1, UTC date $utc_date): it exits 0 and prints no FAIL: line"
	if [ "$_rc" -eq 0 ] && [ "$_f" -eq 0 ]; then
		pass "$_label"
	else
		fail "$_label (exit $_rc, $_f FAIL: line(s))"
		if [ "$_f" -ne 0 ]; then grep '^FAIL:' "$_c/out" | sed 's/^/    /'; fi
	fi
}
run_zone UTC ' (reference)'
for z in $zones; do run_zone "$z"; done
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
