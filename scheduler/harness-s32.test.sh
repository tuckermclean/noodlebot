#!/bin/sh
# S32 routed sessions, the backend (S32-AC-5): a session whose state folder has route.json (the router's pick: name, pool,
# harness, model = the catalog's model id, effort ...) is started and resumed with the route's model id and effort; the pool's
# environment is unchanged; harness.py records route.json as route.start.json when a conversation starts; a resume whose route
# (model, pool or effort) differs from the recorded one runs no command and exits 2; without a route the argv is S23's.
# Every missing piece is a FAIL line of its own; the file runs to its end whatever is missing. All scratch is under the folder
# S32 of this file's mktemp directory. The sessions run through harness.py exec-start / exec-resume (run-session.sh's own
# commands) over a fake claude (records its argv), the fake codex and the fake harness.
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
S=$tmp/S32
mkdir -p "$S/bin"

ck() { ckn=$1; shift; if "$@" >"$S/ck.out" 2>&1; then pass "$ckn"; else fail "$ckn"; head -n 6 "$S/ck.out" | sed 's/^/    /'; fi; }

echo "--- S32 slice 2: fixtures"
home=$S/home
mkdir -p "$home/.config/noodlebot/profiles"
printf 'tok-S32-OAUTH-4711\n' >"$home/.config/noodlebot/oauth-token"
printf 'dsk-S32-SECRET\n' >"$home/.config/noodlebot/deepseek-key"
printf '%s\n' AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" \
	MODEL=ds-model MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus MODEL_SUBAGENT=ds-subagent \
	>"$home/.config/noodlebot/profiles/deepseek"
printf '%s\n' HARNESS=codex MODEL_HAIKU=gpt-mark-haiku MODEL_SONNET=gpt-mark-sonnet MODEL_OPUS=gpt-mark-opus \
	>"$home/.config/noodlebot/profiles/mycodex"
ch=$S/codexhome
mkdir -p "$ch" && echo chatgpt >"$ch/fake-login"
cat >"$S/bin/claude" <<'SH'
#!/bin/sh
rec=${FAKE_CLAUDE_REC:?FAKE_CLAUDE_REC}
mkdir -p "$rec"
{ echo "--- call"; for a in "$@"; do printf '%s\n' "$a"; done; } >>"$rec/argv"
{ echo "--- call"; env | sort; } >>"$rec/env"
exit 0
SH
chmod +x "$S/bin/claude"
wt=$S/wt
mkdir -p "$wt"
sid=0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b
printf 'You are unattended.\n' >"$S/unattended.md"

