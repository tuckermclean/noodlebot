#!/bin/sh
# T12-AC-1 to T12-AC-3: Codex quota readings admit unless a reported window holds (testdata/T12/capacity-cases.py).
for v in $(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p'); do
	case $v in SCHED_* | NOODLEBOT_* | USAGE_* | CODEX_* | OPENAI_* | FAKE_* | S45_*) unset "$v" ;; esac
done
unset GH_TOKEN GITHUB_TOKEN
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
python3 -I -B "$src/testdata/T12/capacity-cases.py" "$src" "$tmp/T12"
