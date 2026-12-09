#!/bin/sh
# S26 Codex as an inference profile: a profile selects its harness. Later slices append their sections below (S26-AC-8 and
# S26-AC-2 cases); each slice has its own marked section. Every missing piece is a FAIL line of its own; the file runs to its
# end whatever is missing. All scratch is under the folder S26 of this file's mktemp directory.
#
# S26 slice 1: S26-AC-1 (profile -> harness, the key check), S26-AC-3 (the resume refusal), S26-AC-6 (no change).
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness/codex
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|ANTHROPIC_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN GITHUB_TOKEN
TZ=UTC; export TZ
S=$tmp/S26
mkdir -p "$S"

ck() { n=$1; shift; if "$@" >"$S/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 6 "$S/ck.out" | sed 's/^/    /'; fi; }

echo "--- S26 slice 1: fixtures"
tok=tok-S26-OAUTH-4711
ch=$S/codexhome
mkdir -p "$ch" && echo chatgpt >"$ch/fake-login"
# home: the profile files of the cases; no file named codex. home2: a file named codex with exactly the three tier keys.
home=$S/home
home2=$S/home2
for h in "$home" "$home2"; do
	mkdir -p "$h/.config/noodlebot/profiles"
	printf '%s\n' "$tok" >"$h/.config/noodlebot/oauth-token"
done
printf 'dsk-S26-SECRET\n' >"$home/.config/noodlebot/deepseek-key"
mkprof() { h=$1 n=$2; shift 2; printf '%s\n' "$@" >"$h/.config/noodlebot/profiles/$n"; }
tiers='MODEL_HAIKU=gpt-mark-haiku MODEL_SONNET=gpt-mark-sonnet MODEL_OPUS=gpt-mark-opus'
# shellcheck disable=SC2086
mkprof "$home" mycodex HARNESS=codex $tiers
mkprof "$home" deepseek AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" \
	MODEL=ds-model MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus MODEL_SUBAGENT=ds-subagent
# shellcheck disable=SC2086
mkprof "$home" bad-harness HARNESS=SECRETVAL-S26-HARNESS $tiers
for k in AUTH BASE_URL TOKEN_FILE MODEL MODEL_SUBAGENT; do
	n=bad-$(echo "$k" | tr 'A-Z_' 'a-z-')
	# shellcheck disable=SC2086
	mkprof "$home" "$n" HARNESS=codex $tiers "$k=SECRETVAL-S26-$k"
done
# shellcheck disable=SC2086
mkprof "$home2" codex $tiers
mkdir -p "$S/bin"
cat >"$S/bin/claude" <<'SH'
#!/bin/sh
rec=${FAKE_CLAUDE_REC:?FAKE_CLAUDE_REC}
mkdir -p "$rec"
{ echo "--- call"; for a in "$@"; do printf '%s\n' "$a"; done; } >>"$rec/argv"
{ echo "--- call"; env | sort; } >>"$rec/env"
[ -z "${FAKE_CLAUDE_STREAM:-}" ] || cat "$FAKE_CLAUDE_STREAM"
exit 0
SH
chmod +x "$S/bin/claude"
wt=$S/wt
mkdir -p "$wt" && git -C "$wt" init -q && echo tracked >"$wt/file.txt" && git -C "$wt" add file.txt \
	&& git -C "$wt" -c user.name=t -c user.email=t@t commit -q -m one
sid=0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b

# hp <home> <profile or ""> <harness or ""> <harness.py arguments>: harness.py under that selection, over the fake codex and claude.
hp() {
	h=$1 p=$2 s=$3; shift 3
	env -u SCHED_PROFILE -u SCHED_HARNESS ${p:+SCHED_PROFILE=$p} ${s:+SCHED_HARNESS=$s} HOME="$h" CODEX_HOME="$ch" \
		PATH="$fx:$S/bin:$PATH" python3 -I "$src/harness.py" "$@"
}
# isout <expected stdout> <command...>: the command prints exactly that (its exit code is not looked at).
isout() { want=$1; shift; got=$("$@" 2>/dev/null); [ "$got" = "$want" ] || { echo "printed '$got', expected '$want'"; return 1; }; }
# isrc <expected exit> <command...>
isrc() { want=$1; shift; "$@" >"$S/o" 2>"$S/e"; rc=$?; [ "$rc" = "$want" ] || { echo "exit $rc, expected $want"; head -n 3 "$S/e"; return 1; }; }
# rs <tag> <home> [env assignment...]: one run-session.sh start with the selection of the assignments (SCHED_PROFILE and
# SCHED_HARNESS are unset first); its records are in $l (the fake codex) and $l/claude (the fake claude), its state folder is $d.
rs() {
	tag=$1 h=$2; shift 2
	l=$S/log-$tag d=$S/state-$tag
	mkdir -p "$l" "$d"
	printf 'You are unattended.\n' >"$d/unattended.md"
	env -u SCHED_PROFILE -u SCHED_HARNESS HOME="$h" PATH="$fx:$S/bin:$PATH" CODEX_HOME="$ch" FAKE_CODEX_LOG="$l" \
		FAKE_CODEX_OUTPUT="$fx/normal.jsonl" FAKE_CLAUDE_REC="$l/claude" FAKE_CLAUDE_STREAM="$src/testdata/harness/normal.jsonl" \
		OPENAI_API_KEY=MK-openai CODEX_API_KEY=MK-codexkey GH_TOKEN=MK-gh "$@" \
		timeout -k 1 20 bash "$src/run-session.sh" "$wt" "$d" '$node B03' >"$d/session.jsonl" 2>"$d/stderr"
}
ranCodex() { [ -s "$l/argv" ] || { echo "the fake codex ran no exec"; return 1; }; }
noCodex() { [ ! -e "$l/argv" ] || { echo "the fake codex ran an exec"; return 1; }; }
ranClaude() { [ -s "$l/claude/env" ] || { echo "the fake claude was not called"; return 1; }; }
noClaude() { [ ! -e "$l/claude/env" ] || { echo "the fake claude was called"; return 1; }; }
filesays() { [ "$(cat "$1" 2>/dev/null)" = "$2" ] || { echo "$1 says '$(cat "$1" 2>/dev/null)', expected '$2'"; return 1; }; }

echo "--- S26-AC-1: the profile selects the harness"
ck "S26-AC-1: SCHED_PROFILE=codex, no SCHED_HARNESS, no profile file: harness.py name prints codex" isout codex hp "$home" codex "" name
ck "S26-AC-1: SCHED_PROFILE=codex, no SCHED_HARNESS, no profile file: harness.py profile prints codex" isout codex hp "$home" codex "" profile
ck "S26-AC-1: SCHED_PROFILE=codex, no SCHED_HARNESS, no profile file: preflight exits 0 (a ChatGPT login)" isrc 0 hp "$home" codex "" preflight
rs a1 "$home" SCHED_PROFILE=codex
ck "S26-AC-1: SCHED_PROFILE=codex alone: a run-session.sh start runs the fake codex" ranCodex
ck "S26-AC-1: SCHED_PROFILE=codex alone: ... and not the fake claude" noClaude
ck "S26-AC-1: SCHED_PROFILE=codex alone: state harness is codex" filesays "$d/harness" codex
ck "S26-AC-1: SCHED_PROFILE=codex alone: state profile is codex" filesays "$d/profile" codex
ck "S26-AC-1: SCHED_PROFILE=codex alone: session.rc is 0" filesays "$d/session.rc" 0

ck "S26-AC-1: profile file mycodex (HARNESS=codex): harness.py name prints codex" isout codex hp "$home" mycodex "" name
ck "S26-AC-1: profile file mycodex (HARNESS=codex): harness.py profile prints mycodex" isout mycodex hp "$home" mycodex "" profile
ck "S26-AC-1: profile file mycodex (HARNESS=codex): preflight exits 0" isrc 0 hp "$home" mycodex "" preflight
ck "S26-AC-1: profile file mycodex under SCHED_HARNESS=claude-code: the file's HARNESS wins, name prints codex" \
	isout codex hp "$home" mycodex claude-code name
rs a2 "$home" SCHED_PROFILE=mycodex
ck "S26-AC-1: profile file mycodex: a run-session.sh start runs the fake codex" ranCodex
ck "S26-AC-1: profile file mycodex: ... and not the fake claude" noClaude
ck "S26-AC-1: profile file mycodex: state harness is codex" filesays "$d/harness" codex
ck "S26-AC-1: profile file mycodex: state profile is mycodex" filesays "$d/profile" mycodex

ck "S26-AC-1: a file named codex with exactly the three tier keys: name prints codex" isout codex hp "$home2" codex "" name
ck "S26-AC-1: a file named codex with exactly the three tier keys: preflight exits 0" isrc 0 hp "$home2" codex "" preflight

ck "S26-AC-1: no SCHED_PROFILE, no SCHED_HARNESS: name is claude-code" isout claude-code hp "$home" "" "" name
ck "S26-AC-1: SCHED_PROFILE=anthropic: name is claude-code" isout claude-code hp "$home" anthropic "" name
ck "S26-AC-1: SCHED_PROFILE=deepseek (no HARNESS key): name is claude-code" isout claude-code hp "$home" deepseek "" name
ck "S26-AC-1: SCHED_PROFILE=deepseek (no HARNESS key): profile prints deepseek" isout deepseek hp "$home" deepseek "" profile
ck "S26-AC-1: SCHED_PROFILE=deepseek, SCHED_HARNESS=fake (no HARNESS key): name is fake" isout fake hp "$home" deepseek fake name
ck "S26-AC-1: SCHED_PROFILE=deepseek, SCHED_HARNESS=fake (no HARNESS key): profile prints deepseek" isout deepseek hp "$home" deepseek fake profile
ck "S26-AC-1: no profile, SCHED_HARNESS=fake: name is fake" isout fake hp "$home" "" fake name

# badpf <profile> <key> <value>: preflight exits 2, its stderr names the profile and the key and never holds the value.
badpf() {
	hp "$home" "$1" "" preflight >"$S/o" 2>"$S/e"; rc=$?
	[ "$rc" = 2 ] || { echo "exit $rc, expected 2"; head -n 3 "$S/e"; return 1; }
	grep -qF -- "$1" "$S/e" || { echo "stderr does not name the profile $1: $(head -n 2 "$S/e")"; return 1; }
	grep -qw -- "$2" "$S/e" || { echo "stderr does not name the key $2: $(head -n 2 "$S/e")"; return 1; }
	! grep -qF -- "$3" "$S/e" || { echo "stderr holds the value $3"; return 1; }
}
ck "S26-AC-1: an unknown HARNESS: preflight exits 2 naming the profile and HARNESS, not the value" \
	badpf bad-harness HARNESS SECRETVAL-S26-HARNESS
for k in AUTH BASE_URL TOKEN_FILE MODEL MODEL_SUBAGENT; do
	n=bad-$(echo "$k" | tr 'A-Z_' 'a-z-')
	ck "S26-AC-1: under HARNESS=codex the key $k: preflight exits 2 naming the profile $n and $k, not the value" \
		badpf "$n" "$k" "SECRETVAL-S26-$k"
done
ck "S26-AC-1: a profile with an unknown HARNESS: harness.py profile exits 2" isrc 2 hp "$home" bad-harness "" profile
ck "S26-AC-1: a codex profile with AUTH: harness.py profile exits 2" isrc 2 hp "$home" bad-auth "" profile
rs a3 "$home" SCHED_PROFILE=bad-auth
ck "S26-AC-1: a codex profile with AUTH: a run-session.sh start writes session.rc 2" filesays "$d/session.rc" 2
ck "S26-AC-1: a codex profile with AUTH: ... runs no codex" noCodex
ck "S26-AC-1: a codex profile with AUTH: ... and no claude" noClaude
rs a4 "$home" SCHED_PROFILE=bad-harness
ck "S26-AC-1: a profile with an unknown HARNESS: a start writes session.rc 2" filesays "$d/session.rc" 2
ck "S26-AC-1: a profile with an unknown HARNESS: ... runs no codex and no claude" sh -c '[ ! -e "$1/argv" ] && [ ! -e "$1/claude/env" ]' sh "$l"

echo "--- S26-AC-3: harness.py resume of a folder recorded under another harness"
# rsm <tag> <home> <recorded harness> [env assignment...]: harness.py resume of a state folder recording that harness, the
# selection of the assignments (SCHED_PROFILE and SCHED_HARNESS are unset first); sets RSM_RC; records in $l, folder $d.
rsm() {
	tag=$1 h=$2 hv=$3; shift 3
	l=$S/log-$tag d=$S/state-$tag
	mkdir -p "$l" "$d"
	printf 'You are unattended.\n' >"$d/unattended.md"
	echo "$hv" >"$d/harness"; : >"$d/session.jsonl"
	env -u SCHED_PROFILE -u SCHED_HARNESS HOME="$h" PATH="$fx:$S/bin:$PATH" CODEX_HOME="$ch" FAKE_CODEX_LOG="$l" \
		FAKE_CODEX_OUTPUT="$fx/resumed-2.jsonl" FAKE_CLAUDE_REC="$l/claude" FAKE_CLAUDE_STREAM="$src/testdata/harness/normal.jsonl" \
		"$@" timeout -k 1 20 python3 -I "$src/harness.py" resume "$wt" "$d" "$sid" 'RESUME-PROMPT-S26' >"$d/out" 2>"$d/err"
	RSM_RC=$?
}
refused() {
	[ "$RSM_RC" = 2 ] || { echo "exit $RSM_RC, expected 2"; return 1; }
	[ -s "$d/err" ] || { echo "no message on stderr"; return 1; }
	noCodex && noClaude
}
tail3() {
	[ "$RSM_RC" = 0 ] || { echo "exit $RSM_RC, expected 0: $(tail -n 3 "$d/err")"; return 1; }
	python3 -I -c '
import sys
a = [x.decode() for x in open(sys.argv[1], "rb").read().split(b"\0")[:-1]]
if a[-3:] != ["resume", sys.argv[2], sys.argv[3]]:
    sys.exit("argv does not end with resume <id> <prompt>: " + repr(a[-4:]))' "$l/argv" "$sid" RESUME-PROMPT-S26
}
rsm r1 "$home" claude-code SCHED_PROFILE=codex
ck "S26-AC-3: a claude-code folder under SCHED_PROFILE=codex: no command runs, exit 2, a message" refused
rsm r2 "$home" claude-code SCHED_PROFILE=mycodex
ck "S26-AC-3: a claude-code folder under the codex profile file mycodex: no command runs, exit 2, a message" refused
rsm r3 "$home" codex
ck "S26-AC-3: a codex folder under the default (anthropic) profile: no command runs, exit 2, a message" refused
rsm r4 "$home" codex SCHED_PROFILE=deepseek
ck "S26-AC-3: a codex folder under the claude-code profile deepseek: no command runs, exit 2, a message" refused
rsm r5 "$home" codex SCHED_PROFILE=codex
ck "S26-AC-3: a codex folder under SCHED_PROFILE=codex: the same harness resumes (fake codex, exit 0)" ranCodex
ck "S26-AC-3: ... argv ends with resume <id> <prompt>, exit 0" tail3
rsm r6 "$home" codex SCHED_PROFILE=mycodex
ck "S26-AC-3: a codex folder under the codex profile file mycodex: the same harness resumes (fake codex)" ranCodex
ck "S26-AC-3: ... argv ends with resume <id> <prompt>, exit 0" tail3
# the S25 way, unchanged: the folder's harness and the selected backend agree under SCHED_HARNESS=codex alone
rsm r7 "$home" codex SCHED_HARNESS=codex
ck "S26-AC-3: a codex folder under SCHED_HARNESS=codex alone resumes as before (fake codex, exit 0)" tail3

echo "--- S26-AC-6: no HARNESS key and no codex profile: the sessions are unchanged"
# nopaid: the claude child's environment holds no Codex variable.
nocodexvars() { ! grep -qE '^(OPENAI_API_KEY|CODEX_API_KEY)=' "$l/claude/env" || { echo "a Codex variable is in the claude env"; return 1; }; }
claudeenv() { grep -qx -- "$1" "$l/claude/env" || { echo "the claude env lacks $1"; return 1; }; }
for sel in unset anthropic deepseek; do
	case $sel in unset) set -- ;; *) set -- SCHED_PROFILE=$sel ;; esac
	rs c-$sel "$home" "$@"
	ck "S26-AC-6: profile $sel, no HARNESS: a start runs the fake claude" ranClaude
	ck "S26-AC-6: profile $sel, no HARNESS: ... and not the fake codex" noCodex
	ck "S26-AC-6: profile $sel, no HARNESS: state harness is claude-code" filesays "$d/harness" claude-code
	ck "S26-AC-6: profile $sel, no HARNESS: no OPENAI_API_KEY or CODEX_API_KEY in the claude env" nocodexvars
	ck "S26-AC-6: profile $sel, no HARNESS: session.rc is 0" filesays "$d/session.rc" 0
	case $sel in deepseek) ;; *)
		ck "S26-AC-6: profile $sel: the claude env holds the OAuth token of the oauth-token file" claudeenv "CLAUDE_CODE_OAUTH_TOKEN=$tok" ;;
	esac
