# C02 — dispatch-usage

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S08 | C03 | M |

**Owns:** in `scheduler/harnesses/claude_code.py`: the `dispatches` operation (reading a session's subagent dispatches from its raw log) and the list-price table; in `scheduler/harness.py`: the re-export of `dispatches`, its CLI subcommand and its docstring line; in the fake harness `scheduler/testdata/harness/fake.py`: its `dispatches` and the contract's lines for it; the operation's row and paragraph in `scheduler/harnesses/README.md`; `scheduler/harness-c02.test.sh` (new) and its line in the `Makefile`'s `TESTS`; the fixtures `scheduler/testdata/harness/c02/` (new).
**Resolves:** #296

## Purpose
After this node the harness interface says, for each subagent a session dispatched, what it cost: the model it asked
for and the model that actually ran, its tokens by kind, its list-price cost and its wall time. Today only the whole
session's cost is known (C01, from the `result` events), so the tester, implementer and reviewer runs of a node cannot
be told apart. The figures come from the harness's own record of the session, read by the backend as S08 requires (no
stream-json field in core), and are the source of the role-run record (C03).

## Tests
- `scheduler/harness-c02.test.sh` (new): `harness.py dispatches` against fixture raw logs under
  `scheduler/testdata/harness/c02/` with the Claude Code backend, and against the fake harness with `SCHED_HARNESS=fake`.
  The fixtures are small hand-written logs in the shape of a real session's (a dispatch per role, messages repeated
  once per content block as the real log does, a model override, a message without a usage count, a dispatch with no
  result yet, a model the price table lacks) and their transcripts (Claude Code's own record of each subagent, in a
  small tree under the fixtures that the test points `CLAUDE_CONFIG_DIR` at), plus the per-model token counts and
  `costUSD` of a recorded session's `result` line (numbers only, no text).
- The existing `scheduler/harness.test.sh` and `scheduler/agnostic.test.sh`, unchanged, at the node's base and head.

## Changes
1. **The operation.** `harness.py dispatches <state-dir>` prints one JSON object per subagent dispatch of the session
   whose raw log is in `<state-dir>`, in dispatch order, and exits 0 (an empty or missing log prints nothing). Each
   object has: `id` (the harness's id of the dispatch), `label` (the description the dispatch gave), `agent` (the agent
   it dispatched), `model_asked` and `effort_asked` (the model and effort the dispatch itself set, `null` when it set
   none), `model` (the model ID its messages name; when they name more than one, the one with the most output tokens)
   and `models` (every model ID its messages name, in order of first use), `input_tokens`, `output_tokens`,
   `cache_read_tokens`, `cache_write_tokens`, `cost_usd`, `started` and `ended` (UTC times) and `wall_s`. The Python
   function `harness.dispatches(state_dir)` returns the same list. The fake harness gives the dispatches its script
   describes, with the same keys. *AC-1, AC-6.*
2. **Counting tokens (Claude Code).** A dispatch's tokens are the sums over the distinct messages of the dispatch's
   transcript (Claude Code's `$CLAUDE_CONFIG_DIR`, else `~/.claude`, `/projects/<session cwd with "/" and "." written
   "-">/<session id>/subagents/agent-<agent id>.jsonl`, found through the raw log: the init line gives the session id and
   cwd, and the dispatch's `task_started` line or its result's `agentId` gives the agent id), each message counted once
   by its message id (the transcript repeats a message, with the same usage, once per content block). The raw log's own
   usage is not used for the output count: stream-json writes it as it stood when the message's first content block was
   sent, so its `output_tokens` is far below the final count. A dispatch whose transcript is missing, or one of whose
   messages has no usage, has `output_tokens` and `cost_usd` `null`.
   `cache_write_tokens` is the cache-creation count. A count that one of its messages lacks makes that sum `null`
   (unknown), never 0. *AC-2, AC-3.*
3. **The price table (Claude Code).** The backend keeps a table of list prices per million tokens for each model ID it
   knows: input, output, cache read, and cache write for each cache lifetime the log names. `cost_usd` is the sum over
   the dispatch's messages of each count times its price; `null` when a count it needs is unknown or a model is not in
   the table. The table names the date its prices were taken. *AC-3, AC-4.*
4. **Times.** `started` is the time of the dispatch's own line, `ended` the later of its result's line and its last
   message's; `wall_s` is the difference in seconds. A dispatch with neither a result nor any message has `ended` and
   `wall_s` `null`. *AC-5.*
5. **The README.** `scheduler/harnesses/README.md` gets the operation in its table and a paragraph on its fields, the
   unknown-count rule and the price table. *AC-6.*

## Gate
- **C02-AC-1** — `harness.py dispatches` on a fixture log with a tester, two implementer and a reviewer dispatch prints four objects in dispatch order, each with every key of change 1, the label and agent each dispatch gave, and `model` the model ID of its messages; an empty and a missing log print nothing and exit 0. *Verify:* `sh scheduler/harness-c02.test.sh`.
- **C02-AC-2** — A dispatch whose messages its transcript repeats once per content block has each token count equal to the sum over its distinct messages (the fixture's expected numbers), not over its lines; tokens of the main thread and of another dispatch are not counted in it. *Verify:* `sh scheduler/harness-c02.test.sh`.
- **C02-AC-3** — A dispatch one of whose messages has no output count has `output_tokens` `null` and `cost_usd` `null`, while its other counts are still summed; no count or cost of any fixture dispatch is 0 where the fixture has no such tokens recorded. *Verify:* `sh scheduler/harness-c02.test.sh`.
- **C02-AC-4** — For each model in the price table that the recorded `result` line names, the table's cost of that line's per-model token counts is within 1% of the line's `costUSD`; a dispatch run on a model the table lacks has `cost_usd` `null` and its token counts kept. *Verify:* `sh scheduler/harness-c02.test.sh`.
- **C02-AC-5** — A dispatch that set a model override (the strongest-model attempt) has `model_asked` that override and `model` the model ID its messages name, which differs from the agent's default model in the fixture; a dispatch that set none has `model_asked` `null`. `wall_s` is the fixture's expected seconds, and a dispatch with no result and no message has `ended` and `wall_s` `null`. *Verify:* `sh scheduler/harness-c02.test.sh`.
- **C02-AC-6** — With `SCHED_HARNESS=fake`, `harness.py dispatches` prints the dispatches the fake script describes with the same keys, and `import harness; harness.dispatches(dir)` returns the same list as the CLI for both backends; `scheduler/harness.test.sh` and `scheduler/agnostic.test.sh` pass at the head as at the node's base; the README names the operation. *Verify:* `sh scheduler/harness-c02.test.sh`, `sh scheduler/harness.test.sh`, `sh scheduler/agnostic.test.sh`; the README by review.

## Risks
- List prices change and new models appear: a model missing from the table gives an unknown cost, not a wrong one, but
  the table needs updating by hand; its date says how old it is.
- Effort is often set by the agent's definition, not the dispatch, so `effort_asked` is mostly `null`; C03 records the
  definition's effort next to it.
- The raw log's shape is the harness's, not a published interface: a change to how it marks a subagent's messages
  makes every count unknown (C02-AC-3's rule) until the backend follows it. The same holds for the transcripts, which
  are Claude Code's internal format, and Claude Code removes them after its cleanup period: a dispatch read after that
  has `output_tokens` and `cost_usd` `null`, so C03 reads them while the session is recent.
