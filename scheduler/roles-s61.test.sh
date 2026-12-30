#!/bin/sh
# S61 role-rung-bounds (S61-AC-1, S61-AC-2, S61-AC-3): a role request past its role's ladder is refused.
#   start    reads $NOODLEBOT_STATE/models.json before it claims a request folder. A rung past the ladder's length, or a
#            copy that is there and unusable (unreadable, not JSON, not version 2, no ladder for the role), exits 2 with
#            one message on stderr and leaves the state folder as it was. With no copy the request is published.
#   check    the command the loop asks before the router (no NOODLEBOT_STATE needed, writes nothing):
#              python3 -I roles.py check --role R --rung K --policy FILE
#            exit 0: the ladder has rung K. exit 3: it has no such rung. exit 4: the policy is unavailable.
#            On 3 and 4 the reason is one line on stdout, and stderr is empty.
# Message facts (the wording around them is free, matched without case):
#   no such rung        the role, "rung <K>", "<N> rung" or "<N> rungs"; from start also "no higher rung", not to be made
#                       (or repeated) again, and "ladder --role"
#   policy unavailable  "policy", "unavailable"; from start also "not a fault of the rung", not to be repeated, and
#                       "ladder --role"
#   sh scheduler/roles-s61.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S61-roles.XXXXXX") && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
. "$src/testdata/lib/common.sh"
unset NOODLEBOT_STATE NOODLEBOT_ROLES NOODLEBOT_MODELS NOODLEBOT_ROLES_POLL

# implementer has three rungs; tester, slice_reviewer, final_reviewer and difficult have one
r='{"tiers": [2, 2], "effort": "high"}'
one="{\"ladder\": [$r]}"
printf '{"version": 2, "tester": %s, "slice_reviewer": %s, "final_reviewer": %s, "difficult": %s, "implementer": {"ladder": [%s, %s, %s]}}\n' \
	"$one" "$one" "$one" "$one" "$r" "$r" "$r" >"$tmp/policy.json"
printf 'Do the step.\n' >"$tmp/prompt.txt"

