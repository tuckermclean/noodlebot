#!/bin/sh
# T09 priority-preempt: the README's two rows for the `noodlebot-priority-no-throttle` label (the "When to step in" table row, the
# one outside the Tuning section, and the Tuning table row) say that a no-throttle unit takes the slot of the loop's youngest
# session that is not a no-throttle unit's when SCHED_MAX or the machine budget is full, that the session is paused and resumed
# later, that only the loop's own sessions are paused and `noodlebot-priority` never pauses one; the Tuning row no longer says the
# label never passes SCHED_MAX or the machine budget; loop.sh's header comment names the pause (T09-AC-6). Phrase checks are loose
# and independent; every missing piece is a FAIL line of its own and the file runs to its end.
# Usage: sh readme-t09.test.sh [README path]   (the path argument lets a copy of the README be checked)
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=${1:-$root/README.md}
LABEL='noodlebot-priority-no-throttle'
# table rows naming the label: inside the "### Tuning" section, and in every other section
awk -v l="$LABEL" '/^#{1,3} /{ on = ($0 ~ /^### +Tuning/); next } on && /^\|/ && index($0, l)' "$README" >"$tmp/tuning.row"
awk -v l="$LABEL" '/^#{1,3} /{ on = ($0 ~ /^### +Tuning/); next } !on && /^\|/ && index($0, l)' "$README" >"$tmp/step.row"
# has <row file> <name> <ERE> <what>
has() {
	if grep -qiE -- "$3" "$1"; then pass "T09-AC-6: the $2 row has: $4"; else fail "T09-AC-6: the $2 row lacks: $4"; fi
}
for r in step tuning; do
	case $r in step) n='"When to step in"' ;; *) n='Tuning' ;; esac
	if [ -s "$tmp/$r.row" ]; then pass "T09-AC-6: the $n table has a row for $LABEL"; else fail "T09-AC-6: the $n table has no row for $LABEL"; fi
	has "$tmp/$r.row" "$n" 'SCHED_MAX' 'SCHED_MAX named'
	has "$tmp/$r.row" "$n" 'machine budget' 'the machine budget named'
	has "$tmp/$r.row" "$n" 'slot' 'the unit takes a slot'
	has "$tmp/$r.row" "$n" 'youngest' 'the youngest session named'
	has "$tmp/$r.row" "$n" 'paused' 'the session is paused'
	has "$tmp/$r.row" "$n" 'resumed' 'the session is resumed later'
done
has "$tmp/tuning.row" Tuning '(^|[^a-z])own[^a-z]' 'only the loop'"'"'s own sessions are paused'
has "$tmp/tuning.row" Tuning 'noodlebot-priority`? (label )?never pause|never pauses' 'noodlebot-priority never pauses a session'
# the old sentence: "never a hard hold (...), `SCHED_MAX` or the machine budget"
if grep -qiE 'unknown reading\), *.?SCHED_MAX.? or the machine budget' "$tmp/tuning.row"; then
	fail "T09-AC-6: the Tuning row still says the label never passes SCHED_MAX or the machine budget"
else pass "T09-AC-6: the Tuning row no longer says the label never passes SCHED_MAX or the machine budget"; fi
# the Verify line's second half: grep -n 'paused for' scheduler/loop.sh prints a line of the header comment
if grep -n 'paused for' "$root/scheduler/loop.sh" | grep -q '^[0-9]*:#'; then pass "T09-AC-6: loop.sh's header comment names the pause (a comment line has 'paused for')"; else fail "T09-AC-6: no comment line of loop.sh has 'paused for'"; fi
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all T09 README checks"
