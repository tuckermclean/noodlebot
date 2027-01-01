#!/bin/sh
# runtests.sh <test file>...       run the test files, in parallel, and time them
#
# Runs every file given (also after one fails) with bash when its basename is loop.test.sh and with
# sh otherwise, up to $TEST_JOBS at once (default: twice the number of CPUs, else 2). Each file's output is
# captured and printed whole when the file ends, so outputs never interleave. After each file prints
# "TIME <seconds> <file>", then "FAILED <file>" when the file exited non-zero (deploy.sh reads these lines to rerun
# the failed files alone), and "SLOW: <file> took <s>s, budget <n>s" when it took longer than
# $TEST_FILE_BUDGET seconds (default 30). At the end prints "SLOW: total took <s>s, budget <n>s" when
# the whole run took longer than $TEST_BUDGET seconds (default 180), and last "TOTAL <seconds>".
# Exits non-zero when any file failed; with TEST_BUDGET_ENFORCE=1 also when a file is over its budget or the total is
# (without it time never fails the run). TEST_TOTAL_ADVISORY=1 (D42) lets an over-budget total pass: the run prints a
# "::warning::" line after its SLOW line instead, and the variable is removed from the test files' environment.
# Each file runs under `setsid` in a process group of its
# own, with NBRT_<runner pid>=<file number> in its environment, which every process it starts inherits, also across
# `setsid`. When a file ends, the runner stops what is left carrying its mark and its group (TERM, then KILL a few
# seconds later; no wait when nothing is left). On INT, TERM or HUP it does the same for every file, never for its
# own group, and exits non-zero. A watcher in a session of its own, holding none of the runner's stdio, does it too
# when the runner is gone (killed with KILL) and ends with it. A test file stopped that way may not run its EXIT
# trap, so its own scratch folders can stay behind.
# In the top folder of a Git checkout (D36-AC-1) the run also watches `.git` and the files Git tracks directly in that
# folder, those that exist when it starts. When a test file ends and a watched entry is gone, the run prints one line
# beginning `LOST missing:` that names the entries, the file that ended and the files started and not yet reported;
# an entry is reported once. It restores nothing, runs the remaining files and exits non-zero, with no FAILED line for
# the loss. Nothing is watched in any other folder.
# TEST_SHARD=k/n (1 <= k <= n) runs only the files at positions p (1-based, in the order given) with
# (p - 1) mod n = k - 1, and prints "SHARD k/n: <m> of <N> files" first; CI runs the shards as separate jobs.
# The value is read as decimal (1/010 is 1/10) and removed from the environment of the files. A
# malformed value is one line on stderr and exit 2, with no file run. Unset or empty: every file.
# SCHED_TEST_SLOT=<path> (D40-AC-1 to D40-AC-5): a run of at least SCHED_TEST_SLOT_FILES files (default 50, also when that
# is not a positive whole number; counted after TEST_SHARD) holds an exclusive flock on the file from before its first
# file until the run ends, so that the large runs of every session on the machine take turns. The file is opened for
# reading and created only when it is missing; nothing is read from or written into it. A run that finds it held prints
# "SLOT waiting <path>", waits in the same process and then prints "SLOT taken after <s>s"; TOTAL and the budgets leave
# the wait out. A path that cannot be opened or created, or is not a regular file (a FIFO would block the open), prints
# "SLOT unavailable <path>" and the run goes on without it. Both settings are removed from the files' environment, and
# the lock is the kernel's: it ends with the run, however the run ends.
set -u
jobs=${TEST_JOBS:-$(expr 2 \* "$(nproc 2>/dev/null || echo 1)")}
fbudget=${TEST_FILE_BUDGET:-30}
tbudget=${TEST_BUDGET:-180}
enforce=${TEST_BUDGET_ENFORCE:-0}
slot=${SCHED_TEST_SLOT-}
slotn=${SCHED_TEST_SLOT_FILES-}
case $slotn in '' | *[!0-9]*) slotn=50 ;; esac # not a whole number: 50 (D40-AC-1)
unset SCHED_TEST_SLOT SCHED_TEST_SLOT_FILES
# D42: TEST_TOTAL_ADVISORY=1 makes an over-budget total a warning only. Read once here; the test files must not see it.
advisory=0
[ "${TEST_TOTAL_ADVISORY-}" = 1 ] && advisory=1
unset TEST_TOTAL_ADVISORY
[ "$jobs" -ge 1 ] 2>/dev/null || jobs=1
shard_bad() { echo "runtests.sh: TEST_SHARD '$TEST_SHARD' is not k/n with 1 <= k <= n" >&2; exit 2; }
if [ -n "${TEST_SHARD:-}" ]; then
	case $TEST_SHARD in
	*[!0-9/]* | /* | */ | */*/*) shard_bad ;;
	esac
	case $TEST_SHARD in */*) ;; *) shard_bad ;; esac
	sk=${TEST_SHARD%/*}
	sn=${TEST_SHARD#*/}
	[ "$sk" -ge 1 ] 2>/dev/null && [ "$sn" -ge 1 ] 2>/dev/null && [ "$sk" -le "$sn" ] || shard_bad
	# Decimal, whatever the leading zeros; and the test files must not see TEST_SHARD (a nested runtests.sh would shard again).
	sk=$(expr "$sk" + 0)
	sn=$(expr "$sn" + 0)
	unset TEST_SHARD
	total_files=$#
	keep=0
	pos=0
	# Rotate the argument list once, keeping only the files of this shard.
	while [ "$pos" -lt "$total_files" ]; do
		f=$1
		shift
		if [ $((pos % sn)) -eq $((sk - 1)) ]; then
			set -- "$@" "$f"
			keep=$((keep + 1))
		fi
		pos=$((pos + 1))
	done
	echo "SHARD $sk/$sn: $keep of $total_files files"
