#!/bin/sh
# S60-AC-2/3: a role violation reaches handoff (notes, result, release, settlement) only after a restore of its worktree
# is known to have succeeded. Run the real role functions, runner, note store and guard; the fake restore fails on request.
# The fixtures are those of roles-s60.test.sh.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
. "$src/testdata/lib/kill-own.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
cleanup() {
	kill_own "$tmp" "$tmp"/*/state/repo/*/*/roles/*/session.pid "$tmp"/parent.pid
	rm -rf "$tmp"
}
trap cleanup EXIT

check() {
	label="S60-AC-$1 $2"; shift 2
	if "$@"; then pass "$label"; else fail "$label"; fi
}
unset NOODLEBOT_STATE NOODLEBOT_ROLES NOODLEBOT_DATA SCHED_READ_ONLY SCHED_HARNESS
export HOME=$tmp/home S60_COMMON=$src/testdata/lib/common.sh
S60_PY=$(command -v python3) || exit 1
export S60_PY
mkdir -p "$HOME" "$tmp/bin"
# S61 holds a role request without a policy: a version 2 one with one rung for each role.
mkdir -p "$HOME/.config/noodlebot"
s60_rung='{"tiers": [2, 2], "effort": "high"}'
s60_one="{\"ladder\": [$s60_rung]}"
printf '{"version": 2, "tester": %s, "implementer": %s, "slice_reviewer": %s, "final_reviewer": %s, "difficult": %s}\n' \
	"$s60_one" "$s60_one" "$s60_one" "$s60_one" "$s60_one" >"$HOME/.config/noodlebot/models.json"
# Load the role section without starting the loop. Every invocation of tick
# reconstructs the loop from disk. A count repeats ticks in the SAME shell.
sed -nE '
	/^declare -A role_/p
	/^(starts_of|set_starts)\(\) /p
	/^(fresh_log|quota_context_record|stop_group|task_name)\(\) \{/,/^\}/p
	/^note\(\) \{/,/^\}/p
	/^launch\(\) \{/,/^unit_role\(\) \{/ { /^unit_role\(\) \{/!p; }
' "$src/loop.sh" >"$tmp/functions"
cat >"$tmp/tick" <<'BASH'
set -u -o pipefail
here=$1 root=$2 state=$2/state/repo wtroot=$2/trees
nb=${here%/*} cap_order='' implicit_codex=0 units=0 version=test quota_login=''
route_on=1 starthold=$3 saw=''
last_note= last_note_t=0 quiet_s=3600
. "$root/../functions" || exit 1
declare -F role_tick >/dev/null || exit 1
say() { echo "$*" >>"$root/log"; }
alive() { kill -0 "$1" 2>/dev/null; }
refusal_end() { grep -qx refused "$1/session.jsonl"; }
limit_exit() { grep -qx limit "$1/session.jsonl"; }
limit_hold() { echo hold >>"$1/holds"; }
hev() {
	case $1 in
	report) echo "offline report" ;;
	perr) grep -qx error "$2/session.jsonl" ;;
	*) return 1 ;;
	esac
}
# Record even a speculative pick. A pick can reserve spend before cap_sel_in.
# The second model of the tester's only rung can be held by capacity.
router_call() {
	local action=$1 model=blue tier= guard_role= h=claude-code excluded=""
	shift
	if [ "$action" = refused ]; then
		echo '0 blue' >>"$q/refused"
		echo refused >>"$q/holds"
		return 0
	fi
	[ "$action" = pick ] || return 2
	while [ "$#" -gt 0 ]; do
		case $1 in
		--role) guard_role=$2 ;;
		--rung) tier=$2 ;;
		--exclude-model) excluded+=" $2 " ;;
		esac
		shift
	done
	[[ $excluded != *" blue "* && $guard_role != slice_reviewer ]] || model=red
	[[ $excluded != *" red "* ]] || model=gold
	echo "$tier $model" >>"$q/picks"
	if [ "$tier" != 0 ] || [ -e "$root/busy.$model" ]; then
		rt_out=$'none\npool at capacity'
		return 1
	fi
	[ "$model" != red ] || h=codex
	rt_out="{\"name\":\"$model\",\"pool\":\"$model\",\"model\":\"id-$model\",\"effort\":\"high\",\"harness\":\"$h\",\"tier\":1,\"rung\":0}"
}
cap_sel_in() {
	cap_prof=$1
	echo "$1" >>"$2/claims"
	echo "$1" >"$2/reserve"
}
cap_release() {
	case $1 in /*) rm -f "$1/reserve" ;; esac
}
cap_end() {
	if ! grep -qsx "$2" "$1/reserve"; then echo unmatched >>"$1/charges"; fi
	echo "$2" >>"$1/charges"
	rm -f "$1/reserve"
}
for ((i=0; i<$4; i++)); do role_tick; done
# A tick's last action can be a normal refusal to start.
exit 0
BASH

# Each guard operation is recorded. $q/hold.restore holds a restore until go.restore. A restore fails, changing nothing,
# while $q/fail.restore exists, and once for $q/fail.once. $q/fail.append also makes the next failing restore leave the
# violation unwritable (violation.tmp is a directory), so no "could not be restored" suffix can be added.
cat >"$tmp/bin/python3" <<'SH'
#!/bin/sh
. "$S60_COMMON"
case ${2:-} in
*/role_check.py)
	op=$3 prev=
	for arg do
		if [ "$prev" = --dir ]; then q=${arg%/snapshot}; break; fi
		prev=$arg
	done
	case $op in
	snapshot|check|restore|publish-notes)
		if [ "$op" = snapshot ] && [ -s "$q/test.after" ] && [ ! -f "$(cat "$q/test.after")/result.json" ]; then
			: >"$q/early-snapshot"
		fi
		echo "$op" >>"$q/operations" ;;
	esac
	if [ "$op" = restore ]; then
		if [ -e "$q/fail.once" ]; then rm "$q/fail.once"; exit 1; fi
		if [ -e "$q/fail.restore" ]; then
			if [ -e "$q/fail.append" ]; then rm "$q/fail.append"; mkdir "$q/violation.tmp"; fi
			exit 1
		fi
		if [ -e "$q/hold.restore" ]; then wait_file 40 "$q/go.restore" || exit 1; fi
	fi ;;
