#!/bin/sh
# S60-AC-1/2. Run the real role functions, runner, note store and guard.
# The fake router, ledger and harness leave their observations outside git.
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
	/^launch\(\) \{/,/^unit_role\(\) \{/ { /^unit_role\(\) \{/!p; }
' "$src/loop.sh" >"$tmp/functions"
cat >"$tmp/tick" <<'BASH'
set -u -o pipefail
here=$1 root=$2 state=$2/state/repo wtroot=$2/trees
nb=${here%/*} cap_order='' implicit_codex=0 units=0 version=test quota_login=''
route_on=1 starthold=$3 saw=''
. "$root/../functions" || exit 1
declare -F role_tick >/dev/null || exit 1
say() { echo "$*" >>"$root/log"; }
note() { say "$@"; }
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

# Pause just before each real guard operation. A failed publication is a
# barrier across ticks. "partial" returns a failure after writing the bytes,
# as when interrupted between the last write and the terminal result.
cat >"$tmp/bin/python3" <<'SH'
#!/bin/sh
. "$S60_COMMON"
case ${2:-} in
*/role_check.py)
	op=$3
	case $op in
	snapshot|check|restore|publish-notes)
		prev=
		for arg do
			if [ "$prev" = --dir ]; then q=${arg%/snapshot}; break; fi
			prev=$arg
		done
		if [ "$op" = snapshot ] && [ -s "$q/test.after" ] && [ ! -f "$(cat "$q/test.after")/result.json" ]; then
			: >"$q/early-snapshot"
		fi
		echo "$op" >>"$q/operations"
		if [ "$op" = check ] && [ -s "$q/writer.pid" ] && [ ! -e "$q/drained" ]; then
			: >"$q/checked-early"
		fi
		if [ "$op" = publish-notes ]; then
			[ ! -e "$q/hold.$op" ] || exit 1
			if [ -e "$q/partial" ]; then
				"$S60_PY" "$@" && : >"$q/published"
				exit 1
			fi
		fi
		if [ -e "$q/hold.$op" ]; then wait_file 40 "$q/go.$op" || exit 1; fi ;;
	esac ;;
*/harness.py)
	case $3 in
	profile) echo "$SCHED_PROFILE"; exit 0 ;;
	name) if [ "$SCHED_PROFILE" = red ]; then echo codex; else echo claude-code; fi; exit 0 ;;
	record) exec cat ;;
	exec-start)
		q=$6
		[ -e "$q/snapshot/complete" ] || exit 2
		echo "$SCHED_PROFILE" >>"$q/starts.seen"
		if [ -e "$q/implement" ]; then
			cp "$q/implement" app && git add app || exit 2
		fi
		if [ -e "$q/writer" ]; then
			trap 'printf "late write\n" >out/node/Z01/evidence.md; : >"$q/drained"; exit 1' TERM
			echo "$$" >"$q/writer.pid"
		fi
		if [ -e "$q/overwrite" ]; then cp "$q/overwrite" out/node/Z01/evidence.md || exit 2; fi
		: >"$q/ran.$SCHED_PROFILE"
		wait_file 60 "$q/end.$SCHED_PROFILE" || exit 2
		if [ -e "$q/implement" ]; then
			git -c user.name=t -c user.email=t@t commit -qm implementation &&
				git rev-parse HEAD >"$q/commit" || exit 2
		fi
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
# Use the same live-count path as the pool selector, with a real stand-in
# run-session.sh, first without a request, then while the alias is waiting.
slot_count() {
	python3 -I -B - "$src/capacity.py" "$root/state" "$1" <<'PY'
import runpy, sys
count = runpy.run_path(sys.argv[1])["live_count"]
sys.exit(0 if count(sys.argv[2], "orchestrator", {}) == int(sys.argv[3]) else 1)
PY
}

