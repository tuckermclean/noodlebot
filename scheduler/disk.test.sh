#!/bin/sh
# Tests scheduler/disk.py (M06): the free-disk check and its hold, and the housekeeping run (M06-AC-1, M06-AC-2, M06-AC-3).
#   sh scheduler/disk.test.sh   (make test)
# Interface of disk.py this test fixes (the implementer builds against it):
#   disk.py check --state-root DIR [--now EPOCH] [--df-timeout S]
#       DIR is the runtime root's state folder; the runtime root is its parent. Runs df -Pk on the runtime root with a
#       timeout of --df-timeout seconds (default 30). SCHED_DISK_MIN_GB (default 5, GB of 10^9 bytes; 0 never holds).
#       Writes DIR/disk.json and prints "open: <free> free" or "hold: <reason>", the reason being what disk.json holds.
#       A df that fails, prints nothing readable or outlasts the timeout: one stderr line, a non-zero exit, and disk.json
#       with the free space unknown (null) and hold false.
#   disk.py housekeep --state-root DIR [--now EPOCH] [--proc DIR]
#       --proc is the folder that stands for /proc (a process's command name is its comm file). SCHED_BUILD_TMP is the
#       build folder (unset, empty or relative: /var/tmp), SCHED_HOUSEKEEP_EVERY the period in seconds (default 86400).
#       Writes DIR/housekeeping.json with the runs latest, complete and removed (see the records checks below).
#   The record's other key names are the implementer's. The checks look for "remov", "kep", "fail", "skip", "start",
#   "complet", "before" and "after" in key names, and for the ids, names, digests, sizes and paths in the values under
#   them. A quantity (free space, size, threshold, the image size) may be bytes, KiB or GB, as a number or as a string
#   with a unit; a time is a number of seconds.
# The fakes: df and podman on PATH (bin/), each recording its calls in the case's rec/ folder and acting on the case's
# df/ and podman/ folders; a live "session" is a scratch process whose command line has run-session.sh. The helpers are
# testdata/lib/common.sh and kill-own.sh. Every scratch path is under a folder M06 of a mktemp -d folder.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
. "$src/testdata/lib/common.sh"
. "$src/testdata/lib/kill-own.sh"
m=$tmp/M06
trap 'kill_own "$m" "$m"/pid.* 2>/dev/null; chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT

mkdir -p "$m/bin" "$m/fake" "$m/fakes" "$m/nopodman" || exit 1
printf '#!/bin/sh\nwhile :; do sleep 1; done\n' >"$m/fakes/run-session.sh"

cat >"$m/bin/df" <<'FAKEDF'
#!/bin/sh
# fake df (M06 test): df -Pk PATH. The case's df folder gives the size, the free space (KiB) and a mode.
c=$M06_CASE
echo "$*" >>"$c/rec/df.log"
for a in "$@"; do last=$a; done
case $(cat "$c/df/mode" 2>/dev/null) in
fail) echo "df: cannot read the file system" >&2; exit 1 ;;
garbage) echo "no table here"; exit 0 ;;
sleep) exec sleep 5 ;;
esac
size=$(cat "$c/df/size") free=$(cat "$c/df/kib")
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/m06 $size $((size - free)) $free 50% $last"
exit 0
FAKEDF

cat >"$m/bin/podman" <<'FAKEPODMAN'
#!/bin/sh
# fake podman (M06 test): records each call in the case's rec/podman.log and acts on the case's podman/ folder:
# images.json (the list), prune.fail, prune.wait (the prune waits for release), images.fail, refuse (id prefixes
# whose rmi is refused), unshare.fail (paths whose unshare rm fails), rmi.free (the free KiB after an rmi), rmi.proc
# ("<pid> <comm>": a process that appears after an rmi), rmi.session (a live session starts with an rmi).
c=$M06_CASE
p=$c/podman
echo "$*" >>"$c/rec/podman.log"
case $1 in
image)
	[ "$*" = "image prune --force" ] || { echo "fake podman: unexpected: $*" >&2; exit 2; }
	[ -e "$p/prune.fail" ] && { echo "Error: M06-PRUNE-FAILED" >&2; exit 1; }
	if [ -e "$p/prune.wait" ]; then
		: >"$p/prune.started"
		i=0
		while [ ! -e "$p/release" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
	fi
	python3 -I "$M06_FAKE/imagelist.py" prune "$p/images.json" || exit 1
	;;
images)
	[ "$*" = "images --format json" ] || { echo "fake podman: unexpected: $*" >&2; exit 2; }
	[ -e "$p/images.fail" ] && { echo "Error: M06-LIST-FAILED" >&2; exit 1; }
	cat "$p/images.json"
	;;
rmi)
	[ "$#" = 2 ] || { echo "fake podman: rmi takes one id" >&2; exit 2; }
	python3 -I "$M06_FAKE/imagelist.py" rmi "$p/images.json" "$2" "$p/refuse" || exit 1
	[ -e "$p/rmi.free" ] && cat "$p/rmi.free" >"$c/df/kib"
	if [ -e "$p/rmi.proc" ]; then
		set -- $(cat "$p/rmi.proc")
		mkdir -p "$c/proc/$1" && echo "$2" >"$c/proc/$1/comm"
		rm -f "$p/rmi.proc"
	fi
	if [ -e "$p/rmi.session" ]; then
		rm -f "$p/rmi.session"
		sh "$M06_FAKES/run-session.sh" </dev/null >/dev/null 2>&1 &
		sp=$!
		echo "$sp" >"$M06_PIDS/pid.$sp"
		mkdir -p "$c/rt/state/late/node/L1" && echo "$sp" >"$c/rt/state/late/node/L1/session.pid"
		i=0
		while ! tr '\0' ' ' <"/proc/$sp/cmdline" 2>/dev/null | grep -q run-session.sh && [ "$i" -lt 100 ]; do
			sleep 0.05; i=$((i + 1))
		done
	fi
	;;
