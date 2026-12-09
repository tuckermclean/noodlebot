# Harness backends

The scheduler reaches the agent harness only through `scheduler/harness.py` (S08). A backend is a Python module in this
folder (`claude_code.py`, the first) or the fake harness of `scheduler/testdata/harness/fake.py` (its header is the
contract). `$SCHED_HARNESS` chooses it: unset or `claude-code`, or `fake`; any other name exits 2 with a message.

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

## Inventory

Every place core starts, resumes, recognises or reads a session on the node base (5ca8771, after P03), what it reads
and the interface operation that serves it. Capabilities (`usage`, `resume`, `bg-wait`) are served by `capabilities`.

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
| `loops.sh` (~l.221) | a loop's live sessions listed for `loops.sh` status and stop | `/proc/<pid>/cmdline` of each `session.pid` | `matches` |
| `status.sh` (~l.40) | which node sessions of a loop are live | `/proc/<pid>/cmdline` | `matches` |
| `status.sh` (~l.43-65) | the last four actions of a live session | tool uses (name, description or command or file or skill, subagent marker) and result (subtype, turns) of the log | `events` |
| `api.py` `session_of` (~l.543-548) | the log's size and last-modified time shown in the session record | size and mtime of the raw log `session.jsonl` | `log_stat` |
| `status.sh` (~l.43-45) | a live session's log size (`du -h`) and last write (`date -r`) | size and mtime of the raw log | `log_stat` |
| `usage.py` `readings` (~l.33) | skips sessions whose log was not written in the last 7 days | mtime of the raw log (not of `events.jsonl`, whose mtime changes on a rebuild) | `log_stat` |
| `loop.sh` `stop_idle` (~l.415-421) | stops an idle session: `pgrep -P` and TERM to the children of `run-session.sh` (the agent CLI; the recorder ignores TERM) | the process tree of the scheduler's own `run-session.sh` | none: `run-session.sh`'s process is the scheduler's own, not the harness's |
| `loop.sh` `resume_idle` (~l.448-449) | the argv and cwd of the idle `run-session.sh`, to start it again | `/proc/<pid>/cmdline` and `cwd` of the scheduler's own `run-session.sh` | none: `run-session.sh`'s process is the scheduler's own, not the harness's |
| `run-session.sh` | one unattended session: forge tokens unset, start or resume, `session.rc` written atomically | the start prompt and `unattended.md`, or the session id and `resume-prompt.md` | `start`, `resume` |
| pickup run (S09) | one small-model, no-tools, one-turn session that sorts the owner's items, run in the foreground with its stdout appended to `pickup/<ts>/session.jsonl` | the prompt file's text; writes `events.jsonl` as `start` does | `small_start` (CLI `harness.py small-start <state-dir> <prompt-file>`; `harness.py small` exits 0 and names the small model when the backend has it, 1 when not; not an entry of `capabilities`) |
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
to stdout, `events.jsonl` is written as `start` does. `small_capable()` says whether the backend has it; it is not in `capabilities()`.
S23: with `NOODLEBOT_MODELS` (the session's copy of the model policy file) and `NOODLEBOT_MODEL_ROLE` set, the small start uses the
pair of that role in the copy (the pickup run's role is `pickup`) in place of `--model haiku`: `--model <tier> --effort <effort>`.
`start` and `resume` add the role's `--model <tier> --effort <effort>` in the same way, and with `NOODLEBOT_MODELS` set their child
environment and the small start's have no `CLAUDE_CODE_SUBAGENT_MODEL` (S18 sets it otherwise), so the Agent tool's own model
parameter of each dispatch is what runs. Without the two variables the argv and the environment are the ones above.

## Across harnesses

One row per operation of `harness.py` and per event type. Claude Code is implemented; Codex, Pi and OpenCode are
described from their documentation only, not tried. "none: capability off" means the harness has no such thing and the
loop turns the feature off (`harness <name> lacks <capability>: <feature> off`).

| Row | Claude Code | Codex | Pi | OpenCode |
|---|---|---|---|---|
| `op:start` | `claude -p <prompt> --output-format stream-json --verbose --plugin-dir <dir> --append-system-prompt <text>` ([headless](https://code.claude.com/docs/en/headless)) | `codex exec --json <prompt>`, JSONL on stdout ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)); system prompt: its instructions file `AGENTS.md` (global `~/.codex/AGENTS.md`, then project root down to the cwd) ([agents-md](https://learn.chatgpt.com/codex/agent-configuration/agents-md)); plugin: skill folders in `.agents/skills` (cwd up to the repository root), `$HOME/.agents/skills` ([build-skills](https://learn.chatgpt.com/codex/build-skills)) | `pi -p <prompt>` (final text only) or `pi --mode json <prompt>` (JSON lines) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)); system prompt: its instructions file `AGENTS.md` or `CLAUDE.md` (`-nc` turns it off); plugin: skill folders with a SKILL.md in `.agents/skills/`, `~/.agents/skills/`, or `--skill <path>` ([skills](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md)) | `opencode run "<prompt>"`; machine-readable output: not documented ([cli](https://opencode.ai/docs/cli/)); system prompt: not documented for `run` ([cli](https://opencode.ai/docs/cli/)); plugin: skill folders `.opencode/skills/<id>/SKILL.md` (also `~/.config/opencode/skills`, `.claude/skills`, `.agents/skills`) ([skills](https://opencode.ai/docs/skills/)) |
| `op:resume` | `claude -p <prompt> --resume <id>` ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | `codex exec resume <session id> <prompt>`, or `--last` ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `--session <path or id>` (non-interactive) or `-c`/`--continue` (latest for the directory) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)) | resume for `run`: not documented: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `op:skill_command` | `/noodlebot:node B03`, or `/node B03` for a shipped skill ([skills](https://code.claude.com/docs/en/skills)) | `$skill-name` in the prompt; skills are folders in `.agents/skills` ([build-skills](https://learn.chatgpt.com/codex/build-skills)) | `/skill:name args` in the prompt; folders with a SKILL.md ([skills](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md)) | `@skill-id` names a skill; the model loads it with its `skill` tool ([skills](https://opencode.ai/docs/skills/)) |
| `op:matches` | `run-session.sh ... <unit>` or `claude -p /node <unit>` in `/proc/<pid>/cmdline` ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | `run-session.sh ... <unit>` (the scheduler's own wrapper; the harness's command line is not matched) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `run-session.sh ... <unit>` (the scheduler's own wrapper) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)) | `run-session.sh ... <unit>` (the scheduler's own wrapper) ([cli](https://opencode.ai/docs/cli/)) |
| `op:preflight` | `~/.config/noodlebot/oauth-token` readable, passed as `CLAUDE_CODE_OAUTH_TOKEN` ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | its login or an API key in the environment (not checked here) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | a provider API key in the environment or its login (not checked here) ([cli](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md)) | `opencode auth login` (interactive), or a provider API key in the environment ([providers](https://opencode.ai/docs/cli/providers/)) |
| `op:log_stat` | the raw log `session.jsonl` itself: its path, size and mtime ([headless](https://code.claude.com/docs/en/headless)) | the log of the JSON lines of `--json`, a file of the scheduler's ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the log of the JSON lines of `--mode json`, a file of the scheduler's ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | the log of the command's output, a file of the scheduler's ([cli](https://opencode.ai/docs/cli/)) |
| `op:events` | stream-json lines translated by `claude_code.py` into `events.jsonl` ([headless](https://code.claude.com/docs/en/headless)) | the JSON lines of `--json` translated the same way ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the JSON lines of `--mode json` translated the same way ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | machine-readable event output: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `op:capabilities` | `usage`, `resume`, `bg-wait` all on ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | `resume` only; `usage` and `bg-wait`: none: capability off ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `resume` only; `usage` and `bg-wait`: none: capability off ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none yet (`resume`: not documented, `usage` and `bg-wait`: none): capability off ([cli](https://opencode.ai/docs/cli/)) |
| `event:start` | `system` init line, `session_id` ([headless](https://code.claude.com/docs/en/headless)) | `thread.started` event; its id field: not documented ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the first record, `{"type":"session","id":...}` ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | session id in the output: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:usage` | `rate_limit_event`, `rate_limit_info` ([headless](https://code.claude.com/docs/en/headless)) | none: capability off (plan-limit readings: not documented) ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | none: capability off (plan-limit readings: not documented) ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `event:tool` | `tool_use` block of an `assistant` line ([headless](https://code.claude.com/docs/en/headless)) | `item.*` events of a command execution, file change, MCP tool call or web search ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `tool_execution_start` / `_update` / `_end` events ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | tool events: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:tool_result` | `tool_result` block of a `user` line ([headless](https://code.claude.com/docs/en/headless)) | the completed `item.*` event of that command or tool ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the `tool_execution_end` event ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | tool results: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:text` | `text` block of an `assistant` line ([headless](https://code.claude.com/docs/en/headless)) | an agent message `item.*` event ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `message_update` events ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | message events: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:result` | the `result` line: `result`, `total_cost_usd`, `num_turns`, `subtype` ([headless](https://code.claude.com/docs/en/headless)) | `turn.completed` with token usage (input, cached, output, reasoning); no cost or turn count: left null; `turn.failed` and `error` for failures ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | `agent_end`; cost from the cumulative `usage` (`cost.total`) of `message_update`; turns: the `turn_end` events counted ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | result and cost: not documented: left null ([cli](https://opencode.ai/docs/cli/)) |
| `event:task_done` | `system` line with subtype `task_notification` ([headless](https://code.claude.com/docs/en/headless)) | none: capability off ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | none: capability off ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `event:cutoff` | the CLI's stderr line "background tasks still running ... after the last turn ... stopping them" ([cli-reference](https://code.claude.com/docs/en/cli-reference)) | none: capability off ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | none: capability off ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | none: capability off ([cli](https://opencode.ai/docs/cli/)) |
| `event:other` | any well-formed stream-json line that gave no other event ([headless](https://code.claude.com/docs/en/headless)) | any well-formed JSON line of `--json` that gave no other event ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | any well-formed JSON line that gave no other event ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | lines of machine-readable output: not documented ([cli](https://opencode.ai/docs/cli/)) |
| `event:garbled` | a non-blank line that is no JSON object, a cut last line included ([headless](https://code.claude.com/docs/en/headless)) | the same rule on `--json` output ([non-interactive](https://learn.chatgpt.com/docs/non-interactive-mode)) | the same rule on `--mode json` output ([json](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/json.md)) | the same rule, if there is such output (not documented) ([cli](https://opencode.ai/docs/cli/)) |
