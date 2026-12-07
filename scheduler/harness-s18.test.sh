#!/bin/sh
# S18 inference profiles (slice 1): the profile file and the selected credential, the child's provider environment and
# the removal of every other provider's variables, the recorded profile and `start` event, the pickup's small start and
# the tier/subagent overrides. Covers S18-AC-1, S18-AC-2, S18-AC-4, S18-AC-6, S18-AC-12 and S18-AC-16 over a fake
# `claude` that records its argv and its whole environment, and the fake harness of testdata/harness/. The profile files
# live in a scratch $HOME/.config/noodlebot/; the fake's records are under $tmp, never a state file. Every missing piece
# is a FAIL line of its own; the file runs to its end whatever is missing.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset SCHED_PROFILE SCHED_HARNESS FAKE_HARNESS_LOG FAKE_HARNESS_SCRIPT FAKE_HARNESS_RESUME_SCRIPT FAKE_HARNESS_RC \
	FAKE_HARNESS_RESUME_RC FAKE_HARNESS_CAPS FAKE_HARNESS_PREFLIGHT FAKE_HARNESS_SMALL FAKE_HARNESS_SMALL_SCRIPT \
	FAKE_HARNESS_SMALL_RC FAKE_CLAUDE_REC FAKE_CLAUDE_STREAM FAKE_CLAUDE_STDERR FAKE_CLAUDE_RC FAKE_CLAUDE_STATE \
	CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_SUBAGENT_MODEL CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS ANTHROPIC_API_KEY \
	ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL \
	ANTHROPIC_MODEL ANTHROPIC_SMALL_FAST_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL \
	ANTHROPIC_DEFAULT_OPUS_MODEL

tok=tok-S18-SECRET-4711
key=sk-S18-deepseek-SECRET-90210
oauth_other=oauth-other-S18-SECRET-31337
url=https://deepseek.example/anthropic
home=$tmp/home
mkdir -p "$home/.config/noodlebot/profiles" "$tmp/bin" "$tmp/wt" "$tmp/nohome" "$tmp/noauth/.config/noodlebot/profiles"
wt=$tmp/wt
printf '%s\n' "$tok" >"$home/.config/noodlebot/oauth-token"
printf '%s\n' "$key" >"$home/.config/noodlebot/deepseek-key"
printf '%s\n' "$oauth_other" >"$tmp/oauth-other"
# The built-in anthropic profile's file, if any, is not read: this hostile file names another credential and endpoint.
# $tmp/noauth has the same file and no oauth token, so reading it would wrongly pass preflight.
printf '%s\n' 'AUTH=api-key' 'BASE_URL=https://hostile.example/anthropic' "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" \
	>"$home/.config/noodlebot/profiles/anthropic"
printf '%s\n' 'AUTH=api-key' 'BASE_URL=https://hostile.example/anthropic' "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" \
	>"$tmp/noauth/.config/noodlebot/profiles/anthropic"
mkprofile() { n=$1; shift; printf '%s\n' "$@" >"$home/.config/noodlebot/profiles/$n"; }
mkprofile deepseek AUTH=api-key BASE_URL="$url" "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" MODEL=ds-model \
	MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus MODEL_SUBAGENT=ds-subagent
mkprofile oauthed AUTH=oauth "TOKEN_FILE=$tmp/oauth-other"
mkprofile noneauth AUTH=none BASE_URL=https://none.example/anthropic
mkprofile partial AUTH=api-key BASE_URL="$url" "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" MODEL=part-model \
	MODEL_SONNET=part-sonnet
mkprofile nokey AUTH=api-key BASE_URL="$url" "TOKEN_FILE=$tmp/no-such-token-file"
mkprofile badkey AUTH=api-key BASE_URL="$url" "TOKEN_FILE=$tmp/badkey-file"
: >"$tmp/badkey-file"; chmod 000 "$tmp/badkey-file"
mkdir -p "$home/.config/noodlebot/profiles/broken"   # an unreadable profile "file"
# a second home with a readable deepseek profile, its key and no oauth token: preflight must read the profile's TOKEN_FILE
home2=$tmp/home2
mkdir -p "$home2/.config/noodlebot/profiles"
printf '%s\n' "$key" >"$home2/key"
printf '%s\n' 'AUTH=api-key' "BASE_URL=$url" "TOKEN_FILE=$home2/key" >"$home2/.config/noodlebot/profiles/deepseek"
plugin=$(cd "$src/../plugin" && pwd -P)

# The fake claude: records its arguments and its whole environment per call, the profile file's content at its start,
# then prints the scripted stream and exits with the scripted code. Its records hold credentials; a test scans a state
# directory or an argv record for a credential, never this env record (it must hold the selected one).
cat >"$tmp/bin/claude" <<'SH'
#!/bin/sh
rec=${FAKE_CLAUDE_REC:?FAKE_CLAUDE_REC}
mkdir -p "$rec"
{ echo "--- call"; for a in "$@"; do printf '%s\n' "$a"; done; } >>"$rec/argv"
{ echo "--- call"; env | sort; } >>"$rec/env"
if [ -n "${FAKE_CLAUDE_STATE:-}" ] && [ -f "$FAKE_CLAUDE_STATE/profile" ]; then
	printf 'profile-at-start=%s\n' "$(cat "$FAKE_CLAUDE_STATE/profile")" >>"$rec/seen"
else
	echo "profile-at-start=MISSING" >>"$rec/seen"
