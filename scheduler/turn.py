#!/usr/bin/env python3
"""The machine-wide queue of session starts: one start per gap, in a fixed order (S07).

  turn.py list|ask|giveback|took|place|count --root DATA --repo NAME [--tick S] [--gap S] [--starve S] [--now EPOCH] [KEY]

Every loop of the machine keeps its waiting units in DATA/state/NAME/waiting.json and shares the start
record DATA/state/starts.json. All reads and writes happen under an exclusive flock on
DATA/state/starts.lock, and files are replaced atomically, so two loops asking at once get one turn.

  list      read this loop's waiting units on stdin, one "<key> <kind> <size> <since-epoch>" per line
            (kind: triage|update|followup|resumed|adopt|review|fresh; size: S|M|L|-), store them with --tick, and
            clear this loop's give-backs. Lines that do not have four fields or a numeric since are ignored.
            A since that is a number but not finite (inf, nan) is an error: list exits 1 and removes this
            loop's waiting list, so the loop is left out (an ask from it gets no turn) until its next good list.
  ask       give this loop a turn when the gap has passed since the last start and the first unit of the
            merged order of all live loops is this loop's. It records the start and prints
            "<key>\\tturn: <kind or Size>, waited <H>h<MM>m, [first by the starvation limit, ]ahead of <units>";
            otherwise it prints nothing. Exit 0 either way.
  giveback  the start of KEY failed: restore the previous start record and leave KEY out of this loop's
            order until its next list.

  took      KEY was started without a turn (a released node): record its start like a granted ask, whatever the
            gap and the order, so a giveback of KEY restores the previous record. No KEY is an error.
            A previous record more than the gap in the future is dropped, as ask does.
  count     read-only: prints "<n> of <N> sessions running on the machine" (N is SCHED_MACHINE_MAX, 0 when it is
            not set), as ask and took count them. It creates nothing and writes nothing, as place.

The machine budget SCHED_MACHINE_MAX (a positive number; unset, empty, 0 or anything else: no budget): ask and took,
under the same lock as the start record, count the sessions running on the machine. A session is a
DATA/state/*/{node,issue,pr,adopt,review}/*/session.pid whose pid is a live process with run-session.sh in its command line
(any repository); the last start in starts.json counts as one more while it is within the gap and its unit has no
session.pid yet (the session is about to start); so does every earlier start of the prev chain still within the
gap (so a granted start counts as pending only with a gap above 0; a --gap or SCHED_START_GAP of 0 turns it off).
A resumed unit whose own folder holds a live session does not count that session. While the first unit is held
by the budget, the first resumed unit in the order with such a session takes the turn (its loop's ask grants it,
every other loop's ask grants nothing); the held unit keeps first place for the next free slot. With a budget
set, the prev chain kept in starts.json is pruned to the gap, so that a giveback restores the previous record with
its chain; with none, starts.json keeps one previous start, as before. With the count at or over the budget, ask
prints nothing and records nothing (exit 0); took records nothing, prints "<n> of <N> sessions running on the
machine" on stderr and exits 3.

  place     read-only: how far KEY is from a turn. KEY is looked up in this loop's list (--repo may be
            OWNER/NAME; the part after the last "/" is the folder). Prints
            "<N> ahead, waited <H>h<MM>m, gap passed|gap not passed", N being the units before KEY in the
            order ask uses (live loops only, given-back units not counted), or "not waiting" when KEY is not in
            this loop's live list (unless --kind K [--size S] is given: KEY is then placed as a unit of that
            kind appended to the list with wait 0, in memory only), was given back (until the next list), or there is no state folder. It creates nothing and writes nothing (a shared flock on starts.lock when
            that exists), so it works on a read-only state folder.

Order: units that waited more than the starvation limit (--starve, SCHED_STARVE, 21600 s) first, the
longest waiting first; then triage/update/followup/resumed/adopt/review; then fresh S, M, L (no Size counts as L);
within a group the longest waiting first; ties by repository name, then the loop's own order.
The gap is --gap, else SCHED_START_GAP, else the largest tick among the live loops. A loop is live when
its state/NAME/heartbeat is less than three of its ticks old; stale loops and loops with a missing or
malformed waiting.json are left out. A missing or malformed starts.json means no start yet.
Exits 1 with a message on stderr on an error.
"""
import argparse
import fcntl
import glob
import json
import math
import os
import sys
import time

SMALL = ("triage", "update", "followup", "resumed", "adopt", "review")
GROUP = {"S": 1, "M": 2, "L": 3}


def num(x):
    try:
        return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
    except OverflowError:  # a JSON integer too big for a float
        return False


def env_num(name, default):
    """The number in the environment variable (inf allowed), or the default when it is unset, empty, not a number or nan."""
    try:
        v = float(os.environ.get(name) or "x")
    except ValueError:
        return default
    return default if math.isnan(v) else v


