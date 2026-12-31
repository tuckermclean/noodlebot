#!/bin/sh
# S60-AC-2: a handoff cut at its result or its settlement, a live role from before the worktree marker, and a tick over
# settled history. The setup is roles-s60.test.sh's own, read up to its first scenario: the real role functions, runner,
# note store and guard. Here the end of a claim is real too: cap_end and capacity.py on a scratch ledger.
set -u
eval "$(sed '/^# A reviewer is queued while the implementer owns the turn/,$d' "$(dirname "$0")/roles-s60.test.sh")"
command -v unstarted >/dev/null || { echo "FAIL: S60-AC-2 setup of roles-s60.test.sh"; exit 1; }

# A tick reads these last. cut.<boundary> in a request's folder kills the tick's shell there, once. Each unit has a pool of
# its own name, so that its account in the ledger shows its settlements: a second one is a second debit of 2 USD.
sed -nE '/^(capacity|cap_end)\(\) \{/,/^\}/p' "$src/loop.sh" | sed 's/^cap_end()/settle()/' >"$tmp/settle"
cat >"$tmp/overrides" <<'BASH'
declare -A cap_said_t=()
quiet_s=600
. "$root/../settle"
eval "publish_$(declare -f role_finish)"
cut_at() { [ ! -e "$2/cut.$1" ] || { rm -f "$2/cut.$1"; kill -s KILL "$$"; }; }
role_finish() {
	cut_at unpublished "$1"
	publish_role_finish "$@" || return 1
	cut_at published "$1"
}
cap_end() {
	cut_at unsettled "$1"
	settle "$@"
	rm -f "$1/reserve"
	cut_at settled "$1"
}
hev() {
	case $1 in
	report) echo "offline report" ;;
	cost) echo "reported 2 0 0" ;;
	*) return 1 ;;
	esac
}
router_call() {
	[ "$1" = pick ] || return 2
	local p=${q%/roles/*}
	p=${p##*/}
	echo "0 $p" >>"$q/picks"
	rt_out="{\"name\":\"$p\",\"pool\":\"$p\",\"model\":\"id-$p\",\"effort\":\"high\",\"harness\":\"claude-code\",\"tier\":1,\"rung\":0}"
}
# Count what forks: a command in a subshell, or one that is a program.
if [ -n "${S60_FORKS:-}" ]; then
	set -T
	trap 'if [ "$BASH_SUBSHELL" != 0 ] || [ "$(type -t -- "${BASH_COMMAND%% *}")" = file ]; then echo "$BASH_COMMAND" >>"$S60_FORKS"; fi' DEBUG
fi
BASH
sed '/^for ((i=0;/i . "$root/../overrides"' "$tmp/tick" >"$tmp/tick.new" && mv "$tmp/tick.new" "$tmp/tick" &&
	grep -q '/overrides"$' "$tmp/tick" || { fail "S60-AC-2 setup of the tick"; exit 1; }
hash_program=$(command -v sha256sum) || exit 1
cat >"$tmp/bin/sha256sum" <<SH
#!/bin/sh
[ -z "\${S60_HASHES:-}" ] || echo hash >>"\$S60_HASHES"
exec "$hash_program" "\$@"
SH
chmod +x "$tmp/bin/sha256sum"

