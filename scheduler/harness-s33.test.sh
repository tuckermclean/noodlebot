#!/bin/sh
# S33 role sessions, the backend half of S33-AC-3: the Claude Code and fake backends report role_sessions in capabilities(); a
# state folder holding request.json (a role session's folder, <unit>/roles/<n>/: id, role, rung, agent, guard) is started as the
# named agent: Claude Code's argv gets "--agent <agent>" next to the route's --model and --effort, and the child's environment gets
# NOODLEBOT_ROLE=<guard> and loses every forge variable, NOODLEBOT_ROLES, NOODLEBOT_MODELS and NOODLEBOT_MODEL_ROLE; the fake
# harness logs "agent=<name> role=<guard>". A state folder without request.json (an ordinary session) is unchanged. harness.py
# runs through exec-start (run-session.sh's own command) over a fake claude that records its argv and environment. Every missing
# piece is a FAIL line of its own; the file runs to its end. All scratch is under the folder S33 of this file's mktemp directory.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|ANTHROPIC_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN GITHUB_TOKEN
TZ=UTC; export TZ
S=$tmp/S33
mkdir -p "$S/bin"

ck() { ckn=$1; shift; if "$@" >"$S/ck.out" 2>&1; then pass "$ckn"; else fail "$ckn"; head -n 6 "$S/ck.out" | sed 's/^/    /'; fi; }

home=$S/home
mkdir -p "$home/.config/noodlebot"
printf 'tok-S33-OAUTH-4711\n' >"$home/.config/noodlebot/oauth-token"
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
printf 'You are unattended.\n' >"$S/unattended.md"

# The marker values the test exports for the variables a role session must not see; ordinary sessions keep NOODLEBOT_FORGE.
MARK_VARS="NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_FORGE_TOKEN_SCRIPT GH_TOKEN GITHUB_TOKEN NOODLEBOT_ROLES NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE"
NOODLEBOT_FORGE=marker-forge-S33; NOODLEBOT_FORGE_REPO=marker-repo-S33; NOODLEBOT_FORGE_TOKEN_SCRIPT=marker-script-S33
GH_TOKEN=marker-gh-S33; GITHUB_TOKEN=marker-github-S33; NOODLEBOT_ROLES=marker-roles-S33; NOODLEBOT_MODELS=marker-models-S33
NOODLEBOT_MODEL_ROLE=marker-role-S33
export $MARK_VARS

# route <state folder> <model> <effort>: a route file as router.py's pick prints it
route() {
	printf '{"name": "cat-%s", "pool": "anthropic", "harness": "claude-code", "model": "%s", "tier": "sonnet", "effort": "%s", "rung": 0}\n' \
		"$2" "$2" "$3" >"$1/route.json"
}
# st <tag>: a fresh state folder $d for the case
st() { d=$S/state-$1; rm -rf "$d"; mkdir -p "$d"; cp "$S/unattended.md" "$d/unattended.md"; }
# rq <role> <rung> <agent> <guard>: the role request file of the folder $d
rq() { printf '{"id": 1, "role": "%s", "rung": %s, "agent": "%s", "guard": "%s"}\n' "$1" "$2" "$3" "$4" >"$d/request.json"; }
# go <tag> [env assignment...]: exec-start in state folder $S/state-<tag>; the fake claude's records are in $S/rec-<tag>
go() {
	tag=$1; shift
	d=$S/state-$tag; rec=$S/rec-$tag; rm -rf "$rec"; rm -f "$S/fakelog"
	env -u SCHED_PROFILE -u SCHED_HARNESS HOME="$home" FAKE_CLAUDE_REC="$rec" FAKE_HARNESS_LOG="$S/fakelog" \
		FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events" PATH="$S/bin:$PATH" "$@" \
		python3 -I "$src/harness.py" exec-start "$S/pid-$tag" "$wt" "$d" PROMPT "$d/unattended.md" "$S/plugin" >"$S/o" 2>"$S/e"
	rc=$?
}
optvals() { awk -v o="$2" 'p { print; p = 0 } $0 == o { p = 1 }' "$1"; }
isval() {
	got=$(optvals "$1" "$2")
	[ "$got" = "$3" ] || { echo "$2 values: '$got', expected exactly '$3'"; return 1; }
}
noopt() { got=$(optvals "$1" "$2"); [ -z "$got" ] || { echo "$2 is in the argv: '$got'"; return 1; }; }
calls() { n=$(grep -c '^--- call$' "$rec/argv" 2>/dev/null) || n=0; [ "$n" = "$1" ] || { echo "the fake claude was called $n times, expected $1"; head -n 3 "$S/e"; return 1; }; }
hasenv() { grep -qxF -- "$1" "$rec/env" || { echo "env lacks $1"; return 1; }; }
noenv() { ! grep -q "^$1=" "$rec/env" || { echo "env has $1"; return 1; }; }
nomarker() { ! grep -q 'marker-.*-S33' "$rec/env" || { echo "a marker value is in the env: $(grep -c 'marker-.*-S33' "$rec/env") lines"; return 1; }; }
noneof() { for v in $MARK_VARS; do noenv "$v" || return 1; done; }
caps() { env -u SCHED_HARNESS ${1:+SCHED_HARNESS=$1} ${2:+FAKE_HARNESS_CAPS=$2} python3 -I "$src/harness.py" capabilities; }
has() { caps "$1" "$2" | grep -qxF "$3" || { echo "capabilities of '$1' lack $3: $(caps "$1" "$2" | tr '\n' ' ')"; return 1; }; }
only() { got=$(caps "$1" "$2" | tr '\n' ' '); [ "$got" = "$3 " ] || { echo "capabilities: '$got', expected '$3'"; return 1; }; }
fakeline() { grep -q "$1" "$S/fakelog" 2>/dev/null || { echo "FAKE_HARNESS_LOG lacks '$1': '$(cat "$S/fakelog" 2>/dev/null)'"; return 1; }; }
nofakeline() { ! grep -q "$1" "$S/fakelog" 2>/dev/null || { echo "FAKE_HARNESS_LOG has '$1': '$(cat "$S/fakelog")'"; return 1; }; }

