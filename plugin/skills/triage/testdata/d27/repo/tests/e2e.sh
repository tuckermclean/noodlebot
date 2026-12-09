#!/bin/sh
# The end-to-end test: bin/tally on a file and on standard input.   sh tests/e2e.sh
here=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }
printf 'b 2\na 1\nb 3\n' >"$tmp/in"
[ "$(sh "$here/../bin/tally" "$tmp/in")" = "$(printf 'a 1\nb 5')" ] && ok "tally of a file" || bad "tally of a file"
[ "$(sh "$here/../bin/tally" <"$tmp/in")" = "$(printf 'a 1\nb 5')" ] && ok "tally of standard input" || bad "tally of standard input"
printf 'a 1\nnonsense\n' >"$tmp/bad"
sh "$here/../bin/tally" "$tmp/bad" >/dev/null 2>"$tmp/err"; rc=$?
{ [ "$rc" -eq 1 ] && grep -q nonsense "$tmp/err"; } && ok "X01-AC-2: exit 1, line on stderr" || bad "X01-AC-2: exit 1, line on stderr"
[ "$fails" -eq 0 ]
