#!/bin/sh
# D40-AC-1 to D40-AC-6: large runs of runtests.sh take turns on a slot (SCHED_TEST_SLOT, SCHED_TEST_SLOT_FILES).
#   sh scheduler/runtests-d40.test.sh   (make test)
#
# runtests.sh runs on stub test files that append to a log, with slot files in a scratch folder. The scenarios run
# concurrently, each with its own slot file, and their PASS/FAIL lines are printed in order at the end. Every wait
# is bounded: a run that never prints "SLOT waiting" is noticed when it prints TOTAL.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
R=$src/runtests.sh
lib=$src/testdata/lib/common.sh
. "$lib"
. "$src/testdata/lib/kill-own.sh"
unset SCHED_TEST_SLOT SCHED_TEST_SLOT_FILES TEST_SHARD TEST_JOBS TEST_FILE_BUDGET TEST_BUDGET TEST_BUDGET_ENFORCE
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
d=$(mktemp -d) && [ -d "$d" ] || exit 1
d=$(cd "$d" && pwd -P) && [ -d "$d" ] || exit 1
tag=d40.$$
reap_tagged() {
	_p=$(grep -l -a -z -s "^D40TAG=$tag\." /proc/[0-9]*/environ 2>/dev/null | sed 's|^/proc/\([0-9]*\)/environ$|\1|' | grep -vx "$$")
	# shellcheck disable=SC2086
	[ -z "$_p" ] || kill -KILL $_p 2>/dev/null
	return 0
}
cleanup() { for _f in "$d"/*.rel; do [ -e "$_f.held" ] && : >"$_f"; done; reap_tagged; rm -rf "$d"; }
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
export GIT_CEILING_DIRECTORIES="$d" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

# --- stub test files ----------------------------------------------------------------------------------------------
s=$d/stubs
mkdir "$s" || exit 1
cat >"$d/rec.sh" <<'EOT'
n=$(basename "$0" .test.sh)
echo "start ${RUN:-} $n" >>"$LOG"
if [ -n "${PROBE:-}" ]; then
	if flock -n -x "$PROBE" true; then echo "probe $n free"; else echo "probe $n held"; fi >>"$LOG"
fi
[ -z "${WORK:-}" ] || sleep "$WORK" # the stub's own duration: nothing to observe
echo "end ${RUN:-} $n" >>"$LOG"
EOT
for n in r1 r2 r3 r4; do cp "$d/rec.sh" "$s/$n.test.sh"; done
{ cat "$d/rec.sh"; echo 'exit 1'; } >"$s/bad.test.sh"
{ cat "$d/rec.sh"; echo 'exit "${BRC:-0}"'; } >"$s/maybe.test.sh"
echo 'echo "env slot=${SCHED_TEST_SLOT-unset} files=${SCHED_TEST_SLOT_FILES-unset}" >>"$LOG"' >"$s/env.test.sh"
cat >"$s/nest.test.sh" <<'EOT'
timeout -k 2 8 sh "$RUNNER" "$INNER" >"$LOG.inner" 2>&1
echo "nested rc=$?" >>"$LOG"
EOT
# The holder leaves a process behind that the runner cannot find by its mark or group (it keeps only the tag).
cat >"$s/holder.test.sh" <<'EOT'
. "$LIB"
env -i "PATH=$PATH" "D40TAG=$D40TAG" setsid sleep 60 </dev/null >/dev/null 2>&1 &
: >"$READY"
wait_file 30 "$GATE"
exit "${HRC:-0}"
EOT
echo 'rm -f ./plain.txt' >"$s/lose.test.sh"

# --- helpers -----------------------------------------------------------------------------------------------------
# go <name> [VAR=value...] <command...>: the command in the background; output in $d/<name>.out, status in
# $d/<name>.rc, the stubs' log in $d/<name>.log (unless LOG is given).
go() {
	_n=$1; shift
	(env D40TAG="$tag.$_n" LOG="$d/$_n.log" LIB="$lib" "$@"; echo $? >"$d/$_n.rc") >"$d/$_n.out" 2>&1 &
}
# restores SIGINT (ignored in a background job), takes a session of its own and records the runner's pid
PY='import os,signal,sys
signal.signal(signal.SIGINT, signal.SIG_DFL)
os.setsid()
with open(sys.argv[1], "w") as f: f.write(str(os.getpid()))
os.execvp(sys.argv[2], sys.argv[2:])'
ended() { wait_until "$2" test -s "$d/$1.rc"; }
rc() { cat "$d/$1.rc" 2>/dev/null || echo none; }
_wd() { grep -qE '^(SLOT waiting|TOTAL )' "$d/$1.out" 2>/dev/null; }
# settled <name>: the run says it waits, or it is over
settled() { wait_until 15 _wd "$1"; }
waited() { grep -qxF "SLOT waiting $2" "$d/$1.out"; }
# hold <slot> <release file>: the test itself holds the slot until the release file exists
hold() {
	: >>"$1"
	flock -x "$1" sh -c ': >"$0.held"; . "$1"; wait_file 60 "$0"' "$2" "$lib" >/dev/null 2>&1 &
	wait_file 10 "$2.held" || fail "D40-setup: the test could not hold $1"
}
norm() { sed -E 's/^(TIME|TOTAL) [0-9.]+/\1 N/; s/took [0-9.]+s/took Ns/' "$d/$1.out"; }
check() { # check <label> <command...>
	_l=$1; shift
	if "$@"; then pass "$_l"; else fail "$_l"; fi
}
same() { [ "$(rc "$1")" = "$(rc "$2")" ] && [ "$(norm "$1")" = "$(norm "$2")" ]; }
has() { grep -qxF -- "$2" "$d/$1"; }
lacks() { ! grep -qE -- "$2" "$d/$1" 2>/dev/null; }
count() { grep -c -- "$2" "$d/$1" 2>/dev/null; }
is() { [ "$1" = "$2" ]; }
files_n() { _i=0; _l=; while [ "$_i" -lt "$1" ]; do _l="$_l $s/r1.test.sh"; _i=$((_i + 1)); done; echo "$_l"; }

# --- AC-1: off and below the threshold -----------------------------------------------------------------------------
sc_off() {
	sl=$d/off.slot
	hold "$sl" "$d/off.rel"
	f3="$s/r1.test.sh $s/r2.test.sh $s/bad.test.sh"
	f4="$s/r1.test.sh $s/r2.test.sh $s/bad.test.sh $s/r3.test.sh"
	# shellcheck disable=SC2086
	{
		go base3 TEST_JOBS=1 sh "$R" $f3
		go empty TEST_JOBS=1 SCHED_TEST_SLOT= SCHED_TEST_SLOT_FILES=2 sh "$R" $f3
		go below TEST_JOBS=1 SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=4 sh "$R" $f3
		go zero TEST_JOBS=1 SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=0 sh "$R" $f3
		go word TEST_JOBS=1 SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=abc sh "$R" $f3
		go bshard TEST_JOBS=1 TEST_SHARD=1/2 sh "$R" $f4
		go sshard TEST_JOBS=1 TEST_SHARD=1/2 SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=3 sh "$R" $f4
		go b49 TEST_JOBS=4 sh "$R" $(files_n 49)
		go s49 TEST_JOBS=4 SCHED_TEST_SLOT="$sl" sh "$R" $(files_n 49)
	}
	for n in base3 empty below zero word bshard sshard b49 s49; do ended "$n" 20 || :; done
	check "D40-AC-1: an empty SCHED_TEST_SLOT gives the output and status of a run without it" same base3 empty
	check "D40-AC-1: a run below the threshold, the slot held, is as a run without the setting" same base3 below
	check "D40-AC-2: a run below the threshold started while the slot is held runs at once" lacks below.out '^SLOT '
	check "D40-AC-1: SCHED_TEST_SLOT_FILES=0 means 50: 3 files take no slot" same base3 zero
	check "D40-AC-1: SCHED_TEST_SLOT_FILES=abc means 50: 3 files take no slot" same base3 word
	check "D40-AC-1: the threshold counts files after TEST_SHARD" same bshard sshard
	check "D40-AC-1: 49 files are below the default threshold" same b49 s49
	# 50 files reach the default, unset or not a number: they wait
	# shellcheck disable=SC2086
	{
		go s50 TEST_JOBS=4 SCHED_TEST_SLOT="$sl" sh "$R" $(files_n 50)
		go w50 TEST_JOBS=4 SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=abc sh "$R" $(files_n 50)
	}
	settled s50; settled w50
	check "D40-AC-1: 50 files reach the default threshold and wait for the slot" waited s50 "$sl"
	check "D40-AC-1: 50 files wait when SCHED_TEST_SLOT_FILES is not a number (default 50)" waited w50 "$sl"
	: >"$d/off.rel"
	ended s50 30; ended w50 30
	# a small run on a free slot holds nothing
	go free TEST_JOBS=1 PROBE="$d/free.slot" SCHED_TEST_SLOT="$d/free.slot" SCHED_TEST_SLOT_FILES=2 sh "$R" "$s/r1.test.sh"
	ended free 15
	check "D40-AC-1: a run below the threshold takes no slot" has free.log "probe r1 free"
}

# --- AC-2: three large runs at once, and no waiting time in TOTAL or budgets ----------------------------------------
groups() { awk '$2 != last { n++; last = $2 } END { print n + 0 }' "$d/three.log"; }
waiters=0
sc_three() {
	sl=$d/three.slot # missing: a run creates it
	for n in A B C; do
		mid=$s/r2.test.sh
		[ "$n" != B ] || mid=$s/bad.test.sh
		go "three$n" LOG="$d/three.log" RUN="$n" WORK=0.4 TEST_JOBS=2 SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=3 \
			sh "$R" "$s/r1.test.sh" "$mid" "$s/r3.test.sh"
	done
	for n in A B C; do ended "three$n" 30 || fail "D40-AC-2: run $n ends"; done
	check "D40-AC-2: three large runs on one slot run their files one run at a time" is "$(groups)" 3
	check "D40-AC-2: every run ran all its files" is "$(count three.log '^end ')" 9
	check "D40-AC-2: each run ends with its own files' status" is "$(rc threeA) $(rc threeB) $(rc threeC)" "0 1 0"
	w=0 ok=0
	for n in A B C; do
		if waited "three$n" "$sl"; then
			w=$((w + 1))
			awk -v s="SLOT waiting $sl" '$0 == s { a = NR } /^SLOT taken after [0-9.]+s$/ { b = NR } /^TIME / && !t { t = NR }
				END { exit !(a && b > a && t > b) }' "$d/three$n.out" && ok=$((ok + 1))
		fi
	done
	check "D40-AC-2: two of the three runs print SLOT waiting <path>" is "$w" 2
	check "D40-AC-2: each waiting run then prints SLOT taken after <seconds>s before its files' lines" is "$ok" 2
	check "D40-AC-1: a missing slot file is created" test -f "$sl"
	check "D40-AC-1: nothing is written into the slot file" test ! -s "$sl"
}
sc_budget() {
	sl=$d/budget.slot
	echo keep >"$sl"
	hold "$sl" "$d/budget.rel"
	go budget TEST_JOBS=2 TEST_BUDGET=3 TEST_FILE_BUDGET=3 TEST_BUDGET_ENFORCE=1 PROBE="$sl" \
		SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=2 sh "$R" "$s/r1.test.sh" "$s/r2.test.sh"
	settled budget
	check "D40-AC-2: a large run that finds the slot held waits" waited budget "$sl"
	sleep 4 # the waiting time itself, above the total budget of 3 s
	check "D40-AC-2: a waiting run starts no file" test ! -s "$d/budget.log"
	: >"$d/budget.rel"
	ended budget 20
	check "D40-AC-2: SLOT taken after reports the seconds waited" grep -qE '^SLOT taken after ([3-9]|[1-9][0-9]+)(\.[0-9]+)?s$' "$d/budget.out"
	t=$(sed -n 's/^TOTAL //p' "$d/budget.out")
	w=$(grep -c '^SLOT taken after' "$d/budget.out")
	check "D40-AC-2: TOTAL leaves out the waiting time (TOTAL $t)" awk -v w="$w" -v t="${t:-99}" 'BEGIN { exit !(w == 1 && t < 3) }'
	check "D40-AC-2: the waiting time counts against no budget" is "$w $(count budget.out '^SLOW') $(rc budget)" "1 0 0"
	check "D40-AC-2: the slot is held while the run's files run" is "$(count budget.log '^probe r. held$')" 2
	check "D40-AC-1: nothing is read into or written over the slot file" is "$(cat "$sl")" keep
}

# --- AC-3: release when the holder ends, and a stopped waiting run --------------------------------------------------
# sc_release <label> <exit|fail|INT|TERM|HUP|KILL>
sc_release() {
	k=$2 sl=$d/$2.slot
	go "h$k" GATE="$d/h$k.gate" READY="$d/h$k.ready" HRC="$([ "$k" = fail ] && echo 1 || echo 0)" SCHED_TEST_SLOT="$sl" \
		SCHED_TEST_SLOT_FILES=1 python3 -I -c "$PY" "$d/h$k.pid" sh "$R" "$s/holder.test.sh"
	wait_file 15 "$d/h$k.ready" || { fail "D40-AC-3: $1: the holder starts its file"; return; }
	go "w$k" SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=1 sh "$R" "$s/r1.test.sh"
	settled "w$k"
	check "D40-AC-3: $1: the second run waits while the holder runs" waited "w$k" "$sl"
	case $k in
	exit | fail) : >"$d/h$k.gate" ;;
	*) p=$(cat "$d/h$k.pid"); kill_own_ok "$d" "$p" && kill -s "$k" "$p" ;;
	esac
	if ended "w$k" 10 && waited "w$k" "$sl" && grep -q '^SLOT taken after ' "$d/w$k.out" && [ "$(rc "w$k")" = 0 ]; then
		pass "D40-AC-3: $1: the waiting run gets the slot within 10 s"
	else
		fail "D40-AC-3: $1: the waiting run gets the slot within 10 s (status $(rc "w$k"))"
	fi
	: >"$d/h$k.gate"
}
# sc_stop <INT|TERM>: a waiting run is stopped
sc_stop() {
	k=$1 sl=$d/stop$1.slot
	hold "$sl" "$d/stop$k.rel"
	go "stop$k" SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=1 python3 -I -c "$PY" "$d/stop$k.pid" sh "$R" "$s/r1.test.sh"
	settled "stop$k"
	w=no
	if waited "stop$k" "$sl"; then
		w=yes
		p=$(cat "$d/stop$k.pid"); kill_own_ok "$d" "$p" && kill -s "$k" "$p"
	fi
	ended "stop$k" 10
	check "D40-AC-3: a run waiting for the slot, to be stopped with $k" is "$w" yes
	st=$(rc "stop$k")
	if [ "$w" = yes ] && [ "$st" != none ] && [ "$st" != 0 ]; then pass "D40-AC-3: a waiting run stopped by $k exits non-zero"
	else fail "D40-AC-3: a waiting run stopped by $k exits non-zero (waited $w, status $st)"; fi
	check "D40-AC-3: a waiting run stopped by $k starts no file" test ! -s "$d/stop$k.log"
	gone_all() { ! grep -q -a -z -x -s "D40TAG=$tag.stop$k" /proc/[0-9]*/environ 2>/dev/null; }
	if [ "$w" = yes ] && wait_until 10 gone_all; then pass "D40-AC-3: a waiting run stopped by $k leaves no process"
	else fail "D40-AC-3: a waiting run stopped by $k leaves no process (waited $w)"; fi
	: >"$d/stop$k.rel"
	if [ "$w" = yes ] && wait_until 5 flock -n -x "$sl" true; then pass "D40-AC-3: a waiting run stopped by $k does not take the slot"
	else fail "D40-AC-3: a waiting run stopped by $k does not take the slot (waited $w)"; fi
}

