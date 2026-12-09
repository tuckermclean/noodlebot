# Shared by loop-t06*.test.sh (bash; source it after loop-prelude.sh: . "$src/testdata/lib/loop-t06.sh").
# The end-to-end fixture of the T06 slice S3: the loop over profiles, the probe, the admission budget, and a probe's and a
# pickup run's capacity. Every loop runs a copy of the scheduler ($nb06) with
#   - the fake harness wrapped by fake-harness-t06.py (its calls are logged with the profile they run under; T06_HOLD_START
#     and T06_HOLD_SMALL keep a session or a small-model start running until a file exists),
#   - capacity.py wrapped: each call is logged to $T06/cap.log ("<NOODLEBOT_DATA> <arguments>") and then capacity_real.py runs,
#   - a fake gh that knows nothing, and the remote $remote06 whose main has the nodes N01, N02 and N03 (no dependencies).
# Everything lives under $T06 (= $tmp/T06, a folder named after the node, inside the test's own scratch folder). Names:
#   t6root NAME                       a runtime root $T06/d-NAME, made; prints it
#   t6profile NAME [KEY=VALUE...]     a profile file of the test's HOME: AUTH=api-key, a readable TOKEN_FILE, then KEY=VALUE lines
#   t6profile_nocred NAME [...]       the same with a TOKEN_FILE that does not exist yet (an unreadable credential); t6key NAME
#                                     makes that file (the credential becomes readable)
#   t6reading ROOT FOLDER PROFILE UTIL RESET STATUS AGE
#                                     a usage reading under ROOT/state/FOLDER (such as zu/node/S1; PROFILE - for none): the
#                                     five-hour window at UTIL with STATUS and reset RESET (epoch seconds), the seven-day
#                                     window at 1%; the session log is AGE seconds old, so that is the reading's observation
#   t6loop ROOT NAME [VAR=value...]   the loop of o/NAME on ROOT (1 s tick, the fake harness); its pid is in $t6pid
#   t6starts NAME [ID]                node start calls of the fake harness logged for the loop NAME (for the node ID)
#   t6smalls NAME REGEX               small-model calls logged for NAME whose state folder matches REGEX (/probe/, /pickup/)
#   t6prof NAME REGEX                 the profile the first such small-model call ran under ("-": none)
#   t6spacing NAME REGEX              the smallest gap, in seconds, between two such calls (empty when there are fewer than two)
#   t6first NAME REGEX                the time (epoch seconds, with fractions) of the first such call
#   t6gate PATH                       creates PATH, which a T06_HOLD_* knob waits for
#   t6st ROOT NAME                    the loop's state folder;  t6logq STATE REGEX / t6logn STATE REGEX: a status-log line matches /
#                                     how many do
#   t6capq ROOT FRAGMENT / t6capless ROOT   a logged capacity.py call on ROOT has FRAGMENT in it / there was none
#   t6cap ROOT ARGS...                capacity.py on ROOT as the loop would run it (not logged); its output
#   t6admits ROOT PROFILE             0 when capacity.py would admit one more session on PROFILE now (a priority selection, so
#                                     a soft hold does not refuse it; the claim is released again), else 1
#   t6num ROOT PROFILE FIELD WANT     0 when FIELD of PROFILE in the capacity record is the number WANT (to 1e-6)
#   t6obs ROOT WINDOW EPOCH           0 when usage.json's WINDOW is observed at EPOCH (to 5 s)
#   t6live ROOT FOLDER PROFILE        a stand-in live session: a run-session.sh process, its pid and profile recorded in
#                                     ROOT/state/FOLDER; its pid is in $t6live_pid (kill it to end the session)
#   t6fk NAME / t6pseed ROOT NAME / t6comment NAME TEXT / t6pscript FILE ITEM COST / t6commentpk NAME TEXT FILE
#                                     the fake forge of a pickup run (testdata/pickup), its state seeded as the loop's first
#                                     ticks would, an owner comment on issue 13 (no question is open there, so no unit takes
#                                     it), a pickup session's script (one `note` decision) and the comment with its script
#   t6loopfk ROOT NAME [VAR=value...] the loop of the fake forge NAME (the pickup step runs: SCHED_REPORT=1)
#   dl CMD... / hbwait DIR N          wait for CMD until DL (an epoch second the file sets once its loops run); the loop of
#                                     DIR has ticked N more times
#   t6ticks NAME / t6quiet NAME N     the ticks the loop of o/NAME has started (the fake gh counts its PR lists, one a tick);
#                                     wait until it has started N (8 s a tick at most): the "nothing happened" checks of all
#                                     loops wait for their ticks at the same time
#   t6fresh ROOT WINDOW SECS          0 when usage.json's WINDOW was observed within the last SECS seconds
#   t6ok NAME CMD...                  PASS when CMD succeeds, else FAIL;  t6done: the end of a file (the status logs' tails
#                                     when something failed; exit 1)
# The scripts of the fake harness (one JSON event a line): $T06/s-node.events (a session: start, a result of 0.90 reported),
# $T06/s-small.events (a small-model session: a result of 0.0123 reported), t6usage (a usage event).

