# The implicit and routed starts use the real loop and router with local
# repositories, a labelled issue from fake gh and no real provider commands.
mv "$S23/bin/gh" "$S23/bin/gh-empty"
cat >"$S23/bin/gh" <<'FAKE'
#!/bin/sh
case " $* " in
*'/issues?labels=noodlebot'*) echo '[{"number":7}]' ;;
*'/events'*) echo '[{"event":"labeled","label":{"name":"noodlebot"},"actor":{"login":"o"}}]' ;;
*) exec "$(dirname "$0")/gh-empty" "$@" ;;
esac
FAKE
cat >"$S23/bin/codex.tmp" <<'FAKE'
#!/bin/sh
case ${1:-} in
login) echo 'Logged in using ChatGPT' ;;
app-server) exec python3 -I -B "$S45_FAKE_APP" "$@" ;;
exec)
	echo codex-exec >>"$S45_EXECS"
	cat "$FAKE_CODEX_OUTPUT"
	;;
*) exit 2 ;;
esac
FAKE
chmod +x "$S23/bin/gh" "$S23/bin/codex.tmp" && mv -f "$S23/bin/codex.tmp" "$S23/bin/codex"

s45_issue_decided() {
	[ -s "$1" ] || {
		grep -qiE "$2" "$3" 2>/dev/null &&
			grep -q '"number"[[:space:]]*:[[:space:]]*7' "$4" 2>/dev/null
	}
}

s45_issue_held() {
	local tag=$1 reason=$2 pool=$3
	local world=$S23/$tag state
	state=$(s23state "$tag")
	[ -s "$state/issues.json" ] &&
		grep -q '"number"[[:space:]]*:[[:space:]]*7' "$state/issues.json" &&
		grep -qx 'account/rateLimits/read' "$world/methods" 2>/dev/null &&
		grep -qiE "$reason" "$(s23log "$tag")" &&
		[ ! -s "$world/execs" ] && [ ! -e "$state/issue/7/session.pid" ] &&
		[ ! -e "$state/issue/7/route.json" ] &&
		[ "$(cat "$state/issue/7/starts" 2>/dev/null || echo 0)" = 0 ] &&
		python3 -I -B -c '
import json, sys
with open(sys.argv[1]) as f:
    record = json.load(f)["profiles"][sys.argv[2]]
sys.exit(sys.argv[3] in record.get("claims", {}))
' "$world/data/state/capacities.json" "$pool" "$state/issue/7"
}

s45_review_launch() {
	local tag=$1 used=$2 weekly=$3 reason=$4 pool=$5 world log
	shift 5
	world=$S23/$tag
	log=$(s23log "$tag")
	mkdir -p "$world/codexhome"
	python3 -I -B - "$src/testdata/S45/rate-limits.json" "$used" "$weekly" >"$world/reply" <<'PY'
import json
import sys
import time

with open(sys.argv[1]) as stream:
    reply = json.load(stream)
now = int(time.time())
for snapshot in (reply["rateLimits"], reply["rateLimitsByLimitId"]["codex"]):
    snapshot["primary"].update(usedPercent=int(sys.argv[2]), resetsAt=now + 3600)
    snapshot["secondary"].update(usedPercent=int(sys.argv[3]), resetsAt=now + 259200)
print(json.dumps(reply), end="")
PY
	s23loop "$tag" SCHED_THROTTLE=1 USAGE_PROBE=0 "CODEX_HOME=$world/codexhome" \
		"S45_EXPECT_CODEX_HOME=$world/codexhome" "S45_FAKE_APP=$src/testdata/S45/app-server.py" \
		"S45_RESPONSE=$world/reply" "S45_REQUESTS=$world/methods" "S45_EXECS=$world/execs" \
		"FAKE_CODEX_OUTPUT=$src/testdata/harness/codex/normal.jsonl" "$@"
	local loop_pid=$s23pid
	if wait_until 7 s45_issue_decided "$world/execs" "$reason" "$log" "$(s23state "$tag")/issues.json" &&
		s45_issue_held "$tag" "$reason" "$pool"; then
		pass "S45-AC-3 $tag refuses the labelled issue before a claim or Codex exec"
	else
		fail "S45-AC-3 $tag refuses the labelled issue before a claim or Codex exec"
		if [ -s "$world/execs" ]; then
			echo "      fake Codex observed a model turn"
		else
			tail -n 5 "$log" "$world/loop.out" 2>/dev/null | cut -c1-220 | sed 's/^/      /'
		fi
	fi
	s23stop "$loop_pid"
}

s23new implicit
s45_review_launch implicit 95 0 '(quota|reserve).*95%|95%.*reserve' codex SCHED_HARNESS=codex

s23new weekly-default
s23profile weekly-default poolalpha AUTH=oauth
s23profile weekly-default poolcodex HARNESS=codex
s36catalog weekly-default
s36policy weekly-default
policy=$S23/weekly-default/home/.config/noodlebot/models.json
python3 -I -B - "$policy" <<'PY'
import json
from pathlib import Path
import sys

path = Path(sys.argv[1])
policy = json.loads(path.read_text())
policy["triage"] = policy["tester"]
path.write_text(json.dumps(policy))
PY
# The Anthropic pool keeps the global throttle open. The triage rung
# contains only Codex, so its ordinary router call must apply weekly pace.
s45_review_launch weekly-default 5 95 '#7: not started.*(weekly|pace)' poolcodex SCHED_PROFILES=poolalpha,poolcodex
