#!/bin/bash
# S22 slice 2 (S22-AC-4, S22-AC-5): what a restart keeps, and the admission limit, end to end with the fixture of
# testdata/lib/independence.sh (the fake harness, the fake forge, the profiles claude, deepseek and local). Every loop has a root of its
# own and all run at the same time. A "restart" is a loop stopped between two attempts (it waits, because the only profile of its
# order is ineligible) and a loop started again on the same root with the whole order claude,deepseek,local.
#   ra  AC-4: claude's session ends on a limit with a rejected window (reset in an hour). Restart: the next start takes deepseek, not
#       claude (no start on claude, the window of the record is the one the first loop wrote, no new reading), the unit's profile file
#       and profiles file say claude and then deepseek, the first start is kept in the status log.
#   rb  AC-4: a running session of N01 on deepseek (a stand-in), claude cooling by a hold. The loop is stopped and started again: the
#       session is taken over (no start, the same pid alive, the unit's profile file still deepseek); once it ends the next start is
#       read from the record: claude is still cooling, so it takes deepseek.
#   rc  AC-4: claude (COOLDOWN=3600) ends on a limit with no reading: the loop gives it a cooldown. Restart: the cooldown is the same
#       value, the next start takes deepseek.
#   rd  AC-4: deepseek is metered (SPEND_LIMIT_USD=1.00, SPEND_RESERVE_USD=0.60); a session settles 0.90 and the loop waits at the
#       limit. Restart: the settled spend is still 0.90, deepseek is not admitted, the next start takes local.
#   sa  AC-5: deepseek is metered with room for one session: of three nodes one is admitted (0.60 reserved), the others are not, no call
#       is made for them, while the running session is not cut off (pid alive, no stop line) and settles its 0.90; after that no call
#       follows at the limit (0.90 + 0.60 > 1.00).
#   sb  AC-5: every profile is under a balance hold: three ticks, no unit starts, no start call, `starts` unchanged, no FAILED, no turn,
#       one status line names every profile's reason; freeing local starts the unit on it.
#   sh scheduler/loop-independence-state.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|IND_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/independence.sh"

NOW=$(date +%s)
RESET=$((NOW + 3600))
ind_profiles "$HOME"
H_RC=$(ind_home rc) H_RD=$(ind_home rd) H_SA=$(ind_home sa)
RRA=$(t6root ra) RRB=$(t6root rb) RRC=$(t6root rc) RRD=$(t6root rd) RSA=$(t6root sa) RSB=$(t6root sb)
ind_profset "$H_RC" claude COOLDOWN=3600
for h in "$H_RD" "$H_SA"; do ind_profset "$h" deepseek METERED=1 SPEND_LIMIT_USD=1.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25; done
G_RA=$T06/gate-ra G_RB=$T06/gate-rb G_RC=$T06/gate-rc G_RD=$T06/gate-rd G_SA=$T06/gate-sa

{   # a limit end with a rejected five-hour window resetting in an hour; the same with no reading
	printf '%s\n' '{"t":null,"type":"start","session":"sess-lim"}'
	t6usage 1.0 "$RESET" rejected
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"You have hit your limit","cost":null,"turns":1,"limit":true}'
} >"$T06/s22-st-limit.events"
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-lim"}'
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"You have hit your limit","cost":null,"turns":1,"limit":true}'
} >"$T06/s22-st-lim-none.events"

ind_world "$RRA" ra "N01:7"
ind_world "$RRB" rb "N01:7"
ind_world "$RRC" rc "N01:7"
ind_world "$RRD" rd "N01:7"
ind_world "$RSA" sa "N01:7 N02:8 N03:9"
ind_world "$RSB" sb "N01:7"
s19live "$RRB" rb N01 deepseek && SESS_RB=$t6live_pid
t6cap "$RRB" hold --profile claude --kind cooldown --until $((NOW + 7200)) 2>/dev/null
for p in claude deepseek local; do t6cap "$RSB" hold --profile "$p" --kind balance 2>/dev/null; done

