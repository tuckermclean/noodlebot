#!/bin/sh
# P05: GET attempt stats over api.sock on the same ledgers as attempt_stats.py --json.
#   sh scheduler/api-p05.test.sh
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
. "$src/testdata/lib/api-common.sh"
. "$src/testdata/lib/api-setup.sh"
cp "$tmp/bin/gh" "$tmp/bin/claude"
ln -s "$home/.config/noodlebot/token" "$tmp/bin/token"

# Both ledgers have runs in the default week. The narrower range includes
# both endpoints but omits runs on either side. One older run misses both.
export TZ=UTC0
today=$(date +%F)
ago() { date -d "$today $1 days ago" +%F; }
since=$(ago 4)
until=$(ago 2)
for repo in alpha beta; do
	sed -e "s/@old@/$(ago 7)/g" -e "s/@early@/$(ago 6)/g" -e "s/@late@/$(ago 1)/g" \
		-e "s/@since@/$since/g" -e "s/@until@/$until/g" "$fix/p05/$repo.jsonl" \
		>"$data/state/$repo/role-runs.jsonl" || fail "P05-AC-1: cannot prepare $repo ledger"
done
echo acme/empty >>"$home/.config/noodlebot/repos"

same_json() {
	python3 -I -c 'import json, sys
sys.exit(json.load(open(sys.argv[1])) != json.load(open(sys.argv[2])))' "$tmp/resp" "$1" 2>/dev/null
}

stats() { # path and the corresponding attempt_stats.py options
	path=$1; shift
	python3 -I "$src/attempt_stats.py" --json "$@" >"$tmp/expected" || fail "P05-AC-1: attempt_stats.py failed for $path"
	get "P05-AC-1 P05-AC-3" "$path" stats
	if [ "$code" = 200 ]; then
		if same_json "$tmp/expected"; then pass "P05-AC-1: GET $path matches attempt_stats.py --json $*"
		else fail "P05-AC-1: GET $path differs from attempt_stats.py --json $*"; fi
	fi
}

start_server || fail "P05-AC-1: api.py did not start: $(tail -n 1 "$tmp/api.out")"
# Take the baseline after startup so the socket and locks are covered too.
snapshot() {
	find "$data" -printf '%p %y %i %s %T@ %C@\n' | sort
	find "$data" -type f -exec cksum {} + | sort
}
snapshot >"$tmp/before"

all=/v1/stats
one=/v1/repos/acme/alpha/stats
range="?since=$since&until=$until"
stats "$all"
stats "$one" --repo acme/alpha
stats "$all$range" --since "$since" --until "$until"
stats "$one$range" --repo acme/alpha --since "$since" --until "$until"

for path in "$all" "$one"; do
	err P05-AC-2 GET "$path?since=2026-02-30" 400
	err P05-AC-2 GET "$path?until=tomorrow" 400
done
get "P05-AC-2 P05-AC-3" /v1/repos/acme/empty/stats stats
if [ "$code" = 200 ]; then
	chk P05-AC-2 "a listed repository without a ledger has empty groups" "d['groups'] == []"
	# A missing route would give a generic 404 for both repositories.
	err P05-AC-2 GET /v1/repos/other/alpha/stats 404
fi

req GET /v1/schema/stats
if [ "$code" = 200 ] && same_json "$schemas/stats.json"; then
	pass "P05-AC-3: /v1/schema/stats serves scheduler/api-schema/v1/stats.json"
else
	fail "P05-AC-3: /v1/schema/stats answered $code or differs from stats.json"
fi

# The CLI treats github:owner/name and owner/name as one repository, so the
# single-repository route must too, whichever spelling is listed or requested.
repos_file=$home/.config/noodlebot/repos
printf 'github:acme/alpha\ngithub:acme/beta\n' >"$repos_file"
stats "$all"
chk P05-AC-1 "GET /v1/stats returns the canonical names of github:-listed repositories" "d['repos'] == ['acme/alpha', 'acme/beta']"
for name in $(jx "' '.join(d['repos'])"); do
	stats "/v1/repos/$name/stats" --repo "$name"
	stats "/v1/repos/github:$name/stats$range" --repo "github:$name" --since "$since" --until "$until"
done
printf 'acme/alpha\nacme/beta\n' >"$repos_file"
stats "/v1/repos/github:acme/alpha/stats" --repo github:acme/alpha
printf 'github:acme/alpha\ngithub:acme/empty\n' >"$repos_file"
get "P05-AC-2 P05-AC-3" /v1/repos/acme/empty/stats stats &&
	chk P05-AC-2 "a github:-listed repository without a ledger has empty groups" "d['groups'] == []"
for name in other/alpha github:other/alpha gitlab:acme/alpha; do
	err P05-AC-2 GET "/v1/repos/$name/stats" 404
done

snapshot >"$tmp/after"
if ! cmp -s "$tmp/before" "$tmp/after"; then
	fail "P05-AC-2: requests changed the runtime root: $(diff "$tmp/before" "$tmp/after" | head -n 4 | tr '\n' ' ')"
elif [ "$fails" = 0 ]; then
	pass "P05-AC-2: requests left the runtime root unchanged"
fi
[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
