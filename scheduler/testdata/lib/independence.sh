# Shared by scheduler/loop-independence-*.test.sh (bash; source it after loop-prelude.sh: . "$src/testdata/lib/independence.sh").
# The one fixture of S22 (the independence run): three inference profiles, the fake harness, a fake forge whose graph has nodes
# that resolve an issue, and usage readings. It COMPOSES the older fixtures and copies none of them: loop-t06.sh (t6root, t6profile,
# t6reading, t6cap, t6loopfk, t6ok, t6done ...), loop-s19.sh (s19loop, s19live, s19unit, s19rec, s19sloop ...) and loop-s19-error.sh
# (s19script, s19profs, s19ncalls ...); the fake harness of loop-s19-error.sh is wrapped once more here (below).
# Everything lives under $IND (= $T06/S22, a folder named after the node, inside the test's scratch folder). Names:
#   ind_profiles DIR [NAME...]   the profiles claude, deepseek and local under DIR/.config/noodlebot (DIR a HOME; the token script
#                                and oauth token copied from $HOME); a profile named in NAME... has no credential (a TOKEN_FILE that
#                                does not exist: unavailable). claude and deepseek are remote (AUTH=api-key, a BASE_URL), local is
#                                AUTH=none on a BASE_URL of the machine, not metered
#   ind_home TAG [NAME...]       a HOME of its own (ind_profiles in $IND/home-TAG); prints it
#   ind_world ROOT NAME "ID:issue..."   a fake forge $T06/fk/NAME (forge.json, prs, issues, comments; repo.git whose main has
#                                docs/graph.yaml and one node spec nodes/<ID>-<name>.md a node, each with **Resolves:** #<issue>)
#                                and the clone ROOT/repos/NAME of it
#   ind_pr NAME ID               the node ID's open PR (bot's, on node/ID-<name>, number 30+) in the forge NAME, as its session opens it
#   ind_loop ROOT NAME [VAR=value...]   the loop of the fake forge NAME on ROOT with SCHED_PROFILES=claude,deepseek,local, the fake
#                                harness, the report step off, no probe, SCHED_MAX=1; its pid is in $t6pid
#   ind_drive NAME ID N GATE     in the background: once the fake harness has been asked for the Nth start of node ID, the PR is
#                                opened (ind_pr) and, when the loop has read it, the gate file GATE is created (a held session ends)
#   ind_profs NAME               the profiles of the node N01's starts of the loop NAME, in order, on one line (s19profs)
#   ind_unit_on ROOT NAME ID PROFILE   the unit's profile file, every line of its profiles and its one start line name PROFILE
#   ind_prend ROOT NAME          the status log says a session of N01 ended with a PR
#   ind_ranto ROOT NAME          the unit ran to its PR: the PR is in the loop's open list and the session ended with it
#   ind_starts NAME WANT         the profiles of the node N01's starts are exactly WANT (words, in order)
#   ind_snap ROOT NAME ID        what a restart must leave alone: branch and HEAD, the commits past origin/main, the frozen test,
#                                everything under out/node/ID (cksum), one line each (like s19snap of loop-s19-restart.sh)
# The fake harness (testdata/harness/fake.py of the loop's scheduler copy) takes three more settings, each "PROFILE=value,...",
# read for the profile a start runs under (SCHED_PROFILE): IND_GATES (the start returns once the file exists, T06_HOLD_START), IND_RCS
# (the exit code of the start) and IND_COMMIT (a list of profiles: the session first commits a RED slice, tests/red.test.sh, in the
# unit's worktree and writes out/node/<ID>/brief.md and red.log there, as a node session does); S19_SCRIPTS (loop-s19-error.sh)
# names the script a profile's start replays.

. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"
IND=$T06/S22
mkdir -p "$IND"

# The fake harness once more: fake.py (loop-s19-error.sh's) becomes fake_s19.py and this file takes its place.
mv "$nb06/scheduler/testdata/harness/fake.py" "$nb06/scheduler/testdata/harness/fake_s19.py"
cat >"$nb06/scheduler/testdata/harness/fake.py" <<'EOT'
"""The S22 fixture's fake harness: fake_s19.py, wrapped. Per start, by the profile it runs under (SCHED_PROFILE):
IND_GATES, IND_RCS ("profile=value,..."), IND_COMMIT (profile names, comma separated)."""
import importlib.util
import os
import subprocess

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("fake_s19", os.path.join(_here, "fake_s19.py"))
s19 = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(s19)