# ---- the first loops: ra, rc, rd stop between two attempts (one profile in the order); rb takes over; sa and sb run on
ind_loop "$RRA" ra SCHED_PROFILES=claude S19_SCRIPTS="claude=$T06/s22-st-limit.events" IND_RCS=claude=1; L1_RA=$t6pid
ind_loop "$RRB" rb; L1_RB=$t6pid
ind_loop "$RRC" rc HOME="$H_RC" SCHED_PROFILES=claude S19_SCRIPTS="claude=$T06/s22-st-lim-none.events" IND_RCS=claude=1; L1_RC=$t6pid
ind_loop "$RRD" rd HOME="$H_RD" SCHED_PROFILES=deepseek; L1_RD=$t6pid
ind_loop "$RSA" sa HOME="$H_SA" SCHED_PROFILES=deepseek SCHED_MAX=3 T06_HOLD_START="$G_SA"
ind_loop "$RSB" sb T06_HOLD_START="$T06/gate-sb"
DL=$(($(date +%s) + 120))

one_start() { [ "$(s19ncalls "$1")" = 1 ]; }
waiting() { one_start "$1" && [ ! -e "$2/FAILED" ] && [ "$(cat "$2/profile" 2>/dev/null)" = "$3" ]; }
UA=$(s19unit "$RRA" ra N01) UC=$(s19unit "$RRC" rc N01) UD=$(s19unit "$RRD" rd N01) UB=$(s19unit "$RRB" rb N01)
sess_kept() {   # sess_kept N: the loops took the session over (N status lines "running: N01 (pid <it>)" so far): no start, the same pid alive, deepseek
	[ "$(t6starts rb)" = 0 ] && kill -0 "$SESS_RB" 2>/dev/null && [ "$(cat "$UB/profile" 2>/dev/null)" = deepseek ] && [ "$(cat "$UB/session.pid")" = "$SESS_RB" ] &&
		[ "$(t6logn "$(t6st "$RRB" rb)" "running: N01 \\(pid $SESS_RB\\)")" -ge "$1" ]
}

echo "== S22-AC-4: before the restart, each loop has written its record and waits at its refusal"
ra_before() { one_start ra && s19rec "$RRA" claude '"status": "rejected"' && t6logq "$(t6st "$RRA" ra)" 'throttle engaged.*claude'; }
rc_before() { one_start rc && s19cooling "$RRC" claude && t6logq "$(t6st "$RRC" rc)" 'throttle engaged.*claude: cooldown'; }
rd_before() { one_start rd && t6num "$RRD" deepseek settled_usd 0.90 && t6num "$RRD" deepseek reserved_usd 0 && t6logq "$(t6st "$RRD" rd)" 'session N01 ended'; }
t6ok "S22-AC-4: claude's limit end with a rejected window: one start, the record holds the rejected window, the loop waits (ra)" dl ra_before
t6ok "S22-AC-4: claude's limit end with no reading: one start, the record holds a cooldown, the loop waits (rc)" dl rc_before
t6ok "S22-AC-4: deepseek's session settled 0.90 on a metered profile with nothing reserved (rd)" dl rd_before
WIN_RA=$(ind_win "$RRA" claude) COOL_RC=$(ind_field "$RRC" claude cooldown_until) SET_RD=$(ind_field "$RRD" deepseek settled_usd)
t6ok "S22-AC-4: the first loops hold no FAILED and the unit's profile file names the profile it ran on (ra)" waiting ra "$UA" claude
t6ok "S22-AC-4: ... (rc)" waiting rc "$UC" claude
t6ok "S22-AC-4: ... (rd)" waiting rd "$UD" deepseek
kept_state() { case $WIN_RA in *rejected*) ;; *) return 1 ;; esac; [ -n "$COOL_RC" ] && [ "$COOL_RC" != null ] && [ "$SET_RD" = 0.9 ]; }
t6ok "S22-AC-4: the recorded state to keep is not empty: a rejected window of claude, a cooldown of claude, 0.90 settled by deepseek" kept_state
t6ok "S22-AC-4: the first loop takes over the running session of N01 on deepseek: no start, the pid is alive, the profile file says deepseek (rb)" dl sess_kept 1
# the restart below stops the first loops: ra's and rc's loop must have handled their session's limit end by then (its status line, the start
# given back: `starts` back to 0), or the first loop is stopped before it gave the start back and the next start counts as the second
limit_handled() { t6logq "$(t6st "$1" "$2")" 'session N01 stopped by the usage limit \(rc 1\); start not counted' && [ "$(cat "$3/starts" 2>/dev/null)" = 0 ]; }
ra_handled() { limit_handled "$RRA" ra "$UA"; }
rc_handled() { limit_handled "$RRC" rc "$UC"; }
t6ok "S22-AC-4: claude's limit end is handled and its start given back (starts 0) before the loop is stopped (ra)" dl ra_handled
t6ok "S22-AC-4: claude's limit end with no reading is handled and its start given back (starts 0) before the loop is stopped (rc)" dl rc_handled

