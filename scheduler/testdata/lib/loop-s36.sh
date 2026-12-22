# Shared by scheduler/loop-s36.test.sh (bash; source it after loop-s23.sh, loop-s23-model.sh, loop-s32.sh and loop-s33.sh): the fixture of the
# S36 (Codex role sessions) loop runs. A run is loop-s33.sh's, with a Codex pool that a role session can start on:
#   s36new <tag> <codex-roles text>   the run's folders and fakes (s23new), the two pools (poolalpha: claude-code; poolcodex: HARNESS=codex), the catalog
#                                     (s36catalog: cat-codex, tier 2, FIRST in the catalog's order, then cat-alpha, tier 4), the policy (s36policy: the
#                                     tester's ladder is tiers [2,2], the slice_reviewer's [2,4], every other role [4,4]), the nb copy's
#                                     harnesses/codex-roles holding the text (empty: the file as shipped at S29), the plugin's agents of the
#                                     two guard roles (noodlebot:tester, noodlebot:reviewer: the Codex start reads them), and the recording
#                                     router: the nb copy's router.py logs the argv of each `pick` to rec/router.argv (one line, words
#                                     separated by one space) and runs the real one (router-real.py)
#   s36loop <tag>                     the loop on both pools, with the fake codex (its login, its log and its output) on PATH
#   s36routed <tag> <n> <key>         the key of roles/<n>/route.json of node A01
#   s36picked <tag> <role> <text>...  a `pick` of that router role was made with each of these words (fixed strings, surrounded by spaces)
#   s36nopick <tag> <role> <text>     no pick of that role was made with the word
S36_ROLES_TODO="tester 1 noodlebot:tester
slice_reviewer 1 noodlebot:reviewer"
s36catalog() {
	local h=$S23/$1/home/.config/noodlebot
	cat >"$h/catalog.json.tmp" <<'EOT'
{
  "version": 1,
  "token_mix": {"input": 3, "output": 1},
  "models": [
    {"name": "cat-codex", "pool": "poolcodex", "model": "fake-id-codex", "efforts": ["medium", "high"], "tier": 2, "cost": "subscription"},
    {"name": "cat-alpha", "pool": "poolalpha", "model": "fake-id-alpha", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"}
  ]
}
EOT
	mv -fT "$h/catalog.json.tmp" "$h/catalog.json"
}
s36policy() {
	local h=$S23/$1/home/.config/noodlebot
	python3 -I -c 'import json
r = {"ladder": [{"tiers": [4, 4], "effort": "high"}]}
d = {k: r for k in ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer", "difficult")}
d["tester"] = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
d["slice_reviewer"] = {"ladder": [{"tiers": [2, 4], "effort": "high"}]}
print(json.dumps(dict(version=2, **d)))' >"$h/models.json.tmp" && mv -fT "$h/models.json.tmp" "$h/models.json"
}
s36new() {
	local t=$1 d=$S23/$1 sch=$S23/$1/nb/scheduler
	s23new "$t"
	s23profile "$t" poolalpha AUTH=oauth
	s23profile "$t" poolcodex AUTH=oauth HARNESS=codex
	s36catalog "$t"; s36policy "$t"
	printf '%s' "$2" >"$sch/harnesses/codex-roles"
	mkdir -p "$d/nb/plugin/agents" "$d/codexhome" "$d/codexlog"
	mkdir -p "$d/nb/plugin/hooks" && cp "$src/../plugin/hooks/codex.py" "$d/nb/plugin/hooks/codex.py"   # S42: a guarded roles/<n> start needs the adapter
	printf -- '---\nname: tester\n---\nYou are the tester.\n' >"$d/nb/plugin/agents/tester.md"
	printf -- '---\nname: reviewer\n---\nYou are the reviewer.\n' >"$d/nb/plugin/agents/reviewer.md"
	echo chatgpt >"$d/codexhome/fake-login"
	printf '#!/bin/sh\nexec "%s/testdata/harness/codex/codex" "$@"\n' "$src" >"$S23/bin/codex"
	chmod +x "$S23/bin/codex"
	mv "$sch/router.py" "$sch/router-real.py"
	cat >"$sch/router.py" <<'EOT'
import os, sys
here = os.path.dirname(os.path.abspath(__file__))
rec = os.environ.get("S23_REC")
if rec and sys.argv[1:2] == ["pick"]:
    with open(os.path.join(rec, "router.argv"), "a") as f:
        f.write(" ".join(sys.argv[1:]) + " \n")
os.execv(sys.executable, [sys.executable, "-I", os.path.join(here, "router-real.py")] + sys.argv[1:])
EOT
}
s36loop() {
	local t=$1
	s23loop "$t" SCHED_PROFILES=poolalpha,poolcodex CODEX_HOME="$S23/$t/codexhome" FAKE_CODEX_LOG="$S23/$t/codexlog" \
		FAKE_CODEX_OUTPUT="$src/testdata/harness/codex/normal.jsonl"
}
s36routed() { s32jv "$(s33rdir "$1" "$2")/route.json" "$3"; }
s36picked() {
	local t=$1 r=$2 w; shift 2
	[ -s "$S23/$t/rec/router.argv" ] || return 1
	for w in "$@"; do grep -F -- " --role $r " "$S23/$t/rec/router.argv" | grep -qF -- " $w " || return 1; done
}
s36nopick() { ! { [ -s "$S23/$1/rec/router.argv" ] && grep -F -- " --role $2 " "$S23/$1/rec/router.argv" | grep -qF -- " $3 "; }; }
