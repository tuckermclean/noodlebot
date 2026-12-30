#!/bin/sh
# T12-AC-4: a loop on the codex profile starts a queued unit when the quota read gives the weekly window alone.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|USAGE_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\|S45_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset GH_TOKEN GITHUB_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"

s23new weekly-only
world=$S23/weekly-only
mkdir -p "$world/codexhome"
# The forge's one labelled issue, and a codex whose app server is S45's.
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
# The weekly window is the primary one and there is no secondary.
python3 -I -B - "$src/testdata/S45/rate-limits.json" >"$world/reply" <<'PY'
import json
import sys
import time

with open(sys.argv[1]) as stream:
    reply = json.load(stream)
for snapshot in (reply["rateLimits"], reply["rateLimitsByLimitId"]["codex"]):
    snapshot["primary"], snapshot["secondary"] = snapshot["secondary"], None
    snapshot["primary"].update(usedPercent=37, resetsAt=int(time.time()) + 259200)
print(json.dumps(reply), end="")
PY

s23loop weekly-only SCHED_HARNESS=codex SCHED_THROTTLE=1 USAGE_PROBE=0 "CODEX_HOME=$world/codexhome" \
	"S45_EXPECT_CODEX_HOME=$world/codexhome" "S45_FAKE_APP=$src/testdata/S45/app-server.py" \
	"S45_RESPONSE=$world/reply" "S45_REQUESTS=$world/methods" "S45_EXECS=$world/execs" \
	"FAKE_CODEX_OUTPUT=$src/testdata/harness/codex/normal.jsonl"
loop_pid=$s23pid
log=$(s23log weekly-only)
decided() {
	[ -s "$world/execs" ] || grep -q '#7: not started' "$log" 2>/dev/null
}
if wait_until 10 decided && [ -s "$world/execs" ] && grep -qx account/rateLimits/read "$world/methods"; then
	pass "T12-AC-4 a codex-profile loop starts the queued unit on a weekly-only quota read"
else
	fail "T12-AC-4 a codex-profile loop starts the queued unit on a weekly-only quota read"
	grep -E '#7|throttle|quota' "$log" 2>/dev/null | tail -n 5 | cut -c1-220 | sed 's/^/      /'
fi
s23stop "$loop_pid"
echo "== T12 loop checks complete"
[ "$fails" -eq 0 ] || exit 1
