#!/bin/bash
# M06-AC-4, the resume under the hold: with ~/.config/noodlebot/housekeeping present and the free space of the runtime root
# below SCHED_DISK_MIN_GB, a node session idle at the usage limit (its usage reading names a reset more than two minutes
# past) is resumed (claude --resume in its worktree), and the ready node does not start, with the start queue
# (SCHED_RAMP=1) and without it (SCHED_RAMP=0). Part of the end-to-end tests of scheduler/loop.sh: its own fixture (fake
# df, gh, claude and podman); the two cases are two loops, started at once, in scratch folders under $tmp/M06. The pickup
# step is off here (PICKUP=0: not under test). Every wait is for a loop tick or a status line, with a give-up bound.
# A01 starts while the free space is above the threshold; the free space then drops (the hold engages with A01 running),
# B01 becomes ready on the remote, and A01 reads its usage limit.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
# The settings and runtime variables of a session (or a caller's shell) do not reach the loops: each loop gets its own.
unset TMUX USAGE_7D_MARGIN USAGE_7D_PACE NOODLEBOT_DATA NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_FORGE_TOKEN_SCRIPT \
	NOODLEBOT_VERSION SCHED_HARNESS SCHED_PROFILE SCHED_UNITS SCHED_SITE SCHED_THROTTLE SCHED_DISK_MIN_GB SCHED_HOUSEKEEP_EVERY \
	SCHED_BUILD_TMP SCHED_MAX SCHED_MACHINE_MAX SCHED_SCOPE_ISSUES SCHED_START_GAP SCHED_STARVE
