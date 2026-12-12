"""The fake harness backend (S08, change 7): "runs" a session by replaying a scripted event list.

THE CONTRACT (S08 slice 1; scheduler/harness.test.sh checks it, scheduler/harnesses/claude_code.py and
scheduler/harness.py conform to it; the README in scheduler/harnesses/ documents it).

1. Backend lookup. scheduler/harness.py takes the backend name from $SCHED_HARNESS (unset or "claude-code":
   scheduler/harnesses/claude_code.py; "fake": this file; any other name: a message on stderr, exit 2).

2. A backend module exports these functions (this file is the model):
     NAME                                        the backend's name
     capabilities() -> list[str]                 the capabilities that are ON, from "usage" (usage readings),
                                                 "resume" (conversation resume), "bg-wait" (background-wait setting),
                                                 "role_sessions" (S33: a named-agent role session)
     skill_command(skill, args, shipped=False)   how a prompt names a skill; Claude Code: "/noodlebot:node B03", or
                                                 "/node B03" when shipped (the repository ships its own skill)
     matches(cmdline, unit) -> bool              cmdline is /proc/<pid>/cmdline with NULs turned into spaces; true
                                                 when the process is unit's session (see note 5)
     preflight() -> None | str                   None when the credential is usable, else the message (reads $HOME)
     profile() -> str                            the resolved inference profile name (S18: $SCHED_PROFILE or anthropic)
     start(worktree, state_dir, prompt, system_prompt, plugin) -> int     runs the session in the foreground; the raw
                                                 stream goes to this process's stdout (the loop redirects it to
                                                 <state_dir>/session.jsonl), events are appended to
                                                 <state_dir>/events.jsonl as the session runs; returns the exit code
     resume(worktree, state_dir, session_id, prompt) -> int               the same, for a resumed conversation; the
                                                 raw log and events.jsonl are appended to
     events(state_dir) -> list[dict]             the session's events; rebuilds <state_dir>/events.jsonl from
                                                 <state_dir>/session.jsonl (and session.stderr for "cutoff") when it is
                                                 missing or behind the raw log, then returns its parsed lines
     dispatches(state_dir) -> list[dict]         the subagent dispatches (C02): the "dispatch" events of events.jsonl,
                                                 each with exactly the keys of harness.py dispatches (t and type removed;
                                                 a key the event lacks is null)
   scheduler/harness.py re-exports each of them as a Python function of the same name (harness.capabilities() etc.;
   the test reads them with `import harness` and callable(getattr(harness, name))) and as a CLI subcommand, name with
   "_" written "-":
     harness.py start <worktree> <state-dir> <prompt> <system-prompt-file> <plugin>   exit code = the session's
     harness.py resume <worktree> <state-dir> <session-id> <prompt>                    exit code = the session's
     harness.py skill-command <skill> <args> [shipped]       prints the command
     harness.py matches <unit> <cmdline>                      exit 0 / 1
     harness.py preflight                                     exit 0, or exit 1 with the message on stderr
     harness.py profile                                       prints the resolved inference profile name
     harness.py events <state-dir>                            prints events.jsonl (rebuilt first when needed)
     harness.py dispatches <state-dir>                        prints the dispatches, one JSON object per line
     harness.py capabilities                                  prints the capabilities that are on, one per line
   scheduler/run-session.sh <worktree> <state-dir> <prompt> [<session id>] keeps its arguments; with a session id it
   resumes with the prompt in <state-dir>/resume-prompt.md, else it starts with the system prompt in
   <state-dir>/unattended.md. It writes the exit code to <state-dir>/session.rc (atomically, no .tmp left behind).

3. events.jsonl: one JSON object per line, always with "t" (the raw line's "timestamp" string verbatim, else null;
   never the wall clock, so that a rebuild equals the live file) and "type":
     start        session, profile   the session id of a system/init line (a resumed session has one more per resume);
                                     profile is the state dir's profile file, else $SCHED_PROFILE, else anthropic
     usage        status, reset, window, utilization, windows
                                     one per rate_limit_event; status/reset/window/utilization are the line's
                                     rate_limit_info.status / .resetsAt / .rateLimitType / .utilization (null when
                                     absent); windows maps each unifiedWindows name to {status, utilization, reset}
     tool         id, name, text, label, subagent, background, delay, desc
                                     one per tool_use block. text: the first line of input.description, else command,
                                     else path, else file_path, cut to 200 (null when none); label: the first line of
                                     description, command, file_path or skill, cut to 100 ("" when none); subagent: the
                                     line has a parent_tool_use_id; background: input.run_in_background is true and
                                     name is Bash or Agent; delay: input.delaySeconds of ScheduleWakeup, else null;
                                     desc: input.description (or "a subagent") of Agent/Task, else null
     tool_result  id, subagent, bg_id one per tool_result block; id is its tool_use_id; bg_id the background id in its
                                     content ("ID: <id>" or "agentId: <id>"), else null
     text         text, subagent     one per text block, whitespace collapsed, cut to 400
     result       subtype, text, cost, turns, limit
                                     text: result stripped (null when empty or not a string); cost: total_cost_usd
                                     when a finite number, else null; turns: num_turns when a non-negative int, else
                                     null; limit: result + " " + subtype matches /usage limit|rate limit|limit
                                     reached|hit your limit/i
     task_done    ids                [task_id, tool_use_id] of a system/task_notification, the ones that are set
     cutoff       (none)             last, once, when session.stderr says "background task(s) still running ... after
                                     the last turn ... stopping them" (t null)
     other        (none)             a well-formed JSON object line that gave no other event (so that the last event
                                     is the last line, as idle_by_limit reads it)
     garbled      (none)             a non-blank line that is no JSON object (a cut last line included): the last line
                                     is unknown. Blank lines give nothing.
   A line with several blocks gives several events, in order. Readers must not rely on more fields than listed;
   backends may add fields, tests compare the listed ones.

4. This fake's knobs (environment variables, set per test):
     FAKE_HARNESS_SCRIPT         file of events (JSON lines, as above) replayed by start (required to say anything)
     FAKE_HARNESS_RESUME_SCRIPT  the same for resume; defaults to FAKE_HARNESS_SCRIPT
     FAKE_HARNESS_RC             exit code of start (default 0); FAKE_HARNESS_RESUME_RC for resume (default: the same)
     FAKE_HARNESS_CAPS           comma list of capabilities that are on; unset: all four; set to "": none
     FAKE_HARNESS_PREFLIGHT      "fail": preflight reports a missing credential
     FAKE_HARNESS_LOG            file that gets one line per call: "start <state_dir> <prompt>" or
                                 "resume <state_dir> <session id> <prompt>"
   S09 (the small-model, no-tools start; not a capability):
     FAKE_HARNESS_SMALL_SCRIPT   file of events replayed by small_start; defaults to FAKE_HARNESS_SCRIPT
     FAKE_HARNESS_SMALL_RC       exit code of small_start (default 0)
     FAKE_HARNESS_SMALL          "0": small_capable() is false (default: true)
     small_start logs "small <state_dir> <the prompt's first line>" to FAKE_HARNESS_LOG.
   S25 (roles, not a capability line: `harness.py roles` exits 0 when on, 1 when off):
     FAKE_HARNESS_ROLES          "0": roles_capable() is false (default: true)
   PROVIDER_VARS names the variables that harness.py removes from every backend's child (the fake's own).
   The fake replays each scripted event as one raw line on stdout too (its "raw log"), appends the events to
   events.jsonl (a scripted `start` event gains `profile`: the state dir's profile file, else $SCHED_PROFILE, else
   anthropic), and returns the exit code. It reads no credential. Its events() has nothing to rebuild from and returns
   events.jsonl as it is.

5. matches: this fake matches run-session.sh's own command line only ("run-session.sh ... <unit>" at its end);
   Claude Code's also matches a bare "claude -p /node <unit>".
"""
import json
import os
import re
import sys

