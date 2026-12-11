#!/bin/bash
# S21 local inference (slice 2, S21-AC-2): the failover to the local profile, end to end over the fake harness of the T06 fixture
# (testdata/lib/loop-t06.sh). The behaviour is T06's selection and S19's start; the owner's answer for S21 is "no endpoint", so no
# new code stands behind these cases: they fail when the loop stops treating a local profile like any other.
#   Case 1 (SCHED_PROFILES=remote1,remote2,local): remote1 has a rejected five-hour window (a hard hold), remote2 is in a provider
#     cooldown; `local` has a profile file (AUTH=none, a BASE_URL on the machine, METERED=0, no SPEND_LIMIT_USD). The ready unit
#     starts on local: the start's status line names the unit and "profile local", the unit's profile file says local, capacity.py's
#     record counts the profile local as running while the session lives, and neither remote profile was started on.
#   Case 2 (same order, no `local` profile file): S19's refusal: loop.sh exits 2 with one stderr line naming local, before any tick;
#     no unit starts. Case 3 (the file exists and is unreadable): the unit waits: no start call, no start line, and the throttle
#     line says no new sessions start and names local.
#   sh scheduler/loop-s21.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of the rejected reading (four hours away)
HOLD=$T06/never          # a gate nobody opens: a started session stays running
RA=$(t6root a) RB=$(t6root b)
t6profile remote1
t6profile remote2
# The local profile: no credential, an endpoint on the machine, model aliases, not metered (and no SPEND_LIMIT_USD).
printf '%s\n' AUTH=none BASE_URL=http://127.0.0.1:18080 MODEL=loc-model MODEL_HAIKU=loc-haiku MODEL_SONNET=loc-sonnet \
	MODEL_OPUS=loc-opus METERED=0 >"$T06/local.profile"
cp "$T06/local.profile" "$HOME/.config/noodlebot/profiles/local"
# remote1: rejected an hour ago (hard hold in RA and RB); remote2: a provider-error cooldown for two hours.
for R in "$RA" "$RB"; do
	t6reading "$R" zu/node/S2 remote1 1.0 "$R5" rejected 3600
	t6cap "$R" hold --profile remote2 --kind cooldown --until $((NOW + 7200)) 2>/dev/null
done
t6loop "$RA" withlocal SCHED_PROFILES=remote1,remote2,local SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
# Cases 2 and 3 run under their own HOME (the loop reads the profiles of its HOME): the remotes, and no local file / an unreadable one.
for h in home2 home3; do
	mkdir -p "$tmp/$h/.config/noodlebot/profiles"
	cp "$HOME/.config/noodlebot/token" "$HOME/.config/noodlebot/oauth-token" "$tmp/$h/.config/noodlebot/"
	cp "$HOME/.config/noodlebot/profiles/remote1" "$HOME/.config/noodlebot/profiles/remote2" "$tmp/$h/.config/noodlebot/profiles/"
done
cp "$T06/local.profile" "$tmp/home3/.config/noodlebot/profiles/local" && chmod 000 "$tmp/home3/.config/noodlebot/profiles/local"
RC=$(t6root c)
t6reading "$RC" zu/node/S2 remote1 1.0 "$R5" rejected 3600
t6cap "$RC" hold --profile remote2 --kind cooldown --until $((NOW + 7200)) 2>/dev/null
t6loop "$RB" nolocal HOME="$tmp/home2" SCHED_PROFILES=remote1,remote2,local SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
NLPID=$t6pid
t6loop "$RC" unreadable HOME="$tmp/home3" SCHED_PROFILES=remote1,remote2,local SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
DL=$(($(date +%s) + 40))

started_local() { t6logq "$1" 'started N01 .*profile local'; }
unit_on_local() { [ "$(cat "$RA/state/withlocal/node/N01/profile" 2>/dev/null)" = local ]; }
no_remote_start() { ! grep -E 'started N0[0-9] ' "$1/status.log" 2>/dev/null | grep -E 'profile remote[12]' | grep -q .; }
remotes_idle() { t6num "$RA" remote1 running 0 && t6num "$RA" remote2 running 0; }
local_running() { t6admits "$RA" local && t6num "$RA" local running 1; }

echo "== S21-AC-2: with the remote profiles ineligible, the loop starts the ready unit on the local profile"
t6ok "S21-AC-2: the start's status line names the unit and \"profile local\"" dl started_local "$(t6st "$RA" withlocal)"
t6ok "S21-AC-2: the unit's session runs under the local profile (node/N01/profile is local)" dl unit_on_local
t6ok "S21-AC-2: the loop asked capacity.py to select from remote1,remote2,local" t6capq "$RA" 'select --profiles remote1,remote2,local'
t6ok "S21-AC-2: no start line names a remote profile" no_remote_start "$(t6st "$RA" withlocal)"
t6ok "S21-AC-2: capacity.py counts the profile local as running while its session lives" dl local_running
t6ok "S21-AC-2: neither remote profile counts a running session (remote1 and remote2: 0)" remotes_idle

echo "== S21-AC-2: with the local profile absent or unreadable the unit waits"
nstarts_is() { [ "$(t6starts "$1")" = "$2" ]; }
waits() {   # waits <root> <name>: no start call, no start line, and today's hold line naming local
	nstarts_is "$2" 0 && ! t6logq "$(t6st "$1" "$2")" 'started N0' && t6logq "$(t6st "$1" "$2")" 'no new sessions.*local'
}
quiet_waits() { t6quiet "$2" 4 && waits "$1" "$2"; }   # four ticks of the loop, then it still waits
nl_gone() { ! kill -0 "$NLPID" 2>/dev/null; }
refuses_rc2() {   # the loop of nolocal has exited (it never ticks) and its exit status is 2
	dl nl_gone || return 1
	wait "$NLPID"
	[ "$?" -eq 2 ]
}
refusal_line() { [ "$(cat "$T06/nolocal.out" 2>/dev/null)" = 'loop.sh: SCHED_PROFILES names local, which has no profile file in ~/.config/noodlebot/profiles' ]; }
t6ok "S21-AC-2: no local profile file: loop.sh exits 2 and starts no unit (nolocal)" refuses_rc2
t6ok "S21-AC-2: ... with the stderr line \"SCHED_PROFILES names local, which has no profile file in ~/.config/noodlebot/profiles\"" refusal_line
no_start_at_all() { nstarts_is nolocal 0 && ! t6logq "$(t6st "$RB" nolocal)" 'started N0'; }
t6ok "S21-AC-2: ... no start call and no start line" no_start_at_all
t6ok "S21-AC-2: ... and it has no session (no session.pid)" test ! -e "$RB/state/nolocal/node/N01/session.pid"
t6ok "S21-AC-2: an unreadable local profile file: the unit does not start (unreadable)" quiet_waits "$RC" unreadable
t6ok "S21-AC-2: ... and it has no session (no session.pid)" test ! -e "$RC/state/unreadable/node/N01/session.pid"
t6done
