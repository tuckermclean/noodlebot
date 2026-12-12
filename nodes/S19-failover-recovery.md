# S19 — failover-recovery

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S18, T06, S04, S06 | D31, S22, S28, S32, S38 | L |

**Owns:** in `scheduler/loop.sh`: the `SCHED_PROFILE` and `SCHED_PROFILES` rules, the credential check at loop start
with an ordered list (the loop starts when at least one listed profile is eligible), the selection before every start
(a node, follow-up, triage, update, feedback, adoption or review session, and S09's pickup and T06's probe), the
profile each start records, the marking of a hard-limited or failed profile, the cross-profile restart of an
idle-by-limit session, the end handling for a provider error including one that appears only on stderr or in the exit
code, the start timeout and the hang check from `harness.log_stat` and the session's process tree, the stranded-PR
check and the no-eligible-profile wait, with their lines in the header comment; in `scheduler/run-session.sh`, the
chosen profile and the fresh restart across profiles; in `scheduler/harnesses/claude_code.py`, the `provider_error`
event and its kinds, the stderr and exit-code error translation, and their rows in
`scheduler/harnesses/README.md`; the fake harness and its fixtures for that event; in `scheduler/unattended.md` and
`scheduler/unattended-followup.md`, the profile-switch lines of the resume section; in `scheduler/report.py`, the
Waiting-on-you item of a PR whose session stopped before its final review and the no-eligible-profile start clause;
in `scheduler/capacity.py`, the count of running sessions under a claim key (a resume's own live session does not count against its profile's `MAX_SESSIONS`) and a cooldown hold that never shortens an existing one, with `scheduler/capacity-s19.test.sh` (new);
in `scheduler/harness.py`, the `credential-path` operation (prints a profile's credential file path only; the auth hold's mtime key);
the new tests `scheduler/harness-s19.test.sh`, `scheduler/loop-s19-failover.test.sh`,
`scheduler/loop-s19-stranded.test.sh`, `scheduler/loop-s19-wait.test.sh`, `scheduler/loop-s19-restart.test.sh` and
`scheduler/loop-s19-error.test.sh`, `scheduler/loop-s19-error2.test.sh`, their fixtures `scheduler/testdata/lib/loop-s19.sh`,
`scheduler/testdata/lib/loop-s19-restart.sh`, `scheduler/testdata/lib/loop-s19-error.sh` and
`scheduler/testdata/lib/fake-harness-s19.py`, and their lines in the `Makefile`'s `TESTS`; the `SCHED_PROFILES` row and the
recovery section of `README.md` and `scheduler/readme-s19.test.sh` (new).
**Resolves:** #319, #311

## Purpose
After this node every new attempt runs on an eligible inference profile chosen for it. With `SCHED_PROFILES` set, the
loop takes the first eligible profile in the order; when one reaches a hard limit it is marked ineligible at once and
the work moves to the next, while an interrupted worktree, its commits, the brief, the frozen tests and the evidence
stay. A restart across profiles is a fresh conversation over the same worktree, never a `--resume` of a conversation
the new provider cannot read. A recognized provider failure (a bad credential, an empty balance, a rate limit, a
network failure, a timeout or a hang) uses no start and no FAILED, while an unrecognized failure stays an ordinary
failed try, so neither kind retries without bound; with no eligible profile the unit waits and says why, and an
unavailable preferred profile never keeps the loop from starting when another is eligible. A node session stopped by a
hard limit after opening its PR no longer leaves a PR without its fresh review: it is resumed on an eligible profile or
shown Waiting. The recovery keeps S04's resume contract and the node skill's TDD and final-review steps.

## Tests
- `scheduler/harness-s19.test.sh` (new): each recorded raw failure (HTTP 401, 403, a 429 with `Retry-After`, a 500, a
  connection reset) gives one `provider_error` event with its kind and retry hint, a rebuild equals the live events,
  the fake harness can emit the event, and a session that then does real work has no provider error in its last
  events. `scheduler/harness.test.sh`'s conformance cases cover the new event.
