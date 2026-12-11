#!/bin/bash
# S28-AC-2, the soft-hold case of the whole-node review's findings (it moved here from loop-s28b.test.sh, which keeps the idle-resume
# case, so that no more than two loops run at the same time): a ready node whose only free profile lacks roles takes no turn. The
# world is the S19 fixture (testdata/lib/loop-s19*.sh on loop-t06.sh): the profile `work` runs the fake harness, and the built-in
# profile `codex` (no roles) runs the real Codex backend over S25's fake `codex` on PATH (a wrapper that logs each exec). Two
# loops, each with a root of its own, both running at the same time:
#   sf  a ready node N01, work SOFT-held (five-hour window at 95%, projected past the limit), codex free but without roles:
#       ticks pass, no turn is taken, nothing starts (no start call, no starts used, no starts.json, no FAILED, no codex exec),
#       and ONE status line says no eligible profile runs the unit (naming it)
#   sc  the control: the same world without the reading: N01 starts on work
#   sh scheduler/loop-s28c.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S19_|S28_|T06_|CODEX_|OPENAI_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"
. "$src/testdata/lib/loop-s19-restart.sh"   # s19wt, s19idle, s19resumes, s19hlog

fx=$src/testdata/harness/codex
# the fake codex behind a wrapper: each exec is one line of $S28_EXECS: <cwd> TAB <options before the prompt> TAB <prompt>
cat >"$bin06/codex" <<EOS
#!/bin/sh
case \${1:-} in
exec)
	n=\$#; i=0; a=''
	for x; do i=\$((i + 1)); [ "\$i" -lt "\$n" ] && a="\$a \$x"; last=\$x; done
	printf '%s\t%s\t%s\n' "\$(pwd -P)" "\$a" "\$(printf %s "\$last" | tr '\n' ' ')" >>"\${S28_EXECS:-/dev/null}"
	;;
esac
exec "$fx/codex" "\$@"
EOS
chmod +x "$bin06/codex"
mkdir -p "$T06/codexhome" "$nb06/plugin/skills/triage" "$nb06/plugin/skills/node"
echo chatgpt >"$T06/codexhome/fake-login"
printf '%s\n' HARNESS=codex >"$HOME/.config/noodlebot/profiles/codex"   # a loop's profile order needs a file for each profile but anthropic
echo '# triage' >"$nb06/plugin/skills/triage/SKILL.md"; echo '# node' >"$nb06/plugin/skills/node/SKILL.md"
cxenv() {   # cxenv NAME: the Codex environment of the loop NAME (its own exec log and argv folder)
	mkdir -p "$T06/cx-$1"
	: >"$T06/cx-$1.execs"
	printf '%s\n' "CODEX_HOME=$T06/codexhome" "FAKE_CODEX_LOG=$T06/cx-$1" "FAKE_CODEX_OUTPUT=$fx/normal.jsonl" "S28_EXECS=$T06/cx-$1.execs"
}

RS=$(t6root s) RO=$(t6root o)
s19profile work MAX_SESSIONS=1 HARNESS=fake
# sf: work SOFT-held (five-hour window at 95%, projected past the limit), codex free; sc: the same world without the reading
t6reading "$RS" zu/node/S1 work 0.95 "$(($(date +%s) + 4 * 3600))" allowed 3600
mapfile -t CXS < <(cxenv sf); mapfile -t CXO < <(cxenv sc)
s19loop "$RS" sf SCHED_PROFILES=work,codex SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0 "${CXS[@]}"
s19loop "$RO" sc SCHED_PROFILES=work,codex SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0 "${CXO[@]}"
SF=$(t6st "$RS" sf)
DL=$(($(date +%s) + 30))

pword() { printf '(^|[^A-Za-z0-9._-])%s([^A-Za-z0-9._-]|$)' "$1"; }
execs() { grep -c . "$T06/cx-$1.execs" 2>/dev/null || true; }
echo "== S28-AC-2: a ready node with work soft-held and codex without roles takes no turn and starts nothing"
t6quiet sf 5
t6quiet sc 3
dl sh -c "[ \"\$(grep -cE ' start [^ ]*/state/sc/node/N01 ' '$T06/sc.calls' 2>/dev/null)\" -ge 1 ]"
sf_nostart() { [ "$(t6starts sf)" = 0 ] && [ "$(s19ncalls sf)" = 0 ] && [ "$(cat "$(s19unit "$RS" sf N01)/starts" 2>/dev/null || echo 0)" = 0 ] && ! t6logq "$SF" 'started N01'; }
t6ok "S28-AC-2: sf: five ticks, no start call for N01, no start used (starts 0), no start line" sf_nostart
sf_noturn() { [ "$(s19turns "$RS")" = 0 ] && [ ! -e "$RS/state/starts.json" ]; }
t6ok "S28-AC-2: sf: no turn is taken (no turn.py ask or took, no starts.json) while the only free profile lacks roles" sf_noturn
t6ok "S28-AC-2: sf: no FAILED is written" test -z "$(ls "$RS"/state/sf/node/*/FAILED 2>/dev/null)"
sf_nocodex() { [ "$(execs sf)" = 0 ] && [ ! -e "$T06/cx-sf/argv" ]; }
t6ok "S28-AC-2: sf: no codex exec ran for the node" sf_nocodex
sf_one() { [ "$(t6logn "$SF" 'no eligible profile runs')" = 1 ]; }
t6ok "S28-AC-2: sf: five ticks leave ONE status line that says no eligible profile runs the unit" sf_one
sf_names() { grep -E 'no eligible profile runs' "$SF/status.log" 2>/dev/null | grep -qE "$(pword N01)"; }
t6ok "S28-AC-2: sf: that line names the unit N01" sf_names
sc_started() { [ "$(s19first sc N01)" = work ]; }
t6ok "S28-AC-2: control: the same node without the soft hold starts on work (sc)" sc_started
t6done
