# Reuse slice 3's real implicit Codex loop and offline fakes.
mv "$S23/bin/gh" "$S23/bin/gh-s45"
cat >"$S23/bin/gh" <<'FAKE'
#!/bin/sh
if [ "${S45_PRIORITY:-}" = 1 ]; then
	case " $* " in
	*'/issues?labels=noodlebot-priority-no-throttle'*) echo '[{"number":8}]'; exit 0 ;;
	*'/issues/8/events'*) echo '[{"event":"labeled","label":{"name":"noodlebot-priority-no-throttle"},"actor":{"login":"o"},"created_at":"2026-11-30T09:00:00Z"}]'; exit 0 ;;
	esac
fi
exec "$(dirname "$0")/gh-s45" "$@"
FAKE
mv "$S23/bin/codex" "$S23/bin/codex-s45"
cat >"$S23/bin/codex" <<'FAKE'
#!/bin/sh
if [ "${1:-}" = exec ] && [ -n "${S45_KEEP_RUNNING:-}" ]; then
	"$(dirname "$0")/codex-s45" "$@" || exit
	while [ ! -e "$S45_KEEP_RUNNING" ]; do sleep 0.1; done
else
	exec "$(dirname "$0")/codex-s45" "$@"
fi
FAKE
chmod +x "$S23/bin/gh" "$S23/bin/codex"

s45_hold_pool() {
	env -i HOME="$world/home" PATH="$S23/bin:$PATH" NOODLEBOT_DATA="$world/data" \
		python3 -I -B "$src/capacity.py" hold --profile "$1" --kind cooldown --until "$(($(date +%s) + 600))"
}
s45_running_codex() {
	[ -s "$top/session.pid" ] && grep -q 'thread.started' "$top/session.jsonl" 2>/dev/null
}
s45_priority_decided() {
	[ -s "$top/paused.last" ] || [ -s "$node/starts" ] ||
		s23hasline "$tag" 'A01: (priority start waits|not started)'
}
s45_no_preempt() {
	local original
	wait_until 10 s45_running_codex && [ "$(s32jv "$top/route.json" pool)" = codex ] || return 1
	original=$(cat "$top/session.pid")
	s45_hold_pool codex >"$world/hold-codex" 2>&1 || return 1
	rm "$node/FAILED"
	wait_until 10 s45_priority_decided &&
		[ ! -e "$top/paused.last" ] && [ ! -s "$node/starts" ] &&
		[ "$(cat "$top/session.pid" 2>/dev/null)" = "$original" ] && kill -0 "$original" 2>/dev/null
}
s45_preemption_case() {
	local tag=$1 limit=$2 world=$S23/$1 top node
	top=$(s23state "$tag")/issue/7
	node=$(s23state "$tag")/node/A01
	s45_routed_world "$tag"
	mkdir -p "$node" "$world/nb/plugin/hooks"
	cp "$src/../plugin/hooks/codex.py" "$world/nb/plugin/hooks/"
	echo 8 >"$node/issue"
	: >"$node/FAILED"
	echo 5 >"$world/used"
	if s45_hold_pool poolalpha >"$world/hold-alpha" 2>&1; then
		slice3_launch "$tag" SCHED_RAMP=1 SCHED_START_GAP=0 \
			"$limit=1" S45_PRIORITY=1 "S45_KEEP_RUNNING=$world/end"
		s23ok "$tag" "S45-AC-3 all pools held leaves the original PID running at $limit" s45_no_preempt
		: >"$world/end"
		s23stop "$s23pid"
	else
		fail "S45-AC-3 could not set up the held alternate pool at $limit"
	fi
}
s45_preemption_case local-cap SCHED_MAX
s45_preemption_case machine-cap SCHED_MACHINE_MAX

s45_resume_arg() {
	local tag=$1 call=$2 sid=$3 arg
	[ "$(s23env "$tag" "$call" SCHED_PROFILE)" = poolalpha ] || return 1
	arg=$(grep -lx -- '--resume' "$S23/$tag/rec/$call"/arg.* 2>/dev/null) || return 1
	[ "$(s23arg "$tag" "$call" "$(("${arg##*.}" + 1))")" = "$sid" ]
}
s45_pool_claim() {
	python3 -I -B -c '
import json, sys
with open(sys.argv[1]) as stream:
    claims = json.load(stream)["profiles"]["poolalpha"]["claims"]
sys.exit(sys.argv[2] not in claims)
' "$world/data/state/capacities.json" "$top"
}

