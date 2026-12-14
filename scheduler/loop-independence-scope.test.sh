#!/bin/bash
# S22 slice 3 (S22-AC-6, S22-AC-7): the exclusive work scope and the unchanged default, end to end. The fixtures are the ones of the
# older loop tests, composed: testdata/lib/independence.sh (the fake harness, the fake forge, the profiles claude, deepseek and
# local), loop-s20.sh (the S20 world with every unit kind: nodes, triage, update, feedback) and loop-s09.sh (the pickup world).
# Every loop has a root of its own and all run at the same time.
#   sc  AC-6: SCHED_SCOPE_ISSUES=319 with SCHED_PROFILES=claude,deepseek,local: the in-scope node I04, triage #319, update of PR 41
#       and feedback of I01 start (the node's status line, unit profile file and unit profiles file name claude); the unrelated
#       node O03, triage #318, update of PR 21 and feedback of O02 are never started, take no turn, get no profile and no FAILED,
#       keep their state and appear in no start line of the fake harness
#   su  AC-6: the same world with the setting unset (and no profile settings): every one of those units starts as before, on the
#       built-in profile: no ", profile" in any status line, no profile file, no capacity record
#   pl  AC-6: the pickup step with SCHED_SCOPE_ISSUES=13: the comment on issue 13 is handled (one reply), the comment on issue 14
#       and the unprefixed comment on the log issue are not (no reply, not in the pickup run's prompt)
#   pm  AC-6: SCHED_SCOPE_ISSUES=999: no comment is handled, no pickup run, no small-model call
#   pn  AC-6: the pickup step with the setting unset: the comments on 13 and on 14 are both handled
#   a7  AC-7: none of SCHED_PROFILE, SCHED_PROFILES, SCHED_SCOPE_ISSUES and the probe settings, no profile file in HOME: the unit
#       starts on the built-in profile (the fake harness has no SCHED_PROFILE), capacity.py is never called, no status line says
#       ", profile", the unit's profile file says anthropic, the unit runs to its PR (the second half of AC-7, the suite in CI, is the PR's run)
#   sh scheduler/loop-independence-scope.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S20_|T06_|IND_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/independence.sh"
. "$src/testdata/lib/loop-s20.sh"
. "$src/testdata/lib/loop-s09.sh"

H_SC=$(ind_home sc)
H_BARE=$IND/home-bare   # a HOME with the token files and no profile file
mkdir -p "$H_BARE/.config/noodlebot"
cp "$HOME/.config/noodlebot/token" "$HOME/.config/noodlebot/oauth-token" "$H_BARE/.config/noodlebot/"
NO_PROFILE_FILES=0
[ -z "$(find "$H_BARE/.config/noodlebot" -path '*profiles*' -type f 2>/dev/null)" ] && NO_PROFILE_FILES=1
RA7=$(t6root a7)
G_A7=$T06/gate-a7

# ---- the S20 world, twice: sc (scope 319, profiles) and su (unset): units of every kind, in scope (#319) and out (#318)
for t in sc su; do
	s20new "$t"
	s20repo "$t" "I04:319 I01:319 O03:318 O02:318" "node/I01-first node/O02-followup-1 spec/triage-319-upd spec/triage-318-upd"
	s20issue "$t" 318 noodlebot
	s20issue "$t" 319 noodlebot
	s20pr "$t" 11 node/I01-first MERGEABLE
	s20pr "$t" 12 node/O02-followup-1 MERGEABLE
	s20pr "$t" 21 spec/triage-318-upd CONFLICTING
	s20pr "$t" 41 spec/triage-319-upd CONFLICTING
	s20feedback "$t" I01 11 node/I01-first
	s20feedback "$t" O02 12 node/O02-followup-1
	d=$(s20state "$t")
	mkdir -p "$d/node/O03" "$d/issue/318" "$d/pr/21"
	for p in node/O03 node/O02 issue/318 pr/21; do mkdir -p "$d/$p"; echo kept >"$d/$p/kept"; done
done
SC=$(s20state sc) SU=$(s20state su)

