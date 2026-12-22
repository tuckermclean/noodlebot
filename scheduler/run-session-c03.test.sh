#!/bin/sh
# C03-AC-6: run-session.sh fills the role-run record (change 5). With the fake harness (SCHED_HARNESS=fake, a script of
# events: a start event and five dispatches, testdata/role-runs/one/events.jsonl) and a worktree holding
# out/node/C03/role-runs.jsonl (the same fixture's), the stage that ended the record stage and comes before session.rc runs
# SCHED_FILL_CMD (default `python3 -I <scheduler>/role_runs.py fill`) with <worktree> <state-dir> --repo <owner/name>
# appended (NOODLEBOT_FORGE_REPO), under SCHED_FILL_TIMEOUT whole seconds (default 60; empty or not a number: the default).
# A failure or a timeout is one stderr line about the fill; the session's exit code and session.rc stay the session's own.
# A worktree with no out/*/*/role-runs.jsonl runs no fill at all. Cases (each in its own scratch folder, run together):
#   a  default fill, session exit 0     b  stand-in that records its arguments and whether session.rc exists
#   c  stand-in exits 1, timeout 2, session exit 3     d  stand-in sleeps 20, timeout 2, session exit 3
#   e  no role-run file, failing stand-in set          f, g  timeout empty / "abc": a 3 s stand-in is not cut off
# RUN_SESSION overrides the script under test (a copy of scheduler/ with the stage added). Scratch under $tmp.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/role-runs/one
RUN_SESSION=${RUN_SESSION:-$src/run-session.sh}
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CLAUDE_CONFIG_DIR TMUX
REPO=acme/widgets

# mk <case> [norunfile]: $c/wt (with the role-run fixture, unless "norunfile": then an empty out/node/C03), $c/home, the
# state dir $c/root/state/widgets/node/C03 and the ledger path $c/root/state/widgets/role-runs.jsonl
mk() {
	c=$tmp/$1; wt=$c/wt; st=$c/root/state/widgets/node/C03
	mkdir -p "$wt/out/node/C03" "$c/home" "$st" || exit 1
	[ "${2:-}" = norunfile ] || cp "$fx/role-runs.jsonl" "$wt/out/node/C03/role-runs.jsonl"
}
# standin <case> <body>: $c/standin.sh, silent; its own folder $c gets what the body records
standin() { printf '#!/bin/sh\nrec=%s\n%s\n' "$tmp/$1" "$2" >"$tmp/$1/standin.sh"; chmod +x "$tmp/$1/standin.sh"; }
# rs <case> VAR=value...: one session, the fake harness; stdout/stderr/exit code/duration in $c
rs() {
	c=$tmp/$1; shift
	(
		t0=$(date +%s%N)
		env HOME="$c/home" SCHED_HARNESS=fake FAKE_HARNESS_SCRIPT="$fx/events.jsonl" NOODLEBOT_FORGE_REPO=$REPO "$@" \
			bash "$RUN_SESSION" "$c/wt" "$c/root/state/widgets/node/C03" "/node C03" >"$c/out" 2>"$c/err"
		echo $? >"$c/exit"
		echo $((($(date +%s%N) - t0) / 1000000)) >"$c/ms"
	)
}
nfill() { grep -ci 'fill' "$1/err"; }   # stderr lines about the fill

# --- set-up: the cases run together
mk a; mk b; mk c; mk d; mk e norunfile; mk f; mk g
standin b 'if [ -e "$2/session.rc" ]; then echo rc=exists; else echo rc=absent; fi >"$rec/rec"; echo "args=$1|$2|$3|$4|$#" >>"$rec/rec"'
standin c 'echo ran >"$rec/ran"; exit 1'
standin d 'echo ran >"$rec/ran"; exec sleep 20'
standin e 'echo ran >"$rec/ran"; exit 1'
standin f 'sleep 3; echo done >"$rec/done"'
standin g 'sleep 3; echo done >"$rec/done"'
rs a &
rs b SCHED_FILL_CMD="$tmp/b/standin.sh" &
rs c FAKE_HARNESS_RC=3 SCHED_FILL_CMD="$tmp/c/standin.sh" SCHED_FILL_TIMEOUT=2 &
rs d FAKE_HARNESS_RC=3 SCHED_FILL_CMD="$tmp/d/standin.sh" SCHED_FILL_TIMEOUT=2 &
rs e SCHED_FILL_CMD="$tmp/e/standin.sh" SCHED_FILL_TIMEOUT=2 &
rs f SCHED_FILL_CMD="$tmp/f/standin.sh" SCHED_FILL_TIMEOUT= &
rs g SCHED_FILL_CMD="$tmp/g/standin.sh" SCHED_FILL_TIMEOUT=abc &
wait

# --- a: the default fill
a=$tmp/a; ledger=$a/root/state/widgets/role-runs.jsonl
[ "$(cat "$a/exit" 2>/dev/null)" = 0 ] && [ "$(cat "$a/root/state/widgets/node/C03/session.rc" 2>/dev/null)" = 0 ] \
	&& pass "C03-AC-6 default fill: the session runs to its end, exit 0, session.rc 0" || fail "C03-AC-6 default fill: the session runs to its end, exit 0, session.rc 0"
