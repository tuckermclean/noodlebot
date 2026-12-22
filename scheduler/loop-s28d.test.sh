#!/bin/bash
# S28-AC-2, the control of loop-s28.test.sh (it moved here from loop-s28.test.sh, which keeps the tr and nd loops, so that no more
# than two loops run at the same time): the same ready node as nd, anthropic free, starts on anthropic (a loop that starts nothing
# cannot pass nd). The world is the S19 fixture (testdata/lib/loop-s19*.sh on loop-t06.sh): the default harness of the loop is the
# fake harness, so the profile `anthropic` runs it, and the built-in profile `codex` runs the real Codex backend over S25's fake
# `codex` on PATH (a wrapper that logs each exec). One loop, with a root of its own:
#   ct  the control: a ready node N01 (the gh-faking loop of S19, the start queue on as loop-s19-wait.test.sh has it), anthropic
#       free: it starts on anthropic (the fake harness), no codex exec
#   sh scheduler/loop-s28d.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S19_|S28_|T06_|CODEX_|OPENAI_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"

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

RC=$(t6root c)
mapfile -t CXC < <(cxenv ct)
s19loop "$RC" ct SCHED_PROFILES=anthropic,codex USAGE_PROBE=0 SCHED_RAMP=1 SCHED_START_GAP=1 "${CXC[@]}"
DL=$(($(date +%s) + 30))

pword() { printf '(^|[^A-Za-z0-9._-])%s([^A-Za-z0-9._-]|$)' "$1"; }
execs() { grep -c . "$T06/cx-$1.execs" 2>/dev/null || true; }

echo "== S28-AC-2: the control starts on anthropic"
t6quiet ct 3
dl sh -c "[ \"\$(grep -cE ' start [^ ]*/state/ct/node/N01 ' '$T06/ct.calls' 2>/dev/null)\" -ge 1 ]"
ctl_started() { [ "$(s19first ct N01)" = anthropic ] && [ "$(execs ct)" = 0 ]; }
t6ok "S28-AC-2: control: the same node with anthropic free starts on anthropic (the fake harness), no codex exec (ct)" ctl_started
t6done
