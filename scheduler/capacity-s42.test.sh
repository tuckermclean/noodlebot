#!/bin/sh
# S42-AC-4 (slice 3): Codex admits the role-dispatching session kinds only when the guard hooks are available and the routed
# role requests are on. The contract this file pins (the implementer builds it):
#
#   scheduler/harnesses/codex.py roles_capable() is true only when BOTH hold:
#     hooks:  the adapter <plugin>/hooks/codex.py exists AND the installed `codex` reports the hooks feature enabled, i.e.
#             `codex features list` prints a line whose first word is hooks, whose stage is not `removed`, and whose last
#             word is true; a probe that fails or is absent, or no adapter, is false.
#     routed: $HOME/.config/noodlebot/models.json parses as JSON with "version": 2, AND
#             $HOME/.config/noodlebot/catalog.json parses as JSON to an object.
#   Under any other combination it stays false, so capacity.py's existing lacks_roles path passes Codex over for node,
#   followup, update and feedback, and keeps it for triage; S36's codex-roles still decides the role_session capabilities.
#
# Each check is a PASS or FAIL line of its own and the file runs to its end whatever is missing. The fake `codex` on PATH
# answers only `features list` (the probe); every capacity.py/harness.py run uses a scratch HOME and a scratch data root.
#   sh scheduler/capacity-s42.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S42-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
cleanup() {
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
unset NOODLEBOT_DATA NOODLEBOT_VERSION SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS SCHED_MAX SCHED_START_GAP \
	USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN USAGE_PROBE USAGE_PROBE_AGE USAGE_PROBE_EVERY \
	METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD MAX_SESSIONS COOLDOWN HARNESS FAKE_HARNESS_ROLES

w=$tmp/S42
mkdir -p "$w" || exit 1
home=$w/home
prof=$home/.config/noodlebot/profiles
mkdir -p "$prof" || exit 1
printf 'stand-in\n' >"$w/key"
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\n' "$w" >"$prof/fake"
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nHARNESS=codex\n' "$w" >"$prof/poolcodex"
T=$(date +%s)

# Both binaries below delegate app-server to the synthetic subscription fixture.
mkdir -p "$w/codex-home" || exit 1
printf 'chatgpt\n' >"$w/codex-home/fake-login"
export CODEX_HOME="$w/codex-home" S45_FAKE_CODEX="$src/testdata/harness/codex/codex"
# Two fake `codex` commands on PATH: one whose hooks feature is enabled, one whose `features list` reports it false.
mkbin() { mkdir -p "$1" || exit 1; }
mkbin "$w/bin-hooks"
cat >"$w/bin-hooks/codex" <<'EOT'
#!/bin/sh
case "${1:-} ${2:-}" in
"features list") printf 'hooks stable true\n'; exit 0 ;;
"app-server "*) exec "$S45_FAKE_CODEX" "$@" ;;
esac
exit 2
EOT
mkbin "$w/bin-nohooks"
cat >"$w/bin-nohooks/codex" <<'EOT'
#!/bin/sh
case "${1:-} ${2:-}" in
"features list") printf 'hooks stable false\n'; exit 0 ;;
"app-server "*) exec "$S45_FAKE_CODEX" "$@" ;;
esac
exit 2
EOT
chmod +x "$w/bin-hooks/codex" "$w/bin-nohooks/codex"

policy_v2() { printf '{"version": 2}\n' >"$home/.config/noodlebot/models.json"; }
policy_v1() { printf '{"version": 1}\n' >"$home/.config/noodlebot/models.json"; }
catalog_ok() { printf '{"version": 1, "models": []}\n' >"$home/.config/noodlebot/catalog.json"; }
catalog_junk() { printf 'not json {\n' >"$home/.config/noodlebot/catalog.json"; }
no_policy() { rm -f "$home/.config/noodlebot/models.json"; }
no_catalog() { rm -f "$home/.config/noodlebot/catalog.json"; }

# roles <bin dir>: harness.py roles under SCHED_HARNESS=codex and that fake codex; sets rc.
roles() {
	HOME=$home SCHED_HARNESS=codex PATH="$1:$PATH" python3 -I "$src/harness.py" roles >"$tmp/out" 2>"$tmp/err"
	rc=$?
}
# cap <bin dir> <data root> COMMAND...: capacity.py in the test's environment; sets out, err, rc.
cap() {
	_b=$1 _d=$2
	shift 2
	out=$(HOME=$home NOODLEBOT_DATA=$_d TZ=UTC SCHED_START_GAP=60 PATH="$_b:$PATH" \
		python3 -I "$src/capacity.py" --now "$T" "$@" 2>"$tmp/err")
	rc=$?
	err=$(cat "$tmp/err" 2>/dev/null)
}
n=0
fresh() { n=$((n + 1)); d=$w/d$n; mkdir -p "$d/state" || exit 1; }
claimdir() { mkdir -p "$1/state/repo/node/K1" && printf '%s' "$1/state/repo/node/K1"; }
# pick <bin dir> <data root> <profiles> <kind>: select <profiles> for the kind, claiming under a unit folder.
pick() { cap "$1" "$2" select --profiles "$3" --claim "$(claimdir "$2")" --kind "$4"; }
isnone() { case $out in none | none:*) return 0 ;; esac; return 1; }
has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }
want() { if [ "$out" = "$2" ] && [ "$rc" -eq 0 ]; then pass "$1"; else fail "$1 (want [$2], got rc $rc, out [$out], err [$err])"; fi }

