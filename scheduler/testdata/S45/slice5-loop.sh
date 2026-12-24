# Reuse slice 3's routed profiles and offline forge and Codex executables.
s45_routed_world() {
	local tag=$1 config=$S23/$1/home/.config/noodlebot
	s23new "$tag"
	cp "$S23/routed/home/.config/noodlebot/"{catalog,models}.json "$config/"
	s23profile "$tag" poolalpha AUTH=oauth HARNESS=claude-code
}

s45_routed_world machine-queue
world=$S23/machine-queue
echo 87 >"$world/used"
slice3_launch machine-queue SCHED_RAMP=1 SCHED_TICK=30 SCHED_START_GAP=0 \
	SCHED_SCOPE_ISSUES=7 USAGE_5H_LIMIT=0.85 S45_RESET_IN=120
top=$(s23state machine-queue)/issue/7
s45_queue_decided() {
	slice3_top_decided ||
		{ [ -s "$top/waiting" ] &&
			grep -q 'nothing ready; throttle holding new sessions' "$(s23log machine-queue)" 2>/dev/null; }
}
if wait_until 7 s45_queue_decided && slice3_top_decided &&
	[ "$(s32jv "$top/route.json" pool)" = poolalpha ] &&
	grep -q '#7' "$world/data/state/starts.json" &&
	[ ! -s "$world/execs" ]; then
	pass "S45-AC-3 ordinary machine-queued triage uses routed fallback during the Codex reserve hold"
else
	fail "S45-AC-3 ordinary machine-queued triage uses routed fallback during the Codex reserve hold"
fi

# Publish another login's eligible reading into the shared capacity ledger.
# Keep the target loop alive, so its own context and policy are observable.
mkdir "$world/other-login"
echo 81 >"$world/other-used"
other=$(env -i HOME="$world/home" PATH="$S23/bin:$PATH" NOODLEBOT_DATA="$world/data" \
	"${slice3_env[@]}" CODEX_HOME="$world/other-login" S45_EXPECT_CODEX_HOME="$world/other-login" \
	S45_PERCENT_FILE="$world/other-used" USAGE_5H_LIMIT=0.90 \
	python3 -I -B "$world/nb/scheduler/capacity.py" select --profiles codex \
	--claim "$world/data/state/other-loop/throttle" 2>"$world/other.err")
s45_issue_row() {
	local target=$1
	shift
	env -i HOME="$world/home" PATH="$S23/bin:$PATH" "${slice3_env[@]}" "$@" python3 -I -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import report
print("\n".join(report.usage_lines(sys.argv[2])))
' "$world/nb/scheduler" "$world/data/state/$target" | grep -F -- '- **Profile codex:**'
}
s45_other_issue_row=$(s45_issue_row other-loop CODEX_HOME="$world/other-login" USAGE_5H_LIMIT=0.90)
s45_target_issue_row=$(s45_issue_row machine-queue)
if [ "$other" = codex ] &&
	[[ $s45_other_issue_row == *"5-hour 81%"*"quota current"*"; eligible;"* ]] &&
	[[ $s45_target_issue_row == *"5-hour 87%"*"quota current"*"ineligible"*"reserve 85%"* ]]; then
	pass "S45-AC-2 status issue pairs the target login with its own reserve after another login writes"
else
	fail "S45-AC-2 status issue pairs the target login with its own reserve after another login writes"
	printf '      other row %s\n      target row %s\n' "$s45_other_issue_row" "$s45_target_issue_row"
fi
s45_target_cli_row=$(env -i HOME="$world/home" PATH="$S23/bin:$PATH" NOODLEBOT_DATA="$world/data" \
	bash "$src/status.sh" o/machine-queue | grep '^profile codex:')
if [ "$other" = codex ] &&
	[[ $s45_target_cli_row == *"5-hour 87%"*"quota current"*"ineligible"*"reserve 85%"* ]]; then
	pass "S45-AC-2 local status uses the target loop's login and reserve with caller context absent"
else
	fail "S45-AC-2 local status uses the target loop's login and reserve with caller context absent"
	printf '      target row %s\n' "$s45_target_cli_row"
fi
s23release machine-queue
s23stop "$s23pid"

s45_routed_world soft-fallback
world=$S23/soft-fallback
old=$(s23state soft-fallback)/issue/1
mkdir -p "$old"
printf 'poolalpha\n' >"$old/profile"
printf 'claude-code\n' >"$old/harness"
# Seed a below-reserve alternate profile whose projection exceeds the limit.
reset=$(($(date +%s) + 7200))
printf '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":0.8,"resetsAt":%s,"status":"allowed"}}}}\n' \
	"$reset" >"$old/session.jsonl"
slice3_launch soft-fallback
top=$(s23state soft-fallback)/issue/7
s45_soft_decided() {
	[ -s "$top/session.pid" ] ||
		grep -Eq '#7: not started.*projected' "$(s23log soft-fallback)" 2>/dev/null
}
if wait_until 7 s45_soft_decided &&
	[ ! -s "$top/session.pid" ] && [ ! -e "$top/starts" ] &&
	[ ! -s "$world/execs" ] &&
	grep -Eq '#7: not started.*projected' "$(s23log soft-fallback)"; then
	pass "S45-AC-3 ordinary routed fallback respects the alternate pool's soft projection hold"
else
	fail "S45-AC-3 ordinary routed fallback respects the alternate pool's soft projection hold"
	tail -n 8 "$(s23log soft-fallback)" 2>/dev/null
fi
s23release soft-fallback
s23stop "$s23pid"