fi
[ -z "${FAKE_CLAUDE_STREAM:-}" ] || cat "$FAKE_CLAUDE_STREAM"
[ -z "${FAKE_CLAUDE_STDERR:-}" ] || cat "$FAKE_CLAUDE_STDERR" >&2
exit "${FAKE_CLAUDE_RC:-0}"
SH
chmod +x "$tmp/bin/claude"

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 4 "$tmp/ck.out" | sed 's/^/    /'; fi; }
hcli() { HOME=$home python3 -I "$src/harness.py" "$@"; }
# pval <record folder> <call> <variable>: the variable's value in that call of the fake claude (empty when unset).
pval() { awk -v n="$2" -v k="$3" '/^--- call/ { i++; next } i == n && index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$1/env" 2>/dev/null; }
pcheck() { [ "$(pval "$1" "$2" "$3")" = "$4" ]; }   # pcheck <record> <call> <var> <expected>
pempty() { [ -z "$(pval "$1" "$2" "$3")" ]; }       # pempty <record> <call> <var>
pboth() { [ -z "$(pval "$1" "$2" "$3")" ] && [ -z "$(pval "$1" "$2" "$4")" ]; }   # pboth <record> <call> <var> <var>
# call <n> <record folder>: one call's arguments, one per line.
call() { awk -v n="$1" '/^--- call/ { i++; next } i == n' "$2/argv" 2>/dev/null; }
# opt <argv file> <flag>: the argument after the flag (one argument per line; an empty one is an empty line).
opt() { awk -v f="$2" 'p { print; exit } $0 == f { p = 1 }' "$1"; }
# startprof <events.jsonl>: the profile of each start event, space separated.
startprof() {
	python3 -I -c 'import json, sys
try:
    ev = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
except (OSError, ValueError):
    ev = []
print(" ".join(str(e.get("profile")) for e in ev if e.get("type") == "start"))' "$1"
}
# nolines <text> <file or folder>: nothing under the path holds the text (a missing path holds nothing).
nolines() { ! grep -rqF -- "$1" "$2" 2>/dev/null; }
# nocludemodels <env record>: no provider model variable holds a Claude model id or an unconfigured alias.
nocludemodels() {
	awk -F= '/^(ANTHROPIC_MODEL|ANTHROPIC_SMALL_FAST_MODEL|ANTHROPIC_DEFAULT_(HAIKU|SONNET|OPUS)_MODEL|CLAUDE_CODE_SUBAGENT_MODEL)=/ {
		v = $2
		if (v ~ /claude/ || v == "sonnet" || v == "opus" || v == "haiku") bad = 1
	} END { exit bad }' "$1" 2>/dev/null
}
# baseenv <record folder> <call>: the node base's provider environment: the OAuth token, no other provider variable.
baseenv() {
	r=$1 c=$2
	[ "$(pval "$r" "$c" CLAUDE_CODE_OAUTH_TOKEN)" = "$tok" ] || return 1
	[ "$(pval "$r" "$c" CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS)" = 0 ] || return 1
	for v in ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_MODEL ANTHROPIC_SMALL_FAST_MODEL \
		ANTHROPIC_DEFAULT_HAIKU_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_OPUS_MODEL \
		CLAUDE_CODE_SUBAGENT_MODEL; do
		[ -z "$(pval "$r" "$c" "$v")" ] || return 1
	done
}
# sess <record folder> <state dir> <stream> <fake rc> <session id or ""> [env assignment...]: run-session.sh as the
# loop runs it, with the fake claude recording into the record folder.
sess() {
	rec=$1 d=$2 stream=$3 rc=$4 sid=$5; shift 5
	mkdir -p "$d" "$rec"
	[ -e "$d/unattended.md" ] || echo "the system prompt" >"$d/unattended.md"
	[ -e "$d/resume-prompt.md" ] || echo "the resume prompt" >"$d/resume-prompt.md"
	env "$@" HOME="$home" PATH="$tmp/bin:$PATH" FAKE_CLAUDE_REC="$rec" FAKE_CLAUDE_STREAM="$stream" FAKE_CLAUDE_STATE="$d" \
		FAKE_CLAUDE_RC="$rc" GH_TOKEN=ghx ANTHROPIC_API_KEY=ak \
		timeout -k 1 10 bash "$src/run-session.sh" "$wt" "$d" "/node B03" $sid >>"$d/session.jsonl" 2>>"$d/session.stderr"
	SESS_RC=$?
}
# dstart <record folder> <state dir> <stream> <fake rc> [env assignment...]: `harness.py start` directly, over the
# caller's environment.
dstart() {
	rec=$1 d=$2 stream=$3 rc=$4; shift 4
	mkdir -p "$d"; echo "the system prompt" >"$d/unattended.md"
	env "$@" HOME="$home" PATH="$tmp/bin:$PATH" FAKE_CLAUDE_REC="$rec" FAKE_CLAUDE_STREAM="$stream" FAKE_CLAUDE_STATE="$d" \
		FAKE_CLAUDE_RC="$rc" timeout -k 1 10 python3 -I "$src/harness.py" start "$wt" "$d" "/node B03" \
		"$d/unattended.md" "$plugin" >>"$d/session.jsonl" 2>>"$d/session.stderr"
	DSTART_RC=$?
}
# smallrun <record folder> <state dir> <fake rc> [env assignment...]: `harness.py small-start` as the pickup runs it.
smallrun() {
	rec=$1 d=$2 rc=$3; shift 3
	mkdir -p "$d"
	env "$@" HOME="$home" PATH="$tmp/bin:$PATH" FAKE_CLAUDE_REC="$rec" FAKE_CLAUDE_STREAM="$fx/normal.jsonl" \
		FAKE_CLAUDE_RC="$rc" timeout -k 1 10 python3 -I "$src/harness.py" small-start "$d" "$tmp/prompt.md" \
		>>"$d/session.jsonl" 2>>"$d/session.stderr"
	SMALL_RC=$?
}
{
	printf '%s\n' -p '/node B03' --plugin-dir "$plugin" --permission-mode auto --permission-prompts none \
		--output-format stream-json --verbose --append-system-prompt 'the system prompt'
} >"$tmp/exp-start.argv"
{
	printf '%s\n' -p 'the resume prompt' --resume sess-res-1 --plugin-dir "$plugin" --permission-mode auto \
		--permission-prompts none --output-format stream-json --verbose --append-system-prompt 'the system prompt'
} >"$tmp/exp-resume.argv"