def read_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def write_json(path, data):
    tmp = "%s.%d.tmp" % (path, os.getpid())
    with open(tmp, "w") as f:
        json.dump(data, f)
        f.write("\n")
    os.replace(tmp, path)


def valid_list(d):
    def text(x):
        return isinstance(x, str)
    return (isinstance(d, dict) and num(d.get("tick")) and d["tick"] > 0 and isinstance(d.get("units"), list)
            and all(isinstance(u, dict) and num(u.get("since")) and text(u.get("key"))
                    and text(u.get("kind")) and text(u.get("size")) for u in d["units"])
            and isinstance(d.get("gaveback", []), list) and all(text(k) for k in d.get("gaveback", [])))


def valid_start(d):
    return isinstance(d, dict) and num(d.get("time"))


def parse_units(text):
    units = []
    for line in text.splitlines():
        f = line.split()
        if len(f) != 4:
            continue
        try:
            since = float(f[3])
        except ValueError:
            continue
        if not math.isfinite(since):
            raise ValueError("unit %s: since %s is not finite" % (f[0], f[3]))
        units.append({"key": f[0], "kind": f[1], "size": f[2], "since": since})
    return units


def live_lists(state, now):
    """{repo: waiting list} of the live loops."""
    out = {}
    for repo in sorted(os.listdir(state)):
        d = read_json(os.path.join(state, repo, "waiting.json"))
        hb = read_json(os.path.join(state, repo, "heartbeat"))
        if valid_list(d) and num(hb) and now - hb < 3 * d["tick"]:
            out[repo] = d
    return out


def label(u):
    return u["kind"] if u["kind"] in SMALL else (u["size"] if u["size"] in GROUP else "L")


def order(lists, now, starve):
    """The merged order: [(unit, repo, starved, gaveback)]."""
    rows = []
    for repo, d in lists.items():
        skip = d.get("gaveback", [])
        for i, u in enumerate(d["units"]):
            wait = now - u["since"]
            starved = wait > starve
            group = 0 if u["kind"] in SMALL else GROUP.get(u["size"], 3)
            rows.append(((0 if starved else 1, -wait, 0 if starved else group, repo, i), u, repo, starved,
                         u["key"] in skip))
    # starved units compare by wait alone; the rest by group, then wait
    rows.sort(key=lambda r: (r[0][0], r[0][2], r[0][1], r[0][3], r[0][4]))
    return [(u, repo, starved, given) for _, u, repo, starved, given in rows]


