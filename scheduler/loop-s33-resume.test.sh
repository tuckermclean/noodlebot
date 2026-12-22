#!/bin/bash
# S33 role sessions (S33-AC-2, Change 1): a RESUMED node session keeps the two variables of its first start. One real loop (the fake gh
# and the fake claude of testdata/lib/loop-s33-resume.sh) under a version 2 policy and the catalog: node A01's first call has
# NOODLEBOT_STATE (its unit's folder) and NOODLEBOT_ROLES (python3 -I the run's roles.py) and ends idle by the usage limit (a rejected
# reading whose reset is 300 s past); the loop resumes it (a second call, --resume), and that call has the same two variables.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
mv "$S23" "$tmp/S33" && S23=$tmp/S33 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s33-resume.sh"

echo "== setup: one loop, a version 2 policy and the catalog"
s23new rs
s32pools rs; s32catalog rs; s32policy rs
s23loop rs SCHED_PROFILES=poolalpha
lrs=$s23pid
s23ok rs "setup: the version 2 policy and the catalog are valid together" \
	env HOME="$S23/rs/home" python3 -I "$src/models.py" check "$S23/rs/home/.config/noodlebot/models.json" --catalog "$S23/rs/home/.config/noodlebot/catalog.json"

echo "== S33-AC-2: the first start and the resume of a node session have NOODLEBOT_STATE and NOODLEBOT_ROLES"
env_is() { [ "$(s23env "$1" "$2" NOODLEBOT_STATE)" = "$(s33unit "$1")" ] && [ "$(s23env "$1" "$2" NOODLEBOT_ROLES)" = "$(s33roles "$1")" ]; }
s23okw rs "S33-AC-2: node A01 starts (call 1)" 20 s23called rs 1
s23ok rs "S33-AC-2: the first start's environment has NOODLEBOT_STATE (its unit's folder) and NOODLEBOT_ROLES (python3 -I the run's roles.py)" env_is rs 1
s23okw rs "S33-AC-2: the session idle by the usage limit is resumed (call 2, --resume)" 40 s33rs_resumed rs
s23ok rs "S33-AC-2: the resume's environment has NOODLEBOT_STATE, the unit's folder, as the first start's" \
	test "$(s23env rs 2 NOODLEBOT_STATE)" = "$(s33unit rs)"
s23ok rs "S33-AC-2: ... and NOODLEBOT_ROLES, python3 -I the run's roles.py, as the first start's" \
	test "$(s23env rs 2 NOODLEBOT_ROLES)" = "$(s33roles rs)"

s23release rs
s23stop "$lrs"
loop_end
