# S18 — inference-profiles

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S08 | S19, S21, S22, T06 | M |

**Owns:** in `scheduler/harnesses/claude_code.py`, the inference profile (the profile file, the selected credential, the
endpoint and the model aliases in the child's environment, the removal of every other provider's variables, and the
`profile` key of the `start` event); the `profile` operation in `scheduler/harness.py` and its line in the docstring,
the fake harness's profile, and their cases in `scheduler/harness-s18.test.sh`; in `scheduler/run-session.sh`, writing
`<state-dir>/profile` and passing the selected profile to the backend; in `scheduler/loop.sh`, the `SCHED_PROFILE`
setting, the check at loop start of the selected profile's credential and their lines in the header comment; in
`scheduler/usage.py`, reading only the selected profile's sessions; the profile section of `scheduler/harnesses/README.md`
and of `README.md`, the Tuning row for `SCHED_PROFILE` and `scheduler/readme-s18.test.sh` (new); the new tests
`scheduler/harness-s18.test.sh`, `scheduler/loop-s18.test.sh` and `scheduler/usage-s18.test.sh` and their lines in the
`Makefile`'s `TESTS`.
**Resolves:** #319

## Purpose
After this node a session runs under a named inference profile instead of the one hard-wired Claude subscription. The
built-in `anthropic` profile is exactly today's OAuth token, command line and settings; a configured profile in
`~/.config/noodlebot/profiles/<name>` names an Anthropic-compatible endpoint, the credential to send it and its model
aliases, so `SCHED_PROFILE=deepseek` runs the same scheduler and skills on DeepSeek. Only the selected profile's
credential reaches the harness process: no provider's token is ever sent to another, and none is printed, logged or
kept in a state file. Every session records its profile, and a session on one profile is not held by another profile's
usage history. With no `SCHED_PROFILE` the backend's command line and environment are byte for byte today's.

