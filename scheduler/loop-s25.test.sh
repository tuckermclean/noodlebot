#!/bin/bash
# S25-AC-6: a loop under SCHED_HARNESS=codex (a harness without roles) with a ready node and an issue labelled for triage
# starts the triage under Codex and not the node, and says once that the harness lacks roles. One loop run, one repository
# (o/qa) in the fixture of testdata/lib/loop-s07.sh. The fake `codex` of testdata/harness/codex/ stands first on PATH
# behind a wrapper that logs the prompt of each exec (the last argument) to $q/execs.log; its fake `claude` must never run.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s07.sh"
fx=$src/testdata/harness/codex

qsetup S25 "A02:S" ""
cp "$src/capacity.py" "$src/usage.py" "$qnb/scheduler/" || exit 1
mkdir -p "$q/codexhome" "$q/codexlog" "$qnb/plugin/skills/triage" "$qnb/plugin/skills/node"
echo chatgpt >"$q/codexhome/fake-login"
echo '# triage' >"$qnb/plugin/skills/triage/SKILL.md"; echo '# node' >"$qnb/plugin/skills/node/SKILL.md"
: >"$q/execs.log"
cat >"$q/bin/codex" <<EOS
#!/bin/sh
# wrapper: logs the prompt (the last argument) of each exec, then the fake codex of the fixture
case \${1:-} in exec) for a; do last=\$a; done; printf '%s\n' "\$last" >>"$q/execs.log" ;; esac
exec "$fx/codex" "\$@"
EOS
chmod +x "$q/bin/codex"
echo '[{"number": 7}]' >"$q/issues.qa.json"

# the ready node was already waiting (a record with an old epoch) and has a RELEASE marker: a unit the harness cannot run keeps its place
mkdir -p "$qd/state/qa/node/A02"
echo 1000000000 >"$qd/state/qa/node/A02/waiting"; echo >"$qd/state/qa/node/A02/RELEASE"
qloop qa 1 SCHED_HARNESS=codex CODEX_HOME="$q/codexhome" FAKE_CODEX_LOG="$q/codexlog" FAKE_CODEX_OUTPUT="$fx/normal.jsonl"
tri_exec() { grep -qF '$triage 7' "$q/execs.log"; }
qwait 8 tri_exec
qticks 4
roleline='harness codex lacks roles: node builds, updates and feedback off'
nlines() { grep -cF -- "$roleline" "$(qlog qa)" 2>/dev/null; }
nodestarts() { cat "$qd/state/qa/node/A02/starts" 2>/dev/null || echo 0; }
noturn() { ! grep -q A02 "$qd/state/starts.json" 2>/dev/null; }

qok "S25-AC-6: the triage of issue 7 started under Codex (the fake codex ran an exec with the prompt \$triage 7)" tri_exec
qok "S25-AC-6: the status log says the triage of #7 started" grep -q 'started triage of #7' "$(qlog qa)"
qok "S25-AC-6: the node was not started: no codex exec with the prompt \$node A02" sh -c '! grep -qF "\$node" "$1"' sh "$q/execs.log"
qok "S25-AC-6: the node used no start (no starts file, or 0)" test "$(nodestarts)" = 0
qok "S25-AC-6: the node has no FAILED" test ! -e "$qd/state/qa/node/A02/FAILED"
qok "S25-AC-6: the node took no turn (no turn.py grant names A02; no session of its own)" noturn
qok "S25-AC-6: the node has no session (no session.pid, no started line in the status log)" \
	sh -c '[ ! -e "$1/session.pid" ] && ! grep -q "; started A02" "$2"' sh "$qd/state/qa/node/A02" "$(qlog qa)"
qok "S25-AC-6: the status log says once that harness codex lacks roles: node builds, updates and feedback off" test "$(nlines)" = 1
qticks 2
qok "S25-AC-6: the roles-gated node keeps its waiting record with the same value (Changes 5: it keeps its place)" \
	test "$(cat "$qd/state/qa/node/A02/waiting" 2>/dev/null)" = 1000000000
qok "S25-AC-6: the roles-gated node's RELEASE marker is not consumed (it stays in place, as an out-of-scope node's does)" \
	test -e "$qd/state/qa/node/A02/RELEASE"
qstop

. "$src/testdata/S45/slice3-loop.sh"
echo "== S45 slice 3 loop checks complete"

. "$src/testdata/S45/slice5-loop.sh"
echo "== S45 slice 5 loop checks complete"

. "$src/testdata/S45/slice7-loop.sh"
echo "== S45 slice 7 loop checks complete"

loop_end