# route <state folder> <file> <model> <pool> <effort> [harness]: a route file as router.py's pick prints it
route() {
	printf '{"name": "cat-%s", "pool": "%s", "harness": "%s", "model": "%s", "tier": "sonnet", "effort": "%s", "rung": 0}\n' \
		"$3" "$4" "${6:-claude-code}" "$3" "$5" >"$1/$2"
}
# st <tag>: a fresh state folder $d for the case
st() { d=$S/state-$1; rm -rf "$d"; mkdir -p "$d"; cp "$S/unattended.md" "$d/unattended.md"; }
# hp <profile or ""> <harness or ""> <harness.py arguments>: harness.py under that selection over the fakes; its stdout and stderr
# are $S/o and $S/e; the fake claude's records are in $rec, the fake codex's in $S/codexlog, the fake harness's log is $S/fakelog.
hp() {
	p=$1 h=$2; shift 2
	env -u SCHED_PROFILE -u SCHED_HARNESS ${p:+SCHED_PROFILE=$p} ${h:+SCHED_HARNESS=$h} HOME="$home" CODEX_HOME="$ch" \
		FAKE_CLAUDE_REC="$rec" FAKE_CODEX_LOG="$S/codexlog" FAKE_CODEX_OUTPUT="$fx/normal.jsonl" FAKE_HARNESS_LOG="$S/fakelog" \
		FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events" PATH="$fx:$S/bin:$PATH" $XENV \
		python3 -I "$src/harness.py" "$@" >"$S/o" 2>"$S/e"
}
# go <tag> <profile> <harness> <exec-start|exec-resume> [env assignment...]: one run in state folder $S/state-<tag> (made by st)
go() {
	tag=$1 p=$2 h=$3 op=$4; shift 4
	XENV="$*"
	d=$S/state-$tag; rec=$S/rec-$tag; rm -rf "$rec"; rm -f "$S/fakelog"; mkdir -p "$S/codexlog"
	if [ "$op" = exec-start ]; then
		extra="$wt $d PROMPT $d/unattended.md $S/plugin"
	else
		extra="$wt $d $sid PROMPT"
	fi
	# shellcheck disable=SC2086
	hp "$p" "$h" $op "$S/pid-$tag" $extra
	rc=$?
}
# optvals <argv file> <option>: the values that follow the option in the recorded argv, one per line
optvals() { awk -v o="$2" 'p { print; p = 0 } $0 == o { p = 1 }' "$1"; }
# isval <argv file> <option> <expected>: the option occurs exactly once, with that value
isval() {
	got=$(optvals "$1" "$2")
	[ "$got" = "$3" ] || { echo "$2 values: '$got', expected exactly '$3'"; return 1; }
}
noopt() { got=$(optvals "$1" "$2"); [ -z "$got" ] || { echo "$2 is in the argv: '$got'"; return 1; }; }
calls() { n=$(grep -c '^--- call$' "$rec/argv" 2>/dev/null) || n=0; [ "$n" = "$1" ] || { echo "the fake claude was called $n times, expected $1"; return 1; }; }
rcis() { [ "$rc" = "$1" ] || { echo "exit $rc, expected $1"; head -n 3 "$S/e"; return 1; }; }
oneline() { n=$(wc -l <"$S/e"); [ "$n" = 1 ] || { echo "stderr has $n lines, expected 1: $(head -n 3 "$S/e")"; return 1; }; }
hasenv() { grep -qxF -- "$1" "$rec/env" || { echo "env lacks $1"; return 1; }; }
same() { cmp -s "$1" "$2" || { echo "$1 and $2 differ or one is missing"; return 1; }; }
missing() { [ ! -e "$1" ] || { echo "$1 exists"; return 1; }; }
fakeline() { got=$(cat "$S/fakelog" 2>/dev/null); [ "$got" = "$1" ] || { echo "FAKE_HARNESS_LOG: '$got', expected '$1'"; return 1; }; }

echo "--- S32-AC-5: Claude Code, the built-in anthropic profile"
st a1; route "$d" route.json claude-route-1 anthropic high
go a1 "" "" exec-start
ck "S32-AC-5: anthropic, route.json: the fake claude ran once" calls 1
ck "S32-AC-5: anthropic, route.json: --model is the route's model id, once" isval "$rec/argv" --model claude-route-1
ck "S32-AC-5: anthropic, route.json: --effort is the route's effort, once" isval "$rec/argv" --effort high
ck "S32-AC-5: anthropic, route.json: the start wrote route.start.json, a copy of route.json" same "$d/route.json" "$d/route.start.json"

echo "--- S32-AC-5: Claude Code, a profile with a BASE_URL"
st b1; route "$d" route.json ds-route-9 deepseek xhigh
go b1 deepseek "" exec-start
ck "S32-AC-5: BASE_URL profile, route.json: the fake claude ran once" calls 1
ck "S32-AC-5: BASE_URL profile, route.json: --model is the route's model id (not a tier alias), once" isval "$rec/argv" --model ds-route-9
ck "S32-AC-5: BASE_URL profile, route.json: --effort is the route's effort, once" isval "$rec/argv" --effort xhigh
ck "S32-AC-5: BASE_URL profile, route.json: the pool's endpoint is still in the environment" hasenv ANTHROPIC_BASE_URL=https://deepseek.example/anthropic
ck "S32-AC-5: BASE_URL profile, route.json: the start wrote route.start.json, a copy of route.json" same "$d/route.json" "$d/route.start.json"

