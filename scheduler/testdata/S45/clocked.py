"""Run a real entry point on a file-backed clock and optionally trace lock arrivals."""

import fcntl
import os
from pathlib import Path
import runpy
import sys
import time

clock = Path(os.environ["S45_CLOCK"])
time.time = lambda: float(clock.read_text())
arrival = os.environ.get("S45_LOCK_ARRIVAL")
if arrival:
    flock = fcntl.flock

    def mark_flock(fd, op):
        if op & fcntl.LOCK_EX:
            Path(arrival).touch()
            if Path(os.readlink(f"/proc/self/fd/{fd}")).name == "capacities.lock":
                Path(arrival + ".ledger").touch()
        return flock(fd, op)

    fcntl.flock = mark_flock

sys.argv = sys.argv[1:]
if sys.argv[0] == "-c":
    code = sys.argv.pop(1)
    exec(compile(code, "<status snippet>", "exec"), {"__name__": "__main__"})
else:
    sys.path.insert(0, str(Path(sys.argv[0]).parent))
    runpy.run_path(sys.argv[0], run_name="__main__")