# ---- the pickup world (the model of loop-s20-pickup.test.sh): specs of the nodes on remote08's main, comments on issues 13 and 14
mkdir -p "$tmp/work08/nodes"
for s in A01:11 B02: C03:13 D04:14 E05:14 F06:13 H09:13; do
	{ printf '# %s - s\n\n**Owns:** nothing\n' "${s%%:*}"; [ -z "${s#*:}" ] || printf '**Resolves:** #%s\n' "${s#*:}"; } >"$tmp/work08/nodes/${s%%:*}-s.md"
done
git -C "$tmp/work08" add -A && git -C "$tmp/work08" -c user.name=t -c user.email=t@t commit -q -m specs &&
	git -C "$tmp/work08" push -q "$tmp/remote08.git" main
for n in pl pm pn; do s09world "$n"; s09seed "$n"; s09usage "u$n" open; done
LOG_PL=$(tool logissue "$(fk pl)") LOG_PM=$(tool logissue "$(fk pm)")
IN_PL=$(s09comment pl 13 "in-scope words for C03")
s09comment pl 14 "unrelated words on fourteen" >/dev/null
s09comment pl "${LOG_PL:-0}" "unrelated words on the log" >/dev/null
s09decide pl "$IN_PL" note
IN_PM=$(s09comment pm 13 "words nobody may sort")
s09comment pm "${LOG_PM:-0}" "unrelated words on the log" >/dev/null
s09decide pm "$IN_PM" note
A_PN=$(s09comment pn 13 "words on thirteen")
B_PN=$(s09comment pn 14 "words on fourteen")
tool script "$S09/pn.small" "$(printf '[{"item": %s, "action": "note", "reason": "r"}, {"item": %s, "action": "note", "reason": "r"}]' "$A_PN" "$B_PN")"

# ---- AC-7's world: one node, the built-in profile (no profile settings at all), its session held until its PR is opened
ind_world "$RA7" a7 "N01:7"

# ---- the loops
s20loop sc HOME="$H_SC" SCHED_PROFILES=claude,deepseek,local USAGE_PROBE=0 SCHED_SCOPE_ISSUES=319 SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop su HOME="$H_BARE" SCHED_RAMP=0 SCHED_THROTTLE=0
s09loop pl $(UV pl) NOODLEBOT_NOW=2026-06-01T12:00:00 SCHED_SCOPE_ISSUES=13 FAKE_HARNESS_SCRIPT="$S08/plain.events"
s09loop pm $(UV pm) NOODLEBOT_NOW=2026-06-01T12:00:00 SCHED_SCOPE_ISSUES=999 FAKE_HARNESS_SCRIPT="$S08/plain.events"
s09loop pn $(UV pn) NOODLEBOT_NOW=2026-06-01T12:00:00 FAKE_HARNESS_SCRIPT="$S08/plain.events"
ticker pl; ticker pm; ticker pn
t6loopfk "$RA7" a7 HOME="$H_BARE" SCHED_REPORT=0 FAKE_FORGE_CALLS="$T06/a7.fkcalls" SCHED_MAX=1 T06_HOLD_START="$G_A7"
ind_drive a7 N01 1 "$G_A7" "$RA7"
DL=$(($(date +%s) + 120))
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }

echo "== S22-AC-6: SCHED_SCOPE_ISSUES=319: the in-scope units of every kind start, on the profile the order names"
t6ok "S22-AC-6: the in-scope node I04 (Resolves #319) starts (sc)" dl s20started sc '/fake:node I04$'
t6ok "S22-AC-6: the triage of the in-scope issue #319 starts (sc)" dl s20started sc '/fake:triage 319$'
t6ok "S22-AC-6: the update of the in-scope spec PR #41 starts (sc)" dl s20started sc '/fake:triage --update 41$'
t6ok "S22-AC-6: the feedback session of the in-scope node I01 starts (sc)" dl s20started sc '/fake:node --feedback 11$'
sc_prof() {
	[ "$(cat "$SC/node/I04/profile" 2>/dev/null)" = claude ] && [ "$(awk '{print $2}' "$SC/node/I04/profiles" 2>/dev/null | sort -u)" = claude ] &&
		grep -qE "started I04 .*, profile claude([;,]|\$)" "$SC/status.log"
}
t6ok "S22-AC-6: the in-scope node's status line, profile file and profiles file name claude, the first profile of the order (sc)" dl sc_prof

