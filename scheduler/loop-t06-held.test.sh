#!/bin/bash
# T06 slice S3 (T06-AC-3, T06-AC-14): what keeps a probe from starting. Under a soft hold with a stale reading a loop starts a
# probe (loop-t06-probe.test.sh); it starts none while the window is rejected, while its profile is hard-held (a balance hold)
# or cooling, while its credential is unreadable, while the profile is at MAX_SESSIONS (a live session of another repository
# counts) or while the admission budget leaves no room for the probe's reservation (a probe is selected through capacity.py
# like a session, a priority selection that a soft hold does not refuse). Each case is a pair in one check: the loop has made
# five ticks with the refusal and started no probe; then the refusal is lifted and the probe starts, under the held profile
# (so a loop with no probe step at all, or one that ignores the refusal, cannot pass it). Every loop has a root of its own: the
# probe interval is machine-wide per root. The contract is in the header of loop-t06.test.sh; the fixture is
# testdata/lib/loop-t06.sh.
#   sh scheduler/loop-t06-held.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

probes() { t6smalls "$1" /probe/; }                      # probes <name>: the probes the loop started (small-model calls in probe/)
ge_probes() { [ "$(probes "$1")" -ge "$2" ]; }           # ge_probes <name> <n>

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of every reading (four hours away)
RJ=$(t6root j) RC=$(t6root c) RB=$(t6root b) RK=$(t6root k) RX=$(t6root x) RA=$(t6root a)
# One profile a loop: its five-hour window at 95% (projected past the 90% limit: a soft hold), the reading an hour old, so that a
# probe is due; and one thing that refuses it.
t6profile cdp
t6profile blp
t6profile_nocred crd
t6profile mxp MAX_SESSIONS=1
t6profile adp METERED=1 SPEND_LIMIT_USD=1.00 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.20
t6reading "$RJ" zu/node/S1 - 1.0 "$R5" rejected 3600          # rjt: the anthropic profile's window is rejected (a hard hold)
t6reading "$RC" zu/node/S1 cdp 0.95 "$R5" allowed 3600
t6reading "$RB" zu/node/S1 blp 0.95 "$R5" allowed 3600
t6reading "$RK" zu/node/S1 crd 0.95 "$R5" allowed 3600
t6reading "$RX" zu/node/S1 mxp 0.95 "$R5" allowed 3600
t6reading "$RA" zu/node/S1 adp 0.95 "$R5" allowed 3600
t6cap "$RC" hold --profile cdp --kind cooldown --until $((NOW + 7200)) 2>/dev/null   # cool: a provider-error cooldown, two hours
t6cap "$RB" hold --profile blp --kind balance 2>/dev/null                            # bal: a balance hold (hard)
t6live "$RX" other/node/L1 mxp                                                        # maxs: a live session of another repository
xpid=$t6live_pid
t6cap "$RA" select --profiles adp --claim "$RA/state/zz/node/Q1" >/dev/null 2>&1    # adm: 0.80 settled; 0.80 + the probe's 0.40 > 1.00
t6cap "$RA" settle --profile adp --claim "$RA/state/zz/node/Q1" --basis reported --cost 0.80 2>/dev/null

t6loop "$RJ" rjt
t6loop "$RC" cool SCHED_PROFILE=cdp
t6loop "$RB" bal SCHED_PROFILE=blp
t6loop "$RK" cred SCHED_PROFILE=crd
t6loop "$RX" maxs SCHED_PROFILE=mxp
t6loop "$RA" adm SCHED_PROFILE=adp
DL=$(($(date +%s) + 40))

# Five ticks of every loop under its refusal: no probe yet. Then every refusal is lifted at once.
declare -A quiet
for n in rjt cool bal cred maxs adm; do
	t6quiet "$n" 5 && [ "$(probes "$n")" = 0 ] && quiet[$n]=1
done
t6reading "$RJ" zu/node/S2 - 0.95 "$R5" allowed 2400   # rjt: a newer reading, allowed, replaces the rejected one (a soft hold, still stale)
t6cap "$RC" refresh --profile cdp 2>/dev/null           # cool: the cooldown is cleared
t6cap "$RB" refresh --profile blp 2>/dev/null           # bal: the balance hold is cleared
t6key crd                                               # cred: the credential is readable
kill "$xpid" 2>/dev/null; wait "$xpid" 2>/dev/null      # maxs: the live session ends
t6profile adp METERED=1 SPEND_LIMIT_USD=5.00 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.20   # adm: room for the reservation

# lifted <name> [<profile>]: the loop started no probe under its refusal and started one when it was lifted (under <profile>)
lifted() { [ "${quiet[$1]:-0}" = 1 ] && dl ge_probes "$1" 1 && { [ -z "${2:-}" ] || [ "$(t6prof "$1" /probe/)" = "$2" ]; }; }

echo "== T06-AC-3: no probe for a rejected window, a hard-held or cooling profile or an unreadable credential"
t6ok "T06-AC-3: a rejected window starts no probe (five ticks); a newer, allowed reading under the soft hold starts one (rjt)" lifted rjt
t6ok "T06-AC-3: a balance hold (hard-held profile blp) starts no probe; after capacity.py refresh one starts, under blp (bal)" lifted bal blp
t6ok "T06-AC-3: a cooldown on cdp starts no probe; after capacity.py refresh one starts, under cdp (cool)" lifted cool cdp
t6ok "T06-AC-3: an unreadable credential (crd) starts no probe; once it is readable one starts, under crd (cred)" lifted cred crd
echo "== T06-AC-14: a probe is refused by MAX_SESSIONS and by the admission budget"
t6ok "T06-AC-14: MAX_SESSIONS=1 taken by a live session of another repository starts no probe; once it ends one starts, under mxp (maxs)" lifted maxs mxp
t6ok "T06-AC-14: an admission budget of 1.00 with 0.80 settled and a 0.40 reserve starts no probe; with 5.00 one starts, under adp (adm)" lifted adm adp
t6done
