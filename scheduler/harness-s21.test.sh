#!/bin/sh
# S21 local inference (slice 2): guard cases for the `local` profile through the EXISTING Claude Code backend. The owner's
# answer for S21 is "no endpoint", so no new backend is added and these cases pass over S18's backend, T06's capacity and
# S26's harness selection as they are; they fail when one of them stops treating a local profile like any other.
#   S21-AC-1  a local profile (AUTH=none, or a local api-key; a BASE_URL on the machine; model aliases; METERED=0) starts a
#             session through the existing backend: the fake `claude` records the endpoint, the aliases and only the local
#             credential, if any (none for AUTH=none); the preflight accepts it with no OAuth token; and T06's selection
#             does not hold it for spending (no SPEND_LIMIT_USD needed).
#   S21-AC-4  no new backend: scheduler/harnesses/local.py does not exist, and `HARNESS=local` in a profile file is no harness
#             value (the profile is refused, naming the profile and HARNESS). Its second Verify, `sh scheduler/harness.test.sh`,
#             is run by the PR and not duplicated here.
#   S21-AC-6  without a local profile and `HARNESS=local` the deployment behaves as before: the built-in anthropic profile
#             still starts with the OAuth token and no endpoint, with or without a `local` file in the home.
# The fake `claude` records its argv and whole environment; a scratch $HOME holds an OAuth token (deliberately), the profile
# files and no credential of the local profile, so a credential of another profile reaching the child is a FAIL. Every missing
# piece is a FAIL line of its own; the file runs to its end whatever is missing.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_SUBAGENT_MODEL CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS ANTHROPIC_API_KEY \
	ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_MODEL ANTHROPIC_SMALL_FAST_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL \
	ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_OPUS_MODEL METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD \
	MAX_SESSIONS COOLDOWN USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN

tok=tok-S21-OAUTH-SECRET-4711
lkey=sk-S21-local-key-SECRET-90210
url=http://127.0.0.1:18080
plugin=$(cd "$src/../plugin" && pwd -P)
home=$tmp/home                 # an OAuth token, a local key file; the local profile file is written by each case
nooauth=$tmp/nooauth           # no oauth-token file at all
plain=$tmp/plain               # an OAuth token and no `local` profile file
for h in "$home" "$nooauth" "$plain"; do mkdir -p "$h/.config/noodlebot/profiles"; done
mkdir -p "$tmp/bin" "$tmp/wt"
wt=$tmp/wt
printf '%s\n' "$tok" >"$home/.config/noodlebot/oauth-token"
printf '%s\n' "$tok" >"$plain/.config/noodlebot/oauth-token"
printf '%s\n' "$lkey" >"$home/local-key"
printf '%s\n' "$lkey" >"$nooauth/local-key"

# mklocal <home> [KEY=value...]: the home's `local` profile file.
mklocal() { h=$1; shift; printf '%s\n' "$@" >"$h/.config/noodlebot/profiles/local"; }
LOCAL_NONE="AUTH=none BASE_URL=$url MODEL=loc-model MODEL_HAIKU=loc-haiku MODEL_SONNET=loc-sonnet MODEL_OPUS=loc-opus METERED=0"