- `scheduler/loop-s19-failover.test.sh` (new), end to end with the fake harness, fake usage readings and a fake
  `claude` that records its environment and arguments:
  - With `SCHED_PROFILES=a,b,c`, a ready node's start takes `a`, records it and says so; `a`'s rejected window marks it
    ineligible and the next start in the same tick takes `b`; `b`'s hard limit moves the next to `c`; the order is
    `SCHED_PROFILES`', and `SCHED_PROFILE` must be its first entry.
  - An idle-by-limit session on a hard-held `a` is stopped once `b` is eligible and restarted in the same worktree
    with no `--resume`; its commits, brief and frozen tests are unchanged, its uncommitted changes are in S04's
    leftover patch, and its rendered `unattended.md` names `a`, `b` and that the old conversation is unavailable.
  - A hard limit on a profile does not stop other running sessions of it; an ineligible `a` becomes eligible again at
    its reset (or `COOLDOWN`), and the next start takes it.
  - A priority unit starts on a profile held only by a soft reason; a normal unit does not, and takes the next
    eligible profile.
  - A cross-profile restart keeps the worktree's RED commit, frozen tests, brief and evidence, and its rendered prompt
    keeps S04's resume section and the node skill's RED/GREEN and final-review steps; the recovered session does not
    redo a committed and reviewed slice.
- `scheduler/loop-s19-stranded.test.sh` (new): a node session that ends with a PR and no `QUESTION.md` after a hard
  limit, whose PR head has no `Fresh review` comment, is restarted on an eligible profile (fresh when the profile
  changed) and posts its final review; with none eligible it is one Waiting-on-you item naming the reason; a PR with a
  `Fresh review` at its head is not restarted, and one with a question waits for the answer.
- `scheduler/loop-s19-wait.test.sh` (new): with every profile ineligible, no unit starts, no turn is taken, `starts` is
  unchanged and no FAILED appears, one line per streak says why, and the unit starts once a profile is eligible; a
  provider error uses no start and writes no FAILED, twice in a row; a loop stopped and started again keeps the
  running unit's profile and the capacity record and selects from it; with no settings the loop behaves as today.
  - With `SCHED_PROFILES=a,b` and `a`'s credential missing or unreadable, the loop starts, logs `a` unavailable and
    selects `b`; with only `SCHED_PROFILE=a` and no credential the loop refuses to start as today; with every profile
    unavailable it still starts and holds work with the reasons.
  - An insufficient balance (`balance`), a request timeout (`timeout`) and an error written only on `session.stderr`
    or only in the exit code each use no start, mark the profile and move the unit; a start with no `start` event past
    `SCHED_START_TIMEOUT` is a timeout.
  - A running session whose raw log has not grown for `SCHED_HANG` and whose process tree has no live child is a
    hang: it is stopped as infrastructure, its start given back, the profile marked and the unit moved to the next
    eligible profile; a session with a live child (a running tool, subagent or command) or a log that grew within the
    window is not a hang.
  - A `balance` hold ends after `capacity.py refresh --profile <name>` or a later successful probe or session, with no
    credential change; an `auth` hold still waits for the credential file to change.
  - A failure that matches no provider kind is an ordinary failed start: `starts` grows and a second one writes
    FAILED, so an unknown failure cannot retry without bound.
- `scheduler/readme-s19.test.sh` (new): the README's `SCHED_PROFILES` row, the recovery section and the provider-error
  row of the harness README.

- The cases named above for a hard limit, the cross-profile restart and the priority/soft-hold pair live in `scheduler/loop-s19-restart.test.sh`; those for a provider error, a start timeout, a hang, an unknown failure and the balance and auth holds live in `scheduler/loop-s19-error.test.sh` (and, for a session that recovered from a provider error and a node feedback session, `scheduler/loop-s19-error2.test.sh`) (split from the files above for the per-file time budget).

## Changes
1. **The settings.** `SCHED_PROFILE` names the profile to use; `SCHED_PROFILES` is a comma-separated order of eligible
   profiles for automatic failover. When both are set, `SCHED_PROFILE` must be the first entry of `SCHED_PROFILES`;
   otherwise the loop exits 2 with a message. With only `SCHED_PROFILE` the order is that one profile (no failover);
   with only `SCHED_PROFILES` the order is as given; with neither the built-in `anthropic` profile is used and nothing
   fails over. An unknown name in either exits 2. *S19-AC-1.*
