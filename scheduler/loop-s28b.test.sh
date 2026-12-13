#!/bin/bash
# S28-AC-2, the two cases of the whole-node review's findings (they moved here from loop-s28.test.sh, which stays within its
# file budget): the roles check of a loop with SCHED_PROFILES=<profile>,codex selects as launch does. The world is the S19
# fixture (testdata/lib/loop-s19*.sh on loop-t06.sh): the profiles `work` and `work2` run the fake harness, and the built-in
# profile `codex` (no roles) runs the real Codex backend over S25's fake `codex` on PATH (a wrapper that logs each exec). Two
# loops (the soft-hold case is in loop-s28c.test.sh), each with a root of its own, both running at the same time:
#   wk  an idle NODE session of N01 on `work` (MAX_SESSIONS=1: its own session fills the cap) past its reset, SCHED_PROFILES=
#       work,codex: the session is resumed with its conversation (sid-old); the first line of the fake harness's log for N01 is
#       that resume, and when it appears no codex exec has run (the resumed session ends rc 0 with no PR, and the loop then
#       starts N01 fresh a few seconds later as it does without codex: that is not checked); no FAILED
#   wc  the control: the same idle session, SCHED_PROFILES=work,work2 (both with roles): it is resumed
#   sh scheduler/loop-s28b.test.sh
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

RK=$(t6root k) RW=$(t6root x)
s19profile work MAX_SESSIONS=1 HARNESS=fake
s19profile work2 HARNESS=fake   # the control's second profile: it has roles, so the throttle is open there as with codex, and nothing is held
# wk, wc: an idle NODE session on `work` (MAX_SESSIONS=1, its own session fills the cap) past its reset; wc is the control (work,work2: both have roles)
s19wt "$RW" wk N01 && s19idle "$RW" wk N01 work && pass "S28 setup: wk: N01's session on work is idle by the usage limit, its reset was 5 minutes ago" ||
	fail "S28 setup: wk: N01's session on work is idle by the usage limit, its reset was 5 minutes ago"
s19wt "$RK" wc N01 && s19idle "$RK" wc N01 work && pass "S28 setup: wc: N01's session on work is idle by the usage limit, its reset was 5 minutes ago" ||
	fail "S28 setup: wc: N01's session on work is idle by the usage limit, its reset was 5 minutes ago"
mapfile -t CXW < <(cxenv wk)
s19loop "$RW" wk SCHED_PROFILES=work,codex SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0 "${CXW[@]}"
s19loop "$RK" wc SCHED_PROFILES=work,work2 SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0
DL=$(($(date +%s) + 90))

pword() { printf '(^|[^A-Za-z0-9._-])%s([^A-Za-z0-9._-]|$)' "$1"; }
execs() { grep -c . "$T06/cx-$1.execs" 2>/dev/null || true; }
echo "== S28-AC-2: an idle node session past its reset resumes under a session cap, as it does without codex in the order"
ctl_resumed() { [ "$(s19resumes wc N01)" -ge 1 ]; }
t6ok "S28-AC-2: control: SCHED_PROFILES=work,work2 (both with roles), the same idle session at the same cap: it is resumed (wc)" dl ctl_resumed
# wk_first (called by every poll of the resume check, from its first one): the first log line of N01 and the codex execs counted when
# it was first seen; it is not read again once seen
WK_FIRST='' WK_EXECS='' WK_FAILED=''
wk_first() {
	[ -z "$WK_FIRST" ] || return 0
	local f
	f=$(grep -E "^(start|resume) [^ ]*/state/wk/node/N01 " "$(s19hlog wk)" 2>/dev/null | head -n 1)
	[ -z "$f" ] || { WK_FIRST=$f; WK_EXECS=$(execs wk); if [ -e "$(s19unit "$RW" wk N01)/FAILED" ]; then WK_FAILED=1; else WK_FAILED=0; fi; }
}
idle_resumed() { wk_first; [ -n "$WK_FIRST" ] && [ "$(s19resumes wk N01)" = 1 ] && grep -qE "^resume [^ ]*/state/wk/node/N01 sid-old " "$(s19hlog wk)"; }
t6ok "S28-AC-2: SCHED_PROFILES=work,codex, work at its one session (the idle one): the idle node session is resumed with its conversation (wk)" dl idle_resumed
# idle_nofresh: the first line of the fake harness's log for N01 is the resume (so no fresh start of N01 came before it), no codex
# exec had run when that line was first seen (WK_EXECS is read by the poll that sees it, not at the end of the file: the
# resumed session ends rc 0 without a PR and the loop then starts N01 fresh, as base does), and no FAILED
idle_nofresh() {
	local why=''
	case $WK_FIRST in "resume "*) ;; *) why="the first line for N01 is not the resume: [${WK_FIRST:-<no line>}]" ;; esac
	[ "$WK_EXECS" = 0 ] || why="${why}${why:+; }$WK_EXECS Codex exec(s) before the first resume"
	[ "$WK_FAILED" = 0 ] || why="${why}${why:+; }FAILED was on disk at the first resume"
	[ -z "$why" ] || { printf '      idle_nofresh: %s\n' "$why"; return 1; }
	return 0
}
t6ok "S28-AC-2: ... no fresh start of N01 and no codex exec before the first resume of N01, no FAILED (wk)" idle_nofresh

