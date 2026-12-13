#!/bin/bash
# M06-AC-4 and M06-AC-6, the hold: with ~/.config/noodlebot/housekeeping present and the free space of the runtime root
# below SCHED_DISK_MIN_GB, the loop starts no node and no triage (also with SCHED_THROTTLE=0) and stops no running session;
# one status-log line says the disk hold engaged, with the free space and the threshold, and one says it is released,
# after which the held units start. Without the file the nodes start as before, no disk.json is written and no podman is
# called. Part of the end-to-end tests of scheduler/loop.sh: its own fixture (fake df, gh, claude and podman); the cases
# are four loops, started at once, one of them without the file, in scratch folders under $tmp/M06. The pickup step is off
# here (PICKUP=0: not under test). Every wait is for a loop tick or a status line, with a give-up bound.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
# The settings and runtime variables of a session (or a caller's shell) do not reach the loops: each loop gets its own
# (issue #393: the S19 files' scrub, not an explicit list that misses one).
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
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
# runtime root. The labelled issue 46 is the triage the loop may start (issues.json).
m6_case() {
	local n=$1 c=$m6/c/$1
	mkdir -p "$c/home/.config/noodlebot" "$c/bin" "$c/data/repos" || return 1
	printf '#!/bin/sh\necho fake-token\n' >"$c/home/.config/noodlebot/token" && chmod +x "$c/home/.config/noodlebot/token"
	echo fake-oauth >"$c/home/.config/noodlebot/oauth-token"
	[ "$2" = yes ] && : >"$c/home/.config/noodlebot/housekeeping"
	echo "$3" >"$c/df.kib"
	echo '[{"number": 46, "title": "M06 labelled issue"}]' >"$c/issues.json"
	shift 3
	git init -q -b main "$c/work" && mkdir -p "$c/work/docs" || return 1
	m6_graph "$@" >"$c/work/docs/graph.yaml"
	git -C "$c/work" add -A && git -C "$c/work" -c user.name=t -c user.email=t@t commit -q -m init || return 1
	git clone -q --bare "$c/work" "$c/remote.git" && git clone -q "$c/remote.git" "$c/data/repos/$n" || return 1
	# the fakes: @C@ becomes the case's folder
	sed "s|@C@|$c|" >"$c/bin/gh" <<'EOF2'
#!/bin/sh
# no pull requests; the issues labelled noodlebot are $C/issues.json, labelled by the owner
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
# each run is logged to $C/claude.log: "fresh <unit> <dir>" or "resume <unit> <dir>" (unit: A01, B01, t46 for the triage of
# issue 46). A unit with $C/idle.<unit> writes a usage-limit reading (its reset 300 s past) once $C/limit.go exists.
# Every run lasts until $C/end.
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
# m6_loop <name> <SCHED_RAMP> <SCHED_THROTTLE>: the case's loop (o/<name>) in the background, at the case's HOME, runtime
# root and PATH (its fakes first); the hold's threshold is 5 GB and the tick 1 s. The prelude stops it on exit.
m6_loop() {
	local c=$m6/c/$1
	HOME=$c/home NOODLEBOT_DATA=$c/data PATH=$c/bin:$PATH SCHED_RAMP=$2 SCHED_THROTTLE=$3 SCHED_DISK_MIN_GB=5 \
		SCHED_START_GAP=1 PICKUP=0 SCHED_REPORT=0 SCHED_TICK=1 SCHED_POLL=0.2 fixture_start bash "$m6/nb/scheduler/loop.sh" "o/$1" \
		>>"$c/loop.out" 2>&1 &
	pids+=("$!")
}
m6_log() { echo "$m6/c/$1/data/state/$1/status.log"; }
# m6_has <case> <regex>: a status-log line of that case matches (case-insensitive); m6_n: how many do
m6_has() { grep -qiE -- "$2" "$(m6_log "$1")" 2>/dev/null; }
m6_n() { local k; k=$(grep -ciE -- "$2" "$(m6_log "$1")" 2>/dev/null); echo "${k:-0}"; }
# m6_engage_names <case>: the engaging line (the first hold line) names the free space (1.02 GB) and the threshold (5 GB)
m6_engage_names() {
	local l; l=$(grep -iE -- 'hold.*engag' "$(m6_log "$1")" 2>/dev/null | head -n 1)
	printf '%s\n' "$l" | grep -q '1\.02 GB' && printf '%s\n' "$l" | grep -q '[^0-9.]5 GB'
}
# m6_ran <case> <unit>...: a fresh run of each unit is in the case's records; m6_none: no fresh run of any of them
m6_ran() { local c=$1 u; shift; for u in "$@"; do grep -qE "^fresh $u " "$m6/c/$c/claude.log" 2>/dev/null || return 1; done; }
m6_none() { local c=$1 u; shift; for u in "$@"; do grep -qE "^fresh $u " "$m6/c/$c/claude.log" 2>/dev/null && return 1; done; return 0; }
# m6_running <case> <unit>...: each unit's session is alive and nothing stopped it (no session.rc); t46 is issue 46's
m6_running() {
	local c=$1 u d p; shift
	for u in "$@"; do
		case $u in t*) d=$m6/c/$c/data/state/$c/issue/${u#t} ;; *) d=$m6/c/$c/data/state/$c/node/$u ;; esac
		p=$(cat "$d/session.pid" 2>/dev/null)
		[ -n "$p" ] && kill -0 "$p" 2>/dev/null && [ ! -e "$d/session.rc" ] || return 1
	done
}
# m6_engages_ge <case> <n>: at least n engaging lines so far (a wait re-reads the log on each poll)
m6_engages_ge() { [ "$(m6_n "$1" 'hold.*engag')" -ge "$2" ]; }
m6_set_free() { echo "$2" >"$m6/c/$1/df.kib"; }
# m6ok <name> <case> <command...>: PASS when the command succeeds; a FAIL shows the case's last status-log lines
m6ok() {
	local name=$1 c=$2; shift 2
	if "$@"; then pass "$name"; else fail "$name"; echo "      $c status.log, last lines:"; tail -n 3 "$(m6_log "$c")" 2>/dev/null | cut -c1-200 | sed 's/^/      /'; fi
}
m6skip() { fail "$1: not reached ($2)"; }

# H1: the hold engages with the file present and the free space below the threshold (the ramp and the throttle on); the
# nodes and the triage do not start; once the free space rises the hold releases and the held units start.
h1_flow() {
	local c=h1 sd=$m6/c/h1/data/state/h1 engaged=0
	wait_until 8 m6_has "$c" 'hold.*engag' && engaged=1
	m6ok "M06-AC-4: one status-log line says the disk hold engaged, with the free space (1.02 GB) and the threshold (5 GB)" "$c" m6_engage_names "$c"
	wait_ticks 2 "$sd"
	m6ok "M06-AC-4: with the hold engaged no node starts (A01, B01)" "$c" m6_none "$c" A01 B01
	m6ok "M06-AC-4: with the hold engaged no triage starts (issue 46)" "$c" m6_none "$c" t46
	m6ok "M06-AC-4: the engaging line is said once, not on every tick" "$c" test "$(m6_n "$c" 'hold.*engag')" = 1
	if [ "$engaged" = 1 ]; then
		m6_set_free "$c" 20000000
		if wait_until 8 m6_has "$c" 'hold.*releas'; then
			m6ok "M06-AC-4: one status-log line says the hold is released" "$c" test "$(m6_n "$c" 'hold.*releas')" = 1
			# a start under load can take longer than 15 s (CI run 48994052962: A01 started, B01 and t46 not within 15 s): the bound is 60 s, as M06-AC-6's
			m6ok "M06-AC-4: after the release the held units start (A01, B01 and the triage t46)" "$c" wait_until 60 m6_ran "$c" A01 B01 t46
		else
			m6skip "M06-AC-4: the hold is released when the free space rises" "no release line"
		fi
	else
		m6skip "M06-AC-4: the release and the held units" "no engaging line"
	fi
	: >"$m6/c/$c/end"
}

# H2: SCHED_THROTTLE=0 and the start queue off: the hold holds all the same.
h2_flow() {
	local c=h2 sd=$m6/c/h2/data/state/h2
	wait_until 8 m6_has "$c" 'hold.*engag'
	m6ok "M06-AC-4 (SCHED_THROTTLE=0): one status-log line says the disk hold engaged, with the free space (1.02 GB) and the threshold (5 GB)" "$c" m6_engage_names "$c"
	wait_ticks 2 "$sd"
	m6ok "M06-AC-4 (SCHED_THROTTLE=0): no node starts (A01, B01)" "$c" m6_none "$c" A01 B01
	m6ok "M06-AC-4 (SCHED_THROTTLE=0): no triage starts (issue 46)" "$c" m6_none "$c" t46
	m6ok "M06-AC-4 (SCHED_THROTTLE=0): the engaging line is said once" "$c" test "$(m6_n "$c" 'hold.*engag')" = 1
	: >"$m6/c/$c/end"
}

# H3: without the file (M06-AC-6): the nodes start as before, no disk.json, no podman call, no disk hold line.
h3_flow() {
	local c=h3 sd=$m6/c/h3/data/state/h3
	# the wait ends as soon as both starts are seen; a start under load can take longer than 12 s (12.1 s in a loaded run,
	# S19 #380), so the bound is 60 s
	m6ok "M06-AC-6: without the file the nodes start as before (A01, B01)" "$c" wait_until 60 m6_ran "$c" A01 B01
	wait_ticks 2 "$sd"
	m6ok "M06-AC-6: no disk.json is written" "$c" test ! -e "$m6/c/$c/data/state/disk.json"
	m6ok "M06-AC-6: no podman is called" "$c" test ! -s "$m6/c/$c/podman.log"
	m6ok "M06-AC-6: the status log says nothing of a disk hold" "$c" test "$(m6_n "$c" 'disk hold')" = 0
	: >"$m6/c/$c/end"
}

# H4: a session already running when the hold engages goes on, not stopped; a node that becomes ready under the hold
# does not start. Free space above the threshold at first (A01 starts), then below it.
h4_flow() {
	local c=h4 sd=$m6/c/h4/data/state/h4 started=0
	wait_until 12 m6_ran "$c" A01 && started=1
	m6ok "M06-AC-4 (setup): the node A01 starts while the free space is above the threshold" "$c" test "$started" = 1
	if [ "$started" = 1 ]; then
		m6_set_free "$c" 1000000
		wait_until 8 m6_has "$c" 'hold.*engag'
		m6ok "M06-AC-4: the engaging line names the free space and the threshold while a session runs" "$c" m6_engage_names "$c"
		m6_graph_push "$c" A01 B01
		m6ok "M06-AC-4 (setup): B01 is ready on the remote (its start would be the loop's own)" "$c" m6_remote_has "$c" B01
		wait_ticks 2 "$sd"
		m6ok "M06-AC-4: the session already running when the hold engages goes on, not stopped (A01)" "$c" m6_running "$c" A01
		m6ok "M06-AC-4: under the hold a node that becomes ready (B01) does not start" "$c" m6_none "$c" B01
		m6ok "M06-AC-4: the engaging line is said once" "$c" test "$(m6_n "$c" 'hold.*engag')" = 1
	else
		m6skip "M06-AC-4: the hold and the running session" "A01 did not start"
	fi
	: >"$m6/c/$c/end"
}

# The cases: the loops are started here, at once; each case's checks run in a process of their own, so that the waits
# overlap and the file takes about as long as its longest case.
m6_case h1 yes 1000000 A01 B01
m6_case h2 yes 1000000 A01 B01
m6_case h3 no 1000000 A01 B01
m6_case h4 yes 20000000 A01
echo '[]' >"$m6/c/h4/issues.json"
m6_loop h1 1 1
m6_loop h2 0 0
m6_loop h3 1 1
m6_loop h4 1 1
flows=()
for c in h1 h2 h3 h4; do
	( "${c}_flow" ) >"$m6/c/$c/result" 2>&1 &
	flows+=("$!")
done
wait "${flows[@]}"
for c in h1 h2 h3 h4; do
	cat "$m6/c/$c/result"
	n=$(grep -c '^FAIL' "$m6/c/$c/result" 2>/dev/null); fails=$((fails + ${n:-0}))
done

loop_end