# --- AC-4: the settings, nested runs, and the runner's own lines ----------------------------------------------------
sc_nest() {
	sl=$d/nest.slot
	go nest RUNNER="$R" INNER="$s/r1.test.sh" PROBE="$sl" SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=1 \
		sh "$R" "$s/env.test.sh" "$s/nest.test.sh"
	ended nest 20
	check "D40-AC-4: test files see neither SCHED_TEST_SLOT nor SCHED_TEST_SLOT_FILES" has nest.log "env slot=unset files=unset"
	check "D40-AC-4: a large run nested in a holding run runs while the slot is held" has nest.log "probe r1 held"
	check "D40-AC-4: the nested run ends with status 0" has nest.log "nested rc=0"
	check "D40-AC-4: the nested run does not wait" lacks nest.log.inner '^SLOT '
}
# pair <name> <label> <env and command...>: without and with a free slot; the same lines and status
pair() {
	n=$1 l=$2; shift 2
	go "no$n" WORK=0.05 TEST_JOBS=1 "$@"
	ended "no$n" 20
	go "yes$n" WORK=0.05 TEST_JOBS=1 SCHED_TEST_SLOT="$d/$n.slot" SCHED_TEST_SLOT_FILES=2 PROBE="$d/$n.slot" "$@"
	ended "yes$n" 20
	check "D40-AC-4: $l: the same lines and status under the slot" same "no$n" "yes$n"
	check "D40-AC-4: $l: that run held the slot" grep -q '^probe .* held$' "$d/yes$n.log"
}
sc_lines() {
	pair failed "a failing file" sh "$R" "$s/r1.test.sh" "$s/bad.test.sh"
	pair shard "TEST_SHARD with a failing file" TEST_SHARD=1/2 sh "$R" "$s/r1.test.sh" "$s/r2.test.sh" "$s/bad.test.sh" "$s/r3.test.sh"
	pair slow "SLOW lines with TEST_BUDGET_ENFORCE=1" TEST_FILE_BUDGET=0 TEST_BUDGET=0 TEST_BUDGET_ENFORCE=1 sh "$R" "$s/r1.test.sh" "$s/r2.test.sh"
}
sc_lost() {
	for n in nolost yeslost; do
		mkdir "$d/$n.co" && echo x >"$d/$n.co/plain.txt" && git init -q "$d/$n.co" && git -C "$d/$n.co" add -A &&
			git -C "$d/$n.co" commit -q -m base || { fail "D40-AC-4: setup of the scratch checkout"; return; }
	done
	in_dir='cd "$1" && shift && exec "$@"'
	go nolost TEST_JOBS=1 sh -c "$in_dir" x "$d/nolost.co" sh "$R" "$s/r1.test.sh" "$s/lose.test.sh"
	go yeslost TEST_JOBS=1 SCHED_TEST_SLOT="$d/lost.slot" SCHED_TEST_SLOT_FILES=2 PROBE="$d/lost.slot" \
		sh -c "$in_dir" x "$d/yeslost.co" sh "$R" "$s/r1.test.sh" "$s/lose.test.sh"
	ended nolost 20; ended yeslost 20
	check "D40-AC-4: the LOST line and status are the same under the slot" same nolost yeslost
	check "D40-AC-4: the LOST run held the slot" has yeslost.log "probe r1 held"
}

