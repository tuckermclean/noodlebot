#!/bin/sh
# S16 slice G: the forge reads `pr threads` and `ci jobs` (they support S16-AC-5's thread handling and S16-AC-2's ci.json).
#   sh scheduler/forge-s16.test.sh   (make test)
#
#   pr threads --number N   every thread of a PR (every page): id, resolved, resolved_by (null, a login, a bot's login with the
#                           [bot] suffix) and the comment ids; read-only; [] for a PR with no thread
#   ci jobs --run N [--attempt N]   the jobs `ci logs` gives (id, name, conclusion, html_url, same order) without a log and
#                           without any request for one, so a job whose log is gone or refused is still listed
#   both                    in forge.OPERATIONS and `forge.py ops`, README rows, the accepted form of each argument (BadValue /
#                           exit 2 before any call), allowed (reads) under the reviewer profile, which uses the reviewer's token
# Both backends (the GitHub backend over the gh emulator testdata/forge/fakegh.py, which records each call, and the fake forge
# testdata/forge/fake.py, which records its calls when $FAKE_FORGE_CALLS is set), through the Python interface and the CLI. The
# cases are testdata/forge/s16.py (which documents the fake world's shapes the cases assume). All scratch files are under
# $tmp/S16; HOME is scratch: the real token script is never run and no GH_TOKEN is set.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
td=$src/testdata/forge
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
G=$tmp/S16
mkdir -p "$G/home" "$G/w/bin"
export HOME=$G/home XDG_CONFIG_HOME=$G/home
W=$G/w
printf '#!/bin/sh\nexec python3 "%s/fakegh.py" "$@"\n' "$td" >"$W/bin/gh"
chmod +x "$W/bin/gh"

python3 -I "$td/s16.py" "$W" >"$G/out" 2>"$G/err"
cat "$G/out"
fails=$((fails + $(grep -c '^FAIL: ' "$G/out")))
grep -q '^DONE$' "$G/out" || { echo "FAIL: S16-G: the cases did not run to their end: $(tail -n 3 "$G/err" | tr '\n' ' ')"; fails=$((fails + 1)); }
[ "$fails" -eq 0 ] || { echo "forge-s16: $fails check(s) failed"; exit 1; }
echo "forge-s16: all checks passed"