## Tests
- `scheduler/harness-s18.test.sh` (new), over the fake `claude` and the fake harness:
  - With no profile configured and `SCHED_PROFILE` unset, a start and a resume give the same argv and the same
    provider environment as the node's base (the OAuth token, no `ANTHROPIC_BASE_URL` or `ANTHROPIC_AUTH_TOKEN`), and
    `harness.py preflight` checks `~/.config/noodlebot/oauth-token` as before. The same holds for
    `SCHED_PROFILE=anthropic`.
  - A configured `deepseek` profile (`AUTH=api-key`, `BASE_URL`, `TOKEN_FILE`, the four model keys) makes a start set
    `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN` and the alias variables from the profile and unset
    `CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_API_KEY` and `ANTHROPIC_SMALL_FAST_MODEL`; the fake `claude` sees no other
    profile's marker token, and neither token appears in argv, `events.jsonl`, `session.stderr` or `profile`.
  - A profile whose `TOKEN_FILE` is missing or unreadable makes `preflight` fail with a message naming the profile,
    and a start exits 2 without running the CLI; an unknown profile name exits 2 with a message.
  - `AUTH=oauth` reads `~/.config/noodlebot/oauth-token` and no `TOKEN_FILE`; `AUTH=api-key` reads its `TOKEN_FILE`
    and not the OAuth token; `AUTH=none` sets neither and still removes every other provider's variables.
  - The `start` event carries the profile name, and a resumed session appends a `start` event with its own profile.
  - The `small_start` path (S09's pickup) sends the selected profile's endpoint, credential and `MODEL_HAIKU` alias;
    with no profile it sends `--model haiku` and the OAuth token as today.
- `scheduler/loop-s18.test.sh` (new), end to end with a fake `claude` that records its environment: a loop with
  `SCHED_PROFILE=deepseek` starts a node through the configured profile and writes `node/<ID>/profile`; a loop with no
  setting starts it through the built-in profile; an unknown name makes the loop exit 2 with a message; a loop whose
  selected profile lacks its credential exits 2 at its start with that profile named; `loops.sh start` passes
  `SCHED_PROFILE` to each loop.
- `scheduler/usage-s18.test.sh` (new): sessions from two repositories recorded under different profiles; with
  `SCHED_PROFILE=deepseek`, only the deepseek sessions' readings are merged and a Claude rejection does not hold;
  with no setting every reading merges as today; a session with no recorded profile counts as `anthropic`.
- `scheduler/readme-s18.test.sh` (new): the README's profile section and the Tuning row name the profile file, its
  keys, `SCHED_PROFILE`, the built-in profile and the DeepSeek example.

## Changes
1. **The profiles.** A profile is a file `~/.config/noodlebot/profiles/<name>` (mode 0600) of `KEY=value` lines:
   `AUTH` (`oauth`, `api-key` or `none`), `BASE_URL`, `TOKEN_FILE` (an absolute path outside any repository, for
   `api-key`), `MODEL`, `MODEL_HAIKU`, `MODEL_SONNET` and `MODEL_OPUS`. The built-in profile is `anthropic`: the OAuth
   token at `~/.config/noodlebot/oauth-token`, no base URL, and today's model defaults; its file, if any, is not read.
   `SCHED_PROFILE` names the profile; unset means `anthropic`. An unreadable profile file, an unknown name or a missing
   credential is an error at the loop's start, naming the profile, and no session starts. *S18-AC-1, S18-AC-2,
   S18-AC-3.*
2. **The child's environment.** The backend builds the harness process's environment from a copy with every provider
   variable removed (`CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL`,
   `ANTHROPIC_MODEL`, `ANTHROPIC_SMALL_FAST_MODEL`, `ANTHROPIC_DEFAULT_HAIKU_MODEL`,
   `ANTHROPIC_DEFAULT_SONNET_MODEL`, `ANTHROPIC_DEFAULT_OPUS_MODEL`), then sets only what the selected profile names:
   `AUTH=oauth` sets `CLAUDE_CODE_OAUTH_TOKEN`; `AUTH=api-key` sets `ANTHROPIC_AUTH_TOKEN`, with `BASE_URL` as
   `ANTHROPIC_BASE_URL` and the model keys as `ANTHROPIC_MODEL`, `ANTHROPIC_DEFAULT_HAIKU_MODEL`,
   `ANTHROPIC_DEFAULT_SONNET_MODEL` and `ANTHROPIC_DEFAULT_OPUS_MODEL` (`MODEL_HAIKU` also as
   `ANTHROPIC_SMALL_FAST_MODEL`); `AUTH=none` sets no credential and still needs a `BASE_URL`. The credential is read
   once per session start and lives only in that child's environment. *S18-AC-2.*
3. **Recording the profile.** `run-session.sh` writes the selected name to `<state-dir>/profile` before the harness
   starts; the backend adds `profile` to the session's `start` event, so a log holds the profile of each start; a
   session with no setting records `anthropic`. `harness.py profile` prints the resolved name for the shell scripts.
   *S18-AC-4.*
4. **The loop.** `SCHED_PROFILE` is read at loop start and passed to every `run-session.sh`; the loop's credential
   check asks the backend's `preflight` for the selected profile instead of reading the OAuth token itself. The header
   comment and the README's Tuning table name the setting and its default. *S18-AC-1, S18-AC-3, S18-AC-7.*
5. **Usage by profile.** `usage.py` attributes each session's readings to the profile recorded for it (its `profile`
   file, else the `start` event, else `anthropic`); with `SCHED_PROFILE` set, only that profile's sessions are read, so
   a rejected Claude window does not hold a deepseek session, and with no setting every reading is read as today.
   *S18-AC-5.*
6. **The small model.** `small_start` (S09's pickup) sends the selected profile's endpoint, credential and
   `MODEL_HAIKU` alias (as `--model haiku`, which the alias resolves), and with no profile it sends today's `--model
   haiku` and OAuth token. *S18-AC-6.*
7. **Documentation.** The README gets a "Inference profiles" section: the profile file and its keys, the built-in
   profile, the DeepSeek example (`AUTH=api-key`, `BASE_URL=https://api.deepseek.com/anthropic`,
   `MODEL=deepseek-chat`), the credential's home outside the repositories, and the Tuning row; the harness README's
   operation table records `profile`. A test checks both. *S18-AC-7.*
