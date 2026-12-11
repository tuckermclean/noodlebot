#!/bin/bash
# T09 x S32 (the resume of a paused session follows resume_idle's, spec Change 4: `claude -p ... --resume <sid>` under its own profile and role):
# the pause scenario of loop-t09-claim.test.sh (SCHED_MACHINE_MAX=2, plain nodes A01 and B01 run with B01 younger, the owner labels the issue of N01
# noodlebot-priority-no-throttle: B01 is paused and N01 starts; when N01's session ends B01 is resumed with --resume) under S32's version 2 policy
# and the catalog (as loop-s32.test.sh sets them up). Two loops run side by side, each on its own repository and its own node IDs:
#   va  SCHED_PROFILES=poolalpha,poolbeta and the version 2 policy with the catalog: the policy check of the resume is resume_idle's (mcheck: the
#       catalog is passed), so the file is valid and the paused B01 is resumed (claude --resume sid-B01, node/B01/paused gone).
#   vb  no SCHED_PROFILES: the start is the router's pick (B01's folder holds route.json, `profile` names its pool); the resumed session runs with
#       SCHED_PROFILE=<its pool> in its environment (resume_idle: a routed session resumes on its own pool) and `profile` still names the pool.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh, loop-t09.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
unset SCHED_MAX SCHED_MACHINE_MAX SCHED_PROFILE SCHED_PROFILES
. "$src/testdata/lib/loop-t09.sh"

# the fake claude of loop-t09.sh, which also records the SCHED_PROFILE of each run in $T9/prof.<key>.<n>
t9prof() { sed -i 's|^r=\$key\.\$n$|r=$key.$n; printf "%s" "${SCHED_PROFILE-UNSET}" >"$T9/prof.$r"|' "$T5/$1/bin/claude" && grep -q 'T9/prof' "$T5/$1/bin/claude"; }
cfg=$HOME/.config/noodlebot
mkdir -p "$cfg/profiles"
printf '%s\n' AUTH=oauth >"$cfg/profiles/poolalpha"
printf '%s\n' AUTH=oauth >"$cfg/profiles/poolbeta"
cat >"$cfg/catalog.json" <<'EOT'
{
  "version": 1,
  "token_mix": {"input": 3, "output": 1},
  "models": [
    {"name": "cat-alpha", "pool": "poolalpha", "model": "fake-id-alpha", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"},
    {"name": "cat-beta", "pool": "poolbeta", "model": "fake-id-beta", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"}
  ]
}
EOT
python3 -I -c 'import json
r = {"ladder": [{"tiers": [4, 4], "effort": "high"}]}
print(json.dumps(dict(version=2, **{k: r for k in ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer", "difficult")})))' >"$cfg/models.json"

# the pair of nodes of one loop: <tag> <A> <B> <N> <issue of N>
setup() {
	t5new "$1" "$2:0 $3:0 $4:$5"
	t5issue "$1" "$5" ""
	t9claude "$1"
	t9prof "$1"
	t5open "$1"
}
setup va A01 B01 N01 51
setup vb C01 D01 M01 52
t5loop va SCHED_MACHINE_MAX=2 SCHED_PROFILES=poolalpha,poolbeta
t5loop vb SCHED_MACHINE_MAX=2
asd=$(t9sd va A01); bsd=$(t9sd va B01); nsd=$(t9sd va N01)
csd=$(t9sd vb C01); dsd=$(t9sd vb D01); msd=$(t9sd vb M01)

t5ok va "T09-S32 setup (va): A01's session runs under the version 2 policy" wait_until 25 t9have up.A01
t5ok va "T09-S32 setup (va): B01's session runs after A01's" wait_until 25 t9have up.B01
t5ok vb "T09-S32 setup (vb): C01's session runs" wait_until 25 t9have up.C01
t5ok vb "T09-S32 setup (vb): D01's session runs after C01's" wait_until 25 t9have up.D01
t5ok va "T09-S32 setup (va): the loop holds no invalid-policy line" sh -c "! grep -qi 'not valid\|invalid' '$(t5log va)'"
t5ok vb "T09-S32 setup (vb): D01 is a routed start: its folder holds route.json" test -s "$dsd/route.json"
pool=$(cat "$dsd/profile" 2>/dev/null)
t5ok vb "T09-S32 setup (vb): D01's profile names a pool of the catalog" sh -c "[ '$pool' = poolalpha ] || [ '$pool' = poolbeta ]"
t5ok vb "T09-S32 setup (vb): the start's SCHED_PROFILE is that pool" sh -c "[ \"\$(cat '$T9/prof.D01.1')\" = '$pool' ]"
t5ok va "T09-S32 setup (va): B01's session.pid is younger than A01's" test "$bsd/session.pid" -nt "$asd/session.pid"
t5ok vb "T09-S32 setup (vb): D01's session.pid is younger than C01's" test "$dsd/session.pid" -nt "$csd/session.pid"

t9mark va 51; t9mark vb 52
t5ok va "T09-S32 setup (va): B01 is paused for N01" wait_until 25 sh -c "grep -q '^N01 ' '$bsd/paused' 2>/dev/null"
t5ok vb "T09-S32 setup (vb): D01 is paused for M01" wait_until 25 sh -c "grep -q '^M01 ' '$dsd/paused' 2>/dev/null"
t5ok va "T09-S32 setup (va): N01's session starts" wait_until 15 t5ran va N01
t5ok vb "T09-S32 setup (vb): M01's session starts" wait_until 15 t5ran vb M01
touch "$T9/end.N01" "$T9/end.M01"
t5ok va "T09-S32 setup (va): N01's session ends" wait_until 15 test -e "$nsd/session.rc"
t5ok vb "T09-S32 setup (vb): M01's session ends" wait_until 15 test -e "$msd/session.rc"

t5ok va "T09-S32 (a): the paused B01 is resumed under the version 2 policy with SCHED_PROFILES (claude --resume sid-B01)" wait_until 20 t9have args.B01.2 resumed-up.B01
t5ok va "T09-S32 (a): the resume names the session id (--resume sid-B01)" sh -c "[ \"\$(cat '$T9/sid.B01.2' 2>/dev/null)\" = sid-B01 ]"
t5ok va "T09-S32 (a): node/B01/paused is gone" sh -c "[ ! -e '$bsd/paused' ] && [ -e '$bsd/paused.last' ]"
t5ok va "T09-S32 (a): the loop does not say B01's policy is not valid" sh -c "! grep -q 'B01 is paused and is not resumed' '$(t5log va)'"

t5ok vb "T09-S32 (b): the paused routed D01 is resumed (claude --resume sid-D01)" wait_until 20 t9have args.D01.2 resumed-up.D01
t5ok vb "T09-S32 (b): the resumed D01 runs with SCHED_PROFILE=<its pool> in its environment" sh -c "[ \"\$(cat '$T9/prof.D01.2' 2>/dev/null)\" = '$pool' ]"
t5ok vb "T09-S32 (b): D01's profile file still names the pool" sh -c "[ \"\$(cat '$dsd/profile' 2>/dev/null)\" = '$pool' ]"

loop_end
