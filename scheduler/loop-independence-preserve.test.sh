#!/bin/bash
# S22 slice 4 (S22-AC-2, S22-AC-3): what a provider failure leaves behind, and what happens to a PR that has no final review yet. The
# fixture is testdata/lib/independence.sh (on loop-t06.sh, loop-s19.sh and loop-s19-error.sh): the fake harness, the fake forge, the
# profiles claude, deepseek and local; every loop runs SCHED_PROFILES=claude,deepseek,local on a root of its own and all run at once.
# AC-2: the session of claude commits a RED slice (the fake harness: tests/red.test.sh, out/node/N01/brief.md and red.log) and then ends
# as the case says. The next start takes deepseek; its session is held (a gate) until the test has looked at the worktree, then it
# finishes the slice GREEN as the fake session of its profile (a GREEN commit on the RED commit, the PR body with its table) and ends.
#   pe  claude's session ends on a provider_error event (rc 1)
#   lm  claude's session ends on a hard limit (a limit result, a rejected window resetting in an hour, rc 1)
#       Every case: the RED commit, the frozen test, the brief and the evidence are the ones the first attempt wrote (the same worktree,
#       branch, HEAD; a snapshot as in loop-independence-failover.test.sh), the second start is a start, not a resume (the harness log
#       never names the old session), the rendered unattended.md of the second session has the profile-switch line and the sentence
#       that the criterion -> evidence table keeps the rows of both attempts, and the finished unit has the RED and the GREEN commit,
#       the frozen test and the old evidence unchanged, and a PR body whose table has the row of the RED attempt (claude) and of the
#       GREEN attempt (deepseek).
# AC-3: a node whose session opened its PR (#30, no Fresh review comment) and ended with the limit or the provider error (the unit as a
# restarted loop finds it: loop-s19.sh's s19strand, its profile claude). One case of each branch, one of each end (the file stays small:
# every loop costs the loaded machine; loop-s19-stranded.test.sh has the other pairings):
#   ea  limit end, claude held, deepseek eligible: the unit is resumed on deepseek, whose fake session posts `Fresh review (approve) at
#       <head>`; the PR has its review, the end is a PR's end, no further start
#   wb  provider_error end, every profile held: no start, no FAILED, the unit is exactly one Waiting-on-you item naming PR #30 and the
#       wait for an inference profile, no review comment, its PR open
#   sh scheduler/loop-independence-preserve.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|IND_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/independence.sh"

NOW=$(date +%s)
RESET=$((NOW + 3600))
ind_profiles "$HOME"
RPE=$(t6root pe) RLM=$(t6root lm) REA=$(t6root ea) RWB=$(t6root wb)
G_PE=$T06/gate-pe G_LM=$T06/gate-lm

s19script "$T06/s22-pv-perr.events" server null
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-lim"}'
	t6usage 1.0 "$RESET" rejected
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"You have hit your limit","cost":null,"turns":1,"limit":true}'
} >"$T06/s22-pv-limit.events"

# ---- AC-2: the worlds and loops (the nodes' forge has no PR: the second session opens it)
ind_world "$RPE" pe "N01:7"
ind_world "$RLM" lm "N01:7"
ind_loop "$RPE" pe S19_SCRIPTS="claude=$T06/s22-pv-perr.events" IND_RCS=claude=1 IND_COMMIT=claude IND_GATES="deepseek=$G_PE" \
	IND_GREEN=deepseek IND_FORGE="$T06/fk/pe"
ind_loop "$RLM" lm S19_SCRIPTS="claude=$T06/s22-pv-limit.events" IND_RCS=claude=1 IND_COMMIT=claude IND_GATES="deepseek=$G_LM" \
	IND_GREEN=deepseek IND_FORGE="$T06/fk/lm"

# ---- AC-3: the stranded PRs. claude's session ended; its unit's profile is claude
strand3() {   # strand3 ROOT NAME KIND: s19strand's unit (KIND limit|perr), its profile claude
	local root=$1 n=$2 kind=$3
	s19strand "$root" "$n" "$kind" none
	echo claude >"$(s19unit "$root" "$n" N01)/profile"
}
strand3 "$REA" ea limit
strand3 "$RWB" wb perr
for R in "$REA"; do t6cap "$R" hold --profile claude --kind balance 2>/dev/null; done
for R in "$RWB"; do for p in claude deepseek local; do t6cap "$R" hold --profile "$p" --kind balance 2>/dev/null; done; done
s19sloop "$REA" ea SCHED_PROFILES=claude,deepseek,local IND_REVIEW=deepseek IND_FORGE="$T06/fk/ea"
s19sloop "$RWB" wb SCHED_PROFILES=claude,deepseek,local
DL=$(($(date +%s) + 120))