cat >"$tmp/bin/claude" <<'SH'
#!/bin/sh
rec=${FAKE_CLAUDE_REC:?FAKE_CLAUDE_REC}
mkdir -p "$rec"
{ echo "--- call"; for a in "$@"; do printf '%s\n' "$a"; done; } >>"$rec/argv"
{ echo "--- call"; env | sort; } >>"$rec/env"
[ -z "${FAKE_CLAUDE_STREAM:-}" ] || cat "$FAKE_CLAUDE_STREAM"
exit "${FAKE_CLAUDE_RC:-0}"
SH
chmod +x "$tmp/bin/claude"

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 4 "$tmp/ck.out" | sed 's/^/    /'; fi; }
# pval <record folder> <call> <variable>: the variable's value in that call of the fake claude (empty when unset).
pval() { awk -v n="$2" -v k="$3" '/^--- call/ { i++; next } i == n && index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$1/env" 2>/dev/null; }
pcheck() { [ "$(pval "$1" "$2" "$3")" = "$4" ]; }   # pcheck <record> <call> <var> <expected>
pempty() { [ -z "$(pval "$1" "$2" "$3")" ]; }       # pempty <record> <call> <var>
# envhas <record> <text>: the text is somewhere in the child's environment record (a credential must not be).
envhas() { grep -qF -- "$2" "$1/env" 2>/dev/null; }
# dstart <home> <record folder> <state dir> [env assignment...]: `harness.py start` directly (as run-session.sh runs it), over
# the caller's environment, with the fake claude recording into the record folder. Sets DSTART_RC.
dstart() {
	h=$1 rec=$2 d=$3; shift 3
	mkdir -p "$d"; echo "the system prompt" >"$d/unattended.md"
	env "$@" HOME="$h" PATH="$tmp/bin:$PATH" FAKE_CLAUDE_REC="$rec" FAKE_CLAUDE_STREAM="$fx/normal.jsonl" FAKE_CLAUDE_RC=0 \
		timeout -k 1 10 python3 -I "$src/harness.py" start "$wt" "$d" "/node B03" "$d/unattended.md" "$plugin" \
		>>"$d/session.jsonl" 2>>"$d/session.stderr"
	DSTART_RC=$?
}
# hh <home> <env assignment...> -- <harness.py args>: harness.py in a home; stdout and stderr to $tmp/hh.out and $tmp/hh.err.
hh() {
	h=$1; shift
	env HOME="$h" "$@" >"$tmp/hh.out" 2>"$tmp/hh.err"
}

echo "== S21-AC-1: a local profile with AUTH=none starts through the existing backend: its endpoint and aliases, no credential"
# shellcheck disable=SC2086
mklocal "$home" $LOCAL_NONE
# Hostile parent environment: an API key and OAuth token of another provider, an inherited model and endpoint.
rec_n=$tmp/rec-n; d_n=$tmp/n
dstart "$home" "$rec_n" "$d_n" SCHED_PROFILE=local ANTHROPIC_API_KEY=parent-api-S21 CLAUDE_CODE_OAUTH_TOKEN=parent-oauth-S21 \
	ANTHROPIC_AUTH_TOKEN=parent-auth-S21 ANTHROPIC_MODEL=claude-inherited-model ANTHROPIC_BASE_URL=https://parent.example/anthropic
ck "S21-AC-1: a start under SCHED_PROFILE=local ends with the fake claude's exit code (the CLI ran)" \
	sh -c "[ '$DSTART_RC' = 0 ] && [ -s '$rec_n/env' ]"
ck "S21-AC-1: the child's endpoint is the local profile's BASE_URL" pcheck "$rec_n" 1 ANTHROPIC_BASE_URL "$url"
ck "S21-AC-1: the child's ANTHROPIC_MODEL is the profile's MODEL" pcheck "$rec_n" 1 ANTHROPIC_MODEL loc-model
ck "S21-AC-1: the child's haiku alias is MODEL_HAIKU" pcheck "$rec_n" 1 ANTHROPIC_DEFAULT_HAIKU_MODEL loc-haiku
ck "S21-AC-1: the child's sonnet alias is MODEL_SONNET" pcheck "$rec_n" 1 ANTHROPIC_DEFAULT_SONNET_MODEL loc-sonnet
ck "S21-AC-1: the child's opus alias is MODEL_OPUS" pcheck "$rec_n" 1 ANTHROPIC_DEFAULT_OPUS_MODEL loc-opus
ck "S21-AC-1: AUTH=none: the child holds no ANTHROPIC_API_KEY" pempty "$rec_n" 1 ANTHROPIC_API_KEY
ck "S21-AC-1: AUTH=none: the child holds no ANTHROPIC_AUTH_TOKEN" pempty "$rec_n" 1 ANTHROPIC_AUTH_TOKEN
ck "S21-AC-1: AUTH=none: the child holds no CLAUDE_CODE_OAUTH_TOKEN" pempty "$rec_n" 1 CLAUDE_CODE_OAUTH_TOKEN
ck "S21-AC-1: none of the home's OAuth token or the parent's credentials is anywhere in the child's environment" \
	sh -c "! grep -qE 'parent-api-S21|parent-oauth-S21|parent-auth-S21|$tok|claude-inherited|parent.example' '$rec_n/env' 2>/dev/null"
ck "S21-AC-1: the OAuth token is in no state file of the local session" sh -c "! grep -rqF -- '$tok' '$d_n' 2>/dev/null"

echo "== S21-AC-1: a local profile with AUTH=api-key gives the child the local key, and only it"
mklocal "$home" AUTH=api-key "BASE_URL=$url" "TOKEN_FILE=$home/local-key" MODEL=loc-model MODEL_HAIKU=loc-haiku \
	MODEL_SONNET=loc-sonnet MODEL_OPUS=loc-opus METERED=0
rec_k=$tmp/rec-k; d_k=$tmp/k
dstart "$home" "$rec_k" "$d_k" SCHED_PROFILE=local ANTHROPIC_API_KEY=parent-api-S21 CLAUDE_CODE_OAUTH_TOKEN=parent-oauth-S21 \
	ANTHROPIC_AUTH_TOKEN=parent-auth-S21
ck "S21-AC-1: AUTH=api-key: the start through the existing backend ran the fake claude" \
	sh -c "[ '$DSTART_RC' = 0 ] && [ -s '$rec_k/env' ]"
ck "S21-AC-1: AUTH=api-key: the child's endpoint is the profile's BASE_URL" pcheck "$rec_k" 1 ANTHROPIC_BASE_URL "$url"
ck "S21-AC-1: AUTH=api-key: the child's credential is the local key" pcheck "$rec_k" 1 ANTHROPIC_AUTH_TOKEN "$lkey"
ck "S21-AC-1: AUTH=api-key: the child's opus alias is MODEL_OPUS" pcheck "$rec_k" 1 ANTHROPIC_DEFAULT_OPUS_MODEL loc-opus
ck "S21-AC-1: AUTH=api-key: the child's haiku alias is MODEL_HAIKU" pcheck "$rec_k" 1 ANTHROPIC_DEFAULT_HAIKU_MODEL loc-haiku
ck "S21-AC-1: AUTH=api-key: no OAuth token and no ANTHROPIC_API_KEY reach the child" \
	sh -c "! grep -qE '^(CLAUDE_CODE_OAUTH_TOKEN|ANTHROPIC_API_KEY)=' '$rec_k/env' 2>/dev/null"
ck "S21-AC-1: AUTH=api-key: no other credential value is in the child's environment" \
	sh -c "! grep -qE 'parent-api-S21|parent-oauth-S21|parent-auth-S21|$tok' '$rec_k/env' 2>/dev/null"
ck "S21-AC-1: AUTH=api-key: the local key is in no argv, state file or log" \
	sh -c "! grep -rqF -- '$lkey' '$d_k' 2>/dev/null && ! grep -qF -- '$lkey' '$rec_k/argv' 2>/dev/null"

echo "== S21-AC-1: the preflight accepts the local profile with no OAuth token"
# shellcheck disable=SC2086
mklocal "$nooauth" $LOCAL_NONE
ck "S21-AC-1: the home has no oauth-token file" test ! -e "$nooauth/.config/noodlebot/oauth-token"
ck "S21-AC-1: preflight accepts SCHED_PROFILE=local (AUTH=none) in a home with no OAuth token" \
	hh "$nooauth" SCHED_PROFILE=local python3 -I "$src/harness.py" preflight
ck "S21-AC-1: ... and the same home without a profile (the anthropic base) fails preflight, so the case can fail" \
	sh -c "HOME='$nooauth' python3 -I '$src/harness.py' preflight >/dev/null 2>&1; [ \$? != 0 ]"
mklocal "$nooauth" AUTH=api-key "BASE_URL=$url" "TOKEN_FILE=$nooauth/local-key" MODEL=loc-model METERED=0
ck "S21-AC-1: preflight accepts a local api-key profile in a home with no OAuth token" \
	hh "$nooauth" SCHED_PROFILE=local python3 -I "$src/harness.py" preflight

echo "== S21-AC-1: T06's selection does not hold the local profile for spending"
# The local profile is METERED=0 with no SPEND_LIMIT_USD; a metered profile with no limit is the control (it is refused).
# shellcheck disable=SC2086
mklocal "$nooauth" $LOCAL_NONE
printf '%s\n' AUTH=none "BASE_URL=$url" MODEL=m METERED=1 >"$nooauth/.config/noodlebot/profiles/meterednolimit"
capsel() {   # capsel <data root> <profiles> <claim name>: the capacity.py selection; its stdout in $tmp/cap.out
	mkdir -p "$1/state/repo/node/$3"
	NOODLEBOT_DATA=$1 HOME=$nooauth SCHED_START_GAP=60 python3 -I "$src/capacity.py" select --profiles "$2" \
		--claim "$1/state/repo/node/$3" >"$tmp/cap.out" 2>"$tmp/cap.err"
}
isprof() { [ "$(cat "$tmp/cap.out")" = "$1" ]; }
capsel "$tmp/data1" local U1
ck "S21-AC-1: select --profiles local (METERED=0, no SPEND_LIMIT_USD) returns local" isprof local
ck "S21-AC-1: the profile's record is not metered" \
	sh -c "python3 -I -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))[\"profiles\"][\"local\"][\"metered\"] is False else 1)' '$tmp/data1/state/capacities.json'"
capsel "$tmp/data2" meterednolimit,local U2
ck "S21-AC-1: a metered profile with no SPEND_LIMIT_USD is held for spending, and the next, local, is taken" isprof local
capsel "$tmp/data3" meterednolimit U3
ck "S21-AC-1: control: select --profiles meterednolimit alone is refused (none), so the spending hold is real" \
	sh -c "case \"\$(cat '$tmp/cap.out')\" in none*) exit 0 ;; esac; exit 1"

echo "== S21-AC-4: no new backend: no harnesses/local.py, and HARNESS=local is no harness value"
ck "S21-AC-4: scheduler/harnesses/local.py does not exist" test ! -e "$src/harnesses/local.py"
ck "S21-AC-4: the harnesses folder holds claude_code.py and codex.py as before" \
	sh -c "ls '$src/harnesses' | grep -q '^claude_code.py\$' && ls '$src/harnesses' | grep -q '^codex.py\$'"
hl=$tmp/hl
mkdir -p "$hl/.config/noodlebot/profiles"
printf '%s\n' HARNESS=local AUTH=none "BASE_URL=$url" MODEL=loc-model METERED=0 >"$hl/.config/noodlebot/profiles/local"
hh "$hl" SCHED_PROFILE=local python3 -I "$src/harness.py" preflight
ck "S21-AC-4: a profile with HARNESS=local: preflight exits 2" sh -c "HOME='$hl' SCHED_PROFILE=local python3 -I '$src/harness.py' preflight >/dev/null 2>&1; [ \$? = 2 ]"
ck "S21-AC-4: ... and its message names the profile and HARNESS" sh -c "grep -q local '$tmp/hh.err' && grep -q HARNESS '$tmp/hh.err'"
rec_l=$tmp/rec-l; d_l=$tmp/l
dstart "$hl" "$rec_l" "$d_l" SCHED_PROFILE=local
ck "S21-AC-4: a start under a profile with HARNESS=local exits 2" test "$DSTART_RC" = 2
ck "S21-AC-4: ... and runs no claude (no backend takes the value)" test ! -e "$rec_l/argv"
ck "S21-AC-4: HARNESS=claude-code in the same profile runs through the existing backend (control)" \
	sh -c "printf '%s\n' HARNESS=claude-code AUTH=none 'BASE_URL=$url' MODEL=loc-model METERED=0 >'$hl/.config/noodlebot/profiles/local' && HOME='$hl' SCHED_PROFILE=local python3 -I '$src/harness.py' preflight"

echo "== S21-AC-6: without a local profile and HARNESS=local the deployment behaves as before"
baseenv() {   # baseenv <record> <call>: the node base's provider environment: the OAuth token, no other provider variable
	r=$1 c=$2
	[ "$(pval "$r" "$c" CLAUDE_CODE_OAUTH_TOKEN)" = "$tok" ] || return 1
	for v in ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_MODEL ANTHROPIC_SMALL_FAST_MODEL \
		ANTHROPIC_DEFAULT_HAIKU_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_OPUS_MODEL CLAUDE_CODE_SUBAGENT_MODEL; do
		[ -z "$(pval "$r" "$c" "$v")" ] || return 1
	done
}
rec_p=$tmp/rec-p; d_p=$tmp/p
dstart "$plain" "$rec_p" "$d_p" ANTHROPIC_API_KEY=parent-api-S21
ck "S21-AC-6: with no local profile file a default start runs the fake claude" sh -c "[ '$DSTART_RC' = 0 ] && [ -s '$rec_p/env' ]"
ck "S21-AC-6: ... with the node base's provider environment (the OAuth token, no endpoint, no other variable)" baseenv "$rec_p" 1
ck "S21-AC-6: harness.py profile with no local profile file prints anthropic" \
	sh -c "[ \"\$(HOME='$plain' python3 -I '$src/harness.py' profile 2>/dev/null)\" = anthropic ]"
ck "S21-AC-6: preflight with no local profile file passes with the OAuth token" \
	sh -c "HOME='$plain' python3 -I '$src/harness.py' preflight"
# A local profile file that is not selected changes nothing for the default.
# shellcheck disable=SC2086
mklocal "$plain" $LOCAL_NONE
rec_q=$tmp/rec-q; d_q=$tmp/q
dstart "$plain" "$rec_q" "$d_q" ANTHROPIC_API_KEY=parent-api-S21
ck "S21-AC-6: a local profile file that is not selected leaves a default start unchanged (the OAuth token, no endpoint)" \
	baseenv "$rec_q" 1
ck "S21-AC-6: ... and the argv of the two default starts are the same" \
	sh -c "cmp '$rec_p/argv' '$rec_q/argv'"
ck "S21-AC-6: harness.py profile still prints anthropic with the unselected local file" \
	sh -c "[ \"\$(HOME='$plain' python3 -I '$src/harness.py' profile 2>/dev/null)\" = anthropic ]"

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