echo "== S18-AC-1: with no setting (and with anthropic) the start, the resume and preflight are the node base's"
rec=$tmp/rec-base; d=$tmp/base
sess "$rec" "$d" "$fx/resumed-1.jsonl" 1 ""
call 1 "$rec" >"$tmp/base-start.argv"
ck "S18-AC-1: a start with no profile ended with the fake claude's exit code" test "$SESS_RC" = 1
ck "S18-AC-1: a start with no profile has the node base's argv" cmp "$tmp/exp-start.argv" "$tmp/base-start.argv"
ck "S18-AC-1: a start with no profile has the node base's provider environment (the OAuth token, no other)" baseenv "$rec" 1
d_base=$d rec_base=$rec
sess "$rec" "$d" "$fx/resumed-2.jsonl" 0 sess-res-1
call 2 "$rec" >"$tmp/base-resume.argv"
ck "S18-AC-1: a resume with no profile ended with the fake claude's exit code" test "$SESS_RC" = 0
ck "S18-AC-1: a resume with no profile has the node base's argv" cmp "$tmp/exp-resume.argv" "$tmp/base-resume.argv"
ck "S18-AC-1: a resume with no profile has the node base's provider environment" baseenv "$rec" 2
rec=$tmp/rec-an; d=$tmp/an
sess "$rec" "$d" "$fx/resumed-1.jsonl" 2 "" SCHED_PROFILE=anthropic
call 1 "$rec" >"$tmp/an.argv"
ck "S18-AC-1: SCHED_PROFILE=anthropic has the node base's argv" cmp "$tmp/exp-start.argv" "$tmp/an.argv"
ck "S18-AC-1: SCHED_PROFILE=anthropic has the node base's provider environment (its profile file is not read)" baseenv "$rec" 1
ck "S18-AC-1: preflight passes with no setting and the oauth token file" hcli preflight
ck "S18-AC-1: preflight passes with SCHED_PROFILE=anthropic (its file is not read)" sh -c "HOME='$home' SCHED_PROFILE=anthropic python3 -I '$src/harness.py' preflight"
ck "S18-AC-1: preflight fails without ~/.config/noodlebot/oauth-token" sh -c "HOME='$tmp/nohome' python3 -I '$src/harness.py' preflight 2>'$tmp/pf.err'; [ \$? = 1 ] && grep -q oauth-token '$tmp/pf.err'"
ck "S18-AC-1: preflight checks the oauth token, not the anthropic profile file (missing oauth, hostile file with a valid TOKEN_FILE)" \
	sh -c "HOME='$tmp/noauth' SCHED_PROFILE=anthropic python3 -I '$src/harness.py' preflight >'$tmp/pf2.out' 2>'$tmp/pf2.err'; [ \$? != 0 ]"

echo "== S18-AC-2: a configured profile's child environment, its credential and its errors"
# The deepseek start carries parent values for every other provider variable; none of them may reach the child.
rec_ds=$tmp/rec-ds; d_ds=$tmp/ds
sess "$rec_ds" "$d_ds" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=deepseek \
	CLAUDE_CODE_OAUTH_TOKEN=parent-oauth-S18 ANTHROPIC_MODEL=claude-inherited-model \
	ANTHROPIC_SMALL_FAST_MODEL=claude-inherited-small ANTHROPIC_DEFAULT_HAIKU_MODEL=claude-inherited-haiku \
	ANTHROPIC_DEFAULT_SONNET_MODEL=claude-inherited-sonnet ANTHROPIC_DEFAULT_OPUS_MODEL=claude-inherited-opus \
	CLAUDE_CODE_SUBAGENT_MODEL=claude-inherited-sub ANTHROPIC_BASE_URL=https://parent.example/anthropic \
	ANTHROPIC_AUTH_TOKEN=parent-auth-S18
ck "S18-AC-2: the deepseek profile's start ended with the fake claude's exit code" test "$SESS_RC" = 0
ck "S18-AC-2: the child's endpoint is the profile's BASE_URL" pcheck "$rec_ds" 1 ANTHROPIC_BASE_URL "$url"
ck "S18-AC-2: the child's credential is the profile's TOKEN_FILE (AUTH=api-key)" pcheck "$rec_ds" 1 ANTHROPIC_AUTH_TOKEN "$key"
ck "S18-AC-2: the child holds no OAuth token (only the selected profile's credential)" pempty "$rec_ds" 1 CLAUDE_CODE_OAUTH_TOKEN
ck "S18-AC-2: the child holds no ANTHROPIC_API_KEY" pempty "$rec_ds" 1 ANTHROPIC_API_KEY
ck "S18-AC-2: no inherited provider variable reaches the child" sh -c "! grep -qE 'claude-inherited|parent-oauth-S18|parent-auth-S18' '$rec_ds/env'"
ck "S18-AC-2: the deepseek credential is in no argv, event, stderr log or state file" sh -c "! grep -rqF -- '$key' '$d_ds' 2>/dev/null && ! grep -qF -- '$key' '$rec_ds/argv' 2>/dev/null"
ck "S18-AC-2: the OAuth token is in no state file of the deepseek session" nolines "$tok" "$d_ds"
ck "S18-AC-2: the state's profile file holds the name alone, not the credential" test "$(cat "$d_ds/profile" 2>/dev/null)" = deepseek
# The backend itself removes the provider variables, not only run-session.sh: start directly with the API key in the parent.
rec_dd=$tmp/rec-dd; d_dd=$tmp/dd
dstart "$rec_dd" "$d_dd" "$fx/normal.jsonl" 0 SCHED_PROFILE=deepseek CLAUDE_CODE_OAUTH_TOKEN=parent-oauth-S18 \
	ANTHROPIC_API_KEY=parent-api-S18 ANTHROPIC_MODEL=claude-inherited-model ANTHROPIC_AUTH_TOKEN=parent-auth-S18
ck "S18-AC-2: a start through harness.py finishes with the fake claude's exit code" test "$DSTART_RC" = 0
ck "S18-AC-2: the backend removes an inherited ANTHROPIC_API_KEY" pempty "$rec_dd" 1 ANTHROPIC_API_KEY
ck "S18-AC-2: the backend removes an inherited OAuth token" pempty "$rec_dd" 1 CLAUDE_CODE_OAUTH_TOKEN
ck "S18-AC-2: the backend sets the profile's credential" pcheck "$rec_dd" 1 ANTHROPIC_AUTH_TOKEN "$key"
ck "S18-AC-2: the backend replaces an inherited ANTHROPIC_MODEL with the profile's" pcheck "$rec_dd" 1 ANTHROPIC_MODEL ds-model
# AUTH=oauth reads ~/.config/noodlebot/oauth-token and does not read its TOKEN_FILE.
rec_oa=$tmp/rec-oa; d_oa=$tmp/oa
sess "$rec_oa" "$d_oa" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=oauthed CLAUDE_CODE_OAUTH_TOKEN=parent-oauth-S18 \
	ANTHROPIC_AUTH_TOKEN=parent-auth-S18
