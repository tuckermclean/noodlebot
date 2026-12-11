"""The fake harness of the S19 error and hang runs (scheduler/loop-s19-error.test.sh): fake-harness-t06.py, wrapped.

The fixture (testdata/lib/loop-s19-error.sh) keeps the T06 wrapper as fake_t06.py beside this file, which it copies over
testdata/harness/fake.py of its scheduler copy. Everything the T06 wrapper does is kept (its scripts, rc knobs, call log,
T06_HOLD_*). Added, per loop, by environment variables (the knobs act when T06_HOLD_START names a gate file; the session is
then "running" with its scripted events already in its logs until the gate exists, 150 s at most):
  S19_CHILD  set: the session has a live child process while it waits (`sleep 777`, not on stdout or stdin), as a running tool,
             subagent or command would be
  S19_SCRIPTS  "profile=file,profile=file": the script a start replays is the file of the profile it runs under (SCHED_PROFILE),
             else FAKE_HARNESS_SCRIPT
  S19_GROW   set: while it waits the session writes one line a second to its raw log (stdout) and to events.jsonl, as a
             session at work does
Neither set: the session is silent while it waits (its log neither grows nor changes).
"""
import importlib.util
import os
import subprocess
import sys
import time

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("fake_t06", os.path.join(_here, "fake_t06.py"))
t06 = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(t06)

for _name in dir(t06):
    if not _name.startswith("_"):
        globals()[_name] = getattr(t06, _name)


def start(worktree, state_dir, prompt, system_prompt, plugin):
    gate = os.environ.pop("T06_HOLD_START", None)   # held here, not by the T06 wrapper
    for kv in (os.environ.get("S19_SCRIPTS") or "").split(","):
        name, _, path = kv.partition("=")
        if name and name == os.environ.get("SCHED_PROFILE"):
            os.environ["FAKE_HARNESS_SCRIPT"] = path
    child = None
    try:
        if gate and os.environ.get("S19_CHILD"):
            child = subprocess.Popen(["sleep", "777"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        rc = t06.start(worktree, state_dir, prompt, system_prompt, plugin)
        if gate:
            end = time.time() + 150
            grow = bool(os.environ.get("S19_GROW"))
            while not os.path.exists(gate) and time.time() < end:
                if grow:
                    line = '{"t":null,"type":"other"}'
                    sys.stdout.write(line + "\n")
                    sys.stdout.flush()
                    with open(os.path.join(state_dir, "events.jsonl"), "a") as f:
                        f.write(line + "\n")
                    time.sleep(1)
                else:
                    time.sleep(0.1)
        return rc
    finally:
        if child is not None:
            child.terminate()