echo "== S22-AC-6: ... and the unrelated units of every kind are never started or handled"
t6ok "S22-AC-6: the scope runs ticked twice more (the later-tick checks)" s20ticks 2 sc su
held() {   # held TAG START-REGEX KEY DIR: s20held_ok, and the unit has no profile (no capacity claim was made for it)
	s20held_ok "$1" "$2" "$3" "$4" && [ ! -e "$4/profile" ] && [ ! -e "$4/profiles" ] && [ ! -e "$4/starts" ]
}
t6ok "S22-AC-6: the unrelated node O03 (Resolves #318): no start, no turn, no FAILED, no profile, state kept (sc)" held sc '/fake:node O03$' O03 "$SC/node/O03"
t6ok "S22-AC-6: the triage of the unrelated issue #318: no start, no turn, no FAILED, no profile, state kept (sc)" held sc '/fake:triage 318$' '#318' "$SC/issue/318"
t6ok "S22-AC-6: the update of the unrelated spec PR #21: no start, no turn, no FAILED, no profile, state kept (sc)" held sc '/fake:triage --update 21$' 'PR#21' "$SC/pr/21"
t6ok "S22-AC-6: the feedback of the unrelated node O02: no start, no turn, no FAILED, no profile, state kept (sc)" held sc '/fake:node --feedback 12$' O02 "$SC/node/O02"
t6ok "S22-AC-6: its FEEDBACK.md is still pending (not handled) (sc)" test -s "$SC/node/O02/FEEDBACK.md"
t6ok "S22-AC-6: no start line of the fake harness names an unrelated unit (sc)" \
	sh -c "! grep -E '^(start|resume) .*(node O03|triage 318|triage --update 21|node --feedback 12)\$' '$(s20harness sc)'"
sc_four() {   # the distinct prompts of the start lines (the run's fake harness starts a unit again once its session has ended)
	[ "$(grep -E '^start ' "$(s20harness sc)" | sed -E 's/^start [^ ]+ //' | sort -u | paste -sd'|')" = \
		'/fake:node --feedback 11|/fake:node I04|/fake:triage --update 41|/fake:triage 319' ]
}
t6ok "S22-AC-6: the fake harness was asked for the four in-scope units and for no other (sc)" sc_four

echo "== S22-AC-6: the setting unset: every one of those units starts as before, on the built-in profile"
t6ok "S22-AC-6: unset: the node I04 starts (su)" dl s20started su '/fake:node I04$'
t6ok "S22-AC-6: unset: the node O03 starts (su)" dl s20started su '/fake:node O03$'
t6ok "S22-AC-6: unset: the triage of #318 starts (su)" dl s20started su '/fake:triage 318$'
t6ok "S22-AC-6: unset: the triage of #319 starts (su)" dl s20started su '/fake:triage 319$'
t6ok "S22-AC-6: unset: the update of PR #21 starts (su)" dl s20started su '/fake:triage --update 21$'
t6ok "S22-AC-6: unset: the update of PR #41 starts (su)" dl s20started su '/fake:triage --update 41$'
t6ok "S22-AC-6: unset: the feedback session of O02 starts (su)" dl s20started su '/fake:node --feedback 12$'
t6ok "S22-AC-6: unset: the feedback session of I01 starts (su)" dl s20started su '/fake:node --feedback 11$'
su_builtin() {
	local f
	grep -q 'started ' "$SU/status.log" && ! grep -q ', profile' "$SU/status.log" || return 1
	for f in "$SU"/node/*/profile; do [ "$(cat "$f")" = anthropic ] || return 1; done
	[ -z "$(cat "$SU"/node/*/profiles 2>/dev/null | awk '$2 != "anthropic"')" ] && [ ! -e "$S20/su/data/state/capacities.json" ] && [ ! -e "$SU/capacities.json" ]
}
t6ok "S22-AC-6: unset: no status line names a profile, every unit's profile is the built-in anthropic, no capacity record is written (the built-in profile) (su)" su_builtin