# D33-AC-1: idle_nofresh reports each failed condition with its observed value, and its answer is the base assertion's:
# the same three requirements, in the same order, in one check. The cases drive the diagnostic with inputs only (no loop);
# d33_base keeps the base assertion for the comparison.
d33_base() { case $WK_FIRST in "resume "*) ;; *) return 1 ;; esac; [ "$WK_EXECS" = 0 ] && [ "$WK_FAILED" = 0 ]; }
d33_diag() { # FIRST EXECS FAILED: sets d33_rc (idle_nofresh's) and d33_out (its report)
	local r
	WK_FIRST=$1 WK_EXECS=$2 WK_FAILED=$3
	d33_out=$(idle_nofresh 2>&1); d33_rc=$?
	WK_FIRST=$1 WK_EXECS=$2 WK_FAILED=$3
	d33_base; r=$?
	[ "$d33_rc" = "$r" ] || { d33_out="the base assertion gives $r, the diagnostic $d33_rc"; d33_rc=x; }
}
d33_case() { # NAME FIRST EXECS FAILED WANT-RC WANT-REGEX (empty: no output)
	local name=$1 rc=$5 rx=$6 bad=''
	d33_diag "$2" "$3" "$4"
	[ "$d33_rc" = "$rc" ] || bad="rc $d33_rc, want $rc"
	if [ -n "$rx" ]; then printf '%s\n' "$d33_out" | grep -qE -- "$rx" || bad="$bad; report [$d33_out] does not match [$rx]"
	else [ -z "$d33_out" ] || bad="$bad; report [$d33_out] on success"
	fi
	if [ -z "$bad" ]; then pass "D33-AC-1: $name"; else fail "D33-AC-1: $name ($bad)"; fi
}
d33_r='resume /s/state/wk/node/N01 sid-old p'
d33_s='start /s/state/wk/node/N01 p'
d33_case "the base case passes silently: the resume first, no codex exec, no FAILED" "$d33_r" 0 0 0 ''
d33_case "a fresh start first: the report names the line and its value" "$d33_s" 0 0 1 'first line for N01 is not the resume: \[start /s/state/wk/node/N01 p\]'
d33_case "one Codex exec before the resume: the report names the count" "$d33_r" 1 0 1 'idle_nofresh: 1 Codex exec\(s\) before the first resume'
d33_case "FAILED on disk at the resume: the report says so" "$d33_r" 0 1 1 'FAILED was on disk at the first resume'
d33_case "a fresh start and two Codex execs: the report names both values" "$d33_s" 2 0 1 'first line.*\[start [^]]*\]; 2 Codex exec'
d33_case "a fresh start and FAILED: the report names both" "$d33_s" 0 1 1 'first line.*; FAILED was on disk'
d33_case "three Codex execs and FAILED: the report names both" "$d33_r" 3 1 1 '3 Codex exec\(s\) before the first resume; FAILED was on disk'
d33_case "all three fail: the report names all three values" "$d33_s" 1 1 1 'first line.*; 1 Codex exec.*; FAILED was on disk'

# D33-AC-2 (the correction): idle_resumed's poll captures N01's first log line and then reads the resume count in a second
# read of the same log; when the resume line lands between the two, the poll must wait one more poll (return false with
# nothing captured) instead of passing with WK_FIRST never set, which the next idle_nofresh scores as a failure. Staged in
# a subshell with inputs only (no loop): this poll's capture ran before the line landed (wk_first a no-op, WK_FIRST empty),
# and the resume is in the scratch harness log by the second read.
d33_rl=$T06/D33-race.log
d33_race_poll() { # FIRST: idle_resumed's answer in this poll; this poll's capture saw no line (FIRST empty) or FIRST
	(
		WK_FIRST=$1 WK_EXECS='' WK_FAILED=''
		wk_first() { :; }
		s19resumes() { printf '%s' 1; }
		s19hlog() { printf '%s\n' "$d33_rl"; }
		idle_resumed
	)
}
if ! printf '%s\n' "$d33_r" >"$d33_rl" || [ ! -s "$d33_rl" ]; then
	fail "D33-AC-2: the resume poll waits when the resume line lands after its capture (the scratch harness log was not written)"
else
	d33_bad='' d33_ctl=''
	d33_race_poll '' && d33_bad='returned true with the first line never captured'
	d33_race_poll "$d33_r" || d33_ctl='the positive control returned false with the first line captured'
	if [ -z "$d33_bad" ] && [ -z "$d33_ctl" ]; then
		pass "D33-AC-2: the resume poll waits when the resume line lands after its capture, and passes when the line was captured"
	else
		fail "D33-AC-2: the resume poll waits when the resume line lands after its capture (${d33_bad:-$d33_ctl})"
	fi
fi
d33_case "no line at all: the report shows the <no line> observed value" '' 0 0 1 'first line for N01 is not the resume: \[<no line>\]'

t6done
