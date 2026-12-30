#!/bin/bash
# S33 role sessions (slice 6): the rest of Change 5 (a hard limit and a provider error end a role session, which restarts on another
# pick) and the timing and queue of AC-2. Covers S33-AC-5 and S33-AC-2 (loop-s33-end.test.sh pins the refusal and the end).
# One real loop (the fake gh and the fake claude of testdata/lib/loop-s33-limits.sh): version 2 policy (s32policy) and the catalog with two
# tier 4 models, cat-alpha on poolalpha and cat-beta on poolbeta, SCHED_MAX=1, the start queue on (SCHED_RAMP=1). Node A01 asks for two
# requests one after the other; the first call of each ends on its own:
#   limit  a tester at rung 1: the role call ends by the plan's usage limit (a rejected reading, a limit result, rc 1). The loop restarts the
#          request fresh at a following tick on another pick of the rung: a second role call (--model not the first call's, the same
#          --effort, --agent and prompt, in the unit's worktree again, no --resume), no start used (starts 1). When that call ends well
#          roles/1/result.json is ended with two routes in order (the first: outcome limit; the second: ended); `roles.py wait` prints it.
#   error  an implementer at rung 1: the same with the provider's error (API Error 529, rc 1), the first route's outcome error.
# The limit goes first and has its reset past (it holds no profile), so that the error request finds both models free: the loop's own way
# to avoid the failed model (a hold or an exclusion) is not pinned, only that the restart's model is another.
# S33-AC-2, the two clocks: the loop's heartbeat (written at the start of every tick) counts ticks. A request is started within one tick:
# the heartbeat changes at most once between the moment request.json first exists and the loop's status line that its role session started (once, not
# never: the request appears between ticks, and the next tick serves it). A role session takes no queue turn: the machine's queue records
# (starts.json, the start the node took; waiting.json) do not change and name no request, and no status line of a request says turn/queue.
# The wording of the status lines is the loop's. The folders are under $tmp/S33.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S33" && S23=$tmp/S33 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s33-end.sh"
. "$src/testdata/lib/loop-s33-limits.sh"

