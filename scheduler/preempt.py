#!/usr/bin/env python3
"""Which running session of the loop to pause for a no-throttle unit (T09, change 1).

  preempt.py pick --state-root DIR [--now EPOCH] < candidates

Candidates come on stdin, one per line: a unit's state folder and its session's profile, separated by a tab. A
candidate's session is its <folder>/session.pid. The youngest candidate is the one with the latest session.pid mtime
(its latest start or resume); a tie goes to the later folder path. A candidate was paused in the current window when
its <folder>/paused.last holds an epoch P and either the five_hour window of its profile's entry under `profiles` in
DIR/usage.json has a resetsAt R later than now and P > R - 18000, or there is no such reading and P > now - 18000.
The youngest candidate not paused in the current window is printed. When every candidate was paused in the window,
the only candidate is printed if there is exactly one, and nothing if there are several. With no candidate, nothing
is printed.

The folder is printed exactly as it was given on stdin. A candidate whose session.pid is gone is not running and is
left out. A missing or unreadable usage.json is no reading; a missing or unreadable paused.last is no pause. Exits 0
with the folder or nothing; exits 1 with a message on stderr on an error (a bad command line exits 2, as argparse does).
"""
import argparse
import json
import math
import os
import sys
import time

WINDOW = 18000  # the five-hour window, in seconds


def readings(root):
    """{profile: five_hour resetsAt} from DIR/usage.json, for the resetsAt values that are finite numbers. A missing,
    unreadable or malformed usage.json has none."""
    try:
        with open(os.path.join(root, "usage.json"), encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError):
        return {}
    profiles = doc.get("profiles") if isinstance(doc, dict) else None
    if not isinstance(profiles, dict):
        return {}
    out = {}
    for name, entry in profiles.items():
        windows = entry.get("windows") if isinstance(entry, dict) else None
        five = windows.get("five_hour") if isinstance(windows, dict) else None
        reset = five.get("resetsAt") if isinstance(five, dict) else None
        if isinstance(reset, (int, float)) and not isinstance(reset, bool) and math.isfinite(reset):
            out[name] = reset
    return out


def paused_at(folder):
    """The epoch in folder/paused.last, or None when it is missing, unreadable or not a finite number."""
    try:
        with open(os.path.join(folder, "paused.last"), encoding="utf-8") as f:
            t = float(f.read())
    except (OSError, ValueError):
        return None
    return t if math.isfinite(t) else None


def in_window(paused, reset, now):
    """Whether a pause at epoch paused (None: no pause) is in the current window. The window starts at reset - WINDOW
    when the profile has a reading whose resetsAt is later than now, else at now - WINDOW; a pause after its start is in
    the window, one at the start is not."""
    if paused is None:
        return False
    start = reset - WINDOW if reset is not None and reset > now else now - WINDOW
    return paused > start


def choose(root, text, now):
    """The state folder to pause, or None: the youngest candidate not paused in the current window, else the only
    candidate, else nothing (see the module docstring)."""
    resets = readings(root)
    cands = []  # (session.pid mtime in ns, folder, paused in the current window)
    for line in text.split("\n"):
        if not line:
            continue
        folder, tab, profile = line.partition("\t")
        if not tab:
            raise ValueError("a candidate line has no tab: %r" % line)
        try:
            mtime = os.stat(os.path.join(folder, "session.pid")).st_mtime_ns
        except FileNotFoundError:
            continue  # not a running session: it ended after the loop listed it
        cands.append((mtime, folder, in_window(paused_at(folder), resets.get(profile), now)))
    free = [c for c in cands if not c[2]]
    if free:
        return max(free)[1]
    if len(cands) == 1:
        return cands[0][1]
    return None


def main():
    p = argparse.ArgumentParser(prog="preempt.py")
    p.add_argument("command", choices=("pick",))
    p.add_argument("--state-root", required=True)
    p.add_argument("--now", type=float)
    args = p.parse_args()
    if args.now is not None and not math.isfinite(args.now):
        p.error("--now must be finite")
    now = time.time() if args.now is None else args.now
    folder = choose(args.state_root, sys.stdin.read(), now)
    if folder is not None:
        print(folder)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # a failure is reported, never a traceback
        print("preempt.py: %s" % e, file=sys.stderr)
        sys.exit(1)
