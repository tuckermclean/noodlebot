# S22 — independence-run

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S18, T06, S19, S20, S21 | none | M |

**Owns:** the end-to-end independence tests `scheduler/loop-independence-failover.test.sh`,
`scheduler/loop-independence-preserve.test.sh`, `scheduler/loop-independence-state.test.sh` and
`scheduler/loop-independence-scope.test.sh` (new, each under the 30 s file budget), their fixture
`scheduler/testdata/lib/independence.sh` (new) and their lines in the `Makefile`'s `TESTS`; the recorded run's
command and record, kept in the PR (no repository file).
**Resolves:** #319

## Purpose
After this node the initiative's acceptance is shown, not asserted. One set of end-to-end tests runs the whole machine
on fakes with three profiles and proves the failure matrix: Claude exhausted and DeepSeek continues, DeepSeek exhausted
and the local profile continues, both remote unavailable and local work continues; a provider failing during RED or
GREEN leaves the verified work intact; a failure after a PR still gets its final review; a restart keeps the profile
and the accounting; the spending limit is never passed; no eligible profile only waits; an exclusive scope starts no
unrelated work; and a deployment with none of the new settings is unchanged. One real unattended run deliberately
disables the active provider during development and completes verified work on another profile, and its record is the
issue's live evidence.

## Tests
- `scheduler/loop-independence-failover.test.sh` (new), with the fake harness, the fake forge and three profiles
  (`claude`, `deepseek`, `local`), `SCHED_PROFILES=claude,deepseek,local`:
  - `claude`'s rejected window: the next start takes `deepseek` and the unit runs to its PR; `deepseek`'s rejected
    window: the next start takes `local`; both remote profiles rejected or without credentials: `local` runs the unit.
    Each start's status line names the profile, and no start leaves the order for an ineligible profile.
  - A profile's hard limit marks it at once for the next attempt while the running session goes on; the unit's work is
    not restarted from scratch.
- `scheduler/loop-independence-preserve.test.sh` (new): a node whose session commits a RED slice and then ends on a
  provider error keeps its RED commit, frozen tests, brief and evidence; the next profile's session starts fresh over
  the same worktree, finishes the slice GREEN, and the PR's criterion → evidence table holds both attempts; a session
  that opens its PR and then ends on a provider error before its final review is resumed on the next profile, which
  posts the `Fresh review`, or is one Waiting-on-you item, never a PR with no review and no status.
- `scheduler/loop-independence-state.test.sh` (new): a loop stopped and started again between two attempts keeps the
  unit's profile, the capacity windows, the cooldown and the metered spend; the next attempt selects from the record;
  a metered profile at its spending limit starts nothing and the fake endpoint records no call after the limit; with
  every profile ineligible no unit starts, `starts` is unchanged, no FAILED is written and one line says why.
- `scheduler/loop-independence-scope.test.sh` (new): with `SCHED_SCOPE_ISSUES` set to the issue's number, an unrelated
  node, triage, update, feedback unit and pickup item never starts or is handled while an in-scope one does; with the
  settings removed, every unit starts as before and the built-in profile is used.
- The existing suite: `make test` in CI passes unchanged, which is the compatibility evidence.
- The recorded run in the PR (change 4).

## Changes
1. **One fixture, four test files.** `scheduler/testdata/lib/independence.sh` builds a machine with three profile
   files, the fake harness, the fake forge, fake usage readings and a small graph whose nodes resolve an issue; the
   four files cover the matrix in the Tests section, each under the 30 s file budget. *S22-AC-1 to S22-AC-7.*
2. **The failover matrix.** The tests drive the loop through: `claude` exhausted → `deepseek` continues; `deepseek`
   exhausted → `local` continues; both remote unavailable → `local` continues. Each checks the selected profile in the
   start's status line, the unit's PR, and that no start used an ineligible profile. *S22-AC-1.*