# ---- the restart: every first loop is stopped, a new one is started on the same root with the whole order
for p in "$L1_RA" "$L1_RB" "$L1_RC" "$L1_RD"; do s19stop "$p"; done
ind_loop "$RRA" ra T06_HOLD_START="$G_RA"
ind_loop "$RRB" rb T06_HOLD_START="$G_RB"
ind_loop "$RRC" rc HOME="$H_RC" T06_HOLD_START="$G_RC"
ind_loop "$RRD" rd HOME="$H_RD" SCHED_PROFILES=deepseek,local T06_HOLD_START="$G_RD"
DL=$(($(date +%s) + 120))

t6ok "S22-AC-4: the loop started again takes the same running session over: no start, the same pid alive, the profile file still deepseek (rb)" dl sess_kept 2
kill "$SESS_RB" 2>/dev/null   # the session ends: the loop starts the unit again, from the record

DL=$(($(date +%s) + 120))
echo "== S22-AC-5: every profile ineligible: no unit starts, starts is unchanged, no FAILED, one line says why"
s19tickwait sb 3
USB=$(s19unit "$RSB" sb N01)
nostart() {   # nostart ROOT NAME UNIT
	[ "$(s19ncalls "$2")" = 0 ] && [ "$(t6starts "$2")" = 0 ] && [ "$(cat "$3/starts" 2>/dev/null || echo 0)" = 0 ] && [ -z "$(ls "$1"/state/"$2"/node/*/FAILED 2>/dev/null)" ] &&
		[ "$(s19turns "$1")" = 0 ] && ! t6logq "$(t6st "$1" "$2")" 'started N01 '
}
oneline() { [ "$(t6logn "$(t6st "$1" "$2")" "$3")" = 1 ]; }
t6ok "S22-AC-5: three balance holds, three ticks: no start call, starts unchanged (0), no FAILED, no turn taken, no start line (sb)" nostart "$RSB" sb "$USB"
t6ok "S22-AC-5: ... one status line for the streak names claude, deepseek and local, each with its reason (sb)" oneline "$RSB" sb 'claude.*balance hold.*deepseek.*balance hold.*local.*balance hold'
t6cap "$RSB" refresh --profile local 2>/dev/null   # freed: the units start on local (checked at the end)

echo "== S22-AC-5: a metered profile at its admission limit admits nothing new; a running session is not cut off"
sa_ids() { grep -E "^start .*/state/sa/node/" "$T06/sa.log" 2>/dev/null | sed -E 's|.*/state/sa/node/([A-Z0-9]+) .*|\1|'; }
sa_declined() { t6logq "$(t6st "$RSA" sa)" 'N02: not started, no profile can take it: deepseek: admission budget 1.00: exposure 0.60 plus reserve 0.60' &&
	t6logq "$(t6st "$RSA" sa)" 'N03: not started, no profile can take it: deepseek: admission budget'; }
dl sa_declined
IDA=$(sa_ids | head -n 1) PIDA=$(cat "$RSA/state/sa/node/${IDA:-none}/session.pid" 2>/dev/null)
sa_limit() {
	[ "$(t6starts sa)" = 1 ] && [ -n "$IDA" ] && t6num "$RSA" deepseek reserved_usd 0.60 && t6num "$RSA" deepseek exposure_usd 0.60 &&
		! HOME="$H_SA" t6admits "$RSA" deepseek
}
t6ok "S22-AC-5: at the budget of 1.00 (0.60 reserved, 0.60 more asked) of three nodes one is admitted: one start call, the others declined (sa)" sa_limit
sa_others() {
	local n
	for n in N01 N02 N03; do
		[ "$n" = "$IDA" ] && continue
		[ ! -e "$RSA/state/sa/node/$n/session.pid" ] && [ ! -e "$RSA/state/sa/node/$n/FAILED" ] && [ "$(cat "$RSA/state/sa/node/$n/starts" 2>/dev/null || echo 0)" = 0 ] || return 1
	done
}
t6ok "S22-AC-5: the two others have no session, no start counted, no FAILED (sa)" sa_others
sa_alive() { [ -n "$PIDA" ] && kill -0 "$PIDA" 2>/dev/null && ! grep -qE "$IDA.*(stopped|ended)" "$RSA/state/sa/status.log"; }
t6ok "S22-AC-5: the running session is not cut off: its pid is alive and no stop or end line names it (sa)" sa_alive
: >"$G_SA"   # the session ends and settles
sa_settled() { t6num "$RSA" deepseek settled_usd 0.90 && t6num "$RSA" deepseek reserved_usd 0 && ! kill -0 "$PIDA" 2>/dev/null; }
t6ok "S22-AC-5: the running session settles its actual cost, 0.90 (above its reservation), with nothing reserved (sa)" dl sa_settled
sa_ended() { t6logq "$(t6st "$RSA" sa)" 'session N01 ended \(rc 0\)'; }
dl sa_ended
hbwait "$(t6st "$RSA" sa)" 1   # one more tick at the limit
sa_after() { [ "$(t6starts sa)" = 1 ] && [ -z "$(ls "$RSA"/state/sa/node/*/FAILED 2>/dev/null)" ] && ! HOME="$H_SA" t6admits "$RSA" deepseek; }
t6ok "S22-AC-5: at the limit after the settlement (0.90 + 0.60 > 1.00) one more tick starts nothing and no call is made for any node: still one start call, no FAILED (sa)" sa_after