fi
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

own=$(sed 's/^.*) //' "/proc/$$/stat" | cut -d' ' -f3)
# marked <n|all>: the pids carrying the mark of file n (or of any file) of this run.
marked() {
	if [ "$1" = all ]; then
		grep -l -a -z -s "^NBRT_$$=" /proc/[0-9]*/environ 2>/dev/null
	else
		grep -l -a -z -x -F -s "NBRT_$$=$1" /proc/[0-9]*/environ 2>/dev/null
	fi | sed 's|^/proc/\([0-9]*\)/environ$|\1|' | grep -vx "$$"
}
# sendsig <signal>: to $_p (pids) and to the process groups $_g, never our own.
sendsig() {
	[ -z "$_p" ] || kill -s "$1" $_p 2>/dev/null
	for _x in $_g; do
		[ "$_x" = "$own" ] || kill -s "$1" -- "-$_x" 2>/dev/null
	done
	return 0
}
# _grp <groups>: true when one of the process groups still has members.
_grp() {
	for _y in $1; do kill -s 0 -- "-$_y" 2>/dev/null && return 0; done
	return 1
}
# reap <n|all>: stops what is left of file n (or of all files): its marked processes and its group. TERM, then
# KILL for what is still there after 3 s; waits only when something was signalled.
reap() {
	_p=$(marked "$1")
	if [ "$1" = all ]; then _g=$(cat "$tmp"/*.pg 2>/dev/null); else _g=$(cat "$tmp/$1.pg" 2>/dev/null); fi
	_h=""
	for _x in $_g; do
		case $_x in '' | *[!0-9]* | 0 | 1) continue ;; esac
		kill -s 0 -- "-$_x" 2>/dev/null && _h="$_h $_x"
	done
	_g=$_h
	[ -n "$_p$_g" ] || return 0
	sendsig TERM
	_i=0
	while [ "$_i" -lt 30 ] && { [ -n "$(marked "$1")" ] || _grp "$_g"; }; do sleep 0.1; _i=$((_i + 1)); done
	_p=$(marked "$1")
	sendsig KILL
}
# On a signal: stop every file started and what it started, then exit non-zero.
interrupted() {
	trap '' INT TERM HUP
	reap all
	for w in $(pgrep -P $$ 2>/dev/null); do kill "$w" 2>/dev/null; done
	exit 130
}
trap interrupted INT TERM HUP

now() { date +%s.%N; }
# over <seconds> <budget>: true when seconds > budget
over() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a > b) }'; }
elapsed() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.2f", b - a }'; }
# large <count>: true when a run of <count> files takes the slot (D40-AC-1): at least SCHED_TEST_SLOT_FILES files
large() { awk -v n="$1" -v t="$slotn" 'BEGIN { if (t + 0 < 1) t = 50; exit !(n + 0 >= t + 0) }'; }
# take_slot: opens the slot on fd 9 and takes its lock; true when the run holds it (D40-AC-2, -3 and -5). A slot that is
# not a regular file is never opened, since a FIFO would block the open. A held slot is waited for by a flock in the
# background, so that the traps run while the run waits; that flock carries a mark, so that the watcher stops it when the
# runner is killed.
take_slot() {
	[ ! -e "$slot" ] || [ -f "$slot" ] || return 1
	[ -e "$slot" ] || { command : >>"$slot"; } 2>/dev/null || return 1
	{ command exec 9<"$slot"; } 2>/dev/null || return 1
	flock -n -x 9 && return 0
	echo "SLOT waiting $slot"
	w0=$(now)
	env "NBRT_$$=slot" flock -x 9 &
	fp=$!
	if wait "$fp"; then
		echo "SLOT taken after $(elapsed "$w0" "$(now)")s"
		return 0
	fi
	exec 9>&-
	return 1
}

# One worker per file; it records its output, status and times, and last of all the .done marker.
work() {
	exec 9>&- # the slot's lock stays with the runner (D40-AC-3): no test file, nor anything it starts, inherits it
	case $(basename "$2") in loop.test.sh) sh=bash ;; *) sh=sh ;; esac
	s=$(now)
	env -u NB_TEST_SHELL "NBRT_$$=$1" setsid -w sh -c 'echo $$ >"$0"; exec "$@"' "$tmp/$1.pg" "$sh" "$2" >"$tmp/$1.out" 2>&1 </dev/null
	echo $? >"$tmp/$1.rc"
	elapsed "$s" "$(now)" >"$tmp/$1.time"
	reap "$1"
	rm -f "$tmp/$1.pg"
	: >"$tmp/$1.done"
}

# The watcher: in a session of its own (started from a subshell so that it is no child of ours, and `wait` below
# does not wait for it), with no stdio of ours. When the runner is gone (also killed with KILL) it stops every
# marked process of the run and removes the scratch folder; it ends with the run.
(
	cd / || exit 1
	setsid sh -c '
		rp=$1 t=$2
		alive() { [ -e "/proc/$rp/stat" ] && ! sed "s/^.*) //" "/proc/$rp/stat" | grep -q "^[ZX]"; }
		pids() { grep -l -a -z -s "^NBRT_$rp=" /proc/[0-9]*/environ 2>/dev/null | sed "s|^/proc/\([0-9]*\)/environ\$|\1|" | grep -vx "$$"; }
		while alive; do sleep 1; done
		p=$(pids)
		if [ -n "$p" ]; then
			kill -s TERM $p 2>/dev/null
			i=0
			while [ "$i" -lt 15 ] && [ -n "$(pids)" ]; do sleep 0.2; i=$((i + 1)); done
			p=$(pids)
			[ -z "$p" ] || kill -s KILL $p 2>/dev/null
		fi
		case $t in /?*) [ ! -d "$t" ] || rm -rf "$t" ;; esac
	' watch "$$" "$tmp" 9>&- </dev/null >/dev/null 2>&1 &
)