for _name in dir(s19):
    if not _name.startswith("_"):
        globals()[_name] = getattr(s19, _name)


def _for(var):
    prof = os.environ.get("SCHED_PROFILE") or ""
    for kv in (os.environ.get(var) or "").split(","):
        name, _, val = kv.partition("=")
        if name and name == prof:
            return val
    return None


def _commit_red(worktree, state_dir):
    ident = os.path.basename(state_dir.rstrip("/"))

    def git(*a):
        return subprocess.run(["git", "-C", worktree, "-c", "user.name=t", "-c", "user.email=t@t"] + list(a),
                              stdin=subprocess.DEVNULL, capture_output=True, text=True)
    common = git("rev-parse", "--git-common-dir").stdout.strip()
    if not os.path.isabs(common):
        common = os.path.join(worktree, common)
    os.makedirs(os.path.join(common, "info"), exist_ok=True)
    with open(os.path.join(common, "info", "exclude"), "a") as f:
        f.write("out/\n")
    os.makedirs(os.path.join(worktree, "tests"), exist_ok=True)
    os.makedirs(os.path.join(worktree, "out", "node", ident), exist_ok=True)
    with open(os.path.join(worktree, "tests", "red.test.sh"), "w") as f:
        f.write("#!/bin/sh\necho red\nexit 1\n")
    with open(os.path.join(worktree, "out", "node", ident, "brief.md"), "w") as f:
        f.write("the brief of %s\n" % ident)
    with open(os.path.join(worktree, "out", "node", ident, "red.log"), "w") as f:
        f.write("RED: tests/red.test.sh fails\n")
    git("add", "tests/red.test.sh")
    git("commit", "-q", "-m", "test(%s): RED" % ident)


def start(worktree, state_dir, prompt, system_prompt, plugin):
    gate = _for("IND_GATES")
    if gate:
        os.environ["T06_HOLD_START"] = gate
    rc = _for("IND_RCS")
    if rc is not None:
        os.environ["FAKE_HARNESS_RC"] = rc
    if (os.environ.get("SCHED_PROFILE") or "") in (os.environ.get("IND_COMMIT") or "").split(","):
        _commit_red(worktree, state_dir)
    return s19.start(worktree, state_dir, prompt, system_prompt, plugin)
EOT