# turn [<ticks>]: a new loop shell makes the ticks. Its status is 137 when the shell was killed.
turn() { timeout -k 1 30 bash "$tmp/tick" "$src" "$root" 0 "${1:-1}"; }
# account <pool>: "<claims left> <USD settled> <USD unknown>" of the ledger
account() {
	python3 -I - "$root/state/capacities.json" "$1" <<'PY'
import json, sys
en = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]
print(len(en.get("claims", {})) + len(en.get("ended", [])), en.get("settled_usd", 0), en.get("unknown_usd", 0))
PY
}
# The first published result.json keeps a second name, so that a file published over it is another one.
keep_first() {
	for one in $units; do
		q=$unit/node/$one/roles/1
		[ ! -e "$q/result.json" ] || [ -e "$q/result.first" ] || ln "$q/result.json" "$q/result.first"
	done
}
once() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
# converged <unit> <outcome> <what>
converged() {
	q=$unit/node/$1/roles/1
	acct=$(account "$1")
	check 2 "$3: its result is published once, with one route" same_result "$q" "$2"
	check 2 "$3: no reservation is left" test "${acct%% *}" = 0
	check 2 "$3: it is settled once (USD settled and unknown: ${acct#* }, one settlement is 2.0 0.0)" test "${acct#* }" = "2.0 0.0"
	check 2 "$3: no handoff.json is left" test ! -e "$q/handoff.json"
	check 2 "$3: it is started once" started_once "$q" "$1"
}
same_result() { [ "$1/result.json" -ef "$1/result.first" ] && result "$1" "$2" "$2"; }
started_once() { once "$1/starts.seen" "$2" && once "$1/claims" "$2" && once "$1/picks" "0 $2" && once "${1%/roles/*}/starts" 1; }

# h-published is cut as c-published is. Then, for one replay tick, its claim cannot be read: loss, invalid evidence or a
# missing original pool proves no settlement. The saved bytes come back and the same handoff must still be finished.
unreadable() {
	q=$unit/node/h-published/roles/1
	led=$root/state/capacities.json
	marker=$root/state/capacities.initialized
	check 2 "h-published: cut after its result with the ledger's marker and one claim" \
		test -e "$marker" -a -e "$q/result.json" -a "$(account h-published)" = "1 0 0"
	cp -p "$led" "$tmp/ledger.saved" && cp -a "$q" "$tmp/request.saved" || return 1
	for how in ledger claims profile; do
		rm -rf "$q" && cp -a "$tmp/request.saved" "$q" && cp -p "$tmp/ledger.saved" "$led" || return 1
		case $how in
		ledger) mv "$led" "$tmp/ledger.aside" ;;
		claims) python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1]))
v["profiles"]["h-published"]["claims"] = []
json.dump(v, open(sys.argv[1], "w"))' "$led" ;;
		profile) mv "$q/profile" "$tmp/profile.aside" ;;
		esac || return 1
		turn || return 1
		case $how in
		ledger) check 2 "h-published: the ledger's marker stays while the ledger is away" test -e "$marker"
			mv "$tmp/ledger.aside" "$led" ;;
		claims) cp -p "$tmp/ledger.saved" "$led" ;;
		profile) mv "$tmp/profile.aside" "$q/profile" ;;
		esac || return 1
		turn 2 || return 1
		converged h-published ended "killed after the result, then one tick with the $how unreadable"
	done
}