echo "--- S33-AC-3: capabilities"
ck "S33-AC-3: the Claude Code backend lists role_sessions" has "" "" role_sessions
ck "S33-AC-3: the Claude Code backend named by SCHED_HARNESS lists role_sessions" has claude-code "" role_sessions
ck "S33-AC-3: the fake harness lists role_sessions" has fake "" role_sessions
ck "S33-AC-3: FAKE_HARNESS_CAPS=usage still lists exactly usage" only fake usage usage
ck "S33-AC-3: the Claude Code backend still lists usage" has "" "" usage

echo "--- S33-AC-3: Claude Code, a role session per role"
k=0
for spec in "tester 1 noodlebot-tester tester" "implementer 2 noodlebot-implementer implementer" "slice_reviewer 1 noodlebot-reviewer reviewer" \
	"final_reviewer 1 noodlebot-reviewer reviewer" "difficult 1 noodlebot-implementer implementer"; do
	set -- $spec; role=$1 rung=$2 agent=$3 guard=$4
	k=$((k + 1)); st "r$k"; route "$d" claude-route-$k high; rq "$role" "$rung" "$agent" "$guard"
	go "r$k"
	lbl="S33-AC-3: $role request ($agent, guard $guard)"
	ck "$lbl: the fake claude ran once" calls 1
	ck "$lbl: --agent is $agent, once" isval "$rec/argv" --agent "$agent"
	ck "$lbl: --agent and its value are adjacent in the argv" sh -c 'grep -A1 -x -e "--agent" "$1" | grep -qxF "$2"' sh "$rec/argv" "$agent"
	ck "$lbl: --model is the route's model id, once" isval "$rec/argv" --model claude-route-$k
	ck "$lbl: --effort is the route's effort, once" isval "$rec/argv" --effort high
	ck "$lbl: NOODLEBOT_ROLE=$guard in the child's environment" hasenv "NOODLEBOT_ROLE=$guard"
	ck "$lbl: no forge variable, NOODLEBOT_ROLES, NOODLEBOT_MODELS or NOODLEBOT_MODEL_ROLE in the environment" noneof
	ck "$lbl: none of the exported marker values is in the environment" nomarker
done
st t2; route "$d" claude-route-t2 max; rq tester 1 noodlebot-tester tester
go t2
for v in $MARK_VARS; do
	ck "S33-AC-3: tester request: $v is not in the environment" noenv "$v"
done

echo "--- S33-AC-3: Claude Code, an ordinary session (no request.json)"
st o1; route "$d" claude-route-o1 high
go o1
ck "S33-AC-3: ordinary session: the fake claude ran once" calls 1
ck "S33-AC-3: ordinary session: no --agent in the argv" noopt "$rec/argv" --agent
ck "S33-AC-3: ordinary session: no NOODLEBOT_ROLE in the environment" noenv NOODLEBOT_ROLE
ck "S33-AC-3: ordinary session: NOODLEBOT_FORGE is still in the environment" hasenv NOODLEBOT_FORGE=marker-forge-S33
ck "S33-AC-3: ordinary session: --model is the route's, once" isval "$rec/argv" --model claude-route-o1
ck "S33-AC-3: ordinary session: --effort is the route's, once" isval "$rec/argv" --effort high

echo "--- S33-AC-3: the fake harness"
st f1; route "$d" fake-route-1 high; rq tester 1 noodlebot-tester tester; echo fake >"$d/harness"
go f1 SCHED_HARNESS=fake
ck "S33-AC-3: fake, role start: FAKE_HARNESS_LOG has agent=noodlebot-tester" fakeline 'agent=noodlebot-tester'
ck "S33-AC-3: fake, role start: FAKE_HARNESS_LOG has role=tester" fakeline 'role=tester'
st f2; route "$d" fake-route-2 high; rq slice_reviewer 1 noodlebot-reviewer reviewer; echo fake >"$d/harness"
go f2 SCHED_HARNESS=fake
ck "S33-AC-3: fake, reviewer start: FAKE_HARNESS_LOG has agent=noodlebot-reviewer and role=reviewer" fakeline 'agent=noodlebot-reviewer role=reviewer'
st f3; route "$d" fake-route-3 high; echo fake >"$d/harness"
go f3 SCHED_HARNESS=fake
ck "S33-AC-3: fake, start without request.json: the start is logged" fakeline '^start '
ck "S33-AC-3: fake, start without request.json: FAKE_HARNESS_LOG has no agent=" nofakeline 'agent='
ck "S33-AC-3: fake, start without request.json: FAKE_HARNESS_LOG has no role=" nofakeline 'role='

echo "--- S33-AC-3: the harness README"
ck "S33-AC-3: scheduler/harnesses/README.md mentions role_sessions" grep -q role_sessions "$src/harnesses/README.md"

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