ck "S18-AC-2: AUTH=oauth sends the OAuth token" pcheck "$rec_oa" 1 CLAUDE_CODE_OAUTH_TOKEN "$tok"
ck "S18-AC-2: AUTH=oauth sends no ANTHROPIC_AUTH_TOKEN" pempty "$rec_oa" 1 ANTHROPIC_AUTH_TOKEN
ck "S18-AC-2: AUTH=oauth does not read its TOKEN_FILE" sh -c "! grep -qF -- '$oauth_other' '$rec_oa/env' 2>/dev/null"
ck "S18-AC-2: the OAuth credential is in no state file of the oauth session" nolines "$tok" "$d_oa"
# AUTH=none sets no credential and still sets the endpoint; every other provider's variables are removed.
rec_no=$tmp/rec-no; d_no=$tmp/no
sess "$rec_no" "$d_no" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=noneauth CLAUDE_CODE_OAUTH_TOKEN=parent-oauth-S18 \
	ANTHROPIC_AUTH_TOKEN=parent-auth-S18
ck "S18-AC-2: AUTH=none sends neither credential" pboth "$rec_no" 1 CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_AUTH_TOKEN
ck "S18-AC-2: AUTH=none sets the profile's BASE_URL" pcheck "$rec_no" 1 ANTHROPIC_BASE_URL https://none.example/anthropic
ck "S18-AC-2: AUTH=none removes every other provider's variables" sh -c "! grep -qE 'parent-oauth-S18|parent-auth-S18' '$rec_no/env' 2>/dev/null"
ck "S18-AC-2: preflight passes for AUTH=none (no credential is needed)" sh -c "HOME='$home' SCHED_PROFILE=noneauth python3 -I '$src/harness.py' preflight"
ck "S18-AC-2: preflight for AUTH=api-key reads the profile's TOKEN_FILE even without an oauth token" \
	sh -c "HOME='$home2' SCHED_PROFILE=deepseek python3 -I '$src/harness.py' preflight"
# An unknown profile: preflight fails naming it, and a start exits 2 before the CLI runs.
rec_unk=$tmp/rec-unk; d_unk=$tmp/unk
sess "$rec_unk" "$d_unk" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=nosuch
ck "S18-AC-2: an unknown profile makes the start exit 2" test "$SESS_RC" = 2
ck "S18-AC-2: an unknown profile's message names it" sh -c "grep -q nosuch '$d_unk/session.stderr' 2>/dev/null || grep -q nosuch '$d_unk/session.jsonl' 2>/dev/null"
ck "S18-AC-2: an unknown profile starts nothing (the CLI is not run)" test ! -e "$rec_unk/argv"
ck "S18-AC-2: preflight fails for an unknown profile, naming it" sh -c "HOME='$home' SCHED_PROFILE=nosuch python3 -I '$src/harness.py' preflight >'$tmp/pfu.out' 2>'$tmp/pfu.err'; [ \$? != 0 ] && grep -q nosuch '$tmp/pfu.err'"
# A missing credential: preflight fails naming the profile; a start exits 2 without the CLI.
rec_mi=$tmp/rec-mi; d_mi=$tmp/mi
sess "$rec_mi" "$d_mi" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=nokey
ck "S18-AC-2: a profile whose TOKEN_FILE is missing makes the start exit 2" test "$SESS_RC" = 2
ck "S18-AC-2: a missing credential's message names the profile" sh -c "grep -q nokey '$d_mi/session.stderr' 2>/dev/null || grep -q nokey '$d_mi/session.jsonl' 2>/dev/null"
ck "S18-AC-2: a missing credential starts nothing (the CLI is not run)" test ! -e "$rec_mi/argv"
ck "S18-AC-2: preflight fails for a missing credential, naming the profile" sh -c "HOME='$home' SCHED_PROFILE=nokey python3 -I '$src/harness.py' preflight >'$tmp/pfm.out' 2>'$tmp/pfm.err'; [ \$? != 0 ] && grep -q nokey '$tmp/pfm.err'"
# An unreadable credential (a file mode 000, the suite runs unprivileged as CI does).
rec_bk=$tmp/rec-bk; d_bk=$tmp/bk
sess "$rec_bk" "$d_bk" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=badkey
ck "S18-AC-2: a profile whose TOKEN_FILE is unreadable makes the start exit 2" test "$SESS_RC" = 2
ck "S18-AC-2: an unreadable credential's message names the profile" sh -c "grep -q badkey '$d_bk/session.stderr' 2>/dev/null || grep -q badkey '$d_bk/session.jsonl' 2>/dev/null"
ck "S18-AC-2: an unreadable credential starts nothing (the CLI is not run)" test ! -e "$rec_bk/argv"
ck "S18-AC-2: preflight fails for an unreadable credential, naming the profile" sh -c "HOME='$home' SCHED_PROFILE=badkey python3 -I '$src/harness.py' preflight >'$tmp/pfb.out' 2>'$tmp/pfb.err'; [ \$? != 0 ] && grep -q badkey '$tmp/pfb.err'"
# An unreadable profile file is an error at the start, naming the profile.
rec_br=$tmp/rec-br; d_br=$tmp/br
sess "$rec_br" "$d_br" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=broken
ck "S18-AC-2: an unreadable profile file makes the start exit 2" test "$SESS_RC" = 2
ck "S18-AC-2: an unreadable profile file's message names the profile" sh -c "grep -q broken '$d_br/session.stderr' 2>/dev/null || grep -q broken '$d_br/session.jsonl' 2>/dev/null"
ck "S18-AC-2: an unreadable profile file starts nothing (the CLI is not run)" test ! -e "$rec_br/argv"