# Every unit has a role in its own linked worktree. All of them end, then each tick is killed at the next unit's boundary
# and the next loop goes on from the disk. The first unit is never cut. Its finished request, copied, is settled history.
boundaries() {
	units='a-control b-unpublished c-published d-unsettled e-settled f-stopped-published g-stopped-settled'
	units="$units h-published"
	fresh boundaries || return 1
	sep=
	printf '{"profiles": {' >"$tmp/ledger"
	for k in $units; do
		d=$unit/node/$k
		mkdir -p "$d" "$root/state" && git -C "$tmp/repo" worktree add -q -b "$k" "$root/trees/$k" || return 1
		echo "$parent" >"$d/session.pid"
		echo 1 >"$d/starts"
		queue "$d/roles/1" slice_reviewer || return 1
		printf '%s"%s": {"claims": {"%s": {"time": %s, "reserve": 1}}}' "$sep" "$k" "$d/roles/1" "$(date +%s)" >>"$tmp/ledger"
		sep=', '
	done
	echo '}}' >>"$tmp/ledger"
	cp "$tmp/ledger" "$root/state/capacities.json"
	turn || return 1
	for k in $units; do ran "$unit/node/$k/roles/1" "$k" || return 1; done
	for k in $units; do
		q=$unit/node/$k/roles/1
		case $k in
		*-stopped-*) rm "$unit/node/$k/session.pid" ;;
		*) end_run "$q" "$k" ended || return 1 ;;
		esac
		[ "$k" = a-control ] || : >"$q/cut.${k##*-}"
	done
	for k in ${units#* }; do
		at=$unit/node/$k/roles/1/cut.${k##*-}
		(turn) 2>/dev/null
		rc=$?
		check 2 "$k: the tick is killed at this boundary" test "$rc:$(ls "$at" 2>/dev/null)" = 137:
		keep_first
		# The two requests cut around the result are now the oldest of a unit whose other requests are done.
		case $k in b-unpublished | c-published)
			for n in 2 3 4 5 6 7; do cp -a "$unit/node/a-control/roles/1" "$unit/node/$k/roles/$n" || return 1; done ;;
		esac
	done
	unreadable || return 1
	turn 2 || return 1
	keep_first
	converged a-control ended "uninterrupted handoff"
	converged b-unpublished ended "killed before the result, among settled history"
	converged c-published ended "killed right after the result, among settled history"
	converged d-unsettled ended "killed right before the settlement"
	converged e-settled ended "killed right after the settlement"
	converged f-stopped-published stopped "stopped session, killed right after the result"
	converged g-stopped-settled stopped "stopped session, killed right after the settlement"
}

# history: the same tick with the 12 copied requests, and then without them. Each request that is left is done.
work() {
	: >"$tmp/$1.hashes"
	: >"$tmp/$1.forks"
	S60_HASHES=$tmp/$1.hashes S60_FORKS=$tmp/$1.forks turn || return 1
	hashes=$(wc -l <"$tmp/$1.hashes") forks=$(wc -l <"$tmp/$1.forks")
}
history() {
	work many || return 1
	many_hashes=$hashes many_forks=$forks
	rm -rf "$unit"/node/[bc]-*/roles/[2-7]
	work one || return 1
	check 2 "settled history costs a tick no hash ($many_hashes sha256sum calls with 12 more finished requests, $hashes without)" \
		test "$many_hashes" -le "$hashes"
	check 2 "settled history costs a tick no shell work ($many_forks forking commands with 12 more finished requests, $forks without)" \
		test "$many_forks" -le "$forks"
}