2. **Selection before every start.** Before asking for a turn or starting a session, the loop asks T06's
   `capacity.py select` for the first eligible profile in its order (with `--priority` for a priority unit); the
   chosen name goes to `run-session.sh` and to the unit's state folder (`profile`, and a `profiles` line with its
   time), and the start's status-log event names it. With no eligible profile the unit is not started and no turn is
   taken. S09's pickup and T06's probe take their profile the same way. *S19-AC-1, S19-AC-6.*
3. **A hard limit moves the work at once.** When a session ends on the plan's usage limit (T01's `limit_exit`), its
   profile is marked ineligible until the last rejected reading's reset (or `COOLDOWN` when none is known), and the
   same tick's later starts take the next eligible profile. A running session of that profile is not stopped; an
   idle-by-limit session (S06) on a profile that is held (before or after its reset) with another profile eligible is stopped and restarted
   fresh on the next eligible profile, in the same worktree and branch, with S04's leftover step, so its commits, brief,
   frozen tests and evidence survive. With no other eligible profile it waits for the reset as S06 does. *S19-AC-2.*
4. **A recognized provider failure is infrastructure, not a failed try.** The Claude Code backend translates a failed
   API call or connection into one `provider_error` event with its kind (`auth`, `balance`, `rate`, `network`, `server`,
   `timeout`) and a retry hint when the stream carries one; it also recognizes a failure that appears only on
   `session.stderr` or only in the exit code (401, 402, 403, a 429, a 5xx, a timeout, a connection reset; from the exit code alone only 124, the code of `timeout(1)`, which gives a `timeout` event, since no other exit code carries a provider status) and writes
   the event from there. A session that ends with a recognized provider failure and produced no PR or question gives
   its start back (`starts` unchanged, like a limit exit), writes no FAILED, and its profile is put in a cooldown
   (`Retry-After`, else `COOLDOWN`); an `auth` error holds it until its credential file changes (its mtime), since a
   cooldown would only retry the same rejection, while a `balance` error holds it until the owner replenishes and
   refreshes the capacity (`capacity.py refresh --profile <name>`, T06) or a later probe or session succeeds — no
   credential change is needed. The unit restarts on the next eligible profile. A
   failure that matches no provider kind is **not** infrastructure: it counts as an ordinary failed start, so two in a
   row write FAILED and an unknown failure cannot retry without bound. *S19-AC-3, S19-AC-12.*
