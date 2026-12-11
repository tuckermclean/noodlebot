#!/bin/bash
# S22 slice 1 (S22-AC-1): the failover matrix of three profiles, end to end. The fixture is testdata/lib/independence.sh (on
# loop-t06.sh, loop-s19.sh and loop-s19-error.sh): a fake forge whose graph has nodes that resolve an issue, the fake harness
# (its call log has the profile each start ran under), and the profiles claude, deepseek and local; every loop runs
# SCHED_PROFILES=claude,deepseek,local on a root of its own, and all run at the same time. A node's session is held until its
# PR is opened on the fake forge (as the session would), then ends: the unit "runs to its PR".
#   ct  control: no profile held: the unit starts on claude (the first of the order) and ends with its PR
#   fa  claude's five-hour window is rejected (a hard hold): the next start takes deepseek, the unit runs to its PR
#   fb  claude's and deepseek's windows are rejected: the next start takes local, the unit runs to its PR
#   fc  claude and deepseek have no credential (their TOKEN_FILEs do not exist): local runs the unit to its PR
#       Every case: the start's status line names the profile ("started N01 ..., profile X"), so do the unit's profile file and the
#       lines of its profiles file, and no start (the fake harness's call log, the unit's profile file and profiles file) uses a profile
#       that was ineligible: exactly one start, on the expected profile.
#   fd  the hard limit of a running unit's profile: N01's first session (claude) commits a RED slice and ends on a limit with a
#       rejected window (reset in an hour), N02's session runs on claude. claude is marked at once: the next start of N01 takes
#       deepseek (no third start follows), N02's session on claude goes on (not stopped), and N01's work is not restarted from
#       scratch: the same worktree, branch and HEAD, the RED commit, the frozen test, the brief and the evidence are intact, the
#       restart is a new session (no resume) whose start is given back (starts is 1), no FAILED; it runs to its PR.
#   sh scheduler/loop-independence-failover.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|IND_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/independence.sh"

NOW=$(date +%s)
RESET=$((NOW + 3600))
ind_profiles "$HOME"
H_NC=$(ind_home nc claude deepseek)
RCT=$(t6root ct) RFA=$(t6root fa) RFB=$(t6root fb) RFC=$(t6root fc) RFD=$(t6root fd)
G_CT=$T06/gate-ct G_FA=$T06/gate-fa G_FB=$T06/gate-fb G_FC=$T06/gate-fc G_FD=$T06/gate-fd

t6reading "$RFA" zu/node/S1 claude 1.0 "$RESET" rejected 3600
t6reading "$RFB" zu/node/S1 claude 1.0 "$RESET" rejected 3600
t6reading "$RFB" zu/node/S2 deepseek 1.0 "$RESET" rejected 3600
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-lim"}'
	t6usage 1.0 "$RESET" rejected
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"You have hit your limit","cost":null,"turns":1,"limit":true}'
} >"$T06/s22-limit.events"

for c in ct:"$RCT" fa:"$RFA" fb:"$RFB" fc:"$RFC"; do ind_world "${c#*:}" "${c%%:*}" "N01:7"; done
ind_world "$RFD" fd "N01:7 N02:8"
s19live "$RFD" fd N02 claude && N2=$t6live_pid
ind_loop "$RCT" ct T06_HOLD_START="$G_CT"
ind_loop "$RFA" fa T06_HOLD_START="$G_FA"
ind_loop "$RFB" fb T06_HOLD_START="$G_FB"
ind_loop "$RFC" fc HOME="$H_NC" T06_HOLD_START="$G_FC"
ind_loop "$RFD" fd SCHED_MAX=2 S19_SCRIPTS="claude=$T06/s22-limit.events" IND_RCS="claude=1" IND_COMMIT=claude IND_GATES="deepseek=$G_FD"
ind_drive ct N01 1 "$G_CT" "$RCT"
ind_drive fa N01 1 "$G_FA" "$RFA"
ind_drive fb N01 1 "$G_FB" "$RFB"
ind_drive fc N01 1 "$G_FC" "$RFC"
ind_drive fd N01 2 "$G_FD" "$RFD"
DL=$(($(date +%s) + 120))

no_other() {   # no_other NAME PROFILE...: no start call of the fake harness under any of the PROFILEs, and none in the unit's profiles file
	local n=$1 p u
	shift
	u=$(s19unit "$T06/d-$n" "$n" N01)
	for p in "$@"; do
		! grep -E " start [^ ]*/state/$n/node/" "$T06/$n.calls" 2>/dev/null | awk '{print $4}' | grep -qxF "$p" || return 1
		! awk '{print $2}' "$u/profiles" 2>/dev/null | grep -qxF "$p" || return 1
	done
}
case_ok() {   # case_ok ROOT NAME PROFILE IDLE...: the unit ran to its PR on PROFILE alone; the other profiles (IDLE...) were never used
	local root=$1 n=$2 p=$3
	shift 3
	[ "$(ind_profs "$n")" = "$p" ] && ind_unit_on "$root" "$n" N01 "$p" && no_other "$n" "$@"
}

