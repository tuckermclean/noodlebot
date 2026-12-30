#!/bin/bash
# S23 model policy (slice 3c): S23-AC-8 and the hardening of the policy check (N2). Two real loops run side by side in step
# (the fake gh and claude of testdata/lib/loop-s23.sh), each with node A01 waiting:
#   ref   the policy file is valid (orchestrator: opus, high). A second fake claude, put first on this run's PATH, refuses
#         the configured tier: when its arguments name `--model opus` it prints a stream-json refusal (an init line, then a
#         result line with subtype error_during_execution, is_error true and "model ... is not available") and exits 1.
#         Any other model it would be given in the tier's place it accepts (it ends at once with a normal result), so that
#         a fallback would show in the record. S23-AC-8 (change 7): the session ends with the refusal in its record; the loop
#         starts no session with another model in its place (every call names --model opus and the same --effort); the
#         refusal is a failed start like any other, so it uses one of the unit's starts (S07's budget: two) and the next start
#         asks for the same tier; once the starts are used the unit is held FAILED, and no call happens for three more
#         ticks (counted by the loop's heartbeat, no wall-clock wait). The loop's child environment sets no variable that
#         enables extra or paid usage (a guard: the names the calls' environments have). Part of this may hold already (the
#         start budget is S07's); the refusal case is the contract.
#   fifo  a FIFO is at the policy file's path (tested with -e, so the loop reads it: models.py would block on it). N2: the
#         check must not block the tick. The loop's heartbeat goes on (three ticks within 16 s of the first), no session
#         starts (no call of the fake claude), and the status log has one line naming the policy file (the hold). The
#         time a check may take is therefore a few seconds (under 4 s a tick).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"

# the refusing claude: it records the call as the S23 fake does (a folder per call, arg.<i>, argc, env, pwd, pid)
mkdir -p "$S23/refbin" || exit 1
cat >"$S23/refbin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 refuse=0 prev=
for a in "$@"; do
	i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = --model ] && [ "$a" = opus ] && refuse=1
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s23-refuse-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
if [ "$refuse" = 1 ]; then
	printf '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"There is an issue with the selected model (opus). It may not exist or you may not have access to it: model opus is not available"}\n'
	exit 1
fi
printf '{"type":"result","subtype":"success","is_error":false,"result":"done by another model"}\n'
exit 0
EOT
chmod +x "$S23/refbin/claude"

refusal_in_record() { grep -rlF 'is not available' "$(s23state "$1")/node/A01" >/dev/null 2>&1; }
a01_failed() { [ -e "$(s23state "$1")/node/A01/FAILED" ]; }
every_call_asks_for() {   # every_call_asks_for <tag> <model> <effort>: each recorded call has one --model <model> and one --effort <effort>
	local t=$1 n c
	c=$(s23calls "$t"); [ "$c" -ge 1 ] || return 1
	for ((n = 1; n <= c; n++)); do s23flag_is "$t" "$n" --model "$2" && s23flag_is "$t" "$n" --effort "$3" || return 1; done
}
no_other_model() {   # no argument of any call names a model other than opus: the words haiku/sonnet/claude- and no other --model value
	local t=$1 n c i k
	c=$(s23calls "$t")
	for ((n = 1; n <= c; n++)); do
		k=$(cat "$S23/$t/rec/$n/argc"); for ((i = 1; i <= k; i++)); do
			case $(s23arg "$t" "$n" "$i") in haiku | sonnet | claude-*) return 1 ;; esac
		done
	done
}
no_paid_vars() {   # none of the calls' environments has a variable that enables extra or paid usage
	local t=$1 n c
	c=$(s23calls "$t"); [ "$c" -ge 1 ] || return 1
	for ((n = 1; n <= c; n++)); do ! grep -qiE '^[A-Z_]*(OVERAGE|EXTRA_USAGE|PAID|PAYG)[A-Z_]*=' "$S23/$t/rec/$n/env" || return 1; done
}
# ticks_within <tag> <n> <seconds>: the loop's heartbeat changes n times within the time (after the first one is there)
ticks_within() {
	local t=$1 n=$2 end hb last
	local f; f=$(s23state "$t")/heartbeat
	wait_until 10 test -s "$f" || return 1
	last=$(cat "$f" 2>/dev/null)
	end=$(( $(date +%s) + $3 ))
	while [ "$n" -gt 0 ]; do
		hb=$(cat "$f" 2>/dev/null)
		if [ "$hb" != "$last" ]; then last=$hb; n=$((n - 1)); continue; fi
		[ "$(date +%s)" -lt "$end" ] || return 1
		sleep 0.1
	done
}

echo "== setup: two loops side by side (the refusal run goes on while the FIFO run is waited for first)"
s23new ref
s23new fifo
s23policy ref "$mfx/valid.json"
mkfifo "$S23/fifo/home/.config/noodlebot/models.json" || exit 1
s23loop ref "PATH=$S23/refbin:$S23/bin:$PATH"
lref=$s23pid
s23loop fifo
lfifo=$s23pid

echo "== S23-AC-3 (N2): a FIFO at the policy file's path does not block the tick"
s23ok fifo "N2: setup: the policy path is a FIFO" test -p "$S23/fifo/home/.config/noodlebot/models.json"
s23ok fifo "N2: the loop's heartbeat goes on: three ticks within 16 s" ticks_within fifo 3 16
s23ok fifo "N2: no session starts (no call of the fake claude)" s23ncalls fifo 0
s23ok fifo "N2: the status log has one line naming the policy file" test "$(s23nfile fifo)" = 1


echo "== S23-AC-8: a claude that refuses the configured tier ends the session with the refusal, no other model takes its place, and the unit is held FAILED when its starts are used"
s23okw ref "S23-AC-8: setup: the first start calls the claude with the orchestrator's tier (--model opus --effort high)" 20 every_call_asks_for ref opus high
s23okw ref "S23-AC-8: the refusal is in the unit's record (the session's log or events)" 20 refusal_in_record ref
s23okw ref "S23-AC-8: the refused start is a failed start that uses one of the starts: the unit starts again (a second call)" 25 s23called ref 2
s23okw ref "S23-AC-8: once the starts are used the unit A01 is held FAILED" 25 a01_failed ref
s23okw ref "S23-AC-8: the status log says the second exit wrote FAILED" 10 s23hasline ref 'wrote FAILED'
s23ok ref "S23-AC-8: the unit's starts were two calls, not more" s23ncalls ref 2
s23ok ref "S23-AC-8: every call asks for the configured tier and effort (--model opus --effort high), once each" every_call_asks_for ref opus high
s23ok ref "S23-AC-8: no call names another model in the tier's place" no_other_model ref
s23ok ref "S23-AC-8: no call's environment has a variable that enables extra or paid usage" no_paid_vars ref
s23ticks 3 ref || fail "S23-AC-8: setup: the loop went through three more ticks after FAILED"
s23ok ref "S23-AC-8: no further start for three ticks after the unit is held FAILED (still two calls)" s23ncalls ref 2
s23ok ref "S23-AC-8: the unit is still held FAILED" a01_failed ref
s23release ref
s23release fifo
s23stop "$lref"
s23stop "$lfifo"
loop_end