T06=$tmp/T06 bin06=$tmp/T06/bin nb06=$tmp/T06/nb remote06=$tmp/T06/remote.git
export T06
T6LOGS=''
mkdir -p "$T06" "$bin06" "$nb06/scheduler/harnesses" "$nb06/scheduler/forges" "$nb06/scheduler/testdata/harness" \
	"$nb06/scheduler/testdata/forge" "$nb06/plugin" "$HOME/.config/noodlebot/profiles"
cp_scheduler "$nb06/scheduler"
cp "$src/harness.py" "$nb06/scheduler/"
cp "$src"/harnesses/*.py "$nb06/scheduler/harnesses/"
[ -f "$src/forge.py" ] && { cp "$src/forge.py" "$nb06/scheduler/"; cp "$src"/forges/*.py "$nb06/scheduler/forges/"; }
cp "$src"/testdata/forge/*.py "$nb06/scheduler/testdata/forge/"
cp "$src/testdata/harness/fake.py" "$nb06/scheduler/testdata/harness/fake_real.py"
cp "$src/testdata/lib/fake-harness-t06.py" "$nb06/scheduler/testdata/harness/fake.py"
# capacity.py: the real file as capacity_real.py, beside the wrapper that logs each call and runs it.
mv "$nb06/scheduler/capacity.py" "$nb06/scheduler/capacity_real.py"
cat >"$nb06/scheduler/capacity.py" <<'EOT'
#!/usr/bin/env python3
# The T06 fixture's capacity.py: logs each call to $T06/cap.log ("<NOODLEBOT_DATA> <arguments>"), then runs capacity_real.py in
# this interpreter (one start of python a call, not two).
import os
import runpy
import sys

try:
    with open(os.path.join(os.environ.get("T06", "/nonexistent"), "cap.log"), "a") as f:
        f.write("%s %s\n" % (os.environ.get("NOODLEBOT_DATA", "-"), " ".join(sys.argv[1:])))
except OSError:
    pass
here = os.path.dirname(os.path.realpath(__file__))
sys.argv[0] = os.path.join(here, "capacity_real.py")
runpy.run_path(sys.argv[0], run_name="__main__")
EOT
# The fake gh knows nothing; a loop asks it for the merged PRs of its repository once a tick, which counts the loop's ticks:
# one line a call in $T06/polls-NAME (the loop of o/NAME).
cat >"$bin06/gh" <<'EOT'
#!/bin/sh
case " $* " in
*" --state merged "*)
	n='' p=''
	for a in "$@"; do [ "$p" = --repo ] && n=${a#o/}; p=$a; done
	[ -z "$n" ] || echo >>"$T06/polls-$n"
	;;
*" --state open "* | *" --state closed "*) ;;
*"/issues?labels=noodlebot"*) echo '[]' ;;
*"/events"*) echo '[]' ;;
*"/labels"*) cat >/dev/null; echo '{}' ;;
esac
exit 0
EOT
printf '#!/bin/sh\necho "$*" >>"$T06/claude-called"\nexit 99\n' >"$bin06/claude"
# A stand-in for a live run-session.sh: its command line names it, and it runs until it is signalled.
cat >"$bin06/run-session.sh" <<'EOT'
#!/bin/sh
trap 'kill "$c" 2>/dev/null; exit 0' TERM INT
sleep 600 & c=$!
wait "$c"
EOT
chmod +x "$bin06/gh" "$bin06/claude" "$nb06/scheduler/capacity.py"
printf 'stand-in\n' >"$T06/key"
t6work=$T06/work
git init -q -b main "$t6work" && mkdir -p "$t6work/docs"
printf 'nodes:\n  - {id: N01, name: first, deps: []}\n  - {id: N02, name: second, deps: []}\n  - {id: N03, name: third, deps: []}\n' >"$t6work/docs/graph.yaml"
git -C "$t6work" add -A && git -C "$t6work" -c user.name=t -c user.email=t@t commit -q -m init
git clone -q --bare "$t6work" "$remote06"

# The scripts of the fake harness.
t6usage() {   # UTIL RESET STATUS: one usage event: five-hour at UTIL with STATUS and reset RESET, seven-day at 1% (3 days left)
	printf '{"t":null,"type":"usage","status":"%s","has_status":true,"info_bad":false,"reset":%s,"window":"five_hour","utilization":%s,"windows":{"five_hour":{"status":"%s","has_status":true,"utilization":%s,"reset":%s},"seven_day":{"status":"allowed","has_status":true,"utilization":0.01,"reset":%s}}}\n' \
		"$3" "$2" "$1" "$3" "$1" "$2" "$(($(date +%s) + 3 * 86400))"
}
t6result() {   # FILE COST BASIS: a start and a result of COST with the cost basis BASIS
	{
		printf '%s\n' '{"t":null,"type":"start","session":"sess-t06"}'
		printf '{"t":null,"type":"result","subtype":"success","text":"done","cost":%s,"turns":1,"limit":false,"cost_basis":"%s"}\n' "$2" "$3"
	} >"$1"
}
t6result "$T06/s-node.events" 0.90 reported
t6result "$T06/s-small.events" 0.0123 reported

t6root() {
	local d=$T06/d-$1
	mkdir -p "$d/repos" "$d/state"
	printf '%s\n' "$d"
}
# t6profile NAME [KEY=VALUE...]: a profile file of the test's HOME (what the backend's profile reader reads).
t6profile() {
	local n=$1
	shift
	printf '%s\n' AUTH=api-key "TOKEN_FILE=$T06/key" "$@" >"$HOME/.config/noodlebot/profiles/$n"
}
t6profile_nocred() {
	local n=$1
	shift
	printf '%s\n' AUTH=api-key "TOKEN_FILE=$T06/key-$n" "$@" >"$HOME/.config/noodlebot/profiles/$n"
}
t6key() { printf 'stand-in\n' >"$T06/key-$1"; }
# t6reading ROOT FOLDER PROFILE UTIL RESET STATUS AGE: a reading under ROOT/state/FOLDER (a new folder), observed AGE seconds ago.
# It is built beside the state and renamed into place, so that a loop never reads it half made (a log with a new mtime).
t6rd=0
t6reading() {
	local d=$1/state/$2 now b
	now=$(date +%s)
	t6rd=$((t6rd + 1))
	b=$T06/rd.$$.$t6rd
	mkdir -p "$b" "$(dirname "$d")" || return 1
	[ "$3" = - ] || printf '%s\n' "$3" >"$b/profile"
	t6usage "$4" "$5" "$6" >"$b/events.jsonl"
	cp "$b/events.jsonl" "$b/session.jsonl"
	printf 'fake\n' >"$b/harness"
	touch -d "@$((now - $7))" "$b/session.jsonl" "$b/events.jsonl"
	mv "$b" "$d"
}

# t6loop ROOT NAME [VAR=value...]: a loop of o/NAME on ROOT with the fake harness and the fake gh; its clone is made from the
# remote, its state folder by the loop. Its output goes to $T06/NAME.out, the fake harness's calls to $T06/NAME.log and
# $T06/NAME.calls.
t6loop() {
	local root=$1 n=$2
	shift 2
	mkdir -p "$root/repos" "$root/state/$n/node"
	[ -d "$root/repos/$n" ] || git clone -q "$remote06" "$root/repos/$n"
	T6LOGS="$T6LOGS $root/state/$n/status.log"
	env NOODLEBOT_DATA="$root" PATH="$bin06:$PATH" T06="$T06" SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		SCHED_HARNESS=fake FAKE_HARNESS_LOG="$T06/$n.log" T06_CALLS="$T06/$n.calls" \
		FAKE_HARNESS_SCRIPT="$T06/s-node.events" FAKE_HARNESS_SMALL_SCRIPT="$T06/s-small.events" \
		"$@" bash "$nb06/scheduler/loop.sh" "o/$n" >>"$T06/$n.out" 2>&1 &
	t6pid=$!
	pids+=("$t6pid")
}
# t6loopfk ROOT NAME [VAR=value...]: the loop of the fake forge $T06/fk/NAME (t6fk), its runtime name NAME. The report step
# runs (SCHED_REPORT=1), and the pickup step after it.
t6loopfk() {
	local root=$1 n=$2
	shift 2
	mkdir -p "$root/repos" "$root/state/$n/node"
	T6LOGS="$T6LOGS $root/state/$n/status.log"
	env NOODLEBOT_DATA="$root" PATH="$bin06:$PATH" T06="$T06" SCHED_REPORT=1 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		SCHED_HARNESS=fake FAKE_HARNESS_LOG="$T06/$n.log" T06_CALLS="$T06/$n.calls" \
		FAKE_HARNESS_SCRIPT="$T06/s-node.events" FAKE_HARNESS_SMALL_SCRIPT="$T06/s-small.events" \
		"$@" bash "$nb06/scheduler/loop.sh" "fake:$T06/fk/$n" >>"$T06/$n.out" 2>&1 &
	t6pid=$!
	pids+=("$t6pid")
}
t6starts() {
	local c
	c=$(grep -c "^start .*/state/$1/node/${2:-[A-Z0-9]*} " "$T06/$1.log" 2>/dev/null)
	echo "${c:-0}"
}
t6smalls() {
	local c
	c=$(grep -c "^small .*$2" "$T06/$1.log" 2>/dev/null)
	echo "${c:-0}"
}
t6prof() { grep -E " small [^ ]*$2[^ ]* " "$T06/$1.calls" 2>/dev/null | head -n 1 | sed 's/.* //'; }
t6first() { grep -E " small [^ ]*$2" "$T06/$1.calls" 2>/dev/null | head -n 1 | cut -d" " -f1; }
t6spacing() {
	grep -E " small [^ ]*$2" "$T06/$1.calls" 2>/dev/null | python3 -I -c 'import sys
t = [float(l.split()[0]) for l in sys.stdin]
if len(t) >= 2:
    print("%.3f" % min(b - a for a, b in zip(t, t[1:])))'
}
t6gate() { : >"$1"; }
t6st() { printf '%s\n' "$1/state/$2"; }   # t6st ROOT NAME: the loop's state folder
t6logq() { grep -qE -- "$2" "$1/status.log" 2>/dev/null; }   # t6logq STATE REGEX: a line of the status log in STATE matches
t6logn() { local c; c=$(grep -cE -- "$2" "$1/status.log" 2>/dev/null); echo "${c:-0}"; }   # how many lines match
t6capq() { grep -F -- "$1 " "$T06/cap.log" 2>/dev/null | grep -qF -- "$2"; }   # t6capq ROOT FRAGMENT: a call on ROOT has it
t6capless() { ! grep -qF -- "$1 " "$T06/cap.log" 2>/dev/null; }   # capacity.py was never called on ROOT
# t6cap ROOT ARGS...: capacity.py as the loop runs it, straight from the real file, so that the fixture's call log stays the loop's.
t6cap() {
	local root=$1
	shift
	NOODLEBOT_DATA=$root HOME=$HOME SCHED_HARNESS=fake python3 -I "$nb06/scheduler/capacity_real.py" "$@"
}
t6admits() {
	local out
	out=$(t6cap "$1" select --profiles "$2" --claim "$1/state/zz/node/Q9" --priority 2>/dev/null) || return 1
	case $out in
	none*) return 1 ;;
	esac
	t6cap "$1" release --profile "$2" --claim "$1/state/zz/node/Q9" >/dev/null 2>&1
	return 0
}
t6num() {
	python3 -I -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]][sys.argv[3]]
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(v, (int, float)) and not isinstance(v, bool) and abs(v - float(sys.argv[4])) < 1e-6 else 1)' \
		"$1/state/capacities.json" "$2" "$3" "$4"
}
t6obs() {
	python3 -I -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))["windows"][sys.argv[2]]["observed"]
