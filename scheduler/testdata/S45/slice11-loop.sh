# Reuse the slice 10 loop-function harness, with real capacity and turn ledgers.
s11_check() {
	local label=$1
	shift
	if "$@"; then pass "S45-AC-3 $label"; else fail "S45-AC-3 $label"; fi
}

s11_load() {
	for fn; do
		awk -v name="$fn" '
			index($0, name "() {") == 1 { found = 1 }
			found { print; if ($0 == "}") exit }
			END { if (!found) exit 1 }
		' "$here/loop.sh" >"$work/$fn.sh" && . "$work/$fn.sh" || return 1
	done
}

s11_ledger() {
	python3 -I -B - "$root/state/capacities.json" "$@" <<'PY'
import json
import sys

path, pool, key, expectation = sys.argv[1:]
with open(path) as stream:
    profile = json.load(stream)["profiles"][pool]
claim = profile.get("claims", {}).get(key)
if expectation == "settled":
    ok = claim is None and sum(m["settled_usd"] for m in profile["months"].values()) == 0.25
elif expectation == "reserved":
    ok = claim is not None and claim["reserve"] == 1
else:
    ok = (claim is not None) == (expectation == "present")
sys.exit(0 if ok else 1)
PY
}

s11_stage_paused() {
	printf 'A01 1 thread-7\n' >"$work/paused"
	printf '%s\n%s\n' "$work" 'triage 7' >"$work/paused.run"
	cp "$work/paused" "$work/paused.run" "$incumbent/"
}

s11_no_resume() {
	test ! -e "$work/exec" && test ! -e "$incumbent/resume.starts" &&
		test ! -e "$incumbent/resume-prompt.md" && test ! -e "$incumbent/resumed" &&
		test "$(cat "$incumbent/starts")" = 1 &&
		cmp -s "$work/prior-log" "$incumbent/session.jsonl"
}

s11_paused_kept() {
	s11_no_resume && test ! -e "$incumbent/session.pid" &&
		cmp -s "$work/paused" "$incumbent/paused" &&
		cmp -s "$work/paused.run" "$incumbent/paused.run" &&
		! grep -qs '"unit": *"#7"' "$root/state/starts.json"
}

s11_idle_kept() {
	s11_no_resume && alive "$(cat "$incumbent/session.pid")" && test ! -e "$work/stopped"
}

s11_replacement() {
	route_on=0 cap_order=alias
	flock -x 9 && s11_load nt_took || return 1
	nt_pick() { REPLY=$incumbent; }
	start_node() { launch "$work" "$unit" 'node A01' '' node "$5" "$6"; }
	want_node() { :; }
	profile_block() { :; }
	prio_wait() { say "$@"; }
	nt_pause() { stop_idle "$2" "$nt_pid"; }
	start_fixture || return 1
	nt_start A01 node test fresh cap
}

s11_attempt_kept() {
	local name
	for name in session.jsonl session.stderr codex-quota-contexts; do
		cmp -s "$work/prior-$name" "$unit/$name" || return 1
	done
}

s11_abort_clean() {
	test "$(cat "$unit/starts")" = 1 && test ! -e "$unit/session.pid" &&
		test ! -e "$work/exec" && ! grep -qs '"unit": *"A01"' "$root/state/starts.json" &&
		s11_ledger alias "$unit" absent
}

s11_publisher_done() {
	! kill_own_ok "$work" "$publisher"
}

s11_race_outcome() {
	test ! -e "$work/barrier-timeout" || return 1
	case $contender in
	alias)
		test "$reclaimed" = yes && test ! -e "$unit/session.pid" &&
			test ! -e "$work/exec" && test "$(cat "$unit/starts")" = 1 &&
			s11_ledger alias "$unit" absent && s11_ledger alias "$other" present
		;;
	*"session cap 1 reached"*)
		# The publisher can win the handoff, provided the replacement kept its claim.
		test "$reclaimed" = no && s11_ledger alias "$unit" present &&
			s11_ledger alias "$other" absent &&
			{ test ! -e "$work/exec" || test "$(cat "$unit/session.pid")" = "$publisher"; }
		;;
	*) return 1 ;;
	esac
}

case $scenario in
s11-reclaimed|s11-pid-failure)
	export S45_WORK=$work S45_SCENARIO=$scenario S45_COMMON=$here/testdata/lib/common.sh
	cat >"$work/bin/mv" <<'FAKE'
#!/bin/bash
case ${@: -1} in
*/session.pid)
	# Record the child from the staged PID file, before the atomic rename.
	if grep -qs '"unit": *"A01"' "$S45_WORK/data/state/starts.json"; then
		: >"$S45_WORK/granted"
	fi
	cp -- "${@: -2:1}" "$S45_WORK/publication.tmp" &&
		/bin/mv "$S45_WORK/publication.tmp" "$S45_WORK/publication" || exit 2
	[ "$S45_SCENARIO" != s11-pid-failure ] || exit 1
	. "$S45_COMMON"
	if ! wait_file 8 "$S45_WORK/continue"; then
		: >"$S45_WORK/barrier-timeout"
		exit 2
	fi
	;;
