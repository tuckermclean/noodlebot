# Harness backends

The scheduler reaches the agent harness only through `scheduler/harness.py` (S08). A backend is a Python module in this
folder (`claude_code.py`, the first; `codex.py`, S25) or the fake harness of `scheduler/testdata/harness/fake.py` (its header is the
contract). `$SCHED_HARNESS` chooses it: unset or `claude-code`, `codex` (S25: implemented from its schema at rust-v0.175.0; run for real by S29, see Roles and session kinds under Codex) or `fake`; any other name exits 2 with a message.

A backend exports `NAME`, `capabilities()`, `skill_command()`, `matches()`, `preflight()`, `start()`, `resume()`,
`events()` and `log_stat()`, and optionally `match_pattern()` (`matches()` as a `grep -E` pattern; without it callers ask
`matches()` each time) and the `types=` argument of `events()` (only the events of those types, so the raw lines that cannot
hold one may be skipped; without it `harness.py` filters); `harness.py` re-exports each as a function and as a CLI subcommand (`harness.py skill-command ...`). The
raw log `session.jsonl` is the harness's own stream (stdout of `run-session.sh`, set up by the loop); only the backend
reads it, and writes the normalised log `events.jsonl` next to it as the session runs. `events()` rebuilds
`events.jsonl` from the raw log (and `session.stderr` for `cutoff`) when it is missing or behind the raw log (the
Claude Code backend records the raw size it has covered in `events.pos`; its recorder holds `events.lock` while the
session runs, so a rebuild never replaces `events.jsonl` under it). `events(state_dir, write=False)` (CLI `events --no-write`)
translates the raw log in memory and creates no file, lock included: the readers that must write nothing into a
state directory use it (`api.py`, `report.py`, `usage.py`, `status.sh`); the loop's own reads (`loop.sh` `hev`) use `events`.

A backend also names its provider variables (`PROVIDER_VARS`, S25 D5), which `harness.py` removes from the environment before a start, a resume or a small start of any backend, and says whether its sessions dispatch role agents (`roles_capable()`, S25 D1). It may also refuse the selected profile (`profile_refused()`): `preflight` then exits 2, and 1 for any other failure (S25 AC-5). The session's backend is recorded in its state folder (S25 D6): `run-session.sh` writes `harness.py name` to `<state-dir>/harness` before a start, and before a resume whose folder records none (a resume keeps the file it has); `small-start` writes it before its run. `events`, `log-stat`, `resume` and `exec-resume` given a state folder use the backend that file names, and a resume's `record` the same backend; with no file, or a name that is no backend, that is `claude-code`. So each reader (`api.py`, `report.py`, `usage.py`, `status.sh`) reads a session through its own backend, whatever `$SCHED_HARNESS` is.

## Inventory

Every place core starts, resumes, recognises or reads a session on the node base (5ca8771, after P03), what it reads
and the interface operation that serves it. Capabilities (`usage`, `resume`, `bg-wait`) are served by `capabilities`; `roles` is not one of them (S25 D1): the loop's roles check is a row of its own.