echo "== S42-AC-4: version 2 policy + catalog + hooks: Codex is role-capable and selects first for node builds and triage"
policy_v2; catalog_ok
roles "$w/bin-hooks"
if [ "$rc" -eq 0 ]; then pass "S42-AC-4: v2 policy, valid catalog and hooks: harness.py roles under codex exits 0"; else
	fail "S42-AC-4: v2 policy, valid catalog and hooks: harness.py roles under codex exits 0 (rc $rc, err [$(cat "$tmp/err" 2>/dev/null)])"
fi
fresh
pick "$w/bin-hooks" "$d" codex,fake node
want "S42-AC-4: v2 policy, valid catalog and hooks: select --profiles codex,fake --kind node picks codex (the Codex pool first)" codex
fresh
pick "$w/bin-hooks" "$d" codex,fake triage
want "S42-AC-4: v2 policy, valid catalog and hooks: select --profiles codex,fake --kind triage picks codex too" codex

echo "== S42-AC-4: version 1 cannot admit the role-dispatching kinds on Codex"
policy_v1; catalog_ok
roles "$w/bin-hooks"
if [ "$rc" -eq 1 ]; then pass "S42-AC-4: version 1 policy: harness.py roles under codex exits 1"; else
	fail "S42-AC-4: version 1 policy: harness.py roles under codex exits 1 (rc $rc)"
fi
fresh
pick "$w/bin-hooks" "$d" codex,fake node
want "S42-AC-4: version 1 policy: select --profiles codex,fake --kind node skips codex and picks the next profile" fake
if has "$err" "harness codex lacks roles"; then pass "S42-AC-4: version 1 policy: the skip says harness codex lacks roles"; else
	fail "S42-AC-4: version 1 policy: the skip says harness codex lacks roles (err [$err])"
fi

echo "== S42-AC-4: an absent catalog cannot admit the role-dispatching kinds on Codex"
policy_v2; no_catalog
roles "$w/bin-hooks"
if [ "$rc" -eq 1 ]; then pass "S42-AC-4: v2 policy and no catalog: harness.py roles under codex exits 1"; else
	fail "S42-AC-4: v2 policy and no catalog: harness.py roles under codex exits 1 (rc $rc)"
fi
fresh
pick "$w/bin-hooks" "$d" codex,fake node
want "S42-AC-4: v2 policy and no catalog: select --profiles codex,fake --kind node skips codex" fake

echo "== S42-AC-4: a catalog that is not JSON cannot admit the role-dispatching kinds on Codex"
policy_v2; catalog_junk
roles "$w/bin-hooks"
if [ "$rc" -eq 1 ]; then pass "S42-AC-4: v2 policy and an unparseable catalog: harness.py roles under codex exits 1"; else
	fail "S42-AC-4: v2 policy and an unparseable catalog: harness.py roles under codex exits 1 (rc $rc)"
fi
fresh
pick "$w/bin-hooks" "$d" codex,fake node
want "S42-AC-4: v2 policy and an unparseable catalog: select --profiles codex,fake --kind node skips codex" fake

echo "== S42-AC-4: missing hooks cannot admit the role-dispatching kinds on Codex, but triage still runs there"
policy_v2; catalog_ok
roles "$w/bin-nohooks"
if [ "$rc" -eq 1 ]; then pass "S42-AC-4: hooks reported false: harness.py roles under codex exits 1"; else
	fail "S42-AC-4: hooks reported false: harness.py roles under codex exits 1 (rc $rc)"
fi
fresh
pick "$w/bin-nohooks" "$d" codex,fake node
want "S42-AC-4: hooks reported false: select --profiles codex,fake --kind node skips codex" fake
if has "$err" "harness codex lacks roles"; then pass "S42-AC-4: hooks reported false: the skip says harness codex lacks roles"; else
	fail "S42-AC-4: hooks reported false: the skip says harness codex lacks roles (err [$err])"
