# Recorded Codex output (S25)

Raw `codex exec --json` output, one `<case>.jsonl` per case, with the events the Codex backend must produce from it
(`<case>.events`, one JSON object per line, `t` always null: Codex's lines carry no timestamp). Read by
`scheduler/harness-s25.test.sh` (S25-AC-2).

## Source

These are **not recordings of a real run**: the session that wrote them had no `codex` and no ChatGPT login. Each line
is built by hand from Codex's published event schema at release tag **rust-v0.175.0**, saved in the node's evidence
folder (`out/node/S25/codex-src-v0.175.0/`):

- `codex-rs/exec/src/exec_events.rs`: the JSON-lines events (`thread.started`, `turn.started`, `turn.completed`,
  `turn.failed`, `item.started|updated|completed`, `error`) and the item types (`agent_message`, `reasoning`,
  `command_execution`, `file_change`, `mcp_tool_call`, `web_search`, ...);
- `codex-rs/exec/src/event_processor_with_jsonl_output.rs`: which lines `exec --json` prints;
- `codex-rs/protocol/src/error.rs`: the usage-limit message (`UsageLimitReachedError`: "You’ve hit your usage limit. ...
  or try again at <when>." / "... try again later.") and the two forms of `<when>`: `Dec 9th, 2026 3:15 PM` or, on the
  reset's own date, `3:15 PM`, both in the local time of the Codex process.

`exec --json` at that tag carries **no plan-limit reading** (only token usage in `turn.completed`), so no case has a
`usage` event other than the rejection of a usage limit. Replace these files with real recordings when one is available
and keep the `.events` files as the expected translation.

## Files

| Case | Content |
|---|---|
| `normal` | a normal end: reasoning, a command, an agent message, `turn.completed` |
| `tool-command`, `tool-file`, `tool-mcp`, `tool-web` | `item.started` and `item.completed` of each tool item kind (the command is 230 characters: `text` cut to 200, `label` to 100, `text_full` whole) |
| `message` | agent messages: whitespace collapsed, cut to 400 |
| `limit-date` | a usage limit with a full-date reset (`error` and `turn.failed`, as Codex prints both); `TZ=UTC` |
| `limit-time` | a usage limit with a time-only reset (`3:15 PM`); the thread id is a UUIDv7 of 2026-12-09T10:00:00Z (milliseconds `1796810400000`), so the reset is 2026-12-09T15:15:00Z = `1796829300` |
| `limit-time-next` | the same thread, reset `9:30 AM`: the first such time after 10:00 is 2026-12-10T09:30:00Z = `1796895000` |
| `limit-none` | a usage limit without a reset ("Try again later."): `reset` null |
| `error-other` | an `error` line and a `turn.failed` with a message that is no usage limit: `result` only, `limit` false |
| `resumed-1`, `resumed-2`, `resumed.events` | a resumed log: the first run recorded `fresh`, the second `append`; two `thread.started` with the same id |
| `truncated` | the last line cut mid-way, no newline: `garbled` |

The expected events are the ones of D2 and D3 of the node's brief (a usage-limit `usage` event is `rejected` with
`has_status` true, `info_bad` false and no window).

## The fake `codex`

`codex` (an executable `sh` script) stands in for the Codex CLI when a test puts this folder first on `PATH`
(`scheduler/harness-s25.test.sh`):

- `codex login status` prints on stderr what the marker file `$CODEX_HOME/fake-login` says: `chatgpt` gives `Logged in using
  ChatGPT` (exit 0), `apikey` gives `API key configured - sk-proj-***MARK` and a notice line (exit 0), no file gives
  `Not logged in` (exit 1).
- `codex exec ...` writes, into the directory `$FAKE_CODEX_LOG`, `argv` (NUL-separated, `codex` first), `cwd`, `env` (its
  whole environment) and `skills` (the links `.agents/skills/*` of its cwd that lead to a folder holding a `SKILL.md`), then
  prints the file `$FAKE_CODEX_OUTPUT` (one of the recorded outputs above) on stdout and exits `${FAKE_CODEX_RC:-0}`.
