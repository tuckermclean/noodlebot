# S25 — codex-backend

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S08 | S26, S29, S36, S42 | M |

**Owns:** `scheduler/harnesses/codex.py` (new: the Codex backend: the `codex` command lines of a start and a resume,
the translation of Codex's JSON lines into the normalised events, its capabilities, `skill_command`, `matches`,
`preflight` and `log_stat`, the model and effort options of its start and resume and its effort table, its built-in
profile name `codex` and the provider variables it names); in
`scheduler/harness.py`, the `codex` name of `SCHED_HARNESS`, the `roles` capability, the removal before a start of the
provider variables every backend names, the session's recorded harness (`<state-dir>/harness`) and the choice of
backend by it for the operations given a state folder, and their lines in the docstring; in
`scheduler/run-session.sh`, writing `<state-dir>/harness`; in `scheduler/harnesses/claude_code.py` and the fake harness
`scheduler/testdata/harness/`, the `roles` capability and the list of provider variables each names; in
`scheduler/loop.sh`, the `roles` check (the session kinds a harness without it does not start, and its status-log line)
and its line in the header comment; the Codex column of `scheduler/harnesses/README.md` (now implemented) and the
`roles` capability in its `op:capabilities` row, and the Codex line of the harness part of `README.md`; the fixtures
`scheduler/testdata/harness/codex/` (new: a fake `codex` command, recorded Codex output and a README naming each
file's source); `scheduler/harness-s25.test.sh` (new), `scheduler/loop-s25.test.sh` (new) and their lines in the
`Makefile`'s `TESTS`.
**Resolves:** #344

## Purpose
After this node Codex is a second harness backend. `SCHED_HARNESS=codex` runs a session with `codex exec` in its
worktree, non-interactively, on the owner's own ChatGPT login (a subscription with usage windows, never a metered
OpenAI API key), and turns Codex's machine-readable output into S08's normalised `events.jsonl`, so the loop, the
throttle, the API, the status issue and the site read a Codex session the way they read a Claude one. Given a model
and an effort (S26 gives each session its role's, from the model policy), the backend runs Codex with them, so Codex
sessions follow the model ladder as Claude sessions do. The backend
reports its capabilities honestly: what Codex lacks is off, not faked. Node builds rely on Claude Code's role subagents,
so a new capability, `roles`, is off for Codex until S29's recorded run shows otherwise, and the loop starts no session
kind that dispatches role agents under a harness without it: an issue triage can run under Codex, a node build cannot
yet. Each session records its harness, so a runtime root that holds both Claude and Codex sessions reads each through
its own backend.

## Tests
- `scheduler/harness-s25.test.sh` (new), with the fake `codex` of `scheduler/testdata/harness/codex/` on `PATH` (it
  records its argv, cwd and environment and replays a chosen recorded output) and a scratch `CODEX_HOME` holding a
  marker login:
  - A start runs `codex exec` with the JSON-lines output in the worktree with the prompt, approvals off, the rendered
    system prompt given through Codex's instructions configuration and the plugin's skills reachable, and leaves the
    worktree's tracked files unchanged; a resume runs `codex exec resume <session id>`; both write `session.rc`.
  - The argv of a start and of a resume, for a model given as each of three marker GPT model names (standing for the
    models a profile maps `haiku`, `sonnet` and `opus` to) with each of the five efforts (`low`, `medium`, `high`,
    `xhigh`, `max`), carries `--model <that model>` and `-c model_reasoning_effort=<level>` with the level of Changes
    8's table; with no model and no effort given it carries neither option.
  - Each recorded output (a normal end; a tool use of each item kind: a command, a file change, an MCP tool call, a web
    search; an agent message; a usage limit with a reset time; a usage limit without one; another error; a resumed log;
    a truncated last line) gives the events of S08's schema listed in Changes 3, and `events.jsonl` rebuilt from the raw
    log equals the one written live.
  - `harness.py capabilities` under `SCHED_HARNESS=codex` names `resume` and `usage` and not `bg-wait` or `roles`;
    `harness.py small` exits 1; under the Claude Code backend and the fake harness `roles` is on, and the fake harness
    can be configured without it.
  - The Codex child's environment holds no variable the Claude Code backend names (`CLAUDE_CODE_OAUTH_TOKEN`,
    `ANTHROPIC_*`), no forge token, and no `OPENAI_API_KEY` or `CODEX_API_KEY`, each set in the parent with a marker;
    the marker of the Codex login appears in no argv, event, log, state file or prompt.
  - `harness.py preflight` passes when `codex login status` reports a ChatGPT login and fails with a message naming
    Codex when it reports no login or an API-key login.
  - A session started under the Codex backend records `codex` in `<state-dir>/harness` and `<state-dir>/profile`, its
    `start` events carry `profile: codex`; `harness.py events` and `log-stat` of a state folder use the backend its
    `harness` file names, so with `SCHED_HARNESS=codex` a Claude session's folder still reads through the Claude Code
    backend, and a folder with no `harness` file reads as `claude-code`; `SCHED_HARNESS=codex` with `SCHED_PROFILE`
    naming another profile makes `preflight` exit 2 with a message.
  - The harness README's `op:capabilities` row names `roles` for every column, its Codex column holds the effort table,
    and the README's harness line names `SCHED_HARNESS=codex` and that it runs no role-dispatching session yet.
