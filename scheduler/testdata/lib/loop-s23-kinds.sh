# Shared by scheduler/loop-s23-kinds.test.sh and scheduler/loop-s23-prkinds.test.sh (bash; source it after loop-prelude.sh,
# `exec </dev/null` and testdata/lib/loop-s20.sh): the hold of the loop on an invalid policy file for several kinds of start at
# once, on the fixture of the S20 runs (a fake forge, the fake harness, one repository and one runtime root per run, all
# under $tmp/S20). The test file sets, before it calls s23kinds_run:
#   kinds=(<tag> ...)   the runs: one loop each, with one unit that starts (or resumes) when there is no policy file
#   re[<tag>]           what the fake harness's start of that unit looks like in its log (a regex, for s20started)
#   unit[<tag>]         the unit's folder below the run's state folder;  what[<tag>]: the unit in words
#   s23k_units          a function: the repository and the state of each unit (s20new has made every run before it is called);
#                       the run kr is the resume of node K01's session idle by the usage limit: it sets kr_pid there, the pid
#                       of that live session
# s23kinds_run puts an invalid policy file in place before the loops' first tick, starts the loops (the start queue on:
# SCHED_RAMP=1, the loop's own default) and lets them go through 4 ticks (their heartbeats, no wall-clock wait). It checks that
# no unit started or resumed, none is written FAILED, and the status log of each loop has one line that names the file and
# carries its first problem; then the owner fixes the file (one rename) and it checks that every unit starts or resumes, with
# no further line that says anything of the policy. A fake harness stands in for the agent CLI (the hold is the loop's,
# whatever the harness): a start is a "start" line of its log, a resume a "resume" line.

ck() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

bad=$src/testdata/models/invalid-multiple.json good=$src/testdata/models/valid.json
policy=$HOME/.config/noodlebot/models.json
first=$(python3 -I "$src/models.py" check "$bad" 2>/dev/null | head -n 1)

# unit_dir <tag>: the unit's state folder. nopolicy_starts <tag>: the fake harness was asked for no start and no resume of the
# unit (the resume run's one start is its setup's: the idle session). kr_untouched: that idle session is still the same live
# process, not ended, not resumed.
unit_dir() { echo "$(s20state "$1")/${unit[$1]}"; }
n_setup_starts() { [ "$1" = kr ] && echo 1 || echo 0; }
nopolicy_starts() { [ "$(s20nstartlines "$1")" = "$(n_setup_starts "$1")" ] && [ "$(s20nresumes "$1" "$(unit_dir "$1")")" = 0 ]; }
not_failed() { [ ! -e "$(unit_dir "$1")/FAILED" ]; }
kr_untouched() {
	local d; d=$(unit_dir kr)
	[ "$(cat "$d/session.pid" 2>/dev/null)" = "$kr_pid" ] && kill -0 "$kr_pid" 2>/dev/null && [ ! -e "$d/session.rc" ] && [ ! -e "$d/resumed" ]
}
one_policy_line() { [ "$(grep -c 'models\.json' "$(s20log "$1")")" = 1 ]; }
# npol <tag>: the status-log lines that say anything of the policy; pol0[<tag>] is that count before the fix
npol() { grep -cE 'models\.json|model polic' "$(s20log "$1")"; }
declare -A pol0=()
no_more_policy_line() { [ "$(npol "$1")" = "${pol0[$1]}" ]; }
line_has_first() { [ -n "$first" ] && grep -F -- 'models.json' "$(s20log "$1")" | grep -qF -- "$first"; }

s23kinds_run() {
	local t n=${#kinds[@]}
	for t in "${kinds[@]}"; do s20new "$t"; done
	s23k_units
	ck "S23-AC-3: setup: the invalid file has a first problem line (models.py check)" test -n "$first"
	cp "$bad" "$policy.tmp" && mv -fT "$policy.tmp" "$policy"

	for t in "${kinds[@]}"; do s20loop "$t" SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0; done
	s20ticks 4 "${kinds[@]}" && pass "S23-AC-3: setup: the $n loops went through four ticks" || fail "S23-AC-3: setup: the $n loops went through four ticks"
	for t in "${kinds[@]}"; do
		ck "S23-AC-3: with the invalid file ${what[$t]} is not started: no start and no resume for 4 ticks" nopolicy_starts "$t"
		ck "S23-AC-3: ${what[$t]}: no FAILED marker for the held unit" not_failed "$t"
		ck "S23-AC-3: ${what[$t]}: the status log has one line naming the policy file over those ticks" one_policy_line "$t"
		ck "S23-AC-3: ${what[$t]}: that line carries the file's first problem" line_has_first "$t"
	done
	[ -z "${kr_pid:-}" ] || ck "S23-AC-3: the idle session of node K01 goes on untouched (the same live process, not ended, not resumed)" kr_untouched

	# the owner fixes the file: one rename, so the loops never read half of it
	for t in "${kinds[@]}"; do pol0[$t]=$(npol "$t"); done
	cp "$good" "$policy.tmp" && mv -fT "$policy.tmp" "$policy"
	s20ticks 2 "${kinds[@]}" && pass "S23-AC-3: setup: the $n loops went through two more ticks after the fix" || fail "S23-AC-3: setup: the $n loops went through two more ticks after the fix"
	DL=$(($(date +%s) + 45))
	for t in "${kinds[@]}"; do
		if [ "$t" = kr ]; then
			ck "S23-AC-3: once the owner fixes the file ${what[$t]} goes ahead (the fake harness is asked to resume it)" dl s20resumed kr "$(unit_dir kr)"
		else
			ck "S23-AC-3: once the owner fixes the file ${what[$t]} starts (the fake harness is asked for the start)" dl s20started "$t" "${re[$t]}"
		fi
		ck "S23-AC-3: ${what[$t]}: the fix adds no policy line to the status log (a valid file: starts go on as without the file)" no_more_policy_line "$t"
	done
}
# dl <cmd...>: wait for the condition until DL (an epoch second): all the "this must happen" checks share one time limit
DL=0
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }
