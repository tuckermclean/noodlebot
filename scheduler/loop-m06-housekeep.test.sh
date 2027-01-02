#!/bin/bash
# M06-AC-5, the loops' background housekeeping run: two loops (o/ka and o/kb) under ONE runtime root, with
# ~/.config/noodlebot/housekeeping present, no hold and no ready unit (so no session runs under the runtime root and the
# image step may run), SCHED_HOUSEKEEP_EVERY longer than the test, and a fake podman whose `image prune --force` waits for
# a file the test writes: the prune is called once in all (the loops start disk.py housekeep, one of them takes its lock);
# while it waits both loops' heartbeats advance (a tick does not wait for it); when it has ended exactly one loop's status
# log has the one `housekeeping:` line. And a disk.py that is missing (K2) or that fails (K3) is one status-log line and
# holds nothing (the ready node A01 starts). Part of the end-to-end tests of scheduler/loop.sh: its own fixture (fake df,
# gh, claude and podman), modelled on loop-m06-hold.test.sh; the cases are loops started at once in scratch folders under
# $tmp/M06 (a folder named M06). Every wait is for a loop tick, a file or a status line, with a give-up bound.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
# The settings and runtime variables of a session (or a caller's shell) do not reach the loops: each loop gets its own.
unset TMUX USAGE_7D_MARGIN USAGE_7D_PACE NOODLEBOT_DATA NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_FORGE_TOKEN_SCRIPT \
	NOODLEBOT_VERSION SCHED_HARNESS SCHED_PROFILE SCHED_UNITS SCHED_SITE SCHED_THROTTLE SCHED_DISK_MIN_GB SCHED_HOUSEKEEP_EVERY \
	SCHED_BUILD_TMP SCHED_MAX SCHED_MACHINE_MAX SCHED_SCOPE_ISSUES SCHED_START_GAP SCHED_STARVE