NAME = "fake"
ALL = ["usage", "resume", "bg-wait", "role_sessions"]
ALL = ALL + ["role_session:tester", "role_session:implementer", "role_session:reviewer"]  # S36: the per-role capabilities (FAKE_HARNESS_CAPS can omit them)


def capabilities():
    v = os.environ.get("FAKE_HARNESS_CAPS")
    return list(ALL) if v is None else [c for c in v.split(",") if c]


def skill_command(skill, args, shipped=False):
    return ("/%s %s" if shipped else "/fake:%s %s") % (skill, args)


def matches(cmdline, unit):
    return re.search(r"run-session\.sh .* %s( |$)" % re.escape(unit), cmdline) is not None


def preflight():
    return "fake harness: no credential" if os.environ.get("FAKE_HARNESS_PREFLIGHT") == "fail" else None


def profile():
    return os.environ.get("SCHED_PROFILE") or "anthropic"


def _profile(state_dir):
    """The state dir's profile file (run-session.sh writes it before the harness starts), else this process's setting."""
    try:
        with open(os.path.join(state_dir, "profile")) as f:
            name = f.read().strip()
    except OSError:
        name = ""
    return name or profile()


def _log(*words):
    p = os.environ.get("FAKE_HARNESS_LOG")
    if p:
        with open(p, "a") as f:
            f.write(" ".join(words) + "\n")