# The owner started under the loop from before the markers: its session runs, and nothing but its folder says so. The
# contender comes first in the scan and names the same tree by a symlink.
upgrade() {
	fresh turns && queue "$owner" implementer && turn && ran "$owner" Z01 && queue "$alias_req" final_reviewer && turn || return 1
	check 2 "live owner with its marker: the contender waits with a reason" waiting "$alias_req"
	check 2 "live owner with its marker: the contender takes no pick, claim or snapshot" unstarted "$alias_req"
	ls "$unit"/role-worktrees/* >/dev/null && rm -f "$unit"/role-worktrees/* "$alias_req/status" && turn 2 || return 1
	check 2 "live owner without a marker: the contender waits with a reason" waiting "$alias_req"
	check 2 "live owner without a marker: the contender takes no pick, claim or snapshot" unstarted "$alias_req"
	check 2 "live owner without a marker: it still runs" active "$owner" Z01
	end_run "$owner" Z01 ended && turn 2 && ran "$alias_req" A01 || return 1
	check 2 "live owner without a marker: the contender snapshots after the owner's result" test ! -e "$alias_req/early-snapshot"
	check 2 "live owner without a marker: the contender is started once" started_once "$alias_req" A01
}

if boundaries; then
	history || fail "S60-AC-2 the ticks over settled history did not finish"
else
	fail "S60-AC-2 the killed ticks did not reach their recovery"
fi
upgrade || fail "S60-AC-2 the contender did not get its turn after the unmarked owner"

# Two reviewers change the tracked app after their snapshots and are stopped, with no session.rc. One of them has lost its
# route.json: its profile and complete snapshot still show that it ran. A third request never ran, in a tree that someone
# else changed. A contender for each reviewer's tree comes later in the scan and names it by a symlink.
# route_lost <scenario> <the reviewer that loses its route: a or b>
route_lost() {
	s=$1 lost=$2
	fresh "$s" && mkdir -p "$root/state" || return 1
	sep=
	printf '{"profiles": {' >"$tmp/ledger"
	for k in a b c; do
		d=$unit/node/$s-$k
		mkdir -p "$d" && git -C "$tmp/repo" worktree add -q -b "$s-$k" "$root/trees/$s-$k" || return 1
		echo "$parent" >"$d/session.pid"
		echo 1 >"$d/starts"
		[ "$k" != c ] || continue
		queue "$d/roles/1" slice_reviewer || return 1
		printf '%s"%s": {"claims": {"%s": {"time": %s, "reserve": 1}}}' "$sep" "$s-$k" "$d/roles/1" "$(date +%s)" >>"$tmp/ledger"
		sep=', '
	done
	echo '}}' >>"$tmp/ledger"
	cp "$tmp/ledger" "$root/state/capacities.json"
	turn || return 1
	for k in a b; do
		q=$unit/node/$s-$k/roles/1
		ran "$q" "$s-$k" || return 1
		check 2 "$s: reviewer $k has a complete snapshot, a route and a profile" \
			test -e "$q/snapshot/complete" -a -e "$q/route.json" -a -e "$q/profile"
		cp "$tmp/bad" "$root/trees/$s-$k/app" || return 1
		d=$unit/node/$s-z$k
		mkdir -p "$d" && ln -s "$s-$k" "$root/trees/$s-z$k" || return 1
		echo "$parent" >"$d/session.pid"
		echo 1 >"$d/starts"
		queue "$d/roles/1" final_reviewer || return 1
		echo "$q" >"$d/roles/1/test.after"
	done
	never=$unit/node/$s-c/roles/1
	queue "$never" slice_reviewer && cp "$tmp/bad" "$root/trees/$s-c/app" || return 1
	rm "$unit/node/$s-a/session.pid" "$unit/node/$s-b/session.pid" "$unit/node/$s-c/session.pid"
	rm "$unit/node/$s-$lost/roles/1/route.json"
	turn 3 || return 1
	for k in a b; do
		q=$unit/node/$s-$k/roles/1
		next=$unit/node/$s-z$k/roles/1
		what="$s: reviewer $k with its route"
		[ "$k" != "$lost" ] || what="$s: reviewer $k without its route.json"
		ran "$next" "$s-z$k" || { fail "S60-AC-2 $what: the next request of its tree never ran"; continue; }
		check 2 "$what: the result check runs" grep -qx check "$q/operations"
		check 2 "$what: the app is restored before its tree is reused" cmp -s "$tmp/original" "$root/trees/$s-$k/app"
		check 2 "$what: the next request snapshots the original app" snapshot_is_clean "$next" "$root/trees/$s-$k"
		check 2 "$what: the next request snapshots after its result" test ! -e "$next/early-snapshot"
		check 2 "$what: the result is stopped and reports the violation" grep -q 'role violation: ' "$q/result.json"
		check 2 "$what: it had no session.rc" test ! -e "$q/session.rc"
		acct=$(account "$s-$k")
		check 2 "$what: its claim is settled exactly once (claims, settled and unknown USD: $acct)" test "$acct" = "0 2.0 0.0"
	done
	check 2 "$s: the never-launched request is stopped" grep -q '"outcome": *"stopped"' "$never/result.json"
	check 2 "$s: the never-launched request has no check and no restore" never_checked "$never"
	check 2 "$s: the never-launched request leaves its tree as it is" cmp -s "$tmp/bad" "$root/trees/$s-c/app"
	check 2 "$s: the never-launched request has no settlement" never_settled "$never" "$s-c"
	check 2 "$s: the never-launched request has no violation" never_blamed "$never"
}
# The snapshot's tree is the one of HEAD: nothing that was changed in the working files went into it.
snapshot_is_clean() {
	python3 -I -c 'import json, subprocess, sys
rec = json.load(open(sys.argv[1] + "/snapshot/record.json"))
tree = subprocess.check_output(["git", "-C", sys.argv[2], "rev-parse", "HEAD^{tree}"]).decode().strip()
sys.exit(0 if rec["tree"] == tree else 1)' "$1" "$2" 2>/dev/null
}
never_checked() { ! grep -qsE '^(check|restore)$' "$1/operations"; }
never_settled() { [ ! -e "$1/charges" ] && ! grep -qF "\"$2\"" "$root/state/capacities.json"; }
never_blamed() { [ ! -e "$1/violation" ] && ! grep -q 'role violation' "$1/result.json"; }

# A request that waits because it can never start, or because its policy is unavailable, keeps that reason while another
# request owns its tree. All three ticks are one shell's, which remembers the reason it said last.
own_reason() {
	fresh reason && mkdir -p "$root/state" || return 1
	for k in r1 r2 r3; do
		d=$unit/node/$k
		mkdir -p "$d" || return 1
		echo "$parent" >"$d/session.pid"
		echo 1 >"$d/starts"
	done
	git -C "$tmp/repo" worktree add -q -b reason-r3 "$root/trees/r3" &&
		ln -s r3 "$root/trees/r1" && ln -s r3 "$root/trees/r2" || return 1
	for k in r1 r2 r3; do queue "$unit/node/$k/roles/1" slice_reviewer || return 1; done
	# r1: a rung past its ladder; r2: a folder where its unit's policy would be
	python3 -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
r["rung"] = 2
json.dump(r, open(sys.argv[1], "w"))' "$unit/node/r1/roles/1/request.json" && mkdir "$unit/node/r2/models.json" || return 1
	turn 3 || return 1
	ran "$unit/node/r3/roles/1" r3 || return 1
	check 1 "another request owns the tree of the two waiting ones" active "$unit/node/r3/roles/1" r3
	for k in r1:'can never start' r2:'the policy is unavailable'; do
		q=$unit/node/${k%%:*}/roles/1
		why=${k#*:}
		check 1 "\"$why\": the request keeps this reason while its tree is taken (status: $(cat "$q/status"))" \
			grep -q "^waiting: .*$why" "$q/status"
		check 1 "\"$why\": no new status line while its tree is taken" \
			test "$(grep -c "${k%%:*}[^0-9].*role request 1: not started" "$root/log")" = 1
	done
}

route_lost first a || fail "S60-AC-2 the stop with the first reviewer's route lost did not finish"
route_lost second b || fail "S60-AC-2 the stop with the second reviewer's route lost did not finish"
own_reason || fail "S60-AC-1 the waiting reasons were not reached"

# The scenarios below use the ticks of roles-s60.test.sh itself, without the cuts and the ledger above.
grep -v '/overrides"$' "$tmp/tick" >"$tmp/tick.new" && mv "$tmp/tick.new" "$tmp/tick" ||
	{ fail "S60-AC-2 setup of the plain tick"; exit 1; }
brief_is() { cmp -s "$1" "$wt/out/node/Z01/brief.md"; }
no_violation() { [ ! -e "$1/violation" ] && ! grep -qs 'role violation' "$1/result.json"; }
stopped_once() { [ ! -e "$1/starts.seen" ] && result "$1" stopped; }

# A stopped request that waits, with a staged note, publishes nothing into the tree another request owns: the request of
# another unit of the same tree.
stop_other() {
	fresh other-unit && queue "$owner" slice_reviewer && tick && ran "$owner" red || return 1
	queue "$alias_req" final_reviewer && stage "$alias_req" && rm "$next/session.pid" && tick 2 || return 1
	check 1 "another unit's stopped request: the owner still runs" active "$owner" red
	check 1 "another unit's stopped request: the note file is unchanged while the owner runs" brief_is "$tmp/original"
	check 1 "another unit's stopped request: its stop stays pending" test ! -e "$alias_req/result.json"
	end_run "$owner" red ended && tick 2 && tick || return 1
	check 1 "another unit's stopped request: the owner gets no violation" no_violation "$owner"
	check 1 "another unit's stopped request: the owner ends" result "$owner" ended ended
	check 1 "another unit's stopped request: its note is published once, with no loss" brief_is "$tmp/expected"
	check 1 "another unit's stopped request: it ends stopped" stopped_once "$alias_req"
}

# Requests 9 and 10 of one unit, whose session ends: the scan reaches 10, which waits, before 9, which runs.
stop_order() {
	fresh nine-ten && mkdir -p "$first"/roles/1 "$first"/roles/2 "$first"/roles/3 "$first"/roles/4 \
		"$first"/roles/5 "$first"/roles/6 "$first"/roles/7 "$first"/roles/8 || return 1
	nine=$first/roles/9 ten=$first/roles/10
	queue "$nine" slice_reviewer && tick && ran "$nine" red && queue "$ten" final_reviewer && stage "$ten" || return 1
	rm "$first/session.pid"
	tick && tick 2 || return 1
	check 1 "requests 9 and 10: request 9 gets no violation" no_violation "$nine"
	check 1 "requests 9 and 10: request 9 ends stopped" result "$nine" stopped stopped
	check 1 "requests 9 and 10: the note of 10 is published once, with no loss" brief_is "$tmp/expected"
	check 1 "requests 9 and 10: request 10 ends stopped" stopped_once "$ten"
}

# The stopped request's publication fails once, with the tree free. Another role is queued for the same tick, and the
# publication works again at a later one.
stop_retry() {
	fresh retry && queue "$alias_req" final_reviewer && stage "$alias_req" || return 1
	rm "$next/session.pid"
	touch "$alias_req/hold.publish-notes"
	queue "$owner" slice_reviewer && tick || return 1
	check 1 "failed publication: it was tried" grep -qx publish-notes "$alias_req/operations"
	check 1 "failed publication: the stop stays pending" test ! -e "$alias_req/result.json"
	# The other role may have started in that tick, or may wait until the publication is done.
	early=0
	if [ -e "$owner/session.pid" ]; then early=1; ran "$owner" red || return 1; fi
	rm "$alias_req/hold.publish-notes"
	tick || return 1
	[ "$early" = 0 ] ||
		check 1 "failed publication: the retry leaves the note file of the running role unchanged" brief_is "$tmp/original"
	tick && ran "$owner" red && end_run "$owner" red ended && tick 2 && tick || return 1
	check 1 "failed publication: the other role gets no violation" no_violation "$owner"
	check 1 "failed publication: the other role ends" result "$owner" ended ended
	check 1 "failed publication: the note is published once, with no loss" brief_is "$tmp/expected"
	check 1 "failed publication: the stopped request ends" stopped_once "$alias_req"
}

# A stop cut after its TERM: the loop dies once the runner is gone, and a writer of its process group that ignores TERM
# lives on. The writer is this test's own: it names the request folder, and ends by itself after 30 s.
cat >"$tmp/stubborn.sh" <<'SH'
trap '' TERM
i=0
while [ -d "$1" ] && [ "$i" -lt 600 ]; do
	printf 'late write\n' >"$2/out/node/Z01/evidence.md"
	i=$((i + 1))
	sleep 0.05
done
SH
mkdir -p "$tmp/bin2" || exit 1
cat >"$tmp/bin2/python3" <<SH
#!/bin/sh
w=\$(cat "$tmp/stubborn.pid" 2>/dev/null)
# living: the writer is there and is no zombie
living() { [ -n "\$w" ] && grep -qs '^State:[[:space:]]*[RSD]' "/proc/\$w/status"; }
case \${2:-}:\${3:-}:\${4:-} in
*/harness.py:exec-start:*)
	if [ -e "\$6/stubborn" ]; then
		sh "$tmp/stubborn.sh" "\$6" "\$PWD" </dev/null >/dev/null 2>&1 &
		echo "\$!" >"$tmp/stubborn.pid"
	elif living; then : >"$tmp/started-beside-writer"; fi ;;
