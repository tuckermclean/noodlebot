#!/bin/sh
# D26-AC-3, D26-AC-4: check-ci-workflow.py reads a sharded `make test` step: PROBLEMS 0 when the job's
# strategy.matrix gives shards 1..n once each with the step's /n, one problem line otherwise; and the
# repository's test.yml has the three-shard matrix, fail-fast false, TEST_SHARD and TEST_JOBS 4 in both
# make test steps and passes the checker.
#   sh scheduler/check-ci-workflow-d26.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=$(cd "$src/.." && pwd -P)
chk=$src/check-ci-workflow.py
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

if ! python3 -c 'import yaml' 2>/dev/null; then
	fail "D26-AC-3: python3 with PyYAML is available"
	exit 1
fi
pass "D26-AC-3: python3 with PyYAML is available"

# mk <file> <strategy-lines> <pr-shard> <push-shard>: the valid workflow with the slots filled in.
mk() {
	cat >"$1" <<EOF2
name: ci
"on":
  pull_request:
  push:
    branches: [main]
env:
  SITE_TESTS: required
jobs:
  unit:
    runs-on: ubuntu-24.04
$2
    env:
      TEST_FILE_BUDGET: 105
      TEST_BUDGET: 630
    steps:
      - uses: actions/checkout@v1
      - name: make test (pull_request)
        if: github.event_name == 'pull_request'
        run: make test
        env:
          TEST_BUDGET_ENFORCE: 1
          TEST_TOTAL_ADVISORY: 1
$3
      - name: make test (push)
        if: github.event_name == 'push'
        run: make test
        env:
          TEST_JOBS: 4
$4
EOF2
}
GOOD='    strategy:
      fail-fast: false
      matrix:
        shard: [1, 2, 3]'
S='          TEST_SHARD: ${{ matrix.shard }}/3'

run() {
	python3 -I "$chk" "$1" >"$tmp/out" 2>&1
	rc=$?
}

mk "$tmp/good.yml" "$GOOD" "$S" "$S"
run "$tmp/good.yml"
if [ "$rc" -eq 0 ] && grep -qx 'PROBLEMS 0' "$tmp/out"; then
	pass "D26-AC-3: [1, 2, 3] matrix with /3: PROBLEMS 0"
else
	fail "D26-AC-3: [1, 2, 3] matrix with /3: exit $rc: $(head -c 300 "$tmp/out" | tr '\n' '|')"
fi

# bad <name> <strategy> <step-line> <pattern>: one problem line, matching the pattern, PROBLEMS 1.
bad() {
	mk "$tmp/bad.yml" "$2" "$3" ""
	run "$tmp/bad.yml"
	if [ "$rc" -eq 1 ] && grep -qx 'PROBLEMS 1' "$tmp/out" && [ "$(grep -c "$4" "$tmp/out")" -eq 1 ] \
		&& [ "$(grep -vc '^PROBLEMS' "$tmp/out")" -eq 1 ]; then
		pass "D26-AC-3: $1: one problem line ($4)"
	else
		fail "D26-AC-3: $1: want exit 1, one line matching '$4', got exit $rc: $(head -c 300 "$tmp/out" | tr '\n' '|')"
	fi
}
bad "matrix [1, 2] with /3" '    strategy:
      matrix:
        shard: [1, 2]' "$S" '^unit / make test (pull_request): TEST_SHARD .*/3 does not cover shards 1\.\.3$'
bad "matrix [1, 2, 2, 3] with /3" '    strategy:
      matrix:
        shard: [1, 2, 2, 3]' "$S" '^unit / make test (pull_request): TEST_SHARD .*/3 does not cover shards 1\.\.3$'
bad "no matrix with /3" '' "$S" '^unit / make test (pull_request): TEST_SHARD .*/3 does not cover shards 1\.\.3$'
bad "matrix.other with x" "$GOOD" '          TEST_SHARD: ${{ matrix.other }}x' '^unit / make test (pull_request): TEST_SHARD .*matrix\.other.*x cannot be read$'

# Change 3: the matrix's exclude, an empty matrix, a literal value
bad "matrix [1, 2, 3] with exclude shard 2" '    strategy:
      matrix:
        shard: [1, 2, 3]
        exclude:
          - shard: 2' "$S" '^unit / make test (pull_request): TEST_SHARD .*does not cover shards 1\.\.3$'
bad "matrix [] with /0" '    strategy:
      matrix:
        shard: []' '          TEST_SHARD: ${{ matrix.shard }}/0' '^unit / make test (pull_request): TEST_SHARD '
bad "literal TEST_SHARD 1/3" "$GOOD" '          TEST_SHARD: 1/3' '^unit / make test (pull_request): TEST_SHARD .*cannot be read$'
mk "$tmp/ex.yml" '    strategy:
      matrix:
        shard: [1, 2, 3]
        os: [a]
        exclude:
          - os: x' "$S" "$S"
run "$tmp/ex.yml"
if [ "$rc" -eq 0 ] && grep -qx 'PROBLEMS 0' "$tmp/out"; then
	pass "D26-AC-3: exclude naming another key (os) removes no shard: PROBLEMS 0"
else
	fail "D26-AC-3: exclude naming another key (os) removes no shard: exit $rc: $(head -c 300 "$tmp/out" | tr '\n' '|')"
fi

# AC-4: the repository's test.yml
wf=$root/.github/workflows/test.yml
cat >"$tmp/wf.py" <<'EOT'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
def out(ok, name):
    print(("PASS: " if ok else "FAIL: ") + "D26-AC-4: " + name)
job = doc["jobs"]["test"]
st = job.get("strategy") or {}
out((st.get("matrix") or {}).get("shard") == [1, 2, 3], "test job's matrix is shard: [1, 2, 3]")
out(st.get("fail-fast") is False, "strategy.fail-fast is false")
mt = [s for s in job["steps"] if "make test" in str(s.get("run", ""))]
out(len(mt) == 2, "two make test steps")
for s in mt:
    env = s.get("env") or {}
    out(env.get("TEST_SHARD") == "${{ matrix.shard }}/3", "%s: TEST_SHARD is ${{ matrix.shard }}/3" % s.get("name"))
    out(str(env.get("TEST_JOBS")) == "4", "%s: TEST_JOBS is 4" % s.get("name"))
EOT
python3 -I "$tmp/wf.py" "$wf" >"$tmp/wf.out" 2>&1
cat "$tmp/wf.out"
fails=$((fails + $(grep -c '^FAIL' "$tmp/wf.out")))
grep -q '^PASS' "$tmp/wf.out" || fail "D26-AC-4: test.yml could not be read: $(head -c 200 "$tmp/wf.out" | tr '\n' '|')"
run "$wf"
if [ "$rc" -eq 0 ] && grep -qx 'PROBLEMS 0' "$tmp/out"; then
	pass "D26-AC-4: check-ci-workflow.py on test.yml: PROBLEMS 0"
else
	fail "D26-AC-4: check-ci-workflow.py on test.yml: exit $rc: $(head -c 300 "$tmp/out" | tr '\n' '|')"
fi

[ "$fails" -eq 0 ] || exit 1