echo "--- S32-AC-5: a route over the role's pair (NOODLEBOT_MODELS with its role, and a route.json)"
st c1; route "$d" route.json claude-route-3 anthropic max
go c1 "" "" exec-start NOODLEBOT_MODELS="$src/testdata/models/valid.json" NOODLEBOT_MODEL_ROLE=orchestrator
ck "S32-AC-5: route and role pair: --model is the route's, once (not the role's alias)" isval "$rec/argv" --model claude-route-3
ck "S32-AC-5: route and role pair: --effort is the route's, once (not the role's)" isval "$rec/argv" --effort max

echo "--- S32-AC-5: without a route.json the argv is S23's"
st n1
go n1 "" "" exec-start
ck "S32-AC-5: no route, no policy: the fake claude ran once" calls 1
ck "S32-AC-5: no route, no policy: no --model" noopt "$rec/argv" --model
ck "S32-AC-5: no route, no policy: no --effort" noopt "$rec/argv" --effort
ck "S32-AC-5: no route: the start wrote no route.start.json" missing "$d/route.start.json"
st n2
go n2 "" "" exec-start NOODLEBOT_MODELS="$src/testdata/models/valid.json" NOODLEBOT_MODEL_ROLE=orchestrator
ck "S32-AC-5: no route, policy and role: --model is the role's pair (opus), once" isval "$rec/argv" --model opus
ck "S32-AC-5: no route, policy and role: --effort is the role's pair (high), once" isval "$rec/argv" --effort high
st n3
go n3 deepseek "" exec-start
ck "S32-AC-5: no route, BASE_URL profile, no policy: no --model" noopt "$rec/argv" --model
ck "S32-AC-5: no route, BASE_URL profile, no policy: no --effort" noopt "$rec/argv" --effort

echo "--- S32-AC-5: a resume"
st r1; route "$d" route.json claude-route-5 anthropic high; cp "$d/route.json" "$d/route.start.json"
go r1 "" "" exec-resume
ck "S32-AC-5: resume on the recorded route: exit 0" rcis 0
ck "S32-AC-5: resume on the recorded route: the fake claude ran once, resuming the session" calls 1
ck "S32-AC-5: resume on the recorded route: --resume is the session id" isval "$rec/argv" --resume "$sid"
ck "S32-AC-5: resume on the recorded route: --model is the route's, once" isval "$rec/argv" --model claude-route-5
ck "S32-AC-5: resume on the recorded route: --effort is the route's, once" isval "$rec/argv" --effort high
# a different model / pool / effort than the recorded one
for what in model pool effort; do
	st r2; route "$d" route.start.json claude-route-5 anthropic high
	case $what in
	model) route "$d" route.json claude-route-6 anthropic high ;;
	pool) route "$d" route.json claude-route-5 deepseek high ;;
	effort) route "$d" route.json claude-route-5 anthropic low ;;
	esac
	go r2 "" "" exec-resume
	ck "S32-AC-5: resume on a route with another $what: exit 2" rcis 2
	ck "S32-AC-5: resume on a route with another $what: the fake claude was not called" calls 0
	ck "S32-AC-5: resume on a route with another $what: one line on stderr" oneline
done
st r3; route "$d" route.json claude-route-7 anthropic medium
go r3 "" "" exec-resume
ck "S32-AC-5: resume, route.json but no route.start.json: the fake claude ran once" calls 1
ck "S32-AC-5: resume, route.json but no route.start.json: --model is the route's, once" isval "$rec/argv" --model claude-route-7
ck "S32-AC-5: resume, route.json but no route.start.json: --effort is the route's, once" isval "$rec/argv" --effort medium
st r4
go r4 "" "" exec-resume
ck "S32-AC-5: resume, no route: the fake claude ran once" calls 1
ck "S32-AC-5: resume, no route: no --model and no --effort (S23's argv)" sh -c '[ -z "$(awk "\$0 == \"--model\" || \$0 == \"--effort\"" "$1")" ]' sh "$rec/argv"