*/harness.py)
	case $3 in
	profile) echo "$SCHED_PROFILE"; exit 0 ;;
	name) echo claude-code; exit 0 ;;
	record) exec cat ;;
	exec-start)
		q=$6
		[ -e "$q/snapshot/complete" ] || exit 2
		echo "$SCHED_PROFILE" >>"$q/starts.seen"
		if [ -e "$q/overwrite" ]; then cp "$q/overwrite" out/node/Z01/evidence.md || exit 2; fi
		: >"$q/ran.$SCHED_PROFILE"
		wait_file 60 "$q/end.$SCHED_PROFILE" || exit 2
		outcome=$(cat "$q/end.$SCHED_PROFILE")
		echo "$outcome"
		[ "$outcome" = ended ]
		exit $? ;;
	*) exit 2 ;;
	esac ;;
esac
exec "$S60_PY" "$@"
SH
cat >"$tmp/bin/run-session.sh" <<'SH'
#!/bin/sh
. "$S60_COMMON"
wait_file 240 "$1/done"
SH
chmod +x "$tmp/bin/python3" "$tmp/bin/run-session.sh"
export PATH=$tmp/bin:$PATH
"$tmp/bin/run-session.sh" "$tmp" &
parent=$!
echo "$parent" >"$tmp/parent.pid"

printf 'original\n\n' >"$tmp/original"
printf 'append\n\nlast line' >"$tmp/append"
cat "$tmp/original" "$tmp/append" >"$tmp/expected"
printf 'new implementation\n' >"$tmp/change"
printf 'overwritten\n' >"$tmp/bad"
git init -q -b main "$tmp/repo" &&
	printf '/out/\n' >"$tmp/repo/.gitignore" &&
	cp "$tmp/original" "$tmp/repo/app" &&
	git -C "$tmp/repo" add . &&
	git -C "$tmp/repo" -c user.name=t -c user.email=t@t commit -qm base ||
	{ fail "S60-AC-1 setup scratch repository"; exit 1; }

