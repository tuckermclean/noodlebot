# Shared by scheduler/loop-s32.test.sh (bash; source it after loop-s23.sh and loop-s23-model.sh): the fixture of the S32
# (routed sessions) loop runs. It replaces the fake claude of loop-s23.sh by one that also refuses a model, and adds the
# catalog, the two pools and the readers of a unit's route.
#   the fake claude    records a call as loop-s23.sh's does (rec/<n>/arg.<i>, argc, env, pwd, pid) and stays alive until the test
#                      releases it. While it lives it reads rec/refuse.ids (one model id a line): once its own --model id is
#                      listed it prints the provider's refusal (the stream of loop-s23-refuse.test.sh) and exits 1, so the test
#                      decides when a start is refused (s32refuse <tag> <id>) and can read the unit's folder while it runs
#   s32catalog <tag>   the run's ~/.config/noodlebot/catalog.json: two subscription models of tier 4, cat-alpha (id fake-id-alpha,
#                      pool poolalpha) and cat-beta (fake-id-beta, poolbeta); s32pools <tag>: the two pools' profile files
#   s32policy <tag>    the run's version 2 policy (every role: one rung, tier 4, effort high)
#   s32unit <tag>      the state folder of node A01;  s32jv <file> <key>: a key of a JSON file;  s32refuse <tag> <id>
#   s32route_ok <tag> <n>   call n's unit folder (read while the call lives) holds route.json with the pick of the model call n's
#                      argv names (name, pool, model, effort, and the keys rung, tier, harness) and `profile` = its pool
#   s32started <tag> <k> <name> <pool>   the k-th `started A01 ` status line holds the model's catalog name and the pool
#   s32end <tag> <n> <perr|question>   call n of the fake ends as a provider error (rc 1) or a question after a tool_result with the refusal phrase (rc 0)
#   s32held <tag> <name>    model-holds.json holds a hold of that catalog model that has not ended
S32_ALPHA=cat-alpha:poolalpha:fake-id-alpha
S32_BETA=cat-beta:poolbeta:fake-id-beta
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 id= prev=
for a in "$@"; do
	i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = --model ] && id=$a
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s32-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do
	if [ -n "$id" ] && [ -s "$rec/refuse.ids" ] && grep -qxF -- "$id" "$rec/refuse.ids"; then
		printf '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"There is an issue with the selected model (%s). It may not exist or you may not have access to it: model %s is not available"}\n' "$id" "$id"
		exit 1
	fi
	if [ -s "$rec/end.$n" ]; then   # s32end: this call ends the way the file says
		case $(cat "$rec/end.$n") in
		perr)   # the provider fails: an API error is the stream's end
			printf '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"API Error: 529 overloaded_error"}\n'
			exit 1 ;;
		question)   # a session that read the loop's own source (a tool_result holds the refusal phrase), asked a question and ended well
			printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu1","content":"scheduler/loop.sh: grep -qF issue with the selected model session.jsonl"}]}}'
			tag=$(basename "$(dirname "$rec")")
			echo "# Which colour?" >"$rec/../data/state/$tag/node/A01/QUESTION.md"
			printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"asked"}'
			exit 0 ;;
		esac
	fi
	sleep 0.1; t=$((t + 1))
done
exit 0
EOT
chmod +x "$S23/bin/claude"

s32catalog() {
	local h=$S23/$1/home/.config/noodlebot
	cat >"$h/catalog.json.tmp" <<'EOT'
{
  "version": 1,
  "token_mix": {"input": 3, "output": 1},
  "models": [
    {"name": "cat-alpha", "pool": "poolalpha", "model": "fake-id-alpha", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"},
    {"name": "cat-beta", "pool": "poolbeta", "model": "fake-id-beta", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"}
  ]
}
EOT
	mv -fT "$h/catalog.json.tmp" "$h/catalog.json"
}
s32pools() {   # two subscription pools on the run's own OAuth token (the profile has no TOKEN_FILE: the default oauth-token)
	local p
	for p in poolalpha poolbeta; do s23profile "$1" "$p" AUTH=oauth; done
}
# s32policy <tag>: the run's models.json: a version 2 policy whose every role has one rung of tier 4 (the catalog's) and effort high
s32policy() {
	local h=$S23/$1/home/.config/noodlebot
	python3 -I -c 'import json
r = {"ladder": [{"tiers": [4, 4], "effort": "high"}]}
print(json.dumps(dict(version=2, **{k: r for k in ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer", "difficult")})))' >"$h/models.json.tmp" &&
		mv -fT "$h/models.json.tmp" "$h/models.json"
}
s32nomodelvars() { [ -s "$S23/$1/rec/$2/env" ] && ! s23set "$1" "$2" NOODLEBOT_MODELS && ! s23set "$1" "$2" NOODLEBOT_MODEL_ROLE; }
s32once() { [ "$(s23nflag "$1" "$2" "$3")" = 1 ]; }
s32unit() { echo "$(s23state "$1")/node/A01"; }
s32jv() { python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1]))[sys.argv[2]]
print(v)' "$1" "$2" 2>/dev/null; }
# s32end <tag> <n> <perr|question>: call n (alive, or not yet called) ends the way the word says: perr, a provider error (rc 1, API Error 529);
# question, rc 0 with QUESTION.md after a tool_result that holds the refusal phrase (the raw stream only mentions it)
s32end() { printf '%s\n' "$3" >"$S23/$1/rec/end.$2.tmp" && mv -f "$S23/$1/rec/end.$2.tmp" "$S23/$1/rec/end.$2"; }
s32refuse() { printf '%s\n' "$2" >>"$S23/$1/rec/refuse.ids"; }
# s32of <id>: the model's "name pool" of the catalog above
s32of() { case $1 in fake-id-alpha) echo "cat-alpha poolalpha" ;; fake-id-beta) echo "cat-beta poolbeta" ;; *) return 1 ;; esac; }
s32route_ok() {
	local t=$1 n=$2 u id np nm pool k
	u=$(s32unit "$t"); id=$(s23flagval "$t" "$n" --model) || return 1
	np=$(s32of "$id") || return 1; nm=${np% *} pool=${np#* }
	[ "$(s32jv "$u/route.json" name)" = "$nm" ] && [ "$(s32jv "$u/route.json" pool)" = "$pool" ] &&
		[ "$(s32jv "$u/route.json" model)" = "$id" ] && [ "$(s32jv "$u/route.json" effort)" = "$(s23flagval "$t" "$n" --effort)" ] || return 1
	for k in rung tier harness; do [ -n "$(s32jv "$u/route.json" "$k")" ] || return 1; done
	[ "$(cat "$u/profile" 2>/dev/null)" = "$pool" ]
}
s32started() { local l; l=$(grep -F 'started A01 ' "$(s23log "$1")" 2>/dev/null | sed -n "${2}p"); [ -n "$l" ] && s23has "$l" "$3" && s23has "$l" "$4"; }
s32held() {
	python3 -I -c 'import json, sys, time
v = json.load(open(sys.argv[1]))
sys.exit(0 if isinstance(v, dict) and sys.argv[2] in v and v[sys.argv[2]]["until"] > time.time() else 1)' \
		"$S23/$1/data/state/model-holds.json" "$2" 2>/dev/null
}