ind_profiles() {
	local h=$1 n d=$1/.config/noodlebot/profiles
	shift
	mkdir -p "$d"
	[ -e "$h/.config/noodlebot/token" ] || cp "$HOME/.config/noodlebot/token" "$HOME/.config/noodlebot/oauth-token" "$h/.config/noodlebot/"
	for n in claude deepseek; do
		case " $* " in
		*" $n "*) printf '%s\n' AUTH=api-key "TOKEN_FILE=$T06/key-ind-$n" "BASE_URL=http://$n.invalid" >"$d/$n" ;;
		*) printf '%s\n' AUTH=api-key "TOKEN_FILE=$T06/key" "BASE_URL=http://$n.invalid" >"$d/$n" ;;
		esac
	done
	printf '%s\n' AUTH=none BASE_URL=http://127.0.0.1:18080 MODEL=loc-model MODEL_HAIKU=loc-haiku MODEL_SONNET=loc-sonnet \
		MODEL_OPUS=loc-opus METERED=0 >"$d/local"
}
ind_home() {
	local t=$1
	shift
	ind_profiles "$IND/home-$t" "$@"
	printf '%s\n' "$IND/home-$t"
}
ind_world() {
	local root=$1 n=$2 spec=$3 f=$T06/fk/$2 w=$IND/work-$2 is id
	mkdir -p "$f" "$w/docs" "$w/nodes" "$root/repos"
	git init -q -b main "$w"
	{ echo "nodes:"; for is in $spec; do echo "  - {id: ${is%%:*}, name: node, deps: []}"; done; } >"$w/docs/graph.yaml"
	for is in $spec; do
		id=${is%%:*}
		printf '# %s - node\n\n| Track | Deps | Unlocks | Size |\n|---|---|---|---|\n| now | none | none | S |\n\n**Owns:** nothing\n**Resolves:** #%s\n\n## Purpose\nx\n' \
			"$id" "${is#*:}" >"$w/nodes/$id-node.md"
	done
	echo "# $n" >"$w/README.md"
	git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m init
	git clone -q --bare "$w" "$f/repo.git"
	git clone -q "$f/repo.git" "$root/repos/$n"
	python3 -I - "$f" <<'PY'
import json, os, sys
f = sys.argv[1]
for name, data in (("forge", {"owner": "owner", "name": "repo", "private": False, "default_branch": "main", "bot": "noodlebot[bot]"}),
                   ("prs", []), ("issues", []), ("comments", {})):
    with open(os.path.join(f, name + ".json"), "w") as fh:
        json.dump(data, fh)
PY
}
ind_pr() {
	python3 -I - "$T06/fk/$1" "$2" <<'PY'
import json, os, sys
f, ident = sys.argv[1:]
bot = {"login": "noodlebot[bot]", "is_bot": True, "is_owner": False}
def load(name):
    with open(os.path.join(f, name + ".json")) as fh:
        return json.load(fh)
prs, iss = load("prs"), load("issues")
num = 30 + len(prs)
prs.append({"number": num, "title": "PR %d" % num, "body": "", "state": "open", "head": "node/%s-node" % ident, "head_sha": "a" * 40,
            "base": "main", "author": bot, "mergeable": "MERGEABLE", "created_at": "2026-06-01T09:00:00Z", "merged_at": None,
            "closed_at": None})
iss.append({"number": num, "title": "PR %d" % num, "body": "", "state": "open", "labels": [], "is_pr": True, "author": bot,
            "created_at": "2026-06-01T08:00:00Z"})
for name, data in (("prs", prs), ("issues", iss)):
    with open(os.path.join(f, name + ".json"), "w") as fh:
        json.dump(data, fh)
PY
}
ind_loop() {
	local root=$1 n=$2
	shift 2
	s19sloop "$root" "$n" SCHED_PROFILES=claude,deepseek,local USAGE_PROBE=0 SCHED_MAX=1 "$@"
}
_ind_nth() { [ "$(s19ncalls "$1")" -ge "$2" ]; }
_ind_prread() { grep -q "node/$2-" "$3/state/$1/open-prs.txt" 2>/dev/null; }
# ind_drive NAME ID N GATE ROOT: the background driver of one case (120 s at most)
ind_drive() {
	local n=$1 id=$2 nth=$3 gate=$4 root=$5
	(
		wait_until 120 _ind_nth "$n" "$nth" || exit 1
		ind_pr "$n" "$id"
		wait_until 60 _ind_prread "$n" "$id" "$root"
		: >"$gate"
	) &
	pids+=("$!")
}
ind_profs() { s19profs "$1"; }
ind_unit_on() {   # ind_unit_on ROOT NAME ID PROFILE
	local u; u=$(s19unit "$1" "$2" "$3")
	[ "$(cat "$u/profile" 2>/dev/null)" = "$4" ] && [ "$(awk '{print $2}' "$u/profiles" 2>/dev/null | sort -u)" = "$4" ] &&
		[ "$(t6logn "$(t6st "$1" "$2")" "started $3 ")" = 1 ] &&
		grep -qE "started $3 .*, profile $4([;,]|\$)" "$(t6st "$1" "$2")/status.log"
}
ind_prend() { grep -qE 'session N01 ended \(rc 0\) with a PR' "$(t6st "$1" "$2")/status.log" 2>/dev/null; }
ind_ranto() { grep -q 'node/N01-' "$(t6st "$1" "$2")/open-prs.txt" 2>/dev/null && ind_prend "$1" "$2"; }
ind_starts() { [ "$(ind_profs "$1")" = "$2" ]; }
ind_snap() {
	local w=$1/worktrees/$2/$3
	git -C "$w" rev-parse HEAD
	git -C "$w" symbolic-ref --short HEAD
	git -C "$w" log --format=%H origin/main..HEAD | cksum
	cksum <"$w/tests/red.test.sh"
	( cd "$w/out/node/$3" 2>/dev/null && find . -type f | sort | xargs cksum )
}
# ---- slice 2 (loop-independence-state.test.sh)
#   ind_profset HOME PROFILE KEY=VALUE...   set (replace or add) those lines of a profile file of the HOME made by ind_home/ind_profiles
#   ind_field ROOT PROFILE FIELD            the profile's FIELD of the capacity record (state/capacities.json), as sorted JSON
#   ind_win ROOT PROFILE                    the profile's windows of the record, "<window> <status> <resetsAt>" a line (what a restart must keep)
ind_profset() {
	local f=$1/.config/noodlebot/profiles/$2 kv
	shift 2
	for kv in "$@"; do
		grep -v "^${kv%%=*}=" "$f" >"$f.n"
		printf '%s\n' "$kv" >>"$f.n"
		mv "$f.n" "$f"
	done
}
ind_field() {
	python3 -I -c 'import json, sys
try:
    print(json.dumps(json.load(open(sys.argv[1]))["profiles"][sys.argv[2]][sys.argv[3]], sort_keys=True))
except Exception:
    sys.exit(1)' "$1/state/capacities.json" "$2" "$3"
}
ind_win() {
	python3 -I -c 'import json, sys
try:
    w = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]["windows"]
