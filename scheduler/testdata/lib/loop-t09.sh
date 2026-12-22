# Shared by loop-t09*.test.sh (bash; source after loop-prelude.sh): the fixture of the T09 (priority-preempt) loop runs. It sources
# the T05 fixture (loop-t05.sh: t5new, t5issue, t5loop, t5ok, the tick counters) and adds a fake claude of its own and the checks'
# helpers. Everything of the T09 runs lives under $T9 (= $tmp/T09, exported: the loop and the fake claude inherit it).
#   the fake claude (t9claude <tag>, replaces $T5/<tag>/bin/claude) is keyed by its working directory (the node's ID). For run <n>
#   of key <k> it writes, in $T9: runs.<k> (the count), args.<k>.<n> (the argument lines, written last), prompt.<k>.<n> (the text
#   after -p), sid.<k>.<n> (the id after --resume, empty for a start), pwd.<k>.<n>, status.<k>.<n> (git status --porcelain),
#   head.<k>.<n>, branch.<k>.<n>. A start (no --resume) also: pg.<k> (its process group), child.<k> (a `sleep`), a modified
#   tracked file and u.<k>.txt in its worktree, one system/init line (session id sid-<k>) on stdout, also copied to log0.<k>,
#   up.<k> when that is done, and the line "<epoch.ns> <k>" in $T5/<tag>/starts.log. A run with --resume writes an init line and an
#   assistant line, both marked "resumed_run":true, pg2.<k> and resumed-up.<k>. Either runs until $T9/end.<k> exists, then leaves a
#   QUESTION.md in the node's state folder (so the node is not started again) and exits 0.
. "$src/testdata/lib/loop-t05.sh"
T9=$tmp/T09; export T9
mkdir -p "$T9"
. "$src/testdata/lib/kill-own.sh"
extra_cleanup() { kill_own "$tmp" "$T9"/pg.* "$T9"/pg2.*; }
t9claude() {   # <tag>
	cat >"$T5/$1/bin/claude" <<'EOF2'
#!/bin/sh
key=$(basename "$(pwd -P)")
n=$(( $(cat "$T9/runs.$key" 2>/dev/null || echo 0) + 1 )); echo $n >"$T9/runs.$key"
prompt= sid= prev=
for a in "$@"; do
	case $prev in -p) prompt=$a ;; --resume) sid=$a ;; esac
	prev=$a
done
r=$key.$n
printf '%s' "$prompt" >"$T9/prompt.$r"; printf '%s' "$sid" >"$T9/sid.$r"; pwd -P >"$T9/pwd.$r"
rec() { git status --porcelain >"$T9/status.$r" 2>&1; git rev-parse HEAD >"$T9/head.$r" 2>&1; git rev-parse --abbrev-ref HEAD >"$T9/branch.$r" 2>&1; }
if [ -n "$sid" ]; then   # a resume
	rec
	ps -o pgid= -p $$ | tr -d ' ' >"$T9/pg2.$key"
	printf '{"type":"system","subtype":"init","session_id":"%s","resumed_run":true}\n' "$sid"
	printf '{"type":"assistant","message":{"content":[{"type":"text","text":"resumed run of %s"}]},"resumed_run":true}\n' "$key"
	printf '%s\n' "$@" >"$T9/args.$r"
	touch "$T9/resumed-up.$key"
else
	echo "$(date +%s.%N) $key" >>"$T5_DIR/starts.log"
	ps -o pgid= -p $$ | tr -d ' ' >"$T9/pg.$key"
	sleep 300 >/dev/null 2>&1 & echo $! >"$T9/child.$key"
	echo dirty >>"nodes/$key-u-$key.md"; echo u >"u.$key.txt"
	rec
	line="{\"type\":\"system\",\"subtype\":\"init\",\"cwd\":\"$(pwd -P)\",\"session_id\":\"sid-$key\"}"
	printf '%s\n' "$line"; printf '%s\n' "$line" >>"$T9/log0.$key"
	printf '%s\n' "$@" >"$T9/args.$r"
	touch "$T9/up.$key"
fi
while [ ! -e "$T9/end.$key" ]; do sleep 0.2; done
echo "Q1: x" >"$T5_DIR/data/state/$T5_TAG/node/$key/QUESTION.md"
exit 0
EOF2
	chmod +x "$T5/$1/bin/claude"
}
t9sd() { echo "$(t5state "$1")/node/$2"; }                    # <tag> <ID>: the node's state folder
t9wt() { echo "$T5/$1/data/worktrees/$1/$2"; }                 # <tag> <ID>: the node's worktree
t9f() { cat "$T9/$1" 2>/dev/null; }
t9have() { local f; for f in "$@"; do [ -e "$T9/$f" ] || return 1; done; }
# t9mark <tag> <n>: the owner labels issue n noodlebot-priority-no-throttle now (an issue that exists unlabelled)
t9mark() {
	python3 -I -c '
import json, sys
f, n = sys.argv[1], sys.argv[2]
iss = json.load(open(f + "/issues.json")); ev = json.load(open(f + "/events.json"))
for i in iss:
    if str(i["number"]) == n: i["labels"] = ["noodlebot-priority-no-throttle"]
ev[n] = [{"event": "labeled", "label": {"name": "noodlebot-priority-no-throttle"}, "actor": {"login": "o"}, "created_at": "2026-11-30T09:00:00Z"}]
json.dump(iss, open(f + "/issues.json", "w")); json.dump(ev, open(f + "/events.json", "w"))' "$T5/$1/forge" "$2"
}
# t9snap <tag> <ID>: the worktree's HEAD, branch, git status --porcelain and the two files the fake session wrote
t9snap() {
	local w; w=$(t9wt "$1" "$2")
	git -C "$w" rev-parse HEAD 2>&1; git -C "$w" rev-parse --abbrev-ref HEAD 2>&1; git -C "$w" status --porcelain 2>&1
	cat "$w/u.$2.txt" "$w/nodes/$2-u-$2.md" 2>&1
}
t9grp_gone() { [ -n "$1" ] && ! ps -eo pgid=,stat= | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { f = 1 } END { exit !f }'; }
t9dead() { [ -n "$1" ] && { [ ! -d "/proc/$1" ] || grep -q ') Z' "/proc/$1/stat"; }; }
t9procs_gone() { t9grp_gone "$(t9f "pg.$1")" && t9dead "$(t9f "child.$1")"; }   # <ID>: the session's process group and its child are gone
t9running() { [ -n "$(t9f "pg.$1")" ] && ! t9grp_gone "$(t9f "pg.$1")"; }
t9lines() { grep -cE -- "$2" "$(t5log "$1")" 2>/dev/null; }   # <tag> <regex>: status lines matching
t9line_no() { grep -nE -- "$2" "$(t5log "$1")" 2>/dev/null | head -n1 | cut -d: -f1; }