same_pwd() { [ -s "$S23/$1/rec/$2/pwd" ] && cmp -s "$S23/$1/rec/$2/pwd" "$S23/$1/rec/$3/pwd"; }
pwd_is_worktree() { local p; p=$(cat "$S23/$1/rec/$2/pwd" 2>/dev/null); [ -n "$p" ] && [ -d "$p" ] && [ "$p" != "$(s33unit "$1")" ] && case $p in */worktrees/*/A01) true ;; *) false ;; esac; }
same_wt() { same_pwd "$1" "$2" "$3" && pwd_is_worktree "$1" "$3"; }
other_model() {   # call <n> asks for the model the call <m> did not
	local a b
	a=$(s23flagval "$1" "$2" --model) && b=$(s23flagval "$1" "$3" --model) && s32of "$a" >/dev/null && s32of "$b" >/dev/null && [ "$a" != "$b" ]
}
same_flag() { local a b; a=$(s23flagval "$1" "$2" "$4") && b=$(s23flagval "$1" "$3" "$4") && [ -n "$a" ] && [ "$a" = "$b" ]; }
no_resume() { [ "$(s23nflag "$1" "$2" --resume)" = 0 ]; }
no_start_used() { [ "$(cat "$(s33unit "$1")/starts" 2>/dev/null)" = 1 ] && [ "$(s23nlines "$1" 'started A01 ')" = 1 ] && [ ! -e "$(s33unit "$1")/FAILED" ]; }
has_result() { [ -s "$(s33rdir "$1" "$2")/result.json" ]; }
call_n() { [ -n "$(s33lim_nth "$1" "$2" "$3")" ]; }   # the k-th call with the text exists
wait_prints() {   # roles.py wait, run as the node session runs it, exits 0 and prints the result, which holds each word
	local t=$1 id=$2 out rc=0 w
	shift 2
	out=$(env NOODLEBOT_STATE="$(s33unit "$t")" NOODLEBOT_ROLES_POLL=0.1 python3 -I "$S23/$t/nb/scheduler/roles.py" wait --id "$id" --timeout 0 2>/dev/null) || rc=$?
	[ "$rc" = 0 ] || return 1
	for w in "$@"; do s23has "$out" "$w" || return 1; done
}
# s33lim_watch <tag> <request id> <text> <file>: the ticks (changes of the heartbeat) between the moment roles/<id>/request.json first exists
# and the moment the status log holds "role session of role request <id> (role <role>, rung <k>) started as"; prints "ticks <n>" to the file, or "timeout"
s33lim_watch() {
	local t=$1 rf h last n=0 end found=
	rf=$(s33rdir "$t" "$2")/request.json
	end=$(( $(date +%s) + 40 ))
	until [ -e "$rf" ]; do
		[ "$(date +%s)" -lt "$end" ] || { echo timeout >"$4"; return 0; }
		sleep 0.02
	done
	last=$(cat "$(s23state "$t")/heartbeat" 2>/dev/null)
	until [ -n "$found" ]; do
		[ "$(date +%s)" -lt "$end" ] || { echo timeout >"$4"; return 0; }
		# look for the line first, then read: a change made before the line was written is counted
		grep -qsE -- "role session of role request $2 \(role [^,]*, rung [^)]*\) started as " "$(s23log "$t")" && found=1
		h=$(cat "$(s23state "$t")/heartbeat" 2>/dev/null)
		[ "$h" = "$last" ] || { n=$((n + 1)); last=$h; }
		[ -n "$found" ] || sleep 0.02
	done
	echo "ticks $n" >"$4.tmp" && mv "$4.tmp" "$4"
}
ticks_le_1() { local v; v=$(cat "$1" 2>/dev/null); case $v in "ticks "[0-9]*) [ "${v#ticks }" -le 1 ] ;; *) false ;; esac; }
watched() { [ -s "$1" ]; }
# the machine's queue: starts.json (the node's start) is what it was when the node had started, and no queue file names a request
queue_file() { echo "$S23/$1/data/state/starts.json"; }
queue_untouched() {
	local q; q=$(queue_file "$1")
	[ -s "$tmp/starts.base" ] && cmp -s "$tmp/starts.base" "$q" || return 1
	! grep -rqE 'roles|role request' "$S23/$1/data/state"/starts.json "$S23/$1/data/state"/*/waiting.json 2>/dev/null
}
queue_base() { [ -s "$(queue_file "$1")" ] && cp "$(queue_file "$1")" "$tmp/starts.base" && grep -qF A01 "$tmp/starts.base"; }
no_turn_line() { ! grep -E 'role (session|request)' "$(s23log "$1")" 2>/dev/null | grep -qiE '(^|[^a-z])(turn|queue)'; }
# a plain wait (the shortened waits of s23okw after a first failure are not for a check of timing)
okw() { local name=$1 w=$2; shift 2; if wait_until "$w" "$@"; then pass "$name"; else fail "$name"; fi; }

