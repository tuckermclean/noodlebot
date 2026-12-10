"""scheduler/harness.py: the one interface through which the scheduler reaches the agent harness (S08).

The backend is chosen by $SCHED_HARNESS (unset or "claude-code": harnesses/claude_code.py; "codex": harnesses/codex.py;
"fake": the fake harness of testdata/harness/fake.py; any other name: a message on stderr and exit 2). Each operation of
a backend is re-exported here as a function and as a CLI subcommand (name with "_" written "-"); the contract is in the
header of fake.py and the operations are described in harnesses/README.md. Before a start, a resume or a small start
(the exec forms too), the PROVIDER_VARS of every backend are removed from this process's environment (S25 D5): no child
inherits one of them, and a backend sets its own.

The session's backend is recorded in its state folder (S25 D6): run-session.sh writes `harness.py name` to
<state-dir>/harness before a start, and before a resume whose folder records none (a resume keeps the file it has), and
small-start writes it before its run. The operations given a state folder (events, log-stat, resume, exec-resume) use the
backend that file names; with no such file, or a name that is no backend, that is claude-code. record uses the selected
backend for a start (as small-start does) and the folder's backend for a resume (append), the one its exec-resume ran.

  harness.py start <worktree> <state-dir> <prompt> <system-prompt-file> <plugin>
  harness.py start --read-only <worktree> <state-dir> <prompt> <system-prompt-file> <plugin>   (S16: read-only)
  harness.py resume <worktree> <state-dir> <session-id> <prompt>        (the state folder's backend)
  harness.py exec-start|exec-resume <pidfile> <the arguments of start|resume>   (run-session.sh's pipeline, stage 1)
  harness.py exec-start <pidfile> --read-only <the arguments of start>   (S16: read-only, the exec form)
  harness.py record <state-dir> fresh|append [<pidfile>]                             (run-session.sh's pipeline, stage 2)
  harness.py small-start <state-dir> <prompt-file>     (S09: one small-model, no-tools, one-turn session; exit code = its)
  harness.py small                                     (exit 0 and the small model's name when the backend has it; 1: not)
  harness.py roles                                     (exit 0 when the backend dispatches role agents; 1: not)
  harness.py name                                      (the selected backend's NAME: claude-code, codex or fake)
  harness.py skill-command <skill> <args> [shipped]
  harness.py matches <unit> <cmdline>
  harness.py match-pattern <unit>                      (matches as a grep -E pattern; exit 1: the backend has none)
  harness.py preflight                                 (exit 2 when the backend refuses the selected profile, else 1)
  harness.py profile                                   (the resolved inference profile name: SCHED_PROFILE or anthropic)
  harness.py events [--no-write] <state-dir>           (the state folder's backend; --no-write: translate in memory, no file)
  harness.py capabilities
  harness.py log-stat <state-dir>                      (the state folder's backend: the raw log as one JSON object)
  harness.py dispatches <state-dir>                    (the state folder's backend: its subagent dispatches, one JSON line each)
"""
import importlib.util
import json
import os
import sys

sys.dont_write_bytecode = True   # the backends loaded below leave no __pycache__ in a deployed checkout

HERE = os.path.dirname(os.path.abspath(__file__))
BACKENDS = {"claude-code": os.path.join(HERE, "harnesses", "claude_code.py"),
            "codex": os.path.join(HERE, "harnesses", "codex.py"),
            "fake": os.path.join(HERE, "testdata", "harness", "fake.py")}


_LOADED = {}


def _load(name):
    """The backend called name, loaded and compiled once per process, not once per call."""
    if name not in _LOADED:
        spec = importlib.util.spec_from_file_location("harness_backend_" + name.replace("-", "_"), BACKENDS[name])
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _LOADED[name] = mod
    return _LOADED[name]


