#!/bin/bash
# S28-AC-2: with SCHED_PROFILES=anthropic,codex and anthropic held, an idle issue triage is restarted fresh on codex in the same
# state folder (no resume of either harness, a resume section naming both profiles), while a ready node starts nothing (no start,
# no turn, no FAILED) and the status log says once per streak why. The world is the S19 fixture (testdata/lib/loop-s19*.sh on
# loop-t06.sh): the default harness of the loops is the fake harness, so the profile `anthropic` runs it, and the built-in profile
# `codex` runs the real Codex backend over S25's fake `codex` on PATH (a wrapper that logs each exec: its cwd, its options and its
# prompt). Three loops, each with a root of its own, all running at the same time:
#   tr  a fake forge (s19tr) with the issue #7 and its triage left idle by a rejected five-hour window of anthropic whose reset is 3
#       hours away, anthropic held until then (a cooldown), codex free: the triage restarts fresh on codex (the same state folder
#       and worktree, `codex exec`, no `resume`), and its unattended.md names both profiles. (The forge's N01 is ready too; only
#       the triage is checked in this loop.)
#   nd  a ready node N01 (the gh-faking loop of S19, the start queue on as loop-s19-wait.test.sh has it), anthropic held by a
#       cooldown, codex free but without `roles`: ticks pass, the node starts nothing: no start call, no turn.py ask or took, no
#       starts.json, `starts` 0, no FAILED, no codex exec, and ONE status line for the streak says no eligible profile runs it
#       (it names the unit and the reason harness codex lacks roles)
#   ct  the control: the same node, anthropic free: it starts on anthropic (a loop that starts nothing cannot pass nd)
#   sh scheduler/loop-s28.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S19_|S28_|T06_|CODEX_|OPENAI_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"
. "$src/testdata/lib/loop-s19-restart.sh"   # slice 3: s19wt, s19idle, s19resumes, s19hlog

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

RESET=$(($(date +%s) + 10800))
RT=$(t6root t) RN=$(t6root n) RC=$(t6root c)

# s28idle ROOT NAME: the triage of issue #7 of the loop NAME (s19tr's world) as a restarted loop finds it when it is idle by the usage
# limit: a live stand-in session (run-session.sh <worktree> <dir> "/fake:triage 7") on anthropic whose log ends with a rejected
# five-hour window that resets RESET, 3 hours ahead
s28idle() {
	local d=$1/state/$2/issue/7 w=$1/worktrees/$2/issue-7
	rm -f "$d/session.rc" "$d/session.pid"
	printf '%s\n' anthropic >"$d/profile"
	printf '%s %s\n' "$(date +%s)" anthropic >"$d/profiles"
	echo 0 >"$d/profiles.pos"
	echo fake >"$d/harness"
	echo 1 >"$d/starts"
	{ printf '{"t":null,"type":"start","session":"sid-old","profile":"%s"}\n' anthropic; t6usage 1.0 "$RESET" rejected; } >"$d/events.jsonl"
	cp "$d/events.jsonl" "$d/session.jsonl"
	echo marker >"$d/s28-marker"
	sh "$T06/idle/run-session.sh" "$w" "$d" "/fake:triage 7" &
	t6live_pid=$!
	disown "$t6live_pid"
	pids+=("$t6live_pid")
	printf '%s\n' "$t6live_pid" >"$d/session.pid"
	wait_until 5 grep -q "triage 7" "/proc/$t6live_pid/cmdline"
}
mkdir -p "$T06/idle"
cat >"$T06/idle/run-session.sh" <<'EOT2'
#!/bin/sh
# an idle session's stand-in: its command line is run-session.sh <worktree> <dir> <prompt>; stopped, it leaves session.rc 143
trap 'kill "$c" 2>/dev/null; echo 143 >"$2/session.rc"; exit 0' TERM INT
sleep 600 & c=$!
wait "$c"
EOT2

s19tr "$RT" tr
# the owner added the label noodlebot to #7 (the loop starts a triage of an issue only when the repository's owner did)
printf '%s\n' '{"7": [{"event": "labeled", "label": "noodlebot", "actor": "owner", "created_at": "2026-06-01T08:00:00Z"}]}' >"$T06/fk/tr/events.json"
UT=$RT/state/tr/issue/7 WT=$(cd "$RT/worktrees/tr/issue-7" && pwd -P)
s28idle "$RT" tr && pass "S28 setup: tr: the triage of #7 is idle on anthropic by a rejected window, its reset is 3 hours away" ||
	fail "S28 setup: tr: the triage of #7 is idle on anthropic by a rejected window, its reset is 3 hours away"
