# Shared by loop-s19-error.test.sh (bash; source it after loop-prelude.sh, loop-t06.sh and loop-s19.sh:
# . "$src/testdata/lib/loop-s19-error.sh"). The fixture of S19's provider-failure end handling, start timeout and hang check, on
# loop-s19.sh (its one-node remote, its wrapped turn.py, s19profile, s19loop ...) with the fake harness wrapped once more
# (fake-harness-s19.py: T06_HOLD_START with S19_CHILD / S19_GROW keeps a session running silent, with a live child, or growing).
#   s19script FILE [KIND RETRY]       a session script: a `start` event, then, with KIND, a provider_error of that kind (RETRY: seconds
#                                     or null); with no KIND just the start
#   s19eloop ROOT NAME SCRIPT RC [VAR=value...]
#                                     s19loop with FAKE_HARNESS_SCRIPT=SCRIPT and FAKE_HARNESS_RC=RC (the session's exit code)
#   s19profs NAME                     the profiles of the fake harness's node starts of the loop NAME, in order, on one line
#   s19ncalls NAME                    how many node starts the fake harness was asked for
#   s19gap NAME N                     seconds between the Nth and the N+1st node start (decimals)
#   s19ends NAME                      status lines of NAME's loop saying a session of N01 ended
#   s19holdcalls ROOT                 the logged capacity.py hold calls on ROOT, one a line, without the root
#   s19cooling ROOT PROFILE           the capacity record has a cooldown set for PROFILE
#   s19desc PID                       a `sleep 777` process is a descendant of PID

mv "$nb06/scheduler/testdata/harness/fake.py" "$nb06/scheduler/testdata/harness/fake_t06.py"
cp "$src/testdata/lib/fake-harness-s19.py" "$nb06/scheduler/testdata/harness/fake.py"

s19script() {
	{
		printf '%s\n' '{"t":null,"type":"start","session":"sess-s19"}'
		[ -z "${2:-}" ] || printf '{"t":null,"type":"provider_error","kind":"%s","retry":%s}\n' "$2" "${3:-null}"
	} >"$1"
}
s19eloop() {
	local root=$1 n=$2 script=$3 rc=$4
	shift 4
	s19loop "$root" "$n" FAKE_HARNESS_SCRIPT="$script" FAKE_HARNESS_RC="$rc" "$@"
}
s19profs() { grep -E " start [^ ]*/state/$1/node/N01 " "$T06/$1.calls" 2>/dev/null | awk '{printf "%s%s", (NR > 1 ? " " : ""), $4}'; }
s19ncalls() { local c; c=$(grep -cE " start [^ ]*/state/$1/node/N01 " "$T06/$1.calls" 2>/dev/null); echo "${c:-0}"; }
s19gap() { grep -E " start [^ ]*/state/$1/node/N01 " "$T06/$1.calls" 2>/dev/null | awk -v n="$2" 'NR == n { a = $1 } NR == n + 1 { b = $1 } END { if (a != "" && b != "") printf "%.3f\n", b - a }'; }
s19ends() { grep -E "session N01 " "$1/status.log" 2>/dev/null; }
s19holdcalls() { grep -F -- "$1 hold " "$T06/cap.log" 2>/dev/null | sed "s|^$1 ||"; }
s19cooling() { s19rec "$1" "$2" '"cooldown_until": [0-9]'; }
s19desc() {
	local p q
	for p in $(pgrep -f 'sleep 777' 2>/dev/null); do
		q=$p
		while [ -n "$q" ] && [ "$q" -gt 1 ]; do
			[ "$q" = "$1" ] && return 0
			q=$(sed 's/^.*) [A-Z] //' "/proc/$q/stat" 2>/dev/null | cut -d' ' -f1)
		done
	done
	return 1
}
