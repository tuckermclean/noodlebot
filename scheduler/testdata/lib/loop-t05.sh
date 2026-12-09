# Shared by loop-t05*.test.sh (bash; source after loop-prelude.sh): the fixture of the T05 (priority) loop runs. Everything
# lives under $T5 (= $tmp/T05); a run is a "tag": its own repository o/<tag>, data root $T5/<tag>/data, fake gh, fake claude
# and copy of the scheduler, so runs of one file go at the same time and never touch each other.
#   t5new <tag> "<ID>:<issue> ..." [nograph]   the repository: one ready node per ID (no dependency), whose spec says
#         **Resolves:** #<issue> (issue 0: no such line); state/node/<ID>/issue also says <issue>, as report.py records it.
#         nograph: main has no docs/graph.yaml (an adoption's scaffold step is the only unit); the nodes are ignored.
#   t5issue <tag> <n> <labels,> [<priority marked_at> [<actor>]]   open issue n; `noodlebot` is labelled by o (events),
#         `noodlebot-priority` or `noodlebot-priority-no-throttle` by <actor> (default o, the repository's owner) at that time (default 2026-11-30T09:00:00Z)
#   t5branch <tag> <ID>   the node's branch node/<ID>-u-<ID> on the remote;   t5file <tag> <rel> <text>   a file in the state folder
#   t5win <tag> <5h util> <5h resetsAt offset s> <7d util> <7d resetsAt offset s> [<5h status>]   another repository's rate_limit_event
#   t5soft7 / t5soft5 / t5rej / t5open <tag>   the readings: 7-day pace hold (soft), 5-hour projection hold (soft), 5-hour window
#         rejected (hard), nothing holds
#   t5loop <tag> [VAR=value...]   starts the loop (SCHED_RAMP=1, tick 1 s, start gap 1 s) on o/<tag>
# The fake claude logs "<epoch.ns> <key>" to $T5/<tag>/starts.log (key: the node's ID, t<N> a triage, fb<N> a node's feedback, adopt)
# and runs until $T5/<tag>/end or end.<key> exists; a node's session then leaves a QUESTION.md, so it is not started again.
T5=$tmp/T05
mkdir -p "$T5"
t5state() { echo "$T5/$1/data/state/$1"; }
t5log() { echo "$T5/$1/data/state/$1/status.log"; }
t5new() {
	local tag=$1 d=$T5/$1 w=$T5/$1/work spec id is
	spec=$2
	mkdir -p "$d/bin" "$d/forge" "$d/nb/scheduler/harnesses" "$d/nb/scheduler/forges" "$d/nb/plugin" "$d/data/repos" "$d/data/state/other/node/Z01"
	git init -q -b main "$w"; mkdir -p "$w/nodes"
	if [ "${3:-}" = nograph ]; then
		echo "# $tag" >"$w/README.md"
	else
		mkdir -p "$w/docs"
		{ echo "nodes:"; for is in $spec; do echo "  - {id: ${is%%:*}, name: u-${is%%:*}, deps: []}"; done; } >"$w/docs/graph.yaml"
		for is in $spec; do
			id=${is%%:*}
			{ printf '# %s\n\n| Track | Deps | Unlocks | Size |\n|---|---|---|---|\n| now | none | none | S |\n' "$id"
			  [ "${is#*:}" = 0 ] || printf '**Resolves:** #%s\n' "${is#*:}"; } >"$w/nodes/$id-u-$id.md"
		done
	fi
	git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m init
	git clone -q --bare "$w" "$d/remote.git"
	git clone -q "$d/remote.git" "$d/data/repos/$tag"
	if [ "${3:-}" != nograph ]; then
		for is in $spec; do mkdir -p "$d/data/state/$tag/node/${is%%:*}"; [ "${is#*:}" = 0 ] || echo "${is#*:}" >"$d/data/state/$tag/node/${is%%:*}/issue"; done
	fi
	cp_scheduler "$d/nb/scheduler"
	cp "$src/harness.py" "$d/nb/scheduler/"; cp "$src"/harnesses/*.py "$d/nb/scheduler/harnesses/"
	cp "$src/forge.py" "$d/nb/scheduler/"; cp "$src"/forges/*.py "$d/nb/scheduler/forges/"
	echo '[]' >"$d/forge/issues.json"; echo '{}' >"$d/forge/events.json"; : >"$d/starts.log"
	sed "s|@D@|$d/forge|g; s|@PY@|$src/testdata/lib/loop-t05-gh.py|g" >"$d/bin/gh" <<'EOF2'
#!/bin/sh
D=@D@
case " $* " in
*" --state merged "*) date +%s.%N >>"$D/ticks"; [ -e "$D/merged.tsv" ] && cat "$D/merged.tsv"; exit 0 ;;   # once a tick
*" --state open "*) [ -e "$D/open.tsv" ] && cat "$D/open.tsv"; exit 0 ;;
*" --state "*) exit 0 ;;
esac
T5_FORGE=$D exec python3 -I @PY@ "$@"
EOF2
	cat >"$d/bin/claude" <<'EOF2'
#!/bin/sh
case "$2" in
"/noodlebot:triage "*) key=t${2##* } ;;
"/noodlebot:node --feedback "*) key=fb${2##* } ;;
"/noodlebot:adopt "*) key=adopt ;;
"/noodlebot:node "*) key=${2##* } ;;
*) key=other ;;
esac
echo "$(date +%s.%N) $key" >>"$T5_DIR/starts.log"
while [ ! -e "$T5_DIR/end" ] && [ ! -e "$T5_DIR/end.$key" ]; do sleep 0.2; done
case $key in [A-Z][0-9][0-9]) echo "Q1: x" >"$T5_DIR/data/state/$T5_TAG/node/$key/QUESTION.md" ;; esac
exit 0
EOF2
	chmod +x "$d/bin/gh" "$d/bin/claude"
}
# t5issue <tag> <n> <labels,> [<marked_at> [<actor>]]
t5issue() {
	local f=$T5/$1/forge
	python3 -I -c '
import json, sys
f, n, labels, at, actor = sys.argv[1], int(sys.argv[2]), [l for l in sys.argv[3].split(",") if l], sys.argv[4], sys.argv[5]
iss = json.load(open(f + "/issues.json")); ev = json.load(open(f + "/events.json"))
iss.append({"number": n, "state": "open", "labels": labels})
e = []
for l in labels:
    if l == "noodlebot":
        e.append({"event": "labeled", "label": {"name": l}, "actor": {"login": "o"}, "created_at": "2026-11-30T08:00:00Z"})
    elif l in ("noodlebot-priority", "noodlebot-priority-no-throttle"):
        e.append({"event": "labeled", "label": {"name": l}, "actor": {"login": actor}, "created_at": at})
ev[str(n)] = e
json.dump(iss, open(f + "/issues.json", "w")); json.dump(ev, open(f + "/events.json", "w"))' "$f" "$2" "$3" "${4:-2026-11-30T09:00:00Z}" "${5:-o}"
}
t5branch() { git -C "$T5/$1/remote.git" branch "node/$2-u-$2" main; }
t5file() { mkdir -p "$(dirname "$(t5state "$1")/$2")"; printf '%s\n' "$3" >"$(t5state "$1")/$2"; }
t5win() {
	local s=${6:-allowed}
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"%s","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"%s"},"seven_day":{"utilization":%s,"resetsAt":%s,"status":"allowed"}}}}\n' \
		"$s" "$2" $(($(date +%s) + $3)) "$s" "$4" $(($(date +%s) + $5)) >"$T5/$1/data/state/other/node/Z01/session.jsonl"
}
t5soft7() { t5win "$1" 0.02 14400 0.75 260064; }   # the 7-day window 75% used at 57% of the week
t5soft5() { t5win "$1" 0.8 7200 0.0 259200; }       # the 5-hour window at 80% with 2 h to go: projected past 90%
t5rej() { t5win "$1" 1.0 3600 0.0 259200 rejected; }
t5open() { t5win "$1" 0.01 7200 0.0 259200; }
t5loop() {
	local tag=$1 d=$T5/$1; shift
	( exec env -u USAGE_7D_PACE -u USAGE_7D_MARGIN -u USAGE_5H_LIMIT T5_DIR="$d" T5_TAG="$tag" NOODLEBOT_DATA="$d/data" PATH="$d/bin:$PATH" \
		SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_STARVE=3600 SCHED_REPORT=0 SCHED_TICK=1 SCHED_POLL=0.2 "$@" \
		sh "$src/testdata/lib/fixture-start.sh" bash "$d/nb/scheduler/loop.sh" "o/$tag" >>"$d/loop.out" 2>&1 ) &
	pids+=("$!")
}
# t5ok <tag> <name> <command...>: PASS when the command succeeds; on a failure the loop's status log follows.
t5ok() { local tag=$1 name=$2; shift 2; if "$@"; then pass "$name"; else fail "$name"; echo "      status.log of $tag:"; tail -n 12 "$(t5log "$tag")" 2>/dev/null | sed 's/^/      /'; fi; }
t5ran() { grep -q " $2\$" "$T5/$1/starts.log"; }             # <tag> <key>: a session of that key started
t5nruns() { grep -c " $2\$" "$T5/$1/starts.log"; }
t5notran() { ! t5ran "$@"; }
t5sline() { grep -n "; started $2 " "$(t5log "$1")" 2>/dev/null | head -n1 | cut -d: -f1; }   # <tag> <ID>: line of its start event
t5began() { [ -n "$(t5sline "$1" "$2")" ]; }
t5ticking() { [ -s "$(t5state "$1")/heartbeat" ] && grep -q 'throttle engaged\|open=\[' "$(t5log "$1")" 2>/dev/null; }
# t5own <tag> <ID>: the status lines that begin (after the status prefix) with "<ID>: "
t5own() { grep -F -- "$2: " "$(t5log "$1")" 2>/dev/null | sed 's/^[^;]*; //' | grep "^$2: "; }
t5prio() { t5own "$1" "$2" | grep -E "^$2: priority start despite $3"; }          # <tag> <ID> <reason regex>
t5prio_has() { [ -n "$(t5prio "$@")" ]; }
t5nt() { t5own "$1" "$2" | grep -E "^$2: no-throttle start despite $3"; }          # <tag> <ID> <reason regex> (T07: the no-throttle level's start line)
t5nt_has() { [ -n "$(t5nt "$@")" ]; }
t5noprio() { ! grep -qE 'priority start despite|no-throttle start despite' "$(t5log "$1")" 2>/dev/null; }
t5state_has() { grep -qE "$2" "$(t5state "$1")/priority.json" 2>/dev/null; }
t5gone() { ! pgrep -f "$T5/$1/nb/scheduler/loop.sh" >/dev/null 2>&1; }
# Ticks, counted (the fake gh appends a line to $T5/<tag>/forge/ticks at each tick's PR-list fetch, its first act), so a check of
# "within a tick" holds under load. t5tickof <tag> <epoch.ns>: the tick that event fell in (the ticks begun by then).
# t5startick <tag> <ID>: the tick the node's session was started in (node/<ID>/session.pid is written by the start, in that tick).
t5ticks() { local n; n=$(wc -l <"$T5/$1/forge/ticks" 2>/dev/null) && echo "${n:-0}" || echo 0; }
t5tickof() { awk -v e="$2" '$1 + 0 <= e + 0 { n++ } END { print n + 0 }' "$T5/$1/forge/ticks" 2>/dev/null; }
t5startick() { local f; f=$(t5state "$1")/node/$2/session.pid; [ -e "$f" ] && t5tickof "$1" "$(stat -c %.9Y "$f")"; }
# t5tick_le <tag> <ID> <max tick>: the node's start tick is known and at most <max tick>
t5tick_le() { local n; n=$(t5startick "$1" "$2") && [ -n "$n" ] && [ "$n" -ge 1 ] && [ "$n" -le "$3" ]; }
