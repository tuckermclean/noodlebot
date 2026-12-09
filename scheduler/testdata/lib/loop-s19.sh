# Shared by loop-s19*.test.sh (bash; source it after loop-prelude.sh: . "$src/testdata/lib/loop-s19.sh").
# The end-to-end fixture of S19 (failover and recovery): loop-t06.sh (every t6* name; its header has them) plus
#   - a remote of its own whose main has the one node N01 (a loop of this file starts one unit, so "one line a streak" counts one),
#   - turn.py wrapped: each call is logged to $T06/turn.log ("<arguments>") and then turn_real.py runs, so that "no turn was taken"
#     is a call log with no ask and no took on the loop's root,
#   - a stand-in session whose command line is the real one's (run-session.sh <worktree> <dir> "/fake:node <ID>"), which a
#     restarted loop recognises as its unit's running session.
#   s19profile NAME [KEY=VALUE...] / s19profile_nocred NAME [...]   t6profile / t6profile_nocred with a BASE_URL (the real backend's
#                                     preflight wants one); t6key NAME makes the missing credential
#   s19loop ROOT NAME [VAR=value...]  t6loop on the one-node remote, SCHED_MAX=1 (the fake harness)
#   s19exit ROOT NAME [VAR=value...]  the loop of o/NAME with the real backend (SCHED_HARNESS unset, the fake claude of the fixture),
#                                     its exit status written to $T06/NAME.rc when it ends; s19rc NAME prints it (nothing: still running)
#   s19unit ROOT NAME ID              the unit's state folder
#   s19first NAME ID                  the profile the fake harness's first start of the unit ran under ("-": none, "" : no start)
#   s19lastprof DIR                   the profile of the last line of DIR/profiles ("<time> <profile>")
#   s19turns ROOT                     how many turn.py ask or took calls the loops of ROOT made
#   s19clause ROOT NAME ID            report.py's start clause for the unit (--clause, as status.sh runs it)
#   s19live ROOT NAME ID PROFILE      a stand-in running session of the unit under PROFILE (pid in $t6live_pid)
#   s19stop PID                       kill a loop and wait (8 s at most) until it is gone

s19remote=$T06/remote1.git
s19w=$T06/work1
git init -q -b main "$s19w" && mkdir -p "$s19w/docs"
printf 'nodes:\n  - {id: N01, name: first, deps: []}\n' >"$s19w/docs/graph.yaml"
git -C "$s19w" add -A && git -C "$s19w" -c user.name=t -c user.email=t@t commit -q -m init
git clone -q --bare "$s19w" "$s19remote"

mv "$nb06/scheduler/turn.py" "$nb06/scheduler/turn_real.py"
cat >"$nb06/scheduler/turn.py" <<'EOT'
#!/usr/bin/env python3
# The S19 fixture's turn.py: logs each call's arguments to $T06/turn.log, then runs turn_real.py in this interpreter.
import os
import runpy
import sys

try:
    with open(os.path.join(os.environ.get("T06", "/nonexistent"), "turn.log"), "a") as f:
        f.write("%s\n" % " ".join(sys.argv[1:]))
except OSError:
    pass
here = os.path.dirname(os.path.realpath(__file__))
sys.argv[0] = os.path.join(here, "turn_real.py")
runpy.run_path(sys.argv[0], run_name="__main__")
EOT
chmod +x "$nb06/scheduler/turn.py"

