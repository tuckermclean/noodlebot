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

echo "--- S26 slice 3: S26-AC-8 a Codex session's model and effort from the policy copy"
# S26-AC-8: harness.py exec-start and exec-resume (run-session.sh's stage 1) under a codex profile, with the policy copy named by
# NOODLEBOT_MODELS and the role by NOODLEBOT_MODEL_ROLE (what run-session.sh exports). The profile maps each tier to a marker GPT model.
pl=$(cd "$src/../plugin" && pwd)
# the caller's own environment may name Claude (a session variable such as AI_AGENT=claude-code): it is not what the cases look at
for v in $(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=\(haiku\|sonnet\|opus\|claude-.*\)$/\1/p'); do
	unset "$v"
done
mkprof "$home" onlysonnet HARNESS=codex MODEL_SONNET=gpt-mark-sonnet
cat >"$S/chk.py" <<'PY'
import sys
mode, path = sys.argv[1], sys.argv[2]
aliases = ("haiku", "sonnet", "opus")
raw = open(path, "rb").read()


def bad(v):
    return v in aliases or v.startswith("claude-")


def layout(a, kind):
    if kind == "resume":
        if a[-3:-2] != ["resume"] or "resume" in a[:-3]:
            sys.exit("argv does not end with resume <id> <prompt>: " + repr(a[-4:]))
        return a[:-3]
    if "resume" in a:
        sys.exit("a start argv holds resume")
    return a[:-1]


if mode in ("model", "effort", "none", "alias-argv"):
    a = [x.decode() for x in raw.split(b"\0")[:-1]]
if mode == "model":
    opts = layout(a, sys.argv[3])
    if opts.count("--model") != 1 or opts[opts.index("--model") + 1:][:1] != [sys.argv[4]]:
        sys.exit("expected exactly one --model %s before the prompt (and any resume): %r" % (sys.argv[4], [x for x in a if x.startswith("-") or x.startswith("gpt")]))
elif mode == "effort":
    opts = layout(a, sys.argv[3])
    pairs = [i for i in range(len(opts) - 1) if opts[i] == "-c" and opts[i + 1].startswith("model_reasoning_effort=")]
    if len(pairs) != 1 or opts[pairs[0] + 1] != "model_reasoning_effort=" + sys.argv[4]:
        sys.exit("expected exactly one -c model_reasoning_effort=%s before the prompt (and any resume): %r" % (sys.argv[4], [opts[i + 1] for i in pairs]))
elif mode == "none":
    if "--model" in a or any("model_reasoning_effort" in x for x in a):
        sys.exit("argv carries --model or model_reasoning_effort: " + repr([x for x in a if x == "--model" or "model_reasoning_effort" in x]))
elif mode == "alias-argv":
    hits = [x for x in a if bad(x) or bad(x.partition("=")[2])]
    if hits:
        sys.exit("a tier alias or claude- id is an argv value: " + repr(hits))
elif mode == "alias-env":
    hits = [ln.split("=", 1)[0] for ln in raw.decode("utf-8", "replace").splitlines() if "=" in ln and bad(ln.split("=", 1)[1])]
    if hits:
        sys.exit("a tier alias or claude- id is an environment value of: " + repr(hits))
else:
    if mode not in ("model", "effort", "none", "alias-argv", "alias-env"):
        sys.exit("unknown mode")
PY
# mkpol <file> <tester tier> <tester effort>: a valid policy (S23's shape); the other roles sonnet/medium
mkpol() {
	f=$1; mkdir -p "$(dirname "$f")"
	{
		printf '{"version": 1'
		for r in orchestrator triage tester slice_reviewer final_reviewer pickup; do
			if [ "$r" = tester ]; then printf ', "%s": {"model": "%s", "effort": "%s"}' "$r" "$2" "$3"
			else printf ', "%s": {"model": "sonnet", "effort": "medium"}' "$r"; fi
		done
		printf ', "implementer": {"ladder": [{"model": "haiku", "effort": "medium"}]}}\n'
	} >"$f"
}
# cx <tag> <start|resume> <home> <profile> [env assignment...]: harness.py exec-start or exec-resume (the fake codex is exec'd) under
# that profile; sets CX_RC; the fake codex's records are in $l, the state folder (recording codex) is $d, stderr is $d/err.
cx() {
	tag=$1 op=$2 h=$3 p=$4; shift 4
	l=$S/log-$tag d=$S/state-$tag
	mkdir -p "$l" "$d"
	printf 'You are unattended.\n' >"$d/unattended.md"; echo codex >"$d/harness"; : >"$d/session.jsonl"
	case $op in start) opa="START-PROMPT-S26 $d/unattended.md $pl" ;; *) opa="$sid RESUME-PROMPT-S26" ;; esac
	# shellcheck disable=SC2086
	env -u SCHED_PROFILE -u SCHED_HARNESS -u NOODLEBOT_MODELS -u NOODLEBOT_MODEL_ROLE SCHED_PROFILE="$p" HOME="$h" CODEX_HOME="$ch" \
		PATH="$fx:$S/bin:$PATH" FAKE_CODEX_LOG="$l" FAKE_CODEX_OUTPUT="$fx/normal.jsonl" "$@" \
		timeout -k 1 20 python3 -I "$src/harness.py" "exec-$op" "$d/agent.pid" "$wt" "$d" $opa >"$d/out" 2>"$d/err" </dev/null
	CX_RC=$?
}
chk() { python3 -I "$S/chk.py" "$@"; }
cnt=0
for op in start resume; do
	for row in haiku:low:codex:home2 sonnet:medium:mycodex:home opus:high:codex:home2 haiku:xhigh:mycodex:home sonnet:max:codex:home2; do
		tier=${row%%:*}; rest=${row#*:}; eff=${rest%%:*}; rest=${rest#*:}; prof=${rest%%:*}; hk=${rest#*:}
		case $hk in home) h=$home ;; *) h=$home2 ;; esac
		want=$eff; [ "$eff" != max ] || want=xhigh
		cnt=$((cnt + 1))
		mkpol "$S/pol-$cnt.json" "$tier" "$eff"
		cx "m$cnt" "$op" "$h" "$prof" NOODLEBOT_MODELS="$S/pol-$cnt.json" NOODLEBOT_MODEL_ROLE=tester
		w="a $op under the codex profile $prof, role tier $tier effort $eff"
		ck "S26-AC-8: $w: the fake codex ran" ranCodex
		ck "S26-AC-8: $w: argv carries --model gpt-mark-$tier" chk model "$l/argv" "$op" "gpt-mark-$tier"
		ck "S26-AC-8: $w: argv carries -c model_reasoning_effort=$want" chk effort "$l/argv" "$op" "$want"
		ck "S26-AC-8: $w: no tier alias or claude- id is an argv value" chk alias-argv "$l/argv"
		ck "S26-AC-8: $w: no tier alias or claude- id is an environment value" chk alias-env "$l/env"
	done