def backend():
    name = os.environ.get("SCHED_HARNESS") or "claude-code"
    if name not in BACKENDS:
        sys.stderr.write("harness.py: unknown harness %r (SCHED_HARNESS: %s)\n" % (name, ", ".join(sorted(BACKENDS))))
        sys.exit(2)
    return _load(name)


def state_backend(state_dir):
    """The backend that ran the session of a state folder (S25 D6): the NAME in <state-dir>/harness. No such file, an
    unreadable one or a name that is no backend: claude-code (the one harness before S25, whose folders have no file)."""
    name = "claude-code"
    if state_dir:
        try:
            with open(os.path.join(state_dir, "harness")) as f:
                name = f.read().strip()
        except (OSError, ValueError):
            pass
    return _load(name if name in BACKENDS else "claude-code")


def _record_harness(state_dir):
    """S25 D6: <state-dir>/harness gets the selected backend's NAME before the small-start run. A failure is said on stderr
    and survived (the run's own events then read through the same backend when the file is missing, as before)."""
    try:
        with open(os.path.join(state_dir, "harness"), "w") as f:
            f.write(name() + "\n")
    except OSError as e:
        sys.stderr.write("harness.py: cannot record the harness in %s: %s\n" % (state_dir, e.strerror or e))


def _scrub_env():
    """S25 D5: removes the PROVIDER_VARS of every backend from this process's environment, so that the child a backend
    builds from it inherits none of them (a backend sets its own, from its profile). A backend file missing from this
    copy of scheduler/ is skipped; a module without PROVIDER_VARS contributes nothing."""
    for name, path in BACKENDS.items():
        if os.path.exists(path):
            for var in getattr(_load(name), "PROVIDER_VARS", ()):
                os.environ.pop(var, None)


def name():
    return backend().NAME


def capabilities():
    return backend().capabilities()


def skill_command(skill, args, shipped=False):
    return backend().skill_command(skill, args, shipped)


def matches(cmdline, unit):
    return backend().matches(cmdline, unit)


def match_pattern(unit):
    """matches() as an extended regex (grep -E) with the unit in it, or None when the backend has none (the callers
    then ask matches() each time)."""
    be = backend()
    return be.match_pattern(unit) if hasattr(be, "match_pattern") else None


def preflight():
    return backend().preflight()


def preflight_refused():
    """Whether the backend refuses the selected profile (S25 AC-5): preflight then exits 2, and 1 for any other failure.
    A backend without profile_refused() refuses none."""
    be = backend()
    return bool(be.profile_refused()) if hasattr(be, "profile_refused") else False


def profile():
    """The resolved inference profile name, or None after the backend wrote the reason to stderr (S18). A backend without
    the operation resolves the setting itself."""
    be = backend()
    return be.profile() if hasattr(be, "profile") else (os.environ.get("SCHED_PROFILE") or "anthropic")


def _has_read_only_start(be):
    """Whether the backend's start takes read_only (S16-AC-3): codex and the fake harness have none. Read from the code of
    start, as events() reads its parameters."""
    code = be.start.__code__
    return "read_only" in code.co_varnames[:code.co_argcount + code.co_kwonlyargcount]


def _refuse_read_only(be):
    """A read-only start on a backend without one: one line on stderr and exit 2, nothing started."""
    sys.stderr.write("harness.py: the %s harness has no read-only start (--read-only)\n" % be.NAME)
    return 2


def _read_only_arg(a):
    """(True, the arguments after it) when a begins with --read-only, the first argument of start and of its exec form."""
    return (True, a[1:]) if a[:1] == ["--read-only"] else (False, a)


def start(worktree, state_dir, prompt, system_prompt, plugin, read_only=False):
    _scrub_env()
    if not read_only:
        return backend().start(worktree, state_dir, prompt, system_prompt, plugin)
    be = backend()
    if not _has_read_only_start(be):
        return _refuse_read_only(be)
    return be.start(worktree, state_dir, prompt, system_prompt, plugin, read_only=True)


def resume(worktree, state_dir, session_id, prompt):
    _scrub_env()
    return state_backend(state_dir).resume(worktree, state_dir, session_id, prompt)


