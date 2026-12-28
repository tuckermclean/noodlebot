#!/bin/sh
# One RED target with focused quota/capacity cases followed by a scheduler fixture.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|USAGE_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\|S45_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset GH_TOKEN GITHUB_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"

python3 -I -B "$src/testdata/S45/capacity-cases.py" "$src" "$tmp/S45-capacity" ||
	fail "S45-AC-1 through S45-AC-3: quota, capacity and router cases"
. "$src/testdata/S45/loop-cases.sh"
. "$src/testdata/S45/review-loop-cases.sh"
echo "== S45 checks complete"
[ "$fails" -eq 0 ] || exit 1