esac
exec /bin/mv "$@"
FAKE
	chmod +x "$work/bin/mv" || exit 2
	echo 1 >"$unit/starts"
	for name in session.jsonl session.stderr codex-quota-contexts; do
		echo "prior $name" >"$work/prior-$name"
		cp "$work/prior-$name" "$unit/$name"
	done
	if [ "$scenario" = s11-pid-failure ]; then
		s11_replacement 9>"$state/loop.lock"
		s11_check "PID publication failure reached the rename after the machine turn" 			test -s "$work/publication"
		s11_check "PID publication failure returns the claim and turn without starting" s11_abort_clean
		s11_check "PID publication failure preserves prior log, stderr and quota context" s11_attempt_kept
	else
		. "$here/testdata/lib/kill-own.sh"
		# A separate shell owns the loop lock and claim. Its argv names a path
		# inside the fixture for kill_own_ok, and it installs its own fake PATH.
		PATH="${PATH#*:}" bash "$0" "$here" "$work/." s11-launcher &
		launcher=$!
		trap ': >"$work/continue"; wait "$launcher" 2>/dev/null' EXIT
		if wait_file 5 "$work/publication" && test ! -e "$unit/session.pid" &&
			test ! -e "$work/exec" && s11_ledger alias "$unit" present &&
			kill_own_ok "$work" "$launcher"; then
			pass "S45-AC-3 priority launcher reached PID publication with a reserved slot"
			publisher=$(cat "$work/publication")
			kill -KILL "$launcher"
			wait "$launcher" 2>/dev/null
			other=$root/state/other/issue/8
			mkdir -p "$other"
			# If publication holds the ledger lock, let it finish before selecting.
			flock -n "$root/state/capacities.lock" true || : >"$work/continue"
			capacity --now "$(($(date +%s) + SCHED_START_GAP + 20))" 				select --profiles alias --claim "$other" --priority
			contender=$cap_out
			reclaimed=no
			if [ "$contender" = alias ] && s11_ledger alias "$unit" absent; then reclaimed=yes; fi
			: >"$work/continue"
			wait_until 5 s11_publisher_done ||
				fail "S45-AC-3 priority publisher finished after the barrier was released"
			printf '  contender=%s reclaimed=%s pid=%s harness=%s starts=%s\n' "$contender" "$reclaimed" \
				"$(cat "$unit/session.pid" 2>/dev/null || echo absent)" \
				"$(if [ -e "$work/exec" ]; then echo started; else echo absent; fi)" "$(cat "$unit/starts")"
			s11_check "priority publisher cannot publish a PID or run after its claim is reclaimed" s11_race_outcome
		else
			fail "S45-AC-3 priority launcher fixture reached the PID barrier with a claim"
			test ! -f "$work/status" || cat "$work/status" >&2
		fi
	fi
	;;
s11-launcher)
	s11_replacement 9>"$state/loop.lock"
	exit $?
	;;
s11-paused-stderr|s11-idle-stderr)
	mkdir "$incumbent/session.stderr" || exit 2
	echo 'prior events' >"$work/prior-log"
	cp "$work/prior-log" "$incumbent/session.jsonl"
	if [ "$scenario" = s11-paused-stderr ]; then
		s11_stage_paused
		s11_load nt_took || exit 2
		ramp=1
		resume_paused test
		wait
		s11_check "catalog-only paused resume with blocked stderr preserves the pause and takes no turn" s11_paused_kept
	else
		start_fixture || exit 2
		resume_idle test "$incumbent"
		if [ -e "$work/stopped" ]; then wait; fi
		s11_check "catalog-only limit-idle resume with blocked stderr preserves the incumbent PID and state" s11_idle_kept
	fi
	;;
s11-settlement)
	s11_load ended_body cap_end || exit 2
	oom_note() { :; }
	triage_ended() { :; }  # The forge-facing triage completion is outside this check.
	hev() {
		case $1 in
		profile) cat "$2/profile" ;;
		starts) if [ -e "$work/exec" ]; then echo 2; else echo 1; fi ;;
		cost) echo 'reported 0.25 0 0' ;;
		esac
	}
	cat >"$work/bin/setsid" <<'FAKE'
#!/bin/sh
. "$S45_COMMON"
: >"$S45_EXEC"
wait_file 6 "$S45_WORK/routing-disabled" || exit 2
echo 0 >"$3/session.rc"
FAKE
	export S45_WORK=$work S45_COMMON=$here/testdata/lib/common.sh
	echo meter >"$incumbent/profile"
	echo claude >"$incumbent/harness"
	s11_stage_paused
	resume_paused test
	if wait_file 3 "$work/exec" && test -s "$incumbent/session.pid" &&
		test ! -e "$incumbent/route.json" && s11_ledger meter "$incumbent" reserved; then
		pass "S45-AC-3 catalog-only resume starts with a metered reservation and no route record"
		route_on=0
		: >"$work/routing-disabled"
		wait "$(cat "$incumbent/session.pid")" &&
			ended_body "$incumbent" test
		s11_check "catalog-only resume settles reported spend after catalog routing is disabled" \
			s11_ledger meter "$incumbent" settled
	else
		: >"$work/routing-disabled"
		wait
		fail "S45-AC-3 catalog-only settlement fixture started with a metered reservation"
	fi
	;;
esac
echo "== S45 slice 11 $scenario complete"
[ "$fails" = 0 ]
