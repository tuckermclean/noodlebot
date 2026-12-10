#!/usr/bin/env python3
"""The free-disk check and its hold, and the housekeeping run (M06): the loops keep the runtime root's disk in hand.

  disk.py check     --state-root DIR [--now EPOCH] [--df-timeout S]
  disk.py housekeep --state-root DIR [--now EPOCH] [--proc DIR]

DIR is the runtime root's state folder; the filesystem read is the runtime root's (DIR's parent). Each record is
replaced by writing a new file beside it and renaming that over it.

check: runs df -Pk on the runtime root with a timeout of --df-timeout seconds (default 30) and writes DIR/disk.json
(path, size, free, threshold, hold, reason, time, and since: the time the hold engaged, kept while it goes on). It
prints "open: <free> free" or "hold: <reason>". The threshold is SCHED_DISK_MIN_GB (default 5, GB of 10^9 bytes; 0 never
holds). A df that fails, prints nothing readable or outlasts the timeout is one stderr line and exit 1, with the free
space unknown (null) and no hold in disk.json.

housekeep: takes DIR/housekeeping.lock without waiting (taken: exit 0, nothing printed). A run is due when the last
complete run started SCHED_HOUSEKEEP_EVERY seconds (default 86400) or more before now, or when disk.json holds and the
hold engaged after that start; a run that was not complete is not tried again before 600 s past its start. Right before
each step, a process whose command name is podman or buildah (in --proc, default /proc) stops the run with one line.
The image step runs only with no session under the runtime root (turn.py count, read again before each rmi): podman
image prune --force, podman images --format json, then podman rmi <id> for each unused image with a digest outside
localhost/. The folder step removes the buildah* folders of SCHED_BUILD_TMP (unset, empty or relative: /var/tmp) last
modified more than a day before now: rm -rf, then podman unshare rm -rf where that leaves them. DIR/housekeeping.json
keeps latest, complete (the period's base) and removed (the last run that removed something). It prints one summary
line, starting "housekeeping:".
"""
import argparse
import errno
import fcntl
import json
import math
import os
import re
import shutil
import subprocess
import sys
import time

DAY = 86400
RETRY = 600
DEFAULT_GB = 5.0
DEFAULT_EVERY = 86400.0
DF_TIMEOUT = 30.0
BUILD_DEFAULT = "/var/tmp"
BUSY = ("podman", "buildah")
COUNT_REPO = "housekeeping"  # turn.py count reads the whole machine; its --repo is required and not used by count


class Fail(Exception):
    """A failure that the command reports as one stderr line."""


def one_line(text):
    return " ".join(str(text).split())


def num(v):
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return False
    return isinstance(v, int) or math.isfinite(v)


def strings(v):
    return [x for x in v if isinstance(x, str)] if isinstance(v, list) else []


def fmt(x):
    """A number for the lines: 5 -> "5", 0.5 -> "0.5"."""
    return ("%.2f" % x).rstrip("0").rstrip(".") or "0"


def gb(b):
    return "%.2f GB" % (b / 1e9)


def nword(n, word):
    return "%d %s%s" % (n, word, "" if n == 1 else "s")


def clock(now):
    return time.time() if now is None else now


def env_number(name, default):
    raw = os.environ.get(name, "")
    if raw.strip() == "":
        return default
    try:
        return float(raw)
    except ValueError:
        raise Fail("%s is not a number: %s" % (name, one_line(raw)))


def min_gb():
    v = env_number("SCHED_DISK_MIN_GB", DEFAULT_GB)
    if not (math.isfinite(v) and v >= 0):
        raise Fail("SCHED_DISK_MIN_GB must be a number of GB, 0 or more")
    return v


def every_seconds():
    v = env_number("SCHED_HOUSEKEEP_EVERY", DEFAULT_EVERY)
    if not (math.isfinite(v) and v > 0):
        raise Fail("SCHED_HOUSEKEEP_EVERY must be a number of seconds above 0")
    return v


def build_folder():
    raw = os.environ.get("SCHED_BUILD_TMP", "")
    return raw if os.path.isabs(raw) else BUILD_DEFAULT


def read_json(path):
    """The JSON object in PATH, or None when there is no readable one."""
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError):
        return None
    return doc if isinstance(doc, dict) else None


