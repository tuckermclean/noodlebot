# Shared by scheduler/loop-s33.test.sh (bash; source it after loop-s23.sh, loop-s23-model.sh and loop-s32.sh): the fixture of the
# S33 (role sessions) loop runs. It replaces the fake claude of loop-s32.sh by one that tells a node's call from a role's call:
#   a NODE call (no --agent in its argv) records its call as loop-s23.sh's does (rec/<n>/arg.<i>, argc, env, pwd, pid) and, while
#                      it lives, looks every 0.1 s for rec/roles.todo (s33todo writes it, renamed into place). A todo is one request a
#                      line, "<role> <rung> <agent>": the call moves the file to rec/<n>/roles.todo and, for the k-th line, writes
#                      rec/<n>/prompt.<k> (the text S33-PROMPT-MARKER <role> <k>), runs `$NOODLEBOT_ROLES start --role <role> --rung <rung>
#                      --agent <agent> --prompt-file rec/<n>/prompt.<k>` (word-split, as a session gets it) and appends the id it
#                      printed to rec/<n>/role.ids (the command's stderr is rec/<n>/roles.err.<k>). With no NOODLEBOT_ROLES in its
#                      environment it makes no request and writes rec/<n>/no-roles. It stays alive until rec/release.
#   a ROLE call (--agent <name> in its argv) records the same, prints the init line, stays alive until the test releases it
#                      (s33release <tag>: rec/release.role; rec/release ends it too), then prints the stream's last event, a
#                      `result` whose text is S33_REPORT, and exits 0.
# Folders (under the run's state folder, node A01): roles/<n>/ of each request.
#   s33todo <tag> <line>...           the requests the node's call makes (a node call that is alive, or the next one)
#   s33release <tag>                  the role calls end (their result event is printed): rec/release.role
#   s33unit <tag>                     the node A01's state folder;  s33rdir <tag> <n>: its roles/<n>/ folder
#   s33roles <tag>                    the run's own roles.py (the nb copy's), as the loop's NOODLEBOT_ROLES gives it: "python3 -I <path>"
#   s33hasarg <tag> <call> <text>     one argument of that call holds the text;  s33gone <tag> <call> <NAME>...: none of those variables is set
#   s33route_ok <tag> <call> <n>      roles/<n>/ holds route.json (the pick of the model call's argv names: name, pool, model, effort,
#                                     rung, tier, harness) and `profile` = its pool
#   s33result_ok <tag> <n> <call>     roles/<n>/result.json: outcome ended, a report that is an absolute path to a file holding
#                                     S33_REPORT, one route with name, pool, model (the call's), effort and outcome
#   s33started_line <tag> <id> <name> <pool>   the one status-log line that says `role session` holds A01, the id, the name and the pool
S33_REPORT=S33-REPORT-MARKER-5150
S33_PROMPT=S33-PROMPT-MARKER
S33_NOFORGE="NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_FORGE_TOKEN_SCRIPT GH_TOKEN GITHUB_TOKEN NOODLEBOT_ROLES NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE"
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 prev= agent=
for a in "$@"; do
	i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = --agent ] && agent=$a
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s33-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
if [ -n "$agent" ]; then   # a role session: alive until the test releases the roles (or everything)
	while [ ! -e "$rec/release.role" ] && [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do sleep 0.1; t=$((t + 1)); done
	printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}\n' "S33-REPORT-MARKER-5150"
	exit 0
fi
[ -n "${NOODLEBOT_ROLES:-}" ] || : >"$d/no-roles"
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do
	if [ -s "$rec/roles.todo" ] && [ -n "${NOODLEBOT_ROLES:-}" ] && mv "$rec/roles.todo" "$d/roles.todo" 2>/dev/null; then
		k=0
		while read -r role rung ag; do
			k=$((k + 1))
			printf 'S33-PROMPT-MARKER %s %s\n' "$role" "$k" >"$d/prompt.$k"
			id=$($NOODLEBOT_ROLES start --role "$role" --rung "$rung" --agent "$ag" --prompt-file "$d/prompt.$k" 2>"$d/roles.err.$k" </dev/null) &&
				printf '%s\n' "$id" >>"$d/role.ids"
		done <"$d/roles.todo"
	fi
	sleep 0.1; t=$((t + 1))
done
exit 0
EOT
chmod +x "$S23/bin/claude"