3. **The preservation and recovery cases.** The tests check that a provider failure during RED or GREEN leaves the RED
   commit, the frozen tests, the brief and the evidence, and that the next profile finishes the work; and that a
   failure after a PR still produces the final review or a Waiting item (#311). *S22-AC-2, S22-AC-3.*
4. **The recorded run.** The PR carries one recorded unattended run that deliberately disables the active provider
   during development: with `~/.config/noodlebot/oauth-token` moved aside (or the built-in profile made ineligible)
   and a configured alternative profile, a real unit (a triage or a small node on a scratch repository) runs to a PR
   or comment with its test-first evidence and CI, and the record names the disabled provider, the profile that ran
   it, the unit, the session log, the commits and the CI result. If no second profile is configured when the node
   runs, `QUESTION.md` asks the owner, and the answer, with the automated matrix, is the record; the gap is named in
   the PR. *S22-AC-8.*
5. **The compatibility case.** With none of `SCHED_PROFILE`, `SCHED_PROFILES`, `SCHED_SCOPE_ISSUES` and the probe
   settings set and no profile file, the fixture's units start on the built-in profile with today's environment, and
   the existing suite passes unchanged in CI. *S22-AC-7.*
6. **No new runtime code.** The node adds tests, a fixture and the record; a defect they find in a direct dep's files
   is fixed in this PR test-first, with its own RED and GREEN commits and no behaviour beyond the fix, and a defect
   elsewhere is a follow-up for the node that owns it. *S22-AC-9.*

## Gate
- **S22-AC-1** — End to end with three profiles: a rejected Claude window moves the next start to DeepSeek, a rejected DeepSeek window moves it to local, and both remote profiles unavailable run the unit on local; each start's status line names the profile and no start uses an ineligible one. *Verify:* `sh scheduler/loop-independence-failover.test.sh`.
- **S22-AC-2** — A provider failure during RED or GREEN leaves the RED commit, the frozen tests, the brief and the evidence in the worktree, and the next profile's session finishes the slice GREEN with both attempts in the PR's criterion → evidence table. *Verify:* `sh scheduler/loop-independence-preserve.test.sh`.
- **S22-AC-3** — A session that opens its PR and then stops on a hard limit or provider error gets its final review from the resumed session on an eligible profile, or is one Waiting-on-you item; no such PR is left with neither. *Verify:* `sh scheduler/loop-independence-preserve.test.sh`.
- **S22-AC-4** — A loop stopped and started between attempts keeps the unit's profile, the capacity windows, the cooldown and the metered spend, and the next attempt selects from that record. *Verify:* `sh scheduler/loop-independence-state.test.sh`.
- **S22-AC-5** — A metered profile at its spending limit starts nothing and its endpoint receives no call after the limit; with every profile ineligible no unit starts, `starts` is unchanged, no FAILED is written and one line says why. *Verify:* `sh scheduler/loop-independence-state.test.sh`.
- **S22-AC-6** — With `SCHED_SCOPE_ISSUES` set, no unrelated node, triage, update, feedback unit or pickup item starts or is handled, and an in-scope one runs; with the setting removed every unit starts as before on the built-in profile. *Verify:* `sh scheduler/loop-independence-scope.test.sh`.
- **S22-AC-7** — With none of the new settings set and no profile file, the fixture's units start on the built-in profile with today's environment and the existing suite passes unchanged in CI. *Verify:* `sh scheduler/loop-independence-scope.test.sh` and the PR's CI.
- **S22-AC-8** — The PR carries the recorded unattended run with the active provider deliberately disabled, naming the disabled provider, the profile used, the unit, the session log, the commits and the CI result; or the owner's answer when no second profile is configured, with the gap named. *Verify:* the record in the PR.
- **S22-AC-9** — The node adds only test files, the fixture and their `TESTS` lines; a fix its tests require in a direct dep's files is made test-first, with its own RED and GREEN commits, and it adds no runtime behaviour of its own. *Verify:* the PR's diff and review.

## Risks
- The matrix runs on fakes; it proves the scheduler's decisions, not a provider's real behaviour. The recorded run is
  the live evidence, and it is one unit, not the whole graph.
- The recorded run needs a configured second profile; without one the node records the owner's answer and the live
  evidence is missing until the owner provides an endpoint, which the PR names.
- The four test files share one fixture; a change to the fixture can weaken several cases at once, so each file's
  cases check the state and the status lines, not only that a session started.
- The compatibility case runs a fixture, not every deployment; the whole existing suite in CI is the wider evidence.