# The top-folder check (D36-AC-1): $watched lists, one per line, .git and the files Git tracks directly in the top folder
# of a checkout that exist now; it stays empty in any other folder. there <entry>: the entry exists (a file, a folder or
# a symbolic link, dangling or not).
there() { [ -e "$1" ] || [ -h "$1" ]; }
_nl='
'
watched=
if top=$(git rev-parse --show-toplevel 2>/dev/null) && [ "$top" = "$(pwd -P)" ]; then
	_all=$(printf '%s\n' .git; git -c core.quotePath=false ls-files 2>/dev/null | grep -v /)
	while IFS= read -r _e; do
		if [ -n "$_e" ] && there "$_e"; then watched=$watched$_e$_nl; fi
	done <<EOF
$_all
EOF
fi
# gone: sets $_gone to the watched entries that are gone, which are watched no more; true when there are some.
gone() {
	_gone= _keep=
	while IFS= read -r _e; do
		[ -n "$_e" ] || continue
		if there "$_e"; then _keep=$_keep$_e$_nl; else _gone="$_gone $_e"; fi
	done <<EOF
$watched
EOF
	watched=$_keep
	[ -n "$_gone" ]
}

n=$#
# A large run takes the slot before its first file (D40-AC-2): TOTAL and the budgets start after the wait for it.
if [ -n "$slot" ] && large "$n"; then
	take_slot || echo "SLOT unavailable $slot"
fi
start=$(now)
failed=0
slow=0
lost=0
next=1 # next file to start
shown=0
running=""
while [ "$shown" -lt "$n" ]; do
	if [ "$next" -le "$n" ] && [ "$(echo $running | wc -w)" -lt "$jobs" ]; then
		eval "f=\${$next}"
		work "$next" "$f" &
		running="$running $next"
		next=$((next + 1))
		continue
	fi
	progressed=0
	for i in $running; do
		[ -e "$tmp/$i.done" ] || continue
		eval "f=\${$i}"
		cat "$tmp/$i.out"
		t=$(cat "$tmp/$i.time")
		echo "TIME $t $f"
		if [ "$(cat "$tmp/$i.rc")" -ne 0 ]; then failed=1; echo "FAILED $f"; fi
		if over "$t" "$fbudget"; then echo "SLOW: $f took ${t}s, budget ${fbudget}s"; slow=1; fi
		running=$(echo $running | tr ' ' '\n' | grep -vx "$i" | tr '\n' ' ')
		if gone; then
			_rest=
			for _k in $running; do eval "_g=\${$_k}"; _rest="$_rest $_g"; done
			printf 'LOST missing:%s; ended: %s; started and not yet reported:%s\n' "$_gone" "$f" "${_rest:- none}"
			lost=1
		fi
		shown=$((shown + 1))
		progressed=1
	done
	[ "$progressed" = 1 ] || sleep 0.1
done
wait
exec 9>&- # the slot, if this run held it, ends with its files (D40-AC-3)
total=$(elapsed "$start" "$(now)")
if over "$total" "$tbudget"; then
	echo "SLOW: total took ${total}s, budget ${tbudget}s"
	if [ "$advisory" = 1 ]; then echo "::warning::total took ${total}s, budget ${tbudget}s"; else slow=1; fi
fi
echo "TOTAL $total"
[ "$failed" -eq 0 ] || exit 1
[ "$enforce" != 1 ] || [ "$slow" -eq 0 ] || exit 1
[ "$lost" -eq 0 ] || exit 1
exit 0
