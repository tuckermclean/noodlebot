. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"

s23new missing-helper
rm "$S23/missing-helper/nb/scheduler/capacity.py" || exit 1
s23new hold-order
s36new routed tester
s23profile routed poolalpha AUTH=oauth HARNESS=claude-code
python3 -I -B - "$S23/routed/home/.config/noodlebot" <<'PY'
import json
from pathlib import Path
import sys

home = Path(sys.argv[1])
catalog = home / "catalog.json"
data = json.loads(catalog.read_text())
data["models"][0]["pool"] = "codex"
catalog.write_text(json.dumps(data))
policy = home / "models.json"
data = json.loads(policy.read_text())
for role in ("triage", "tester"):
    data[role]["ladder"][0]["tiers"] = [2, 4]
policy.write_text(json.dumps(data))
PY
mv "$S23/bin/gh" "$S23/bin/gh-empty"
cat >"$S23/bin/gh" <<'FAKE'
#!/bin/sh
case " $* " in
*'/issues?labels=noodlebot'*)
	if [ -n "${S45_SHOW_ISSUE:-}" ] && [ ! -e "$S45_SHOW_ISSUE" ]; then
		echo '[]'
		exit 0
	fi
	if [ -n "${S45_ISSUE_GATE:-}" ]; then
		: >"$S45_ISSUE_GATE.arrived"
		for i in $(seq 100); do
			[ ! -e "$S45_ISSUE_GATE" ] || break
			sleep 0.05
		done
		[ -e "$S45_ISSUE_GATE" ] || exit 1
	fi
	echo '[{"number":7}]'
	;;
*'/events'*) echo '[{"event":"labeled","label":{"name":"noodlebot"},"actor":{"login":"o"}}]' ;;
*) exec "$(dirname "$0")/gh-empty" "$@" ;;
esac
FAKE
cat >"$S23/bin/codex" <<'FAKE'
#!/bin/sh
case ${1:-} in
login) echo 'Logged in using ChatGPT' ;;
features) echo 'hooks stable true' ;;
app-server) exec python3 -I -B "$S45_APP" "$@" ;;
exec) echo codex-exec >>"$S45_EXECS"; cat "$FAKE_CODEX_OUTPUT" ;;
*) exit 2 ;;
esac
FAKE
chmod +x "$S23/bin/gh" "$S23/bin/codex"

slice3_launch() {
	local tag=$1 world=$S23/$1
	shift
	mkdir -p "$world/codexhome"
	if [ ! -f "$world/used" ]; then echo 95 >"$world/used"; fi
	slice3_env=(SCHED_HARNESS=codex SCHED_THROTTLE=1 USAGE_PROBE=0
		"CODEX_HOME=$world/codexhome" "S45_EXPECT_CODEX_HOME=$world/codexhome"
		"S45_APP=$src/testdata/S45/app-server.py" "S45_PERCENT_FILE=$world/used"
		"S45_REQUESTS=$world/methods" "S45_EXECS=$world/execs"
		"FAKE_CODEX_OUTPUT=$src/testdata/harness/codex/normal.jsonl" "$@")
	s23loop "$tag" "${slice3_env[@]}"
}

slice3_missing_decided() {
	[ -s "$S23/missing-helper/execs" ] ||
		{ [ -s "$(s23state missing-helper)/issues.json" ] &&
			grep -Eqi 'throttle engaged|#7: not started' "$(s23log missing-helper)" 2>/dev/null; } ||
		{ ! kill -0 "$s23pid" 2>/dev/null &&
			grep -Eqi '(capacity|quota|admission).*(missing|unavailable|cannot|not found)' "$S23/missing-helper/loop.out"; }
}
slice3_launch missing-helper
if wait_until 5 slice3_missing_decided &&
	[ ! -s "$S23/missing-helper/execs" ] &&
	[ ! -e "$(s23state missing-helper)/issue/7/session.pid" ] &&
	[ ! -e "$(s23state missing-helper)/issue/7/starts" ]; then
	pass "S45-AC-3 missing capacity helper fails closed"
else
	fail "S45-AC-3 missing capacity helper fails closed"
	if [ -s "$S23/missing-helper/execs" ]; then echo "      fake Codex executed with no capacity helper"; fi