OLDT=$t6live_pid
t6cap "$RT" hold --profile anthropic --kind cooldown --until "$RESET" 2>/dev/null
t6cap "$RN" hold --profile anthropic --kind cooldown --until "$RESET" 2>/dev/null
mapfile -t CXT < <(cxenv tr); mapfile -t CXN < <(cxenv nd); mapfile -t CXC < <(cxenv ct)
s19sloop "$RT" tr SCHED_PROFILES=anthropic,codex "${CXT[@]}"
s19loop "$RN" nd SCHED_PROFILES=anthropic,codex USAGE_PROBE=0 SCHED_RAMP=1 SCHED_START_GAP=1 "${CXN[@]}"
s19loop "$RC" ct SCHED_PROFILES=anthropic,codex USAGE_PROBE=0 SCHED_RAMP=1 SCHED_START_GAP=1 "${CXC[@]}"
# slice 3 (rework): two more worlds, started with the others
RK=$(t6root k) RW=$(t6root x) RS=$(t6root s) RO=$(t6root o)
s19profile work MAX_SESSIONS=1 HARNESS=fake
s19profile work2 HARNESS=fake   # the control's second profile: it has roles, so the throttle is open there as with codex, and nothing is held
# wk, wc: an idle NODE session on `work` (MAX_SESSIONS=1, its own session fills the cap) past its reset; wc is the control (work,work2: both have roles)
s19wt "$RW" wk N01 && s19idle "$RW" wk N01 work && pass "S28 setup: wk: N01's session on work is idle by the usage limit, its reset was 5 minutes ago" ||
	fail "S28 setup: wk: N01's session on work is idle by the usage limit, its reset was 5 minutes ago"
s19wt "$RK" wc N01 && s19idle "$RK" wc N01 work && pass "S28 setup: wc: N01's session on work is idle by the usage limit, its reset was 5 minutes ago" ||
	fail "S28 setup: wc: N01's session on work is idle by the usage limit, its reset was 5 minutes ago"
# sf: work SOFT-held (five-hour window at 95%, projected past the limit), codex free; sc: the same world without the reading
t6reading "$RS" zu/node/S1 work 0.95 "$(($(date +%s) + 4 * 3600))" allowed 3600
mapfile -t CXW < <(cxenv wk); mapfile -t CXS < <(cxenv sf); mapfile -t CXO < <(cxenv sc)
s19loop "$RW" wk SCHED_PROFILES=work,codex SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0 "${CXW[@]}"
s19loop "$RK" wc SCHED_PROFILES=work,work2 SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0
s19loop "$RS" sf SCHED_PROFILES=work,codex SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0 "${CXS[@]}"
s19loop "$RO" sc SCHED_PROFILES=work,codex SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0 "${CXO[@]}"
SF=$(t6st "$RS" sf)
ST=$(t6st "$RT" tr) SN=$(t6st "$RN" nd) SC=$(t6st "$RC" ct)
UN=$(s19unit "$RN" nd N01) UC=$(s19unit "$RC" ct N01)
DL=$(($(date +%s) + 30))

pword() { printf '(^|[^A-Za-z0-9._-])%s([^A-Za-z0-9._-]|$)' "$1"; }
execs() { grep -c . "$T06/cx-$1.execs" 2>/dev/null || true; }
tr_exec() { grep -qF "$WT" "$T06/cx-tr.execs" 2>/dev/null; }
echo "== S28-AC-2: an idle triage on a held anthropic restarts fresh on codex, in the same state folder"
dl tr_exec
t6ok "S28-AC-2: the triage of #7 runs under codex: a codex exec in its worktree (tr)" tr_exec
no_codex_resume() { tr_exec && ! awk -F'\t' '{ print $2 }' "$T06/cx-tr.execs" | grep -qw resume; }
t6ok "S28-AC-2: ... a fresh start: no resume among the options of any codex exec (tr)" no_codex_resume
no_old_conv() { local c; tr_exec && ! grep -q 'sid-old' "$T06/cx-tr.execs" "$T06/tr.log" 2>/dev/null &&
	{ c=$(grep -cE "^resume [^ ]*/state/tr/issue/7 " "$T06/tr.log" 2>/dev/null); [ "${c:-0}" = 0 ]; }; }