echo "--- S32-AC-5: the fake harness records the route's model and effort"
st f1; route "$d" route.json fake-route-1 deepseek high; echo fake >"$d/harness"
go f1 "" fake exec-start
ck "S32-AC-5: fake, start with route.json: FAKE_HARNESS_LOG has the route's model and effort" fakeline "start $d PROMPT model=fake-route-1 effort=high"
ck "S32-AC-5: fake, start with route.json: route.start.json is a copy of route.json" same "$d/route.json" "$d/route.start.json"
st f2; echo fake >"$d/harness"
go f2 "" fake exec-start
ck "S32-AC-5: fake, start without a route: the log line is as before" fakeline "start $d PROMPT"
st f3; route "$d" route.json fake-route-1 deepseek high; cp "$d/route.json" "$d/route.start.json"; echo fake >"$d/harness"
go f3 "" fake exec-resume
ck "S32-AC-5: fake, resume on the recorded route: FAKE_HARNESS_LOG has the route's model and effort" fakeline "resume $d $sid PROMPT model=fake-route-1 effort=high"
st f4; route "$d" route.start.json fake-route-1 deepseek high; route "$d" route.json fake-route-2 deepseek high; echo fake >"$d/harness"
go f4 "" fake exec-resume
ck "S32-AC-5: fake, resume on another route (exec-resume): exit 2" rcis 2
ck "S32-AC-5: fake, resume on another route (exec-resume): the fake ran nothing" fakeline ""
ck "S32-AC-5: fake, resume on another route (exec-resume): one line on stderr" oneline
st f5; route "$d" route.start.json fake-route-1 deepseek high; route "$d" route.json fake-route-1 deepseek low; echo fake >"$d/harness"
rm -f "$S/fakelog"
XENV=; hp "" fake resume "$wt" "$d" "$sid" PROMPT; rc=$?
ck "S32-AC-5: fake, resume op on another effort: exit 2" rcis 2
ck "S32-AC-5: fake, resume op on another effort: the fake ran nothing" fakeline ""
ck "S32-AC-5: fake, resume op on another effort: one line on stderr" oneline

echo "--- S32-AC-5: the Codex backend takes the route's model and effort"
st x1; route "$d" route.json gpt-route-1 mycodex high codex
go x1 mycodex "" exec-start
ck "S32-AC-5: codex, route.json: the fake codex ran" sh -c '[ -s "$1/argv" ]' sh "$S/codexlog"
ck "S32-AC-5: codex, route.json: its argv has --model with the route's model id" sh -c 'tr "\0" "\n" <"$1/argv" | grep -qxF gpt-route-1' sh "$S/codexlog"
ck "S32-AC-5: codex, route.json: its argv has the route's effort" sh -c 'tr "\0" "\n" <"$1/argv" | grep -qxF "model_reasoning_effort=high"' sh "$S/codexlog"


echo "--- S32-AC-5 (pickup): small-start takes the route's model and effort"
printf 'PICKUP PROMPT\n' >"$S/pickprompt"
st p1; route "$d" route.json claude-route-p1 anthropic medium
rec=$S/rec-p1; rm -rf "$rec"; XENV=
hp "" "" small-start "$d" "$S/pickprompt"; rc=$?
ck "S32-AC-5 (pickup): small-start with route.json: exit 0" rcis 0
ck "S32-AC-5 (pickup): small-start with route.json: the fake claude ran once" calls 1
ck "S32-AC-5 (pickup): small-start with route.json: --model is the route's model id, once (not haiku)" isval "$rec/argv" --model claude-route-p1
ck "S32-AC-5 (pickup): small-start with route.json: --effort is the route's effort, once" isval "$rec/argv" --effort medium
ck "S32-AC-5 (pickup): small-start with route.json: still one turn, no tools (--max-turns 1)" isval "$rec/argv" --max-turns 1
st p2
rec=$S/rec-p2; rm -rf "$rec"; XENV=
hp "" "" small-start "$d" "$S/pickprompt"; rc=$?
ck "S32-AC-5 (pickup): small-start without a route: the fake claude ran once" calls 1
ck "S32-AC-5 (pickup): small-start without a route: --model haiku, once (S23's)" isval "$rec/argv" --model haiku
ck "S32-AC-5 (pickup): small-start without a route: no --effort" noopt "$rec/argv" --effort

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
