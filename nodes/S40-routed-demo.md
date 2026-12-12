# S40 — routed-demo

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| later | S34, S39 | none | S |

**Owns:** the record, kept in the PR; `scheduler/harnesses/codex-roles` when the recorded run's result check records a
violation (the reviewer named there is taken back out).
**Resolves:** #345

## Purpose
One real node build under a version 2 policy and a catalog, in which the build's role runs land on more than one pool
with Codex among them, and whose PR's evidence table gives each role run's role, rung, model and pool. It is the
recorded evidence S34-AC-6 asked for, moved here by the owner's answer on issue #345 (Q1, option (a)), and the
demonstration that S39's qualification holds: it is the first node build after S39 is merged and deployed, so the live
router reads the `codex-roles` that names `reviewer`. A Codex reviewer role run in that build is the evidence the held
request on issue #345 asked for; if its result check records a violation, the role is taken back out and the owner is
asked. It is `later` because it is built only when `~/.config/noodlebot/models.json` is version 2 and
`~/.config/noodlebot/catalog.json` is valid, and those files are the owner's alone. The build's own session may run
under Codex by S34's routed dispatch, which makes it the recorded run of a node build orchestrated on Codex too; the
node asks the owner before that session as it does before the first Codex role run.

## Tests
- A recorded real run (Change 1): one node build under the version 2 policy and the catalog, its PR's evidence table
  giving each role run's role, rung, model and pool, with role runs on more than one pool and Codex among them. There is
  no test file for the record itself.

## Changes
1. **The demonstration.** One real node build on this repository under a version 2 policy and a valid catalog completes
   the regime (RED, GREEN, review, the PR with its evidence table), its role runs land on more than one pool with Codex
   among them, and its evidence table gives, for every tester, implementer and reviewer run, its role, rung, model and
   pool from the role request's result. The build is this node's own when its session runs under such a policy, else the
   loop's first other node build under it after S39 is deployed; the build's PR is linked in this PR and in issue #345.
   At least one role run of the build is a Codex reviewer role session, served on a Codex pool. The build's own session
   may run under Codex (S34's routed dispatch); when it does, it is the recorded run of a node build orchestrated on
   Codex, and the evidence table also gives its session's pool. *S40-AC-1.*
2. **The stops.** When `~/.config/noodlebot/models.json` is not version 2, or there is no valid catalog, the node writes
   `QUESTION.md` saying so and ends: it never writes, edits or copies either file. Before the first Codex role run, and
   before the build's first Codex node session, it writes `QUESTION.md` asking the owner's go and ends; the session
   resumed after the answer makes the run. When the router routes none of the build's role runs to a Codex pool, the node
   writes `QUESTION.md` with the routes the router
   recorded and ends: it never writes the policy or the catalog to force a pick. If the Codex role run's result check
   records a violation, the node takes `reviewer` back out of `scheduler/harnesses/codex-roles`, records the violation
   with its reason, and asks the owner. *S40-AC-1.*

## Gate
- **S40-AC-1** — A recorded real node build under a version 2 policy and a catalog completes the regime (RED, GREEN, review, the PR with its evidence table), its role runs land on more than one pool with Codex among them, and its evidence table gives the role, rung, model and pool of every role run (the build's own session may be a Codex one, its pool given too); or, if the Codex role run's result check records a violation, the record of that violation, `reviewer` taken back out of `scheduler/harnesses/codex-roles`, and the owner's question. *Verify:* a recorded run: the build's PR and its evidence table, linked in the PR and in issue #345, or the recorded violation and the question.

## Risks
- The record is one run: it shows what that build did once, not that every routed build keeps those routes.
- It waits on the owner's policy and catalog, which sessions never write; until they are in place it asks and does
  nothing else, so issue #345's acceptance stays open by design.
- The Codex role run spends the owner's ChatGPT plan and starts only after the owner's go.
- The router, not this node, picks the model and pool within the rung: a policy that never offers Codex at the
  reviewer's rung leaves the criterion unmet, and the node asks rather than editing the owner's files.
- If the run records a violation, the node takes `reviewer` back out of `codex-roles` and asks; the qualification then
  waits on the fix the violation names, and the record is that violation rather than a successful Codex reviewer run.
- It is the first build after S39 is deployed, so it waits until that merge reaches the live checkout; a build started
  before then is not this node's record.