t6ok "S28-AC-2: ... no resume of the fake harness either for the unit, and no one names the old conversation sid-old (tr)" no_old_conv
old_gone() { tr_exec && _s19gone "$OLDT"; }
t6ok "S28-AC-2: ... the idle session on anthropic was stopped (its process is gone) (tr)" old_gone
same_folder() { [ -e "$UT/s28-marker" ] && [ "$(cat "$UT/profile" 2>/dev/null)" = codex ] && [ "$(cat "$UT/harness" 2>/dev/null)" = codex ]; }
t6ok "S28-AC-2: ... in the same state folder state/tr/issue/7: its marker is still there, its profile and harness files say codex (tr)" dl same_folder
UM=$UT/unattended.md
switch_line() {
	[ -s "$UM" ] && grep -E "$(pword anthropic)" "$UM" | grep -E "$(pword codex)" | grep -i 'conversation' | grep -qiE 'not available|unavailable'
}
t6ok "S28-AC-2: ... its rendered unattended.md has one line naming anthropic and codex that says the old conversation is not available (tr)" dl switch_line
no_marker() { [ -s "$UM" ] && ! grep -qE '@[A-Z]+(-[A-Z]+)?@' "$UM"; }
t6ok "S28-AC-2: ... no @MARKER@ is left in the rendered unattended.md (tr)" dl no_marker

echo "== S28-AC-2: a ready node with anthropic held and codex without roles starts nothing; the control starts on anthropic"
t6quiet nd 5
t6quiet ct 3
dl sh -c "[ \"\$(grep -cE ' start [^ ]*/state/ct/node/N01 ' '$T06/ct.calls' 2>/dev/null)\" -ge 1 ]"
nostart() { [ "$(t6starts nd)" = 0 ] && [ "$(s19ncalls nd)" = 0 ] && [ "$(cat "$UN/starts" 2>/dev/null || echo 0)" = 0 ] && ! t6logq "$SN" 'started N01'; }
t6ok "S28-AC-2: nd: five ticks, no start call of the fake harness for N01, no start used (starts 0), no start line" nostart
noturn() { [ "$(s19turns "$RN")" = 0 ] && [ ! -e "$RN/state/starts.json" ]; }
t6ok "S28-AC-2: nd: no turn is taken (no turn.py ask or took, no starts.json) while no profile can run the node" noturn
t6ok "S28-AC-2: nd: no FAILED is written" test -z "$(ls "$RN"/state/nd/node/*/FAILED 2>/dev/null)"
nocodex() { [ "$(execs nd)" = 0 ] && [ ! -e "$T06/cx-nd/argv" ] && ! t6logq "$SN" 'started N01'; }
t6ok "S28-AC-2: nd: no codex exec ran for the node and no status line says it started" nocodex
oneline() { [ "$(t6logn "$SN" 'no eligible profile runs')" = 1 ]; }
t6ok "S28-AC-2: nd: five ticks leave ONE status line that says no eligible profile runs the unit" oneline
line_names() { grep -E 'no eligible profile runs' "$SN/status.log" 2>/dev/null | grep -E "$(pword N01)" | grep -q 'harness codex lacks roles'; }
t6ok "S28-AC-2: nd: that line names the unit N01 and the reason: harness codex lacks roles" line_names
ctl_started() { [ "$(s19first ct N01)" = anthropic ] && [ "$(execs ct)" = 0 ]; }
t6ok "S28-AC-2: control: the same node with anthropic free starts on anthropic (the fake harness), no codex exec (ct)" ctl_started
echo "== S28-AC-2: an idle node session past its reset resumes under a session cap, as it does without codex in the order"
ctl_resumed() { [ "$(s19resumes wc N01)" -ge 1 ]; }
t6ok "S28-AC-2: control: SCHED_PROFILES=work,work2 (both with roles), the same idle session at the same cap: it is resumed (wc)" dl ctl_resumed
idle_resumed() { [ "$(s19resumes wk N01)" = 1 ] && grep -qE "^resume [^ ]*/state/wk/node/N01 sid-old " "$(s19hlog wk)"; }
t6ok "S28-AC-2: SCHED_PROFILES=work,codex, work at its one session (the idle one): the idle node session is resumed with its conversation (wk)" dl idle_resumed
idle_nofresh() { [ "$(t6starts wk N01)" = 0 ] && [ "$(execs wk)" = 0 ] && [ ! -e "$(s19unit "$RW" wk N01)/FAILED" ]; }
t6ok "S28-AC-2: ... no fresh start of N01 and no codex exec, no FAILED (wk)" idle_nofresh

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