done
for op in start resume; do
	cx "np-$op" "$op" "$home" mycodex
	w="a $op under the codex profile mycodex without a policy file"
	ck "S26-AC-8: $w: the fake codex ran" ranCodex
	ck "S26-AC-8: $w: argv carries neither --model nor model_reasoning_effort" chk none "$l/argv"
done
# an unmapped tier (the profile maps only MODEL_SONNET, the role's tier is haiku) and an unusable copy fail the start: exit 2, a message
# on stderr, the fake codex not run (no other model is used)
mkpol "$S/pol-um.json" haiku high
failstart() {
	[ "$CX_RC" = 2 ] || { echo "exit $CX_RC, expected 2"; return 1; }
	[ -s "$d/err" ] || { echo "no message on stderr"; return 1; }
	noCodex
}
for op in start resume; do
	cx "um-$op" "$op" "$home" onlysonnet NOODLEBOT_MODELS="$S/pol-um.json" NOODLEBOT_MODEL_ROLE=tester
	ck "S26-AC-8: a $op whose role tier haiku the profile onlysonnet leaves unmapped: exit 2, a message, no codex run" failstart
done
cx um-bad start "$home" mycodex NOODLEBOT_MODELS="$S/no-such-policy.json" NOODLEBOT_MODEL_ROLE=tester
ck "S26-AC-8: a start whose policy copy cannot be read: exit 2, a message, no codex run (no fallback to a default model)" failstart
# run-session.sh end to end: the policy copy it makes from $HOME/.config/noodlebot/models.json, role SCHED_MODEL_ROLE
h8=$S/home8
mkdir -p "$h8/.config/noodlebot/profiles" && printf '%s\n' "$tok" >"$h8/.config/noodlebot/oauth-token"
mkprof "$h8" mycodex HARNESS=codex $tiers
mkpol "$h8/.config/noodlebot/models.json" sonnet max
rs e8 "$h8" SCHED_PROFILE=mycodex SCHED_MODEL_ROLE=tester
ck "S26-AC-8: run-session.sh under the codex profile mycodex, role tester (sonnet, max): the fake codex ran" ranCodex
ck "S26-AC-8: run-session.sh under mycodex: argv carries --model gpt-mark-sonnet" chk model "$l/argv" start gpt-mark-sonnet
ck "S26-AC-8: run-session.sh under mycodex: argv carries -c model_reasoning_effort=xhigh (max)" chk effort "$l/argv" start xhigh
ck "S26-AC-8: run-session.sh under mycodex: no tier alias or claude- id is an argv value" chk alias-argv "$l/argv"
ck "S26-AC-8: run-session.sh under mycodex: no tier alias or claude- id is an environment value" chk alias-env "$l/env"
# under a Claude session nothing changes: the fake claude still gets --model <tier> and --effort <effort> (S23)
rs e8c "$h8" SCHED_MODEL_ROLE=tester
claudepair() {
	[ -s "$l/claude/argv" ] || { echo "the fake claude was not called"; return 1; }
	awk 'p == "--model" && $0 == "sonnet" { m = 1 } p == "--effort" && $0 == "max" { e = 1 } { p = $0 } END { exit !(m && e) }' "$l/claude/argv" \
		|| { echo "claude argv has no --model sonnet --effort max"; return 1; }
}
ck "S26-AC-8: a Claude session with the policy copy: the fake claude argv still has --model sonnet --effort max (S23)" claudepair
ck "S26-AC-8: a Claude session with the policy copy: no GPT marker model reaches it" sh -c '! grep -aq gpt-mark "$1/claude/argv" "$1/claude/env"' sh "$l"
ck "S26-AC-8: a Claude session with the policy copy: the fake codex did not run" noCodex

