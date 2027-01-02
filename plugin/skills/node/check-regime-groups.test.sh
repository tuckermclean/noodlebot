#!/bin/sh
# Tests the optional `groups` block of docs/graph.yaml in check-regime.py, and the triage skill's
# sentence about it (W15-AC-1, W15-AC-2).
#   sh plugin/skills/node/check-regime-groups.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=$(cd "$src/../../.." && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

# fixture [groups yaml]: nodes X01, X02 (deps X01) and X03; the argument is appended to the graph
fixture() {
	rm -rf "$tmp/r" && mkdir -p "$tmp/r/docs" "$tmp/r/nodes"
	printf 'template: {headings: [Purpose, Gate]}\nnodes:\n  - {id: X01, name: first, track: now, deps: []}\n  - {id: X02, name: second, track: later, deps: [X01]}\n  - {id: X03, name: third, track: later, deps: []}\n' >"$tmp/r/docs/graph.yaml"
	[ $# -eq 0 ] || printf '%s\n' "$1" >>"$tmp/r/docs/graph.yaml"
	for n in X01-first X02-second X03-third; do
		i=${n%-*}
		printf '# %s — %s\n\n## Purpose\nP.\n\n## Gate\n- **%s-AC-1** — one. *Verify:* t.\n' "$i" "${n#*-}" "$i" >"$tmp/r/nodes/$n.md"
	done
}
run() { out=$(python3 -I -B "$src/check-regime.py" --root "$1" 2>&1); rc=$?; }
# clean <name> <root>: no problem is reported
clean() {
	run "$2"
	if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -qx 'PROBLEMS 0'; then pass "$1"
	else fail "$1: want exit 0 and PROBLEMS 0, got exit $rc: $out"; fi
}
# fault <name> <groups yaml> [ID]: a problem line names groups (and the ID), exit 1; a crash
# ("check-regime: <exception>") is not a report
fault() {
	fixture "$2"; run "$tmp/r"
	line=$(printf '%s\n' "$out" | grep -v -e '^check-regime:' -e '^PROBLEMS ' | grep -F 'groups' | grep -F -- "${3:-groups}")
	if [ "$rc" -eq 1 ] && [ -n "$line" ] && ! printf '%s\n' "$out" | grep -q '^check-regime:'; then pass "W15-AC-1: $1"
	else fail "W15-AC-1: $1: want a 'groups' problem ${3:+naming $3 }and exit 1, got exit $rc: $(printf '%s' "$out" | tr '\n' '|')"; fi
}

# ---- no fault
fixture; clean "W15-AC-1: a graph without groups has no problems" "$tmp/r"
# X03 is listed nowhere; the same subsystem name stands in two systems
fixture 'groups:
  - system: One
    subsystems: [{name: Core, nodes: [X01]}]
  - system: Two
    subsystems: [{name: Core, nodes: [X02]}]'
clean "W15-AC-1: a valid block has no problems (a node listed nowhere; one subsystem name in two systems)" "$tmp/r"
clean "W15-AC-1: this repository's own graph has PROBLEMS 0" "$root"

# ---- the block or an entry of another shape
fault "groups is a mapping" 'groups: {system: One, subsystems: []}'
fault "groups is a string" 'groups: One'
fault "groups is null" 'groups:'
fault "a system entry that is not a mapping" 'groups: [One]'
fault "a system entry without subsystems" 'groups: [{system: One}]'
fault "a system entry without system" 'groups: [{subsystems: []}]'
fault "a system entry with another key" 'groups: [{system: One, subsystems: [], extra: 1}]'
fault "subsystems that is not a list" 'groups: [{system: One, subsystems: Core}]'
fault "a subsystem entry that is not a mapping" 'groups: [{system: One, subsystems: [Core]}]'
fault "a subsystem entry without nodes" 'groups: [{system: One, subsystems: [{name: Core}]}]'
fault "a subsystem entry without name" 'groups: [{system: One, subsystems: [{nodes: []}]}]'
fault "a subsystem entry with another key" 'groups: [{system: One, subsystems: [{name: Core, nodes: [], extra: 1}]}]'
fault "nodes that is not a list" 'groups: [{system: One, subsystems: [{name: Core, nodes: X01}]}]'
fault "a node ID that is a list" 'groups: [{system: One, subsystems: [{name: Core, nodes: [[X01]]}]}]'
fault "a node ID that is a mapping" 'groups: [{system: One, subsystems: [{name: Core, nodes: [{id: X01}]}]}]'

# ---- names
fault "an empty system name" 'groups: [{system: "", subsystems: []}]'
fault "a blank system name" 'groups: [{system: "  ", subsystems: []}]'
fault "a system name that is not a string" 'groups: [{system: [One], subsystems: []}]'
fault "a repeated system name" 'groups: [{system: One, subsystems: []}, {system: One, subsystems: []}]'
fault "an empty subsystem name" 'groups: [{system: One, subsystems: [{name: "", nodes: []}]}]'
fault "a subsystem name that is not a string" 'groups: [{system: One, subsystems: [{name: {a: b}, nodes: []}]}]'
fault "a subsystem name repeated within its system" 'groups: [{system: One, subsystems: [{name: Core, nodes: [X01]}, {name: Core, nodes: [X02]}]}]'

# ---- node IDs
fault "an ID that is no node of the graph" 'groups: [{system: One, subsystems: [{name: Core, nodes: [X09]}]}]' X09
fault "an ID listed twice in one subsystem" 'groups: [{system: One, subsystems: [{name: Core, nodes: [X01, X01]}]}]' X01
fault "an ID listed in two systems" 'groups:
  - {system: One, subsystems: [{name: Core, nodes: [X02]}]}
  - {system: Two, subsystems: [{name: Edge, nodes: [X02]}]}' X02

# ---- W15-AC-2: the triage skill's sentence (line wraps ignored)
want='When the graph has `groups`, list each new node in one subsystem.'
if tr '\n' ' ' <"$root/plugin/skills/triage/SKILL.md" | tr -s ' ' | grep -qF -- "$want"; then
	pass "W15-AC-2: the triage skill holds the sentence"
else
	fail "W15-AC-2: plugin/skills/triage/SKILL.md lacks: $want"
fi

[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
echo "all checks passed"
