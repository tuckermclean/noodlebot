#!/bin/sh
# S28 slice 1 (S28-AC-1): scheduler/capacity.py `select --kind KIND` names the kind of session a selection is for. A profile
# whose harness lacks `roles` (the built-in codex, or a profile file with HARNESS=codex) is not eligible for the kinds that
# dispatch roles (node, followup, update, feedback), the reason being "harness codex lacks roles", and the selection goes on
# down the order; triage, adopt, pickup and probe run under Codex as usual; a profile whose harness has roles is eligible for
# every kind; without --kind the selection is T06's. Every check prints PASS or FAIL on a line of its own, and the file runs
# to its end whatever is missing.
#   sh scheduler/capacity-s28.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S28-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
cleanup() {
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
# The synthetic subscription is available to capacity, independently of the recorded session rejections.
mkdir -p "$tmp/s45-bin" "$tmp/s45-login" || exit 1
ln -s "$src/testdata/harness/codex/codex" "$tmp/s45-bin/codex" || exit 1
printf 'chatgpt\n' >"$tmp/s45-login/fake-login"
export PATH="$tmp/s45-bin:$PATH" CODEX_HOME="$tmp/s45-login"
unset NOODLEBOT_DATA NOODLEBOT_VERSION SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS SCHED_MAX SCHED_START_GAP \
	USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN USAGE_PROBE USAGE_PROBE_AGE USAGE_PROBE_EVERY \
	METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD MAX_SESSIONS COOLDOWN HARNESS

home=$tmp/home
mkdir -p "$home/.config/noodlebot/profiles"
printf 'stand-in\n' >"$home/.config/noodlebot/oauth-token"   # the credential of the built-in anthropic profile
T=$(date +%s)

# prof <name> <lines...>: a profile file of KEY=value lines.
prof() { n=$1; shift; printf '%s\n' "$@" >"$home/.config/noodlebot/profiles/$n"; }
prof cdx HARNESS=codex
prof fk HARNESS=fake AUTH=none

# cap <data root> COMMAND...: capacity.py in the test's environment; sets out (stdout), err (stderr), rc.
cap() {
	_cd=$1
	shift
	out=$(NOODLEBOT_DATA=$_cd HOME=$home TZ=UTC SCHED_START_GAP=60 python3 -I "$src/capacity.py" --now "$T" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
# pick <data root> <profiles> <kind|-> : select <profiles> for the kind ("-": no --kind), claiming under a unit folder.
pick() {
	_k=$(unit "$1" repo node K1)
	if [ "$3" = - ]; then cap "$1" select --profiles "$2" --claim "$_k"
	else cap "$1" select --profiles "$2" --claim "$_k" --kind "$3"; fi
}
unit() { mkdir -p "$1/state/$2/$3/$4" && printf '%s' "$1/state/$2/$3/$4"; }
# expect <name> <want>: the last select printed <want> on stdout, with rc 0.
expect() {
	if [ "$out" = "$2" ] && [ "$rc" -eq 0 ]; then pass "$1"; else fail "$1 (want [$2], got rc $rc, out [$out], err [$err])"; fi
}
isnone() { case $out in none | none:*) return 0 ;; esac; return 1; }
has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }
n=0
# root: a fresh data root (no claim of an earlier case counts); sets d.
root() { n=$((n + 1)); d=$tmp/r$n; }
# claimsof <record> <profile>: the keys of the claims the profile holds, space separated ("absent" when unreadable).
claimsof() {
	python3 -I -c '
import json, sys
try:
    print(" ".join(json.load(open(sys.argv[1]))["profiles"][sys.argv[2]].get("claims", {})))
except Exception:
    print("absent")
' "$1" "$2"
}

echo "== S28-AC-1: a profile whose harness lacks roles is skipped for the role-dispatching kinds"
root
pick "$d" codex,anthropic node
expect "S28-AC-1: select --profiles codex,anthropic --kind node prints anthropic" anthropic
if has "$err" codex && has "$err" "harness codex lacks roles"; then
	pass "S28-AC-1: the skip of codex for --kind node is said on stderr with the reason that harness codex lacks roles"
else fail "S28-AC-1: stderr names no codex with 'harness codex lacks roles' for --kind node (err [$err])"; fi
for k in followup update feedback; do
	root
	pick "$d" codex,anthropic $k
	expect "S28-AC-1: select --profiles codex,anthropic --kind $k prints anthropic" anthropic
done
root
pick "$d" cdx,anthropic node
expect "S28-AC-1: a profile file with HARNESS=codex (cdx) is skipped for --kind node (anthropic is chosen)" anthropic
if has "$err" cdx && has "$err" "lacks roles"; then
	pass "S28-AC-1: the skip of cdx for --kind node is said on stderr with the reason that its harness lacks roles"
else fail "S28-AC-1: stderr names no cdx with 'lacks roles' for --kind node (err [$err])"; fi

echo "== S28-AC-1: nothing selectable, and the kinds that run under Codex as usual"
root
pick "$d" codex node
if isnone && has "$out" "harness codex lacks roles" && [ "$rc" -eq 0 ]; then
	pass "S28-AC-1: select --profiles codex --kind node alone prints none with the reason that harness codex lacks roles"
else fail "S28-AC-1: select --profiles codex --kind node alone did not print 'none: ' with 'harness codex lacks roles' (rc $rc, out [$out])"; fi
c=$(claimsof "$d/state/capacities.json" codex)
case $c in "" | absent) pass "S28-AC-1: the refused codex holds no claim" ;; *) fail "S28-AC-1: the refused codex holds a claim ($c)" ;; esac
root
pick "$d" cdx node
if isnone && has "$out" "lacks roles"; then
	pass "S28-AC-1: select --profiles cdx --kind node alone prints none with the reason that its harness lacks roles"
else fail "S28-AC-1: select --profiles cdx --kind node alone did not print 'none: ' with 'lacks roles' (rc $rc, out [$out])"; fi
for k in triage adopt pickup probe; do
	root
	pick "$d" codex,anthropic $k
	expect "S28-AC-1: select --profiles codex,anthropic --kind $k prints codex" codex
	root
	pick "$d" cdx,anthropic $k
	expect "S28-AC-1: select --profiles cdx,anthropic --kind $k prints cdx" cdx
done

echo "== S28-AC-1: a profile whose harness has roles is selected for every kind; without --kind the selection is unchanged"
for k in node followup update feedback triage adopt pickup probe; do
	root
	pick "$d" fk,codex $k
	expect "S28-AC-1: a profile with roles (HARNESS=fake) is selected for --kind $k" fk
	root
	pick "$d" anthropic,codex $k
	expect "S28-AC-1: the anthropic profile is selected for --kind $k" anthropic
done
root
pick "$d" codex,anthropic -
expect "S28-AC-1: without --kind, select --profiles codex,anthropic prints codex (T06's selection)" codex
root
pick "$d" fk,anthropic -
expect "S28-AC-1: without --kind, select --profiles fk,anthropic prints fk" fk

[ "$fails" -eq 0 ] || exit 1