except Exception:
    sys.exit(1)
sys.exit(0 if abs(float(v) - float(sys.argv[3])) <= 5 else 1)' "$1/state/usage.json" "$2" "$3"
}
t6fresh() {
	python3 -I -c 'import json, sys, time
try:
    v = json.load(open(sys.argv[1]))["windows"][sys.argv[2]]["observed"]
except Exception:
    sys.exit(1)
sys.exit(0 if time.time() - float(v) <= float(sys.argv[3]) else 1)' "$1/state/usage.json" "$2" "$3"
}
t6ticks() { local c; c=$({ wc -l <"$T06/polls-$1"; } 2>/dev/null) && echo "${c:-0}" || echo 0; }
_t6tickge() { [ "$(t6ticks "$1")" -ge "$2" ]; }
t6quiet() {
	local have
	have=$(t6ticks "$1")
	[ "$have" -ge "$2" ] || wait_until $((($2 - have) * 8 + 8)) _t6tickge "$1" "$2"
}
# t6live ROOT FOLDER PROFILE: a stand-in live session (sets t6live_pid); the folder's profile file names PROFILE.
t6live() {
	local d=$1/state/$2
	mkdir -p "$d"
	printf '%s\n' "$3" >"$d/profile"
	sh "$bin06/run-session.sh" &
	t6live_pid=$!
	pids+=("$t6live_pid")
	printf '%s\n' "$t6live_pid" >"$d/session.pid"
	wait_until 5 grep -q run-session.sh "/proc/$t6live_pid/cmdline"
}