except Exception:
    sys.exit(1)
for k in sorted(w):
    print(k, w[k].get("status"), w[k].get("resetsAt"))' "$1/state/capacities.json" "$2"
}
# ---- slice 4 (loop-independence-preserve.test.sh): the fake session that finishes the work, and the helpers of its cases
# The fake harness once more (fake_ind.py = the wrapper above): two more settings, each a list of profiles like IND_COMMIT, acting after the
# start returns, on the unit's worktree and the fake forge IND_FORGE (a folder $T06/fk/NAME):
#   IND_GREEN   the session finishes the slice: a GREEN commit (impl.txt, on top of the RED commit the earlier attempt left), and the PR of
#               the branch (opened if there is none) gets a body whose criterion -> evidence table has one row for the earlier attempt
#               (the RED commit, its profile from the unit's profiles file, the first line of out/node/ID/red.log) and one for this one
#               (the GREEN commit, this profile), and the head of the PR is the new HEAD
#   IND_REVIEW  the session posts `Fresh review (approve) at <head>` on the open PR of the node, as the final review would
#   ind_prbody NAME                 the body of the open node PR of the forge NAME
#   ind_table_ok NAME RED GREEN     the PR body's table has exactly two rows: the RED attempt (the commit RED, "RED", claude) and the GREEN
#                                   attempt (the commit GREEN, "GREEN", deepseek)
#   ind_reviewed NAME               a `Fresh review (approve) at <head>` comment is on the open node PR of the forge NAME, at its head
mv "$nb06/scheduler/testdata/harness/fake.py" "$nb06/scheduler/testdata/harness/fake_ind.py"
cat >"$nb06/scheduler/testdata/harness/fake.py" <<'EOT'
"""The S22 fixture's fake harness, slice 4: fake_ind.py (the wrapper of independence.sh), wrapped. After the session's start returns:
IND_GREEN (a GREEN commit and the PR body with both attempts), IND_REVIEW (the Fresh review comment); profile names, comma separated."""
import importlib.util
import json
import os
import subprocess

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("fake_ind", os.path.join(_here, "fake_ind.py"))
ind = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ind)

for _name in dir(ind):
    if not _name.startswith("_"):
        globals()[_name] = getattr(ind, _name)

BOT = {"login": "noodlebot[bot]", "is_bot": True, "is_owner": False}