fi
s23stop "$s23pid"

gate=$S23/hold-order/issue-gate
slice3_launch hold-order "S45_ISSUE_GATE=$gate"
if wait_until 6 test -e "$gate.arrived" &&
	grep -Eqi 'throttle engaged.*reserve' "$(s23log hold-order)" &&
	[ ! -s "$(s23state hold-order)/issues.json" ]; then
	pass "S45-AC-3 logs the reserve hold before the blocked issue refresh"
else
	fail "S45-AC-3 logs the reserve hold before the blocked issue refresh"
	if [ -e "$gate.arrived" ]; then echo "      issue refresh reached its barrier"; fi
fi
: >"$gate"
s23stop "$s23pid"

slice3_top_decided() {
	{ [ -s "$top/route.json" ] && [ -s "$top/session.pid" ]; } || grep -Eqi 'throttle engaged|#7: not started' "$(s23log routed)" 2>/dev/null
}
slice3_role_decided() {
	{ [ -s "$role/route.json" ] && [ -s "$role/session.pid" ]; } || grep -q '^waiting:' "$role/status" 2>/dev/null ||
		grep -qi 'throttle engaged' "$(s23log routed)" 2>/dev/null
}
top=$(s23state routed)/issue/7
role=$(s33rdir routed 1)
world=$S23/routed
sch=$world/nb/scheduler
mv "$sch/capacity.py" "$sch/capacity-real.py"
cat >"$sch/capacity.py" <<'PYTHON'
import os
from pathlib import Path
import runpy
import sys

script = Path(__file__).with_name("capacity-real.py")
sys.argv[0] = str(script)
sys.argv[1:1] = ["--now", Path(os.environ["S45_CLOCK"]).read_text().strip()]
runpy.run_path(str(script), run_name="__main__")
PYTHON
start=$(date +%s)
echo "$start" >"$world/clock"
echo 5 >"$world/used"
slice3_launch routed "S45_CLOCK=$world/clock" "S45_SHOW_ISSUE=$world/show-issue"
parent_ready=0
if wait_file 6 "$world/rec/1/pid" && [ "$(s32jv "$(s33unit routed)/route.json" pool)" = poolalpha ]; then
	parent_ready=1
fi
echo 95 >"$world/used"
echo "$((start + 61))" >"$world/clock.tmp" && mv "$world/clock.tmp" "$world/clock"
# Commit a high reading before making either work item eligible. The router
# can prefer the less-used subscription without having to attempt Codex.
reserve=$(env -i HOME="$world/home" NOODLEBOT_DATA="$world/data" PATH="$S23/bin:$PATH" \
	"${slice3_env[@]}" python3 -I -B "$sch/capacity.py" select --profiles codex \
	--claim "$world/data/state/routed/reserve-check" --priority 2>"$world/reserve.err")
s33todo routed "tester 1 noodlebot:tester"
: >"$world/show-issue"
if wait_until 6 slice3_top_decided &&
	[ "$(s32jv "$top/route.json" pool)" = poolalpha ] && [ -s "$top/session.pid" ] &&
	[[ $reserve == none:*reserve* ]] &&
	[ ! -s "$S23/routed/execs" ]; then
	pass "S45-AC-3 implicit Codex reserve preserves routed triage fallback"
else
	fail "S45-AC-3 implicit Codex reserve preserves routed triage fallback"
fi
if [ "$parent_ready" = 1 ] && wait_file 4 "$role/request.json" && wait_until 6 slice3_role_decided &&
	[ "$(s32jv "$role/route.json" pool)" = poolalpha ] && [ -s "$role/session.pid" ] &&
	[[ $reserve == none:*reserve* ]] &&
	[ ! -s "$S23/routed/execs" ]; then
	pass "S45-AC-3 implicit Codex reserve preserves guarded tester fallback"
else
	fail "S45-AC-3 implicit Codex reserve preserves guarded tester fallback"
fi
if [ "$parent_ready" != 1 ]; then
	tail -n 12 "$(s23log routed)" "$world/loop.out" 2>/dev/null
fi
: >"$S23/routed/rec/release"
s23stop "$s23pid"