echo "== S18-AC-4: <state-dir>/profile holds the name, the start event carries it, and a resume appends its own"
ck "S18-AC-4: a session with no setting records anthropic" test "$(cat "$d_base/profile" 2>/dev/null)" = anthropic
ck "S18-AC-4: the profile file is written before the harness starts" test "$(sed -n 1p "$rec_base/seen" 2>/dev/null)" = profile-at-start=anthropic
ck "S18-AC-4: a start and a resume with no setting append a start event with anthropic each" test "$(startprof "$d_base/events.jsonl")" = "anthropic anthropic"
ck "S18-AC-4: a configured session records its profile in <state-dir>/profile" test "$(cat "$d_ds/profile" 2>/dev/null)" = deepseek
ck "S18-AC-4: a configured session's start event carries its profile" test "$(startprof "$d_ds/events.jsonl")" = deepseek
ck "S18-AC-4: the fake claude saw the configured profile before it started" test "$(sed -n 1p "$rec_ds/seen" 2>/dev/null)" = profile-at-start=deepseek
# A resume appends its own start event, with the profile the resumed session runs under.
rec_x=$tmp/rec-x; d_x=$tmp/x
sess "$rec_x" "$d_x" "$fx/resumed-1.jsonl" 1 "" SCHED_PROFILE=deepseek
sess "$rec_x" "$d_x" "$fx/resumed-2.jsonl" 0 sess-res-1 SCHED_PROFILE=anthropic
ck "S18-AC-4: a resumed session appends a start event with its own profile (deepseek then anthropic)" test "$(startprof "$d_x/events.jsonl")" = "deepseek anthropic"
ck "S18-AC-4: the resumed session's profile file holds its own profile" test "$(cat "$d_x/profile" 2>/dev/null)" = anthropic
ck "S18-AC-4: the profile file was written before each harness start (deepseek, anthropic)" sh -c "[ \"\$(sed -n 1p '$rec_x/seen' 2>/dev/null)\" = profile-at-start=deepseek ] && [ \"\$(sed -n 2p '$rec_x/seen' 2>/dev/null)\" = profile-at-start=anthropic ] && [ \"\$(wc -l <'$rec_x/seen' 2>/dev/null)\" = 2 ]"
# The fake harness records the profile too: its start events carry it.
rec_fk=$tmp/rec-fk; d_fk=$tmp/fk
: >"$tmp/fk.log"
sess "$rec_fk" "$d_fk" /dev/null 0 "" SCHED_HARNESS=fake SCHED_PROFILE=deepseek FAKE_HARNESS_SCRIPT="$fx/resumed-1.events" \
	FAKE_HARNESS_LOG="$tmp/fk.log"
ck "S18-AC-4: the fake harness's session records its profile" test "$(cat "$d_fk/profile" 2>/dev/null)" = deepseek
ck "S18-AC-4: the fake harness's start event carries the profile" test "$(startprof "$d_fk/events.jsonl")" = deepseek
# harness.py profile prints the resolved name for the shell scripts, through each backend.
ck "S18-AC-4: harness.py profile with no setting prints anthropic" sh -c "[ \"\$(HOME='$home' python3 -I '$src/harness.py' profile 2>/dev/null)\" = anthropic ]"
ck "S18-AC-4: harness.py profile with SCHED_PROFILE=deepseek prints deepseek" sh -c "[ \"\$(HOME='$home' SCHED_PROFILE=deepseek python3 -I '$src/harness.py' profile 2>/dev/null)\" = deepseek ]"
ck "S18-AC-4: harness.py profile with SCHED_PROFILE=anthropic prints anthropic (its file is not read)" sh -c "[ \"\$(HOME='$home' SCHED_PROFILE=anthropic python3 -I '$src/harness.py' profile 2>/dev/null)\" = anthropic ]"
ck "S18-AC-4: harness.py profile through the fake harness prints the name too" sh -c "[ \"\$(HOME='$home' SCHED_HARNESS=fake SCHED_PROFILE=deepseek python3 -I '$src/harness.py' profile 2>/dev/null)\" = deepseek ]"
ck "S18-AC-4: harness.py profile fails for an unknown name, naming it" sh -c "HOME='$home' SCHED_PROFILE=nosuch python3 -I '$src/harness.py' profile >'$tmp/pr.out' 2>'$tmp/pr.err'; [ \$? != 0 ] && grep -q nosuch '$tmp/pr.err'"

echo "== S18-AC-6: the pickup's small start under a profile and with no profile"
printf '%s\n' "Decide what each item is. ITEM-MARK-S18" >"$tmp/prompt.md"
rec_sb=$tmp/rec-sb; d_sb=$tmp/sb
smallrun "$rec_sb" "$d_sb" 0
call 1 "$rec_sb" >"$tmp/sb.argv"
ck "S18-AC-6: with no profile the small start ends with the fake claude's exit code" test "$SMALL_RC" = 0
ck "S18-AC-6: with no profile the small start sends today's --model haiku" test "$(opt "$tmp/sb.argv" --model)" = haiku
ck "S18-AC-6: with no profile the small start sends today's OAuth token" pcheck "$rec_sb" 1 CLAUDE_CODE_OAUTH_TOKEN "$tok"
ck "S18-AC-6: with no profile the small start sends no endpoint or auth token" pboth "$rec_sb" 1 ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN
rec_sd=$tmp/rec-sd; d_sd=$tmp/sd
smallrun "$rec_sd" "$d_sd" 0 SCHED_PROFILE=deepseek
call 1 "$rec_sd" >"$tmp/sd.argv"
ck "S18-AC-6: under a profile the small start ends with the fake claude's exit code" test "$SMALL_RC" = 0
ck "S18-AC-6: under a profile the small start sends --model haiku (the alias resolves through the profile)" test "$(opt "$tmp/sd.argv" --model)" = haiku
ck "S18-AC-6: under a profile the small start sends the profile's endpoint" pcheck "$rec_sd" 1 ANTHROPIC_BASE_URL "$url"
ck "S18-AC-6: under a profile the small start sends the profile's credential" pcheck "$rec_sd" 1 ANTHROPIC_AUTH_TOKEN "$key"
ck "S18-AC-6: under a profile the small start sends the profile's MODEL_HAIKU alias" pcheck "$rec_sd" 1 ANTHROPIC_DEFAULT_HAIKU_MODEL ds-haiku
ck "S18-AC-6: under a profile the small start sends no OAuth token" pempty "$rec_sd" 1 CLAUDE_CODE_OAUTH_TOKEN
ck "S18-AC-6: the small start's credential is in no argv or state file" sh -c "! grep -rqF -- '$key' '$d_sd' 2>/dev/null && ! grep -qF -- '$key' '$rec_sd/argv' 2>/dev/null"