def hm(secs):
    m = int(max(secs, 0) // 60)
    return "%dh%02dm" % (m // 60, m % 60)


def start_gap(lists, args):
    gap = args.gap
    if gap is None:
        gap = env_num("SCHED_START_GAP", None)
    if gap is None or not math.isfinite(gap):
        gap = max(d["tick"] for d in lists.values()) if lists else 0.0
    return gap


def ask(state, repo, now, args):
    lists = live_lists(state, now)
    if repo not in lists:
        return None
    gap = start_gap(lists, args)
    starve = args.starve
    if starve is None:
        starve = env_num("SCHED_STARVE", 21600.0)
    spath = os.path.join(state, "starts.json")
    last = read_json(spath)
    if not valid_start(last):
        last = None
    if last is not None and last["time"] > now + gap:
        last = None  # a start far in the future is a bad record (clock step, junk): no start yet
    if last is not None and now - last["time"] < gap:
        return None
    everyone = order(lists, now, starve)
    queue = [r for r in everyone if not r[3]]  # given-back units wait but get no turn
    if not queue:
        return None
    pick = queue[0]
    own = own_session(state, pick)
    if full(state, now, gap, own):
        # the first unit is held by the budget: the first resumed unit holding its own live session takes the turn
        pick = next((r for r in queue if own_session(state, r)), None)
        if pick is None:
            return None
        own = own_session(state, pick)
        if full(state, now, gap, own):
            return None
    if pick[1] != repo:
        return None
    u, _, starved, _ = pick
    wait = now - u["since"]
    ahead = ["%s" % x["key"] if r == repo else "%s/%s" % (r, x["key"])
             for x, r, _, _ in everyone if x is not u and now - x["since"] > wait]
    text = "turn: %s, waited %s" % (label(u), hm(wait))
    if starved:
        text += ", first by the starvation limit"
    if ahead:
        text += ", ahead of " + ", ".join(ahead[:3]) + (", +%d more" % (len(ahead) - 3) if len(ahead) > 3 else "")
    prev = prev_record(last, now, gap)
    write_json(spath, {"time": now, "repo": repo, "unit": u["key"], "prev": prev})
    return "%s\t%s" % (u["key"], text)


def place(state, repo, now, key, args, kind=None, size="-"):
    try:
        lists = live_lists(state, now)
    except OSError:
        return "not waiting"  # no state folder (read-only: nothing is created)
    d = lists.get(repo)
    if d is None or key in d.get("gaveback", []):
        return "not waiting"  # a given-back key gets no turn from ask, so it is not waiting
    if not any(u["key"] == key for u in d["units"]):
        if kind is None:
            return "not waiting"
        # as if it were listed now: appended to this loop's list (in memory only), waited 0
        d = dict(d, units=d["units"] + [{"key": key, "kind": kind, "size": size, "since": now}])
        lists = dict(lists, **{repo: d})
    gap = start_gap(lists, args)
    starve = args.starve
    if starve is None:
        starve = env_num("SCHED_STARVE", 21600.0)
    last = read_json(os.path.join(state, "starts.json"))
    if not valid_start(last) or last["time"] > now + gap:
        last = None  # no start yet, or a bad record as in ask
    passed = last is None or now - last["time"] >= gap
    queue = [r for r in order(lists, now, starve) if not r[3]]  # ask gives given-back units no turn
    ahead = 0
    for u, r, _, _ in queue:
        if r == repo and u["key"] == key:
            break
        ahead += 1
    wait = max(now - x["since"] for x in d["units"] if x["key"] == key)
    return "%d ahead, waited %s, gap %s" % (ahead, hm(wait), "passed" if passed else "not passed")


def machine_max():
    """SCHED_MACHINE_MAX as a positive finite number, else None (no budget)."""
    v = env_num("SCHED_MACHINE_MAX", None)
    return v if v is not None and math.isfinite(v) and v > 0 else None


def prev_record(last, now, gap):
    """LAST as the prev of a new start: with a machine budget its pruned chain, without one only LAST itself."""
    if machine_max() is None:
        return {k: v for k, v in last.items() if k != "prev"} if valid_start(last) else None
    return keep_chain(last, now, gap)


def keep_chain(last, now, gap):
    """LAST as a previous record: its own prev is kept while it is a start within the gap (they may still be pending)."""
    if not valid_start(last):
        return None
    rec = {k: v for k, v in last.items() if k != "prev"}
    p = last.get("prev")
    if valid_start(p) and p["time"] <= now + gap and now - p["time"] < gap:
        rec["prev"] = keep_chain(p, now, gap)
    return rec


def fmt_n(x):
    return "%d" % x if x == int(x) else "%g" % x


def unit_dir(key):
    """KEY -> (kind folder, name): ID node/ID, #N issue/N, PR#N pr/N, adopt-K adopt/K, review/N review/N."""
    if key.startswith("PR#"):
        return ("pr", key[3:])
    if key.startswith("#"):
        return ("issue", key[1:])
    if key.startswith("adopt-"):
        return ("adopt", key[6:])
    if key.startswith("review/"):
        return ("review", key[7:])
    return ("node", key)


def live_session(path):
    """True when the session.pid at PATH names a live process with run-session.sh in its command line."""
    try:
        with open(path) as f:
            pid = int(f.read().strip())
        with open("/proc/%d/cmdline" % pid, "rb") as f:
            return pid > 0 and b"run-session.sh" in f.read()
    except (OSError, ValueError, OverflowError):
        return False  # junk, a dead process, an unreadable entry: not a session


def own_session(state, row):
    """The session.pid path of a resumed unit ROW (from order) when its own folder holds a live session, else None.
    That session is the one a turn replaces, so it is not counted at the budget."""
    u, repo = row[0], row[1]
    if u.get("kind") != "resumed":
        return None
    sub = unit_dir(u["key"])
    path = os.path.join(state, repo.rsplit("/", 1)[-1], sub[0], sub[1], "session.pid")
    return path if live_session(path) else None


def running(state, now, gap, own=None):
    """The number of sessions running on the machine, plus every start of the starts.json prev chain
    within the gap whose unit has no session.pid yet (see keep_chain). OWN, a session.pid path, is not counted."""
    n = 0
    for kind in ("node", "issue", "pr", "adopt", "review"):
        for path in glob.glob(os.path.join(glob.escape(state), "*", kind, "*", "session.pid")):
            if live_session(path) and path != own:
                n += 1
    rec = read_json(os.path.join(state, "starts.json"))
    while valid_start(rec):  # every start recorded within the gap, the last and its prev chain, each by the same rule
        if rec["time"] <= now + gap and now - rec["time"] < gap:
            u, r = rec.get("unit"), rec.get("repo")
            if isinstance(u, str) and isinstance(r, str) and u:
                sub = unit_dir(u)
                if sub[1] and not os.path.exists(os.path.join(state, r.rsplit("/", 1)[-1], sub[0], sub[1], "session.pid")):
                    n += 1
        rec = rec.get("prev")
    return n


def full(state, now, gap, own=None):
    """"<n> of <N> sessions running on the machine" when the machine budget is full, else None."""
    budget = machine_max()
    if budget is None:
        return None
    n = running(state, now, gap, own)
    return "%d of %s sessions running on the machine" % (n, fmt_n(budget)) if n >= budget else None


def took(state, repo, now, key, args):
    spath = os.path.join(state, "starts.json")
    last = read_json(spath)
    # as ask: a start far in the future (more than the gap) is a bad record, not a previous start
    if valid_start(last) and last["time"] > now + start_gap(live_lists(state, now), args):
        last = None
    gap = start_gap(live_lists(state, now), args)
    if machine_max() is not None:
        msg = full(state, now, gap)
        if msg:
            return msg
    prev = prev_record(last, now, gap)
    write_json(spath, {"time": now, "repo": repo, "unit": key, "prev": prev})
    # a later giveback of KEY must restore this record, not be taken for an undone grant
    wpath = os.path.join(state, repo, "waiting.json")
    d = read_json(wpath)
    if valid_list(d) and key in d.get("gaveback", []):
        d["gaveback"] = [k for k in d["gaveback"] if k != key]
        write_json(wpath, d)


def giveback(state, repo, key):
    spath = os.path.join(state, "starts.json")
    last = read_json(spath)
    wpath = os.path.join(state, repo, "waiting.json")
    d = read_json(wpath)
    # a key already given back (until the next list) belongs to a grant already undone
    done = valid_list(d) and key in d.get("gaveback", [])
    if not done and valid_start(last) and last.get("repo") == repo and last.get("unit") == key:
        if valid_start(last.get("prev")):
            write_json(spath, last["prev"])
        else:
            os.unlink(spath)
    if valid_list(d):
        d["gaveback"] = sorted(set(d.get("gaveback", [])) | {key})
        write_json(wpath, d)


def main():
    p = argparse.ArgumentParser(prog="turn.py")
    p.add_argument("command", choices=("list", "ask", "giveback", "took", "place", "count"))
    p.add_argument("key", nargs="?")
    p.add_argument("--root", required=True)
    p.add_argument("--repo", required=True)
    p.add_argument("--tick", type=float)
    p.add_argument("--gap", type=float)
    p.add_argument("--starve", type=float)
    p.add_argument("--now", type=float)
    p.add_argument("--kind", choices=("triage", "update", "followup", "resumed", "adopt", "review", "fresh"))
    p.add_argument("--size", choices=("S", "M", "L", "-"), default="-")
    # KEY may follow the options (`took --root D --repo R A1`);
    # an older parse_args (3.12.3) binds an empty KEY with COMMAND and rejects it
    args = p.parse_intermixed_args()
    if args.now is not None and not math.isfinite(args.now):
        p.error("--now must be finite")
    state = os.path.join(args.root, "state")
    if args.command in ("place", "count"):
        if args.command == "place" and not args.key:
            p.error("place needs a KEY")
        lpath = os.path.join(state, "starts.lock")
        try:
            lock = open(lpath)  # only when it exists; never created
        except OSError:
            lock = None
        try:
            if lock:
                fcntl.flock(lock, fcntl.LOCK_SH)
            now = time.time() if args.now is None else args.now
            if args.command == "place":
                print(place(state, args.repo.rsplit("/", 1)[-1], now, args.key, args, args.kind, args.size))
            else:
                try:
                    gap = start_gap(live_lists(state, now), args)
                except OSError:
                    gap = 0.0
                budget = machine_max()
                print("%d of %s sessions running on the machine" % (running(state, now, gap), fmt_n(budget or 0)))
        finally:
            if lock:
                lock.close()
        return
    os.makedirs(os.path.join(state, args.repo), exist_ok=True)
    with open(os.path.join(state, "starts.lock"), "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        now = time.time() if args.now is None else args.now
        if args.command == "list":
            if args.tick is None:
                p.error("list needs --tick")
            if not (math.isfinite(args.tick) and args.tick > 0):
                p.error("--tick must be a positive finite number")
            wpath = os.path.join(state, args.repo, "waiting.json")
            try:
                units = parse_units(sys.stdin.read())
            except ValueError:
                # leave this loop out until its next good list
                if os.path.exists(wpath):
                    os.unlink(wpath)
                raise
            write_json(wpath, {"tick": args.tick, "units": units, "gaveback": []})
        elif args.command == "ask":
            line = ask(state, args.repo, now, args)
            if line:
                print(line)
        elif args.command == "took":
            if not args.key:
                p.error("took needs a KEY")
            msg = took(state, args.repo, now, args.key, args)
            if msg:
                print(msg, file=sys.stderr)
                sys.exit(3)
        else:
            if not args.key:
                p.error("giveback needs a KEY")
            giveback(state, args.repo, args.key)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # a failure is reported, never a traceback
        print("turn.py: %s" % e, file=sys.stderr)
        sys.exit(1)
