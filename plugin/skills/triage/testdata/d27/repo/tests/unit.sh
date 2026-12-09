#!/bin/sh
# Unit tests of lib/tally.sh.   sh tests/unit.sh
here=$(cd "$(dirname "$0")" && pwd -P)
. "$here/../lib/tally.sh"
fails=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }
got=$(printf 'b 2\na 1\nb 3\n' | tally_sum)
[ "$got" = "$(printf 'a 1\nb 5')" ] && ok "X01-AC-1: one total per name, sorted" || bad "X01-AC-1: one total per name, sorted"
printf 'a 1\nnonsense\n' | tally_sum >/dev/null 2>&1 && bad "X01-AC-2: an unreadable line fails" || ok "X01-AC-2: an unreadable line fails"
[ "$fails" -eq 0 ]