def write_json(path, doc):
    """DOC replaces PATH: a new file is written beside it and renamed over it."""
    tmp = "%s.%d.tmp" % (path, os.getpid())
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(doc, f, indent=1, sort_keys=True)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def df_free(root, timeout):
    """(size, free) in bytes of the filesystem of ROOT, from df -Pk; Fail with the reason when it cannot be read."""
    try:
        r = subprocess.run(["df", "-Pk", root], stdin=subprocess.DEVNULL, capture_output=True, text=True,
                           errors="replace", timeout=timeout)
    except subprocess.TimeoutExpired:
        raise Fail("df did not answer within %s s for %s" % (fmt(timeout), root))
    except OSError as e:
        raise Fail("df cannot run: %s" % one_line(e))
    if r.returncode != 0:
        raise Fail("df failed for %s: %s" % (root, one_line(r.stderr or r.stdout or "exit %d" % r.returncode)))
    rows = [x for x in r.stdout.splitlines() if x.strip()]
    cols = rows[-1].split(None, 5) if rows else []
    if len(cols) < 6 or not (cols[1].isdigit() and cols[3].isdigit()):
        raise Fail("df printed no free space for %s" % root)
    return int(cols[1]) * 1024, int(cols[3]) * 1024


def free_or_none(root):
    try:
        return df_free(root, DF_TIMEOUT)[1]
    except Fail:
        return None


def check(args):
    state = os.path.abspath(args.state_root)
    root = os.path.dirname(state)
    if not (math.isfinite(args.df_timeout) and args.df_timeout > 0):
        raise Fail("--df-timeout must be a number of seconds above 0")
    gb_min = min_gb()
    threshold = int(round(gb_min * 1e9))
    now = int(clock(args.now))
    os.makedirs(state, exist_ok=True)
    path = os.path.join(state, "disk.json")
    prev = read_json(path) or {}
    try:
        size, free = df_free(root, args.df_timeout)
    except Fail as e:
        write_json(path, {"path": root, "size": None, "free": None, "threshold": threshold, "hold": False,
                          "reason": None, "time": now, "since": None, "error": str(e)})
        raise
    hold = threshold > 0 and free < threshold
    reason = None
    since = None
    if hold:
        reason = "%s free on %s, below %s GB" % (gb(free), root, fmt(gb_min))
        since = prev.get("since") if prev.get("hold") is True and num(prev.get("since")) else now
    write_json(path, {"path": root, "size": size, "free": free, "threshold": threshold, "hold": hold,
                      "reason": reason, "time": now, "since": since})
    print("hold: " + reason if hold else ("open: %s free" % gb(free)))
    return 0


def take_lock(state):
    """An open file holding DIR/housekeeping.lock, or None when another run holds it (taken without waiting)."""
    f = open(os.path.join(state, "housekeeping.lock"), "a")
    try:
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError as e:
        f.close()
        if e.errno in (errno.EAGAIN, errno.EACCES):
            return None
        raise
    return f


def sessions(root, now):
    """The sessions running under ROOT as turn.py count gives them (S13's machine count, pending starts included)."""
    turn = os.path.join(os.path.dirname(os.path.abspath(__file__)), "turn.py")
    try:
        r = subprocess.run([sys.executable, "-I", turn, "count", "--root", root, "--repo", COUNT_REPO,
                            "--now", "%.3f" % now], stdin=subprocess.DEVNULL, capture_output=True, text=True,
                           errors="replace")
    except OSError as e:
        raise Fail("turn.py count cannot run: %s" % one_line(e))
    m = re.match(r"\s*(\d+) of ", r.stdout) if r.returncode == 0 else None
    if m is None:
        raise Fail("turn.py count failed: %s" % one_line(r.stderr or r.stdout or "exit %d" % r.returncode))
    return int(m.group(1))


def session_note(root, now):
    """None when no session runs under ROOT, else the note that the image step waits."""
    try:
        n = sessions(root, now)
    except Fail as e:
        return "%s; the image step waits" % str(e)
    if n:
        return "%s running under the runtime root, the image step waits" % nword(n, "session")
    return None


def podman(args):
    """(exit status, stdout, stderr) of podman with ARGS; status 127 when podman cannot run."""
    try:
        r = subprocess.run(["podman"] + args, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                           errors="replace")
    except OSError as e:
        return 127, "", str(e)
    return r.returncode, r.stdout, r.stderr