m6=$(cd "$tmp" && pwd -P)/M06 && mkdir -p "$m6/c" "$m6/nb/scheduler" "$m6/nb/plugin" || exit 1
# The loops' scheduler: a copy of this checkout's scheduler files (not the tests), its usage reading always open.
for f in "$src"/*; do case $f in *.test.sh) ;; *) [ -f "$f" ] && cp "$f" "$m6/nb/scheduler/" ;; esac; done
for d in harnesses forges; do [ -d "$src/$d" ] && cp -R "$src/$d" "$m6/nb/scheduler/"; done
printf '#!/usr/bin/env python3\nprint("open: test opens")\n' >"$m6/nb/scheduler/usage.py"
mkdir "$m6/proc" && sed -i 's|default="/proc"|default="'"$m6"'/proc"|' "$m6/nb/scheduler/disk.py" || exit 1
# K2's scheduler has no disk.py; K3's has a disk.py that prints one line to stderr and exits 1 for every subcommand.
mkdir -p "$m6/nb2" "$m6/nb3" && cp -R "$m6/nb/scheduler" "$m6/nb2/scheduler" && cp -R "$m6/nb/scheduler" "$m6/nb3/scheduler" &&
	rm -f "$m6/nb2/scheduler/disk.py" || exit 1
printf '#!/usr/bin/env python3\nimport sys\nsys.stderr.write("stub: the disk reading broke\\n")\nsys.exit(1)\n' >"$m6/nb3/scheduler/disk.py"

# m6_case <name> <housekeeping yes|no> <free KiB> <node IDs...>: the case's HOME (fake token and oauth files, and the
# housekeeping file when yes), its fakes (gh, df, claude, podman), its remote with the graph, and its clone under its own
# runtime root. No issue is labelled (no triage). The graph is pushed from the case's work clone; the loop reads it.
m6_graph() { echo 'nodes:'; for id in "$@"; do echo "  - {id: $id, name: n-$id, deps: []}"; done; }
m6_case() {
	local n=$1 c=$m6/c/$1
	mkdir -p "$c/home/.config/noodlebot" "$c/bin" "$c/data/repos" || return 1
	printf '#!/bin/sh\necho fake-token\n' >"$c/home/.config/noodlebot/token" && chmod +x "$c/home/.config/noodlebot/token"
	echo fake-oauth >"$c/home/.config/noodlebot/oauth-token"
	[ "$2" = yes ] && : >"$c/home/.config/noodlebot/housekeeping"
	echo "$3" >"$c/df.kib"
	echo '[]' >"$c/issues.json"
	shift 3
	git init -q -b main "$c/work" && mkdir -p "$c/work/docs" || return 1
	if [ "$#" = 0 ]; then echo 'nodes: []' >"$c/work/docs/graph.yaml"; else m6_graph "$@" >"$c/work/docs/graph.yaml"; fi
	git -C "$c/work" add -A && git -C "$c/work" -c user.name=t -c user.email=t@t commit -q -m init || return 1
	git clone -q --bare "$c/work" "$c/remote.git" && git clone -q "$c/remote.git" "$c/data/repos/$n" || return 1
	sed "s|@C@|$c|" >"$c/bin/gh" <<'EOF2'
#!/bin/sh
# no pull requests; the issues labelled noodlebot are $C/issues.json (none here)
C=@C@
case " $* " in
*" --state "*) exit 0 ;;
*"/issues?labels=noodlebot"*) cat "$C/issues.json" ;;
*"/events"*) echo '[{"event": "labeled", "label": {"name": "noodlebot"}, "actor": {"login": "o"}}]' ;;
*"/labels"*) cat >/dev/null; echo '{}' ;;
esac
exit 0
EOF2
	sed "s|@C@|$c|" >"$c/bin/df" <<'EOF2'
#!/bin/sh
# the Available column (KiB) is $C/df.kib: the free space of the runtime root's filesystem
C=@C@
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf 'fake-fs 100000000 50000000 %s 50%% %s\n' "$(cat "$C/df.kib")" "$2"
exit 0
EOF2
	sed "s|@C@|$c|" >"$c/bin/claude" <<'EOF2'
#!/bin/sh
# each run is logged to $C/claude.log ("fresh <unit> <dir>"), and lasts until $C/end
C=@C@
prompt=$2
case $prompt in
"/noodlebot:node "*) unit=${prompt##* } ;;
*) unit=other ;;
esac
echo "fresh $unit $(pwd -P)" >>"$C/claude.log"
while [ ! -e "$C/end" ]; do sleep 0.2; done
exit 0
EOF2
	sed "s|@C@|$c|" >"$c/bin/podman" <<'EOF2'
#!/bin/sh
# every call is recorded; `image prune --force` waits for $C/prune.go (or $C/end), `images --format json` prints no image
C=@C@
echo "$*" >>"$C/podman.log"
case "$*" in
"image prune --force") while [ ! -e "$C/prune.go" ] && [ ! -e "$C/end" ]; do sleep 0.2; done ;;
"images --format json") echo '[]' ;;
esac
exit 0
EOF2
	chmod +x "$c/bin/gh" "$c/bin/df" "$c/bin/claude" "$c/bin/podman"
}
# k_loop <case> <scheduler's folder> <SCHED_BUILD_TMP>: the case's loop (o/<case>) in the background, at the case's HOME,
# runtime root and PATH (its fakes first); the disk threshold is 5 GB, the housekeeping period longer than the test, the
# tick 1 s, no ramp and no throttle. The prelude stops it on exit.
k_loop() {
	local c=$m6/c/$1
	mkdir -p "$3"
	HOME=$c/home NOODLEBOT_DATA=$c/data PATH=$c/bin:$PATH SCHED_RAMP=0 SCHED_THROTTLE=0 SCHED_DISK_MIN_GB=5 \
		SCHED_HOUSEKEEP_EVERY=86400 SCHED_BUILD_TMP=$3 SCHED_START_GAP=1 PICKUP=0 SCHED_REPORT=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		fixture_start bash "$2/scheduler/loop.sh" "o/$1" >>"$c/loop.out" 2>&1 &
	pids+=("$!")
}
m6_log() { echo "$m6/c/$1/data/state/$1/status.log"; }
# m6_n <case> <regex>: how many status-log lines of that case match (case-insensitive); m6_has: at least one does
m6_n() { local k; k=$(grep -ciE -- "$2" "$(m6_log "$1")" 2>/dev/null); echo "${k:-0}"; }
m6_has() { [ "$(m6_n "$1" "$2")" -gt 0 ]; }
m6_ran() { grep -qE "^fresh $2 " "$m6/c/$1/claude.log" 2>/dev/null; }
m6ok() {
	local name=$1 c=$2; shift 2
	if "$@"; then pass "$name"; else fail "$name"; echo "      $c status.log, last lines:"; tail -n 3 "$(m6_log "$c")" 2>/dev/null | cut -c1-200 | sed 's/^/      /'; fi
}
m6skip() { fail "$1: not reached ($2)"; }

# K1: two loops, one runtime root ($m6/c/ka/data; kb's data folder is a link to it, and kb's podman is ka's, so there is one
# podman.log).
k1=$m6/c/ka
k1_prunes() { local n; n=$(grep -cxF 'image prune --force' "$k1/podman.log" 2>/dev/null); echo "${n:-0}"; }
k1_prune_called() { [ "$(k1_prunes)" -ge 1 ]; }
k1_line_in_a_log() { m6_has ka 'housekeeping:' || m6_has kb 'housekeeping:'; }
k1_one_log_has_one() {
	local a b; a=$(m6_n ka 'housekeeping:'); b=$(m6_n kb 'housekeeping:')
	{ [ "$a" = 1 ] && [ "$b" = 0 ]; } || { [ "$a" = 0 ] && [ "$b" = 1 ]; }
}
k1_flow() {
	local sa=$k1/data/state/ka sb=$k1/data/state/kb called=0
	m6ok "M06-AC-5 (setup): both loops tick (their heartbeat files exist)" ka wait_until 12 test -e "$sa/heartbeat" -a -e "$sb/heartbeat"
	m6ok "M06-AC-5 (setup): the fake df is reached (disk.json is written under the runtime root)" ka wait_until 8 test -s "$k1/data/state/disk.json"
	m6ok "M06-AC-5 (setup): no hold (the free space is above the threshold)" ka test "$(m6_n ka 'hold.*engag')" = 0
	wait_until 15 k1_prune_called && called=1
	m6ok "M06-AC-5: the loops start the housekeeping run: podman image prune --force is called" ka test "$called" = 1
	if [ "$called" = 1 ]; then
		m6ok "M06-AC-5: while the prune waits, loop ka's heartbeat advances (2 ticks)" ka wait_ticks 2 "$sa"
		m6ok "M06-AC-5: while the prune waits, loop kb's heartbeat advances (2 ticks)" kb wait_ticks 2 "$sb"
		m6ok "M06-AC-5: while the prune waits, no status log has the housekeeping line yet" ka test "$(( $(m6_n ka 'housekeeping:') + $(m6_n kb 'housekeeping:') ))" = 0
		: >"$k1/prune.go"
		wait_until 15 k1_line_in_a_log
	else
		m6skip "M06-AC-5: the heartbeats while the prune waits" "the prune was not called"
		: >"$k1/prune.go"
	fi
	m6ok "M06-AC-5: when the run has ended one status log has a housekeeping: line" ka k1_line_in_a_log
	wait_ticks 3 "$sa"; wait_ticks 3 "$sb"
	m6ok "M06-AC-5: the prune ran once in all (one image prune --force line in podman.log, 3 ticks later)" ka test "$(k1_prunes)" = 1
	m6ok "M06-AC-5: exactly one loop's status log has the housekeeping: line, and exactly one" ka k1_one_log_has_one
	: >"$k1/end"
}

# K2 and K3: one loop each, the file present, free space above the threshold, one ready node A01.
kfail_flow() {
	local c=$1 w=$2 sd=$m6/c/$1/data/state/$1 ran=0
	wait_until 15 m6_ran "$c" A01 && ran=1
	m6ok "M06-AC-5 ($w): the ready node A01 starts (a disk.py that $w holds nothing)" "$c" test "$ran" = 1
	wait_ticks 4 "$sd"
	m6ok "M06-AC-5 ($w): exactly one status-log line is about disk or housekeeping" "$c" test "$(m6_n "$c" 'disk|housekeep')" = 1
	m6ok "M06-AC-5 ($w): that line names a failure" "$c" test "$(grep -iE 'disk|housekeep' "$(m6_log "$c")" 2>/dev/null | grep -ciE 'fail')" = 1
	m6ok "M06-AC-5 ($w): no disk hold engaged" "$c" test "$(m6_n "$c" 'hold.*engag')" = 0
	: >"$m6/c/$c/end"
}
k2_flow() { kfail_flow k2 "is missing"; }
k3_flow() { kfail_flow k3 "fails"; }

# The cases: the loops are started here, at once; each case's checks run in a process of their own, so that the waits
# overlap and the file takes about as long as its longest case.
m6_case ka yes 20000000 && m6_case kb yes 20000000 && m6_case k2 yes 20000000 A01 && m6_case k3 yes 20000000 A01 || exit 1
mv "$m6/c/kb/data/repos/kb" "$m6/c/ka/data/repos/kb" && rm -r "$m6/c/kb/data" && ln -s "$m6/c/ka/data" "$m6/c/kb/data" &&
	rm "$m6/c/kb/bin/podman" && ln -s "$m6/c/ka/bin/podman" "$m6/c/kb/bin/podman" || exit 1
k_loop ka "$m6/nb" "$m6/c/ka/build"
k_loop kb "$m6/nb" "$m6/c/ka/build"
k_loop k2 "$m6/nb2" "$m6/c/k2/build"
k_loop k3 "$m6/nb3" "$m6/c/k3/build"
flows=()
for c in k1 k2 k3; do
	( "${c}_flow" ) >"$m6/c/$c.result" 2>&1 &
	flows+=("$!")
done
wait "${flows[@]}"
for c in k1 k2 k3; do
	cat "$m6/c/$c.result"
	n=$(grep -c '^FAIL' "$m6/c/$c.result" 2>/dev/null); fails=$((fails + ${n:-0}))
done

loop_end