m6=$(cd "$tmp" && pwd -P)/M06 && mkdir -p "$m6/c" "$m6/nb/scheduler" "$m6/nb/plugin" || exit 1
# slice 3's background housekeeping run clears old buildah folders: keep it off the real /var/tmp
mkdir -p "$m6/buildtmp" && export SCHED_BUILD_TMP=$m6/buildtmp || exit 1
# The loops' scheduler: a copy of this checkout's scheduler files (not the tests), its usage reading always open.
for f in "$src"/*; do case $f in *.test.sh) ;; *) [ -f "$f" ] && cp "$f" "$m6/nb/scheduler/" ;; esac; done
for d in harnesses forges; do [ -d "$src/$d" ] && cp -R "$src/$d" "$m6/nb/scheduler/"; done
printf '#!/usr/bin/env python3\nprint("open: test opens")\n' >"$m6/nb/scheduler/usage.py"

# m6_graph <node IDs...>: a graph of nodes with no dependencies.
m6_graph() { echo 'nodes:'; for id in "$@"; do echo "  - {id: $id, name: n-$id, deps: []}"; done; }
# m6_graph_push <case> <node IDs...>: the case's remote gets that graph on main (the loop reads it on its next tick).
m6_graph_push() {
	local c=$1 w; w=$m6/c/$1/work; shift
	m6_graph "$@" >"$w/docs/graph.yaml" && git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m "graph" &&
		git -C "$w" push -q "$m6/c/$c/remote.git" HEAD:main
}
# m6_remote_has <case> <ID>: the case's remote's main has that node in its graph
m6_remote_has() { git -C "$m6/c/$1/remote.git" show main:docs/graph.yaml 2>/dev/null | grep -q "id: $2,"; }
# m6_case <name> <housekeeping yes|no> <free KiB> <node IDs...>: the case's HOME (fake token and oauth files, and the
# housekeeping file when yes), its fakes (gh, df, claude, podman), its remote with the graph, and its clone under its own
# runtime root.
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
	m6_graph "$@" >"$c/work/docs/graph.yaml"
	git -C "$c/work" add -A && git -C "$c/work" -c user.name=t -c user.email=t@t commit -q -m init || return 1
	git clone -q --bare "$c/work" "$c/remote.git" && git clone -q "$c/remote.git" "$c/data/repos/$n" || return 1
	# the fakes: @C@ becomes the case's folder
	sed "s|@C@|$c|" >"$c/bin/gh" <<'EOF2'
#!/bin/sh
# no pull requests and no labelled issues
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
# each run is logged to $C/claude.log: "fresh <unit> <dir>" or "resume <unit> <dir>". A unit with $C/idle.<unit> writes a
# usage-limit reading (its reset 300 s past) once $C/limit.go exists, and then stays idle. Every run lasts until $C/end.
C=@C@
prompt=$2 resume= prev=
for a in "$@"; do
	case $prev in --resume) resume=$a ;; esac
	prev=$a
done
dir=$(pwd -P)
if [ -n "$resume" ]; then
	echo "resume $(basename "$dir") $dir" >>"$C/claude.log"
else
	case $prompt in
	"/noodlebot:triage "*) unit=t${prompt##* } ;;
	"/noodlebot:node "*) unit=${prompt##* } ;;
	*) unit=other ;;
	esac
	echo "fresh $unit $dir" >>"$C/claude.log"
	if [ -e "$C/idle.$unit" ]; then
		printf '{"type":"system","subtype":"init","session_id":"sid-%s"}\n' "$unit"
		while [ ! -e "$C/limit.go" ] && [ ! -e "$C/end" ]; do sleep 0.2; done
		printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour"}}\n' "$(( $(date +%s) - 300 ))"
	fi
fi
while [ ! -e "$C/end" ]; do sleep 0.2; done
exit 0
EOF2
	sed "s|@C@|$c|" >"$c/bin/podman" <<'EOF2'
#!/bin/sh
# every call is recorded: no podman may be called without the housekeeping file
echo "$*" >>"@C@/podman.log"
exit 0
EOF2
	chmod +x "$c/bin/gh" "$c/bin/df" "$c/bin/claude" "$c/bin/podman"
}
# m6_loop <name> <SCHED_RAMP>: the case's loop (o/<name>) in the background, at the case's HOME, runtime root and PATH
# (its fakes first); the hold's threshold is 5 GB, the throttle on (the usage reading is open) and the tick 1 s.
m6_loop() {
	local c=$m6/c/$1
	HOME=$c/home NOODLEBOT_DATA=$c/data PATH=$c/bin:$PATH SCHED_RAMP=$2 SCHED_THROTTLE=1 SCHED_DISK_MIN_GB=5 \
		SCHED_START_GAP=1 PICKUP=0 SCHED_REPORT=0 SCHED_TICK=1 SCHED_POLL=0.2 fixture_start bash "$m6/nb/scheduler/loop.sh" "o/$1" \
		>>"$c/loop.out" 2>&1 &
	pids+=("$!")
}
m6_log() { echo "$m6/c/$1/data/state/$1/status.log"; }
# m6_has <case> <regex>: a status-log line of that case matches (case-insensitive)
m6_has() { grep -qiE -- "$2" "$(m6_log "$1")" 2>/dev/null; }
# m6_ran <case> <unit>...: a fresh run of each unit is in the case's records; m6_none: no fresh run of any of them
m6_ran() { local c=$1 u; shift; for u in "$@"; do grep -qE "^fresh $u " "$m6/c/$c/claude.log" 2>/dev/null || return 1; done; }
m6_none() { local c=$1 u; shift; for u in "$@"; do grep -qE "^fresh $u " "$m6/c/$c/claude.log" 2>/dev/null && return 1; done; return 0; }
# m6_resumed <case> <unit>: a resumed run of the unit ran in its worktree (claude --resume, its cwd)
m6_resumed() {
	local c=$1 u=$2 d
	d=$(cd "$m6/c/$c/data/worktrees/$c/$u" 2>/dev/null && pwd -P) || return 1
	grep -qxF "resume $u $d" "$m6/c/$c/claude.log" 2>/dev/null
}
# m6_running <case> <unit>: the unit's session is alive and nothing stopped it (no session.rc)
m6_running() {
	local d p; d=$m6/c/$1/data/state/$1/node/$2
	p=$(cat "$d/session.pid" 2>/dev/null)
	[ -n "$p" ] && kill -0 "$p" 2>/dev/null && [ ! -e "$d/session.rc" ]
}
m6_set_free() { echo "$2" >"$m6/c/$1/df.kib"; }
# m6ok <name> <case> <command...>: PASS when the command succeeds; a FAIL shows the case's last status-log lines
m6ok() {
	local name=$1 c=$2; shift 2
	if "$@"; then pass "$name"; else fail "$name"; echo "      $c status.log, last lines:"; tail -n 3 "$(m6_log "$c")" 2>/dev/null | cut -c1-200 | sed 's/^/      /'; fi
}
m6skip() { fail "$1: not reached ($2)"; }

# rs_flow <case>: the idle session A01 is resumed under the hold and the ready node B01 does not start (the case rs1 has the
# start queue, SCHED_RAMP=1; rs0 has none, SCHED_RAMP=0).
rs_flow() {
	local c=$1 sd=$m6/c/$1/data/state/$1 w=$m6/c/$1 started=0
	wait_until 12 m6_ran "$c" A01 && started=1
	m6ok "M06-AC-4 (setup): the node A01 starts while the free space is above the threshold" "$c" test "$started" = 1
	if [ "$started" != 1 ]; then
		m6skip "M06-AC-4: the idle session is resumed under the hold" "A01 did not start"
		: >"$w/end"
		return
	fi
	m6_set_free "$c" 1000000
	m6_graph_push "$c" A01 B01
	m6ok "M06-AC-4 (setup): B01 is ready on the remote (its start would be the loop's own)" "$c" m6_remote_has "$c" B01
	wait_ticks 2 "$sd"
	m6ok "M06-AC-4 (setup): the disk hold engages below the threshold" "$c" m6_has "$c" 'hold.*engag'
	m6ok "M06-AC-4: while the hold holds, the ready node B01 does not start" "$c" m6_none "$c" B01
	: >"$w/limit.go"
	m6ok "M06-AC-4: the idle session A01 is resumed under the hold: claude --resume in its worktree" "$c" wait_until 15 m6_resumed "$c" A01
	m6ok "M06-AC-4: one status-log line names the resume of A01" "$c" wait_until 8 m6_has "$c" 'resum.*A01'
	wait_ticks 1 "$sd"
	m6ok "M06-AC-4: after the resume the ready node B01 still does not start" "$c" m6_none "$c" B01
	m6ok "M06-AC-4: the resumed session runs on, not stopped (A01)" "$c" m6_running "$c" A01
	: >"$w/end"
}

# The cases: the two loops are started here, at once (the start queue on, then off); each case's checks run in a process
# of their own, so that the waits overlap.
m6_case rs1 yes 20000000 A01
m6_case rs0 yes 20000000 A01
: >"$m6/c/rs1/idle.A01"
: >"$m6/c/rs0/idle.A01"
m6_loop rs1 1
m6_loop rs0 0
flows=()
for c in rs1 rs0; do
	( rs_flow "$c" ) >"$m6/c/$c/result" 2>&1 &
	flows+=("$!")
done
wait "${flows[@]}"
for c in rs1 rs0; do
	cat "$m6/c/$c/result"
	n=$(grep -c '^FAIL' "$m6/c/$c/result" 2>/dev/null); fails=$((fails + ${n:-0}))
done

loop_end