unshare)
	shift
	[ "$1" = rm ] && [ "$2" = -rf ] && [ -n "${3:-}" ] || { echo "fake podman: unexpected: unshare $*" >&2; exit 2; }
	case $3 in "$c"/*) ;; *) echo "fake podman: refuses a path outside its case: $3" >&2; exit 2 ;; esac
	if [ -e "$p/unshare.fail" ] && grep -qxF -- "$3" "$p/unshare.fail"; then
		echo "Error: M06-UNSHARE-FAILED $3" >&2
		exit 1
	fi
	chmod -R u+w -- "$3" 2>/dev/null
	rm -rf -- "$3"
	exit $?
	;;
*)
	echo "fake podman: unexpected: $*" >&2
	exit 2
	;;
esac
exit 0
FAKEPODMAN
chmod +x "$m/bin/df" "$m/bin/podman" "$m/fakes/run-session.sh"

cat >"$m/fake/imagelist.py" <<'IMGPY'
# fake podman's image list (M06 test): prune <list> prints and removes the images without a name;
# rmi <list> <id> <refuse> removes the one image whose id starts with <id>, or refuses (stderr, exit 1) when its id
# starts with a line of <refuse>.
import json, os, sys

cmd, path = sys.argv[1], sys.argv[2]
with open(path) as f:
    imgs = json.load(f)


def save(v):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(v, f)
    os.replace(tmp, path)


if cmd == "prune":
    for i in imgs:
        if not i.get("RepoTags"):
            print(i["Id"])
    save([i for i in imgs if i.get("RepoTags")])
elif cmd == "rmi":
    want = sys.argv[3]
    refuse = []
    if os.path.exists(sys.argv[4]):
        with open(sys.argv[4]) as f:
            refuse = [line.strip() for line in f if line.strip()]
    hit = [i for i in imgs if i["Id"].startswith(want)]
    if len(hit) != 1:
        print("Error: no such image: " + want, file=sys.stderr)
        sys.exit(1)
    if any(hit[0]["Id"].startswith(r) for r in refuse):
        print("Error: M06-REFUSED image is used by a container; use --force", file=sys.stderr)
        sys.exit(1)
    save([i for i in imgs if i is not hit[0]])
    print("Deleted: " + hit[0]["Id"])
else:
    sys.exit(2)
IMGPY

cat >"$m/fake/jc.py" <<'JCPY'
# Reads a disk.json or housekeeping.json and answers one question (exit 0 yes, 1 no). M06 test helper.
#   jc.py FILE RUN OP ARGS...   RUN is "-" for the file's top level, else the run's key (latest, complete, removed)
#   jc.py text FILE BYTES       the text of FILE names a quantity of BYTES (a number with a unit)
import json, re, sys

TOL = 0.005
UNITS = {"b": 1.0, "bytes": 1.0, "byte": 1.0, "kb": 1e3, "kib": 1024.0, "mb": 1e6, "mib": 1024.0 ** 2,
         "gb": 1e9, "gib": 1024.0 ** 3}
TEXT = re.compile(r"(?<![\w.])(\d+(?:\.\d+)?)\s?(bytes|byte|B|KiB|KB|MiB|MB|GiB|GB)(?![A-Za-z])")


def near(x, want):
    return abs(x - want) <= TOL * want


def denotes(v, want):
    """v (a JSON number or a string with a unit) is the quantity want in bytes: a number as bytes, KiB or GB."""
    if isinstance(v, bool):
        return False
    if isinstance(v, (int, float)):
        return any(near(c, want) for c in (v, v * 1024.0, v * 1e9))
    if isinstance(v, str):
        m = re.fullmatch(r"\s*(\d+(?:\.\d+)?)\s*([A-Za-z]+)\s*", v)
        if m and m.group(2).lower() in UNITS:
            return near(float(m.group(1)) * UNITS[m.group(2).lower()], want)
    return False


def names(text, want):
    return any(near(float(n) * UNITS[u.lower()], want) for n, u in TEXT.findall(text))


def walk_keys(obj, pred):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if pred(k):
                yield k, v
            yield from walk_keys(v, pred)
    elif isinstance(obj, list):
        for v in obj:
            yield from walk_keys(v, pred)


def values(obj):
    yield obj
    kids = obj.values() if isinstance(obj, dict) else (obj if isinstance(obj, list) else ())
    for v in kids:
        yield from values(v)


def num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def has_start(root, n):
    return any(num(v) and v == n for _, v in walk_keys(root, lambda k: "start" in k.lower()))


def evaluate(root, op, a):
    if op == "notstart":
        return root is None or not has_start(root, float(a[0]))
    if not isinstance(root, dict):
        return False
    if op == "eq":
        return root.get(a[0]) == json.loads(a[1])
    if op == "qty":
        return denotes(root.get(a[0]), float(a[1]))
    if op == "tkey":
        v = root.get(a[0])
        return isinstance(v, str) and names(v, float(a[1]))
    if op == "unknown":
        v = root.get(a[0])
        return v is None or (isinstance(v, str) and "unknown" in v.lower())
    if op == "hold_reason":
        with open(a[1]) as f:
            text = f.read().strip()
        want = text[len("hold: "):] if text.startswith("hold: ") else None
        return want is not None and root.get(a[0]) == want
    if op == "anynum":
        return any(num(v) and v == float(a[0]) for v in values(root))
    if op == "start":
        return has_start(root, float(a[0]))
    if op == "complete":
        want = a[0] == "true"
        return any(isinstance(v, bool) and v == want for _, v in walk_keys(root, lambda k: "complet" in k.lower()))
    if op == "under":
        return any(a[1] in json.dumps(v) for _, v in walk_keys(root, lambda k: a[0] in k.lower()))
    if op == "notunder":
        return not any(a[1] in json.dumps(v) for _, v in walk_keys(root, lambda k: a[0] in k.lower()))
    if op == "subqty":
        return any(denotes(x, float(a[1])) for _, v in walk_keys(root, lambda k: a[0] in k.lower()) for x in values(v))
    if op == "keyqty":
        return any(denotes(v, float(a[1])) for _, v in walk_keys(root, lambda k: a[0] in k.lower())
                   if not isinstance(v, (dict, list)))
    if op == "anystr":
        return any(isinstance(v, str) and v == a[0] for v in values(root))
    sys.exit("jc: unknown operation " + op)


if sys.argv[1] == "text":
    with open(sys.argv[2]) as f:
        sys.exit(0 if names(f.read(), float(sys.argv[3])) else 1)
try:
    with open(sys.argv[1]) as f:
        doc = json.load(f)
except (OSError, ValueError):
    sys.exit(1)
run = sys.argv[2]
root = doc if run == "-" else (doc.get(run) if isinstance(doc, dict) else None)
sys.exit(0 if evaluate(root, sys.argv[3], sys.argv[4:]) else 1)
JCPY

PATH=$m/bin:$PATH
export PATH
M06_FAKE=$m/fake
M06_FAKES=$m/fakes
M06_PIDS=$m
export M06_FAKE M06_FAKES M06_PIDS
unset SCHED_DISK_MIN_GB SCHED_HOUSEKEEP_EVERY SCHED_BUILD_TMP SCHED_MACHINE_MAX SCHED_START_GAP SCHED_STARVE

# A PATH without podman or buildah (the machine has them): only links to the tools the tests run, and the fake df.
for t in sh env timeout python3 rm touch mkdir cat chmod mv sleep date dirname basename; do
	p=$(command -v "$t") && ln -s "$p" "$m/nopodman/$t"
done
ln -s "$m/bin/df" "$m/nopodman/df"

BASE=1800000000
DAY=86400
KIB_2GB=1953125
KIB_4GB=3906250
KIB_6GB=5859375
KIB_10GB=9765625
KIB_20GB=19531250
pad() { printf '%s' "$1"; printf '%052d' 0; }
PULL_ID=$(pad 1a2b3c4d5e6f)
BUILT_ID=$(pad 2b3c4d5e6f70)
USE_ID=$(pad 3c4d5e6f7081)
DANG_ID=$(pad 4d5e6f708192)
PULL2_ID=$(pad 5e6f70819203)
PULL_NAME=registry.example.org/team/app:1
PULL_DIG=registry.example.org/team/app@sha256:1111111111111111
BUILT_NAME=localhost/app:dev
BUILT_DIG=localhost/app@sha256:2222222222222222
USE_NAME=registry.example.org/team/other:2
USE_DIG=registry.example.org/team/other@sha256:3333333333333333
PULL2_NAME=registry.example.org/team/refuse:3
PULL2_DIG=registry.example.org/team/refuse@sha256:4444444444444444

# images_std <file>: a pullable image, one built here, one in use, one dangling (no names)
images_std() {
	cat >"$1" <<EOF
[{"Id": "$PULL_ID", "RepoTags": ["$PULL_NAME"], "RepoDigests": ["$PULL_DIG"], "Names": ["$PULL_NAME"], "Size": 100000000, "Containers": 0},
 {"Id": "$BUILT_ID", "RepoTags": ["$BUILT_NAME"], "RepoDigests": ["$BUILT_DIG"], "Names": ["$BUILT_NAME"], "Size": 300000000, "Containers": 0},
 {"Id": "$USE_ID", "RepoTags": ["$USE_NAME"], "RepoDigests": ["$USE_DIG"], "Names": ["$USE_NAME"], "Size": 200000000, "Containers": 1},
 {"Id": "$DANG_ID", "RepoTags": [], "RepoDigests": [], "Names": [], "Size": 50000000, "Containers": 0}]
EOF
}
# images_refuse <file>: images_std and a second pullable image (its rmi is refused where the case says so)
images_refuse() {
	cat >"$1" <<EOF
[{"Id": "$PULL_ID", "RepoTags": ["$PULL_NAME"], "RepoDigests": ["$PULL_DIG"], "Names": ["$PULL_NAME"], "Size": 100000000, "Containers": 0},
 {"Id": "$BUILT_ID", "RepoTags": ["$BUILT_NAME"], "RepoDigests": ["$BUILT_DIG"], "Names": ["$BUILT_NAME"], "Size": 300000000, "Containers": 0},
 {"Id": "$USE_ID", "RepoTags": ["$USE_NAME"], "RepoDigests": ["$USE_DIG"], "Names": ["$USE_NAME"], "Size": 200000000, "Containers": 1},
 {"Id": "$DANG_ID", "RepoTags": [], "RepoDigests": [], "Names": [], "Size": 50000000, "Containers": 0},
 {"Id": "$PULL2_ID", "RepoTags": ["$PULL2_NAME"], "RepoDigests": ["$PULL2_DIG"], "Names": ["$PULL2_NAME"], "Size": 120000000, "Containers": 0}]
EOF
}
# images_two <file>: two pullable images, the first before the second
images_two() {
	cat >"$1" <<EOF
[{"Id": "$PULL_ID", "RepoTags": ["$PULL_NAME"], "RepoDigests": ["$PULL_DIG"], "Names": ["$PULL_NAME"], "Size": 100000000, "Containers": 0},
 {"Id": "$PULL2_ID", "RepoTags": ["$PULL2_NAME"], "RepoDigests": ["$PULL2_DIG"], "Names": ["$PULL2_NAME"], "Size": 120000000, "Containers": 0}]
EOF
}

# newcase <name>: a case of its own under M06: a runtime root (state folder $ST), a build folder, a proc folder, a fake
# df (10 GB free unless the case sets it) and a fake podman with images_std; $c, $P (the podman log), $L (housekeeping.json)
# and $DJ (disk.json) name its paths.
newcase() {
	c=$m/$1
	rm -rf "$c"
	mkdir -p "$c/rt/state" "$c/build" "$c/proc" "$c/df" "$c/podman" "$c/rec" "$c/elsewhere" || return 1
	M06_CASE=$c
	export M06_CASE
	ST=$c/rt/state
	P=$c/rec/podman.log
	L=$ST/housekeeping.json
	DJ=$ST/disk.json
	echo "$KIB_20GB" >"$c/df/size"
	echo "$KIB_10GB" >"$c/df/kib"
	images_std "$c/podman/images.json"
	SCHED_BUILD_TMP=$c/build
	export SCHED_BUILD_TMP
	unset SCHED_DISK_MIN_GB SCHED_HOUSEKEEP_EVERY
}
thr() { SCHED_DISK_MIN_GB=$1; export SCHED_DISK_MIN_GB; }
setfree() { echo "$1" >"$c/df/kib"; }
dk() { timeout 30 python3 -I "$src/disk.py" "$@"; }
jc() { python3 -I "$M06_FAKE/jc.py" "$@"; }
# hk <tag> <now>: disk.py housekeep at <now> with the case's folders; its output and status in rec/<tag>.out|err|rc
hk() {
	dk housekeep --state-root "$ST" --now "$2" --proc "$c/proc" >"$c/rec/$1.out" 2>"$c/rec/$1.err"
	echo $? >"$c/rec/$1.rc"
}
# mkfolder <name> <age>: a folder of the build folder last modified <age> seconds before BASE, with a file in it
mkfolder() {
	mkdir -p "$c/build/$1" && : >"$c/build/$1/layer" && touch -d "@$((BASE - $2))" "$c/build/$1"
}
# mkproc <pid> <comm>: a process of the proc folder (its comm and cmdline files)
mkproc() {
	mkdir -p "$c/proc/$1" && printf '%s\n' "$2" >"$c/proc/$1/comm" && printf '%s\n' "$2" >"$c/proc/$1/cmdline"
}
clearlog() { rm -f "$P"; }
nolog() { [ ! -s "$P" ]; }
pline() { sed -n "$1p" "$2" 2>/dev/null; }
oneline() { [ "$(grep -c . "$1")" = 1 ]; }
oneline_has() { oneline "$1" && grep -qi -- "$2" "$1"; }
# no_podman_but_unshare: every podman call of the case is unshare rm -rf (none is a call of the image step)
no_podman_but_unshare() { [ ! -e "$P" ] || ! grep -qv '^unshare rm -rf ' "$P"; }
# rmi_pullable_third: the log's third call is the rmi of the pullable image, with no --force
rmi_pullable_third() { pline 3 "$P" | grep -qx "rmi 1a2b3c4d5e6f[0-9a-f]*"; }
# mksession <repo> <id>: a live session of the case: a scratch process whose command line has run-session.sh, with its
# session.pid in the case's state folder; SESSPID is its pid, once its command line shows run-session.sh
cmdhas() { tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null | grep -qF "$2"; }
mksession() {
	s=$ST/$1/node/$2
	mkdir -p "$s" || return 1
	sh "$m/fakes/run-session.sh" </dev/null >/dev/null 2>&1 &
	SESSPID=$!
	echo "$SESSPID" >"$m/pid.$SESSPID"
	echo "$SESSPID" >"$s/session.pid"
	wait_until 10 cmdhas "$SESSPID" run-session.sh
}
# endsess <pid>: ends the scratch session and reaps it
endsess() {
	kill_own "$m" "$m/pid.$1"
	wait "$1" 2>/dev/null
}
# have <name>: scheduler/disk.py exists; when it does not, the case is one FAIL line and is not run
have() {
	[ -f "$src/disk.py" ] && return 0
	fail "$1: scheduler/disk.py is missing"
	return 1
}
# expect <name> <command...>: PASS when the command succeeds, FAIL when it does not
expect() {
	_n=$1
	shift
	if "$@"; then pass "$_n"; else fail "$_n"; fi
}

# --- M06-AC-1: disk.py check ---

case_open() {
	have "M06-AC-1 check open" || return 0
	newcase A1
	dk check --state-root "$ST" --now "$BASE" >"$c/rec/out" 2>"$c/rec/err"
	expect "M06-AC-1: free space above the default threshold prints open: <free>" grep -q '^open: ' "$c/rec/out"
	expect "M06-AC-1: open writes disk.json" [ -f "$DJ" ]
	expect "M06-AC-1: disk.json path is the runtime root" jc "$DJ" - eq path "\"$c/rt\""
	expect "M06-AC-1: disk.json size is the df size (20 GB)" jc "$DJ" - qty size 20000000000
	expect "M06-AC-1: disk.json free is the df free space (10 GB)" jc "$DJ" - qty free 10000000000
	expect "M06-AC-1: disk.json threshold is 5 GB when SCHED_DISK_MIN_GB is unset" jc "$DJ" - qty threshold 5000000000
	expect "M06-AC-1: open: disk.json hold is false" jc "$DJ" - eq hold false
	expect "M06-AC-1: open: disk.json time is --now" jc "$DJ" - eq time "$BASE"
	expect "M06-AC-1: df runs as df -Pk on the runtime root" grep -qx -- "-Pk $c/rt" "$c/rec/df.log"
}

case_hold() {
	have "M06-AC-1 check hold" || return 0
	newcase A2
	setfree "$KIB_4GB"
	dk check --state-root "$ST" --now "$BASE" >"$c/rec/out" 2>"$c/rec/err"
	expect "M06-AC-1: free space below the threshold prints hold: <reason>" grep -q '^hold: ' "$c/rec/out"
	expect "M06-AC-1: the hold line names the free space (4 GB)" jc text "$c/rec/out" 4000000000
	expect "M06-AC-1: the hold line names the threshold (5 GB)" jc text "$c/rec/out" 5000000000
	expect "M06-AC-1: disk.json says hold true" jc "$DJ" - eq hold true
	expect "M06-AC-1: disk.json reason is the reason the hold line prints" jc "$DJ" - hold_reason reason "$c/rec/out"
	expect "M06-AC-1: disk.json reason names the free space (4 GB)" jc "$DJ" - tkey reason 4000000000
	expect "M06-AC-1: disk.json reason names the threshold (5 GB)" jc "$DJ" - tkey reason 5000000000
	expect "M06-AC-1: disk.json time is --now" jc "$DJ" - eq time "$BASE"
	expect "M06-AC-1: disk.json records the time the hold engaged (--now)" jc "$DJ" - anynum "$BASE"
}

case_hold_keeps() {
	have "M06-AC-1 check hold keeps its time" || return 0
	newcase A3
	setfree "$KIB_4GB"
	dk check --state-root "$ST" --now "$BASE" >/dev/null 2>&1
	dk check --state-root "$ST" --now "$((BASE + 300))" >"$c/rec/out" 2>"$c/rec/err"
	expect "M06-AC-1: a later check that still holds prints hold:" grep -q '^hold: ' "$c/rec/out"
	expect "M06-AC-1: the later check writes its own time (--now + 300)" jc "$DJ" - eq time "$((BASE + 300))"
	expect "M06-AC-1: a hold that goes on keeps the time it engaged (BASE)" jc "$DJ" - anynum "$BASE"
	expect "M06-AC-1: a hold that goes on is still hold true" jc "$DJ" - eq hold true
}

case_boundary() {
	have "M06-AC-1 check boundary" || return 0
	# 2 GB is 2 x 10^9 bytes, the one whole-KiB boundary at a whole-GB threshold that df can give exactly
	newcase A4a
	thr 2
	setfree "$KIB_2GB"
	dk check --state-root "$ST" --now "$BASE" >"$c/rec/out" 2>"$c/rec/err"
	expect "M06-AC-1: free exactly SCHED_DISK_MIN_GB x 10^9 bytes (2 GB) does not hold" grep -q '^open: ' "$c/rec/out"
	expect "M06-AC-1: free exactly 2 GB: disk.json hold false" jc "$DJ" - eq hold false
	newcase A4b
	thr 2
	setfree 1953124
	dk check --state-root "$ST" --now "$BASE" >"$c/rec/out" 2>"$c/rec/err"
	expect "M06-AC-1: one KiB less than 2 GB holds" grep -q '^hold: ' "$c/rec/out"
	expect "M06-AC-1: one KiB less than 2 GB: disk.json hold true" jc "$DJ" - eq hold true
}

case_zero_threshold() {
	have "M06-AC-1 check threshold 0" || return 0
	newcase A5a
	thr 0
	setfree 1
	dk check --state-root "$ST" --now "$BASE" >"$c/rec/out" 2>"$c/rec/err"
	expect "M06-AC-1: a threshold of 0 never holds (1 KiB free prints open:)" grep -q '^open: ' "$c/rec/out"
	expect "M06-AC-1: a threshold of 0: disk.json hold false" jc "$DJ" - eq hold false
	expect "M06-AC-1: a threshold of 0 still records the free space (1 KiB)" jc "$DJ" - qty free 1024
	newcase A5b
	thr 0
	setfree 0
	dk check --state-root "$ST" --now "$BASE" >"$c/rec/out" 2>"$c/rec/err"
	expect "M06-AC-1: a threshold of 0 does not hold with no free space at all" grep -q '^open: ' "$c/rec/out"
	expect "M06-AC-1: a threshold of 0 with no free space: disk.json hold false" jc "$DJ" - eq hold false
}

# dfbad <case> <df mode> <name>: a df that fails, prints nothing readable or outlasts --df-timeout 1 (the fake sleeps 5 s)
dfbad() {
	newcase "$1"
	echo "$2" >"$c/df/mode"
	t0=$(date +%s%N)
	dk check --state-root "$ST" --now "$BASE" --df-timeout 1 >"$c/rec/out" 2>"$c/rec/err"
	rc=$?
	t1=$(date +%s%N)
	expect "M06-AC-1: $3: exits non-zero" [ "$rc" -ne 0 ]
	expect "M06-AC-1: $3: one stderr line" [ "$(grep -c '' "$c/rec/err")" = 1 ]
	expect "M06-AC-1: $3: disk.json with the free space unknown" jc "$DJ" - unknown free
	expect "M06-AC-1: $3: disk.json hold false" jc "$DJ" - eq hold false
	expect "M06-AC-1: $3: returns before the df would have finished (5 s)" [ $((t1 - t0)) -lt 4000000000 ]
}
case_df_failures() {
	have "M06-AC-1 check df failures" || return 0
	dfbad A6 fail "a df that fails"
	dfbad A7 garbage "a df that prints what cannot be read"
	dfbad A8 sleep "a df that outlasts --df-timeout"
}

# --- M06-AC-2: disk.py housekeep, due, with no session and no process ---

case_main() {
	have "M06-AC-2 housekeep: image and folder steps" || return 0
	newcase B1
	setfree "$KIB_4GB"
	echo "$KIB_6GB" >"$c/podman/rmi.free"
	mkfolder buildah-old1 $((2 * DAY))
	mkfolder buildah-young 3600
	mkfolder buildah-edge "$DAY"
	mkfolder buildah-older $((DAY + 1))
	mkfolder other-old $((2 * DAY))
	mkdir -p "$c/elsewhere/buildah-target" && : >"$c/elsewhere/buildah-target/layer" &&
		touch -d "@$((BASE - 2 * DAY))" "$c/elsewhere/buildah-target"
	ln -s "$c/elsewhere/buildah-target" "$c/build/buildah-link"
	hk b1 "$BASE"
	expect "M06-AC-2: a due run prints one summary line" oneline "$c/rec/b1.out"
	expect "M06-AC-2: the first podman call is image prune --force" [ "$(pline 1 "$P")" = "image prune --force" ]
	expect "M06-AC-2: the second is podman images --format json" [ "$(pline 2 "$P")" = "images --format json" ]
	expect "M06-AC-2: the third is rmi of the pullable image, without --force" rmi_pullable_third
	expect "M06-AC-2: no other podman command is called (three calls in all)" [ "$(grep -c '' "$P")" = 3 ]
	expect "M06-AC-2: the image built here stays in the image list" grep -q "$BUILT_ID" "$c/podman/images.json"
	expect "M06-AC-2: the image in use stays in the image list" grep -q "$USE_ID" "$c/podman/images.json"
	expect "M06-AC-2: the pullable image is gone from the image list" [ "$(grep -c "$PULL_ID" "$c/podman/images.json")" = 0 ]
	expect "M06-AC-2: the dangling image prune removed is recorded as removed" jc "$L" latest under remov "$DANG_ID"
	expect "M06-AC-2: the removed pullable image is recorded with its id" jc "$L" latest under remov "$PULL_ID"
	expect "M06-AC-2: ... with its name" jc "$L" latest under remov "$PULL_NAME"
	expect "M06-AC-2: ... with its digest" jc "$L" latest under remov "$PULL_DIG"
	expect "M06-AC-2: the image built here is recorded as kept, by id" jc "$L" latest under kep "$BUILT_ID"
	expect "M06-AC-2: ... with its name" jc "$L" latest under kep "$BUILT_NAME"
	expect "M06-AC-2: ... and its size (300 MB)" jc "$L" latest subqty kep 300000000
	expect "M06-AC-2: the image in use is not recorded as removed" jc "$L" latest notunder remov "$USE_ID"
	expect "M06-AC-2: the run records the build folder" jc "$L" latest anystr "$c/build"
	expect "M06-AC-2: the run records its start (--now)" jc "$L" latest start "$BASE"
	expect "M06-AC-2: the run records the free space before (4 GB)" jc "$L" latest keyqty before 4000000000
	expect "M06-AC-2: the run records the free space after (6 GB)" jc "$L" latest keyqty after 6000000000
	expect "M06-AC-2: the run is complete" jc "$L" latest complete true
	expect "M06-AC-2: the run is the latest, the last complete run and the last run that removed something" \
		jc "$L" latest start "$BASE"
	expect "M06-AC-2: ... the last complete run" jc "$L" complete start "$BASE"
	expect "M06-AC-2: ... the last run that removed something" jc "$L" removed start "$BASE"
	expect "M06-AC-2: a buildah* folder more than a day old is removed" [ ! -e "$c/build/buildah-old1" ]
	expect "M06-AC-2: a buildah* folder a day and a second old is removed" [ ! -e "$c/build/buildah-older" ]
	expect "M06-AC-2: a younger buildah* folder is left" [ -d "$c/build/buildah-young" ]
	expect "M06-AC-2: a buildah* folder exactly a day old (not more than a day) is left" [ -d "$c/build/buildah-edge" ]
	expect "M06-AC-2: a folder of another name is left" [ -d "$c/build/other-old" ]
	expect "M06-AC-2: a symbolic link named buildah* is left" [ -h "$c/build/buildah-link" ]
	expect "M06-AC-2: the folder a symbolic link points to is left" [ -d "$c/elsewhere/buildah-target" ]
	expect "M06-AC-2: a removed folder's path is recorded as removed" jc "$L" latest under remov "$c/build/buildah-old1"
	expect "M06-AC-2: and no folder is recorded as failed" jc "$L" latest notunder fail "$c/build"
}

case_refused() {
	have "M06-AC-2 housekeep: a refused rmi is a skip" || return 0
	newcase B2
	setfree "$KIB_4GB"
	images_refuse "$c/podman/images.json"
	echo "$PULL2_ID" >"$c/podman/refuse"
	mkfolder buildah-old1 $((2 * DAY))
	hk b2 "$BASE"
	expect "M06-AC-2: the refused rmi is attempted" grep -q "^rmi $(printf '%.12s' "$PULL2_ID")" "$P"
	expect "M06-AC-2: the run goes on: the other pullable image is removed" [ "$(grep -c "$PULL_ID" "$c/podman/images.json")" = 0 ]
	expect "M06-AC-2: the refused image is recorded as a skip, by id" jc "$L" latest under skip "$PULL2_ID"
	expect "M06-AC-2: ... with its reason (podman's refusal)" jc "$L" latest under skip "M06-REFUSED"
	expect "M06-AC-2: the refused image is not recorded as removed" jc "$L" latest notunder remov "$PULL2_ID"
	expect "M06-AC-2: the refused image is not a failure" jc "$L" latest notunder fail "$PULL2_ID"
	expect "M06-AC-2: the folder step still runs (buildah-old1 removed)" [ ! -e "$c/build/buildah-old1" ]
	expect "M06-AC-2: the run is complete" jc "$L" latest complete true
	expect "M06-AC-2: one summary line" oneline "$c/rec/b2.out"
}

case_unshare() {
	have "M06-AC-2 housekeep: unshare for a read-only subfolder" || return 0
	newcase B3
	mkdir -p "$c/build/buildah-ro/sub" && : >"$c/build/buildah-ro/sub/layer" && chmod 555 "$c/build/buildah-ro/sub" &&
		touch -d "@$((BASE - 2 * DAY))" "$c/build/buildah-ro"
	hk b3 "$BASE"
	expect "M06-AC-2: plain rm -rf fails on it, so podman unshare rm -rf is called for it" \
		grep -qx "unshare rm -rf $c/build/buildah-ro" "$P"
	expect "M06-AC-2: that folder is removed" [ ! -e "$c/build/buildah-ro" ]
	expect "M06-AC-2: and recorded as removed" jc "$L" latest under remov "$c/build/buildah-ro"
	expect "M06-AC-2: and not recorded as failed" jc "$L" latest notunder fail "$c/build/buildah-ro"
}

case_both_fail() {
	have "M06-AC-2 housekeep: a folder both removals fail on" || return 0
	newcase B4
	mkdir -p "$c/build/buildah-both/sub" && : >"$c/build/buildah-both/sub/layer" && chmod 555 "$c/build/buildah-both/sub" &&
		touch -d "@$((BASE - 2 * DAY))" "$c/build/buildah-both"
	mkfolder buildah-old2 $((2 * DAY))
	echo "$c/build/buildah-both" >"$c/podman/unshare.fail"
	hk b4 "$BASE"
	expect "M06-AC-2: the folder both fail on is named as failed" jc "$L" latest under fail "$c/build/buildah-both"
	expect "M06-AC-2: and is still there" [ -d "$c/build/buildah-both" ]
	expect "M06-AC-2: unshare was tried on it" grep -qx "unshare rm -rf $c/build/buildah-both" "$P"
	expect "M06-AC-2: the other folders are still removed (buildah-old2)" [ ! -e "$c/build/buildah-old2" ]
	expect "M06-AC-2: and recorded as removed" jc "$L" latest under remov "$c/build/buildah-old2"
	expect "M06-AC-2: the run is complete" jc "$L" latest complete true
}

# SCHED_BUILD_TMP empty or relative, with a podman process: no step runs; the record names /var/tmp
case_build_tmp() {
	have "M06-AC-2 housekeep: SCHED_BUILD_TMP empty or relative" || return 0
	newcase B5a
	SCHED_BUILD_TMP=
	export SCHED_BUILD_TMP
	mkproc 4242 podman
	hk b5a "$BASE"
	expect "M06-AC-2: SCHED_BUILD_TMP empty: housekeeping.json names /var/tmp as the build folder" jc "$L" latest anystr /var/tmp
	expect "M06-AC-2: SCHED_BUILD_TMP empty: no podman call (the process stops the run)" nolog
	expect "M06-AC-2: SCHED_BUILD_TMP empty: one line naming the process" oneline_has "$c/rec/b5a.out" podman
	newcase B5b
	SCHED_BUILD_TMP=rel/build
	export SCHED_BUILD_TMP
	mkproc 4242 buildah
	hk b5b "$BASE"
	expect "M06-AC-2: SCHED_BUILD_TMP relative: housekeeping.json names /var/tmp as the build folder" jc "$L" latest anystr /var/tmp
	expect "M06-AC-2: SCHED_BUILD_TMP relative: no podman call" nolog
	expect "M06-AC-2: SCHED_BUILD_TMP relative: one line naming the process" oneline_has "$c/rec/b5b.out" buildah
	newcase B5c
	unset SCHED_BUILD_TMP
	mkproc 4242 podman
	hk b5c "$BASE"
	expect "M06-AC-2: SCHED_BUILD_TMP unset: housekeeping.json names /var/tmp as the build folder" jc "$L" latest anystr /var/tmp
}

case_no_podman() {
	have "M06-AC-2 housekeep: no podman on PATH" || return 0
	newcase B6
	mkfolder buildah-old1 $((2 * DAY))
	mkfolder buildah-young 3600
	saved=$PATH
	PATH=$m/nopodman
	hk b6 "$BASE"
	PATH=$saved
	expect "M06-AC-2: without podman the image step is skipped with one line naming podman" oneline_has "$c/rec/b6.out" podman
	expect "M06-AC-2: without podman the folders are removed with rm alone (buildah-old1)" [ ! -e "$c/build/buildah-old1" ]
	expect "M06-AC-2: without podman a younger folder is left" [ -d "$c/build/buildah-young" ]
	expect "M06-AC-2: without podman the removed folder is recorded" jc "$L" latest under remov "$c/build/buildah-old1"
	expect "M06-AC-2: without podman no image is recorded as removed" jc "$L" latest notunder remov "$PULL_ID"
}

case_prune_fails() {
	have "M06-AC-2 housekeep: a failed prune" || return 0
	newcase B7
	touch "$c/podman/prune.fail"
	mkfolder buildah-old1 $((2 * DAY))
	hk b7 "$BASE"
	expect "M06-AC-2: a failed prune is named in the summary" oneline_has "$c/rec/b7.out" prune
	expect "M06-AC-2: and the folders are still handled (buildah-old1 removed)" [ ! -e "$c/build/buildah-old1" ]
}

case_list_fails() {
	have "M06-AC-2 housekeep: a failed image list" || return 0
	newcase B8
	touch "$c/podman/images.fail"
	mkfolder buildah-old1 $((2 * DAY))
	hk b8 "$BASE"
	expect "M06-AC-2: a failed image list is named in the summary" oneline_has "$c/rec/b8.out" images
	expect "M06-AC-2: and the folders are still handled (buildah-old1 removed)" [ ! -e "$c/build/buildah-old1" ]
}

# --- M06-AC-3: sessions, processes, the period and the record ---

case_session() {
	have "M06-AC-3 housekeep: a live session" || return 0
	newcase C1
	setfree "$KIB_4GB"
	mkfolder buildah-old1 $((2 * DAY))
	mksession repo N1
	IMG_BEFORE=$(cksum <"$c/podman/images.json")
	hk c1 "$BASE"
	expect "M06-AC-3: a live session: one line names the running sessions" oneline_has "$c/rec/c1.out" session
	expect "M06-AC-3: a live session: no podman command but unshare rm -rf is called" no_podman_but_unshare
	expect "M06-AC-3: a live session: no image is removed (the image list is unchanged)" \
		[ "$(cksum <"$c/podman/images.json")" = "$IMG_BEFORE" ]
	expect "M06-AC-3: a live session: the folder step still runs (buildah-old1 removed)" [ ! -e "$c/build/buildah-old1" ]
	expect "M06-AC-3: a live session: the run is recorded as not complete" jc "$L" latest complete false
	expect "M06-AC-3: a live session: the run does not count as the period's run" jc "$L" complete notstart "$BASE"
	expect "M06-AC-3: a live session: the run is the last one that removed something" jc "$L" removed start "$BASE"
	endsess "$SESSPID"

	# a due call 300 s later, the session still live: nothing; 600 s after the waiting run's start: the image step
	mkfolder buildah-later $((2 * DAY))
	H_BEFORE=$(cksum <"$L")
	clearlog
	mksession repo N2
	hk c2 "$((BASE + 300))"
	expect "M06-AC-3: a due call less than 600 s after the waiting run's start does nothing and prints nothing" \
		[ ! -s "$c/rec/c2.out" ]
	expect "M06-AC-3: ... and calls no podman" nolog
	expect "M06-AC-3: ... and removes no folder (buildah-later stays)" [ -d "$c/build/buildah-later" ]
	expect "M06-AC-3: ... and changes no record" [ "$(cksum <"$L")" = "$H_BEFORE" ]
	endsess "$SESSPID"
	clearlog
	hk c3 "$((BASE + 600))"
	expect "M06-AC-3: once the session is gone, the call 600 s after the waiting run's start runs the image step" \
		grep -qx 'image prune --force' "$P"
	expect "M06-AC-3: ... and its folder step (buildah-later removed)" [ ! -e "$c/build/buildah-later" ]
	expect "M06-AC-3: ... and that run is the period's complete run" jc "$L" complete start "$((BASE + 600))"
	expect "M06-AC-3: ... and it is complete" jc "$L" complete complete true
}

case_process() {
	have "M06-AC-3 housekeep: a podman or buildah process" || return 0
	for n in podman buildah; do
		newcase "C4-$n"
		setfree "$KIB_4GB"
		mkfolder buildah-old1 $((2 * DAY))
		mkproc 4242 "$n"
		clearlog
		hk c4 "$BASE"
		expect "M06-AC-3: a $n process: calls no podman" nolog
		expect "M06-AC-3: a $n process: removes nothing (buildah-old1 stays)" [ -d "$c/build/buildah-old1" ]
		expect "M06-AC-3: a $n process: prints one line naming the process" oneline_has "$c/rec/c4.out" "$n"
		expect "M06-AC-3: a $n process: the run is recorded as not complete" jc "$L" latest complete false
		expect "M06-AC-3: a $n process: the run does not count as the period's run" jc "$L" complete notstart "$BASE"
		rm -rf "$c/proc/4242"
		clearlog
		hk c4b "$((BASE + 600))"
		expect "M06-AC-3: a $n process gone: the next call 600 s after that run's start runs the image step" \
			grep -qx 'image prune --force' "$P"
		expect "M06-AC-3: a $n process gone: and its folder step (buildah-old1 removed)" [ ! -e "$c/build/buildah-old1" ]
		expect "M06-AC-3: a $n process gone: that run is the period's complete run" jc "$L" complete start "$((BASE + 600))"
	done
}

case_after_image() {
	have "M06-AC-3 housekeep: a process after the image step" || return 0
	newcase C7
	setfree "$KIB_4GB"
	echo "4343 buildah" >"$c/podman/rmi.proc"
	mkfolder buildah-old1 $((2 * DAY))
	hk c7 "$BASE"
	expect "M06-AC-3: a process that appears after the image step: no folder is removed" [ -d "$c/build/buildah-old1" ]
	expect "M06-AC-3: ... housekeeping.json still lists the removed pullable image" jc "$L" latest under remov "$PULL_ID"
	expect "M06-AC-3: ... and the pruned dangling image" jc "$L" latest under remov "$DANG_ID"
	expect "M06-AC-3: ... the run is marked not complete" jc "$L" latest complete false
	expect "M06-AC-3: ... and does not count as the period's run" jc "$L" complete notstart "$BASE"
	expect "M06-AC-3: ... and the run is the last one that removed something" jc "$L" removed start "$BASE"
}

case_record() {
	have "M06-AC-3 housekeep: the record across runs" || return 0
	newcase C8
	mkfolder buildah-c0 $((2 * DAY))
	hk r0 "$BASE"
	expect "M06-AC-3: the first run (no session, no process) is complete" jc "$L" latest complete true
	mksession repo N3
	T2=$((BASE + 3600))
	setfree "$KIB_4GB"
	dk check --state-root "$ST" --now "$T2" >/dev/null 2>&1
	mkfolder buildah-a $((2 * DAY))
	hk r1 "$((T2 + 10))"
	expect "M06-AC-3: a hold engaged after that complete run makes a run due; with the session it removes buildah-a" \
		[ ! -e "$c/build/buildah-a" ]
	expect "M06-AC-3: that run is not complete" jc "$L" latest complete false
	hk r2 "$((T2 + 610))"
	expect "M06-AC-3: a second run 600 s later (session still live) removes no folder" \
		jc "$L" latest notunder remov "$c/build"
	expect "M06-AC-3: after both, the latest run is the second" jc "$L" latest start "$((T2 + 610))"
	expect "M06-AC-3: ... the last run that removed something is still the first (buildah-a in it)" \
		jc "$L" removed under remov "$c/build/buildah-a"
	expect "M06-AC-3: ... and that run's start is the first run's start" jc "$L" removed start "$((T2 + 10))"
	expect "M06-AC-3: ... and the last complete run is the one made before the session" jc "$L" complete start "$BASE"
	endsess "$SESSPID"
	setfree "$KIB_10GB"
	dk check --state-root "$ST" --now "$((BASE + 86000))" >/dev/null 2>&1
	mkfolder buildah-d $((2 * DAY))
	clearlog
	H_BEFORE=$(cksum <"$L")
	hk r3 "$((BASE + 86000))"
	expect "M06-AC-3: hold released, session gone: a run within the complete run's period does nothing" [ ! -s "$c/rec/r3.out" ]
	expect "M06-AC-3: ... and calls no podman" nolog
	expect "M06-AC-3: ... and changes no record" [ "$(cksum <"$L")" = "$H_BEFORE" ]
	hk r4 "$((BASE + 86410))"
	expect "M06-AC-3: a run past that period (within the waiting runs' period) runs" \
		jc "$L" complete start "$((BASE + 86410))"
	expect "M06-AC-3: ... its image step runs" grep -qx 'image prune --force' "$P"
	expect "M06-AC-3: ... and its folder step (buildah-d removed)" [ ! -e "$c/build/buildah-d" ]
}

case_period() {
	have "M06-AC-3 housekeep: the period and the hold" || return 0
	newcase C9a
	hk p0 "$BASE"
	mkfolder buildah-k1 $((2 * DAY))
	clearlog
	H_BEFORE=$(cksum <"$L")
	hk p1 "$((BASE + 3600))"
	expect "M06-AC-3: a second housekeep within the period of the last complete run's start does nothing, prints nothing" \
		[ ! -s "$c/rec/p1.out" ]
	expect "M06-AC-3: ... calls no podman" nolog
	expect "M06-AC-3: ... removes no folder (buildah-k1 stays)" [ -d "$c/build/buildah-k1" ]
	expect "M06-AC-3: ... and changes no record" [ "$(cksum <"$L")" = "$H_BEFORE" ]
	hk p2 "$((BASE + DAY + 1))"
	expect "M06-AC-3: one with a --now past the period runs (complete at that --now)" \
		jc "$L" complete start "$((BASE + DAY + 1))"
	expect "M06-AC-3: ... and removes buildah-k1" [ ! -e "$c/build/buildah-k1" ]

	newcase C9b
	hk q0 "$BASE"
	setfree "$KIB_4GB"
	dk check --state-root "$ST" --now "$((BASE + 3600))" >/dev/null 2>&1
	hk q1 "$((BASE + 3700))"
	expect "M06-AC-3: a hold engaged after the complete run's start makes a run within the period due: it runs" \
		jc "$L" complete start "$((BASE + 3700))"
	clearlog
	hk q2 "$((BASE + 3800))"
	expect "M06-AC-3: one more within the period during the same hold does nothing" [ ! -s "$c/rec/q2.out" ]
	expect "M06-AC-3: ... and calls no podman" nolog

	newcase C9d
	SCHED_HOUSEKEEP_EVERY=100
	export SCHED_HOUSEKEEP_EVERY
	hk d0 "$BASE"
	hk d1 "$((BASE + 50))"
	expect "M06-AC-3: SCHED_HOUSEKEEP_EVERY=100: a run 50 s after the complete run's start does nothing" [ ! -s "$c/rec/d1.out" ]
	hk d2 "$((BASE + 100))"
	expect "M06-AC-3: SCHED_HOUSEKEEP_EVERY=100: a run 100 s after the complete run's start runs" \
		jc "$L" complete start "$((BASE + 100))"
}

case_two_at_once() {
	have "M06-AC-3 housekeep: two runs at once" || return 0
	newcase C10
	touch "$c/podman/prune.wait"
	mkfolder buildah-k2 $((2 * DAY))
	dk housekeep --state-root "$ST" --now "$BASE" --proc "$c/proc" >"$c/rec/k1.out" 2>"$c/rec/k1.err" &
	K1=$!
	wait_file 20 "$c/podman/prune.started"
	hk k2 "$BASE"
	expect "M06-AC-3: two started at once: the second sees the lock, prints nothing and exits 0" \
		second_quiet_ok
	touch "$c/podman/release"
	wait "$K1"
	expect "M06-AC-3: two started at once carry out the steps once: one prune" \
		[ "$(grep -c '^image prune --force' "$P")" = 1 ]
	expect "M06-AC-3: ... and the run recorded is the first one (its start is --now)" jc "$L" latest start "$BASE"
	expect "M06-AC-3: ... and it is complete" jc "$L" latest complete true
}

# second_quiet_ok: the second run of case_two_at_once printed nothing and exited 0
second_quiet_ok() { [ ! -s "$c/rec/k2.out" ] && [ "$(cat "$c/rec/k2.rc")" = 0 ]; }

# A session that appears between two rmi ends the image step (the count is read again before each rmi)
case_late_session() {
	have "M06-AC-3 housekeep: a session that appears during the image step" || return 0
	newcase C11
	setfree "$KIB_4GB"
	images_two "$c/podman/images.json"
	touch "$c/podman/rmi.session"
	mkfolder buildah-old1 $((2 * DAY))
	hk c11 "$BASE"
	expect "M06-AC-3: a session that appears after the first rmi: no second rmi" \
		[ "$(grep -c '^rmi ' "$P")" = 1 ]
	expect "M06-AC-3: ... the second pullable image is still in the image list" grep -q "$PULL2_ID" "$c/podman/images.json"
	expect "M06-AC-3: ... the folder step still runs (buildah-old1 removed)" [ ! -e "$c/build/buildah-old1" ]
	kill_own "$m" "$m"/pid.*
}

case_open
case_hold
case_hold_keeps
case_boundary
case_zero_threshold
case_df_failures
case_main
case_refused
case_unshare
case_both_fail
case_build_tmp
case_no_podman
case_prune_fails
case_list_fails
case_session
case_process
case_after_image
case_record
case_period
case_two_at_once
case_late_session

[ "$fails" -eq 0 ] || { echo "$fails failure(s)"; exit 1; }
echo "all passed"
