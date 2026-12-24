"""Hold an old reader snapshot while the real loop launches the next attempt."""

from pathlib import Path
import sys
import time
from unittest.mock import patch

src, state, show = map(Path, sys.argv[1:])
sys.path.insert(0, str(src))
import usage

unit = state / "issue/7"
now = time.time()
events = usage.harness.events
crossed = False


def with_reading(snapshot, utilization):
    # Codex's stream carries no numeric observation. Add one at the
    # normalization boundary while retaining the real start event.
    return [*snapshot, {"type": "usage", "t": None, "windows": {
        "five_hour": {"reset": int(now) + 3600, "utilization": utilization}}}]


def interleave(directory, **kwargs):
    global crossed
    snapshot = events(directory, **kwargs)
    if Path(directory) != unit or not any(e.get("session") == "previous-thread" for e in snapshot):
        return snapshot
    show.touch()
    deadline = time.monotonic() + 9
    while time.monotonic() < deadline:
        if (unit / "session.pid").is_file() and any(
                e.get("type") == "start" and e.get("session") != "previous-thread"
                for e in events(directory, **kwargs)):
            crossed = True
            break
        time.sleep(0.05)
    return with_reading(snapshot, 0.61)


def utilization():
    reading = usage.readings(str(state.parent), now, usage.codex_quota_context())
    return reading.get("codex", {}).get("five_hour", {}).get("utilization")


with patch.object(usage.harness, "events", side_effect=interleave):
    stale = utilization()

with patch.object(usage.harness, "events", side_effect=lambda directory, **kw:
                  with_reading(events(directory, **kw), 0.12)):
    fresh = utilization()

if not crossed:
    print("      setup did not cross the real fresh launch")
elif stale == 0.61:
    print("      previous attempt supplied the new login's five-hour observation")
if fresh != 0.12:
    print("      the fresh production marker did not attribute the current log")
sys.exit(not crossed or stale == 0.61 or fresh != 0.12)