n=$(grep -cE '"session": ?"sess-one"' "$a/wt/out/node/C03/role-runs.jsonl" 2>/dev/null)
[ "$n" = 6 ] && pass "C03-AC-6 default fill: the worktree's role-runs.jsonl is filled (its six lines carry the session)" \
	|| fail "C03-AC-6 default fill: the worktree's role-runs.jsonl is filled (its six lines carry the session: $n)"
grep -q 'sess-one' "$ledger" 2>/dev/null && pass "C03-AC-6 default fill: the repository's ledger (<state>/<repo>/role-runs.jsonl) holds the session's lines" \
	|| fail "C03-AC-6 default fill: the repository's ledger (<state>/<repo>/role-runs.jsonl) holds the session's lines"
[ "$(nfill "$a")" = 0 ] && pass "C03-AC-6 default fill: no stderr line about the fill" || fail "C03-AC-6 default fill: no stderr line about the fill"

# --- b: ordering and arguments
b=$tmp/b
[ "$(sed -n 1p "$b/rec" 2>/dev/null)" = rc=absent ] && pass "C03-AC-6 the fill runs before session.rc exists" || fail "C03-AC-6 the fill runs before session.rc exists (got: $(sed -n 1p "$b/rec" 2>/dev/null))"
[ "$(sed -n 2p "$b/rec" 2>/dev/null)" = "args=$b/wt|$b/root/state/widgets/node/C03|--repo|$REPO|4" ] \
	&& pass "C03-AC-6 SCHED_FILL_CMD gets <worktree> <state-dir> --repo <owner/name>" \
	|| fail "C03-AC-6 SCHED_FILL_CMD gets <worktree> <state-dir> --repo <owner/name> (got: $(sed -n 2p "$b/rec" 2>/dev/null))"
[ -s "$b/rec" ] && [ "$(cat "$b/root/state/widgets/node/C03/session.rc" 2>/dev/null)" = 0 ] && [ "$(nfill "$b")" = 0 ] \
	&& pass "C03-AC-6 a stand-in that succeeds: it ran, session.rc written, no stderr line about the fill" \
	|| fail "C03-AC-6 a stand-in that succeeds: it ran, session.rc written, no stderr line about the fill"

# --- c, d: a failure and a timeout
for k in c d; do
	x=$tmp/$k; case $k in c) what="a stand-in that fails" ;; d) what="a stand-in that sleeps past SCHED_FILL_TIMEOUT" ;; esac
	[ "$(cat "$x/ran" 2>/dev/null)" = ran ] && [ "$(nfill "$x")" = 1 ] \
		&& pass "C03-AC-6 $what: the fill ran and stderr has exactly one line about it" \
		|| fail "C03-AC-6 $what: the fill ran and stderr has exactly one line about it (ran: $(cat "$x/ran" 2>/dev/null), fill lines: $(nfill "$x"))"
	[ "$(cat "$x/root/state/widgets/node/C03/session.rc" 2>/dev/null)" = 3 ] && [ "$(cat "$x/exit" 2>/dev/null)" = 3 ] \
		&& pass "C03-AC-6 $what: session.rc and run-session.sh's exit code are the session's own (3)" \
		|| fail "C03-AC-6 $what: session.rc and run-session.sh's exit code are the session's own (3): rc $(cat "$x/root/state/widgets/node/C03/session.rc" 2>/dev/null), exit $(cat "$x/exit" 2>/dev/null)"
done
ms=$(cat "$tmp/d/ms" 2>/dev/null)
[ -n "$ms" ] && [ "$ms" -le 12000 ] && [ "$(cat "$tmp/d/ran" 2>/dev/null)" = ran ] \
	&& pass "C03-AC-6 a stand-in that sleeps past the timeout: the run ends within the timeout (2 s) plus 10 s ($ms ms)" \
	|| fail "C03-AC-6 a stand-in that sleeps past the timeout: the run ends within the timeout (2 s) plus 10 s (ran: $(cat "$tmp/d/ran" 2>/dev/null), ms: ${ms:-none})"

# --- e: no role-run file
e=$tmp/e
[ ! -e "$e/ran" ] && [ ! -e "$e/root/state/widgets/role-runs.jsonl" ] && [ "$(nfill "$e")" = 0 ] \
	&& [ "$(cat "$e/root/state/widgets/node/C03/session.rc" 2>/dev/null)" = 0 ] \
	&& pass "C03-AC-6 no role-run file: the failing stand-in is not run, no ledger, no stderr line about the fill, session.rc as usual" \
	|| fail "C03-AC-6 no role-run file: the failing stand-in is not run, no ledger, no stderr line about the fill, session.rc as usual"

# --- f, g: an empty and a non-numeric SCHED_FILL_TIMEOUT give the default (60 s): a 3 s stand-in completes, uncut
for k in f g; do
	x=$tmp/$k; case $k in f) what="an empty" ;; g) what="a non-numeric" ;; esac
	[ "$(cat "$x/done" 2>/dev/null)" = done ] && [ "$(nfill "$x")" = 0 ] \
		&& [ "$(cat "$x/root/state/widgets/node/C03/session.rc" 2>/dev/null)" = 0 ] \
		&& pass "C03-AC-6 $what SCHED_FILL_TIMEOUT gives the default: a 3 s stand-in completes, no stderr line" \
		|| fail "C03-AC-6 $what SCHED_FILL_TIMEOUT gives the default: a 3 s stand-in completes, no stderr line (done: $(cat "$x/done" 2>/dev/null), fill lines: $(nfill "$x"))"
done

[ "$fails" = 0 ] || exit 1