s33todo() {
	local t=$1; shift
	printf '%s\n' "$@" >"$S23/$t/rec/roles.todo.tmp" && mv -f "$S23/$t/rec/roles.todo.tmp" "$S23/$t/rec/roles.todo"
}
s33release() { : >"$S23/$1/rec/release.role"; }
s33unit() { echo "$(s23state "$1")/node/A01"; }
s33rdir() { echo "$(s33unit "$1")/roles/$2"; }
s33roles() { echo "python3 -I $(cd -P "$S23/$1/nb/scheduler" && pwd -P)/roles.py"; }
s33hasarg() {
	local c i
	c=$(cat "$S23/$1/rec/$2/argc" 2>/dev/null) || return 1
	for ((i = 1; i <= c; i++)); do s23has "$(s23arg "$1" "$2" "$i")" "$3" && return 0; done
	return 1
}
s33gone() {
	local t=$1 n=$2 v; shift 2
	[ -s "$S23/$t/rec/$n/env" ] || return 1
	for v in "$@"; do ! s23set "$t" "$n" "$v" || return 1; done
}
s33route_ok() {
	local t=$1 n=$2 r u id np nm pool k
	r=$(s33rdir "$t" "$3"); id=$(s23flagval "$t" "$n" --model) || return 1
	np=$(s32of "$id") || return 1; nm=${np% *} pool=${np#* }
	[ "$(s32jv "$r/route.json" name)" = "$nm" ] && [ "$(s32jv "$r/route.json" pool)" = "$pool" ] &&
		[ "$(s32jv "$r/route.json" model)" = "$id" ] && [ "$(s32jv "$r/route.json" effort)" = "$(s23flagval "$t" "$n" --effort)" ] || return 1
	for k in rung tier harness; do [ -n "$(s32jv "$r/route.json" "$k")" ] || return 1; done
	[ "$(cat "$r/profile" 2>/dev/null)" = "$pool" ]
}
s33result_ok() {
	local t=$1 r id np
	r=$(s33rdir "$t" "$2"); id=$(s23flagval "$t" "$3" --model) || return 1
	np=$(s32of "$id") || return 1
	python3 -I -c 'import json, os, sys
f, model, name, pool, effort, marker = sys.argv[1:]
v = json.load(open(f))
rep = v["report"]
ok = v["outcome"] == "ended" and os.path.isabs(rep) and marker in open(rep).read()
r = v["routes"]
ok = ok and len(r) == 1 and r[0]["model"] == model and r[0]["name"] == name and r[0]["pool"] == pool and r[0]["effort"] == effort and bool(r[0]["outcome"])
sys.exit(0 if ok else 1)' "$r/result.json" "$id" "${np% *}" "${np#* }" "$(s23flagval "$t" "$3" --effort)" "$S33_REPORT" 2>/dev/null
}
s33started_line() {
	local l
	l=$(grep -F 'role session' "$(s23log "$1")" 2>/dev/null | sed -n 1p)
	[ -n "$l" ] || return 1
	l=${l#* }   # the time stamp goes
	s23has "$l" A01 && s23has "$l" "$3" && s23has "$l" "$4" && printf '%s\n' "$l" | grep -qE "(^|[^0-9A-Za-z])$2([^0-9A-Za-z]|\$)"
}
# the catalog and the policy of the run with a model that cannot take a role request: a Codex pool (HARNESS=codex: no role_sessions)
# holds the only model of the tester's tier (2); every other role has tier 4 (cat-alpha, a claude-code pool)
s33catalog_cx() {
	local h=$S23/$1/home/.config/noodlebot
	cat >"$h/catalog.json.tmp" <<'EOT'
{
  "version": 1,
  "token_mix": {"input": 3, "output": 1},
  "models": [
    {"name": "cat-alpha", "pool": "poolalpha", "model": "fake-id-alpha", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"},
    {"name": "cat-codex", "pool": "poolcodex", "model": "fake-id-codex", "efforts": ["medium", "high"], "tier": 2, "cost": "subscription"}
  ]
}
EOT
	mv -fT "$h/catalog.json.tmp" "$h/catalog.json"
}
s33policy_cx() {
	local h=$S23/$1/home/.config/noodlebot
	python3 -I -c 'import json
r = {"ladder": [{"tiers": [4, 4], "effort": "high"}]}
d = {k: r for k in ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer", "difficult")}
d["tester"] = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
print(json.dumps(dict(version=2, **d)))' >"$h/models.json.tmp" && mv -fT "$h/models.json.tmp" "$h/models.json"
}
