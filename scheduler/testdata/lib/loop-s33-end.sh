# Shared by scheduler/loop-s33-end.test.sh (bash; source it after loop-s23.sh, loop-s23-model.sh, loop-s32.sh and loop-s33.sh): the fixture
# of the S33 sideways and end runs. It replaces the fake claude of loop-s33.sh by one that also refuses a model for a role call, ends a
# role call on its own and ends the node's call on request:
#   a NODE call   as loop-s33.sh's (requests from rec/roles.todo), and: once rec/end.node exists (s33end_node) it takes the file (moves it to
#                 rec/<n>/end.node, so one call ends by it) and ends the way a node session asks a question: it writes its unit's
#                 QUESTION.md, prints a result event and exits 0
#   a ROLE call   (--agent in its argv) as loop-s33.sh's, and: while it lives it reads rec/refuse.ids (s32refuse): once its own --model id is
#                 listed it prints the provider's refusal (loop-s32.sh's) and exits 1; and it ends well (its result event, exit 0) when
#                 rec/release.call.<n> exists (s33end_release <tag> <n>: that call only), as it does for rec/release.role and rec/release
#   s33end_node <tag>               the live node call ends (rc 0, QUESTION.md)
#   s33end_release <tag> <n>        role call n ends well, the other role calls go on
#   s33end_claims <tag> [<n>]       the number of claims the capacity ledger holds under a role request's folder (a key ending /roles/<n>, or with
#                 /roles/ in it when no <n> is given)
#   s33end_calls_with <tag> <text>  the numbers of the calls with an argument that holds the text, in order, on one line
#   s33end_sideways_ok <tag> <n> <a> <b>   roles/<n>/result.json: outcome ended, a report that is an absolute path to a file holding S33_REPORT,
#                 and routes: exactly two, the first the route of call <a> (name, pool, model, effort of its argv, outcome refused), the
#                 second the route of call <b> (the same, outcome ended)
#   s33end_stopped_ok <tag> <n> <a|none>   roles/<n>/result.json: outcome stopped and a report key; routes: exactly one, the route of call <a>
#                 (name, pool, model, effort of its argv, outcome stopped), or none: an empty list
#   s33end_route <tag> <n> <a>      roles/<n>/route.json is the pick of call <a>
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 prev= agent= id=
for a in "$@"; do
	i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = --agent ] && agent=$a
	[ "$prev" = --model ] && id=$a
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s33-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
if [ -n "$agent" ]; then   # a role session: alive until the test releases it (or everything), or until its model is refused
	while [ ! -e "$rec/release.role" ] && [ ! -e "$rec/release" ] && [ ! -e "$rec/release.call.$n" ] && [ "$t" -lt 3000 ]; do
		if [ -n "$id" ] && [ -s "$rec/refuse.ids" ] && grep -qxF -- "$id" "$rec/refuse.ids"; then
			printf '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"There is an issue with the selected model (%s). It may not exist or you may not have access to it: model %s is not available"}\n' "$id" "$id"
			exit 1
		fi
		sleep 0.1; t=$((t + 1))
	done
	printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}\n' "S33-REPORT-MARKER-5150"
	exit 0
fi
[ -n "${NOODLEBOT_ROLES:-}" ] || : >"$d/no-roles"
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do
	if [ -e "$rec/end.node" ] && mv "$rec/end.node" "$d/end.node" 2>/dev/null; then   # the node session ends by a question
		tag=$(basename "$(dirname "$rec")")
		echo "# Which colour?" >"$rec/../data/state/$tag/node/A01/QUESTION.md"
		printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"asked"}'
		exit 0
	fi
	if [ -s "$rec/roles.todo" ] && [ -n "${NOODLEBOT_ROLES:-}" ] && mv "$rec/roles.todo" "$d/roles.todo" 2>/dev/null; then
		k=0
		while read -r role rung ag; do
			k=$((k + 1))
			printf 'S33-PROMPT-MARKER %s %s\n' "$role" "$k" >"$d/prompt.$k"
			rid=$($NOODLEBOT_ROLES start --role "$role" --rung "$rung" --agent "$ag" --prompt-file "$d/prompt.$k" 2>"$d/roles.err.$k" </dev/null) &&
				printf '%s\n' "$rid" >>"$d/role.ids"
		done <"$d/roles.todo"
	fi
	sleep 0.1; t=$((t + 1))
