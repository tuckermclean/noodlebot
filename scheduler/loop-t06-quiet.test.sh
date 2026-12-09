#!/bin/bash
# T06 fresh review #1 (T06-AC-12): a metered profile whose capacities.json is unreadable or corrupt starts nothing and says so in one status
# line. The loop says each distinct line of capacity.py once (and again every 600 s): with the ledger corrupt and SCHED_PROFILES mixing a metered
# profile with a non-metered one (or two metered ones), a select says "met: not eligible, capacities.json ..." and a release says "plain:
# capacities.json ...; nothing is recorded", two different lines that must not make each other said again on every tick. Each case is a
# pair in one check: the lines are said once (so a loop that never calls capacity.py cannot pass), and after more ticks still once. The
# 600 s repeat is not tested (it is slow). The contract is in the header of loop-t06.test.sh; the fixture is testdata/lib/loop-t06.sh.
#   sh scheduler/loop-t06-quiet.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

# met, ma, mb: metered with a finite budget; plain: not metered. The ledger of each root is corrupt before its loop starts.
t6profile met METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
t6profile ma METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
t6profile mb METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
t6profile plain
RM=$(t6root m) R2=$(t6root two)
for r in "$RM" "$R2"; do mkdir -p "$r/state"; printf '%s\n' '{"profiles": {' >"$r/state/capacities.json"; done

t6loop "$RM" mixed SCHED_PROFILES=met,plain USAGE_PROBE=0
t6loop "$R2" pair SCHED_PROFILES=ma,mb USAGE_PROBE=0
DL=$(($(date +%s) + 25))
SM=$(t6st "$RM" mixed) S2=$(t6st "$R2" pair)

ge_one() { [ "$(t6logn "$1" "$2")" -ge 1 ]; }   # ge_one <state> <regex>: said at least once
# Wait for the first line, then for five ticks of each loop in all; then count.
dl ge_one "$SM" 'met: not eligible, capacities\.json'
dl ge_one "$S2" 'ma: not eligible, capacities\.json'
dl ge_one "$S2" 'mb: not eligible, capacities\.json'
t6quiet mixed 5
t6quiet pair 5
# one <state> <regex>: the regex matches one line of the status log, and it said the line (once, not on every tick)
one() { [ "$(t6logn "$1" "$2")" = 1 ]; }

echo "== T06-AC-12: a corrupt ledger's capacity lines are said once"
t6ok "T06-AC-12: control: SCHED_PROFILES=met,plain with the ledger corrupt: the metered profile's refusal is said (met)" ge_one "$SM" 'met: not eligible, capacities\.json'
t6ok "T06-AC-12: the metered profile's refusal 'met: not eligible, capacities.json ...' is one line after five ticks, not one a tick (met,plain)" one "$SM" 'met: not eligible, capacities\.json'
t6ok "T06-AC-12: the non-metered profile's 'capacities.json ...; nothing is recorded' is one line after five ticks, not one a tick (met,plain)" one "$SM" 'capacities\.json .*nothing is recorded'
t6ok "T06-AC-12: control: SCHED_PROFILES=ma,mb: both refusals are said (ma, mb)" ge_one "$S2" 'mb: not eligible, capacities\.json'
t6ok "T06-AC-12: two metered profiles: 'ma: not eligible, capacities.json ...' is one line after five ticks (ma,mb)" one "$S2" 'ma: not eligible, capacities\.json'
t6ok "T06-AC-12: two metered profiles: 'mb: not eligible, capacities.json ...' is one line after five ticks (ma,mb)" one "$S2" 'mb: not eligible, capacities\.json'
t6done