- `scheduler/loop-s25.test.sh` (new), the node's one end-to-end case, with the fake forge and the fake `codex`: a loop
  with `SCHED_HARNESS=codex`, a ready node and an issue labelled for triage starts the triage under Codex and does not
  start the node (no start used, no turn taken, no FAILED), and its status log says once
  `harness codex lacks roles: ... off`.
- The recorded output under `scheduler/testdata/harness/codex/` is taken from a real `codex exec --json` run where one
  is available to the session, else built from Codex's published event schema at a named version; the folder's README
  says which, for each file. S29's real run adds the output it records.
- The existing suite (`harness.test.sh`, the `loop*`, `usage*`, `api*`, `report*` and `site*` tests) passes with its
  expectations unchanged.

## Changes
1. **The backend (`scheduler/harnesses/codex.py`).** It exports S08's contract (`NAME`, `capabilities()`,
   `skill_command()`, `matches()`, `preflight()`, `start()`, `resume()`, `events()`, `log_stat()`). A start runs
   `codex exec` with JSON-lines output on stdout (the raw log `session.jsonl`), in the worktree, with approvals off and
   the sandbox settings a session needs (writing in its worktree and state folder, the forge CLI's network), as Claude
   Code's permission mode gives today; the rendered system prompt (`unattended.md`) reaches it through Codex's
   instructions configuration and the plugin's skills through Codex's skill folders, by means that change no tracked
   file of the worktree. A resume runs `codex exec resume <session id>` with the prompt, appending to the same raw log.
   `skill_command` names a skill as Codex does (`$node B03`), and `matches` matches the scheduler's own
   `run-session.sh` wrapper. The model and effort are Changes 8's; the argv the backend uses is recorded in the harness
   README. *S25-AC-1.*
2. **Credentials.** The session runs on the login Codex keeps in its usual place (`$CODEX_HOME`, default `~/.codex`),
   which only the `codex` command reads; the scheduler never reads, copies or prints it. Each backend names its
   provider variables, and `harness.py` removes the variables every backend names from the child's environment before
   any backend's start; the Codex backend also removes `OPENAI_API_KEY` and `CODEX_API_KEY`, so a session can never
   fall back to a metered API key, and the forge tokens stay unset as `run-session.sh` leaves them. `preflight` runs
   `codex login status` and passes only for a ChatGPT login. *S25-AC-4, S25-AC-5.*
3. **The translation.** Codex's JSON lines become S08's events: `thread.started` gives `start` with its thread id;
   a started or completed `item.*` of a command, file change, MCP tool call or web search gives `tool` and
   `tool_result`; an agent message gives `text`; `turn.completed` gives `result` with `cost` and `turns` null (Codex
   reports tokens, not cost); `turn.failed` and `error` give a `result` with an error subtype, whose `limit` is true
   when it names the usage limit, preceded by a `usage` event with status `rejected` and the reset time it carries
   (null when none); a plan-limit reading in the output, when Codex gives one, is a `usage` event whose 5-hour and weekly
   windows are named `five_hour` and `seven_day`; any other well-formed line is `other` and a line that is no JSON
   object is `garbled`. A rebuild from the raw log equals the live file, as S08 requires. *S25-AC-2.*
4. **Capabilities.** The Codex backend reports `resume` and `usage` on, `bg-wait` off, and no small-model start (S09's
   pickup off under it). A new capability, `roles` (the harness dispatches the repository's role agents, each with its
   own model and effort), is on for Claude Code and the fake harness (configurable there) and off for Codex. *S25-AC-3.*
5. **The roles check (`scheduler/loop.sh`).** Under a harness without `roles` the loop starts no node build, follow-up,
   node-PR update or feedback, or spec- or adoption-PR update or feedback (the kinds whose skill dispatches role agents),
   fresh or resumed: such a unit keeps its place, uses no start, takes no turn and writes no FAILED, and the loop says
   once per loop start `harness <name> lacks roles: node builds, updates and feedback off`. An issue triage and an
   adoption session of the first, area or plan mode start as usual. *S25-AC-6.*
6. **The session's harness and profile.** `run-session.sh` writes the backend's name to `<state-dir>/harness` before
   the harness starts. `harness.py`'s operations given a state folder (`events`, `log_stat`, `resume`) use the backend
   that file names (none: `claude-code`), so `usage.py`, `api.py`, `report.py`, `site.py` and `status.sh` read every
   session through its own backend whatever the loop's `SCHED_HARNESS`. The Codex backend's built-in profile is `codex`:
   its sessions record it in `profile` and their `start` events, so its usage readings are kept under `codex`, never
   `anthropic`; with `SCHED_HARNESS=codex`, a `SCHED_PROFILE` naming another profile is an error at loop start.
   *S25-AC-5, S25-AC-7.*
7. **Documentation.** The harness README's Codex column describes what the backend does (its argv, its events, its
   capabilities, the login), and its `op:capabilities` row names `roles` for each harness; the README's harness part
   names `SCHED_HARNESS=codex`, the login it uses and that role-dispatching sessions do not run under it yet.
   *S25-AC-8.*
