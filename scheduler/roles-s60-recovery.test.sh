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

[ "$fails" = 0 ]