def _replay(state_dir, script, rc):
    if script:
        name = _profile(state_dir)
        with open(script) as src, open(os.path.join(state_dir, "events.jsonl"), "a") as out:
            for line in src:
                if line.strip():
                    line = line.rstrip("\n")
                    sys.stdout.write(line + "\n")
                    try:
                        e = json.loads(line)
                    except ValueError:
                        e = None
                    if isinstance(e, dict) and e.get("type") == "start":
                        e["profile"] = name
                        out.write(json.dumps(e) + "\n")
                    else:
                        out.write(line + "\n")
        sys.stdout.flush()
    return int(rc)


def start(worktree, state_dir, prompt, system_prompt, plugin):
    _log("start", state_dir, prompt)
    return _replay(state_dir, os.environ.get("FAKE_HARNESS_SCRIPT"), os.environ.get("FAKE_HARNESS_RC", "0"))


def resume(worktree, state_dir, session_id, prompt):
    _log("resume", state_dir, session_id, prompt)
    script = os.environ.get("FAKE_HARNESS_RESUME_SCRIPT") or os.environ.get("FAKE_HARNESS_SCRIPT")
    rc = os.environ.get("FAKE_HARNESS_RESUME_RC", os.environ.get("FAKE_HARNESS_RC", "0"))
    return _replay(state_dir, script, rc)


def events(state_dir):
    try:
        with open(os.path.join(state_dir, "events.jsonl")) as f:
            return [json.loads(l) for l in f if l.strip()]
    except OSError:
        return []


def small_start(state_dir, prompt):
    _log("small", state_dir, prompt.split("\n", 1)[0])
    script = os.environ.get("FAKE_HARNESS_SMALL_SCRIPT") or os.environ.get("FAKE_HARNESS_SCRIPT")
    return _replay(state_dir, script, os.environ.get("FAKE_HARNESS_SMALL_RC", "0"))


def small_capable():
    return os.environ.get("FAKE_HARNESS_SMALL") != "0"


PROVIDER_VARS = ("FAKE_HARNESS_TOKEN",)


def roles_capable():
    return os.environ.get("FAKE_HARNESS_ROLES") != "0"


DISPATCH_KEYS = ("id", "label", "agent", "model_asked", "effort_asked", "model", "models", "input_tokens", "output_tokens",
                 "cache_read_tokens", "cache_write_tokens", "cost_usd", "started", "ended", "wall_s")


def dispatches(state_dir):
    """The "dispatch" events of the fake's events.jsonl (its script's), each as exactly DISPATCH_KEYS: a key the event lacks
    is null. A line that is no JSON object is skipped; [] without the file."""
    out = []
    try:
        with open(os.path.join(state_dir, "events.jsonl")) as f:
            for line in f:
                try:
                    e = json.loads(line)
                except ValueError:
                    continue
                if isinstance(e, dict) and e.get("type") == "dispatch":
                    out.append({k: e.get(k) for k in DISPATCH_KEYS})
    except OSError:
        return []
    return out


# S32 (additive): start and resume take the route's model id and effort (a pool's route.json, from harness.py); the log line gains
# " model=<id> effort=<effort>" only when a model was given, so every earlier call logs as before. S33: a start whose state folder
# holds request.json (a role session) appends " agent=<agent> role=<guard>" (request.json's agent and guard) after them. These definitions replace the
# two above; with neither argument they run those unchanged.
_start_plain, _resume_plain = start, resume


def _role_request(state_dir):
    """S33: the state folder's request.json (a role session's named agent and guard) as a dict, else None."""
    try:
        with open(os.path.join(state_dir, "request.json")) as f:
            r = json.load(f)
    except (OSError, ValueError):
        return None
    return r if isinstance(r, dict) else None


def start(worktree, state_dir, prompt, system_prompt, plugin, model=None, effort=None):
    if model is None:
        return _start_plain(worktree, state_dir, prompt, system_prompt, plugin)
    words = ["model=%s" % model, "effort=%s" % effort]
    req = _role_request(state_dir)
    if req is not None:
        words += ["agent=%s" % req.get("agent"), "role=%s" % req.get("guard")]
    _log("start", state_dir, prompt, *words)
    return _replay(state_dir, os.environ.get("FAKE_HARNESS_SCRIPT"), os.environ.get("FAKE_HARNESS_RC", "0"))


def resume(worktree, state_dir, session_id, prompt, model=None, effort=None):
    if model is None:
        return _resume_plain(worktree, state_dir, session_id, prompt)
    _log("resume", state_dir, session_id, prompt, "model=%s" % model, "effort=%s" % effort)
    script = os.environ.get("FAKE_HARNESS_RESUME_SCRIPT") or os.environ.get("FAKE_HARNESS_SCRIPT")
    rc = os.environ.get("FAKE_HARNESS_RESUME_RC", os.environ.get("FAKE_HARNESS_RC", "0"))
    return _replay(state_dir, script, rc)