5. **A different profile restarts the conversation fresh.** Whenever the chosen profile differs from the profile of
   the session it continues, the loop starts a new session (never S06's `--resume` of the old conversation) in the same
   worktree and branch; the rendered resume section names the old and the new profile and says the old conversation is
   not available on this provider, so the run carries on from its brief, logs, commits and CI runs. A same-profile
   limit resume still uses S06's conversation resume. *S19-AC-4.*
6. **A PR is not left without its review (#311).** A node session that ends with a PR and no `QUESTION.md` or
   `WAITING-PR` after a hard limit or a provider error, and whose PR's head has no `Fresh review` comment (U04's
   first-line format), is not treated as finished: the loop records the end reason even though the session ended with
   a PR (S04's rule that such an end removes `stopped` is superseded for this case), so the rendered resume section
   names it; with an eligible profile the node is restarted as a resume (fresh when the profile changed) and its final
   review follows; with none it is one "Waiting on you" item naming the PR and the reason, and the status log says so
   once. A PR with a `Fresh review` at its head, or a session that ended normally, is left as it is. *S19-AC-5.*
7. **No eligible profile waits.** When no profile is eligible, the unit keeps its place, takes no turn, uses no start
   and writes no FAILED; one status-log line per streak names the reasons. The report's start clause and queue say it
   waits for an inference profile. A profile becoming eligible lets it start at its turn. *S19-AC-6.*
8. **A restart keeps the identity and the accounting.** The unit's `profile`/`profiles`, T06's capacity record and
   the cooldowns are on disk; a loop stopped and started again takes a running session over with its profile and
   selects the next start from the record. *S19-AC-7.*
9. **No setting, no change.** With neither setting the loop starts every unit as today on the built-in profile, and
   the existing tests pass unchanged. *S19-AC-8.*
10. **Documentation.** The README's Tuning table gains `SCHED_PROFILES`, `SCHED_START_TIMEOUT` and `SCHED_HANG` and a
    recovery section (the order, the hard limit, the fresh restart, the cooldown, the balance refresh, the stranded
    PR); the harness README's event table gains `provider_error`. A test checks both. *S19-AC-9.*
11. **The loop starts with an unavailable preferred profile.** With `SCHED_PROFILES`, the loop's start check accepts
    the configuration when at least one listed profile has a readable profile file and credential; an unavailable
    preferred profile is logged once, marked unavailable in the capacity record and skipped, and the first eligible
    profile is selected. With only `SCHED_PROFILE` pinned, a missing credential still refuses the loop's start as
    today. With no profile eligible the loop still starts and holds work with the reasons, rather than exiting.
    *S19-AC-10.*
12. **Hangs and start timeouts, from signals the harness has.** A start that writes no `start` event within
    `SCHED_START_TIMEOUT` (default 120 s) is stopped and treated as an infrastructure timeout: no start used, the
    profile in a cooldown, the unit moved to the next eligible profile. A running session is a hang when the raw log
    that `harness.log_stat` reports has neither grown nor changed its mtime for `SCHED_HANG` (default 900 s) **and**
    the session's process tree has no live child process (a running tool, subagent or command); the loop then stops
    the session as infrastructure, gives its start back, puts the profile in a cooldown and restarts the unit on the
    next eligible profile. It assumes no request or response event the CLI may not emit: the log's growth and the
    process tree are the observable signals the harness already provides, and a session with a live child or a log
    that grew within the window is not a hang. *S19-AC-11.*
13. **TDD and evidence are preserved during recovery.** The fresh restart's rendered prompt keeps S04's resume section
    and the node skill's RED/GREEN and final-review steps; the worktree's RED commits, frozen tests, brief and
    evidence are untouched, a committed and reviewed slice is not redone, and the recovered session's PR body carries
    both attempts' criterion → evidence rows. *S19-AC-13.*

## Gate
- **S19-AC-1** — With both settings, the order is `SCHED_PROFILES`' and `SCHED_PROFILE` must be its first entry, else the loop exits 2 with a message; with only `SCHED_PROFILE` the order is that profile; with neither the built-in profile is used and nothing fails over; an unknown name exits 2. Every start takes the first eligible profile, passes it to `run-session.sh`, records it in the unit's `profile` and `profiles`, and names it in the start's status line. *Verify:* `sh scheduler/loop-s19-failover.test.sh` and `sh scheduler/loop-s19-wait.test.sh`.
- **S19-AC-2** — A hard limit marks its profile ineligible until its reset (or `COOLDOWN`), and the next start takes the next eligible profile; other running sessions of that profile are not stopped; an idle-by-limit session on a hard-held profile is stopped and restarted fresh on the next eligible profile in the same worktree and branch with its commits, brief, frozen tests and evidence unchanged and its uncommitted changes in S04's leftover patch; with no other eligible profile it waits for the reset as S06 does. *Verify:* `sh scheduler/loop-s19-restart.test.sh`.
- **S19-AC-3** — A recorded 401, 403, 429 (with `Retry-After`), 500 and connection reset each give one `provider_error` event of its kind in the session's log; a session ending with one and no PR or question gives its start back, writes no FAILED (twice in a row too), puts its profile in a cooldown (an `auth` error until its credential file changes) and restarts on the next eligible profile. *Verify:* `sh scheduler/harness-s19.test.sh`, `sh scheduler/loop-s19-error.test.sh` and `sh scheduler/loop-s19-error2.test.sh`.
- **S19-AC-4** — When the chosen profile differs from the continued session's, the restart is a new session in the same worktree and branch, with no `--resume` of the old session id, and its rendered resume section names both profiles and says the old conversation is unavailable; a same-profile limit resume still uses S06's `--resume`. *Verify:* `sh scheduler/loop-s19-restart.test.sh`.
- **S19-AC-5** — A node session that ends with a PR and no question after a hard limit or provider error, whose PR's head has no `Fresh review` comment, is restarted on an eligible profile (fresh when it changed) and its final review follows, or is one Waiting-on-you item naming the reason when none is eligible; a PR whose head has a `Fresh review` is not restarted, and a question waits for its answer. *Verify:* `sh scheduler/loop-s19-stranded.test.sh`.
- **S19-AC-6** — With no eligible profile no unit starts, no turn is taken, `starts` is unchanged and no FAILED is written; one line per streak names the reasons and the report/queue says the unit waits for an inference profile; it starts once a profile becomes eligible. *Verify:* `sh scheduler/loop-s19-wait.test.sh`.
- **S19-AC-7** — A loop stopped and started again while a unit runs takes the session over with its recorded profile, and the next selection uses the persisted capacity record and cooldowns. *Verify:* `sh scheduler/loop-s19-wait.test.sh`.
- **S19-AC-8** — With neither setting the loop starts every unit on the built-in profile as today, and the existing tests pass unchanged; a priority unit passes a soft hold but not a hard one. *Verify:* `sh scheduler/loop-s19-failover.test.sh` and the PR's CI.
- **S19-AC-9** — The README's Tuning table has the `SCHED_PROFILES`, `SCHED_START_TIMEOUT` and `SCHED_HANG` rows and its recovery section, and the harness README's event table has the `provider_error` row. *Verify:* `sh scheduler/readme-s19.test.sh`.
- **S19-AC-10** — With `SCHED_PROFILES=a,b` and `a`'s credential missing or unreadable, or its profile file unreadable (a name with no profile file at all is an unknown name and exits 2, S19-AC-1), the loop starts, logs `a` unavailable and selects `b`; with only `SCHED_PROFILE` pinned and no credential the loop refuses to start as today; with every profile unavailable it starts and holds work with the reasons. *Verify:* `sh scheduler/loop-s19-wait.test.sh`.
- **S19-AC-11** — A missing credential, an insufficient balance, a request timeout, an error that appears only on stderr or only in the exit code, a running session with no log growth and no live child past `SCHED_HANG`, and a start with no `start` event past `SCHED_START_TIMEOUT` are each recognized as infrastructure: no start used, the profile marked, the unit moved to the next eligible profile; a session with a live child or a log that grew is not a hang. *Verify:* `sh scheduler/harness-s19.test.sh`, `sh scheduler/loop-s19-wait.test.sh`, `sh scheduler/loop-s19-error.test.sh` and `sh scheduler/loop-s19-error2.test.sh`.
- **S19-AC-12** — A failure matching no provider kind is an ordinary failed start: `starts` grows, no infrastructure cooldown is applied, and a second one writes FAILED, so an unknown failure cannot retry without bound. *Verify:* `sh scheduler/loop-s19-error.test.sh`.
- **S19-AC-13** — A cross-profile restart keeps the worktree's RED commits, frozen tests, brief and evidence, its rendered prompt keeps S04's resume section and the node skill's RED/GREEN and final-review steps, a committed and reviewed slice is not redone, and the recovered session's PR body carries both attempts' criterion → evidence rows. *Verify:* `sh scheduler/loop-s19-restart.test.sh`.
- **S19-AC-14** — A `balance` hold ends after `capacity.py refresh --profile <name>` or a later successful probe or session, with no credential change; an `auth` hold still waits for the credential file to change. *Verify:* `sh scheduler/loop-s19-error.test.sh` and `sh scheduler/capacity.test.sh`.

## Risks
- The kinds of a provider failure are read from the CLI's error text and stream; an error whose shape differs is not
  treated as infrastructure, so it takes the ordinary two-try path and may write FAILED for a provider the code did
  not recognize. The kinds are conservative on purpose: a false negative costs a bounded retry, a false positive
  would spend the fleet's starts on a broken provider.
- A long tool run (a whole test suite, a CI watch) is not a hang while its child process is alive; a tool that is
  silent with no live child could still be mistaken for a hang after `SCHED_HANG`, which is set well above a normal
  request and a normal tool start.
- Moving an idle-by-limit session to another profile kills its in-memory context; its worktree, commits and brief
  survive, but it will re-read what it needs. Whether its brief is complete is session behaviour the fakes cannot show.
- A hard limit's reset may be unknown (a `result` naming a limit with no `rejected` reading); the cooldown then
  decides, and the profile may be retried before the real reset, where the provider rejects it again at no start cost.
- Reading a PR's comments for the `Fresh review` line adds a forge call per open PR of a stopped node; it is made only
  for a node whose session ended on a limit or provider error with a PR, not every tick.
- If every configured profile is metered and at or over its admission budget, the fleet waits until the owner raises
  the limit or refreshes the accounting; that is the intended safe failure.