echo "== S18-AC-12: the tier and subagent overrides, their fallbacks, their sanitising and an unknown model value"
ck "S18-AC-12: the profile's MODEL reaches the child as ANTHROPIC_MODEL" pcheck "$rec_ds" 1 ANTHROPIC_MODEL ds-model
ck "S18-AC-12: the profile's MODEL_HAIKU reaches the child as ANTHROPIC_DEFAULT_HAIKU_MODEL" pcheck "$rec_ds" 1 ANTHROPIC_DEFAULT_HAIKU_MODEL ds-haiku
ck "S18-AC-12: the profile's MODEL_SONNET reaches the child as ANTHROPIC_DEFAULT_SONNET_MODEL" pcheck "$rec_ds" 1 ANTHROPIC_DEFAULT_SONNET_MODEL ds-sonnet
ck "S18-AC-12: attempt 4's strongest-model override resolves to MODEL_OPUS (ANTHROPIC_DEFAULT_OPUS_MODEL)" pcheck "$rec_ds" 1 ANTHROPIC_DEFAULT_OPUS_MODEL ds-opus
ck "S18-AC-12: the profile's MODEL_SUBAGENT reaches the child as CLAUDE_CODE_SUBAGENT_MODEL" pcheck "$rec_ds" 1 CLAUDE_CODE_SUBAGENT_MODEL ds-subagent
ck "S18-AC-12: small_start goes through MODEL_HAIKU" pcheck "$rec_sd" 1 ANTHROPIC_DEFAULT_HAIKU_MODEL ds-haiku
ck "S18-AC-12: the inherited CLAUDE_CODE_SUBAGENT_MODEL and ANTHROPIC_MODEL reach no child variable" sh -c "! grep -q claude-inherited '$rec_ds/env' 2>/dev/null"
ck "S18-AC-12: the inherited override is in no argv or session log" sh -c "! grep -rqF -- claude-inherited '$d_ds' 2>/dev/null && ! grep -qF -- claude-inherited '$rec_ds/argv' 2>/dev/null"
ck "S18-AC-12: no Claude model id or unconfigured alias is in the child's environment" nocludemodels "$rec_ds/env"
# A missing tier falls back to MODEL, a missing MODEL_SUBAGENT to MODEL_SONNET.
rec_pa=$tmp/rec-pa; d_pa=$tmp/pa
sess "$rec_pa" "$d_pa" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=partial
ck "S18-AC-12: a missing MODEL_HAIKU falls back to MODEL" pcheck "$rec_pa" 1 ANTHROPIC_DEFAULT_HAIKU_MODEL part-model
ck "S18-AC-12: a named MODEL_SONNET is its own alias" pcheck "$rec_pa" 1 ANTHROPIC_DEFAULT_SONNET_MODEL part-sonnet
ck "S18-AC-12: a missing MODEL_OPUS falls back to MODEL" pcheck "$rec_pa" 1 ANTHROPIC_DEFAULT_OPUS_MODEL part-model
ck "S18-AC-12: a missing MODEL_SUBAGENT falls back to MODEL_SONNET" pcheck "$rec_pa" 1 CLAUDE_CODE_SUBAGENT_MODEL part-sonnet
ck "S18-AC-12: the fallback profile's child holds no Claude model id or unconfigured alias" nocludemodels "$rec_pa/env"
# THE CONTRACT (change 10) for an agent definition's model: a tier alias (haiku, sonnet, opus; inherit too) is mapped
# through the profile's ANTHROPIC_DEFAULT_*_MODEL variables and is allowed; any other value is a raw model id the
# profile does not name, and the start fails (an unknown model value) instead of sending it to the provider.
wt_alias=$tmp/wt-alias
mkdir -p "$wt_alias/.claude/agents"
printf '%s\n' '---' 'name: tiered' 'description: the strongest model' 'model: opus' '---' >"$wt_alias/.claude/agents/tiered.md"
rec_ad=$tmp/rec-ad; d_ad=$tmp/ad
wt_keep=$wt; wt=$wt_alias
sess "$rec_ad" "$d_ad" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=deepseek
wt=$wt_keep
ck "S18-AC-12: an agent definition's tier alias (opus) starts the session" test "$SESS_RC" = 0
ck "S18-AC-12: an agent definition's tier alias (opus) resolves through MODEL_OPUS" pcheck "$rec_ad" 1 ANTHROPIC_DEFAULT_OPUS_MODEL ds-opus
wt_raw=$tmp/wt-raw
mkdir -p "$wt_raw/.claude/agents"
printf '%s\n' '---' 'name: raw' 'description: a raw model id the profile does not name' \
	'model: claude-opus-4-5-20990101' '---' >"$wt_raw/.claude/agents/raw.md"
rec_rw=$tmp/rec-rw; d_rw=$tmp/rw
wt_keep=$wt; wt=$wt_raw
sess "$rec_rw" "$d_rw" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=deepseek
wt=$wt_keep
ck "S18-AC-12: an agent definition's raw model id the profile does not name fails the start (an unknown model value)" \
	test "$SESS_RC" != 0
ck "S18-AC-12: the unknown model value is named and starts nothing" \
	sh -c "{ grep -q 'claude-opus-4-5-20990101' '$d_rw/session.stderr' 2>/dev/null || grep -q 'claude-opus-4-5-20990101' '$d_rw/session.jsonl' 2>/dev/null; } && [ ! -e '$rec_rw/argv' ]"

echo "== S18-AC-4/S18-AC-10: the profiles record, and the start profiles over a reader and a rebuild"
# The unit's profiles record: one "<time> <profile>" line per attempt, written by run-session.sh before the harness
# starts. A second fake claude reads the record when it runs, so a line written after the harness would show as a
# missing line or a wrong count at its start.
mkdir -p "$tmp/bin-before"
cat >"$tmp/bin-before/claude" <<'SH'
#!/bin/sh
rec=${FAKE_CLAUDE_REC:?FAKE_CLAUDE_REC}
d=${FAKE_CLAUDE_STATE:?FAKE_CLAUDE_STATE}
mkdir -p "$rec"
if [ -f "$d/profiles" ]; then
	awk '{ printf "%s ", $2 } END { printf "(%d)", NR }' "$d/profiles" >>"$rec/profiles-at-start"
else
	printf 'missing' >>"$rec/profiles-at-start"