# --- AC-5: a read-only and an unopenable slot path ----------------------------------------------------------------
sc_ro() {
	sl=$d/ro.slot
	: >"$sl"
	chmod 444 "$sl"
	hold_ro() {
		flock -x "$sl" sh -c ': >"$0.held"; . "$1"; wait_file 60 "$0"' "$d/ro.rel" "$lib" >/dev/null 2>&1 &
		wait_file 10 "$d/ro.rel.held"
	}
	hold_ro || fail "D40-setup: the test could not hold the read-only slot"
	go ro PROBE="$sl" SCHED_TEST_SLOT="$sl" SCHED_TEST_SLOT_FILES=1 sh "$R" "$s/r1.test.sh"
	settled ro
	check "D40-AC-5: a run waits on a slot file it can only read" waited ro "$sl"
	: >"$d/ro.rel"
	ended ro 15
	check "D40-AC-5: and holds it for its files" has ro.log "probe r1 held"
	check "D40-AC-5: and prints no SLOT unavailable line" lacks ro.out '^SLOT unavailable'
}
# unavailable <name> <label> <path> <file status>
unavailable() {
	n=$1 l=$2 p=$3
	go "$n" BRC="$4" TEST_JOBS=1 SCHED_TEST_SLOT="$p" SCHED_TEST_SLOT_FILES=2 \
		timeout -k 2 10 sh "$R" "$s/r1.test.sh" "$s/maybe.test.sh"
	ended "$n" 15
	check "D40-AC-5: $l: one SLOT unavailable <path> line" is "$(grep -cxF "SLOT unavailable $p" "$d/$n.out") $(count "$n.out" '^SLOT ')" "1 1"
	check "D40-AC-5: $l: the files run" is "$(count "$n.log" '^end ')" 2
	check "D40-AC-5: $l: the exit status is the files' ($4)" is "$(rc "$n")" "$4"
}
sc_unopen() {
	: >"$d/afile"
	unavailable un0 "a path that cannot be opened or created, passing files" "$d/afile/slot" 0
	unavailable un1 "a path that cannot be opened or created, a failing file" "$d/afile/slot" 1
}
sc_fifo() {
	mkfifo "$d/fifo" || { fail "D40-AC-5: setup of the FIFO"; return; }
	unavailable fifo "a FIFO with no writer does not block" "$d/fifo" 0
}