def small_start(state_dir, prompt):
    """One small-model, no-tools, one-turn session in the foreground (S09's pickup run): the raw stream on stdout, events
    in <state-dir>/events.jsonl as start() writes them; returns the exit code. Not a capability of capabilities().
    <state-dir>/harness gets the backend's name first (S25 D6)."""
    _scrub_env()
    _record_harness(state_dir)
    return backend().small_start(state_dir, prompt)


def small_capable():
    be = backend()
    return bool(be.small_capable()) if hasattr(be, "small_capable") else hasattr(be, "small_start")


def small_model():
    be = backend()
    return getattr(be, "SMALL_MODEL", None) or getattr(be, "NAME", "small")


def roles_capable():
    """Whether the backend's sessions may dispatch the repository's role agents (S25 D1). A backend without
    roles_capable() has them. Not a line of capabilities(): the S08 tests pin those lists."""
    be = backend()
    return bool(be.roles_capable()) if hasattr(be, "roles_capable") else True


def events(state_dir, write=True, types=None):
    """The normalised events of the session, through the backend of its state folder (state_backend). write=False: for
    the readers that must not write into the state directory (a backend without the argument writes its events file as
    it always does). types: only the events of these types (a backend that takes the argument may skip the raw lines
    that cannot hold one; without it they are filtered here)."""
    be = state_backend(state_dir)
    code = be.events.__code__   # its parameter names (inspect.signature costs ~20 ms of import at every call)
    params = code.co_varnames[:code.co_argcount + code.co_kwonlyargcount]
    kw = {}
    if not write and "write" in params:
        kw["write"] = False
    if types is not None and "types" in params:
        kw["types"] = set(types)
    out = be.events(state_dir, **kw)
    if types is not None:
        out = [e for e in out if e.get("type") in types]
    return out


def log_stat(state_dir):
    """{"path", "size", "mtime"} of the session's raw log (size and mtime None when it does not exist): for the readers
    that show its size and age. A backend without log_stat has the raw log at <state-dir>/session.jsonl. The backend is the
    state folder's (state_backend)."""
    be = state_backend(state_dir)
    if hasattr(be, "log_stat"):
        return be.log_stat(state_dir)
    path = os.path.join(state_dir, "session.jsonl")
    try:
        st = os.stat(path)
        return {"path": path, "size": st.st_size, "mtime": st.st_mtime}
    except OSError:
        return {"path": path, "size": None, "mtime": None}


def dispatches(state_dir):
    """The subagent dispatches of the session of a state folder, through its backend (C02): a list of objects with the
    keys the backend gives them. A backend without the operation has none; a folder without a raw log has none."""
    be = state_backend(state_dir)
    return be.dispatches(state_dir) if hasattr(be, "dispatches") else []


def _usage():
    sys.stderr.write(__doc__.split("\n\n", 1)[1] if "\n\n" in (__doc__ or "") else "usage: harness.py <operation> ...\n")
    return 2


