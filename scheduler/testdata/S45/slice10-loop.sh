# Exercise the loop functions synchronously, with real capacity and turn ledgers.
here=$1 work=$2 scenario=$3
. "$here/testdata/lib/common.sh"
root=$NOODLEBOT_DATA rtname=repo state=$NOODLEBOT_DATA/state/repo
unit=$state/node/A01 incumbent=$state/issue/7
mkdir -p "$unit" "$incumbent" "$work/bin" || exit 2

# Include the named production functions without starting a scheduler loop.
for fn in capacity cap_sel cap_sel_in cap_release on_profile route_pool route_kind unit_kind has_cap \
	resume_paused resume_idle fresh_log quota_context_record launch nt_slot nt_start starts_of set_starts; do
	awk -v name="$fn" '
		index($0, name "() {") == 1 { found = 1 }
		found { print; if ($0 == "}" || ($0 ~ /; }$/ && index($0, name "() {") == 1)) exit }
		END { if (!found) exit 1 }
	' "$here/loop.sh" >"$work/$fn.sh" && . "$work/$fn.sh" || exit 2
done

declare -A cap_said_t cap_said rsaid pol_unit_said sseen wspec started pwait
live=() quiet_s=60 ramp=0 roles_on=1 caps=' resume ' cap_order='' route_on=1 implicit_codex=0
throttled=0 starthold=0 pol_hold=0 nt_paused=0 saw=test
say() { printf '%s\n' "$*" >>"$work/status"; }
note() { say "$@"; }
hev() { case $1 in profile) cat "$2/profile" ;; starts) echo 0 ;; esac; }
task_name() { basename "$1"; }
scope_check() { return 0; }
auth_held() { return 1; }
full() { return 1; }
role_env() { rl=(); }
# The only launched process is a fixture marker. No real session can start.
cat >"$work/bin/setsid" <<'FAKE'
#!/bin/sh
: >"$S45_EXEC"
FAKE
cat >"$work/bin/codex" <<'FAKE'
#!/bin/sh
if [ "${1:-}" = features ]; then echo 'hooks stable true'; exit 0; fi
exec "$S45_CAPACITY_CODEX" "$@"
FAKE
export S45_CAPACITY_CODEX=${PATH%%:*}/codex
chmod +x "$work/bin/setsid" "$work/bin/codex" || exit 2
export PATH="$work/bin:$PATH" S45_EXEC="$work/exec"
start_fixture() {
	mkfifo "$work/lifetime" && exec 8<>"$work/lifetime" || return 1
	cat >"$work/bash-env" <<'FAKE'
: >"$FIXTURE_READY"
read -r -t 10 unused <>"$FIXTURE_FIFO"
exit 0
FAKE
	FIXTURE_READY=$work/ready FIXTURE_FIFO=$work/lifetime BASH_ENV=$work/bash-env \
		bash "$here/run-session.sh" "$work" "$incumbent" 'triage 7' &
	original=$!
	trap 'echo end >&8; wait "$original" 2>/dev/null' EXIT
	wait_file 2 "$work/ready" || return 1
	echo "$original" >"$incumbent/session.pid"
}
alive() { [ "$1" = "$original" ] && kill -0 "$original" 2>/dev/null; }
stop_idle() {
	alive "$2" || return 1
	echo end >&8
	wait "$original"
	trap - EXIT
	: >"$work/stopped"
}
idle_by_limit() { printf '%s thread-7\n' "$(($(date +%s) - 300))"; }
echo alias >"$incumbent/profile"
echo codex >"$incumbent/harness"
echo 1 >"$incumbent/starts"

if [[ $scenario = s11-* ]]; then
	. "$here/testdata/S45/slice11-loop.sh"
	exit $?
fi

