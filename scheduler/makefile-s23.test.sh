#!/bin/sh
# S23 model policy (slice 3c, review finding F1): the Makefile's `test` target removes the variables a model-policy session
# exports (NOODLEBOT_MODELS and NOODLEBOT_MODEL_ROLE, run-session.sh's; SCHED_MODEL_ROLE, the loop's) from the environment of
# the test files it starts, as it already removes NOODLEBOT_FORGE and the make variables. A session that runs the quick gate
# would otherwise hand them to the harness tests, which read the policy copy they name (harness-s18 fails with them set).
# Behavioural: `make -s -C <root> test TESTS=<a probe test file>` with the three variables set in the caller's environment; the
# probe records, for each of them, whether it is set in its own environment. The control: a variable the target does not
# remove (SCHED_S23_CONTROL) reaches the probe, so a probe that sees nothing is not a probe that sees nothing at all.
#   sh scheduler/makefile-s23.test.sh
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
root=$(cd "$src/.." && pwd -P)
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE SCHED_MODEL_ROLE
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/probe.test.sh" <<'EOT'
#!/bin/sh
for v in NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE SCHED_MODEL_ROLE SCHED_S23_CONTROL; do
	if env | grep -q "^$v="; then echo "PROBE $v=set"; else echo "PROBE $v=unset"; fi
done
EOT
env -u MAKEFLAGS -u MAKEOVERRIDES -u MFLAGS -u MAKELEVEL \
	NOODLEBOT_MODELS=/x/models.json NOODLEBOT_MODEL_ROLE=orchestrator SCHED_MODEL_ROLE=orchestrator SCHED_S23_CONTROL=1 \
	make -s -C "$root" test TESTS="$tmp/probe.test.sh" >"$tmp/out" 2>&1
echo "== S23 (F1): the Makefile's test target removes the policy variables from the tests' environment"
if grep -q '^PROBE SCHED_S23_CONTROL=set' "$tmp/out"; then pass "F1: control: a variable the target does not remove reaches the test file"
else fail "F1: control: a variable the target does not remove reaches the test file ($(tr '\n' '|' <"$tmp/out" | cut -c1-200))"; fi
for v in NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE SCHED_MODEL_ROLE; do
	if grep -q "^PROBE $v=unset" "$tmp/out"; then pass "F1: $v is not in the environment of a test file the target starts"
	else fail "F1: $v is not in the environment of a test file the target starts ($(grep "PROBE $v" "$tmp/out" | head -n 1))"; fi
done
[ "$fails" -eq 0 ] || { echo "FAIL: $fails check(s) failed"; exit 1; }
