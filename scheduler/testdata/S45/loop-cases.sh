# S45-AC-3: a real scheduler loop, a real guarded request, and top-level
# admission use the same high observation while the first Codex role stays live.
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
mv "$S23" "$tmp/S45-loop" && S23=$tmp/S45-loop || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"

s45check() {
	local label=$1; shift
	if "$@"; then pass "S45-AC-3 $label"; else fail "S45-AC-3 $label"; fi
}
s45put() {
	printf '%s\n' "$2" >"$1.tmp" && mv -f "$1.tmp" "$1"
}

s36new quota $'tester\n'
s23profile quota poolcodex HARNESS=codex
world=$S23/quota
sch=$world/nb/scheduler
state=$(s23state quota)
clock=$world/clock
percent=$world/percent
methods=$world/methods
execs=$world/execs
release=$world/release-codex
start=$(date +%s)
s45put "$clock" "$start"
s45put "$percent" 5

# Freeze only capacity's clock in the disposable copy. Both the top-level
# router and role_serve run this copy through their unchanged entry points.
mv "$sch/capacity.py" "$sch/capacity-real.py"
cat >"$sch/capacity.py" <<'PY'
import os
from pathlib import Path
import runpy
import sys

script = Path(__file__).with_name("capacity-real.py")
sys.argv[0] = str(script)
sys.argv[1:1] = ["--now", Path(os.environ["S45_CLOCK"]).read_text().strip()]
runpy.run_path(str(script), run_name="__main__")
PY

cat >"$S23/bin/codex.tmp" <<'SH'
#!/bin/sh
case ${1:-} in
features) echo 'hooks stable true'; exit 0 ;;
exec)
	case " $* " in
	*'hooks.PreToolUse'*'--role tester'*) echo guarded-tester >>"$S45_EXECS" ;;
	*) echo other-start >>"$S45_EXECS" ;;
	esac
	# Keep the fake turn alive until the test finishes checking the hold.
	for n in $(seq 200); do
		[ ! -e "$S45_RELEASE" ] || break
		sleep 0.1
	done
	;;
esac
exec "$S45_FAKE_CODEX" "$@"
SH
chmod +x "$S23/bin/codex.tmp" && mv -f "$S23/bin/codex.tmp" "$S23/bin/codex"
top=$state/node/A02
# S60: one role at a time per worktree, so the second role request is another
# live parent's: A03 runs beside A01 on the original policy.
s23graph quota A01 A03
s33todo quota "tester 1 noodlebot:tester"
s23loop quota SCHED_PROFILES=poolalpha,poolcodex SCHED_THROTTLE=1 USAGE_PROBE=0 \
	"CODEX_HOME=$world/codexhome" "FAKE_CODEX_LOG=$world/codexlog" "FAKE_CODEX_OUTPUT=$src/testdata/harness/codex/normal.jsonl" \
	"S45_EXECS=$execs" "S45_RELEASE=$release" "S45_REQUESTS=$methods" "S45_CLOCK=$clock" "S45_PERCENT_FILE=$percent" \
	"S45_FAKE_CODEX=$src/testdata/harness/codex/codex"
loop_pid=$s23pid
s45check "fresh headroom admits the actual guarded tester on Codex" wait_line 8 '^guarded-tester$' "$execs"
both_parents() { [ -s "$state/node/A01/session.pid" ] && [ -s "$state/node/A03/session.pid" ]; }
s45check "two parents are live before the reserve is published" wait_until 8 both_parents
# Either parent may have taken the request: map both paths to the actual one.
parent=$state/node/A01 other=$state/node/A03
[ -e "$parent/roles/1/request.json" ] || { parent=$state/node/A03 other=$state/node/A01; }
first=$parent/roles/1
next=$other/roles/1
role_pid=$(cat "$first/session.pid" 2>/dev/null || :)
s45check "first guarded request is on Codex" test "$(s32jv "$first/route.json" pool)" = poolcodex

# Publish the actual reserve and advance past the reuse period before making
# another role request. A second node becomes ready on a Codex-only rung.
s45put "$percent" 90
s45put "$clock" "$((start + 61))"
printf 'S33-PROMPT-MARKER tester 2\n' >"$world/prompt.second"
env NOODLEBOT_STATE="$other" $(s33roles quota) start --role tester --rung 1 --agent noodlebot:tester --prompt-file "$world/prompt.second" >/dev/null
s45check "the second request belongs to the other live parent" test -e "$next/request.json" -a "${first%/roles/*}" != "${next%/roles/*}"
conf=$world/home/.config/noodlebot/models.json
python3 -I -c '
import json, sys
with open(sys.argv[1]) as f:
    policy = json.load(f)
policy["orchestrator"]["ladder"][0]["tiers"] = [2, 2]
print(json.dumps(policy))' "$conf" >"$conf.s45" && mv -f "$conf.s45" "$conf"
s23graph quota A01 A03 A02

role_decided() {
	[ -s "$next/route.json" ] || grep -q '^waiting:' "$next/status" 2>/dev/null
}
top_decided() {
	[ -s "$top/route.json" ] || grep -Eq 'A02.*not started' "$(s23log quota)" 2>/dev/null
}
s45check "loop attempts the second role request" wait_until 6 role_decided
s45check "loop attempts the newly ready top-level node" wait_until 6 top_decided

no_claims() {
	python3 -I -c '
import json, sys
profiles = json.load(open(sys.argv[1]))["profiles"]
claims = profiles.get("poolcodex", {}).get("claims", {})
sys.exit(any(key in claims for key in sys.argv[2:]))' "$world/data/state/capacities.json" "$@" 2>/dev/null
}
no_role_start() {
	grep -qiE '^waiting: .*poolcodex.*(quota|reserve|90%|5-hour)' "$next/status" &&
		[ ! -e "$next/route.json" ] && [ ! -e "$next/session.pid" ] && no_claims "$next" "$parent" "$other"
}
no_top_start() {
	grep -Ei 'A02.*not started' "$(s23log quota)" | grep -qiE 'poolcodex.*(quota|reserve|90%|5-hour)' &&
		[ ! -e "$top/route.json" ] && [ ! -e "$top/session.pid" ] && no_claims "$top"
}
same_role_alive() {
	[[ $role_pid =~ ^[1-9][0-9]+$ ]] && [ "$(cat "$first/session.pid" 2>/dev/null)" = "$role_pid" ] &&
		kill -0 "$role_pid" 2>/dev/null && [ "$(cat "$first/status" 2>/dev/null)" = running ] &&
		[ "$(cat "$execs" 2>/dev/null)" = guarded-tester ]
}

s45check "actual reserve holds the next guarded role before it claims capacity" no_role_start
s45check "the same cached reserve holds the newly ready top-level node before it claims capacity" no_top_start
s45check "the two launch paths share the low and high reads" test "$(grep -cx account/rateLimits/read "$methods" 2>/dev/null)" = 2
s45check "the hold leaves the original guarded Codex session running and starts no other Codex exec" same_role_alive
: >"$release"
: >"$world/rec/release"
s23stop "$loop_pid"
