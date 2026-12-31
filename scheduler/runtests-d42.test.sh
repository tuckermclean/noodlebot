#!/bin/sh
# D42-AC-1, D42-AC-2: with TEST_TOTAL_ADVISORY=1, runtests.sh only warns (a `::warning::` line) when the total is
# over TEST_BUDGET; every other failure still fails the run, and the test files do not see the variable.
# D42-AC-3: check-ci-workflow.py wants TEST_TOTAL_ADVISORY=1 on the pull_request step, and test.yml sets it.
#   sh scheduler/runtests-d42.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=$(cd "$src/.." && pwd -P)
rt=$src/runtests.sh
chk=$src/check-ci-workflow.py
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P) || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
brief() { head -c 400 "$tmp/out" | tr '\n' '|'; }
# CI sets TEST_* for the outer run; none of them may reach the runs below.
for v in $(env | sed -n 's/^\(TEST_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

mkdir "$tmp/t"
printf 'exit 0\n' >"$tmp/t/a.test.sh"
printf 'exit 0\n' >"$tmp/t/b.test.sh"

# go <advisory-value-or-@unset> <total-budget> <file-budget> <file>...: enforced run; output in $tmp/out, status in $rc.
go() {
	adv=$1 total=$2 file=$3
	shift 3
	(
		[ "$adv" = @unset ] || export TEST_TOTAL_ADVISORY="$adv"
		TEST_BUDGET_ENFORCE=1 TEST_BUDGET=$total TEST_FILE_BUDGET=$file TEST_JOBS=2 exec sh "$rt" "$@"
	) >"$tmp/out" 2>&1 </dev/null
	rc=$?
}
warnings() { grep -c '^::warning::' "$tmp/out"; }
slowtotal() { grep -Eqx "SLOW: total took [0-9.]+s, budget $1s" "$tmp/out"; }

# AC-1
go 1 0 20 "$tmp/t/a.test.sh" "$tmp/t/b.test.sh"
if [ "$rc" -eq 0 ]; then
	pass "D42-AC-1: advisory, total over budget, files pass: exit 0"
else
	fail "D42-AC-1: advisory, total over budget, files pass: exit $rc, want 0: $(brief)"
fi
if grep -Eqx "TIME [0-9.]+ $tmp/t/a.test.sh" "$tmp/out" && grep -Eqx "TIME [0-9.]+ $tmp/t/b.test.sh" "$tmp/out" && slowtotal 0; then
	pass "D42-AC-1: advisory over-total run prints each TIME line and the SLOW: total line"
else
	fail "D42-AC-1: advisory over-total run lacks a TIME or SLOW: total line: $(brief)"
fi
t=$(sed -n 's/^TOTAL //p' "$tmp/out")
slow_at=$(grep -n '^SLOW: total ' "$tmp/out" | cut -d: -f1)
warn_at=$(grep -n '^::warning::' "$tmp/out" | cut -d: -f1)
if [ "$(warnings)" -eq 1 ] && grep '^::warning::' "$tmp/out" | grep -qF "total took ${t}s, budget 0s" \
	&& [ -n "$slow_at" ] && [ "$warn_at" -gt "$slow_at" ]; then
	pass "D42-AC-1: one ::warning:: line with the total and the budget, after the SLOW line"
else
	fail "D42-AC-1: want one ::warning:: line holding 'total took ${t}s, budget 0s' after the SLOW line, got $(warnings): $(brief)"
fi
if [ -n "$t" ] && [ "$(tail -n 1 "$tmp/out")" = "TOTAL $t" ]; then
	pass "D42-AC-1: TOTAL is the last line"
else
	fail "D42-AC-1: TOTAL is not the last line: $(brief)"
fi
go 1 100 20 "$tmp/t/a.test.sh"
if [ "$rc" -eq 0 ] && [ "$(warnings)" -eq 0 ]; then
	pass "D42-AC-1: advisory, total within budget: exit 0, no ::warning:: line"
else
	fail "D42-AC-1: advisory, total within budget: exit $rc, $(warnings) ::warning:: lines"
fi
for v in @unset 0 "" true; do
	go "$v" 0 20 "$tmp/t/a.test.sh"
	if [ "$rc" -ne 0 ] && slowtotal 0 && [ "$(warnings)" -eq 0 ]; then
		pass "D42-AC-1: TEST_TOTAL_ADVISORY '$v', total over budget: non-zero exit, no ::warning::"
	else
		fail "D42-AC-1: TEST_TOTAL_ADVISORY '$v', total over budget: exit $rc, $(warnings) ::warning:: lines"
	fi
done

# AC-2: each run is advisory with the total over budget, and has one other reason to fail.
printf 'exit 3\n' >"$tmp/t/exit.test.sh"
printf 'kill -s KILL $$\n' >"$tmp/t/signal.test.sh"
printf 'sleep 0.6\n' >"$tmp/t/long.test.sh"
for c in exit signal; do
	go 1 0 20 "$tmp/t/$c.test.sh"
	if [ "$rc" -ne 0 ] && slowtotal 0 && grep -qx "FAILED $tmp/t/$c.test.sh" "$tmp/out"; then
		pass "D42-AC-2: advisory run with a file ended by $c: non-zero exit and FAILED line"
	else
		fail "D42-AC-2: advisory run with a file ended by $c: exit $rc: $(brief)"
	fi
done
go 1 0 0.3 "$tmp/t/long.test.sh"
if [ "$rc" -ne 0 ] && slowtotal 0 && grep -q "^SLOW: $tmp/t/long.test.sh took " "$tmp/out" && ! grep -q '^FAILED' "$tmp/out"; then
	pass "D42-AC-2: advisory run with a file over TEST_FILE_BUDGET: non-zero exit"
else
	fail "D42-AC-2: advisory run with a file over TEST_FILE_BUDGET: exit $rc: $(brief)"
fi
mkdir "$tmp/co"
echo x >"$tmp/co/top.txt"
git -C "$tmp/co" init -q && git -C "$tmp/co" add top.txt || fail "D42-AC-2: scratch checkout could not be made"
printf 'rm -f "%s/co/top.txt"\n' "$tmp" >"$tmp/t/lose.test.sh"
here=$(pwd)
cd "$tmp/co" || exit 1
go 1 0 20 "$tmp/t/lose.test.sh"
cd "$here" || exit 1
if [ "$rc" -ne 0 ] && slowtotal 0 && grep -q '^LOST missing:.*top\.txt' "$tmp/out" && ! grep -q '^FAILED' "$tmp/out"; then
	pass "D42-AC-2: advisory run with a lost tracked file: non-zero exit and LOST line"
else
	fail "D42-AC-2: advisory run with a lost tracked file: exit $rc: $(brief)"
fi
printf 'echo "${TEST_TOTAL_ADVISORY-unset}" >"%s/seen"\n' "$tmp" >"$tmp/t/probe.test.sh"
go 1 0 20 "$tmp/t/probe.test.sh"
if [ "$(cat "$tmp/seen" 2>/dev/null)" = unset ]; then
	pass "D42-AC-2: a test file of an advisory run sees no TEST_TOTAL_ADVISORY"
else
	fail "D42-AC-2: a test file of an advisory run sees TEST_TOTAL_ADVISORY as [$(cat "$tmp/seen" 2>/dev/null)]"
fi

# AC-3
# mk <job-env-line> <pr-step-env-line> <push-step-env-line>
mk() {
	cat >"$tmp/wf.yml" <<EOF
name: ci
"on":
  pull_request:
  push:
    branches: [main]
jobs:
  unit:
    runs-on: ubuntu-24.04
    env:
      SITE_TESTS: required
      TEST_FILE_BUDGET: 105
      TEST_BUDGET: 630
$1
    steps:
      - name: make test (pull_request)
        if: github.event_name == 'pull_request'
        run: make test
        env:
          TEST_BUDGET_ENFORCE: 1
$2
      - name: make test (push)
        if: github.event_name == 'push'
        run: make test
        env:
          TEST_JOBS: 4
$3
EOF
}
check() {
	python3 -I -B "$chk" "$1" >"$tmp/out" 2>&1
	rc=$?
}
good() {
	check "$2"
	if [ "$rc" -eq 0 ] && grep -qx 'PROBLEMS 0' "$tmp/out"; then
		pass "D42-AC-3: $1: PROBLEMS 0"
	else
		fail "D42-AC-3: $1: exit $rc: $(brief)"
	fi
}
bad() {
	check "$tmp/wf.yml"
	if [ "$rc" -eq 1 ] && grep -qx 'PROBLEMS 1' "$tmp/out" \
		&& [ "$(grep -c '^unit / make test (pull_request): TEST_TOTAL_ADVISORY ' "$tmp/out")" -eq 1 ]; then
		pass "D42-AC-3: $1: one problem line naming the job, step and TEST_TOTAL_ADVISORY"
	else
		fail "D42-AC-3: $1: want one TEST_TOTAL_ADVISORY problem line, got exit $rc: $(brief)"
	fi
}
mk '' '          TEST_TOTAL_ADVISORY: 1' ''
good "pull_request step with 1, push step without" "$tmp/wf.yml"
mk '      TEST_TOTAL_ADVISORY: 1' '' ''
good "1 from the job's env" "$tmp/wf.yml"
mk '' '          TEST_TOTAL_ADVISORY: 1' '          TEST_TOTAL_ADVISORY: 0'
good "push step with 0 is not judged" "$tmp/wf.yml"
mk '' '' ''
bad "pull_request step without the setting"
mk '' '          TEST_TOTAL_ADVISORY: 0' ''
bad "pull_request step with 0"
mk '' '          TEST_TOTAL_ADVISORY: ${{ vars.ADVISORY }}' ''
bad "pull_request step with an expression"

wf=$root/.github/workflows/test.yml
good "the repository's test.yml" "$wf"
if python3 -I -B -c '
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["test"]["steps"]
env = {s.get("name"): s.get("env") or {} for s in steps}
ok = str(env["make test (pull_request)"].get("TEST_TOTAL_ADVISORY")) == "1"
sys.exit(0 if ok and "TEST_TOTAL_ADVISORY" not in env["make test (push)"] else 1)
' "$wf" >"$tmp/out" 2>&1; then
	pass "D42-AC-3: test.yml sets TEST_TOTAL_ADVISORY: 1 on the pull_request step only"
else
	fail "D42-AC-3: test.yml does not set TEST_TOTAL_ADVISORY: 1 on the pull_request step only: $(brief)"
fi

[ "$fails" -eq 0 ] || exit 1