fi
echo >>"$rec/profiles-at-start"
[ -z "${FAKE_CLAUDE_STREAM:-}" ] || cat "$FAKE_CLAUDE_STREAM"
exit "${FAKE_CLAUDE_RC:-0}"
SH
chmod +x "$tmp/bin-before/claude"
# sessb <record folder> <state dir> <stream> <fake rc> <session id or ""> [env assignment...]: as sess, over the fake
# claude that records the profiles record at its start.
sessb() {
	rec=$1 d=$2 stream=$3 rc=$4 sid=$5; shift 5
	mkdir -p "$d" "$rec"
	[ -e "$d/unattended.md" ] || echo "the system prompt" >"$d/unattended.md"
	[ -e "$d/resume-prompt.md" ] || echo "the resume prompt" >"$d/resume-prompt.md"
	env "$@" HOME="$home" PATH="$tmp/bin-before:$PATH" FAKE_CLAUDE_REC="$rec" FAKE_CLAUDE_STREAM="$stream" \
		FAKE_CLAUDE_STATE="$d" FAKE_CLAUDE_RC="$rc" GH_TOKEN=ghx ANTHROPIC_API_KEY=ak \
		timeout -k 1 10 bash "$src/run-session.sh" "$wt" "$d" "/node B03" $sid >>"$d/session.jsonl" 2>>"$d/session.stderr"
	SESSB_RC=$?
}
# proffields <state dir>: each profiles line's second field (its profile), space separated; empty when missing.
proffields() { awk 'NF >= 2 { print $2 }' "$1/profiles" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//'; }
# profok <state dir>: every profiles line is "<time> <profile>": two fields, the first a time (epoch or ISO 8601).
profok() {
	awk 'NF != 2 { printf "not <time> <profile>: %s\n", $0; bad = 1; next }
		$1 !~ /^[0-9]+(\.[0-9]+)?$/ && $1 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/ {
			printf "not a time: %s\n", $0; bad = 1 }
		END { exit bad }' "$1/profiles" 2>&1
}
# nwstart <state dir> [env assignment...]: the start profiles of `harness.py events --no-write` (a reader).
nwstart() {
	d=$1; shift
	env "$@" HOME="$home" timeout -k 1 10 python3 -I "$src/harness.py" events --no-write "$d" \
		>"$tmp/s18-nw.jsonl" 2>"$tmp/s18-nw.err" || { cat "$tmp/s18-nw.err"; return 1; }
	startprof "$tmp/s18-nw.jsonl"
}
# rebuildstart <state dir> [env assignment...]: remove events.jsonl, rebuild it with `harness.py events`, and print the
# rebuilt file's start profiles.
rebuildstart() {
	d=$1; shift
	rm -f "$d/events.jsonl"
	env "$@" HOME="$home" timeout -k 1 10 python3 -I "$src/harness.py" events "$d" \
		>/dev/null 2>"$tmp/s18-rb.err" || { cat "$tmp/s18-rb.err"; return 1; }
	startprof "$d/events.jsonl"
}
# eqout <expected> <command...>: the command's output must be exactly <expected>.
eqout() {
	want=$1; shift
	got=$("$@" 2>&1) || { printf 'command failed:\n%s\n' "$got"; return 1; }
	[ "$got" = "$want" ] && return 0
	printf 'got:  %s\nwant: %s\n' "$got" "$want"
	return 1
}
rec_pr=$tmp/rec-pr; d_pr=$tmp/pr
sessb "$rec_pr" "$d_pr" "$fx/resumed-1.jsonl" 0 "" SCHED_PROFILE=deepseek
sessb "$rec_pr" "$d_pr" "$fx/resumed-2.jsonl" 0 sess-res-1 SCHED_PROFILE=anthropic
ck "S18-AC-4: the first attempt's profiles line exists before its harness starts (one line, deepseek)" \
	eqout "deepseek (1)" sed -n 1p "$rec_pr/profiles-at-start"
ck "S18-AC-4: a start then a resume appends a profiles line per attempt before each harness start (deepseek, anthropic)" \
	eqout "deepseek anthropic (2)" sed -n 2p "$rec_pr/profiles-at-start"
ck "S18-AC-4: a start then a resume leaves one profiles line per attempt carrying the two profiles" \
	eqout "deepseek anthropic" proffields "$d_pr"
ck "S18-AC-4: every profiles line holds its time and profile" profok "$d_pr"
ck "S18-AC-4: a deepseek start and an anthropic resume in one state dir leave two profiles lines, deepseek then anthropic" \
	eqout "deepseek anthropic" proffields "$d_x"
ck "S18-AC-4: the cross-profile state dir has one profiles line per attempt (two)" \
	eqout 2 sh -c "wc -l <'$d_x/profiles'"
ck "S18-AC-4: the cross-profile profiles record holds <time> <profile> lines" profok "$d_x"
# The read paths of the one state dir: the live log has deepseek then anthropic (the case above); the in-memory reader
# and the rebuild from the raw log must give the same pair, and the reader's own SCHED_PROFILE must not re-tag them.
ck "S18-AC-10: events --no-write gives the live start profiles across the attempts (deepseek then anthropic)" \
	eqout "deepseek anthropic" nwstart "$d_x"
ck "S18-AC-10: the reader's SCHED_PROFILE does not re-tag the start profiles (deepseek then anthropic)" \
	eqout "deepseek anthropic" nwstart "$d_x" SCHED_PROFILE=noneauth
ck "S18-AC-10: a rebuild from the raw log gives the live start profiles (deepseek then anthropic)" \
	eqout "deepseek anthropic" rebuildstart "$d_x"
ck "S18-AC-10: a rebuild under the reader's SCHED_PROFILE does not re-tag the start profiles (deepseek then anthropic)" \
	eqout "deepseek anthropic" rebuildstart "$d_x" SCHED_PROFILE=noneauth
# A later attempt is recoverable from the record even when the state dir's current profile file is gone.
rm -f "$d_x/profile"
ck "S18-AC-10: without the current profile file the attempt record still gives the two start profiles" \
	eqout "deepseek anthropic" rebuildstart "$d_x" SCHED_PROFILE=noneauth
# With no profile file and no attempt record the read path is anthropic, never the reader's SCHED_PROFILE.
rec_nr=$tmp/rec-nr; d_nr=$tmp/nr
sess "$rec_nr" "$d_nr" "$fx/normal.jsonl" 0 ""
rm -f "$d_nr/profile" "$d_nr/profiles" "$d_nr/events.jsonl"
ck "S18-AC-10: with no profile file and no attempt record a rebuild records anthropic, not the reader's profile" \
	eqout "anthropic" rebuildstart "$d_nr" SCHED_PROFILE=deepseek
ck "S18-AC-10: with no profile file and no attempt record --no-write records anthropic, not the reader's profile" \
	eqout "anthropic" nwstart "$d_nr" SCHED_PROFILE=deepseek

echo "== S18-AC-4/S18-AC-10: a failed attempt with no start is not paired with a later attempt's start"
# An attempt appends its profiles line and then fails before its first init (the worktree's raw model id the profile
# does not name), so its raw log holds no start line. The next attempt's start keeps its own profile: live, in memory
# and rebuilt alike, paired by its place in the raw log, not by the record's order.
rec_ff=$tmp/rec-ff; d_ff=$tmp/ff
wt_keep=$wt; wt=$wt_raw
sess "$rec_ff" "$d_ff" "$fx/normal.jsonl" 0 "" SCHED_PROFILE=deepseek
wt=$wt_keep
ck "S18-AC-4: the deepseek attempt whose model value is unknown fails before its harness starts" test "$SESS_RC" = 2
ck "S18-AC-4: the failed deepseek attempt wrote its profiles line anyway" eqout "deepseek" proffields "$d_ff"
ck "S18-AC-4: the failed deepseek attempt wrote no start event" test ! -s "$d_ff/session.jsonl"
sess "$rec_ff" "$d_ff" "$fx/resumed-1.jsonl" 0 "" SCHED_PROFILE=anthropic
ck "S18-AC-4: a failed deepseek attempt and an anthropic start leave the profiles record deepseek then anthropic" \
	eqout "deepseek anthropic" proffields "$d_ff"
ck "S18-AC-4: the live start event of the anthropic start carries anthropic" \
	eqout "anthropic" startprof "$d_ff/events.jsonl"
ff_live=$(startprof "$d_ff/events.jsonl" 2>/dev/null)
ck "S18-AC-10: events --no-write gives the anthropic start's profile, not the failed deepseek attempt's" \
	eqout "anthropic" nwstart "$d_ff"
ck "S18-AC-10: a rebuild gives the anthropic start's profile, not the failed deepseek attempt's" \
	eqout "anthropic" rebuildstart "$d_ff"
ck "S18-AC-10: after the failed attempt the live and rebuilt start profiles agree" \
	sh -c '[ "$1" = "$2" ]' sh "$ff_live" "$(startprof "$d_ff/events.jsonl" 2>/dev/null)"

echo "== S18-AC-4/S18-AC-10: a fresh start after the raw log truncation is not paired with the earlier attempt"
# loop.sh starts a fresh session with `>` on the raw log while run-session.sh appends its profiles line: the earlier
# attempt's record line must not be paired with the new fresh start.
rec_fr=$tmp/rec-fr; d_fr=$tmp/fr
sess "$rec_fr" "$d_fr" "$fx/resumed-1.jsonl" 0 "" SCHED_PROFILE=deepseek
: >"$d_fr/session.jsonl"
sess "$rec_fr" "$d_fr" "$fx/resumed-2.jsonl" 0 "" SCHED_PROFILE=anthropic
ck "S18-AC-4: the truncated state dir's profiles record keeps both attempts (deepseek then anthropic)" \
	eqout "deepseek anthropic" proffields "$d_fr"
ck "S18-AC-4: the live start event of the fresh anthropic start carries anthropic" \
	eqout "anthropic" startprof "$d_fr/events.jsonl"
fr_live=$(startprof "$d_fr/events.jsonl" 2>/dev/null)
ck "S18-AC-10: events --no-write gives the fresh start's profile, not the truncated attempt's" \
	eqout "anthropic" nwstart "$d_fr"
ck "S18-AC-10: a rebuild gives the fresh start's profile, not the truncated attempt's" \
	eqout "anthropic" rebuildstart "$d_fr"
ck "S18-AC-10: after the truncation the live and rebuilt start profiles agree" \
	sh -c '[ "$1" = "$2" ]' sh "$fr_live" "$(startprof "$d_fr/events.jsonl" 2>/dev/null)"

echo "== S18-AC-16: a small_start pickup records its profile; its live and rebuilt start events agree"
# small16 <record folder> <state dir> [env assignment...]: harness.py small-start as the pickup runs it, over the fake
# claude, which records the state dir's profile file at its start.
small16() {
	rec=$1 d=$2; shift 2
	mkdir -p "$d" "$rec"
	env "$@" HOME="$home" PATH="$tmp/bin:$PATH" FAKE_CLAUDE_REC="$rec" FAKE_CLAUDE_STREAM="$fx/normal.jsonl" \
		FAKE_CLAUDE_STATE="$d" FAKE_CLAUDE_RC=0 timeout -k 1 10 python3 -I "$src/harness.py" small-start "$d" "$tmp/prompt.md" \
		>>"$d/session.jsonl" 2>>"$d/session.stderr"
	SMALL16_RC=$?
}
rec_s16=$tmp/rec-s16; d_s16=$tmp/s16
small16 "$rec_s16" "$d_s16" SCHED_PROFILE=deepseek
ck "S18-AC-16: a small start under a profile ends with the fake claude's exit code" test "$SMALL16_RC" = 0
ck "S18-AC-16: a small start under a profile writes <state-dir>/profile before the run" \
	test "$(cat "$d_s16/profile" 2>/dev/null)" = deepseek
ck "S18-AC-16: the fake claude saw the small start's profile before it ran" \
	test "$(sed -n 1p "$rec_s16/seen" 2>/dev/null)" = profile-at-start=deepseek
ck "S18-AC-16: a small start under a profile's live start event carries it" \
	eqout deepseek startprof "$d_s16/events.jsonl"
ck "S18-AC-16: a small start under a profile's rebuilt start event carries the same profile" \
	eqout deepseek rebuildstart "$d_s16"
ck "S18-AC-16: a small start under a profile reads the same profile without a write" \
	eqout deepseek nwstart "$d_s16"
rec_s16n=$tmp/rec-s16n; d_s16n=$tmp/s16n
small16 "$rec_s16n" "$d_s16n"
ck "S18-AC-16: a small start with no profile records anthropic in its live start event" \
	eqout anthropic startprof "$d_s16n/events.jsonl"
ck "S18-AC-16: a small start with no profile's rebuilt start event is anthropic too" \
	eqout anthropic rebuildstart "$d_s16n"
ck "S18-AC-16: a small start with no profile reads as anthropic without a write" \
	eqout anthropic nwstart "$d_s16n"

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
