#!/bin/bash
# T06 slice S3 (T06-AC-7): which profile a start runs under. With SCHED_PROFILE or SCHED_PROFILES set the loop takes each
# start's profile from capacity.py (the first eligible profile of the order, claimed for the start); with neither it reads
# usage.json through usage.py as today and never calls capacity.py; SCHED_THROTTLE=0 keeps today's meaning without profiles and,
# with them, turns off the soft holds only (a priority selection), never selecting a hard-held profile.
# The loop's other cases of T06 are in loop-t06-probe.test.sh (the probe, T06-AC-3), loop-t06-held.test.sh (what keeps a probe
# from starting, T06-AC-3 and T06-AC-14), loop-t06-spend.test.sh (the admission budget, T06-AC-5, and a probe as a running
# session and as spend exposure, T06-AC-14) and loop-t06-pickup.test.sh (an S09 pickup run, T06-AC-14): each loop costs
# seconds, and a file may take 30 s. Fixture: testdata/lib/loop-t06.sh.
#   sh scheduler/loop-t06.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
#
# THE CONTRACT these cases fix with the other four files (the spec leaves the wording open; the implementer follows it):
#  - A node start's status line is the loop's own "started <ID> (<name>) ... start N of 2" with the selected profile's name added
#    as a word of that line (the unit's profile file, written by run-session.sh from SCHED_PROFILE, names it too): the loop
#    runs `capacity.py select --profiles <the setting's order> --claim <the unit's folder>` (with --priority for
#    SCHED_THROTTLE=0) and starts the unit with SCHED_PROFILE=<the output>. SCHED_PROFILES (a comma list) is the order;
#    SCHED_PROFILE alone is an order of one. With neither setting the loop never calls capacity.py for a start or the throttle.
#  - The end of a session is settled on its profile: capacity.py settle with its result's cost basis and cost (the record's
#    settled_usd and reserved_usd), and release when the start fails.
#  - A probe is one small-model start through the harness's small_start (the fake logs "small <state folder>/probe/<stamp>
#    <the prompt's first line>") with the prompt scheduler/usage-probe.md, run with SCHED_PROFILE=<the held profile> in
#    state/<name>/probe/<stamp>/ with its raw stream in session.jsonl there (usage.py reads the folder like a session's); it
#    is started in the loop's tick, after the throttle step, under a soft hold only, and takes the profile's capacity like a
#    start (a claim and its reservation through capacity.py, settled with its result, released when none).
#    A failed probe is one status line with the words "probe" and "fail" in it. A pickup run is selected the same way
#    (a priority selection: a soft hold does not refuse it), run with SCHED_PROFILE=<the selected profile>, and settled.
#  - The wording of today's lines ("throttle engaged, no new sessions: ...", "throttle released: ...") stays.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

# the unit's profile (run-session.sh writes it from SCHED_PROFILE before the harness starts)
prof_is() { [ "$(cat "$1/state/$2/node/$3/profile" 2>/dev/null)" = "$4" ]; }   # prof_is <root> <name> <ID> <profile>
# a status line of a start (started N01 ...) has <profile> as a word
word() { grep -E "started N0[0-9] .*(^|[^A-Za-z0-9_.-])$2([^A-Za-z0-9_.-]|\$)" "$1/status.log" 2>/dev/null; }
picked() { word "$1" "$2" | grep -q 'started N01 '; }                      # picked <state> <profile>: N01's start line names it
under() { picked "$1" "$2" && ! word "$1" "$3" | grep -q .; }              # under <state> <profile> <refused>: and no start line names <refused>
nstarts_is() { [ "$(t6starts "$1")" = "$2" ]; }                            # nstarts_is <name> <n>: the fake harness logged n node starts
quiet() { local n=$1 name=$2; shift 2; t6quiet "$name" "$n" && "$@"; }   # quiet <ticks> <loop> <cmd...>: the loop has started that many ticks, then cmd
held_none() { t6logq "$1" 'throttle engaged' && nstarts_is "$2" 0; }       # held_none <state> <name>: today's hold said, and nothing started
single_started() { picked "$(t6st "$RA" single)" solo && prof_is "$RA" single N01 solo; }
thr1p_held() { t6logq "$(t6st "$RC" thr1p)" 'throttle engaged' && nstarts_is thr1p 0; }   # today's hold said, and nothing started
capacity_seen_and_not() { t6capq "$RA" 'select --profiles' && t6capless "$RB"; }   # the wrapper saw the profile loops' calls, and none on the legacy root

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of every reading (four hours away)
RA=$(t6root a) RB=$(t6root b) RC=$(t6root c)
HOLD=$T06/never   # a gate nobody opens: the sessions stay running, so a loop has no more to do than tick
t6profile hardp
t6profile openb
t6profile solo
t6profile zfirst
t6profile asecond
t6profile hardq
t6profile softq
# The readings, each an hour old. RA: hardp rejected (a hard hold). RB: the anthropic profile rejected (no profile file: the
# built-in one). RC: hardq rejected, softq at 95% of its five-hour window (a soft hold: projected past the 90% limit).
t6reading "$RA" zu/node/S2 hardp 1.0 "$R5" rejected 3600
t6reading "$RB" zu/node/S3 - 1.0 "$R5" rejected 3600
t6reading "$RC" zu/node/S4 hardq 1.0 "$R5" rejected 3600
t6reading "$RC" zu/node/S5 softq 0.95 "$R5" allowed 3600