done
rs c-ds "$home" SCHED_PROFILE=deepseek
ck "S26-AC-6: deepseek (no HARNESS): the claude env holds the profile's endpoint" claudeenv "ANTHROPIC_BASE_URL=https://deepseek.example/anthropic"
rs c-fake "$home" SCHED_PROFILE=deepseek SCHED_HARNESS=fake FAKE_HARNESS_LOG="$S/fake-harness.log" \
	FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events"
ck "S26-AC-6: SCHED_HARNESS=fake with a profile with no HARNESS: the fake harness ran the start" \
	sh -c 'grep -q "^start " "$1" 2>/dev/null' sh "$S/fake-harness.log"
ck "S26-AC-6: SCHED_HARNESS=fake with a profile with no HARNESS: state harness is fake" filesays "$d/harness" fake
ck "S26-AC-6: SCHED_HARNESS=fake with a profile with no HARNESS: no claude and no codex ran" sh -c '[ ! -e "$1/claude/env" ] && [ ! -e "$1/argv" ]' sh "$l"

echo "--- S26 slice 1 fix: read-only ops survive a refused profile file; resume refusal reads the folder as state_backend; no blocking on a FIFO profile"
# F1: only the checks (preflight, profile) and the start paths exit 2 for a profile file with a refused key; the read-only ops
# resolve a harness (the refused keys are ignored; an unknown HARNESS falls back to SCHED_HARNESS, here unset: claude-code).
mkprof "$home" fx-bogus HARNESS=bogus
mkprof "$home" fx-auth HARNESS=codex AUTH=oauth
# ro01 <expected stdout or ""> <profile> <harness.py arguments>: the op exits 0 or 1 (never 2, not killed), printing that when given.
ro01() {
	want=$1 p=$2; shift 2
	got=$(timeout -k 1 20 env -u SCHED_PROFILE -u SCHED_HARNESS SCHED_PROFILE="$p" HOME="$home" CODEX_HOME="$ch" \
		PATH="$fx:$S/bin:$PATH" python3 -I "$src/harness.py" "$@" 2>"$S/e"); rc=$?
	case $rc in 0 | 1) ;; *) echo "exit $rc, expected 0 or 1: $(head -n 2 "$S/e")"; return 1 ;; esac
	[ -z "$want" ] || [ "$got" = "$want" ] || { echo "printed '$got', expected '$want'"; return 1; }
}
for pf in fx-bogus:claude-code fx-auth:codex; do
	p=${pf%%:*} w=${pf#*:}
	ck "S26-AC-1 fix (F1): profile $p: harness.py name exits 0 and prints $w" ro01 "$w" "$p" name
	ck "S26-AC-1 fix (F1): profile $p: harness.py capabilities exits 0 or 1, not 2" ro01 "" "$p" capabilities
	ck "S26-AC-1 fix (F1): profile $p: harness.py skill-command node '--feedback 0' exits 0 or 1, not 2" ro01 "" "$p" skill-command node '--feedback 0'
	ck "S26-AC-1 fix (F1): profile $p: harness.py match-pattern X exits 0 or 1, not 2" ro01 "" "$p" match-pattern X
	ck "S26-AC-1 fix (F1): profile $p: harness.py matches X 'some cmdline' exits 0 or 1, not 2" ro01 "" "$p" matches X 'some cmdline'
	ck "S26-AC-1 fix (F1): profile $p: harness.py preflight still exits 2" isrc 2 hp "$home" "$p" "" preflight
	ck "S26-AC-1 fix (F1): profile $p: harness.py profile still exits 2" isrc 2 hp "$home" "$p" "" profile
done

# F2: a folder whose harness file names no backend is a claude-code folder (state_backend), not a mismatch.
rsm r8 "$home" nonsense
ck "S26-AC-3 fix (F2): a folder recording a name that is no backend, default profile: not refused, the claude backend runs (fake claude called)" \
	sh -c '[ "$1" != 2 ] && [ -s "$2/claude/env" ]' sh "$RSM_RC" "$l"
ck "S26-AC-3 fix (F2): ... and no codex ran" noCodex
rsm r9 "$home" nonsense SCHED_PROFILE=codex
ck "S26-AC-3 fix (F2): a folder recording a name that is no backend, SCHED_PROFILE=codex: refused (exit 2, a message, no command)" refused

# F3: a profile that is a FIFO is read as no settings, never blocks.
mkfifo "$home/.config/noodlebot/profiles/fx-fifo" 2>/dev/null || : >"$S/mkfifo-failed"
fifoname() {
	[ ! -e "$S/mkfifo-failed" ] || { echo "mkfifo failed"; return 1; }
	got=$(timeout -k 1 10 env -u SCHED_PROFILE -u SCHED_HARNESS SCHED_PROFILE=fx-fifo HOME="$home" CODEX_HOME="$ch" \
		PATH="$fx:$S/bin:$PATH" python3 -I "$src/harness.py" name 2>"$S/e" </dev/null); rc=$?
	[ "$rc" != 124 ] || { echo "harness.py name blocked on the FIFO profile (timeout)"; return 1; }
	[ "$rc" = 0 ] || { echo "exit $rc, expected 0: $(head -n 2 "$S/e")"; return 1; }
	[ "$got" = claude-code ] || { echo "printed '$got', expected claude-code"; return 1; }
}
ck "S26-AC-1 fix (F3): SCHED_PROFILE=<a FIFO profile>: harness.py name returns within 10 s, exit 0, claude-code" fifoname

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
