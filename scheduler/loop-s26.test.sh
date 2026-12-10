#!/bin/bash
# S26: a loop runs the harness its selected profile names. Two loop runs in the fixture of testdata/lib/loop-s07.sh (one
# repository o/qa, the fake forge of that fixture), each a case:
# S26-AC-4: SCHED_PROFILE=fakeprof (no SCHED_HARNESS), the profile file holds HARNESS=fake and AUTH=none (the only other line:
#   capacity.py reads a profile file through the Claude Code backend's reader, which needs a valid AUTH), and the `claude` on PATH
#   fails any call: the ready node A02 starts through the fake harness (the S08 fixture's wrapper that keeps the first session
#   alive, so that the node has no FAILED), its state folder holds `profile` and `harness`, the start's status line names the
#   profile (", profile fakeprof", as S18's start line does under a selected profile), and `claude` was never called.
# S26 Change 7, last sentence: SCHED_HARNESS=codex alone (the fake codex of testdata/harness/codex/ first on PATH) with a valid
#   policy file and a profile file `codex` mapping only MODEL_SONNET: the loop's policy check runs under the profile codex, so the
#   status log says the policy is invalid naming an unmapped tier and the profile, and no Codex exec runs (the issue's triage is held).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\|S08_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s07.sh"
fx=$src/testdata/harness/codex
pdir=$HOME/.config/noodlebot/profiles
mkdir -p "$pdir"

# s26setup <tag>: qsetup, plus what a loop under a selected profile or a policy file runs (capacity.py, models.py, and the real
# usage.py in place of the fixture's fake: capacity.py reads the profile's windows through it; no session has run, so none holds)
s26setup() {
	qsetup "$1" "A02:S" ""
	cp "$src/capacity.py" "$src/models.py" "$src/usage.py" "$qnb/scheduler/"
}

echo "== S26-AC-4: a loop on a profile whose harness is the fake harness starts a node through it"
s26setup A4
printf '%s\n' HARNESS=fake AUTH=none >"$pdir/fakeprof"
# the fake harness of the S08 fixture: the real fake as fake_real.py, the wrapper over it (the first start stays alive: S08_IDLE)
mkdir -p "$qnb/scheduler/testdata/harness" "$q/s08"
cp "$src/testdata/harness/fake.py" "$qnb/scheduler/testdata/harness/fake_real.py"
cp "$src/testdata/lib/fake-harness-hold.py" "$qnb/scheduler/testdata/harness/fake.py"
printf '#!/bin/sh\necho "$*" >>"%s/claude-called"\nexit 99\n' "$q" >"$q/bin/claude"; chmod +x "$q/bin/claude"
nd=$qd/state/qa/node/A02
qloop qa 1 SCHED_PROFILE=fakeprof FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events" FAKE_HARNESS_LOG="$q/fake.log" \
	S08_DIR="$q/s08" S08_IDLE=1
fstart() { grep -q "^start $nd " "$q/fake.log" 2>/dev/null; }
sfiles() { [ -s "$nd/profile" ] && [ -s "$nd/harness" ]; }
qwait 8 fstart
qwait 8 sfiles
qticks 2
qok "S26-AC-4: the fake harness was asked to start the node (a start line for its state folder in FAKE_HARNESS_LOG)" fstart
qok "S26-AC-4: the node's state folder records the profile fakeprof" test "$(cat "$nd/profile" 2>/dev/null)" = fakeprof
qok "S26-AC-4: the node's state folder records the harness fake" test "$(cat "$nd/harness" 2>/dev/null)" = fake
qok "S26-AC-4: the start's status line names the node and the profile fakeprof" grep -qE '; started A02 .*, profile fakeprof' "$(qlog qa)"
qok "S26-AC-4: the failing claude on PATH was never called" test ! -e "$q/claude-called"
qok "S26-AC-4: the node has no FAILED" test ! -e "$nd/FAILED"
qstop

echo "== S26 Change 7: SCHED_HARNESS=codex alone: the policy check runs under the profile codex"
s26setup C7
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
rm -f "$pdir/fakeprof"
printf '%s\n' MODEL_SONNET=gpt-marker-sonnet >"$pdir/codex"
cp "$src/testdata/models/valid.json" "$HOME/.config/noodlebot/models.json"
pf=$HOME/.config/noodlebot/models.json
qloop qa 1 SCHED_HARNESS=codex CODEX_HOME="$q/codexhome" FAKE_CODEX_LOG="$q/codexlog" FAKE_CODEX_OUTPUT="$fx/normal.jsonl"
polline() { grep -qE "model policy $pf is invalid: .*tier (haiku|opus) is not mapped by profile codex.*; no new session starts until it is fixed" "$(qlog qa)" 2>/dev/null; }
qwait 8 polline
qticks 3
qok "S26-C7: the status log says the policy file is invalid, naming an unmapped tier and the profile codex" polline
qok "S26-C7: no Codex exec ran (the triage of issue 7 is held)" sh -c '[ ! -s "$1/execs.log" ] && [ ! -e "$1/codexlog/argv" ]' sh "$q"
qok "S26-C7: no triage started (no status line)" sh -c '! grep -q "started triage" "$1"' sh "$(qlog qa)"
qstop

loop_end