# request_case <id> <role> <kind: limit|error> <first outcome word> <what>
request_case() {
	local id=$1 role=$2 kind=$3 first=$4 what=$5 text c1 c2 wp ab
	text="$S33_PROMPT $role 1"
	rm -f "$tmp/ticks.$id"
	( s33lim_watch se "$id" "$text" "$tmp/ticks.$id" ) &
	wp=$!; pids+=("$wp")
	s33todo se "$role 1 noodlebot-$role"
	okw "S33-AC-5: $what: the request is started as a role session (a call with its prompt)" 25 call_n se "$text" 1
	c1=$(s33lim_nth se "$text" 1)
	okw "S33-AC-2: $what: the request's role call is watched to its start (a tick count, no timeout)" 25 watched "$tmp/ticks.$id"
	s23ok se "S33-AC-2: $what: the role session is started within one tick of the request (the heartbeat changed at most once between request.json and the call: once, not never, as the request appears between ticks and the next tick serves it)" ticks_le_1 "$tmp/ticks.$id"
	s23okw se "S33-AC-5: $what: the first role call ended as the fake made it (rec/failed.$role)" 10 test -d "$S23/se/rec/failed.$role"
	s23okw se "S33-AC-5: $what: the loop restarts the request fresh (a second role call with its prompt)" 12 call_n se "$text" 2
	c2=$(s33lim_nth se "$text" 2)
	if [ -n "$c2" ]; then
		s23ok se "S33-AC-5: $what: the restart asks for the other model (the other catalog id)" other_model se "$c1" "$c2"
		s23ok se "S33-AC-5: $what: ... with the same --effort" same_flag se "$c1" "$c2" --effort
		s23ok se "S33-AC-5: $what: ... the same --agent noodlebot-$role" s23flag_is se "$c2" --agent "noodlebot-$role"
		s23ok se "S33-AC-5: $what: ... the same prompt (the request's text)" s33hasarg se "$c2" "$text"
		s23ok se "S33-AC-5: $what: ... in the unit's worktree again" same_wt se "$c1" "$c2"
		s23ok se "S33-AC-5: $what: the restart is fresh: no --resume in its argv" no_resume se "$c2"
		s23ok se "S33-AC-5: $what: the request has no result while its second role session runs" test ! -e "$(s33rdir se "$id")/result.json"
		s23ok se "S33-AC-5: $what: the restart used no start of the node: its starts stay 1, one 'started A01 ' line, no FAILED" no_start_used se
		s33end_release se "$c2"
		s23okw se "S33-AC-5: $what: when the second role session ends well the loop writes roles/$id/result.json" 20 has_result se "$id"
		s23ok se "S33-AC-5: $what: ... outcome ended, its report, two routes in order (the first: outcome $first, call $c1's model; the second: ended, call $c2's, another model)" s33lim_result_ok se "$id" "$c1" "$c2" "$first"
		s23ok se "S33-AC-5: $what: roles.py wait --id $id prints it ($first and ended in it) and exits 0" wait_prints se "$id" "\"$first\"" '"ended"' '"routes"'
	else
		for ab in "the restart asks for the other model" "... with the same --effort" "... the same --agent" "... the same prompt" "... in the unit's worktree again" \
			"the restart is fresh: no --resume" "the request has no result while its second role session runs" "the restart used no start of the node" \
			"the loop writes roles/$id/result.json when the second role session ends well" "... outcome ended and two routes in order ($first, ended)" "roles.py wait prints it"; do
			s23fail se "S33-AC-5: $what: $ab (no restart: the request has no second role call)"
		done
	fi
	wait "$wp" 2>/dev/null
}

echo "== setup: one loop, a version 2 policy and the catalog (two pools), the start queue on"
s23new se
s32pools se
s32catalog se
s32policy se
s33lim_fail se tester limit
s33lim_fail se implementer perr
s23loop se SCHED_PROFILES=poolalpha,poolbeta SCHED_MAX=1 SCHED_RAMP=1
lse=$s23pid
s23ok se "setup: the version 2 policy and the catalog are valid together" \
	env HOME="$S23/se/home" python3 -I "$src/models.py" check "$S23/se/home/.config/noodlebot/models.json" --catalog "$S23/se/home/.config/noodlebot/catalog.json"
okw "setup: node A01 starts (the fake claude is called, the node's call has no --agent)" 30 s23called se 1
s23okw se "setup: the node's start is the queue's record (starts.json names A01)" 15 queue_base se

echo "== S33-AC-5, S33-AC-2: a role session ended by the plan's usage limit restarts on another pick of its rung, started within one tick"
request_case 1 tester limit limit "a tester (hard limit)"

echo "== S33-AC-5, S33-AC-2: a role session ended by a provider error restarts on another pick of its rung, started within one tick"
request_case 2 implementer error error "an implementer (provider error)"

echo "== S33-AC-2: a role session takes no queue turn (the start queue is on)"
s23ok se "S33-AC-2: starts.json is what the node's start left (the role sessions and their restarts took no turn) and no queue file names a role request" queue_untouched se
s23ok se "S33-AC-2: no status line of a role session or request says turn or queue" no_turn_line se

s23release se
s23stop "$lse"
loop_end
