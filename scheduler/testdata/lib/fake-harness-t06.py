"""The fake harness of the T06 loop runs (scheduler/loop-t06*.test.sh): testdata/harness/fake.py, wrapped.

The fixture (testdata/lib/loop-t06.sh) copies this file over testdata/harness/fake.py of its scheduler copy and the real
fake as fake_real.py beside it. Everything the real fake does is kept: its scripts, its rc knobs and the lines it writes to
FAKE_HARNESS_LOG ("start <state dir> <prompt>", "small <state dir> <first line of the prompt>"). Added, per loop, by
environment variables:
  T06_CALLS       a file that gets one line per call of start or small_start: "<epoch seconds> start|small <state dir>
                  <profile>", the profile being what the call runs under (the backend reads SCHED_PROFILE from its
                  environment; "-" when it is unset)
  T06_HOLD_START  a path: a session's start returns only once this file exists. Its scripted events are replayed first, so
                  the session is running, its result already in its log, until the test creates the file
  T06_HOLD_SMALL  the same for a small-model start (a probe's or a pickup run's session)
A wait gives up after 150 s, so a test that failed leaves no session behind for long.
"""
import importlib.util
import os
import time

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("fake_real", os.path.join(_here, "fake_real.py"))
real = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(real)

for _name in dir(real):
    if not _name.startswith("_"):
        globals()[_name] = getattr(real, _name)


def _call(kind, state_dir):
    path = os.environ.get("T06_CALLS")
    if path:
        with open(path, "a") as f:
            f.write("%.3f %s %s %s\n" % (time.time(), kind, state_dir, os.environ.get("SCHED_PROFILE") or "-"))


def _hold(var):
    path = os.environ.get(var)
    if not path:
        return
    end = time.time() + 150
    while not os.path.exists(path) and time.time() < end:
        time.sleep(0.1)


def start(worktree, state_dir, prompt, system_prompt, plugin):
    _call("start", state_dir)
    rc = real.start(worktree, state_dir, prompt, system_prompt, plugin)
    _hold("T06_HOLD_START")
    return rc


def resume(worktree, state_dir, session_id, prompt):
    return real.resume(worktree, state_dir, session_id, prompt)


def small_start(state_dir, prompt):
    _call("small", state_dir)
    rc = real.small_start(state_dir, prompt)
    _hold("T06_HOLD_SMALL")
    return rc