nst=0
# fresh: a new unit state folder, its path in $st, with no policy copy
fresh() {
	nst=$((nst + 1))
	st=$tmp/state$nst
	mkdir -p "$st"
}
# snap: every path under $st, with the content of each file
snap() { (cd "$st" && find . | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort); }
# start_req <role> <rung>: roles.py start in $st; $out, $err, $rc
start_req() {
	_as=
	[ "$1" != difficult ] || _as="--as tester"
	# shellcheck disable=SC2086
	out=$(NOODLEBOT_STATE=$st python3 -I -B "$src/roles.py" start --role "$1" --rung "$2" --agent a $_as \
		--prompt-file "$tmp/prompt.txt" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt")
}
# check_req <role> <rung> <policy file>: roles.py check; $out, $err, $rc
check_req() {
	out=$(python3 -I -B "$src/roles.py" check --role "$1" --rung "$2" --policy "$3" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt")
}
# has <text> <extended regex>...: the text matches every one
has() {
	_t=$1
	shift
	for _re in "$@"; do
		printf '%s\n' "$_t" | grep -qiE -- "$_re" || return 1
	done
}
AGAIN='(not|never)( to)?( be)? (made|make|repeat|repeated)'

# published <name> <role> <rung>: start exits 0, prints an id and writes that request with the role and rung
published() {
	start_req "$2" "$3"
	if [ "$rc" = 0 ] && python3 -I -B -c 'import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if (d["role"], d["rung"]) == (sys.argv[2], int(sys.argv[3])) else 1)' "$st/roles/$out/request.json" "$2" "$3" 2>/dev/null; then
		pass "$1"
	else
		fail "$1 (rc=$rc out=$out err=$err)"
	fi
}
# refused_rung <name> <role> <rung asked> <rungs>: start exits 2, says why, and the state folder is as before
refused_rung() {
	_before=$(snap)
	start_req "$2" "$3"
	_after=$(snap)
	if [ "$rc" = 2 ] && [ -z "$out" ] && has "$err" "$2" "rung $3([^0-9]|\$)" "(^|[^0-9])$4 rungs?([^a-z]|\$)"; then
		pass "$1: exit 2 naming the role, rung $3 and $4 rung(s)"
	else
		fail "$1: exit 2 naming the role, rung $3 and $4 rung(s) (rc=$rc out=$out err=$err)"
	fi
	if has "$err" 'no higher rung' "$AGAIN" 'ladder --role'; then
		pass "$1: says no higher rung exists, not to make the request again, and ladder --role"
	else
		fail "$1: says no higher rung exists, not to make the request again, and ladder --role (err=$err)"
	fi
	if [ "$rc" != 0 ] && [ "$_before" = "$_after" ]; then
		pass "$1: the state folder holds what it held before"
	else
		fail "$1: the state folder holds what it held before (rc=$rc now: $(printf '%s' "$_after" | tr '\n' ' '))"
	fi
}
# refused_policy <name> <role>: the copy in $st is unusable
refused_policy() {
	_before=$(snap)
	start_req "$2" 1
	_after=$(snap)
	if [ "$rc" = 2 ] && [ -z "$out" ] && has "$err" 'policy' 'unavailable' 'not a fault of the rung' &&
		! has "$err" 'no higher rung'; then
		pass "$1: exit 2, the policy is unavailable, not a fault of the rung"
	else
		fail "$1: exit 2, the policy is unavailable, not a fault of the rung (rc=$rc out=$out err=$err)"
	fi
	if has "$err" "$AGAIN" 'ladder --role'; then
		pass "$1: says not to repeat the request until ladder --role reads the ladder"
	else
		fail "$1: says not to repeat the request until ladder --role reads the ladder (err=$err)"
	fi
	if [ "$rc" != 0 ] && [ "$_before" = "$_after" ]; then
		pass "$1: the state folder holds what it held before"
	else
		fail "$1: the state folder holds what it held before (rc=$rc now: $(printf '%s' "$_after" | tr '\n' ' '))"
	fi
}

echo "== S61-AC-1: start publishes every rung the ladder has and refuses the next"
# <role>:<rungs of its ladder>
for case in implementer:3 tester:1 slice_reviewer:1 final_reviewer:1 difficult:1; do
	role=${case%:*}
	n=${case#*:}
	fresh
	cp "$tmp/policy.json" "$st/models.json"
	# refused first on a state folder with no roles/, then again beside published requests
	refused_rung "S61-AC-1 $role rung $((n + 1)), first request" "$role" $((n + 1)) "$n"
	k=1
	while [ "$k" -le "$n" ]; do
		published "S61-AC-1 $role rung $k of $n is published" "$role" "$k"
		k=$((k + 1))
	done
	refused_rung "S61-AC-1 $role rung $((n + 1)), after published requests" "$role" $((n + 1)) "$n"
done

echo "== S61-AC-2: a policy copy that is there and unusable is refused; no copy publishes"
fresh
mkdir "$st/models.json" # a folder in the file's place: unreadable, for root too
refused_policy "S61-AC-2 an unreadable copy" tester
fresh
printf 'not json\n' >"$st/models.json"
refused_policy "S61-AC-2 a copy that is not JSON" tester
fresh
sed 's/"version": 2/"version": 1/' "$tmp/policy.json" >"$st/models.json"
refused_policy "S61-AC-2 a version 1 copy" tester
fresh
printf '{"version": 2, "implementer": %s}\n' "$one" >"$st/models.json"
refused_policy "S61-AC-2 a copy with no entry for the role" tester
fresh
printf '{"version": 2, "tester": {"ladder": []}}\n' >"$st/models.json"
refused_policy "S61-AC-2 a copy with an empty ladder for the role" tester
fresh
published "S61-AC-2 with no policy copy the request is published" tester 2

echo "== S61-AC-3: check, the command the loop asks, tells a missing rung from an unavailable policy"
fresh
cp "$tmp/policy.json" "$st/models.json"
before=$(snap)
for case in implementer:1 implementer:3 tester:1 slice_reviewer:1 final_reviewer:1 difficult:1; do
	role=${case%:*}
	k=${case#*:}
	check_req "$role" "$k" "$st/models.json"
	if [ "$rc" = 0 ]; then pass "S61-AC-3 check: $role rung $k exists, exit 0"; else fail "S61-AC-3 check: $role rung $k exists, exit 0 (rc=$rc err=$err)"; fi
done
# <role>:<rung asked>:<rungs>
for case in implementer:4:3 tester:2:1 slice_reviewer:2:1 final_reviewer:2:1 difficult:2:1; do
	role=${case%%:*}
	n=${case##*:}
	k=${case#*:}
	k=${k%:*}
	check_req "$role" "$k" "$st/models.json"
	if [ "$rc" = 3 ] && [ -z "$err" ] && [ "$(printf '%s\n' "$out" | wc -l)" = 1 ] &&
		has "$out" "$role" "rung $k([^0-9]|\$)" "(^|[^0-9])$n rungs?([^a-z]|\$)" && ! has "$out" 'unavailable'; then
		pass "S61-AC-3 check: $role rung $k does not exist, exit 3 naming the rung and $n rung(s)"
	else
		fail "S61-AC-3 check: $role rung $k does not exist, exit 3 naming the rung and $n rung(s) (rc=$rc out=$out err=$err)"
	fi
done
if [ "$before" = "$(snap)" ] && [ "$rc" = 3 ]; then pass "S61-AC-3 check writes nothing"; else fail "S61-AC-3 check writes nothing (rc=$rc)"; fi
mkdir "$tmp/unreadable.json"
printf 'not json\n' >"$tmp/notjson.json"
sed 's/"version": 2/"version": 1/' "$tmp/policy.json" >"$tmp/v1.json"
printf '{"version": 2, "implementer": %s}\n' "$one" >"$tmp/noladder.json"
for f in unreadable notjson v1 noladder; do
	check_req tester 1 "$tmp/$f.json"
	if [ "$rc" = 4 ] && [ -z "$err" ] && [ "$(printf '%s\n' "$out" | wc -l)" = 1 ] &&
		has "$out" 'policy' 'unavailable' && ! has "$out" 'no higher rung'; then
		pass "S61-AC-3 check: $f policy is unavailable, exit 4"
	else
		fail "S61-AC-3 check: $f policy is unavailable, exit 4 (rc=$rc out=$out err=$err)"
	fi
done

[ "$fails" = 0 ]
