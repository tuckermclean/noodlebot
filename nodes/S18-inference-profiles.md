# S18 — inference-profiles

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S08 | S19, S20, S21, S22, S23, S26, T06 | L |

**Owns:** in `scheduler/harnesses/claude_code.py`, the inference profile (the profile file, the selected credential, the
endpoint, the model aliases and the subagent override `CLAUDE_CODE_SUBAGENT_MODEL` in the child's environment, the
removal of every other provider's variables, and the `profile` key of the `start` event); the `profile` operation in `scheduler/harness.py`
and its line in the docstring, the fake harness's profile, and their cases in `scheduler/harness-s18.test.sh`; in
`scheduler/run-session.sh`, writing `<state-dir>/profile` and passing the selected profile to the backend; in
`scheduler/loop.sh`, the `SCHED_PROFILE` setting, the check at loop start of the selected profile's credential, the
cross-profile resume guard and their lines in the header comment; in `scheduler/usage.py`, the per-profile persisted
state and the attribution of each reading to its attempt; the profile section of `scheduler/harnesses/README.md` and of
`README.md`, the Tuning row for `SCHED_PROFILE`, the tested DeepSeek Flash example and `scheduler/readme-s18.test.sh`
(new); the new tests `scheduler/harness-s18.test.sh`, `scheduler/loop-s18.test.sh` and `scheduler/usage-s18.test.sh`
and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #319

## Purpose
After this node a session runs under a named inference profile instead of the one hard-wired Claude subscription. The
built-in `anthropic` profile is exactly today's OAuth token, command line and settings; a configured profile in
`~/.config/noodlebot/profiles/<name>` names an Anthropic-compatible endpoint, the credential to send it and its model
aliases, so `SCHED_PROFILE=deepseek` runs the same scheduler and skills on DeepSeek. Only the selected profile's
credential reaches the harness process: no provider's token is ever sent to another, and none is printed, logged or
kept in a state file. Every session records its profile, and a session on one profile is not held by another profile's
usage history. With no `SCHED_PROFILE` the backend's command line and environment are byte for byte today's.
S18 is operational with S08 alone: it does not wait for T06's capacity or S19's failover. Its persisted usage state is
per profile too, each reading belongs to the attempt that wrote it (a reused state folder never re-attributes an old
attempt's reading to a later profile), and a session recorded on one profile is never resumed as another profile's
conversation.

## Tests
- `scheduler/harness-s18.test.sh` (new), over the fake `claude` and the fake harness:
  - With no profile configured and `SCHED_PROFILE` unset, a start and a resume give the same argv and the same
    provider environment as the node's base (the OAuth token, no `ANTHROPIC_BASE_URL` or `ANTHROPIC_AUTH_TOKEN`), and
    `harness.py preflight` checks `~/.config/noodlebot/oauth-token` as before. The same holds for
    `SCHED_PROFILE=anthropic`.
  - A configured `deepseek` profile (`AUTH=api-key`, `BASE_URL`, `TOKEN_FILE`, the five model keys) makes a start set
    `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN` and the alias variables from the profile and unset
    `CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_API_KEY` and `ANTHROPIC_SMALL_FAST_MODEL`; the fake `claude` sees no other
    profile's marker token, and neither token appears in argv, `events.jsonl`, `session.stderr` or `profile`.
  - An inherited override is sanitised: with the parent environment setting `CLAUDE_CODE_SUBAGENT_MODEL` (and
    `ANTHROPIC_MODEL`) to a Claude model, a deepseek start's fake `claude` sees `CLAUDE_CODE_SUBAGENT_MODEL` set to
    the profile's `MODEL_SUBAGENT` (`deepseek-flash[1m]`), and the inherited value appears in no child environment
    variable, argv, event or log; a profile without `MODEL_SUBAGENT` falls back to `MODEL_SONNET`.
  - A profile whose `TOKEN_FILE` is missing or unreadable makes `preflight` fail with a message naming the profile,
    and a start exits 2 without running the CLI; an unknown profile name exits 2 with a message.
  - `AUTH=oauth` reads `~/.config/noodlebot/oauth-token` and no `TOKEN_FILE`; `AUTH=api-key` reads its `TOKEN_FILE`
    and not the OAuth token; `AUTH=none` sets neither and still removes every other provider's variables.
  - The `start` event carries the profile name, and a resumed session appends a `start` event with its own profile.
  - The `small_start` path (S09's pickup) sends the selected profile's endpoint, credential and `MODEL_HAIKU` alias;
    under a profile it writes `<state-dir>/profile` before the run, so its live and rebuilt `start` events both carry
    that profile; with no profile it records `anthropic` and sends `--model haiku` and the OAuth token as today.
- `scheduler/loop-s18.test.sh` (new), end to end with a fake `claude` that records its environment: a loop with
  `SCHED_PROFILE=deepseek` starts a node through the configured profile and writes `node/<ID>/profile`; a loop with no
  setting starts it through the built-in profile; an unknown name makes the loop exit 2 with a message; a loop whose
  selected profile lacks its credential exits 2 at its start with that profile named; `loops.sh start` passes
  `SCHED_PROFILE` to each loop.
- `scheduler/usage-s18.test.sh` (new): sessions from two repositories recorded under different profiles; with
  `SCHED_PROFILE=deepseek`, only the deepseek sessions' readings are merged and a Claude rejection does not hold;
  with no setting (or `anthropic`) the view is the `anthropic` entry only — legacy unprofiled readings included — and
  a configured deepseek entry's readings are not merged into it; a session with no recorded profile counts as
  `anthropic`.
- `scheduler/readme-s18.test.sh` (new): the README's profile section and the Tuning row name the profile file, its
  keys, `SCHED_PROFILE`, the built-in profile, the tested DeepSeek Flash example (`MODEL=deepseek-flash[1m]` and the
  same alias for the three tiers, the owner's tested `BASE_URL`, the token file) and the `SCHED_PROFILE=deepseek`
  launch line.
- `scheduler/usage-s18.test.sh` (new) also covers the persisted state and the attempts: a `usage.json` holding a
  rejected or pace-held Claude window does not hold a `SCHED_PROFILE=deepseek` run, and each profile's windows and
  samples survive in its own entry; two starts on different profiles in one log attribute each following reading to
  its start's profile; a reused state folder's older attempt keeps its profile and its persisted readings, and the
  current `profile` file does not re-attribute them. It also covers the ledger: two `usage.py` runs updating different
  profiles at once under the lock leave both profiles' observations in `usage.json` (no lost update), and a
  `small_start` pickup under deepseek records its profile, with its reading counted under deepseek, not anthropic.
- `scheduler/loop-s18.test.sh` (new) also covers the resume guard: a limit-idle session recorded on deepseek while the
  loop's selected profile is anthropic is not resumed (`--resume` is not called); it is stopped as a limit exit and
  restarted fresh on anthropic with S04's resume prompt, one line saying why; the same profile resumes as S06 does.
- With only S08 and S18's code (no T06 or S19), a loop with `SCHED_PROFILE=deepseek` starts, runs a node session on the
  profile, records it, is not held by a persisted Claude history or a rejected Claude window, and refuses a
  cross-profile resume: the node is operational by itself.

## Changes
1. **The profiles.** A profile is a file `~/.config/noodlebot/profiles/<name>` (mode 0600) of `KEY=value` lines:
   `AUTH` (`oauth`, `api-key` or `none`), `BASE_URL`, `TOKEN_FILE` (an absolute path outside any repository, for
   `api-key`), `MODEL`, `MODEL_HAIKU`, `MODEL_SONNET`, `MODEL_OPUS` and `MODEL_SUBAGENT`. The built-in profile is `anthropic`: the OAuth
   token at `~/.config/noodlebot/oauth-token`, no base URL, and today's model defaults; its file, if any, is not read.
   `SCHED_PROFILE` names the profile; unset means `anthropic`. An unreadable profile file, an unknown name or a missing
   credential is an error at the loop's start, naming the profile, and no session starts. *S18-AC-1, S18-AC-2,
   S18-AC-3.*
2. **The child's environment.** The backend builds the harness process's environment from a copy with every provider
   variable removed (`CLAUDE_CODE_OAUTH_TOKEN`, `CLAUDE_CODE_SUBAGENT_MODEL`, `ANTHROPIC_API_KEY`,
   `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL`, `ANTHROPIC_MODEL`, `ANTHROPIC_SMALL_FAST_MODEL`,
   `ANTHROPIC_DEFAULT_HAIKU_MODEL`, `ANTHROPIC_DEFAULT_SONNET_MODEL`, `ANTHROPIC_DEFAULT_OPUS_MODEL`), then sets only
   what the selected profile names: `AUTH=oauth` sets `CLAUDE_CODE_OAUTH_TOKEN`; `AUTH=api-key` sets
   `ANTHROPIC_AUTH_TOKEN`, with `BASE_URL` as `ANTHROPIC_BASE_URL` and the model keys as `ANTHROPIC_MODEL`,
   `ANTHROPIC_DEFAULT_HAIKU_MODEL`, `ANTHROPIC_DEFAULT_SONNET_MODEL`, `ANTHROPIC_DEFAULT_OPUS_MODEL` and
   `CLAUDE_CODE_SUBAGENT_MODEL` (`MODEL_HAIKU` also as `ANTHROPIC_SMALL_FAST_MODEL`); `AUTH=none` sets no credential
   and still needs a `BASE_URL`. The credential is read once per session start and lives only in that child's
   environment. *S18-AC-2.*
3. **Recording the profile and the attempt.** `run-session.sh` writes the selected name to `<state-dir>/profile` before
   the harness starts; the backend adds `profile` to the session's `start` event, whose `session` (the harness's
   session id) and `profile` together identify the attempt, so a log holds the profile and identity of each start; the
   unit's `profiles` record keeps a line per attempt (its time and profile). A session with no setting records
   `anthropic`. `harness.py profile` prints the resolved name for the shell scripts. *S18-AC-4, S18-AC-10.*
4. **The loop.** `SCHED_PROFILE` is read at loop start and passed to every `run-session.sh`; the loop's credential
   check asks the backend's `preflight` for the selected profile instead of reading the OAuth token itself. The header
   comment and the README's Tuning table name the setting and its default. *S18-AC-1, S18-AC-3, S18-AC-7.*
5. **Usage by profile, persisted and per attempt.** `usage.py` keeps `usage.json` as a record per profile: each
   profile has its own windows, samples, holds and observations, so a persisted Claude window cannot hold a deepseek
   run and one profile's entry is never overwritten by another's. The top-level fields remain the selected profile's
   view, so the report and T01's cases are unchanged, and with no setting they are today's. A reading belongs to the
   attempt whose `start` event is the latest at or before it in its log (the event's `session` and `profile`), else to
   the session's `profile` file, else `anthropic`; a reused state folder's older attempts keep their own profile, identity and persisted
   readings, and the current `profile` file never re-attributes them. With `SCHED_PROFILE=deepseek`, only deepseek's
   entry is read and written; with no setting or `anthropic`, only the `anthropic` entry is read and written (legacy
   unprofiled sessions are anthropic), and a configured alternative's entry is kept but never merged into the anthropic
   view. The read-modify-write is serialized across repository loops by an exclusive lock on `<state-root>/usage.lock`
   and replaces `usage.json` atomically from a unique temporary file in the state root, so two loops updating at once
   lose neither profile's observations. *S18-AC-5, S18-AC-9, S18-AC-10, S18-AC-15.*
6. **The small model.** `small_start` (S09's pickup) sends the selected profile's endpoint, credential and
   `MODEL_HAIKU` alias (as `--model haiku`, which the alias resolves); under a profile it writes `<state-dir>/profile`
   before the run, so its live and rebuilt `start` events both carry that profile and `usage.py` attributes its
   readings to it; with no profile it records `anthropic` and sends today's `--model haiku` and OAuth token.
   *S18-AC-6, S18-AC-16.*
7. **Documentation.** The README gets an "Inference profiles" section: the profile file and its keys, the built-in
   profile, the tested DeepSeek Flash example (`AUTH=api-key`, the owner's tested `BASE_URL`, `TOKEN_FILE`,
   `MODEL=deepseek-flash[1m]` and the same alias for `MODEL_HAIKU`, `MODEL_SONNET`, `MODEL_OPUS` and
   `MODEL_SUBAGENT`), the credential's home outside the repositories, and the Tuning row; the harness README's
   operation table records
   `profile`. A test checks both. *S18-AC-7, S18-AC-13.*
8. **No setting, no change.** With no `SCHED_PROFILE` and no profile file, the harness argv, the provider environment,
   `preflight`, the pickup start and the usage readings are exactly today's; the existing tests pass unchanged.
   *S18-AC-1, S18-AC-8.*
9. **A cross-profile conversation is never resumed.** Before S06's `--resume`, the loop compares the profile of the
   session's last `start` event (else its `profile` file) with the selected profile; when they differ it does not
   resume: it stops the session, ends it as a limit exit (its start given back) and the unit restarts fresh on the
   selected profile by S04's path, with one status-log line. The same profile resumes as today. This holds with S18
   alone, before S19. *S18-AC-11.*
10. **Subagent model overrides.** The profile's `MODEL_HAIKU`, `MODEL_SONNET`, `MODEL_OPUS` and `MODEL_SUBAGENT` are
    the only model overrides the backend passes, as `ANTHROPIC_DEFAULT_HAIKU_MODEL`, `ANTHROPIC_DEFAULT_SONNET_MODEL`,
    `ANTHROPIC_DEFAULT_OPUS_MODEL` and `CLAUDE_CODE_SUBAGENT_MODEL` (`MODEL_HAIKU` also as
    `ANTHROPIC_SMALL_FAST_MODEL`); a tier the profile does not name falls back to `MODEL`, and `MODEL_SUBAGENT`
    missing falls back to `MODEL_SONNET`; no Claude model id or unconfigured alias is passed to the CLI. An inherited
    `CLAUDE_CODE_SUBAGENT_MODEL` (or any inherited `ANTHROPIC_*` model variable) is removed before the profile's value
    is set, so a parent shell or an earlier profile cannot leak a Claude override into the child. An agent
    definition's or a dispatch's model name is mapped to the profile's tier alias, and a raw model id the profile does
    not name is refused with one status-log line. The node skill's attempt 4 (the strongest model) resolves through
    `MODEL_OPUS`, the agent definitions' tiers through their aliases, the subagents through `MODEL_SUBAGENT`, and
    `small_start` through `MODEL_HAIKU`; an unknown model value fails the loop start. *S18-AC-12.*
11. **The tested DeepSeek Flash configuration.** The README's example is the owner's tested one: the model
    `deepseek-flash[1m]` for `MODEL` and all three tiers, the tested Anthropic-compatible `BASE_URL`, and a
    `TOKEN_FILE` for the DeepSeek key; the launch line is
    `SCHED_PROFILE=deepseek scheduler/loops.sh start` with the profile file in place. S18 alone (with S08) makes this
    operational; T06, S19, S21 and S22 are not required for it. *S18-AC-13, S18-AC-14.*

## Gate
- **S18-AC-1** — With `SCHED_PROFILE` unset (and with it `anthropic`), a start and a resume give the argv and the provider environment of the node's base, `preflight` checks `~/.config/noodlebot/oauth-token`, and `usage.py`, `small_start` and the loop behave as they do today. *Verify:* `sh scheduler/harness-s18.test.sh` and `sh scheduler/loop-s18.test.sh`, and the existing suite in CI.
- **S18-AC-2** — A configured profile's start sets only its endpoint, credential and model aliases in the child's environment and removes every other provider's variables; the credential appears in no argv, event, stderr log or state file; `AUTH=oauth` reads the OAuth token, `AUTH=api-key` reads its `TOKEN_FILE` and `AUTH=none` neither; a missing or unreadable credential or an unknown profile exits 2 with a message naming the profile and starts nothing. *Verify:* `sh scheduler/harness-s18.test.sh` and `sh scheduler/loop-s18.test.sh`.
- **S18-AC-3** — `SCHED_PROFILE=deepseek` (a profile file as in change 1) runs the session through that profile, and `loops.sh start` passes the setting to each loop; the setting, its default and the profile file's keys are in the README's Tuning table and profile section. *Verify:* `sh scheduler/loop-s18.test.sh` and `sh scheduler/readme-s18.test.sh`.
- **S18-AC-4** — Every session's `<state-dir>/profile` holds its profile's name, the `start` event carries `profile`, and a resumed session appends a `start` event with its own profile; a session with no setting records `anthropic`. *Verify:* `sh scheduler/harness-s18.test.sh`.
- **S18-AC-5** — With `SCHED_PROFILE=deepseek`, `usage.py` merges only readings of sessions recorded under deepseek, so a rejected or stale Claude window does not hold it; with no setting (or `anthropic`) the view is the `anthropic` entry only — legacy unprofiled sessions included — and a configured alternative's readings are not merged into it; an unprofiled session counts as `anthropic`. *Verify:* `sh scheduler/usage-s18.test.sh`.
- **S18-AC-6** — The pickup's `small_start` under a profile sends that profile's endpoint, credential and haiku alias, and with no profile sends today's `--model haiku` and OAuth token. *Verify:* `sh scheduler/harness-s18.test.sh`.
- **S18-AC-7** — The README's "Inference profiles" section names the profile file and its keys, the built-in profile, the DeepSeek example and the credential's home, and its Tuning table has the `SCHED_PROFILE` row. *Verify:* `sh scheduler/readme-s18.test.sh`.
- **S18-AC-8** — With no profile configured, `make test` passes with its expectations unchanged. *Verify:* the PR's CI run of `make test`.
- **S18-AC-9** — `usage.json` keeps each profile's windows, samples and holds in their own entry; with `SCHED_PROFILE=deepseek` a persisted rejected or pace-held Claude window does not hold the deepseek run, the deepseek run does not overwrite Claude's entry, the top-level view is the selected profile's, the anthropic view contains only anthropic readings (legacy unprofiled included) and never a configured alternative's, and with no setting the top-level behavior and T01's cases are unchanged. *Verify:* `sh scheduler/usage-s18.test.sh`.
- **S18-AC-10** — Every reading is attributed to the attempt whose `start` event is the latest at or before it (its `profile`), a reused state folder's older attempt keeps its profile and persisted readings, the current `profile` file does not re-attribute them, and a resumed log's later start segments its readings. *Verify:* `sh scheduler/usage-s18.test.sh` and `sh scheduler/harness-s18.test.sh`.
- **S18-AC-11** — A limit-idle session recorded on one profile is not resumed after the loop's selected profile changes (`--resume` is not called): it is stopped as a limit exit and restarted fresh on the selected profile with S04's resume prompt, one line saying why; the same profile resumes as S06 does. *Verify:* `sh scheduler/loop-s18.test.sh`.
- **S18-AC-12** — The profile's three tier keys and `MODEL_SUBAGENT` reach the child as `ANTHROPIC_DEFAULT_HAIKU_MODEL`, `ANTHROPIC_DEFAULT_SONNET_MODEL`, `ANTHROPIC_DEFAULT_OPUS_MODEL` and `CLAUDE_CODE_SUBAGENT_MODEL`; a missing tier falls back to `MODEL` and a missing `MODEL_SUBAGENT` to `MODEL_SONNET`; an inherited `CLAUDE_CODE_SUBAGENT_MODEL`/`ANTHROPIC_MODEL` is removed and the profile's value set, so the inherited Claude override reaches nothing; attempt 4's strongest-model override resolves to `MODEL_OPUS`, `small_start` to `MODEL_HAIKU`, and no Claude model id or unconfigured alias appears in the child's environment; an unknown model value fails the loop start. *Verify:* `sh scheduler/harness-s18.test.sh`.
- **S18-AC-13** — The README's example uses `deepseek-flash[1m]` for `MODEL`, all three tiers and `MODEL_SUBAGENT`, the tested `BASE_URL`, the token file and the `SCHED_PROFILE=deepseek` launch line, and a test checks the section and the Tuning row. *Verify:* `sh scheduler/readme-s18.test.sh`.
- **S18-AC-14** — With S08 and S18 alone (no T06 or S19), a loop with `SCHED_PROFILE=deepseek` starts, runs a node session on the profile, records it, is not held by the persisted Claude history or a rejected Claude window, and refuses a cross-profile resume. *Verify:* `sh scheduler/loop-s18.test.sh`.
- **S18-AC-15** — `usage.py` serializes its read-modify-write across repository loops with an exclusive lock and replaces `usage.json` atomically from a unique temporary file; two concurrent writers updating different profiles lose neither profile's observations. *Verify:* `sh scheduler/usage-s18.test.sh`.
- **S18-AC-16** — A `small_start` pickup run under a profile writes `<state-dir>/profile` before the run, and its live and rebuilt `start` events both carry that profile; `usage.py` attributes its readings to it, not `anthropic`; with no profile it records `anthropic`. *Verify:* `sh scheduler/harness-s18.test.sh` and `sh scheduler/usage-s18.test.sh`.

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
- A profile whose tier keys are not all set falls back to `MODEL`, and a missing `MODEL_SUBAGENT` to `MODEL_SONNET`;
  if `MODEL` is itself a Claude name the provider rejects it, so the README's tested example sets all five to
  `deepseek-flash[1m]`. An inherited `CLAUDE_CODE_SUBAGENT_MODEL` from the launching shell is removed, but a raw
  model id written into an agent definition the profile cannot map is refused rather than translated.
- The resume guard stops a conversation that could have continued in memory; its worktree, commits and brief carry the
  work, as S04's restart does, but the stopped session's context is lost.
- `usage.json` grows one entry per profile; an unreadable entry is ignored for that profile while the others stand.
- The lock serializes `usage.py`'s read-modify-write, not the session readings; a temporary file left by a crashed
  writer is ignored and the next run writes a new one. With no setting the `anthropic` view now excludes a configured
  alternative's readings, which is what the owner asked for but changes a view that previously merged them.