# A reviewer is queued while the implementer owns the turn. Keep it queued
# across stage, commit, check and an interrupted publication. After it starts
# a second reader arrives through the earlier-sorting symlink.
turns() {
	fresh turns && queue "$owner" implementer || return 1
	cp "$tmp/change" "$owner/implement"
	touch "$owner/hold.snapshot" "$owner/hold.check" "$owner/hold.publish-notes"
	tick && op "$owner" snapshot || return 1
	base=$(git -C "$wt" rev-parse HEAD)
	queue "$reader" slice_reviewer && queue "$other" final_reviewer && tick 2 || return 1
	held "$reader" "during snapshot"
	check 1 "first owner has the claim before snapshot" grep -qx blue "$owner/reserve"
	check 1 "snapshot barrier precedes execution" test ! -e "$owner/starts.seen"
	check 1 "linked worktree runs before release" ran "$other" blue
	check 1 "linked worktree has its own snapshot and reservation" active "$other" blue

	touch "$owner/go.snapshot"
	ran "$owner" blue && stage "$owner" && tick 2 || return 1
	held "$reader" "during execution after restart"
	check 1 "staged implementation has not moved HEAD" test "$(git -C "$wt" rev-parse HEAD)" = "$base"
	git -C "$wt" show :app >"$tmp/index"
	check 1 "index contains implementation bytes" cmp -s "$tmp/change" "$tmp/index"
	check 1 "append remains staged" cmp -s "$tmp/original" "$wt/out/node/Z01/brief.md"
	check 1 "implementer still owns its live claim" active "$owner" blue
	end_run "$other" blue ended || return 1
	echo ended >"$owner/end.blue"
	op "$owner" check && tick 2 || return 1
	held "$reader" "during runner check"
	check 2 "tick completed the other linked worktree" result "$other" ended ended
	check 2 "other turn charged once" settled "$other" blue
	head=$(cat "$owner/commit") || return 1
	check 2 "allowed commit reaches HEAD before check" test "$(git -C "$wt" rev-parse HEAD)" = "$head"
	check 2 "allowed commit moved HEAD" test "$head" != "$base"
	check 2 "commit keeps the working bytes" cmp -s "$tmp/change" "$wt/app"
	touch "$owner/go.check"
	wait_file 8 "$owner/session.rc" && wait_until 3 gone "$(cat "$owner/session.pid")" && tick 2 || return 1
	check 2 "publisher was reached" op "$owner" publish-notes
	check 2 "no terminal result during failed publication" test ! -e "$owner/result.json"
	check 2 "no early brief write" cmp -s "$tmp/original" "$wt/out/node/Z01/brief.md"
	held "$reader" "during publication"
	tick || return 1
	held "$reader" "on restart during publication"

	rm "$owner/hold.publish-notes"
	tick && tick && ran "$reader" red || return 1
	check 2 "implementer ended without violation" result "$owner" ended ended
	check 2 "no spurious violation" test ! -e "$owner/violation"
	check 2 "one implementer start and charge" settled "$owner" blue
	check 2 "first reviewer waits for terminal result" test ! -e "$reader/early-snapshot"
	check 2 "first reviewer starts from commit, matching index and published bytes" snapshot "$reader" "$tmp/expected" "$head"
	check 1 "first reviewer uses another harness" grep -qx codex "$reader/harness"
	check 1 "implementer used Claude" grep -qx claude-code "$owner/harness"
	check 1 "orchestrator occupies a slot before asking" slot_count 1
	queue "$alias_req" final_reviewer && tick 2 && tick || return 1
	held "$alias_req" "second reader via alias"
	check 1 "waiting orchestrator yields its slot" slot_count 0
	check 1 "reviewer still owns the tree" active "$reader" red
	end_run "$reader" red ended && tick && tick || return 1
	check 2 "first review ends cleanly" result "$reader" ended ended
	check 2 "first review charged once" settled "$reader" red
	if ran "$alias_req" blue; then
		check 2 "second review waits for terminal result" test ! -e "$alias_req/early-snapshot"
		check 2 "second review snapshots same allowed commit and note bytes" snapshot "$alias_req" "$tmp/expected" "$head"
		end_run "$alias_req" blue ended || return 1
	else
		fail "S60-AC-2 second reviewer never ran through the worktree alias"
	fi
	tick 2 || return 1
	check 2 "second review ends cleanly" result "$alias_req" ended ended
	check 2 "second review charged once" settled "$alias_req" blue
	check 2 "reviews preserve implementer's HEAD" test "$(git -C "$wt" rev-parse HEAD)" = "$head"
	check 1 "orchestrator counts again at terminal handoff" slot_count 1
}