done
exit 0
EOT
chmod +x "$S23/bin/claude"

s33end_node() { : >"$S23/$1/rec/end.node.tmp" && mv -f "$S23/$1/rec/end.node.tmp" "$S23/$1/rec/end.node"; }
s33end_release() { : >"$S23/$1/rec/release.call.$2"; }
s33end_claims() {   # the capacity ledger's claims whose key is a role request's folder (request <n>'s when given); prints their number
	python3 -I -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(1)
n = 0
for p in v.get("profiles", {}).values():
    n += sum(1 for k in p.get("claims", {}) if ("/roles/" in k if len(sys.argv) < 3 else k.rstrip("/").endswith("/roles/" + sys.argv[2])))
print(n)' "$(dirname "$(s23state "$1")")/capacities.json" ${2:+"$2"} 2>/dev/null
}
s33end_calls_with() {
	local t=$1 c i n out=''
	for ((c = 1; c <= $(s23calls "$t"); c++)); do
		n=$(cat "$S23/$t/rec/$c/argc" 2>/dev/null) || continue
		for ((i = 1; i <= n; i++)); do
			if s23has "$(s23arg "$t" "$c" "$i")" "$2"; then out="$out${out:+ }$c"; break; fi
		done
	done
	echo "$out"
}
# s33end_expect <tag> <call>: "name pool model effort" of the model call <call>'s argv names (the catalog's name and pool)
s33end_expect() {
	local id np
	id=$(s23flagval "$1" "$2" --model) || return 1
	np=$(s32of "$id") || return 1
	echo "${np% *} ${np#* } $id $(s23flagval "$1" "$2" --effort)"
}
s33end_sideways_ok() {
	local t=$1 r e1 e2
	r=$(s33rdir "$t" "$2"); e1=$(s33end_expect "$t" "$3") && e2=$(s33end_expect "$t" "$4") || return 1
	python3 -I -c 'import json, os, sys
f, marker, e1, e2 = sys.argv[1:]
v = json.load(open(f))
rep = v["report"]
ok = v["outcome"] == "ended" and os.path.isabs(rep) and marker in open(rep).read()
r = v["routes"]
def route(x, e, outcome):
    n, p, m, ef = e.split()
    return x["name"] == n and x["pool"] == p and x["model"] == m and x["effort"] == ef and x["outcome"] == outcome
ok = ok and len(r) == 2 and route(r[0], e1, "refused") and route(r[1], e2, "ended")
sys.exit(0 if ok else 1)' "$r/result.json" "$S33_REPORT" "$e1" "$e2" 2>/dev/null
}
s33end_stopped_ok() {
	local t=$1 r e=none
	r=$(s33rdir "$t" "$2")
	[ "$3" = none ] || e=$(s33end_expect "$t" "$3") || return 1
	python3 -I -c 'import json, sys
f, e = sys.argv[1:]
v = json.load(open(f))
r = v["routes"]
ok = v["outcome"] == "stopped" and "report" in v and isinstance(r, list)
if e == "none":
    ok = ok and r == []
else:
    n, p, m, ef = e.split()
    ok = ok and len(r) == 1 and r[0]["name"] == n and r[0]["pool"] == p and r[0]["model"] == m and r[0]["effort"] == ef and r[0]["outcome"] == "stopped"
sys.exit(0 if ok else 1)' "$r/result.json" "$e" 2>/dev/null
}
s33end_route() {
	local t=$1 r e n p m ef
	r=$(s33rdir "$t" "$2"); e=$(s33end_expect "$t" "$3") || return 1
	read -r n p m ef <<EOT
$e
EOT
	[ "$(s32jv "$r/route.json" name)" = "$n" ] && [ "$(s32jv "$r/route.json" pool)" = "$p" ] && [ "$(s32jv "$r/route.json" model)" = "$m" ] &&
		[ "$(s32jv "$r/route.json" effort)" = "$ef" ] && [ "$(cat "$r/profile" 2>/dev/null)" = "$p" ]
}
