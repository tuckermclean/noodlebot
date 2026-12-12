# S39 — routed-demo

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| later | S34, S36 | none | S |

**Owns:** the record, kept in the PR; `scheduler/harnesses/codex-roles` (the guard role or roles the recorded
build qualifies); in `scheduler/harnesses/README.md`, the "Codex role sessions" sentence that says `codex-roles` is empty and
the role line(s) of "Roles and session kinds under Codex" that the qualification changes; and the lines of
`scheduler/harness-s29.test.sh` and `scheduler/harness-s36.test.sh` that pin those (frozen test lines: the owner's
approval is asked before the first Codex role run and recorded in the answer, and the lines are then changed on the node
branch, test-first).
**Resolves:** #345

## Purpose
S34 moves every role dispatch under a version 2 policy to a role request, and its wording checks prove the skill says so;
S36 gives a Codex role session its role's sandbox and a result check. This node is the other half of issue #345's
acceptance: one real node build under a version 2 policy and a catalog, in which the build's role runs land on more than
one pool, with Codex among them, and whose PR's evidence table gives each role run's rung, model and pool. It replaces
the Codex qualification request the owner held on issue #345 on 2026-12-12: the build's own Codex role run is the
qualification evidence, so no separate scratch-fixture exercise is built. It was criterion S34-AC-6 until the owner
decided on issue #345 (Q1, option (a)) to move it here, so that S34 merges on its wording checks and the recorded run
waits for the owner's policy file and catalog. It is `later` for that reason: it is built when
`~/.config/noodlebot/models.json` is version 2 and `~/.config/noodlebot/catalog.json` is valid, and those files are the
owner's alone.

## Tests
- A recorded real run (Change 1): one node build under the version 2 policy and the catalog, its PR's evidence table
  giving each role run's role, rung, model and pool, with role runs on more than one pool and Codex among them. There is
  no test file for the record itself.
- `scheduler/harness-s29.test.sh` and `scheduler/harness-s36.test.sh`, changed only in the lines that pin
  `codex-roles`'s emptiness and the qualified role's line of the README section (Change 2): every other `PASS:` line is
  the same, and the changed lines check the new statement.

## Changes
1. **The demonstration.** One real node build on this repository under a version 2 policy and a valid catalog completes
   the regime (RED, GREEN, review, the PR with its evidence table), its role runs land on more than one pool with Codex
   among them, and its evidence table gives, for every tester, implementer and reviewer run, its role, rung, model and
   pool from the role request's result. The build is this node's own when its session runs under such a policy, else the
   loop's first other node build under it; the build's PR is linked in this PR and in issue #345. At least one role run
   of the build is a Codex role session, served on a Codex pool. *S39-AC-1.*
2. **The Codex role the build qualifies.** As the held qualification request on issue #345 asked, the build's Codex role
   run is the qualification, with one run per role and no sweep: before it, the node names in
   `scheduler/harnesses/codex-roles` the guard role or roles whose every row of S36's sandbox-and-result-check table is
   `enforced` (the reviewer today), and states in `scheduler/harnesses/README.md` what the run shows, in the "Codex role
   sessions" sentence about an empty file and in that role's line of "Roles and session kinds under Codex". It changes the
   S29 and S36 case lines that pin the old statement to the new one, and no other case. If a Codex role run's result check
   records a violation, the node names no role for it, records the violation, and asks the owner if the criterion then
   cannot be met. *S39-AC-1.*
3. **The stops.** When `~/.config/noodlebot/models.json` is not version 2, or there is no valid catalog, the node writes
   `QUESTION.md` saying so and ends: it never writes, edits or copies either file. Before the first Codex role run it
   writes `QUESTION.md` asking the owner's go (with, together, approval of each frozen test line Change 2 changes) and
   ends; the session resumed after the answer makes the change and the run. When the router routes none of the build's
   role runs to a Codex pool, the node writes `QUESTION.md` with the routes the router recorded and ends: it never writes
   the policy or the catalog to force a pick. *S39-AC-1.*

## Gate
- **S39-AC-1** — A recorded real node build under a version 2 policy and a catalog completes the regime (RED, GREEN, review, the PR with its evidence table), its role runs land on more than one pool with Codex among them, and its evidence table gives the role, rung, model and pool of every role run. *Verify:* a recorded run: the build's PR and its evidence table, linked in the PR and in issue #345.

## Risks
- The record is one run: it shows what that build did once, not that every routed build keeps those routes.
- It waits on the owner's policy and catalog, which sessions never write; until they are in place it asks and does
  nothing else, so issue #345's acceptance stays open by design.
- The Codex role run spends the owner's ChatGPT plan and starts only after the owner's go.
- The router, not this node, picks the model and pool within the rung: a policy that never offers Codex at the qualified
  role's rung leaves the criterion unmet, and the node asks rather than editing the owner's files.
- S36's table marks the tester's and the implementer's rules `not enforced`, so only the reviewer can be qualified today;
  the other roles wait for the follow-up those rows name.
- The qualification changes frozen lines of S29's and S36's tests; until the owner approves them in the answer, the node
  changes none.