s19profile() { local n=$1; shift; t6profile "$n" BASE_URL=http://profile.invalid "$@"; }
s19profile_nocred() { local n=$1; shift; t6profile_nocred "$n" BASE_URL=http://profile.invalid "$@"; }
s19loop() {
	local root=$1 n=$2
	shift 2
	mkdir -p "$root/repos"
	[ -d "$root/repos/$n" ] || git clone -q "$s19remote" "$root/repos/$n"
	t6loop "$root" "$n" SCHED_MAX=1 "$@"
}
s19exit() {
	local root=$1 n=$2
	shift 2
	mkdir -p "$root/repos" "$root/state/$n/node"
	[ -d "$root/repos/$n" ] || git clone -q "$s19remote" "$root/repos/$n"
	T6LOGS="$T6LOGS $root/state/$n/status.log"
	( env -u SCHED_HARNESS NOODLEBOT_DATA="$root" PATH="$bin06:$PATH" T06="$T06" SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 \
		"$@" bash "$nb06/scheduler/loop.sh" "o/$n" >>"$T06/$n.out" 2>&1 </dev/null
	  echo $? >"$T06/$n.rc" ) &
	pids+=("$!")
}
s19rc() { cat "$T06/$1.rc" 2>/dev/null; }
s19unit() { printf '%s\n' "$1/state/$2/node/$3"; }
s19first() { grep -E " start [^ ]*/state/$1/node/$2 " "$T06/$1.calls" 2>/dev/null | head -n 1 | awk '{print $4}'; }
s19lastprof() { tail -n 1 "$1/profiles" 2>/dev/null | awk '{print $2}'; }
s19turns() { local c; c=$(grep -cE "^(ask|took) .*--root $1( |\$)" "$T06/turn.log" 2>/dev/null); echo "${c:-0}"; }
s19clause() { env PATH="$bin06:$PATH" python3 -I "$nb06/scheduler/report.py" --repo "o/$2" --state "$1/state/$2" --clause "$3" 2>/dev/null | head -n 1; }
s19live() {
	local d=$1/state/$2/node/$3
	mkdir -p "$d" "$1/worktrees/$2/$3"
	printf '%s\n' "$4" >"$d/profile"
	sh "$bin06/run-session.sh" "$1/worktrees/$2/$3" "$d" "/fake:node $3" &
	t6live_pid=$!
	pids+=("$t6live_pid")
	printf '%s\n' "$t6live_pid" >"$d/session.pid"
	wait_until 5 grep -q "node $3" "/proc/$t6live_pid/cmdline"
}
_s19gone() { local st; st=$(sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | cut -c1); [ -z "$st" ] || [ "$st" = Z ]; }
s19stop() {
	kill "$1" 2>/dev/null
	wait_until 8 _s19gone "$1"
}
# s19rec ROOT PROFILE REGEX: the profile's entry of the capacity record (state/capacities.json) has a text that matches REGEX
s19rec() { python3 -I -c 'import json, re, sys
try:
    e = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]
except Exception:
    sys.exit(1)
sys.exit(0 if re.search(sys.argv[3], json.dumps(e)) else 1)' "$1/state/capacities.json" "$2" "$3"; }

# ---- slice E (S19-AC-5): a node session that ended with a PR after a hard limit or a provider error (loop-s19-stranded.test.sh)
# The world is the fake forge of a folder $T06/fk/NAME (forge.json, issues.json, prs.json, comments.json, repo.git) with one open
# node PR, #30 on node/N01-first, and the unit's state as the loop finds it after a restart: a session whose pid is gone.
#   s19sfk NAME REVIEW         the forge: PR #30 with head $s19head (the worktree's HEAD, set by s19strand), and its comments:
#                              REVIEW none (no comment), head (a `Fresh review (approve) at <head>` comment), old (one at another sha)
#   s19strand ROOT NAME KIND REVIEW
#                              the clone, the unit's worktree (a branch with one commit, out/node/N01/brief.md), the forge (s19sfk) and the
#                              unit's state folder node/N01 under ROOT/state/NAME: starts 1 (the old session's), profile a, a dead
#                              session.pid and a session.rc, and a log whose end is KIND: limit (a rejected usage reading, rc 1),
#                              perr (a provider_error event, rc 1) or normal (a result, rc 0)
#   s19sloop ROOT NAME [VAR=value...]   t6loopfk on the forge NAME with the report step off (the test runs report.py itself) and the
#                              fake forge's calls recorded in $T06/NAME.fkcalls
#   s19ticks NAME / s19tickwait NAME N   the ticks the loop NAME has started / wait until it has started N
#   s19creads NAME             how many calls of the fake forge were `issue_comments` (the PR-comment read of report.py; the loop's feedback step reads pr_comments each tick)
#   s19waiting ROOT NAME       the "## Waiting on you" section that report.py gives for the state of the loop NAME (items, one a line)
s19head=''
s19sfk() {
	local f=$T06/fk/$1
	python3 -I - "$f" "$s19head" "$2" <<'PY'
import json, os, sys
f, head, rev = sys.argv[1:]
bot = {"login": "noodlebot[bot]", "is_bot": True, "is_owner": False}
pr = {"number": 30, "title": "PR 30", "body": "", "state": "open", "head": "node/N01-first", "head_sha": head, "base": "main",
      "author": bot, "mergeable": "MERGEABLE", "created_at": "2026-06-01T09:00:00Z", "merged_at": None, "closed_at": None}
iss = {"number": 30, "title": "PR 30", "body": "", "state": "open", "labels": [], "is_pr": True, "author": bot, "created_at": "2026-06-01T08:00:00Z"}
com = {}
if rev != "none":
    sha = head if rev == "head" else "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
    com["30"] = [{"id": 1, "body": "Fresh review (approve) at %s\n\nNothing left to act on." % sha, "author": bot, "created_at": "2026-06-01T10:00:00Z"}]
os.makedirs(f, exist_ok=True)
for name, data in (("forge", {"owner": "owner", "name": "repo", "private": False, "default_branch": "main", "bot": "noodlebot[bot]"}),
                   ("prs", [pr]), ("issues", [iss]), ("comments", com)):
    with open(os.path.join(f, name + ".json"), "w") as fh:
        json.dump(data, fh)
PY
}
s19strand() {
	local root=$1 n=$2 kind=$3 rev=$4 clone=$1/repos/$2 wt=$1/worktrees/$2/N01 d=$1/state/$2/node/N01 p now
	now=$(date +%s)
	mkdir -p "$root/worktrees/$n" "$root/state/$n" "$T06/fk"
	[ -d "$clone" ] || git clone -q "$s19remote" "$clone"
	git -C "$clone" worktree add -q -b node/N01-first "$wt" origin/main
	mkdir -p "$wt/out/node/N01"
	echo brief >"$wt/out/node/N01/brief.md"
	git -C "$wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "test(N01): the RED commit"
	s19head=$(git -C "$wt" rev-parse HEAD)
	mkdir -p "$T06/fk/$n"
	git clone -q --bare "$s19remote" "$T06/fk/$n/repo.git"
	s19sfk "$n" "$rev"
	case $kind in
	limit) t6reading "$root" "$n/node/N01" a 1.0 $((now + 7200)) rejected 60 ;;
	*) t6reading "$root" "$n/node/N01" a 0.5 $((now + 7200)) allowed 60 ;;
	esac
	case $kind in
	perr) printf '{"t":null,"type":"provider_error","kind":"server","retry":null}\n' | tee -a "$d/events.jsonl" >>"$d/session.jsonl" ;;
	normal) printf '{"t":null,"type":"result","subtype":"success","text":"done","cost":0.1,"turns":1,"limit":false,"cost_basis":"reported"}\n' | tee -a "$d/events.jsonl" >>"$d/session.jsonl" ;;
	esac
	touch -d "@$((now - 60))" "$d/events.jsonl" "$d/session.jsonl"
	echo 1 >"$d/starts"
	sh -c 'exit 0' &
	p=$!
	wait "$p"
	echo "$p" >"$d/session.pid"
	if [ "$kind" = normal ]; then echo 0 >"$d/session.rc"; else echo 1 >"$d/session.rc"; fi
}
s19sloop() {
	local root=$1 n=$2
	shift 2
	t6loopfk "$root" "$n" SCHED_REPORT=0 FAKE_FORGE_CALLS="$T06/$n.fkcalls" SCHED_PROFILES=a,b USAGE_PROBE=0 "$@"
}
# s19ticks NAME: the ticks the loop NAME has started (its fake forge's pr_list calls, three a tick); s19tickwait NAME N waits for N (60 s at most)
s19ticks() { local c; c=$(grep -c '"op": "pr_list"' "$T06/$1.fkcalls" 2>/dev/null); echo $((${c:-0} / 3)); }
_s19tk() { [ "$(s19ticks "$1")" -ge "$2" ]; }
s19tickwait() { wait_until 60 _s19tk "$1" "$2"; }
s19creads() { local c; c=$(grep -c '"op": "issue_comments"' "$T06/$1.fkcalls" 2>/dev/null); echo "${c:-0}"; }
s19waiting() {
	local fk=$T06/fk/$2 num
	env PATH="$bin06:$PATH" NOODLEBOT_NOW=2026-06-01T12:00:00 python3 -I "$nb06/scheduler/report.py" --repo "fake:$fk" --state "$1/state/$2" \
		--owner owner --worktrees "$1/worktrees/$2" --clone "$1/repos/$2" --version 9.9 --signature SIG-9 >/dev/null 2>&1
	num=$(python3 -I "$src/testdata/pickup/tool.py" logissue "$fk")
	python3 -I "$src/testdata/pickup/tool.py" issue "$fk" "$num" body 2>/dev/null |
		python3 -I -c 'import json, sys
body = json.load(sys.stdin)
out, on = [], False
for ln in body.splitlines():
    if ln.startswith("## "):
        on = ln.strip() == "## Waiting on you"
    elif on and ln.strip():
        out.append(ln)
print("\n".join(out))'
}