pword() { printf '(^|[^A-Za-z0-9._-])%s([^A-Za-z0-9._-]|$)' "$1"; }
flat() { tr '\n' ' ' <"$1" | tr -s ' '; }
WPE=$RPE/worktrees/pe/N01 WLM=$RLM/worktrees/lm/N01
UPE=$(s19unit "$RPE" pe N01) ULM=$(s19unit "$RLM" lm N01)

echo "== S22-AC-2: the second session starts (held at its gate): the first attempt's work is in the worktree"
dl _ind_nth pe 2
dl _ind_nth lm 2
SNAP_PE=$(ind_snap "$RPE" pe N01 2>/dev/null) SNAP_LM=$(ind_snap "$RLM" lm N01 2>/dev/null)
RED_PE=$(printf '%s\n' "$SNAP_PE" | sed -n 1p) RED_LM=$(printf '%s\n' "$SNAP_LM" | sed -n 1p)
FROZEN=$(printf '#!/bin/sh\necho red\nexit 1\n' | cksum)
kept() {   # kept NAME ROOT WT SNAP: the first attempt's RED commit, frozen test, brief and evidence stand in the one worktree
	local n=$1 root=$2 w=$3 snap=$4
	[ -n "$snap" ] && [ "$(ind_snap "$root" "$n" N01 2>/dev/null)" = "$snap" ] && [ "$(git -C "$w" log -1 --format=%s)" = 'test(N01): RED' ] &&
		[ "$(git -C "$w" log --format=%s origin/main..HEAD)" = 'test(N01): RED' ] && [ "$(git -C "$w" symbolic-ref --short HEAD)" = 'node/N01-node' ] &&
		[ "$(cksum <"$w/tests/red.test.sh")" = "$FROZEN" ] && [ "$(cat "$w/out/node/N01/brief.md")" = 'the brief of N01' ] &&
		[ "$(cat "$w/out/node/N01/red.log")" = 'RED: tests/red.test.sh fails' ] && [ -z "$(git -C "$w" status --porcelain 2>/dev/null)" ]
}
resumes() { local c; c=$(grep -cE "^resume [^ ]*/state/$1/node/N01 " "$T06/$1.log" 2>/dev/null); echo "${c:-0}"; }
fresh_start() {   # fresh_start NAME: claude, then deepseek, a start (no resume), the old session's id never named
	local n=$1 old=$2
	ind_starts "$n" 'claude deepseek' && [ "$(resumes "$n")" = 0 ] && ! grep -q "$old" "$T06/$n.log" &&
		grep -qE "^start [^ ]*/state/$n/node/N01 /fake:node N01\$" "$T06/$n.log"
}
switch_line() {   # the unit's unattended.md: one line naming claude and deepseek, saying the old conversation is not available
	local um=$1/unattended.md
	[ -s "$um" ] && grep -E "$(pword claude)" "$um" | grep -E "$(pword deepseek)" | grep -i 'conversation' | grep -qiE 'not available|unavailable'
}
both_attempts() {   # one sentence says the PR body's criterion -> evidence table has the rows of both attempts
	local um=$1/unattended.md
	[ -s "$um" ] && ! grep -qE '@[A-Z]+(-[A-Z]+)?@' "$um" && flat "$um" | grep -qE 'evidence[^.]{0,120}both attempts|both attempts[^.]{0,120}evidence'
}
t6ok "S22-AC-2: a provider error end after the RED commit: the RED commit, the frozen test, the brief and the evidence are in the same worktree and branch (pe)" kept pe "$RPE" "$WPE" "$SNAP_PE"
t6ok "S22-AC-2: a hard limit end after the RED commit: the RED commit, the frozen test, the brief and the evidence are in the same worktree and branch (lm)" kept lm "$RLM" "$WLM" "$SNAP_LM"
t6ok "S22-AC-2: ... the next profile's session is a fresh start on deepseek: no resume, the old session id never named, one start of claude before (pe)" fresh_start pe sess-s19
t6ok "S22-AC-2: ... the same for the limit end: a fresh start on deepseek, no resume, sess-lim never named (lm)" fresh_start lm sess-lim
t6ok "S22-AC-2: ... the unit's profile file, profiles file and start line say claude and then deepseek, starts is 1, no FAILED (pe)" sh -c \
	"[ \"\$(cat '$UPE/profile')\" = deepseek ] && [ \"\$(awk '{print \$2}' '$UPE/profiles' | paste -sd' ')\" = 'claude deepseek' ] && [ \"\$(cat '$UPE/starts')\" = 1 ] && [ ! -e '$UPE/FAILED' ] && grep -qE 'started N01 .*profile deepseek([;,]|\$)' '$RPE/state/pe/status.log'"