esac
exec "$tmp/bin/python3" "\$@"
SH
chmod +x "$tmp/bin2/python3"
# In place of stop_group: send its TERM, wait for the runner to go, and kill this tick's shell.
cat >"$tmp/cutstop" <<'BASH'
. "$S60_KILL_OWN"
stop_group() {
	local i
	kill_own_ok "${root%/*}" "$1" || return 1
	: >"$root/term-sent"
	kill -s TERM -- "-$1"
	for ((i = 0; i < 100; i++)); do
		grep -qs '^State:[[:space:]]*[RSDT]' "/proc/$1/status" || break
		sleep 0.05
	done
	kill -s KILL "$$"
}
BASH
sed '/^for ((i=0;/i . "$root/../cutstop"' "$tmp/tick" >"$tmp/tick.cutstop" && grep -q '/cutstop"$' "$tmp/tick.cutstop" ||
	{ fail "S60-AC-2 setup of the cut stop"; exit 1; }
writer_gone() { ! grep -qs '^State:[[:space:]]*[RSDT]' "/proc/$(cat "$tmp/stubborn.pid")/status"; }

stop_cut() {
	fresh cut-stop && queue "$owner" tester || return 1
	touch "$owner/stubborn"
	PATH=$tmp/bin2:$PATH tick && ran "$owner" blue && wait_file 8 "$tmp/stubborn.pid" &&
		wait_line 8 'late write' "$wt/out/node/Z01/evidence.md" && queue "$alias_req" final_reviewer || return 1
	runner=$(cat "$owner/session.pid")
	rm "$first/session.pid"
	{ (PATH=$tmp/bin2:$PATH S60_KILL_OWN=$src/testdata/lib/kill-own.sh \
		timeout -k 1 12 bash "$tmp/tick.cutstop" "$src" "$root" 0 1); rc=$?; } 2>/dev/null
	check 2 "cut stop: the loop dies after its TERM" test "$rc" = 137 -a -e "$root/term-sent"
	check 2 "cut stop: the runner is gone" wait_until 3 gone "$runner"
	check 2 "cut stop: the writer that ignores TERM is still alive" kill -0 "$(cat "$tmp/stubborn.pid")"
	check 2 "cut stop: no result yet" test ! -e "$owner/result.json"
	PATH=$tmp/bin2:$PATH tick || return 1
	[ ! -e "$owner/result.json" ] || check 2 "cut stop: the writer is drained before the result says stopped" writer_gone
	PATH=$tmp/bin2:$PATH tick 2 && ran "$alias_req" blue || return 1
	check 2 "cut stop: the next loop drains the surviving writer" writer_gone
	check 2 "cut stop: no role starts beside the writer" test ! -e "$tmp/started-beside-writer"
	check 2 "cut stop: the request ends stopped" result "$owner" stopped stopped
	check 2 "cut stop: the forbidden write is restored" cmp -s "$tmp/original" "$wt/out/node/Z01/evidence.md"
	end_run "$alias_req" blue ended && tick 2 || return 1
	check 2 "cut stop: the next role gets no violation" no_violation "$alias_req"
	check 2 "cut stop: the next role ends" result "$alias_req" ended ended
}

