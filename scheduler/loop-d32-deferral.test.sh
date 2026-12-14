#!/bin/bash
# D32-AC-2 (the owner's Q1 answer, issue #397): a node session's end that lands just after a tick's fetch marker
# (session.rc newer than $state/fetch.began) is deferred by the running-sessions pass; the loop must then run its
# next tick at once, so the end is reported within a few seconds (well inside its 30 s poll), not after the pause.
# The race is made deterministic: the node session is running before the loop starts, and the fake gh's merged
# list takes 1 s, so a fake claude that waits for a marker newer than its WAITING-PR (0.02 s polls, 0.2 s more for
# the prealive scan) exits and its run-session.sh writes session.rc while the tick is still fetching. Under load
# more than one fixed sleep: the fake's 1 s window only has to outlast the run-session.sh end, and the assertion
# waits for the status line under a bound.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
# A direct run inherits the session's environment (its profile, model roles, throttle and scope); the case uses none.
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|NOODLEBOT_|USAGE_)'); do unset "$v"; done
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-fakes.sh"

cp_scheduler "$nb/scheduler"
[ -f "$src/harness.py" ] && { mkdir -p "$nb/scheduler/harnesses"; cp "$src"/harnesses/*.py "$nb/scheduler/harnesses/"; }
[ -f "$src/forge.py" ] && { mkdir -p "$nb/scheduler/forges"; cp "$src"/forge.py "$nb/scheduler/"; cp "$src"/forges/*.py "$nb/scheduler/forges/"; }
# Only A01 (merged) and A02, the case's node: no other node's session starts and its exit wakes the loop's pause,
# which would hide the deferral.
printf 'nodes:\n  - {id: A01, name: first-node, deps: []}\n  - {id: A02, name: second-node, deps: [A01]}\n' >"$tmp/work/docs/graph.yaml"
git -C "$tmp/work" -c user.name=t -c user.email=t@t commit -q -am graph && git -C "$tmp/work" push -q "$tmp/remote.git" main
git clone -q "$tmp/remote.git" "$nb/repos/proj"
fake_main_gh
# The tick's fetch marker is written before the PR lists; the fake gh's merged list then takes 1 s, so a session
# that ends just after the marker has exited (and its run-session.sh written session.rc) at the running pass.
sed -i 's|\*" --state merged "\*) cat|*" --state merged "*) sleep 1; cat|' "$tmp/bin/gh"
echo "1 node/A01-first-node" >"$tmp/merged.tsv"

# The fake claude: A02 writes WAITING-PR 55, waits for a fetch marker newer than it (bounded), gives the tick's
# prealive scan 0.2 s, logs that its end lands after the marker, and exits 0 with run-session.sh writing session.rc.
cat >"$tmp/bin/claude" <<EOF
#!/bin/sh
id=\${2##* }
case \$id in
A02)
	echo 55 >"$state/node/A02/WAITING-PR"
	i=0
	while [ \$i -lt 1000 ]; do
		[ -e "$state/fetch.began" ] && [ "$state/fetch.began" -nt "$state/node/A02/WAITING-PR" ] && break
		sleep 0.02; i=\$((i+1))
	done
	sleep 0.2
	echo "\$id: the end lands after a tick's fetch marker" >>"$tmp/claude.log" ;;
esac
exit 0
EOF
chmod +x "$tmp/bin/gh" "$tmp/bin/claude"
export PATH=$tmp/bin:$PATH
: >"$tmp/claude.log"   # the fake appends to it; the wait below reads it

# A02's session is running before the loop starts, as the loop's own start would leave it: its worktree and prompt,
# run-session.sh under setsid, the pid in session.pid. No start is counted (the end is a WAITING-PR end).
mkdir -p "$state/node/A02"
echo 'node A02' >"$state/node/A02/unattended.md"
wt=$nb/worktrees/proj/A02
git -C "$nb/repos/proj" worktree add -q -b node/A02-second-node "$wt" origin/main
setsid "$nb/scheduler/run-session.sh" "$wt" "$state/node/A02" /noodlebot:node\ A02 </dev/null 9>&- \
	>"$state/node/A02/session.jsonl" 2>"$state/node/A02/session.stderr" &
sess=$!; pids+=("$sess")
echo "$sess" >"$state/node/A02/session.pid"
ok "D32-AC-2 setup: the node session runs and is recorded" wait_until 5 kill -0 "$sess"

SCHED_REPORT=0 SCHED_THROTTLE=0 SCHED_TICK=30 SCHED_POLL=0.2 bash "$nb/scheduler/loop.sh" o/proj >"$tmp/loop.out" 2>&1 &
loop=$!; pids+=("$loop")

ok "D32-AC-2 setup: the session's end lands after a tick's fetch marker (its rc is newer than the marker)" wait_until 10 grep -q 'lands after a tick' "$tmp/claude.log"
ok "D32-AC-2: the deferred end is reported at once (well inside the 30 s poll)" within 10 "session A02 ended \(rc 0\) waiting for spec PR #55"

kill "$loop" 2>/dev/null; wait "$loop" 2>/dev/null
loop_end