8. **No setting, no change.** With no `SCHED_PROFILE` and no profile file, the harness argv, the provider environment,
   `preflight`, the pickup start and the usage readings are exactly today's; the existing tests pass unchanged.
   *S18-AC-1, S18-AC-8.*

## Gate
- **S18-AC-1** — With `SCHED_PROFILE` unset (and with it `anthropic`), a start and a resume give the argv and the provider environment of the node's base, `preflight` checks `~/.config/noodlebot/oauth-token`, and `usage.py`, `small_start` and the loop behave as they do today. *Verify:* `sh scheduler/harness-s18.test.sh` and `sh scheduler/loop-s18.test.sh`, and the existing suite in CI.
- **S18-AC-2** — A configured profile's start sets only its endpoint, credential and model aliases in the child's environment and removes every other provider's variables; the credential appears in no argv, event, stderr log or state file; `AUTH=oauth` reads the OAuth token, `AUTH=api-key` reads its `TOKEN_FILE` and `AUTH=none` neither; a missing or unreadable credential or an unknown profile exits 2 with a message naming the profile and starts nothing. *Verify:* `sh scheduler/harness-s18.test.sh` and `sh scheduler/loop-s18.test.sh`.
- **S18-AC-3** — `SCHED_PROFILE=deepseek` (a profile file as in change 1) runs the session through that profile, and `loops.sh start` passes the setting to each loop; the setting, its default and the profile file's keys are in the README's Tuning table and profile section. *Verify:* `sh scheduler/loop-s18.test.sh` and `sh scheduler/readme-s18.test.sh`.
- **S18-AC-4** — Every session's `<state-dir>/profile` holds its profile's name, the `start` event carries `profile`, and a resumed session appends a `start` event with its own profile; a session with no setting records `anthropic`. *Verify:* `sh scheduler/harness-s18.test.sh`.
- **S18-AC-5** — With `SCHED_PROFILE=deepseek`, `usage.py` merges only readings of sessions recorded under deepseek, so a rejected or stale Claude window does not hold it; with no setting every reading merges as today; an unprofiled session counts as `anthropic`. *Verify:* `sh scheduler/usage-s18.test.sh`.
- **S18-AC-6** — The pickup's `small_start` under a profile sends that profile's endpoint, credential and haiku alias, and with no profile sends today's `--model haiku` and OAuth token. *Verify:* `sh scheduler/harness-s18.test.sh`.
- **S18-AC-7** — The README's "Inference profiles" section names the profile file and its keys, the built-in profile, the DeepSeek example and the credential's home, and its Tuning table has the `SCHED_PROFILE` row. *Verify:* `sh scheduler/readme-s18.test.sh`.
- **S18-AC-8** — With no profile configured, `make test` passes with its expectations unchanged. *Verify:* the PR's CI run of `make test`.

## Risks
- A third-party Anthropic-compatible endpoint may not honour every model alias, tool use or cost field as Claude does;
  the endpoint's support is qualified by S21 for a local profile and by the owner for DeepSeek, and the profile maps
  its aliases explicitly.
- Claude Code's `ANTHROPIC_*` variables and their precedence are not a stable documented interface; a change would
  break only the backend, whose fake `claude` cases hold today's argv and environment.
- A child process could read a credential from its environment; the backend keeps only the selected profile's
  credential there, and the tests check the argv, the events and the logs.
- The built-in profile's name `anthropic` is part of the plan; renaming it later would change the recorded profile of
  existing sessions (they have none and read as `anthropic`).
- DeepSeek may emit no usage readings at all; its profile then has no windows, and capacity treats it as open (T06)
  rather than as exhausted.