def _git(worktree, *a):
    return subprocess.run(["git", "-C", worktree, "-c", "user.name=t", "-c", "user.email=t@t"] + list(a),
                          stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout.strip()


def _load(name):
    with open(os.path.join(os.environ["IND_FORGE"], name + ".json")) as fh:
        return json.load(fh)


def _save(name, data):
    with open(os.path.join(os.environ["IND_FORGE"], name + ".json"), "w") as fh:
        json.dump(data, fh)


def _green(worktree, state_dir):
    ident = os.path.basename(state_dir.rstrip("/"))
    red = _git(worktree, "log", "-1", "--format=%H", "--grep", "^test(%s): RED" % ident)
    with open(os.path.join(worktree, "out", "node", ident, "red.log")) as fh:
        redline = (fh.read().strip().splitlines() or ["?"])[0]
    try:
        with open(os.path.join(state_dir, "profiles")) as fh:
            first = [ln.split()[1] for ln in fh if len(ln.split()) > 1][0]
    except (OSError, IndexError):
        first = "?"
    with open(os.path.join(worktree, "impl.txt"), "w") as fh:
        fh.write("impl\n")
    _git(worktree, "add", "impl.txt")
    _git(worktree, "commit", "-q", "-m", "feat(%s): GREEN" % ident)
    green = _git(worktree, "rev-parse", "HEAD")
    branch = _git(worktree, "rev-parse", "--abbrev-ref", "HEAD")
    body = ("| Criterion | Attempt | Evidence |\n|---|---|---|\n"
            "| %s slice | RED, on %s | %s: %s |\n"
            "| %s slice | GREEN, on %s | %s: impl.txt on top of the RED commit |\n"
            % (ident, first, red, redline, ident, os.environ.get("SCHED_PROFILE"), green))
    prs, iss = _load("prs"), _load("issues")
    pr = next((p for p in prs if p["head"] == branch and p["state"] == "open"), None)
    if pr is None:
        num = 30 + len(prs)
        pr = {"number": num, "title": "PR %d" % num, "body": "", "state": "open", "head": branch, "head_sha": green, "base": "main",
              "author": BOT, "mergeable": "MERGEABLE", "created_at": "2026-06-01T09:00:00Z", "merged_at": None, "closed_at": None}
        prs.append(pr)
        iss.append({"number": num, "title": "PR %d" % num, "body": "", "state": "open", "labels": [], "is_pr": True, "author": BOT,
                    "created_at": "2026-06-01T08:00:00Z"})
    pr["body"] = body
    pr["head_sha"] = green
    _save("prs", prs)
    _save("issues", iss)


def _review(worktree, state_dir):
    ident = os.path.basename(state_dir.rstrip("/"))
    pr = next(p for p in _load("prs") if p["state"] == "open" and p["head"].startswith("node/%s-" % ident))
    com = _load("comments")
    lst = com.setdefault(str(pr["number"]), [])
    lst.append({"id": len(lst) + 1, "body": "Fresh review (approve) at %s\n\nNothing left to act on." % pr["head_sha"], "author": BOT,
                "created_at": "2026-06-01T10:00:00Z"})
    _save("comments", com)


def start(worktree, state_dir, prompt, system_prompt, plugin):
    rc = ind.start(worktree, state_dir, prompt, system_prompt, plugin)
    prof = os.environ.get("SCHED_PROFILE") or ""
    if prof and prof in (os.environ.get("IND_GREEN") or "").split(","):
        _green(worktree, state_dir)
    if prof and prof in (os.environ.get("IND_REVIEW") or "").split(","):
        _review(worktree, state_dir)
    return rc
EOT
ind_prbody() {
	python3 -I -c 'import json, sys
prs = json.load(open(sys.argv[1] + "/prs.json"))
print(next(p for p in prs if p["state"] == "open" and p["head"].startswith("node/N01-"))["body"])' "$T06/fk/$1"
}
ind_table_ok() {   # ind_table_ok NAME RED GREEN
	python3 -I -c 'import json, sys
prs = json.load(open(sys.argv[1] + "/prs.json"))
body = next(p for p in prs if p["state"] == "open" and p["head"].startswith("node/N01-"))["body"]
rows = [ln for ln in body.splitlines() if ln.startswith("|") and not ln.startswith("| Criterion") and not ln.startswith("|---")]
red, green = sys.argv[2], sys.argv[3]
ok = (len(rows) == 2 and red in rows[0] and "| RED, on claude |" in rows[0] and "RED: tests/red.test.sh fails" in rows[0]
      and green in rows[1] and "| GREEN, on deepseek |" in rows[1] and red != green)
sys.exit(0 if ok else 1)' "$T06/fk/$1" "$2" "$3"
}
ind_reviewed() {
	python3 -I -c 'import json, sys
f = sys.argv[1]
pr = next(p for p in json.load(open(f + "/prs.json")) if p["state"] == "open" and p["head"].startswith("node/N01-"))
com = json.load(open(f + "/comments.json")).get(str(pr["number"]), [])
sys.exit(0 if any(c["body"].startswith("Fresh review (approve) at " + pr["head_sha"]) for c in com) else 1)' "$T06/fk/$1"
}