t6ok "S22-AC-2: ... the unit's profile file, profiles file and start line say claude and then deepseek, starts is 1, no FAILED (lm)" sh -c \
	"[ \"\$(cat '$ULM/profile')\" = deepseek ] && [ \"\$(awk '{print \$2}' '$ULM/profiles' | paste -sd' ')\" = 'claude deepseek' ] && [ \"\$(cat '$ULM/starts')\" = 1 ] && [ ! -e '$ULM/FAILED' ] && grep -qE 'started N01 .*profile deepseek([;,]|\$)' '$RLM/state/lm/status.log'"
t6ok "S22-AC-2: the second session's prompt (unattended.md) names the switch from claude to deepseek (pe)" switch_line "$UPE"
t6ok "S22-AC-2: ... and says the criterion -> evidence table keeps the rows of both attempts (pe)" both_attempts "$UPE"
t6ok "S22-AC-2: the second session's prompt (unattended.md) names the switch from claude to deepseek (lm)" switch_line "$ULM"
t6ok "S22-AC-2: ... and says the criterion -> evidence table keeps the rows of both attempts (lm)" both_attempts "$ULM"

echo "== S22-AC-2: the second session finishes the slice GREEN over the same worktree; its PR table holds both attempts"
: >"$G_PE"
: >"$G_LM"
DL=$(($(date +%s) + 120))
green() {   # green NAME ROOT WT RED: the unit ran to its PR; RED then GREEN on the branch; the frozen test and the old evidence are untouched
	local n=$1 root=$2 w=$3 red=$4
	ind_ranto "$root" "$n" && [ "$(git -C "$w" log --format=%s origin/main..HEAD | paste -sd'|')" = 'feat(N01): GREEN|test(N01): RED' ] &&
		[ "$(git -C "$w" rev-parse HEAD~1)" = "$red" ] && [ "$(git -C "$w" symbolic-ref --short HEAD)" = 'node/N01-node' ] &&
		[ "$(cksum <"$w/tests/red.test.sh")" = "$FROZEN" ] && [ -z "$(git -C "$w" diff "$red" HEAD -- tests/red.test.sh)" ] &&
		[ "$(cat "$w/out/node/N01/brief.md")" = 'the brief of N01' ] && [ "$(cat "$w/out/node/N01/red.log")" = 'RED: tests/red.test.sh fails' ]
}
table() { ind_table_ok "$1" "$2" "$(git -C "$3" rev-parse HEAD)" && [ "$(ind_prbody "$1" | grep -c "$(git -C "$3" rev-parse HEAD)")" = 1 ]; }
pr_ok() { table "$1" "$2" "$3" && pr_at_head "$1" "$3"; }
pr_at_head() { python3 -I -c 'import json, sys
pr = next(p for p in json.load(open(sys.argv[1] + "/prs.json")) if p["state"] == "open")
sys.exit(0 if pr["head_sha"] == sys.argv[2] else 1)' "$T06/fk/$1" "$(git -C "$2" rev-parse HEAD)"; }
t6ok "S22-AC-2: the unit runs to its PR with the RED commit under a GREEN one, frozen test and evidence unchanged (pe)" dl green pe "$RPE" "$WPE" "$RED_PE"
t6ok "S22-AC-2: ... the PR's head is the GREEN commit and its criterion -> evidence table has the RED row (claude) and the GREEN row (deepseek) (pe)" pr_ok pe "$RED_PE" "$WPE"
t6ok "S22-AC-2: the unit runs to its PR with the RED commit under a GREEN one, frozen test and evidence unchanged (lm)" dl green lm "$RLM" "$WLM" "$RED_LM"
t6ok "S22-AC-2: ... the PR's head is the GREEN commit and its criterion -> evidence table has the RED row (claude) and the GREEN row (deepseek) (lm)" pr_ok lm "$RED_LM" "$WLM"
t6ok "S22-AC-2: ... exactly the two starts, claude then deepseek, no third, no FAILED (pe)" sh -c \
	"[ \"\$(grep -cE ' start [^ ]*/state/pe/node/N01 ' '$T06/pe.calls')\" = 2 ] && [ ! -e '$UPE/FAILED' ]"
t6ok "S22-AC-2: ... exactly the two starts, claude then deepseek, no third, no FAILED (lm)" sh -c \
	"[ \"\$(grep -cE ' start [^ ]*/state/lm/node/N01 ' '$T06/lm.calls')\" = 2 ] && [ ! -e '$ULM/FAILED' ]"

# ---- AC-3
DL=$(($(date +%s) + 120))
echo "== S22-AC-3: a PR with no review after a limit or a provider error: resumed on an eligible profile, which posts the Fresh review"
UEA=$(s19unit "$REA" ea N01) UWB=$(s19unit "$RWB" wb N01)
SEA=$(t6st "$REA" ea) SWB=$(t6st "$RWB" wb)
first_is() { [ "$(s19first "$1" N01)" = "$2" ]; }
reason_is() { grep -qiE -- "last session ended: .*$2" "$1/unattended.md" 2>/dev/null && grep -q 'RESUMING AFTER A STOP' "$1/unattended.md"; }
pr_end() { grep -qE 'session N01 ended \(rc 0\) with a PR$' "$1/status.log" 2>/dev/null; }
settled() {   # settled NAME UNIT STATE: restarted once on deepseek, reviewed at the head, the end is a PR's end, no third start, no FAILED
	local n=$1 u=$2 s=$3
	first_is "$n" deepseek && ind_reviewed "$n" && pr_end "$s" && [ "$(t6starts "$n")" = 1 ] && [ "$(cat "$u/starts")" = 1 ] &&
		[ ! -e "$u/FAILED" ] && [ "$(cat "$u/profile")" = deepseek ] && grep -qE 'started N01 .*profile deepseek([;,]|$)' "$s/status.log" &&
		[ ! -e "$u/stranded" ] && [ ! -e "$u/stopped" ]
}
t6ok "S22-AC-3: limit end, PR #30 with no Fresh review, claude held: the unit starts again on deepseek, not on claude or local (ea)" dl first_is ea deepseek
t6ok "S22-AC-3: ... as a resume of the unit: its prompt has the resume section and the end reason (usage limit) (ea)" dl reason_is "$UEA" 'usage limit'
t6ok "S22-AC-3: ... the resumed session's Fresh review (approve) is on the forge at the PR's head (ea)" dl ind_reviewed ea
t6ok "S22-AC-3: ... the end is a PR's end, one start, starts 1, the profile and start line say deepseek, no FAILED, nothing stranded left (ea)" dl settled ea "$UEA" "$SEA"
no_wait_item() { ! printf '%s\n' "$1" | grep -qiE 'no Fresh review|inference profile'; }
ea_items=$(s19waiting "$REA" ea)
t6ok "S22-AC-3: ... the Waiting-on-you section has no item saying PR #30 has no review or waits for an inference profile (ea)" no_wait_item "$ea_items"

echo "== S22-AC-3: with no eligible profile the PR is exactly one Waiting-on-you item; no start, no failure, no PR left with neither"
s19tickwait wb 4
wb_items=$(s19waiting "$RWB" wb)
no_start() { [ "$(t6starts "$1")" = 0 ] && [ "$(s19ncalls "$1")" = 0 ] && [ "$(cat "$2/starts")" -le 1 ] && [ ! -e "$2/FAILED" ]; }
one_item() { [ "$(printf '%s\n' "$1" | grep -c '^- ')" = 1 ] && printf '%s\n' "$1" | grep -qiE 'PR #30' && printf '%s\n' "$1" | grep -qiE 'inference profile' &&
	printf '%s\n' "$1" | grep -qiE "$2"; }
once_line() { [ "$(grep -cE 'PR #30.*inference profile' "$1/status.log" 2>/dev/null)" = 1 ]; }
no_review() { [ "$(python3 -I -c 'import json, sys
print(len(json.load(open(sys.argv[1] + "/comments.json")).get("30", [])))' "$T06/fk/$1")" = 0 ]; }
unfinished() { no_review "$1" && grep -q 'node/N01-' "$2/open-prs.txt" && ! grep -qE 'session N01 ended \(rc [0-9]+\) with a PR$' "$2/status.log"; }
t6ok "S22-AC-3: provider error end, every profile held: no start however many ticks pass, starts unchanged, no FAILED (wb)" no_start wb "$UWB"
t6ok "S22-AC-3: ... the unit is exactly one Waiting-on-you item: it names PR #30, the provider error and the wait for an inference profile (wb)" one_item "$wb_items" 'provider'
t6ok "S22-AC-3: ... the status log says so once, naming PR #30 and the wait for an inference profile (wb)" once_line "$SWB"
t6ok "S22-AC-3: ... the unit is not finished: no review comment, its PR still open, the unit not stopped as a PR's end (wb)" unfinished wb "$SWB"
t6done