echo "--- S26 slice 3: S26-AC-2 credential isolation"
# one marker per credential: the OAuth token (env and oauth-token file), a DeepSeek-style profile's TOKEN_FILE, the forge token (GH_TOKEN,
# GITHUB_TOKEN and the token script's output), Codex's login (a scratch CODEX_HOME/auth.json) and the caller's OPENAI_API_KEY, CODEX_API_KEY
h9=$S/home9
mkdir -p "$h9/.config/noodlebot/profiles"
printf 'MK-OAUTH-S26\n' >"$h9/.config/noodlebot/oauth-token"
printf 'MK-DEEPSEEK-S26\n' >"$h9/.config/noodlebot/deepseek-key"
mkprof "$h9" deepseek AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$h9/.config/noodlebot/deepseek-key" \
	MODEL=ds-model MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus MODEL_SUBAGENT=ds-subagent
printf '#!/bin/sh\necho MK-FORGE-S26\n' >"$S/forge-token.sh" && chmod +x "$S/forge-token.sh"
ch2=$S/codexhome2
mkdir -p "$ch2" && echo chatgpt >"$ch2/fake-login" && printf '{"tokens": {"access_token": "MK-CODEXLOGIN-S26"}}\n' >"$ch2/auth.json"
iso() {
	t=$1; shift
	rs "$t" "$h9" CODEX_HOME="$ch2" CLAUDE_CODE_OAUTH_TOKEN=MK-OAUTH-S26 GH_TOKEN=MK-FORGE-S26 GITHUB_TOKEN=MK-FORGE-S26 \
		NOODLEBOT_FORGE_TOKEN_SCRIPT="$S/forge-token.sh" OPENAI_API_KEY=MK-OPENAI-S26 CODEX_API_KEY=MK-CODEXKEY-S26 "$@"
}
claudemk='MK-OAUTH-S26 MK-DEEPSEEK-S26 MK-FORGE-S26'
codexmk='MK-CODEXLOGIN-S26 MK-OPENAI-S26 MK-CODEXKEY-S26'
# nomark <file> <marker>...: the file holds none of the markers
nomark() {
	f=$1; shift
	for m in "$@"; do
		! grep -aqF -e "$m" "$f" || { echo "$f holds $m"; return 1; }
	done
}
iso i1 SCHED_PROFILE=codex
ck "S26-AC-2: the codex session ran (SCHED_PROFILE=codex)" ranCodex
ck "S26-AC-2: the codex session's environment holds no Claude, DeepSeek or forge marker" nomark "$l/env" $claudemk
ck "S26-AC-2: the codex session's argv (the start prompt and the system prompt) holds no Claude, DeepSeek or forge marker" nomark "$l/argv" $claudemk
d1=$d
iso i2
ck "S26-AC-2: the Claude session under anthropic ran" ranClaude
ck "S26-AC-2: the anthropic Claude session's environment holds no Codex marker" nomark "$l/claude/env" $codexmk
ck "S26-AC-2: the anthropic Claude session's argv holds no Codex marker" nomark "$l/claude/argv" $codexmk
ck "S26-AC-2: the anthropic Claude session's environment has no OPENAI_API_KEY or CODEX_API_KEY variable" nocodexvars
d2=$d
iso i3 SCHED_PROFILE=deepseek
ck "S26-AC-2: the Claude session under deepseek ran" ranClaude
ck "S26-AC-2: the deepseek Claude session's environment holds no Codex marker" nomark "$l/claude/env" $codexmk
ck "S26-AC-2: the deepseek Claude session's argv holds no Codex marker" nomark "$l/claude/argv" $codexmk
ck "S26-AC-2: the deepseek Claude session's environment has no OPENAI_API_KEY or CODEX_API_KEY variable" nocodexvars
d3=$d
# no marker in any file of a state folder (events, raw log, stderr, profile, harness...)
nostatemark() {
	for m in $claudemk $codexmk; do
		hits=$(grep -rlaF -e "$m" "$1" 2>/dev/null) || hits=
		[ -z "$hits" ] || { echo "$m is in: $hits"; return 1; }
	done
}
ck "S26-AC-2: no marker in any file of the codex session's state folder" nostatemark "$d1"
ck "S26-AC-2: no marker in any file of the anthropic Claude session's state folder" nostatemark "$d2"
ck "S26-AC-2: no marker in any file of the deepseek Claude session's state folder" nostatemark "$d3"
ck "S26-AC-2: the codex session wrote events (the state folder was scanned)" sh -c '[ -s "$1/events.jsonl" ] && [ -s "$1/harness" ]' sh "$d1"

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