echo "== S22-AC-4: a window, a cooldown and the metered spend survive the restart, and the next attempt selects from them"
ra_after() { ind_starts ra 'claude deepseek' && [ "$(ind_win "$RRA" claude)" = "$WIN_RA" ]; }
t6ok "S22-AC-4: claude's window is still rejected after the restart: the next start takes deepseek, none takes claude, no new reading (ra)" dl ra_after
ra_unit() {
	[ "$(cat "$UA/profile")" = deepseek ] && [ "$(awk '{print $2}' "$UA/profiles" | paste -sd' ')" = 'claude deepseek' ] && [ ! -e "$UA/FAILED" ] &&
		[ "$(grep -E 'started N01 ' "$RRA/state/ra/status.log" | sed -E 's/.*, profile ([a-z]+)([;,].*)?$/\1/' | paste -sd' ')" = 'claude deepseek' ] &&
		[ "$(cat "$UA/starts")" = 1 ]
}
t6ok "S22-AC-4: the unit keeps its history: its profiles file and the start lines say claude then deepseek, the profile file deepseek, starts 1, no FAILED (ra)" dl ra_unit
t6ok "S22-AC-4: claude is not asked again: its one start call is the first loop's (ra)" sh -c "[ \"\$(grep -cE ' start [^ ]*/state/ra/node/N01 claude\$' '$T06/ra.calls')\" = 1 ]"
rb_after() { ind_starts rb deepseek && s19cooling "$RRB" claude && [ "$(cat "$UB/profile")" = deepseek ]; }
t6ok "S22-AC-4: claude's cooldown, held before the restart, holds after it: the unit's next start (after the session ends) takes deepseek, not claude (rb)" dl rb_after
rc_after() { ind_starts rc 'claude deepseek'; }
t6ok "S22-AC-4: claude's cooldown (COOLDOWN=3600, written at the limit end) holds after the restart: the next start takes deepseek (rc)" dl rc_after
t6ok "S22-AC-4: ... claude's one start call is the first loop's: it is not started again (rc)" sh -c "[ \"\$(grep -cE ' start [^ ]*/state/rc/node/N01 claude\$' '$T06/rc.calls')\" = 1 ]"
rc_cool() { [ "$(ind_field "$RRC" claude cooldown_until)" = "$COOL_RC" ]; }
t6ok "S22-AC-4: ... claude's cooldown_until in the record is unchanged by the restart (rc)" dl rc_cool
rd_after() { ind_starts rd 'deepseek local'; }
t6ok "S22-AC-4: deepseek's settled spend, 0.90 of 1.00, holds after the restart: the next start takes local, not deepseek (rd)" dl rd_after
rd_spend() { [ "$(ind_field "$RRD" deepseek settled_usd)" = "$SET_RD" ] && t6num "$RRD" deepseek settled_usd 0.90 && ! HOME="$H_RD" t6admits "$RRD" deepseek; }
t6ok "S22-AC-4: ... the spend is still 0.90 in the record and deepseek still admits nothing (rd)" rd_spend
rd_line() { grep -qE "started N01 .*, profile local([;,]|\$)" "$RRD/state/rd/status.log" && [ "$(cat "$UD/profile")" = local ] && [ ! -e "$UD/FAILED" ]; }
t6ok "S22-AC-4: ... the start line and the profile file name local, no FAILED (rd)" dl rd_line

echo "== S22-AC-5: freeing the last profile starts the unit on it"
t6ok "S22-AC-5: once local is freed the unit starts, on local (sb)" dl ind_starts sb local
t6done