stop_other || fail "S60-AC-1 the stop of another unit's waiting request did not finish"
stop_order || fail "S60-AC-1 the stop of requests 9 and 10 did not finish"
stop_retry || fail "S60-AC-1 the retried publication did not finish"
stop_cut || fail "S60-AC-2 the cut stop did not finish"
kill_own "$tmp" "$tmp/stubborn.pid"

# The loop dies during a pick: the tree's marker names a request that never started. Another unit's request for the same
# tree, with a staged note, is then stopped in a tick whose start hold stands, so that the dead pick is not served again.
cat >"$tmp/cutpick" <<'BASH'
router_call() { : >"$root/pick-cut"; kill -s KILL "$$"; }
BASH
sed '/^for ((i=0;/i . "$root/../cutpick"' "$tmp/tick" >"$tmp/tick.cutpick" && grep -q '/cutpick"$' "$tmp/tick.cutpick" ||
	{ fail "S60-AC-2 setup of the cut pick"; exit 1; }
pick_cut() {
	fresh cut-pick && queue "$owner" slice_reviewer || return 1
	{ (timeout -k 1 12 bash "$tmp/tick.cutpick" "$src" "$root" 0 1); rc=$?; } 2>/dev/null
	check 2 "cut pick: the loop dies in the pick" test "$rc" = 137 -a -e "$root/pick-cut"
	check 2 "cut pick: the tree has a marker of a request that never started" \
		test "$(readlink "$root"/state/repo/role-worktrees/*)" = "$owner" -a ! -e "$owner/route.json" -a ! -e "$owner/snapshot"
	queue "$alias_req" final_reviewer && stage "$alias_req" && rm "$next/session.pid" || return 1
	tick 1 1 && tick && tick || return 1
	check 2 "cut pick: the stopped request of the same tree gets its result" stopped_once "$alias_req"
	check 2 "cut pick: its note is published once, with no loss" brief_is "$tmp/expected"
	check 2 "cut pick: the request of the dead pick starts" ran "$owner" red
	[ -e "$owner/ran.red" ] || return 0
	end_run "$owner" red ended && tick 2 || return 1
	check 2 "cut pick: the request of the dead pick ends" result "$owner" ended ended
	check 2 "cut pick: it gets no violation" no_violation "$owner"
}