8. **Model and effort.** The backend's start and resume take an optional model (a GPT model name, as a codex profile
   maps a tier to it, S26) and an optional effort (one of the model policy's five levels, S23). A given model is passed
   as Codex's model option, `--model <model>`; a given effort as its reasoning-effort setting,
   `-c model_reasoning_effort=<level>`. Codex's levels are `minimal`, `low`, `medium`, `high` and `xhigh` (its
   documentation at the version the fixtures name), and an effort Codex does not support is mapped by a table in the
   backend to its nearest supported level, never refused by the check: `low`, `medium`, `high` and `xhigh` are passed
   as themselves and `max` as `xhigh`; `minimal` is never chosen. The table rather than a refusal keeps one policy file
   valid under every profile, so a profile switch to Codex (S28) never holds starts on an effort alone. With no model
   and no effort given, neither option is passed and Codex's configured default runs, as for a session with no model
   policy. The harness README's Codex column holds the table. *S25-AC-10.*

## Gate
- **S25-AC-1** — With the fake `codex`, a start under `SCHED_HARNESS=codex` runs `codex exec` with JSON-lines output in the worktree with the prompt, approvals off, the system prompt through Codex's instructions configuration and the plugin's skills reachable, changing no tracked file of the worktree; a resume runs `codex exec resume <session id>`; both write `session.rc`. *Verify:* `sh scheduler/harness-s25.test.sh`.
- **S25-AC-2** — Each recorded output (a normal end, each tool item kind, an agent message, a usage limit with and without a reset, another error, a resumed log, a truncated last line) gives the events of Changes 3, a usage limit giving a `rejected` `usage` event with its reset and a `result` with `limit` true, and the rebuilt `events.jsonl` equals the live one. *Verify:* `sh scheduler/harness-s25.test.sh`.
- **S25-AC-3** — Under `SCHED_HARNESS=codex`, `harness.py capabilities` names `resume` and `usage` and not `bg-wait` or `roles`, and `harness.py small` exits 1; under the Claude Code backend and the default fake harness `roles` is on. *Verify:* `sh scheduler/harness-s25.test.sh`.
- **S25-AC-4** — The Codex child's environment holds none of the Claude Code backend's provider variables, no forge token and no `OPENAI_API_KEY` or `CODEX_API_KEY`, each set in the parent with a marker, and the Codex login's marker appears in no argv, event, log, state file or prompt. *Verify:* `sh scheduler/harness-s25.test.sh`.
- **S25-AC-5** — `harness.py preflight` under `SCHED_HARNESS=codex` passes when `codex login status` reports a ChatGPT login and exits non-zero with a message naming Codex for no login, an API-key login, or a `SCHED_PROFILE` naming another profile. *Verify:* `sh scheduler/harness-s25.test.sh`.
- **S25-AC-6** — A loop with `SCHED_HARNESS=codex`, a ready node and an issue labelled for triage starts the triage under Codex and not the node (no start used, no turn, no FAILED), and its status log says once that harness codex lacks roles. *Verify:* `sh scheduler/loop-s25.test.sh`.
- **S25-AC-7** — A Codex session records `codex` in `<state-dir>/harness` and `<state-dir>/profile` and its `start` events; `harness.py events` and `log-stat` of a state folder use the backend its `harness` file names (none: `claude-code`), so a Claude session's folder reads through the Claude Code backend under `SCHED_HARNESS=codex`. *Verify:* `sh scheduler/harness-s25.test.sh`.
- **S25-AC-8** — The harness README's `op:capabilities` row names `roles` in every column, and the README's harness line names `SCHED_HARNESS=codex` and that role-dispatching sessions do not run under it yet. *Verify:* `sh scheduler/harness-s25.test.sh`.
- **S25-AC-9** — The existing suite passes with its expectations unchanged. *Verify:* the PR's CI run of `make test`.
- **S25-AC-10** — For a model given as each of three marker GPT model names and each of the efforts `low`, `medium`, `high`, `xhigh` and `max`, a start's and a resume's argv carry `--model <that model>` and `-c model_reasoning_effort=<level>`, the level being the effort itself and `xhigh` for `max`; with neither given the argv carries neither option; the harness README's Codex column holds that table. *Verify:* `sh scheduler/harness-s25.test.sh`.

## Risks
- Codex's JSON-lines schema, its usage-limit wording and its reset field are described from its documentation; where no
  real run was available the fixtures follow the published schema, and S29's real run is what confirms them. A shape
  the backend does not know becomes `other`, never a guessed event.
- Codex may report no plan-limit reading before its limit is hit; then the throttle sees only the rejection, holds
  nothing ahead of it, and the limit exit is what stops a session.
- Running with approvals off and the sandbox opened for the forge CLI gives a Codex session the same reach as a Claude
  session under `--permission-mode auto`; the worktree rules of `unattended.md` hold it, not a sandbox.
- The Codex login lives in Codex's own folder, not `~/.config/noodlebot/`: the scheduler only asks `codex login status`
  and never reads the file, but any process of the user could; S26 adds the rule that sessions never read it.
- Which efforts a GPT model takes is the model's: one that refuses `xhigh` (or a mapped model that does not exist) ends
  the session with the refusal in its record, a failed start as S23-AC-8 treats a refused tier, never another model or
  level in its place; the owner then maps that tier to a model that takes it.
- `agnostic.test.sh` forbids Claude Code names outside `claude_code.py`, which is why each backend names its own
  provider variables and `harness.py` removes their union.