| Call site | What it does | What it reads | Operation |
|---|---|---|---|
| `loop.sh` `launch` (~l.513-521) | starts a session with `run-session.sh` under setsid | the prompt and `unattended.md` it renders; writes `session.jsonl`, `session.stderr`, `session.rc` | `start` |
| `loop.sh` `resume_idle` (~l.455-472) | resumes a limit-idle conversation in the same worktree, appending to the same log | the session id of the last start event, the prompt in `resume-prompt.md`; writes the number of start events so far to `resume.starts` (~l.462) | `resume` |
| `loop.sh` skill choice (~l.828-831) | names the node skill in the start prompt (`/noodlebot:node` or the repository's own `/node`) | whether `origin/main` ships `.claude/skills/node` | `skill_command` |
| `loop.sh` `start_triage` (~l.535) | names the triage skill in the start prompt (`/noodlebot:triage <n>`) | the issue number | `skill_command` |
| `loop.sh` `start_update` (~l.561) | names the triage skill in its update form in the start prompt (`/noodlebot:triage --update <n>`) | the pull request number | `skill_command` |
| `loop.sh` credential check (~l.175) | refuses to start the loop without the selected profile's session credential | the selected profile's credential: the built-in `anthropic` profile's `~/.config/noodlebot/oauth-token`, a configured profile's `TOKEN_FILE`, or none for `AUTH=none` (exists, readable) | `preflight` |
| `run-session.sh`, `usage.py` (S18) | the selected inference profile: its endpoint, credential and model aliases in the child's environment, and the profile each usage reading is kept under | `$SCHED_PROFILE` (unset: `anthropic`), `~/.config/noodlebot/profiles/<name>`, each session's `profile` file and its `start` events | `profile` |
| `loop.sh` `alive` (~l.201-205) | is this pid that unit's session (guards pid reuse) | `/proc/<pid>/cmdline` | `matches` (as a pattern the loop asks for once per start, `harness.py match-pattern`, when the backend has one) |
| `loop.sh` `limit_exit` (~l.209-222) | the session ended by the plan's usage limit (no start used up) | last 400 KB of the log: the last usage reading's status, the last result's text and subtype | `events` |
| `loop.sh` `idle_by_limit`, `idle_tail` (~l.225-262) | the log ends with the usage limit and has a reset time; the session id to resume | last 400 KB of the log: the last line (unknown when unparseable), usage status and reset time; the last init session id anywhere in the log | `events` |
| `loop.sh` `bg_cut_off` (~l.264-269) | the CLI stopped background tasks still running after the last turn (no start used up) | the last 100 KB of `session.stderr` | `events` |
| `loop.sh` `ended`, resume check (~l.295-306) | the resumed session wrote a start of its own | the number of start events, against the count in `resume.starts` taken before the resume (a count of events, no longer a byte offset of the raw log) | `events` |
| `loop.sh` background-wait cut-off check and throttle (~l.264, ~l.1004-1007) | features that exist only if the harness has them: usage readings, resume, the background-wait setting | which capabilities are on | `capabilities` |
| `loop.sh` roles check (S25 D7, ~l.428-431) | a harness without roles starts no node build, update or feedback session, fresh or resumed (the unit is not queued and takes no turn); said once at start | whether the backend has roles: `harness.py roles` (exit 0 or 1) | `roles_capable` |
| `loops.sh` (~l.221) | a loop's live sessions listed for `loops.sh` status and stop | `/proc/<pid>/cmdline` of each `session.pid` | `matches` |
| `status.sh` (~l.40) | which node sessions of a loop are live | `/proc/<pid>/cmdline` | `matches` |
| `status.sh` (~l.43-65) | the last four actions of a live session | tool uses (name, description or command or file or skill, subagent marker) and result (subtype, turns) of the log | `events` |
| `api.py` `session_of` (~l.543-548) | the log's size and last-modified time shown in the session record | size and mtime of the raw log `session.jsonl` | `log_stat` |
| `status.sh` (~l.43-45) | a live session's log size (`du -h`) and last write (`date -r`) | size and mtime of the raw log | `log_stat` |
| `usage.py` `readings` (~l.33) | skips sessions whose log was not written in the last 7 days | mtime of the raw log (not of `events.jsonl`, whose mtime changes on a rebuild) | `log_stat` |
| `loop.sh` `stop_idle` (~l.415-421) | stops an idle session: `pgrep -P` and TERM to the children of `run-session.sh` (the agent CLI; the recorder ignores TERM) | the process tree of the scheduler's own `run-session.sh` | none: `run-session.sh`'s process is the scheduler's own, not the harness's |
| `loop.sh` `resume_idle` (~l.448-449) | the argv and cwd of the idle `run-session.sh`, to start it again | `/proc/<pid>/cmdline` and `cwd` of the scheduler's own `run-session.sh` | none: `run-session.sh`'s process is the scheduler's own, not the harness's |
| `run-session.sh` | one unattended session: forge tokens unset, start or resume, `session.rc` written atomically; the harness's name written to `<state-dir>/harness` first, unless a resume's folder already records one (S25 D6) | the start prompt and `unattended.md`, or the session id and `resume-prompt.md` | `start`, `resume`, `name` |
| pickup run (S09) | one small-model, no-tools, one-turn session that sorts the owner's items, run in the foreground with its stdout appended to `pickup/<ts>/session.jsonl` | the prompt file's text; writes `events.jsonl` as `start` does, and `<state-dir>/harness` (S25 D6) | `small_start` (CLI `harness.py small-start <state-dir> <prompt-file>`; `harness.py small` exits 0 and names the small model when the backend has it, 1 when not; not an entry of `capabilities`) |
| `usage.py` `readings` (~l.28-50) | the plan's usage windows of every session changed in the last 7 days | each usage reading: windows, status, utilization, reset | `events` |
| `api.py` `session_alive` (~l.245-255) | whether a node or issue unit has a live session | `/proc/<pid>/cmdline` | `matches` |
| `api.py` `at_limit` (~l.258-298) | a live session idle at the usage limit (the idle-limit state) | the last line of the log, usage status and reset time | `events` |
| `api.py` `scan_log` (~l.444-513) | the session's last events, pending wakeup, background tasks, last rejection | tool uses (time, text, name, subagent, wakeup delay, background), tool results (background id), task completions, results (subtype), usage rejections (reset) | `events` |
| `api.py` `session_of` (~l.537-560) | the session record the API shows | the log through `scan_log`, the pid file through `session_alive` | `events` |
| `report.py` process match (~l.286-289) | the running sessions listed on the status issue | `/proc/<pid>/cmdline` | `matches` |
| `report.py` `narration` (~l.293-319) | the orchestrator's latest text and the subagent it waits on | text of the orchestrator, running `Agent` or `Task` tool uses against their results, result subtypes | `events` |
| `report.py` `last_result` (~l.322-333) | the closing message of a session | the last result's text | `events` |
| `report.py` `cost_turns`, `cost_text` (~l.348-380; callers ~l.511, 513, 792, 1260) | cost and turns of a task's sessions | cost and turns of the well-formed results of the whole log | `events` |
| `site.py` `alive` (~l.153-166) | whether a unit's session is live, for the status site | `/proc/<pid>/cmdline` | `matches` |

## Event schema

`events.jsonl`: one JSON object per line, always with `t` (the raw line's `timestamp` string verbatim, else null; never
the wall clock, so that a rebuild equals the live file) and `type`. A line with several blocks gives several events, in
order. Readers must not rely on more fields than listed. The Claude Code backend writes each line as ASCII-escaped JSON (`\uXXXX`), so a lone
surrogate of a cut string is written too; a raw line whose events cannot be made for any reason is one `garbled` event
and the lines after it are translated as usual (live and rebuilt alike; on stderr only the exception's type, never
event text). Events carry no offset into the raw log: a reader that needs "after this point" counts events (the loop's
`resume.starts` holds the number of `start` events before a resume). When a resume appends to a raw log whose last line
was cut (no newline at its end), the backend writes the newline first, so the resumed stream's first line is a line of
its own and its `start` is kept by a rebuild too.

| Type | Fields | One per |
|---|---|---|
| `start` | `session` | init line of the harness: the session id (a resumed session has one more per resume) |
| `usage` | `status`, `has_status`, `info_bad`, `reset`, `window`, `utilization`, `windows` | usage reading; `status` is null both when absent and when null, `has_status` tells them apart (absent counts as allowed); `info_bad` is true when `rate_limit_info` is present but no object (the readers treat the line as unreadable); `windows` maps each window name to `{status, has_status, utilization, reset}` |
| `tool` | `id`, `name`, `text`, `text_full`, `label`, `subagent`, `background`, `delay`, `desc` | tool use; `text` the first line of its short input (cut to 200), `text_full` the same line uncut (api.py redacts, then cuts), `label` for the status script (cut to 100), `background` for a background `Bash` or `Agent`, `delay` of a `ScheduleWakeup` (a bool counts as 0 or 1), `desc` of an `Agent` or `Task` |
| `tool_result` | `id`, `subagent`, `bg_id` | tool result; `bg_id` the background task id it names |
| `text` | `text`, `subagent` | text block, whitespace collapsed, cut to 400 |
| `result` | `subtype`, `text`, `cost`, `turns`, `limit` | end of a turn: closing text, cost and turns when well formed (`turns`: a non-negative int that fits a float; `cost`: a finite number that fits a float; else null), whether it names a usage limit; no `subagent` field (a result line is the session's own, never a subagent's) |
| `task_done` | `ids` | background task completion |
| `cutoff` | none | session end with background tasks stopped by the CLI (last, once) |
| `other` | none | well-formed line that gave no other event (so the last event is the last line) |
| `garbled` | none | non-blank line that is no JSON object, or that cannot be read or translated (nested too deeply to parse, say); the last line is unknown |

### `small-start` and `small` (S09)

`small_start(state_dir, prompt)` runs one small-model, no-tools, one-turn session in the foreground (the pickup run). Claude Code:
`claude -p <prompt> --model haiku --tools "" --max-turns 1 --strict-mcp-config --disable-slash-commands --output-format stream-json --verbose`,
run in the state directory with the session credential, no plugin, no permission mode and no added system prompt. The raw stream goes
to stdout, `events.jsonl` is written as `start` does. `small_capable()` says whether the backend has it; it is not in `capabilities()`. Codex has none: `small` exits 1 and the pickup is off. The small-start run records `<state-dir>/harness` first (S25 D6).
S23: with `NOODLEBOT_MODELS` (the session's copy of the model policy file) and `NOODLEBOT_MODEL_ROLE` set, the small start uses the
pair of that role in the copy (the pickup run's role is `pickup`) in place of `--model haiku`: `--model <tier> --effort <effort>`.
`start` and `resume` add the role's `--model <tier> --effort <effort>` in the same way, and with `NOODLEBOT_MODELS` set their child
environment and the small start's have no `CLAUDE_CODE_SUBAGENT_MODEL` (S18 sets it otherwise), so the Agent tool's own model
parameter of each dispatch is what runs. Without the two variables the argv and the environment are the ones above.

### `roles` (S25 D1, D7)

`roles_capable()` says whether the backend's sessions may dispatch the repository's role agents, as a node build's, update's or feedback's skill does. Claude Code: yes. The fake harness: yes, unless `FAKE_HARNESS_ROLES=0`. Codex: no (S29's real run showed it off: see Roles and session kinds under Codex). A backend without the function has them. `harness.py roles` exits 0 when it has them and 1 when not. It is not a line of `capabilities()` (the S08 tests pin those lists), as `small` is not. `loop.sh` asks once per loop start; without roles it starts no node build, node-PR or spec/adoption-PR update, or feedback session, fresh or resumed, and says once `harness <name> lacks roles: node builds, updates and feedback off` (S25 D7). Triage and adoption sessions of the scaffold, area and plan modes start as usual.

### Roles and session kinds under Codex

This statement is from S29's recorded run: one node build and one issue triage under Codex, each started through `run-session.sh` on the owner's ChatGPT login and a scratch repository. Each line names a role or session kind, says whether it works under Codex, and gives the reason.

- tester: not under Codex. The recorded node build dispatched no role: it stopped at its first `git merge` (see the sandbox finding below), so whether Codex runs a tester as a separate agent, applies its model and effort or runs the tester budget hook is not shown.
- implementer: not under Codex. The record shows no dispatch (see the sandbox finding below), so whether Codex runs an implementer as a separate agent, with its own model and effort, is not shown.
- reviewer: not under Codex. The record shows no dispatch (see the sandbox finding below), so whether Codex runs a reviewer as a separate agent, and the independent review with it, is not shown.
- resolution review: not under Codex. It dispatches the reviewer, and the record shows no dispatch (see the sandbox finding below).
- node build and follow-up: not under Codex. The recorded node build stopped at its first `git merge` (see the sandbox finding below), before any brief, RED, GREEN, review or PR.
- node-PR update and feedback: not under Codex. It is a role-dispatching kind (S25 D1, D7), and under S25's sandbox it cannot commit, merge or branch in its worktree (see the sandbox finding below).
- spec- and adoption-PR update and feedback: not under Codex. It is a role-dispatching kind (S25 D1, D7), and under S25's sandbox it cannot commit, merge or branch in its worktree (see the sandbox finding below).
- issue triage: runs under Codex. The recorded triage completed on the scratch repository, though its `git fetch origin` in the worktree the loop made for it failed (exit 255, read-only; see the sandbox finding below). It worked around that by fetching with `git -C <clone> fetch origin` and making its spec branch in a new worktree, which was writable, then committed, opened spec PR #2 and commented on issue #1 on the fake forge.
- adoption mapping: runs under Codex. The same kind of skill session as issue triage, started as S25 set it; the record does not include one.
- pickup: not under Codex. There is no small-model start under Codex: `harness.py small` exits 1 (S25, S09).

**The sandbox finding.** Under S25's sandbox (`workspace-write`), Codex 0.175.0 makes the `.git` of the working directory read-only and, for a linked worktree, the worktree's own git directory (`<common dir>/worktrees/<name>`), although the common directory is passed with `--add-dir`. The recorded node build failed at its first `git merge` (`ORIG_HEAD.lock`: `Read-only file system`). A session cannot commit, merge or branch in the worktree the loop makes for it, so no node build, update or feedback session can run under Codex with that sandbox, whatever its roles do. The triage was affected too: its `git fetch origin` in the worktree the loop made for it failed with exit 255 (`cannot open '<clone>/.git/worktrees/issue-1/FETCH_HEAD': Read-only file system`); it then fetched with `git -C <clone> fetch origin` (the common directory) and made its spec branch in a new worktree, which was writable. The record calls this a defect of S25's sandbox arguments (`scheduler/harnesses/codex.py`).

**What the run covered.** One node build of a small scratch node, stopped at its first step, and one issue triage, completed; both on a scratch repository on the fake forge, with Codex 0.175.0 and model `gpt-6.2-sol` (Codex's default: no model or effort was given). The real output is in `scheduler/testdata/harness/codex/real/`. A later issue changes the sandbox and reruns this record, and this section follows its result.

**The capabilities.** Under Codex the capabilities are `resume` and `usage`; `roles` is off (`harness.py roles` exits 1), and there is no `skills` capability, since the triage completed.

### `dispatches` (C02)

`dispatches(state_dir)` gives, for each subagent the session dispatched (each `Agent` or `Task` tool use of the main thread,
in dispatch order), one object with the keys `id` (the tool use's id), `label` (the `description` it gave), `agent` (its
`subagent_type`), `model_asked` and `effort_asked` (the `model` and `effort` the dispatch itself set, null when it set none),
`model` (the model ID its messages name; when they name more than one, the one with the most output tokens), `models` (every
model ID its messages name, in order of first use), `input_tokens`, `output_tokens`, `cache_read_tokens`, `cache_write_tokens`
(the cache-creation count), `cost_usd`, `started` and `ended` (UTC times, ISO 8601) and `wall_s` (seconds from `started` to
`ended`). `started` is the time of the dispatch's own line. `ended` is the later of its result's line and its last message's
(a background dispatch's result is its `task_notification`, a line's time its `timestamp`, else its `written_at`); a dispatch
with neither a result nor a message has `ended` and `wall_s` null. `harness.py dispatches <state-dir>` prints one such object
per line, in order, and nothing for a state folder without a raw log. The fake harness gives the dispatches its script
describes (its `dispatch` events, with the same keys); Codex has none (`[]`).

Claude Code counts the tokens from the dispatch's transcript, not from the raw log: the record Claude Code keeps of each subagent
at `$CLAUDE_CONFIG_DIR` (else `~/.claude`) under `projects/<session cwd with "/" and "." written "-">/<session id>/subagents/agent-<agent id>.jsonl`.
The raw log gives the session id and cwd (its init line) and the agent id (its `task_started` line, or the `agentId` of its
result); the transcript is found from them. The raw log's own usage is not a count of the output: stream-json writes it as it
stood when the message's first content block was sent, so its `output_tokens` is far below the final count. Each message is
counted once, by its message id, with the usage of its last entry (the transcript repeats a message once per content block).
Without a transcript, `input_tokens`, `cache_read_tokens` and `cache_write_tokens` are summed over the raw log's distinct
messages of the dispatch and `output_tokens` and `cost_usd` are null. The main thread's messages are never counted.

A count that one of the dispatch's messages lacks makes its sum null: an unknown count is null, never 0, and a count it
records as 0 stays 0. A dispatch whose transcript is missing, or one of whose messages has no output count, has
`output_tokens` and `cost_usd` null, with its other counts still summed.

`cost_usd` is the sum over the dispatch's messages of each count times the price of the message's model, from the price
table of `scheduler/harnesses/claude_code.py` (`PRICES`, dated by `PRICES_DATE` = 2026-12-08): `claude-opus-5-5` at $4 input,
$20 output, $0.20 cache read, $5 cache write for 5 minutes and $8 for 1 hour per million tokens; `claude-sonnet-5-5` at $2
input, $10 output, $0.10 cache read, $2.50 cache write for 5 minutes and $4 for 1 hour. The table has no Haiku model: a dispatch
run on a model the table lacks has `cost_usd` null and its token counts kept. `cost_usd` is null too when a message's cache
writes have no 5-minute and 1-hour split that adds up to its `cache_creation_input_tokens`. The table is kept by hand: prices
change and models appear, and its date says how old it is.

## Across harnesses

One row per operation of `harness.py` and per event type. Claude Code is implemented; Codex is implemented (S25) from its schema
at rust-v0.175.0, run for real by S29 (see Roles and session kinds under Codex); Pi and OpenCode are described from their documentation only, not tried. "none: capability off" means the harness has no such thing and the
loop turns the feature off (`harness <name> lacks <capability>: <feature> off`).

| Row | Claude Code | Codex | Pi | OpenCode |
|---|---|---|---|---|
| `op:start` | `claude -p <prompt> --output-format stream-json --verbose --plugin-dir <dir> --append-system-prompt <text>` ([headless](https://code.claude.com/docs/en/headless)) | `codex exec --json --sandbox workspace-write -c approval_policy="never" -c sandbox_workspace_write.network_access=true --add-dir <state dir> [--add-dir <git common dir>] [--add-dir <worktree's own git dir>] -c developer_instructions=<system prompt, a TOML string> [--model <model>] [-c model_reasoning_effort=<level>] <prompt>` in the worktree, with stdin on /dev/null (S25 D4; S29 adds the worktree's own git directory when it is not the common one, since Codex 0.175.0 makes `.git` paths read-only inside writable roots; the prompt is the last argument; the plugin's skills are `.agents/skills/noodlebot-<skill>` links excluded through git, so no tracked file changes). Effort, when given (`--model` and `-c model_reasoning_effort=<level>` only then): `low` → `low`, `medium` → `medium`, `high` → `high`, `xhigh` → `xhigh`, `max` → `xhigh` ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `pi -p <prompt>` (final text only) or `pi --mode json <prompt>` (JSON lines) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)); system prompt: its instructions file `AGENTS.md` or `CLAUDE.md` (`-nc` turns it off); plugin: skill folders with a SKILL.md in `.agents/skills/`, `~/.agents/skills/`, or `--skill <path>` ([skills](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md)) | `opencode run "<prompt>"`; machine-readable output: not documented ([cli](https://opencode.ai/docs/cli/)); system prompt: not documented for `run` ([cli](https://opencode.ai/docs/cli/)); plugin: skill folders `.opencode/skills/<id>/SKILL.md` (also `~/.config/opencode/skills`, `.claude/skills`, `.agents/skills`) ([skills](https://opencode.ai/docs/skills/)) |
| `op:resume` | `claude -p <prompt> --resume <id>` ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | the same options in the same order, then `resume <session id> <prompt>`; the system prompt is `unattended.md`, and `session.jsonl` and `events.jsonl` are appended to (S25 D4) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `--session <path or id>` (non-interactive) or `-c`/`--continue` (latest for the directory) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)) | resume for `run`: not documented: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `op:skill_command` | `/noodlebot:node B03`, or `/node B03` for a shipped skill ([skills](https://code.claude.com/docs/en/skills)) | `$node B03`: Codex names a skill with `$`, shipped or not (S25 D4); the plugin's skill folders are linked into the worktree's `.agents/skills`, which Codex reads from the cwd up to the repository root ([build-skills](https://learn.chatgpt.com/codex/build-skills)) | `/skill:name args` in the prompt; folders with a SKILL.md ([skills](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md)) | `@skill-id` names a skill; the model loads it with its `skill` tool ([skills](https://opencode.ai/docs/skills/)) |
| `op:matches` | `run-session.sh ... <unit>` or `claude -p /node <unit>` in `/proc/<pid>/cmdline` ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | `run-session.sh ... <unit>` (the scheduler's own wrapper; the harness's command line is not matched) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `run-session.sh ... <unit>` (the scheduler's own wrapper) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)) | `run-session.sh ... <unit>` (the scheduler's own wrapper) ([cli](https://opencode.ai/docs/cli/)) |
| `op:preflight` | `~/.config/noodlebot/oauth-token` readable, passed as `CLAUDE_CODE_OAUTH_TOKEN` ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | `codex login status` (stdout and stderr) must report `Logged in using ChatGPT`, the owner's ChatGPT login; any other report, an API-key login included, gives a message naming codex (no key is copied) and exit 1; `SCHED_PROFILE` naming another profile is refused (`preflight` and `profile` exit 2, which refuses the start); `OPENAI_API_KEY` and `CODEX_API_KEY` never reach the child (S25 D5) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | a provider API key in the environment or its login (not checked here) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)) | `opencode auth login` (interactive), or a provider API key in the environment ([providers](https://opencode.ai/docs/cli/providers/)) |
| `op:log_stat` | the raw log `session.jsonl` itself: its path, size and mtime ([headless](https://code.claude.com/docs/en/headless)) | the log of the JSON lines of `--json`, a file of the scheduler's ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the log of the JSON lines of `--mode json`, a file of the scheduler's ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | the log of the command's output, a file of the scheduler's ([cli](https://opencode.ai/docs/cli/)) |
| `op:events` | stream-json lines translated by `claude_code.py` into `events.jsonl` ([headless](https://code.claude.com/docs/en/headless)) | the JSON lines of `--json` translated by `codex.py` (S25 D2, D3): `thread.started` → `start`; an `item.started` of a command, file change, MCP tool call or web search → `tool`, its `item.completed` → `tool_result`; an agent message → `text`; `turn.completed` → `result`; `turn.failed` and `error` → `result`, after a `usage` event when the message names the usage limit; other well-formed lines → `other`, a line that is no JSON object → `garbled`; a rebuild from the raw log equals the live file ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the JSON lines of `--mode json` translated the same way ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | machine-readable event output: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `op:capabilities` | `usage`, `resume`, `bg-wait` all on; `roles` on (`harness.py roles` exits 0) ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | `resume` and `usage` on; `bg-wait`: none: capability off; `roles` off (S29's run: see Roles and session kinds under Codex) (`harness.py roles` exits 1; not a line of `capabilities()`, S25 D1); no small-model start (`small` exits 1) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `resume` only; `usage`, `bg-wait` and `roles`: none: capability off ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none yet (`resume`: not documented, `usage`, `bg-wait` and `roles`: none): capability off ([cli](https://opencode.ai/docs/cli/)) |
| `op:dispatches` | the raw log `session.jsonl` and each subagent's transcript under Claude Code's `projects` folder (C02): one object per subagent the session dispatched, with the model it asked for and the model that ran, its token counts, cost and times (see the section below) ([headless](https://code.claude.com/docs/en/headless)) | none: `harness.py dispatches` prints nothing; the Codex backend has no such operation (C02) | none: no such operation (C02) | none: no such operation (C02) |
| `event:start` | `system` init line, `session_id` ([headless](https://code.claude.com/docs/en/headless)) | `thread.started` with `thread_id`, the session id; the `start` event carries the state folder's profile, `codex` ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the first record, `{"type":"session","id":...}` ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | session id in the output: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:usage` | `rate_limit_event`, `rate_limit_info` ([headless](https://code.claude.com/docs/en/headless)) | `usage` (`status` `rejected`, with the reset time of Codex's message, or null) before a usage-limit `result`; `exec --json` has no plan-limit reading at rust-v0.175.0, so there is none otherwise (S25 D3) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | none: capability off (plan-limit readings: not documented) ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `event:tool` | `tool_use` block of an `assistant` line ([headless](https://code.claude.com/docs/en/headless)) | `item.started` of a command execution, file change, MCP tool call or web search (`tool`; the `item.completed` is the `tool_result`) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `tool_execution_start` / `_update` / `_end` events ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | tool events: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:tool_result` | `tool_result` block of a `user` line ([headless](https://code.claude.com/docs/en/headless)) | the completed `item.*` event of that command or tool ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the `tool_execution_end` event ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | tool results: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:text` | `text` block of an `assistant` line ([headless](https://code.claude.com/docs/en/headless)) | an agent message `item.*` event ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `message_update` events ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | message events: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:result` | the `result` line: `result`, `total_cost_usd`, `num_turns`, `subtype` ([headless](https://code.claude.com/docs/en/headless)) | `turn.completed` → `result` (`success`; cost and turns null, as Codex reports tokens); `turn.failed` and `error` → `result` with subtype `error`, `limit` true when the message names the usage limit ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `agent_end`; cost from the cumulative `usage` (`cost.total`) of `message_update`; turns: the `turn_end` events counted ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | result and cost: not documented: left null ([cli](https://opencode.ai/docs/cli/)) |
| `event:task_done` | `system` line with subtype `task_notification` ([headless](https://code.claude.com/docs/en/headless)) | none: capability off ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | none: capability off ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `event:cutoff` | the CLI's stderr line "background tasks still running ... after the last turn ... stopping them" ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | none: capability off ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | none: capability off ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `event:other` | any well-formed stream-json line that gave no other event ([headless](https://code.claude.com/docs/en/headless)) | any well-formed JSON line of `--json` that gave no other event ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | any well-formed JSON line that gave no other event ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | lines of machine-readable output: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:garbled` | a non-blank line that is no JSON object, a cut last line included ([headless](https://code.claude.com/docs/en/headless)) | the same rule on `--json` output ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the same rule on `--mode json` output ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | the same rule, if there is such output (not documented) ([cli](https://opencode.ai/docs/cli/)) |