# A request being stopped has a stale session.pid that names another's process group: its leader is gone and one member
# lives. The group is this test's own: the member names the scratch folder, neither the request's folder nor its tree,
# and ends by itself after 30 s.
cat >"$tmp/member.sh" <<'SH'
i=0
while [ -d "$1" ] && [ "$i" -lt 600 ]; do
	sleep 0.05
	i=$((i + 1))
done
SH
cat >"$tmp/leader.sh" <<'SH'
cd / || exit 1
echo "$$" >"$1/foreign.group"
sh "$1/member.sh" "$1" </dev/null >/dev/null 2>&1 &
echo "$!" >"$1/foreign.member"
SH
alive_member() { grep -qs '^State:[[:space:]]*[RSD]' "/proc/$member/status"; }
in_group() {
	local st
	st=$(cat "/proc/$member/stat") || return 1
	set -- ${st##*) }
	[ "$3" = "$group" ]
}
stale_group() {
	fresh foreign && queue "$owner" slice_reviewer || return 1
	setsid -w sh "$tmp/leader.sh" "$tmp" || return 1
	group=$(cat "$tmp/foreign.group") member=$(cat "$tmp/foreign.member")
	check 2 "foreign group: the member is this test's own" wait_until 3 kill_own_ok "$tmp" "$member"
	check 2 "foreign group: its leader is gone and the member is in it" eval '[ ! -e "/proc/$group" ] && in_group'
	echo "$group" >"$owner/session.pid"
	echo "its unit's session has ended" >"$owner/stopping"
	tick || return 1
	check 2 "foreign group: the request ends stopped" result "$owner" stopped
	check 2 "foreign group: the stop leaves its live member alone" alive_member
}

pick_cut || fail "S60-AC-2 the stop after a cut pick did not finish"
stale_group || fail "S60-AC-2 the stop with a foreign group did not finish"
kill_own "$tmp" "$tmp/foreign.member"

[ "$fails" = 0 ]