# Stop a live session, or lose only its runner. The surviving writer makes
# its last forbidden write on TERM. It must be gone before the fallback
# check even under a start hold. Leave publication pending across a restart.
drain() {
	mode=$1
	fresh "$mode" && queue "$owner" tester || return 1
	touch "$owner/writer" "$owner/hold.publish-notes"
	tick && ran "$owner" blue && stage "$owner" && queue "$alias_req" final_reviewer || return 1
	if [ "$mode" = stop ]; then
		rm "$first/session.pid"
		outcome=stopped
	else
		interrupt_runner "$owner" || return 1
		outcome=failed
	fi
	tick 1 1 || return 1
	check 2 "$mode drains the writer before check" test -e "$owner/drained"
	check 2 "$mode leaves no live writer" gone "$(cat "$owner/writer.pid")"
	check 2 "$mode never checked an active writer" test ! -e "$owner/checked-early"
	check 2 "$mode runs fallback under start hold" grep -qx check "$owner/operations"
	check 2 "$mode restored forbidden write" cmp -s "$tmp/original" "$wt/out/node/Z01/evidence.md"
	check 2 "$mode has not published or ended" test ! -e "$owner/result.json"
	tick 2 || return 1
	held "$alias_req" "$mode with unfinished fallback"
	rm "$owner/hold.publish-notes"
	tick && tick || return 1
	check 2 "$mode retains its terminal outcome" result "$owner" "$outcome" "$outcome"
	check 2 "$mode violation identifies the late write" grep -q 'role violation: .*evidence.md' "$owner/result.json"
	check 2 "$mode rejects the report" test ! -e "$owner/report.md"
	check 2 "$mode releases its claim once" settled "$owner" blue
	ran "$alias_req" blue || return 1
	check 2 "$mode no snapshot before terminal result" test ! -e "$alias_req/early-snapshot"
	check 2 "$mode next role sees restored evidence and exact append" snapshot "$alias_req" "$tmp/expected" "$(git -C "$wt" rev-parse HEAD)"
	end_run "$alias_req" blue ended && tick 2 || return 1
	check 2 "$mode next role charged once" settled "$alias_req" blue
}

# Stop inside runner restoration after its violation was recorded, then
# require fallback to finish restoring before reusing the same tree.
restore() {
	fresh restore && queue "$owner" tester || return 1
	cp "$tmp/bad" "$owner/overwrite"
	touch "$owner/hold.restore"
	tick && ran "$owner" blue && stage "$owner" || return 1
	echo ended >"$owner/end.blue"
	op "$owner" restore && queue "$alias_req" final_reviewer && tick 2 || return 1
	held "$alias_req" "during runner restore"
	check 2 "violation recorded before interrupted restore" grep -q evidence.md "$owner/violation"
	check 2 "old note still damaged at restore barrier" cmp -s "$tmp/bad" "$wt/out/node/Z01/evidence.md"
	check 2 "no early note append at restore" cmp -s "$tmp/original" "$wt/out/node/Z01/brief.md"
	check 2 "restore still owns claim" active "$owner" blue
	kill_own "$tmp" "$owner/session.pid"
	wait_until 3 gone "$(cat "$owner/session.pid")" || return 1
	touch "$owner/go.restore"
	tick && tick && ran "$alias_req" blue || return 1
	check 2 "restore finishes before next snapshot" test ! -e "$alias_req/early-snapshot"
	check 2 "interrupted restoration finished before reuse" snapshot "$alias_req" "$tmp/expected" "$(git -C "$wt" rev-parse HEAD)"
	check 2 "interrupted restore rejected once" result "$owner" failed failed
	check 2 "interrupted restore settled once" settled "$owner" blue
	end_run "$alias_req" blue ended && tick || return 1
}

# The runner died clean of writes. A restarted loop must not attribute
# already published notes to the role after losing its in-memory outcome.
partial() {
	fresh partial && queue "$owner" slice_reviewer || return 1
	touch "$owner/partial"
	tick && ran "$owner" red && stage "$owner" && interrupt_runner "$owner" && tick || return 1
	check 2 "publication interrupted after writing notes" test -e "$owner/published"
	check 2 "partial publication has no result" test ! -e "$owner/result.json"
	check 2 "publication wrote the exact bytes" cmp -s "$tmp/expected" "$wt/out/node/Z01/brief.md"
	queue "$alias_req" final_reviewer && tick || return 1
	held "$alias_req" "after interrupted publication"
	rm "$owner/partial"
	tick && tick && ran "$alias_req" blue || return 1
	check 2 "recovery never judges staged bytes as reviewer output" test ! -e "$owner/violation"
	check 2 "recovery retains a single failed route" result "$owner" failed failed
	check 2 "recovery settles only once" settled "$owner" red
	check 2 "publication finishes before next snapshot" test ! -e "$alias_req/early-snapshot"
	check 2 "successor sees one append" snapshot "$alias_req" "$tmp/expected" "$(git -C "$wt" rev-parse HEAD)"
	end_run "$alias_req" blue ended && tick || return 1
}