case $scenario in
paused|idle)
	if on_profile alias && ! cap_sel_in alias "$incumbent" priority &&
		[[ $cap_why == *95%* || $cap_why == *reserve* ]]; then
		pass "S45-AC-3 $scenario fixture catalog lists the recorded pool and capacity refuses it"
	else
		fail "S45-AC-3 $scenario fixture could not establish the recorded-pool hold"
		exit 2
	fi
	if [ "$scenario" = paused ]; then
		printf 'A01 1 thread-7\n' >"$incumbent/paused"
		printf '%s\n%s\n' "$work" 'triage 7' >"$incumbent/paused.run"
		resume_paused test
		test -s "$incumbent/paused" && test ! -e "$incumbent/session.pid"
	else
		start_fixture || exit 2
		resume_idle test "$incumbent"
		alive "$(cat "$incumbent/session.pid")" && test ! -e "$work/stopped" && test ! -e "$incumbent/resumed"
	fi
	if [ "$?" = 0 ] && [ "$(cat "$incumbent/starts")" = 1 ]; then
		pass "S45-AC-3 catalog-only $scenario resume honors the recorded pool quota"
	else
		fail "S45-AC-3 catalog-only $scenario resume honors the recorded pool quota"
	fi
	;;
*)
	route_on=0 cap_order=alias
	exec 9>"$state/loop.lock"
	flock -x 9 || exit 2
	start_fixture || exit 2
	echo 1 >"$unit/starts"
	echo earlier-attempt >"$work/expected"
	cp "$work/expected" "$unit/session.jsonl"
	[ "$scenario" != stderr-blocked ] || mkdir "$unit/session.stderr" || exit 2

	nt_pick() { REPLY=$incumbent; }
	start_node() { launch "$work" "$unit" 'node A01' '' node "$5" "$6"; }
	want_node() { :; }
	profile_block() { :; }
	prio_wait() { say "$@"; }
	nt_pause() { stop_idle "$2" "$nt_pid"; }
	nt_took() {
		local now other=$root/state/other/issue/8
		mkdir -p "$other" || return 2
		if [ "$scenario" = turn-refused ]; then
			# Keep the selector at the handoff boundary and advance only its clock.
			now=$(($(date +%s) + SCHED_START_GAP + 20))
			capacity --now "$now" select --profiles alias --claim "$other" || return 2
			printf '%s\n' "$cap_out" >"$work/contender"
			if [ "$cap_out" = alias ]; then cap_release "$other" alias; fi
			ntout='machine turn refused by fixture'
			return 3
		fi
		ntout=$(python3 -I "$here/turn.py" took "$1" --root "$root" --repo "$rtname")
	}
	nt_start A01 node test fresh cap
	[ -z "${pid:-}" ] || wait "$pid" 2>/dev/null
	if [ "$scenario" = turn-refused ]; then
		if [ ! -s "$work/contender" ]; then
			fail "S45-AC-3 replacement fixture did not reach the contender at the machine turn"
			cat "$work/status" >&2
			exit 2
		fi
		pass "S45-AC-3 replacement fixture reached the contender before PID publication"
		if grep -q 'session cap 1 reached' "$work/contender"; then
			pass "S45-AC-3 live priority replacement reserves its slot past SCHED_START_GAP before PID publication"
		else
			fail "S45-AC-3 live priority replacement reserves its slot past SCHED_START_GAP before PID publication"
		fi
	fi
	if cmp -s "$work/expected" "$unit/session.jsonl" && [ "$(cat "$unit/starts")" = 1 ] &&
		[ ! -e "$unit/session.pid" ] && [ ! -e "$work/exec" ]; then
		pass "S45-AC-3 $scenario preserves evidence and does not count a start"
	else
		fail "S45-AC-3 $scenario preserves evidence and does not count a start"
	fi
	if ! grep -qs '"unit": *"A01"' "$root/state/starts.json" &&
		python3 -I -c 'import json,sys
from pathlib import Path
p = Path(sys.argv[1])
claims = json.loads(p.read_text())["profiles"].get("alias", {}).get("claims", {}) if p.exists() else {}
sys.exit(sys.argv[2] in claims)
' "$root/state/capacities.json" "$unit"; then
		pass "S45-AC-3 $scenario releases the replacement claim and machine turn on abort"
	else
		fail "S45-AC-3 $scenario releases the replacement claim and machine turn on abort"
	fi
	;;
esac
echo "== S45 launch boundary complete"
[ "$fails" = 0 ]