echo "== S22-AC-6: the pickup step"
IN_ONE() { [ "$(tool count "$(fk pl)" 13 'Noted (')" = 1 ]; }
npend() { ls "$(s09st "$1")"/pickup/pending/*.json 2>/dev/null | wc -l; }
quiet_since() { [ "$(tool count "$(fk "$1")" "$2" 'Noted (')" = 0 ] && [ "$(tool count "$(fk "$1")" "$2" 'Not recorded')" = 0 ]; }
t6ok "S22-AC-6: the tick with an in-scope comment runs the pickup session and handles it (pl)" dl handled pl "$IN_PL"
t6ok "S22-AC-6: setup: the scoped-out loop's report left both comments for pickup (pm)" dl ge npend 2 pm
t6ok "S22-AC-6: unset: both comments are handled, the one on 13 and the one on 14 (pn)" eval 'dl handled pn "$A_PN" && dl handled pn "$B_PN"'
mark pl pm pn; ticks_since 1 pl pm pn
t6ok "S22-AC-6: one small-model call in the in-scope loop (pl)" is s09small 1 pl
pl_prompt=$(ls "$(s09st pl)"/pickup/*/prompt.md 2>/dev/null | head -n 1)
t6ok "S22-AC-6: its prompt holds the in-scope comment and no unrelated one (pl)" \
	sh -c "[ -n '$pl_prompt' ] && grep -q 'in-scope words' '$pl_prompt' && ! grep -q 'unrelated words' '$pl_prompt'"
t6ok "S22-AC-6: the in-scope comment got its one reply (pl)" IN_ONE
t6ok "S22-AC-6: no reply on the unrelated issue's thread or the log issue, and neither comment is handled (pl)" \
	eval 'quiet_since pl 14 && quiet_since pl "$LOG_PL" && [ "$(npend pl)" = 2 ]'
t6ok "S22-AC-6: a tick with only unrelated comments starts no pickup run, no small-model call (pm)" is s09small 0 pm
t6ok "S22-AC-6: it says nothing of a pickup run, and neither comment gets a reply or is handled (pm)" eval 'is s09count 0 pm "pickup run|pickup: no run" && is nrec 0 pm && [ "$(npend pm)" = 2 ]'
t6ok "S22-AC-6: unset: one small-model call, one reply on each thread (pn)" \
	eval 'is s09small 1 pn && [ "$(tool count "$(fk pn)" 13 "Noted (")" = 1 ] && [ "$(tool count "$(fk pn)" 14 "Noted (")" = 1 ]'

echo "== S22-AC-7: none of the new settings, no profile file: the unit starts on the built-in profile with today's environment"
t6ok "S22-AC-7: setup: HOME holds no profile file (a7)" test "$NO_PROFILE_FILES" = 1
t6ok "S22-AC-7: the unit starts and runs to its PR (a7)" dl ind_ranto "$RA7" a7
t6ok "S22-AC-7: its one start was given no SCHED_PROFILE (the fake harness's start has none) (a7)" eval '[ "$(s19first a7 N01)" = - ] && [ "$(s19ncalls a7)" = 1 ]'
t6ok "S22-AC-7: capacity.py is never called (a7)" t6capless "$RA7"
a7_line() {
	[ "$(t6logn "$(t6st "$RA7" a7)" 'started N01 ')" = 1 ] && ! grep -q ', profile' "$(t6st "$RA7" a7)/status.log" &&
		[ "$(cat "$(s19unit "$RA7" a7 N01)/profile")" = anthropic ] && [ -z "$(awk '$2 != "anthropic"' "$(s19unit "$RA7" a7 N01)/profiles")" ] &&
		[ ! -e "$(s19unit "$RA7" a7 N01)/FAILED" ] && [ ! -e "$RA7/state/capacities.json" ]
}
t6ok "S22-AC-7: its start line has no ', profile', the unit's profile is the built-in anthropic, no FAILED, no capacity record (a7)" a7_line
t6done