# --- AC-6: the documents ------------------------------------------------------------------------------------------
sc_docs() {
	root=$(dirname "$src")
	t=$(awk '/^- \*\*Tests:\*\*/ { on = 1; print; next } on && (/^- / || /^#/) { exit } on' "$root/AGENTS.md" | tr '\n' ' ' | tr -s ' ')
	says() { printf '%s\n' "$t" | grep -qiE -- "$1"; }
	check "D40-AC-6: AGENTS.md's Tests line names SCHED_TEST_SLOT" says 'SCHED_TEST_SLOT'
	check "D40-AC-6: AGENTS.md's Tests line says the large gate is run in the background" says 'background'
	check "D40-AC-6: AGENTS.md's Tests line says the time limit covers the wait" says '(time[ -]?limit|timeout).*wait|wait.*(time[ -]?limit|timeout)'
	check "D40-AC-6: AGENTS.md's Tests line says it is not started again while it waits" \
		says '(not|never)( be)? ((start|run)(s|ed)?( it| the gate| the run)? (again|a second time)|re-?(start|run))'
	# cell <name> <n>: cell n of the README table row whose first cell names the variable
	cell() { awk -F'|' -v v="\`$1\`" -v c="$2" '/^\|/ && index($2, v) { print $(c + 1); exit }' "$root/README.md"; }
	off() { cell SCHED_TEST_SLOT 2 | grep -qiE 'off|unset'; }
	fifty() { cell SCHED_TEST_SLOT_FILES 2 | grep -qE '(^|[^0-9])50([^0-9]|$)'; }
	check "D40-AC-6: README.md's settings table gives SCHED_TEST_SLOT, off by default" off
	check "D40-AC-6: README.md's settings table gives SCHED_TEST_SLOT_FILES, default 50" fifty
}

# --- run them all ---------------------------------------------------------------------------------------------------
k=0
run() { k=$((k + 1)); ( "$@"; echo DONE ) >"$d/res.$k" 2>&1 & }
run sc_off
run sc_three
run sc_budget
run sc_release "the holder passes" exit
run sc_release "the holder fails" fail
run sc_release "the holder gets INT" INT
run sc_release "the holder gets TERM" TERM
run sc_release "the holder gets HUP" HUP
run sc_release "the holder gets KILL" KILL
run sc_stop INT
run sc_stop TERM
run sc_nest
run sc_lines
run sc_lost
run sc_ro
run sc_unopen
run sc_fifo
run sc_docs
wait
i=0
while [ "$i" -lt "$k" ]; do
	i=$((i + 1))
	grep -vx DONE "$d/res.$i"
	grep -qx DONE "$d/res.$i" || fail "D40-setup: scenario $i did not run to its end"
	fails=$((fails + $(grep -c '^FAIL:' "$d/res.$i")))
done
[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
echo "all checks passed"