# The pickup world: the fake forge of testdata/pickup over a bare copy of the remote; the loop's spec is fake:$T06/fk/NAME.
t6fk() {
	mkdir -p "$T06/fk"
	cp -R "$src/testdata/pickup/forge" "$T06/fk/$1"
	git clone -q --bare "$remote06" "$T06/fk/$1/repo.git"
}
# t6pseed ROOT NAME: the state of the unit folders (C03's question answered), and report.py run twice as the loop's first
# ticks would: a comment added afterwards is new to it.
t6pseed() {
	local root=$1 n=$2 i
	mkdir -p "$root/state/$n" "$root/worktrees/$n" "$root/repos"
	[ -d "$root/repos/$n" ] || git clone -q "$remote06" "$root/repos/$n"
	cp -R "$src/testdata/pickup/state/." "$root/state/$n/"
	printf '%s\n' "# Answer to C03 QUESTION.md" "" "The owner's answer, posted by owner on GitHub at 2026-06-01T11:00:00Z: fake://owner/repo/issues/13#c1" "" "ok" \
		>"$root/state/$n/node/C03/ANSWER.md"
	for i in 1 2; do
		NOODLEBOT_NOW=2026-06-01T12:00:00 python3 -I "$nb06/scheduler/report.py" --repo "fake:$T06/fk/$n" --state "$root/state/$n" \
			--owner owner --worktrees "$root/worktrees/$n" --clone "$root/repos/$n" --version 9.9 --signature SIG-9 >/dev/null 2>&1
	done
}
# t6comment NAME TEXT: an owner comment on issue 13 of the forge NAME (prints its id): a pickup item once report.py sees it.
t6comment() { python3 -I "$src/testdata/pickup/tool.py" addc "$T06/fk/$1" 13 owner 1 0 "$2"; }
# t6pscript FILE ITEM COST: a pickup session's script: a note decision for the comment ITEM, and a result of COST (reported).
t6pscript() {
	python3 -I -c 'import json, sys
f, item, cost = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
text = json.dumps([{"item": item, "action": "note", "reason": "r"}])
lines = [{"t": None, "type": "start", "session": "sess-pickup"},
         {"t": None, "type": "result", "subtype": "success", "text": text, "cost": cost, "turns": 1, "limit": False,
          "cost_basis": "reported"}]
open(f, "w").write("".join(json.dumps(l) + "\n" for l in lines))' "$1" "$2" "$3"
}
# t6commentpk NAME TEXT FILE: t6comment, with FILE (the pickup session's script for it) written first for the id the comment
# will take, so that no pickup run can see the comment before its script exists. Prints the id.
t6commentpk() {
	local n got
	n=$(python3 -I -c 'import json, os, sys
d = {}
try:
    d = json.load(open(os.path.join(sys.argv[1], "comments.json")))
except (OSError, ValueError):
    pass
print(max([c["id"] for lst in d.values() for c in lst] + [0]) + 1)' "$T06/fk/$1") || return 1
	t6pscript "$3" "$n" 0.0123
	got=$(t6comment "$1" "$2")
	[ "$got" = "$n" ] || echo "t6commentpk: the comment is $got, its script says $n" >&2
	echo "$got"
}

# dl CMD...: wait for CMD until DL (an epoch second, set by the file once its loops are started): every "this must happen"
# check of a file shares that one limit, so a file whose subject is missing still ends within its budget.
# hbwait STATE N: the loop of the state folder STATE has ticked N more times (its heartbeat changed N times, 8 s at most
# for each); "nothing happened" checks wait with it, whatever DL says.
DL=0
dl() {
	local left=$((DL - $(date +%s)))
	[ "$left" -ge 0 ] || left=0
	wait_until "$left" "$@"
}
hbwait() {
	local dir=$1 n=$2 last
	last=$(cat "$dir/heartbeat" 2>/dev/null)
	while [ "$n" -gt 0 ]; do
		wait_until 8 _hbchg "$last" "$dir" || return 1   # a tick takes a second or two; a loop held in a probe or a pickup run ticks no more
		last=$(cat "$dir/heartbeat" 2>/dev/null)
		n=$((n - 1))
	done
}
t6ok() {
	local name=$1
	shift
	if "$@"; then pass "$name"; else fail "$name"; fi
}
t6done() {
	local l
	if [ "$fails" -ne 0 ]; then
		for l in $T6LOGS; do
			echo "# tail of $(basename "$(dirname "$l")")'s status log:"
			tail -n 8 "$l" 2>/dev/null | sed 's/^/#   /'
		done
		echo "FAIL: $fails check(s) failed"
		exit 1
	fi
}
