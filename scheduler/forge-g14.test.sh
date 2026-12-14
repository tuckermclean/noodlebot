#!/bin/sh
# G14: the gate's operations of the forge interface (slice 1: G14-AC-1, G14-AC-2).
#   sh scheduler/forge-g14.test.sh   (make test)
#
#   G14-AC-1  pr auto-merge (squash auto-merge on only at the given head: one GraphQL enablePullRequestAutoMerge call with every value
#             a variable; another head, a clean PR, a repository that does not allow auto-merge, a fake forge without the capability),
#             pr auto-merge-off (also when it is off), the README's rows of the new operations
#   G14-AC-2  `auto_merge` and `labels` of pr view and pr list, pr files (every page, a rename's two paths, `complete`)
# Both backends (the GitHub backend over the gh emulator testdata/forge/fakegh.py, which records each call, and the fake forge
# testdata/forge/fake.py, which records its calls when $FAKE_FORGE_CALLS is set), through the Python interface and the CLI. The cases
# are testdata/forge/g14.py (which documents the fake world's shapes the cases assume). Later slices append their cases to that file,
# or add another group script run beside it (see `group` below). All scratch files are under $tmp/G14; HOME is scratch: the real
# token script is never run and no GH_TOKEN is set.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
td=$src/testdata/forge
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
G=$tmp/G14
mkdir -p "$G/home"
real_git=$(command -v git)
export HOME=$G/home XDG_CONFIG_HOME=$G/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
fails=0

# group <name> <script>: a case script in a work folder of its own (its own gh emulator and state), started in the background
group() {
	mkdir -p "$G/$1/bin"
	printf '#!/bin/sh\nexec python3 -W ignore "%s/fakegh.py" "$@"\n' "$td" >"$G/$1/bin/gh"
	chmod +x "$G/$1/bin/gh"
	python3 -I "$td/$2" "$G/$1" "$real_git" >"$G/$1.out" 2>"$G/$1.err" &
}
# collect <name> <what>: the group's lines, its FAIL count, and a FAIL when it did not run to its end
collect() {
	cat "$G/$1.out"
	fails=$((fails + $(grep -c '^FAIL: ' "$G/$1.out")))
	grep -q '^DONE$' "$G/$1.out" || { echo "FAIL: G14: the cases of $2 did not run to their end: $(tail -n 3 "$G/$1.err" | tr '\n' ' ')"; fails=$((fails + 1)); }
}

group a g14.py
group b g14b.py
group c g14c.py
group d g14d.py
group e g14e.py
group f g14f.py
wait
collect a "slice 1 (auto-merge, pr view and pr list keys, pr files)"
collect b "slice 2 (commit status, commit statuses, branch protection, capabilities, reviewer refusals)"
collect c "the slice 1 fix (pr list --json auto_merge of a bot, pr files complete at the cap)"
collect d "slice 3 (the argument forms of the gate operations, the session's refusals)"
collect e "the slice 2 fix (branch protection lists a required check once)"
collect f "the slice 3 fix (the session's refusal covers the gate context in any letter case)"
[ "$fails" -eq 0 ] || { echo "forge-g14: $fails check(s) failed"; exit 1; }
echo "forge-g14: all checks passed"