def process_wait(proc, then):
    """A note naming a process whose command name is podman or buildah (its folder in PROC), else None."""
    try:
        pids = sorted(os.listdir(proc))
    except OSError as e:
        return "cannot read the process list %s (%s), %s" % (proc, one_line(e), then)
    for pid in pids:
        if not pid.isdigit():
            continue
        try:
            with open(os.path.join(proc, pid, "comm"), encoding="utf-8", errors="replace") as f:
                comm = f.read().strip()
        except OSError:
            continue  # the process has ended
        if comm in BUSY:
            return "%s process %s runs, %s" % (comm, pid, then)
    return None


def pullable(digests):
    """True when a digest names an image at a registry other than localhost/, so that it can be pulled back."""
    for d in digests:
        repo, sep, _ = d.partition("@")
        if sep and "/" in repo and not repo.startswith("localhost/") and not re.search(r"[<>\s]", repo):
            return True
    return False


def image_entry(img):
    names = []
    for key in ("Names", "RepoTags"):
        for n in strings(img.get(key)):
            if n not in names:
                names.append(n)
    size = img.get("Size")
    return {"id": img["Id"], "names": names, "digests": strings(img.get("RepoDigests")),
            "size": size if num(size) else None}


def size_of(entry):
    return entry["size"] if num(entry.get("size")) else 0


def image_step(run, root, now, notes):
    """The image step: True when it ran to its end. A refused rmi is a skip, recorded with podman's reason."""
    if shutil.which("podman") is None:
        notes.append("no podman on PATH, the image step is skipped")
        return False
    wait = session_note(root, now)
    if wait:
        notes.append(wait)
        return False
    rc, out, err = podman(["image", "prune", "--force"])
    for line in out.splitlines():  # the ids prune removed: one per line, maybe after a "Deleted:" or "sha256:"
        token = line.split()[-1] if line.split() else ""
        token = token[len("sha256:"):] if token.startswith("sha256:") else token
        if re.fullmatch(r"[0-9a-f]{12,64}", token):
            run["removed"].append({"id": token})
    if rc != 0:
        notes.append("podman image prune --force failed: %s" % one_line(err or out or "exit %d" % rc))
        return False
    rc, out, err = podman(["images", "--format", "json"])
    if rc != 0:
        notes.append("podman images --format json failed: %s" % one_line(err or "exit %d" % rc))
        return False
    try:
        imgs = json.loads(out)
    except ValueError:
        imgs = None
    if not isinstance(imgs, list):
        notes.append("podman images --format json printed no image list")
        return False
    for img in imgs:
        if not isinstance(img, dict) or not isinstance(img.get("Id"), str) or not img["Id"]:
            continue
        c = img.get("Containers")
        if not (isinstance(c, int) and not isinstance(c, bool) and c == 0):
            continue  # in use, or not known: neither removed nor kept
        entry = image_entry(img)
        if not pullable(entry["digests"]):
            entry["why"] = "built here, no digest outside localhost/: kept"
            run["kept"].append(entry)
            continue
        wait = session_note(root, now)
        if wait:
            notes.append("a session started, the image step stops (%s)" % wait)
            return False
        rc, out, err = podman(["rmi", entry["id"]])
        if rc == 0:
            run["removed"].append(entry)
        else:
            entry["why"] = one_line(err or out or "exit %d" % rc)
            run["skipped"].append(entry)
    return True


def remove_folder(path):
    """(True, "") when PATH is gone after rm -rf or podman unshare rm -rf, else (False, why)."""
    try:
        subprocess.run(["rm", "-rf", path], stdin=subprocess.DEVNULL, capture_output=True)
    except OSError:
        pass  # no rm: podman unshare is tried
    if not os.path.lexists(path):
        return True, ""
    rc, out, err = podman(["unshare", "rm", "-rf", path])
    if not os.path.lexists(path):
        return True, ""
    return False, one_line(err or out or "exit %d" % rc)


def folder_step(run, build, now, notes):
    """The folder step: the buildah* folders of BUILD last modified more than a day before NOW. True when it ran."""
    try:
        with os.scandir(build) as it:
            entries = sorted(it, key=lambda e: e.name)
    except FileNotFoundError:
        return True
    except OSError as e:
        notes.append("cannot read the build folder %s (%s), the folder step is skipped" % (build, one_line(e)))
        return False
    uid = os.getuid()
    for e in entries:
        if not e.name.startswith("buildah") or e.is_symlink() or not e.is_dir(follow_symlinks=False):
            continue
        try:
            st = e.stat(follow_symlinks=False)
        except OSError:
            continue  # it has gone
        if st.st_uid != uid or now - st.st_mtime <= DAY:
            continue
        path = os.path.join(build, e.name)
        ok, why = remove_folder(path)
        if ok:
            run["removed_folders"].append(path)
        else:
            run["failed"].append({"path": path, "why": why})
    return True