# Death before a complete snapshot must leave neither an immortal owner
# nor a retry of its failed launch. The harness has yet to start.
launch_loss() {
	fresh launch && queue "$owner" tester || return 1
	touch "$owner/hold.snapshot"
	tick && op "$owner" snapshot && queue "$alias_req" final_reviewer || return 1
	kill_own "$tmp" "$owner/session.pid"
	wait_until 3 gone "$(cat "$owner/session.pid")" && tick && tick && ran "$alias_req" blue || return 1
	check 2 "interrupted launch has no harness attempt" test ! -e "$owner/starts.seen"
	check 2 "interrupted launch releases its reservation" test ! -e "$owner/reserve"
	check 2 "interrupted launch records a single failed route" result "$owner" failed failed
	check 2 "launch is not repeated" test "$(cat "$owner/claims")" = blue
	check 2 "interrupted launch ends before successor snapshot" test ! -e "$alias_req/early-snapshot"
	check 2 "successor snapshots intact baseline" snapshot "$alias_req" "$tmp/original" "$(git -C "$wt" rev-parse HEAD)"
	end_run "$alias_req" blue ended && tick 2 || return 1
	check 2 "stale ownership cleared for exactly one successor" settled "$alias_req" blue
}

# A refusal and then a provider limit move the same request sideways.
# The next pool is initially full. Its wait must not block another finish,
# release the first snapshot to a contender or change the attempt budget.
sideways() {
	fresh sideways && queue "$owner" tester && queue "$other" implementer || return 1
	tick && ran "$owner" blue && ran "$other" blue && stage "$owner" || return 1
	cp "$owner/snapshot/record.json" "$tmp/first"
	touch "$root/busy.red"
	end_run "$owner" blue refused && tick && queue "$alias_req" final_reviewer && tick 2 || return 1
	held "$alias_req" "while owner waits for same-rung capacity"
	check 2 "refused request waits on capacity" waiting "$owner"
	check 2 "no reservation while capacity is held" test ! -e "$owner/reserve"
	check 2 "refusal settled once" settled "$owner" blue
	check 2 "no terminal result for refusal" test ! -e "$owner/result.json"
	end_run "$other" blue ended && tick || return 1
	check 2 "completion proceeds during capacity wait" result "$other" ended ended
	check 2 "other role charged once despite capacity wait" settled "$other" blue
	rm "$root/busy.red"
	tick && ran "$owner" red && tick || return 1
	held "$alias_req" "during sideways execution"
	check 2 "after capacity returns the same request runs on the second pool" active "$owner" red
	check 2 "same-rung restart switched harnesses" grep -qx codex "$owner/harness"
	check 2 "staged append is still private" cmp -s "$tmp/original" "$wt/out/node/Z01/brief.md"
	end_run "$owner" red limit && tick && tick && ran "$owner" gold || return 1
	check 2 "third start retains original snapshot" cmp -s "$tmp/first" "$owner/snapshot/record.json"
	check 2 "refusal and limit each recorded once" test "$(cat "$owner/holds")" = "$(printf 'refused\nhold')"
	check 2 "no rung advance" test "$(grep -vc '^0 ' "$owner/picks")" = 0
	end_run "$owner" gold failed && tick && tick && ran "$alias_req" blue || return 1
	check 2 "actual failure ends single attempt with exactly three routes" result "$owner" failed refused limit failed
	check 2 "each same-rung start charged once" settled "$owner" "$(printf 'blue\nred\ngold')"
	check 2 "same-rung work ends before next snapshot" test ! -e "$alias_req/early-snapshot"
	check 2 "next role sees the append across sideways starts" snapshot "$alias_req" "$tmp/expected" "$(git -C "$wt" rev-parse HEAD)"
	end_run "$alias_req" blue ended && tick 2 || return 1
	check 2 "next role served only once" settled "$alias_req" blue
	check 2 "no scheduler-created attempt after failure" test ! -e "$reader/request.json"
}

for scenario in turns launch_loss drain restore partial sideways; do
	if [ "$scenario" = drain ]; then
		drain death || fail "S60-AC-2 interrupted runner did not reach handoff"
		drain stop || fail "S60-AC-2 cancelled runner did not reach handoff"
	else
		"$scenario" || fail "S60-AC-2 $scenario did not reach handoff"
	fi