s45_routed_world pause-resume
world=$S23/pause-resume
top=$(s23state pause-resume)/issue/7
mkdir -p "$top"
echo poolalpha >"$top/profile"
echo claude-code >"$top/harness"
echo 1 >"$top/starts"
printf '{"type":"system","subtype":"init","session_id":"previous-sid"}\n' >"$top/session.jsonl"
printf 'A01 %s previous-sid\n' "$(date +%s)" >"$top/paused"
printf '%s\n%s\n' "$world/work" '/noodlebot:triage 7' >"$top/paused.run"
slice3_launch pause-resume "S45_SHOW_ISSUE=$world/hidden"
s45_pause_decided() {
	s23called pause-resume 1 || s23hasline pause-resume 'nothing ready'
}
s45_paused_resumed() {
	wait_until 7 s45_pause_decided && s45_resume_arg pause-resume 1 previous-sid &&
		[ "$(cat "$top/starts")" = 1 ] && [ ! -e "$top/paused" ] && s45_pool_claim
}
s23ok pause-resume "S45-AC-3 paused routed fallback resumes and claims its original pool" s45_paused_resumed
s23release pause-resume
s23stop "$s23pid"

s45_routed_world idle-resume
world=$S23/idle-resume
top=$(s23state idle-resume)/issue/7
mv "$S23/bin/claude" "$S23/bin/claude-s45"
cat >"$S23/bin/claude" <<'FAKE'
#!/bin/sh
if [ -n "${S45_IDLE_GATE:-}" ] && [ ! -e "$S45_IDLE_GATE" ]; then
	"$(dirname "$0")/claude-s45" "$@" | {
		IFS= read -r start || exit 1
		printf '%s\n' "$start"
		while [ ! -s "$S45_IDLE_GATE" ]; do sleep 0.1; done
		cat "$S45_IDLE_GATE"
		cat
	}
else
	exec "$(dirname "$0")/claude-s45" "$@"
fi
FAKE
chmod +x "$S23/bin/claude"
slice3_launch idle-resume "S45_IDLE_GATE=$world/reject"
s45_idle_decided() {
	s23called idle-resume 2 || s23hasline idle-resume 'not resumed.*restarts fresh'
}
s45_idle_resumed() {
	local reset
	wait_until 7 s23called idle-resume 1 &&
		[ "$(s32jv "$top/route.json" pool)" = poolalpha ] || return 1
	reset=$(($(date +%s) - 300))
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s}}\n' \
		"$reset" >"$world/reject.tmp" && mv "$world/reject.tmp" "$world/reject"
	wait_until 9 s45_idle_decided && s45_resume_arg idle-resume 2 sid-s33-1 &&
		[ "$(cat "$top/starts")" = 1 ] && s45_pool_claim
}
s23ok idle-resume "S45-AC-3 limit-idle routed fallback resumes and claims its original pool" s45_idle_resumed
if [ ! -e "$world/reject" ]; then echo unused >"$world/reject"; fi
s23release idle-resume
s23stop "$s23pid"

s23new marker-generation
world=$S23/marker-generation
top=$(s23state marker-generation)/issue/7
mkdir -p "$top"
printf 'codex\n' >"$top/profile"
printf 'codex\n' >"$top/harness"
printf '{"type":"thread.started","thread_id":"previous-thread"}\n' >"$top/session.jsonl"
echo 5 >"$world/used"
slice3_launch marker-generation "S45_SHOW_ISSUE=$world/show" "S45_KEEP_RUNNING=$world/end"
s23ok marker-generation "S45-AC-2/S45-AC-3 fresh production marker cannot attribute an old log snapshot to the new login" \
	env -i HOME="$world/home" PATH="$S23/bin:$PATH" "${slice3_env[@]}" python3 -I -B \
	"$src/testdata/S45/slice7-attribution.py" "$src" "$(s23state marker-generation)" "$world/show"
: >"$world/end"
s23stop "$s23pid"