def summary(run, notes):
    """The run's one summary line: what it removed and kept, the space, and what waits, was skipped or failed."""
    parts = []
    removed = []
    if run["removed"]:
        removed.append(nword(len(run["removed"]), "image"))
    if run["removed_folders"]:
        removed.append(nword(len(run["removed_folders"]), "folder"))
    if removed or not notes:
        parts.append("removed " + " and ".join(removed) if removed else "nothing to remove")
        if run["kept"]:
            parts.append("kept %s built here, %s" % (nword(len(run["kept"]), "image"),
                                                     gb(sum(size_of(e) for e in run["kept"]))))
        if removed and run["free_before"] is not None and run["free_after"] is not None:
            parts.append("free %s -> %s" % (gb(run["free_before"]), gb(run["free_after"])))
    parts.extend(notes)
    if run["skipped"]:
        parts.append("skipped %s: %s" % (nword(len(run["skipped"]), "image"),
                                         "; ".join("%s (%s)" % (e["id"][:12], e["why"]) for e in run["skipped"])))
    if run["failed"]:
        parts.append("%s could not be removed: %s" % (nword(len(run["failed"]), "folder"),
                                                      ", ".join(f["path"] for f in run["failed"])))
    return one_line("housekeeping: " + "; ".join(one_line(p) for p in parts))


def keep(rec, key):
    v = rec.get(key)
    return v if isinstance(v, dict) else None


def housekeep(args):
    state = os.path.abspath(args.state_root)
    root = os.path.dirname(state)
    every = every_seconds()
    build = build_folder()
    os.makedirs(state, exist_ok=True)
    lock = take_lock(state)
    if lock is None:
        return 0
    now = int(clock(args.now))
    path = os.path.join(state, "housekeeping.json")
    rec = read_json(path) or {}
    disk = read_json(os.path.join(state, "disk.json")) or {}
    complete = keep(rec, "complete")
    latest = keep(rec, "latest")
    base = complete["start"] if complete and num(complete.get("start")) else None
    if latest and latest.get("complete") is False and num(latest.get("start")) and now < latest["start"] + RETRY:
        return 0
    since = disk.get("since") if disk.get("hold") is True and num(disk.get("since")) else None
    due = base is None or now - base >= every or (since is not None and since > base)
    if not due:
        return 0
    run = {"start": now, "build": build, "complete": False, "free_before": free_or_none(root), "free_after": None,
           "removed": [], "removed_folders": [], "kept": [], "skipped": [], "failed": [], "notes": []}
    notes = run["notes"]
    image_ok = folder_ok = False
    wait = process_wait(args.proc, "the run stops")
    if wait:
        notes.append(wait)
    else:
        image_ok = image_step(run, root, now, notes)
        wait = process_wait(args.proc, "the folder step waits")
        if wait:
            notes.append(wait)
        else:
            folder_ok = folder_step(run, build, now, notes)
    run["complete"] = image_ok and folder_ok
    run["end"] = int(clock(args.now))
    run["free_after"] = free_or_none(root)
    removed_any = bool(run["removed"] or run["removed_folders"])
    write_json(path, {"latest": run,
                      "complete": run if run["complete"] else keep(rec, "complete"),
                      "removed": run if removed_any else keep(rec, "removed")})
    print(summary(run, notes))
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(prog="disk.py")
    sub = p.add_subparsers(dest="command", required=True)
    c = sub.add_parser("check", help="read the free disk of the runtime root and write disk.json")
    c.add_argument("--state-root", required=True)
    c.add_argument("--now", type=float)
    c.add_argument("--df-timeout", type=float, default=DF_TIMEOUT)
    h = sub.add_parser("housekeep", help="run the housekeeping steps when one is due")
    h.add_argument("--state-root", required=True)
    h.add_argument("--now", type=float)
    h.add_argument("--proc", default="/proc")
    args = p.parse_args(argv)
    try:
        return check(args) if args.command == "check" else housekeep(args)
    except Exception as e:  # one line on stderr, never a traceback
        print("disk.py: %s" % one_line(e), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