done

# S60-AC-4. Match the instructions in prose, not a document-wide bag of
# words. Keep the action, its scope and its time constraint together.
python3 -I - "$src/.." <<'PY' || fails=$((fails + 1))
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
failed = False

def check(what, good):
    global failed
    print(("PASS" if good else "FAIL") + ": S60-AC-4 " + path + " " + what)
    failed |= not good

def has(s, *patterns):
    return all(re.search(pattern, s) for pattern in patterns)

def sentences(text):
    text = re.sub(r"<!--.*?-->|```.*?```", "", text, flags=re.S)
    text = re.sub(r"[`*_]", "", text.lower())
    for paragraph in re.split(r"\n\s*\n", text):
        paragraph = " ".join(paragraph.split())
        yield from re.split(r"(?<=[.!?])\s+", paragraph)

paths = ["plugin/skills/" + skill + "/SKILL.md" for skill in ("node", "triage", "adopt")]
for path in paths + ["scheduler/harnesses/README.md"]:
    try:
        lines = list(sentences((root / path).read_text()))
    except OSError:
        check("read operative instructions", False)
        continue
    # An instruction can continue in consecutive sentences, including a
    # separate sentence for the exceptions or the stop's consequences.
    def nearby(i, count=2):
        return " ".join(lines[i:i+count])

    dispatch = [s for s in lines if has(s, r"\bbefore\b", r"dispatch|start|launch|request",
                                       r"role|reviewer", r"finish|complete|end |stop|drain|join|close")]
    check("finish gates, logs, edits and background writers before dispatch",
          any(has(s, r"\bgates?\b", r"\blogs?\b|logging", r"\bedits?\b|editing", r"background.{0,60}writ")
              and not re.search(r"(?:no need to|need not|do not) (?:finish|complete)", s) for s in dispatch))
    waits = [nearby(i, 3) for i, s in enumerate(lines)
             if has(s, r"\brunning\b", r"\bwaiting\b", r"wait\b|through|while|until|during")]
    check("wait through both statuses until terminal handoff",
          any(has(s, r"wait\b|keep waiting|continue waiting|waited through", r"until|through|before",
                  r"terminal|handoff|final result|result\.json|has a result") for s in waits))
    check("bar every same-tree role, gate, edit, commit and direct write including out/ logs",
          any(has(s, r"(?:same|this|that|its|one)[ -](?:work)?tree", r"(?:another|second|new|next|other|no) .{0,40}(?:role|review)",
                  r"role|review", r"\bgates?\b", r"\bedit", r"\bcommit", r"direct.{0,30}writ|writ.{0,30}direct",
                  r"\blogs?\b|logging", r"out/", r"until|before|do not|must not|never|\bno\b") for s in waits))
    check("allow staged notes during the wait",
          any(has(nearby(i), r"note --id|roles\.py note|staged? notes?|note command",
                  r"stage|send|use|allow|may|permit|can")
              and not re.search(r"(?:never|do not|must not) (?:stage|use|send)", s)
              for i, s in enumerate(lines) if re.search(r"while|during|waiting|staged? notes?", s)))
    check("permit independent worktrees",
          any(has(s, r"(other|different|separate|independent|unrelated|another)[ -]worktrees?",
                  r"\bmay\b|\bcan\b|allow|permit|continue|unaffected|free to")
              and not re.search(r"may not|cannot|must not|do not|never|not allowed", s) for s in lines))
    check("keep fresh independent reviews",
          any(has(s, r"\bfresh\b|\bnew\b", r"independent", r"review")
              and not re.search(r"no longer|do not|never|need not", s) for s in lines))
    stops = [nearby(i, 3) for i, s in enumerate(lines)
             if has(s, r"guard|role violation", r"reject|violation|refus|deni|block", r"\bstop\b|step 7")]
    check("stop on guard rejection without accepting the work or adding an attempt",
          any(has(s, r"(?:never|do not|must not|without|no |neither|not to).{0,50}(?:accept|use|keep|take|count)",
                  r"(?:no |nor |never|do not|must not|without|neither).{0,100}(?:another|extra|new|additional|further|retry|re-try).{0,30}(?:attempt|rung|retry|tries|try)|(?:no |never |do not )retry")
              for s in stops))
sys.exit(int(failed))
PY

[ "$fails" = 0 ]