s45_replacement_live() {
	local pid
	pid=$(cat "$1/session.pid" 2>/dev/null) && [[ $pid =~ ^[0-9]+$ ]] && [ "$pid" -gt 1 ] &&
		kill -0 "$pid" 2>/dev/null &&
		grep -aqF 'run-session.sh' "/proc/$pid/cmdline" 2>/dev/null &&
		grep -q 'thread.started' "$1/session.jsonl" 2>/dev/null
}
s45_replacement_decided() {
	s45_replacement_live "$node" ||
		s23hasline "$tag" 'A01: priority start: it did not start'
}
s45_replacement_started() {
	s45_replacement_live "$node" &&
		[ "$(s32jv "$node/route.json" pool)" = codex ] && [ -s "$top/paused.last" ]
}
s45_replacement_case() {
	local tag=$1 pool_cap=$2 world=$S23/$1 top node original='' decided=0
	top=$(s23state "$tag")/issue/7
	node=$(s23state "$tag")/node/A01
	s45_routed_world "$tag"
	s23profile "$tag" codex HARNESS=codex "MAX_SESSIONS=$pool_cap"
	# Route the orchestrator to the same Codex model as the running triage.
	python3 -I -B - "$world/home/.config/noodlebot/models.json" <<'PY' || exit 1
import json
from pathlib import Path
import sys

policy = Path(sys.argv[1])
data = json.loads(policy.read_text())
data["orchestrator"]["ladder"][0]["tiers"] = [2, 2]
policy.write_text(json.dumps(data))
PY
	mkdir -p "$node" "$world/nb/plugin/hooks"
	cp "$src/../plugin/hooks/codex.py" "$world/nb/plugin/hooks/"
	echo 8 >"$node/issue"
	: >"$node/FAILED"
	echo 5 >"$world/used"
	if [ "$tag" = log-failure ]; then
		# A directory blocks fresh-log redirection even when the runner owns the scratch files.
		mkdir "$node/session.jsonl.tmp" || exit 1
	fi
	if ! s45_hold_pool poolalpha >"$world/hold-alpha" 2>&1; then
		fail "S45-AC-3 $tag fixture could not hold the alternate pool"
		return
	fi
	slice3_launch "$tag" SCHED_MAX=1 SCHED_RAMP=1 SCHED_START_GAP=30 \
		S45_PRIORITY=1 "S45_KEEP_RUNNING=$world/end"
	if wait_until 15 s45_replacement_live "$top" &&
		[ "$(s32jv "$top/route.json" pool)" = codex ]; then
		original=$(cat "$top/session.pid")
		pass "S45-AC-3 $tag control has a live Codex preemption candidate at SCHED_MAX=1"
		rm "$node/FAILED"
		if wait_until 15 s45_replacement_decided; then
			decided=1
		else
			fail "S45-AC-3 $tag fixture wait for the priority decision"
		fi
	else
		fail "S45-AC-3 $tag fixture wait for a live Codex preemption candidate"
	fi
	if [ "$decided" = 1 ]; then
		if [ "$tag" = log-failure ]; then
			s23ok "$tag" "S45-AC-3 log failure control reached fresh-log preparation without starting A01" \
				s45_log_failure_seen
			s23ok "$tag" "S45-AC-3 failed log preparation leaves the preemption candidate running" \
				s45_log_candidate_kept
			s23ok "$tag" "S45-AC-3 failed log preparation leaves no A01 machine turn" \
				s45_log_turn_returned
		else
			s23ok "$tag" "S45-AC-3 priority replacement starts live in Codex at SCHED_MAX=1 and MAX_SESSIONS=$pool_cap" \
				s45_replacement_started
		fi
	fi
	: >"$world/end"
	s23release "$tag"
	s23stop "$s23pid"
}
s45_log_failure_seen() {
	s23hasline "$tag" 'could not prepare session log for A01' &&
		[ -d "$node/session.jsonl.tmp" ] && [ ! -s "$node/starts" ] && [ ! -e "$node/session.pid" ]
}
s45_log_candidate_kept() {
	s45_log_failure_seen && [ ! -e "$top/paused.last" ] &&
		[ "$(cat "$top/session.pid" 2>/dev/null)" = "$original" ] && s45_replacement_live "$top"
}
s45_log_turn_returned() {
	s45_log_failure_seen && ! grep -qs '"unit": *"A01"' "$world/data/state/starts.json"
}

s45_replacement_case replacement-control 2
s45_replacement_case replacement-full-pool 1
s45_replacement_case log-failure 2
echo "== S45 slice 9 loop checks complete"
