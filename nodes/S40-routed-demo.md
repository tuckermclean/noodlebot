# S40 — routed-demo

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| later | S34, S39 | none | S |

**Owns:** the record, kept in the PR; `scheduler/harnesses/codex-roles` when the recorded run's result check records a
violation (the reviewer named there is taken back out).
**Resolves:** #345

## Purpose
Record one real routed node build under a version 2 policy and a valid catalog, with a routed Codex reviewer and a PR
whose evidence table gives each role run's role, rung, model and pool. A build whose role runs all land on Codex
qualifies. This is the recorded evidence S34-AC-6 asked for and demonstrates S39's reviewer qualification on the
live router. Record the next new implementation-node build the loop picks after the owner's approval on issue #345,
excluding S45. It is `later` because it is built only when `~/.config/noodlebot/models.json` is version 2 and
`~/.config/noodlebot/catalog.json` is valid, and those files are the owner's alone.

## Tests
- A recorded real run (Change 1): the selected build under the version 2 policy and the catalog, including a routed
  Codex reviewer and the PR's evidence table giving every role run's role, rung, model and pool. There is no test file
  for the record itself.

## Changes
1. **The demonstration.** Record the next new implementation-node build the loop picks after the owner's approval
   on issue #345, excluding S45. That build completes the regime (RED, GREEN, review, and a PR with its evidence
   table) under a version 2 policy and a valid catalog. At least one reviewer role request is served on a Codex pool.
   All role runs may land on Codex. The build's evidence table gives every tester, implementer and reviewer run's role,
   rung, model and pool from the role request's result. Link the build's PR in this PR and in issue #345. *S40-AC-1.*
2. **The stops.** When `~/.config/noodlebot/models.json` is not version 2, or there is no valid catalog, the node writes
   `QUESTION.md` saying so and ends: it never writes, edits or copies either file. Before the first Codex role run it
   writes `QUESTION.md` asking the owner's go and ends; the session resumed after the answer makes the run. When the
   router routes none of the build's role runs to a Codex pool, the node writes `QUESTION.md` with the routes the router
   recorded and ends: it never writes the policy or the catalog to force a pick. If the Codex role run's result check
   records a violation, the node takes `reviewer` back out of `scheduler/harnesses/codex-roles`, records the violation
   with its reason, and asks the owner. *S40-AC-1.*

## Gate
- **S40-AC-1** — The selected routed node build under a version 2 policy and a valid catalog completes the regime (RED, GREEN, review, the PR with its evidence table), includes a routed Codex reviewer, and its evidence table gives the role, rung, model and pool of every role run. All role runs may land on Codex. If the Codex role run's result check records a violation, the criterion instead requires the record of that violation, `reviewer` taken back out of `scheduler/harnesses/codex-roles`, and the owner's question. *Verify:* a recorded run: the build's PR and its evidence table, linked in the PR and in issue #345, or the recorded violation and the question.

## Risks
- The record is one run: it shows what that build did once, not that every routed build keeps those routes.
- It waits on the owner's policy and catalog, which sessions never write; until they are in place it asks and does
  nothing else, so issue #345's acceptance stays open by design.
- The Codex role run spends the owner's ChatGPT plan and starts only after the owner's go.
- The router, not this node, picks the model and pool within the rung: a policy that never offers Codex at the
  reviewer's rung leaves the criterion unmet, and the node asks rather than editing the owner's files.
- If the run records a violation, the node takes `reviewer` back out of `codex-roles` and asks; the qualification then
  waits on the fix the violation names, and the record is that violation rather than a successful Codex reviewer run.
- The selected build must run after the live checkout enables Codex reviewers through S39.
