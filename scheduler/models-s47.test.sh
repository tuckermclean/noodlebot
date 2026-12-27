#!/bin/sh
# S47-AC-1: direct isolated policy verification succeeds without writing bytecode.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
. "$src/testdata/lib/models-s47.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
wt=$tmp/wt
home=$tmp/home

if ! s47_checkout "$wt" "$home"; then
	fail "S47-AC-1: initialize offline checkout"
	exit 1
fi
if before=$(s47_bytecode "$wt") && [ -z "$before" ]; then
	pass "S47-AC-1: checkout starts without bytecode"
else
	fail "S47-AC-1: checkout starts without bytecode"
fi
if (cd "$wt" && env -i PATH="$PATH" HOME="$home" PYTHONDONTWRITEBYTECODE=1 \
	python3 -I scheduler/models.py check valid.json --catalog catalog.json) >"$tmp/out" 2>"$tmp/err" &&
	[ "$(cat "$tmp/out")" = OK ]; then
	pass "S47-AC-1: isolated catalog-backed policy check succeeds"
else
	fail "S47-AC-1: isolated catalog-backed policy check succeeds ($(cat "$tmp/out" "$tmp/err"))"
fi
if after=$(s47_bytecode "$wt") && [ -z "$after" ]; then
	pass "S47-AC-1: policy check leaves no bytecode, including ignored files"
else
	fail "S47-AC-1: policy check leaves no bytecode, including ignored files ($(printf '%s\n' "$after" | paste -sd ' ' -))"
fi
[ "$fails" -eq 0 ]