t6loop "$RA" named SCHED_PROFILES=hardp,openb SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
t6loop "$RA" single SCHED_PROFILE=solo SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
t6loop "$RA" order SCHED_PROFILES=zfirst,asecond SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
t6loop "$RB" legacy USAGE_PROBE=0 T06_HOLD_START="$HOLD"
t6loop "$RB" thr0 SCHED_THROTTLE=0 SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
t6loop "$RC" thr0p SCHED_THROTTLE=0 SCHED_PROFILES=hardq,softq SCHED_MAX=1 USAGE_PROBE=0 T06_HOLD_START="$HOLD"
t6loop "$RC" thr1p SCHED_PROFILES=hardq,softq USAGE_PROBE=0 T06_HOLD_START="$HOLD"
DL=$(($(date +%s) + 40))

echo "== T06-AC-7: with SCHED_PROFILES or SCHED_PROFILE set, each start's profile comes from capacity.py"
t6ok "T06-AC-7: SCHED_PROFILES=hardp,openb: the loop asks capacity.py to select from that order (named)" dl t6capq "$RA" 'select --profiles hardp,openb'
t6ok "T06-AC-7: a start's status line names the selected profile, not the rejected one (named: started N01 ... openb)" dl under "$(t6st "$RA" named)" openb hardp
t6ok "T06-AC-7: the session runs under the selected profile (named: node/N01/profile is openb)" dl prof_is "$RA" named N01 openb
t6ok "T06-AC-7: SCHED_PROFILE=solo alone also takes each start's profile from capacity.py (single: select --profiles solo)" dl t6capq "$RA" 'select --profiles solo'
t6ok "T06-AC-7: ... and starts N01 under solo (its start line and node/N01/profile)" dl single_started
t6ok "T06-AC-7: of two eligible profiles the first of the order is taken, not the first by name: zfirst,asecond starts N01 under zfirst (order)" dl under "$(t6st "$RA" order)" zfirst asecond

echo "== T06-AC-7: with neither setting the loop calls usage.py as today and never capacity.py"
t6ok "T06-AC-7: no setting, a rejected window: usage.py's hold engages as today and nothing starts (legacy: throttle engaged)" quiet 4 legacy held_none "$(t6st "$RB" legacy)" legacy
t6ok "T06-AC-7: usage.py ran for it (usage.json is in the root)" test -s "$RB/state/usage.json"
t6ok "T06-AC-7: SCHED_THROTTLE=0 without profiles keeps today's meaning: the rejected window stops no start (thr0 starts N01)" dl t6logq "$(t6st "$RB" thr0)" 'started N01 '
t6ok "T06-AC-7: neither of them ever called capacity.py (none logged on their root, while the profile loops' calls were)" quiet 4 thr0 capacity_seen_and_not

echo "== T06-AC-7: SCHED_THROTTLE=0 with profiles turns off the soft holds only"
t6ok "T06-AC-7: SCHED_THROTTLE=0 with profiles: the soft-held softq is selected, the hard-held hardq is not (thr0p's start line)" dl under "$(t6st "$RC" thr0p)" softq hardq
t6ok "T06-AC-7: the same profiles without SCHED_THROTTLE=0 start nothing: the soft hold engages the throttle (thr1p, in the world thr0p starts in)" quiet 4 thr1p thr1p_held
t6done