fi
fresh
pick "$w/bin-nohooks" "$d" codex,fake triage
want "S42-AC-4: hooks reported false: select --profiles codex,fake --kind triage still picks codex (triages keep working)" codex

echo "== S42-AC-4: absent routed roles (a copy of codex-roles) decide the role_session capabilities"
# A scratch copy of scheduler/ (harness.py, the backends, the router and its siblings) whose plugin carries the adapter and
# whose harnesses/codex-roles is ours to write.
cpy=$w/nb/scheduler
mkdir -p "$cpy/harnesses" "$w/nb/plugin/hooks" || exit 1
for f in "$src"/*; do case $f in *.test.sh) ;; *) [ -f "$f" ] && cp "$f" "$cpy/" ;; esac; done
cp "$src"/harnesses/*.py "$cpy/harnesses/"
cp "$src/../plugin/hooks/codex.py" "$w/nb/plugin/hooks/codex.py"
# A valid version 2 policy and a one-model catalog for the router, and the pool's profile file (HARNESS=codex).
python3 -I -c 'import json, sys
r = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
d = {k: r for k in ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer", "difficult")}
json.dump(dict(version=2, **d), open(sys.argv[1], "w"))' "$w/policy.json"
printf '{"version": 1, "token_mix": {"input": 3, "output": 1}, "models": [{"name": "cx", "pool": "poolcodex", "model": "id-cx", "efforts": ["medium", "high"], "tier": 2, "cost": "subscription"}]}\n' >"$w/catalog.json"
printf 'HARNESS=codex\n' >"$prof/poolcodex"
policy_v2; catalog_ok
caps() { HOME=$home SCHED_HARNESS=codex PATH="$w/bin-hooks:$PATH" python3 -I "$cpy/harness.py" capabilities >"$tmp/out" 2>"$tmp/err"; rc=$?; capout=$(cat "$tmp/out" 2>/dev/null); }
rpick() { HOME=$home NOODLEBOT_DATA="$1" PATH="$w/bin-hooks:$PATH" python3 -I "$cpy/router.py" pick --policy "$w/policy.json" --catalog "$w/catalog.json" --role tester --rung 0 --needs role_sessions --needs role_session:tester >"$tmp/out" 2>"$tmp/err"; rc=$?; rout=$(cat "$tmp/out" 2>/dev/null); rerr=$(cat "$tmp/err" 2>/dev/null); }
: >"$cpy/harnesses/codex-roles"
caps
if [ "$rc" -eq 0 ] && ! printf '%s\n' "$capout" | grep -qx 'role_sessions' && ! printf '%s\n' "$capout" | grep -qx 'role_session:tester'; then
	pass "S42-AC-4: empty codex-roles: capabilities has no role_sessions and no role_session:tester"
else fail "S42-AC-4: empty codex-roles: capabilities has no role_sessions and no role_session:tester (rc $rc, [$capout])"; fi
fresh
rpick "$d"
case $rout in none | none:*) rnone=0 ;; *) rnone=1 ;; esac
# router.py pick prints "none" and records each candidate's outcome in state/routes.jsonl: the codex model lacks the needs.
if [ "$rc" -eq 1 ] && [ "$rnone" -eq 0 ] && grep -qF 'harness codex lacks role_sessions, role_session:tester' "$d/state/routes.jsonl" 2>/dev/null; then
	pass "S42-AC-4: empty codex-roles: router.py pick --needs role_sessions --needs role_session:tester prints none, its record naming the missing capabilities"
else fail "S42-AC-4: empty codex-roles: router.py pick prints none, its record naming the missing capabilities (rc $rc, out [$rout], err [$rerr])"; fi
printf 'tester\nimplementer\nreviewer\n' >"$cpy/harnesses/codex-roles"
caps
if [ "$rc" -eq 0 ] && printf '%s\n' "$capout" | grep -qx 'role_sessions' && printf '%s\n' "$capout" | grep -qx 'role_session:tester' \
	&& printf '%s\n' "$capout" | grep -qx 'role_session:implementer' && printf '%s\n' "$capout" | grep -qx 'role_session:reviewer'; then
	pass "S42-AC-4: codex-roles naming tester, implementer and reviewer: capabilities has role_sessions and all three"
else fail "S42-AC-4: codex-roles naming all three: capabilities has role_sessions and all three (rc $rc, [$capout])"; fi
fresh
rpick "$d"
if [ "$rc" -eq 0 ] && has "$rout" '"pool": "poolcodex"'; then
	pass "S42-AC-4: codex-roles naming all three: router.py pick qualifies and picks the Codex pool"
else fail "S42-AC-4: codex-roles naming all three: router.py pick picks the Codex pool (rc $rc, out [$rout], err [$rerr])"; fi

[ "$fails" -eq 0 ] || exit 1