# The alias sorts before the owner, so a single pass which has not yet seen
# the live owner must still defer the alias. B01 shares the git common dir.
# Use a symlink for the reader race. For recovery, two unit keys map to
# one literal directory so the guard can run even on the old scheduler.
fresh() {
	root=$tmp/$1
	unit=$root/state/repo
	if [ "$1" = turns ]; then
		wt=$root/trees/Z01
		first=$unit/node/Z01
		next=$unit/node/A01
	else
		wt=$root/trees/pr-1
		first=$unit/pr/1
		next=$unit/node/pr-1
	fi
	owner=$first/roles/1
	reader=$first/roles/2
	alias_req=$next/roles/1
	other=$unit/node/B01/roles/1
	mkdir -p "$first" "$next" "$unit/node/B01" "$root/trees" &&
		git -C "$tmp/repo" worktree add -q -b "$1-main" "$wt" &&
		git -C "$tmp/repo" worktree add -q -b "$1-other" "$root/trees/B01" &&
		{ [ "$1" != turns ] || ln -s Z01 "$root/trees/A01"; } &&
		mkdir -p "$wt/out/node/Z01" &&
		cp "$tmp/original" "$wt/out/node/Z01/brief.md" &&
		cp "$tmp/original" "$wt/out/node/Z01/evidence.md" || return 1
	for d in "$first" "$next" "$unit/node/B01"; do
		echo "$parent" >"$d/session.pid"
		echo 1 >"$d/starts"
	done
	echo orchestrator >"$next/profile"
}
roles() (
	cd "$wt" || exit 1
	export NOODLEBOT_STATE=$1
	shift
	python3 -I "$src/roles.py" "$@"
)
queue() {
	case $2 in *_reviewer) guard=reviewer ;; *) guard=$2 ;; esac
	id=$(roles "${1%/roles/*}" start --role "$2" --rung 1 --agent "noodlebot:$guard" --prompt-file "$tmp/original") &&
		[ "$id" = "${1##*/}" ] && cp "$1/request.json" "$1/initial" ||
		{ fail "S60-AC-1 queue $2 in ${1#"$unit"/}"; return 1; }
	if [ "$1" = "$alias_req" ] && [ -e "$reader/request.json" ]; then
		echo "$reader" >"$1/test.after"
	elif [ "$1" = "$alias_req" ] || [ "$1" = "$reader" ]; then
		echo "$owner" >"$1/test.after"
	fi
}
stage() {
	roles "${1%/roles/*}" note --id "${1##*/}" --path out/node/Z01/brief.md --append <"$tmp/append"
}
tick() {
	timeout -k 1 12 bash "$tmp/tick" "$src" "$root" "${2:-0}" "${1:-1}" ||
		{ fail "S60-AC-2 ${root##*/} role tick stalled or crashed"; return 1; }
}
waiting() {
	line=$(roles "${1%/roles/*}" wait --id "${1##*/}" --timeout 0)
	[ "$?" = 3 ] && [ "$line" != 'waiting: not served yet' ] &&
		printf '%s\n' "$line" | grep -qE '^waiting: [^[:space:]]'
}
unstarted() {
	cmp -s "$1/initial" "$1/request.json" && [ "$(cat "${1%/roles/*}/starts")" = 1 ] || return 1
	for f in picks claims reserve charges profile profiles route.json routes.json session.pid session.rc \
			snapshot operations starts.seen result.json refused; do
		[ ! -e "$1/$f" ] || return 1
	done
}
held() {
	check 1 "$2 reports waiting with a reason" waiting "$1"
	check 1 "$2 takes no pick, claim, spend, attempt, rung change or snapshot" unstarted "$1"
}
active() {
	grep -qx running "$1/status" && grep -qx "$2" "$1/reserve" &&
		[ -e "$1/ran.$2" ] && [ -e "$1/snapshot/complete" ] && [ ! -e "$1/result.json" ]
}
settled() {
	[ ! -e "$1/reserve" ] && [ "$(cat "$1/claims" 2>/dev/null)" = "$2" ] &&
	[ "$(cat "$1/charges" 2>/dev/null)" = "$2" ] && [ "$(cat "$1/starts.seen" 2>/dev/null)" = "$2" ] &&
	[ "$(cat "${1%/roles/*}/starts")" = 1 ] && cmp -s "$1/initial" "$1/request.json"
}
result() {
	python3 -I - "$@" <<'PY'
import json, pathlib, sys
q, outcome, *routes = sys.argv[1:]
try:
    data = json.loads((pathlib.Path(q) / "result.json").read_bytes())
    ok = data["outcome"] == outcome and [r["outcome"] for r in data["routes"]] == routes
except (OSError, KeyError, ValueError, TypeError):
    ok = False
sys.exit(0 if ok else 1)
PY
}
# Compare the actual snapshot, including the ignored bytes, HEAD, index,
# and working files, to the expected clean state at the start of the turn.
snapshot() {
	python3 -I - "$1" "$wt" "$2" "$tmp/original" "$3" <<'PY'
import base64, json, pathlib, subprocess, sys
q, wt, brief, original, head = sys.argv[1:]
def note(name):
    return base64.b64decode(rec["ignored_notes"]["out/node/Z01/" + name][0])
try:
    rec = json.loads((pathlib.Path(q) / "snapshot/record.json").read_bytes())
    tree = subprocess.check_output(["git", "-C", wt, "rev-parse", head + "^{tree}"]).decode().strip()
    ok = (rec["head"] == head and rec["index"] == rec["tree"] == tree and
          note("brief.md") == pathlib.Path(brief).read_bytes() and
          note("evidence.md") == pathlib.Path(original).read_bytes())
except (OSError, ValueError, KeyError, IndexError, TypeError, subprocess.CalledProcessError):
    ok = False
sys.exit(0 if ok else 1)
PY
}
op() { wait_line 8 "^$2$" "$1/operations"; }
observed() { [ -e "$1/ran.$2" ] || [ -e "$1/session.rc" ]; }
ran() { wait_until 8 observed "$1" "$2" && [ -e "$1/ran.$2" ]; }
gone() { ! kill -0 "$1" 2>/dev/null; }
end_run() {
	pid=$(cat "$1/session.pid" 2>/dev/null) || return 1
	echo "$3" >"$1/end.$2"
	wait_file 8 "$1/session.rc" && wait_until 3 gone "$pid"
}
interrupt_runner() {
	pid=$(cat "$1/session.pid" 2>/dev/null) && kill_own_ok "$tmp" "$pid" &&
		kill -s KILL "$pid" && wait_until 3 gone "$pid"
}
interrupt_runner() {
	pid=$(cat "$1/session.pid" 2>/dev/null) && kill_own_ok "$tmp" "$pid" &&
		kill -s KILL "$pid" && wait_until 3 gone "$pid"
}

said() { grep -ci restor "$root/log" 2>/dev/null || :; }
names_restore() { waiting "$1" && printf '%s\n' "$line" | grep -qi restor; }
damaged() { cmp -s "$tmp/bad" "$wt/out/node/Z01/evidence.md"; }
# The request is unfinished: nothing published, written, settled or started again, and it says why.
kept() {
	check 2 "$1: no result after a failed restore" test ! -e "$owner/result.json"
	check 2 "$1: claim not settled" test ! -e "$owner/charges"
	check 3 "$1: notes not published" cmp -s "$tmp/original" "$wt/out/node/Z01/brief.md"
	check 2 "$1: status is waiting and names the failed restore" names_restore "$owner"
	check 2 "$1: no second role session" test "$(cat "$owner/claims" "$owner/starts.seen")" = "$(printf 'blue\nblue')"
	check 2 "$1: no second pick" test "$(grep -c . "$owner/picks")" = 1
	held "$alias_req" "$1: the queued reviewer"
}
# A tester overwrites a note and stages its append; its session runs, and a reviewer of the same tree is queued.
begin() {
	fresh "$1" && queue "$owner" tester || return 1
	cp "$tmp/bad" "$owner/overwrite"
	tick && ran "$owner" blue && stage "$owner" && queue "$alias_req" final_reviewer
}
# The runner ends by itself: its own restore fails.
runner_fails() {
	echo ended >"$owner/end.blue"
	wait_file 8 "$owner/session.rc" && wait_until 3 gone "$(cat "$owner/session.pid")"
}
# Restores succeed again: one terminal handoff with the violation, then the reviewer on the restored tree.
recovers() {
	rm -f "$owner/fail.restore"
	tick && tick && ran "$alias_req" blue || return 1
	check 2 "$1: ends $2 once restored" result "$owner" "$2" "$2"
	check 3 "$1: the result keeps the violation" grep -q 'role violation: .*evidence.md' "$owner/result.json"
	check 3 "$1: no report" test ! -e "$owner/report.md"
	check 2 "$1: settled and released once" settled "$owner" blue
	check 2 "$1: no snapshot before the terminal result" test ! -e "$alias_req/early-snapshot"
	check 3 "$1: reviewer sees the original evidence and the exact append" snapshot "$alias_req" "$tmp/expected" "$(git -C "$wt" rev-parse HEAD)"
	end_run "$alias_req" blue ended && tick || return 1
}

# The owner's reproduction: the runner dies inside its restore, and the first restore after it fails.
once() {
	begin once || return 1
	touch "$owner/hold.restore"
	echo ended >"$owner/end.blue"
	op "$owner" restore || return 1
	kill_own "$tmp" "$owner/session.pid"
	wait_until 3 gone "$(cat "$owner/session.pid")" || return 1
	rm "$owner/hold.restore"
	touch "$owner/fail.once"
	tick || return 1
	check 3 "once: the failed restore left the forbidden bytes" damaged
	kept once
	recovers once failed
}

persists() {
	begin persists || return 1
	touch "$owner/fail.restore"
	runner_fails || return 1
	check 2 "persists: the runner recorded its failed restore" grep -q '; the worktree could not be restored$' "$owner/violation"
	tick && tick && tick || return 1
	kept "persists over restarts"
	before=$(said)
	tick 4 || return 1
	check 2 "persists: one shell logs the failed restore once" test "$(($(said) - before))" = 1
	kept "persists in one shell"
	queue "$other" implementer && tick && ran "$other" blue && end_run "$other" blue ended && tick || return 1
	check 2 "persists: an unrelated tree completes meanwhile" result "$other" ended ended
	check 2 "persists: the unrelated tree is charged once" settled "$other" blue
	recovers persists failed
}

# The unit's session ends while the role session runs, and the restores fail.
cancelled() {
	begin cancelled || return 1
	touch "$owner/fail.restore"
	rm "$first/session.pid"
	tick && tick 2 || return 1
	check 3 "cancelled: forbidden bytes remain" damaged
	kept cancelled
	recovers cancelled stopped
}

# The same after the runner recorded its failed restore: the loop was cut in its stop, which left its stopping file.
cancelled_after() {
	begin after || return 1
	touch "$owner/fail.restore"
	runner_fails || return 1
	rm "$first/session.pid"
	echo "its unit's session has ended" >"$owner/stopping"
	tick && tick 2 || return 1
	kept "cancelled after the runner"
	recovers "cancelled after the runner" stopped
}

# Neither the runner nor the loop can record that the restore failed until the disk recovers.
unrecorded() {
	begin unrecorded || return 1
	touch "$owner/fail.restore" "$owner/fail.append"
	runner_fails || return 1
	check 2 "unrecorded: the violation has no restore suffix" test "$(grep -c 'could not be restored' "$owner/violation")" = 0
	check 2 "unrecorded: the violation is recorded" grep -q evidence.md "$owner/violation"
	rmdir "$owner/violation.tmp" || return 1
	tick && tick 2 || return 1
	kept unrecorded
	recovers unrecorded failed
}

# A held request without its route.json and session.pid is neither served again nor handed off.
route_lost() {
	begin lost || return 1
	touch "$owner/fail.restore"
	runner_fails && tick || return 1
	rm -f "$owner/route.json" "$owner/session.pid"
	tick && tick 2 || return 1
	check 2 "route lost: not handed off" test ! -e "$owner/result.json"
	check 2 "route lost: claim not settled" test ! -e "$owner/charges"
	check 2 "route lost: no new role session" test "$(cat "$owner/claims" "$owner/starts.seen")" = "$(printf 'blue\nblue')"
	check 2 "route lost: no new pick" test "$(grep -c . "$owner/picks")" = 1
	check 2 "route lost: no new runner" test ! -e "$owner/session.pid"
	check 2 "route lost: status names the failed restore" names_restore "$owner"
	held "$alias_req" "route lost: the queued reviewer"
}

for scenario in once persists cancelled cancelled_after unrecorded route_lost; do
	"$scenario" || fail "S60-AC-2 $scenario did not reach its end"
done

[ "$fails" = 0 ]