echo "== S22-AC-1: with nothing held the first profile of the order takes the unit (control)"
t6ok "S22-AC-1: no profile held: the unit's one start is under claude (ct)" dl ind_starts ct claude
t6ok "S22-AC-1: ... the unit runs to its PR: the PR is open and its session ended with it (ct)" dl ind_ranto "$RCT" ct
t6ok "S22-AC-1: ... the status line, the profile file and the profiles file name claude, and no start used deepseek or local (ct)" case_ok "$RCT" ct claude deepseek local

echo "== S22-AC-1: claude's window is rejected: the next start takes deepseek"
t6ok "S22-AC-1: claude rejected: the unit's one start is under deepseek (fa)" dl ind_starts fa deepseek
t6ok "S22-AC-1: ... the unit runs to its PR (fa)" dl ind_ranto "$RFA" fa
t6ok "S22-AC-1: ... the status line, the profile file and the profiles file name deepseek; no start used claude or local (fa)" case_ok "$RFA" fa deepseek claude local

echo "== S22-AC-1: claude's and deepseek's windows are rejected: the next start takes local"
t6ok "S22-AC-1: both remote windows rejected: the unit's one start is under local (fb)" dl ind_starts fb local
t6ok "S22-AC-1: ... the unit runs to its PR (fb)" dl ind_ranto "$RFB" fb
t6ok "S22-AC-1: ... the status line, the profile file and the profiles file name local; no start used claude or deepseek (fb)" case_ok "$RFB" fb local claude deepseek

echo "== S22-AC-1: both remote profiles without credentials: local runs the unit"
t6ok "S22-AC-1: no credential for claude and deepseek: the unit's one start is under local (fc)" dl ind_starts fc local
t6ok "S22-AC-1: ... the unit runs to its PR (fc)" dl ind_ranto "$RFC" fc
t6ok "S22-AC-1: ... the status line, the profile file and the profiles file name local; no start used claude or deepseek (fc)" case_ok "$RFC" fc local claude deepseek

echo "== S22-AC-1: a profile's hard limit marks it at once for the next attempt; the running session goes on; the work is not restarted"
UD=$(s19unit "$RFD" fd N01) WD=$RFD/worktrees/fd/N01
dl _ind_nth fd 1
SNAP=$(ind_snap "$RFD" fd N01 2>/dev/null)
second_on_deepseek() { ind_starts fd 'claude deepseek'; }
t6ok "S22-AC-1: claude's limit end: the next start of N01 takes deepseek, the first took claude (fd)" dl second_on_deepseek
claude_marked() { s19rec "$RFD" claude '"status": "rejected"'; }
t6ok "S22-AC-1: ... claude is marked at once: its capacity record keeps the rejected window, so no later start takes it (fd)" dl claude_marked
t6ok "S22-AC-1: ... the unit runs to its PR (fd)" dl ind_ranto "$RFD" fd
t6ok "S22-AC-1: ... exactly the two starts: claude then deepseek, none on local (fd)" second_on_deepseek
t6ok "S22-AC-1: ... the start lines name claude and then deepseek; the unit's profile file and last profiles line are deepseek (fd)" sh -c \
	"[ \"\$(grep -E 'started N01 ' '$RFD/state/fd/status.log' | sed -E 's/.*, profile ([a-z]+)([;,].*)?\$/\\1/' | paste -sd' ')\" = 'claude deepseek' ] && [ \"\$(cat '$UD/profile')\" = deepseek ] && [ \"\$(awk '{print \$2}' '$UD/profiles' | paste -sd' ')\" = 'claude deepseek' ]"
t6ok "S22-AC-1: N02's running session on claude is not stopped by claude's hard limit (fd)" sh -c \
	"kill -0 '$N2' 2>/dev/null && [ \"\$(cat '$(s19unit "$RFD" fd N02)/session.pid')\" = '$N2' ] && ! grep -qE 'N02.*(stopped|ended)' '$RFD/state/fd/status.log'"
same_work() {   # the worktree, branch, HEAD, RED commit, frozen test, brief and evidence are the ones the first attempt left
	[ -n "$SNAP" ] && [ "$(ind_snap "$RFD" fd N01 2>/dev/null)" = "$SNAP" ] && git -C "$WD" log --format=%s origin/main..HEAD | grep -qx 'test(N01): RED' &&
		[ -f "$WD/tests/red.test.sh" ] && [ -f "$WD/out/node/N01/brief.md" ] && [ -f "$WD/out/node/N01/red.log" ]
}
t6ok "S22-AC-1: the unit's work is not restarted from scratch: the same worktree, branch, HEAD, RED commit, frozen test, brief and evidence (fd)" same_work
t6ok "S22-AC-1: the restart is a new session (the harness saw no resume), its start given back: starts is 1, no FAILED (fd)" sh -c \
	"[ \"\$(cat '$UD/starts')\" = 1 ] && [ ! -e '$UD/FAILED' ] && [ \"\$(grep -cE '^resume ' '$T06/fd.log')\" = 0 ]"
t6done