def main(argv):
    if not argv:
        return _usage()
    op, a = argv[0], argv[1:]
    if op == "start" and len(a) in (5, 6):
        read_only, a = _read_only_arg(a)   # S16-AC-3: --read-only first
        if len(a) == 5:
            try:
                with open(a[3]) as f:
                    system_prompt = f.read().rstrip("\n")
            except OSError:
                system_prompt = ""   # as $(cat missing-file) was: an empty system prompt
            return int(start(a[0], a[1], a[2], system_prompt, a[4], read_only=read_only))
    if op in ("exec-start", "exec-resume") and len(a) >= 2:
        # run-session.sh runs the session as `exec-X ... | record ...`, so that the agent CLI is a direct child of the
        # script: a backend with command() gets exec'd (this process becomes the agent), another one runs in-process
        pidfile, a = a[0], a[1:]
        if op == "exec-resume":   # the state folder's backend (S25 D6): a = worktree, state dir, session id, prompt
            be = state_backend(a[1] if len(a) > 1 else "")
        else:
            be = backend()
        real = op[5:]
        read_only, a = _read_only_arg(a) if real == "start" else (False, a)   # S16-AC-3: --read-only first
        if read_only and not _has_read_only_start(be):
            return _refuse_read_only(be)
        if not hasattr(be, "command"):
            return main([real] + (["--read-only"] if read_only else []) + a)
        _scrub_env()
        if read_only:
            argv, env, cwd = be.command(real, *a, read_only=True)
        else:
            argv, env, cwd = be.command(real, *a)
        if argv is None:   # the profile refused the session: its reason is already on stderr
            return 2
        try:
            with open(pidfile, "w") as f:
                f.write("%d\n" % os.getpid())
            os.chdir(cwd)
            fd = os.open(os.devnull, os.O_RDONLY)
            os.dup2(fd, 0)
            os.execvpe(argv[0], argv, env)
        except OSError as e:
            sys.stderr.write("harness.py: cannot run %s: %s\n" % (argv[0], e))
            return 127
    if op == "record" and len(a) in (2, 3):
        # a resume's stream is recorded by the backend its folder records, the one its exec-resume ran (S25 D6); a start's by
        # the selected one, which run-session.sh has just recorded in the folder
        be = state_backend(a[0]) if a[1] == "append" else backend()
        if not hasattr(be, "record"):
            for chunk in iter(lambda: os.read(0, 65536), b""):
                os.write(1, chunk)   # the backend writes its own events
            return 0
        return be.record(a[0], a[1] == "fresh", a[2] if len(a) == 3 else None)
    if op == "resume" and len(a) == 4:
        return int(resume(*a))
    if op == "skill-command" and len(a) in (2, 3):
        print(skill_command(a[0], a[1], len(a) == 3 and a[2] not in ("", "0", "no")))
        return 0
    if op == "matches" and len(a) == 2:
        return 0 if matches(a[1], a[0]) else 1
    if op == "match-pattern" and len(a) == 1:
        pat = match_pattern(a[0])
        if pat is None:
            return 1
        print(pat)
        return 0
    if op == "preflight" and not a:
        msg = preflight()
        if msg:
            sys.stderr.write(msg + "\n")
            return 2 if preflight_refused() else 1
        return 0
    if op == "profile" and not a:
        name = profile()
        if name is None:
            return 2
        print(name)
        return 0
    if op == "events" and len(a) == 2 and a[0] == "--no-write":
        for e in events(a[1], write=False):
            sys.stdout.write(json.dumps(e) + "\n")   # ASCII-escaped, as events.jsonl: a lone surrogate prints too
        return 0
    if op == "events" and len(a) == 1:
        events(a[0])
        try:
            with open(os.path.join(a[0], "events.jsonl"), "rb") as f:
                sys.stdout.buffer.write(f.read())
        except OSError:
            pass
        sys.stdout.flush()
        return 0
    if op == "small-start" and len(a) == 2:
        try:
            with open(a[1]) as f:
                prompt = f.read()
        except OSError as e:
            sys.stderr.write("harness.py: cannot read %s: %s\n" % (a[1], e))
            return 2
        return int(small_start(a[0], prompt))
    if op == "small" and not a:
        if not small_capable():
            return 1
        print(small_model())
        return 0
    if op == "roles" and not a:
        return 0 if roles_capable() else 1
    if op == "name" and not a:
        print(backend().NAME)
        return 0
    if op == "log-stat" and len(a) == 1:
        print(json.dumps(log_stat(a[0])))
        return 0
    if op == "dispatches" and len(a) == 1:
        for d in dispatches(a[0]):
            sys.stdout.write(json.dumps(d) + "\n")   # ASCII-escaped, one object per line
        sys.stdout.flush()
        return 0
    if op == "capabilities" and not a:
        for c in capabilities():
            print(c)
        return 0
    return _usage()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
