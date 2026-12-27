#!/bin/bash
# S27 slice 2 (S27-AC-4): under a soft hold whose newest reading is older than USAGE_PROBE_AGE, a profile whose harness has no
# small-model start gets no usage probe from the loop (T06's probe, see loop-t06-probe.test.sh), and the status log says why once:
# one line naming the profile and "small-model start", however many ticks follow. The harness is asked per profile, not once for
# the loop: case A is the fake harness standing in for Codex, configured without the small-model start (FAKE_HARNESS_SMALL=0)
# under a profile with HARNESS=fake; case B is a loop of the default fake harness (whose small start works) whose only profile has
# HARNESS=codex, written by hand without AUTH (the codex backend's small_capable() is false). A case of "no probe" is checked
# beside a loop of the same world that does probe (the control: HARNESS=fake with the small start), so that a loop with no probe
# step at all cannot pass it. The fixture is testdata/lib/loop-t06.sh. The text of the line is not pinned beyond the profile's
# name and the phrase "small-model start" (the spec's words).
#   sh scheduler/loop-s27.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

probes() { t6smalls "$1" /probe/; }                      # probes <name>: the probes the loop started (small-model calls in probe/)
ge_probes() { [ "$(probes "$1")" -ge "$2" ]; }           # ge_probes <name> <n>
probed_lines() { t6logn "$(t6st "$1" "$2")" 'usage probe: .*probing'; }   # probed_lines ROOT NAME: the status lines that say a probe starts
# skipped ROOT NAME PROFILE: the status lines naming PROFILE and its harness's lack of a small-model start
skipped() { t6logn "$(t6st "$1" "$2")" "($3.*small-model start|small-model start.*$3)"; }

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of every reading (four hours away)
RC=$(t6root c) RA=$(t6root a) RB=$(t6root b)
# Both 95% and 80% with four hours remaining project past 90%. Cases C and A use an hour-old reading and the default
# probe age. Case B gives the new quota reading time to age past its shorter probe threshold.
t6profile s27c HARNESS=fake
t6profile s27a HARNESS=fake
printf '%s\n' HARNESS=codex >"$HOME/.config/noodlebot/profiles/s27b"   # a codex profile of a subscription login: no AUTH, no TOKEN_FILE
t6reading "$RC" zu/node/S1 s27c 0.95 "$R5" allowed 3600
t6reading "$RA" zu/node/S1 s27a 0.95 "$R5" allowed 3600
t6reading "$RB" zu/node/S1 s27b 0.80 "$R5" allowed 3600
# Case B needs a usable read below actual reserve but above projected reserve.
mkdir -p "$T06/s45-bin" "$T06/s45-login" || exit 1
ln -s "$src/testdata/harness/codex/codex" "$T06/s45-bin/codex" || exit 1
printf 'chatgpt\n' >"$T06/s45-login/fake-login"

t6loop "$RC" ctl SCHED_PROFILES=s27c
t6loop "$RA" nosm SCHED_PROFILES=s27a FAKE_HARNESS_SMALL=0
t6loop "$RB" cdx SCHED_PROFILES=s27b S45_PERCENT=80 S45_RESET_IN=14460 USAGE_PROBE_AGE=1 \
	"PATH=$T06/s45-bin:$bin06:$PATH" "CODEX_HOME=$T06/s45-login"
DL=$(($(date +%s) + 20))

control_probes() { ge_probes ctl 1 && [ "$(probed_lines "$RC" ctl)" -ge 1 ]; }   # the control: the same hold, a harness with the small start: a probe
held() { t6logq "$(t6st "$1" "$2")" 'throttle engaged'; }
nosm_said() { [ "$(skipped "$RA" nosm s27a)" -ge 1 ]; }
cdx_said() { [ "$(skipped "$RB" cdx s27b)" -ge 1 ]; }

echo "== S27-AC-4: a soft hold with a stale reading on a profile whose harness has no small-model start: no probe, one status line"
t6ok "S27-AC-4: the control (HARNESS=fake with the small-model start, same hold, reading an hour old) starts a probe" dl control_probes
t6ok "S27-AC-4: case A, the fake harness without the small-model start (FAKE_HARNESS_SMALL=0, profile s27a): the throttle engages" dl held "$RA" nosm
t6ok "S27-AC-4: case A: the status log says that the profile's harness has no small-model start" dl nosm_said
nosm_none() { t6quiet nosm $(($(t6ticks nosm) + 3)) && [ "$(probes nosm)" = 0 ] && [ "$(probed_lines "$RA" nosm)" = 0 ] && control_probes; }
t6ok "S27-AC-4: case A: no probe starts in three more ticks, while the control's world probes (nosm; ctl as the control)" nosm_none
nosm_once() { [ "$(skipped "$RA" nosm s27a)" = 1 ]; }
t6ok "S27-AC-4: case A: the line is said once: still one line after three more ticks (nosm)" nosm_once
t6ok "S27-AC-4: case B, a profile with HARNESS=codex and no AUTH under the default fake harness: the throttle engages" dl held "$RB" cdx
t6ok "S27-AC-4: case B: the status log says that the profile's harness has no small-model start" dl cdx_said
cdx_none() { t6quiet cdx $(($(t6ticks cdx) + 3)) && [ "$(probes cdx)" = 0 ] && [ "$(probed_lines "$RB" cdx)" = 0 ] && control_probes; }
t6ok "S27-AC-4: case B: no probe starts in three more ticks, while the control's world probes (cdx; ctl as the control)" cdx_none
cdx_once() { [ "$(skipped "$RB" cdx s27b)" = 1 ]; }
t6ok "S27-AC-4: case B: the line is said once: still one line after three more ticks (cdx)" cdx_once
t6done
echo "PASS: S27 loop"
