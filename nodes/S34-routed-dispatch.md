# S34 — routed-dispatch

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S33, S24 | none | M |

**Owns:** in `plugin/skills/node/SKILL.md`, the routed dispatch under `$NOODLEBOT_ROLES` (a paragraph of the role
section, and the sentences of the slice procedure, the fresh review, the feedback and update procedures and the
resolution review that dispatch a role agent), the rung each dispatch uses, the `difficult` attempt, and the table of
what moves and how each guard is kept; in `plugin/skills/triage/SKILL.md` (update procedure, step 4) and
`plugin/skills/adopt/SKILL.md`, the resolution review's routed dispatch; in `scheduler/unattended*.md`, the same rule
wherever a session template repeats the dispatch or the budget; `plugin/skills/node/skill-s34.test.sh` (new) and its line
in the `Makefile`'s `TESTS`.
**Resolves:** #345

## Purpose
After this node a node build under a version 2 policy runs every role on the best-value model of its rung at that
moment, on any pool: each tester, implementer, slice reviewer, whole-node reviewer and resolution review is a role
request (S33) instead of an Agent tool dispatch, with the same prompt. The orchestrator still decides the rung (up only
on an attempt's actual failure or a reviewer's findings) and the market decides the model within it (sideways on a
pool's exhaustion). One `difficult` attempt follows a ladder that is used up, before the slice stops to ask the owner.
Only the dispatch moves out of the session; TDD, the frozen-test lines, the role guard and independent review are kept
as the table in Changes 5 says. Version 1 and no file keep S24's rules exactly.

## Tests
- `plugin/skills/node/skill-s34.test.sh` (new): wording checks, each asserting the sentence of one rule of Changes 1–5
  in the node skill, and the routed resolution review's sentence in the triage and adopt skills and in each session
  template that repeats the dispatch (found by grep for `implementer attempts` and `dispatch`): the role request with
  its role, rung, agent and prompt; the wait; the rungs of the implementer, the tester and the reviewers; the budget as
  the ladder's length from `$NOODLEBOT_ROLES ladder`; the `difficult` attempt and then step 7; a waiting request never a
  rung change; S24's rules without `$NOODLEBOT_ROLES`; each row of the table. No mutation sweep (D27).
- The existing `plugin/skills/node/skill.test.sh` and `plugin/skills/node/ladder.test.sh`, unchanged, at the node's
  base and head: every `PASS:` line the same.
- A recorded real run (S34-AC-6).

## Changes
1. **The routed dispatch (`plugin/skills/node/SKILL.md`).** When the session has `$NOODLEBOT_ROLES` (the loop gives it
   only under a version 2 policy, S33), every role dispatch of the skill is `"$NOODLEBOT_ROLES" start --role <policy
   role> --rung <k> --agent <role agent> --prompt-file <file>` with the prompt the Agent tool would have been given,
   followed by `"$NOODLEBOT_ROLES" wait --id <n>` until it has a result; the result's report is the agent's report and
   its routes go into the evidence. The role agent is the one the repository's `AGENTS.md` names, else the plugin's, as
   today. A `waiting` or `running` answer is waited through; it is never an attempt's failure. *S34-AC-1.*
2. **The rungs.** The implementer's attempt *k* uses rung *k*, and the slice's budget is the implementer ladder's
   length (`"$NOODLEBOT_ROLES" ladder --role implementer`); each attempt is a new role session given every earlier
   finding and every failed diff SHA (S24's rule). The first tester of a slice uses rung 1 and a new tester after
   `blocked` or an invalid RED uses the next rung. A slice reviewer, whole-node reviewer or resolution review uses rung
   1, and a run of it that ends with no verdict is run again one rung up; its `request_changes` is a finding for the
   implementer, not a failure of the reviewer. A rung is never skipped and never repeated on the orchestrator's own
   account: another model of the same rung is the scheduler's sideways move, not a new attempt. *S34-AC-2.*
3. **The `difficult` attempt.** When a role's last rung fails (the implementer's last attempt, a tester at its last
   rung blocked or invalid, a reviewer at its last rung with no verdict), the orchestrator makes one more request,
   `--role difficult --rung 1 --as <tester|implementer|reviewer>` with the same agent and everything the earlier
   attempts were given; when that fails too, the slice goes to step 7 as it does today. *S34-AC-3.*
4. **Without `$NOODLEBOT_ROLES`.** Every dispatch is the Agent tool's, under S24's rules (the policy's pairs with a
   version 1 file, the frontmatter and the budget of 4 without one), with no change to their wording. *S34-AC-4.*
5. **What moves and how each guard is kept.** The skill states this table:

   | Part of the slice loop | Under `$NOODLEBOT_ROLES` |
   |---|---|
   | The brief, the slices and the criteria each slice takes | Stays with the orchestrator. |
   | The dispatch of a tester, implementer or reviewer | Moves to the loop: a role request, served as a new role session in the node's worktree. |
   | The model of a run | The orchestrator picks the rung (vertical); the router picks the model within it (horizontal, S31). |
   | The RED check (the commit touches only test paths, the red targets fail for the stated reason) | Stays with the orchestrator, unchanged. |
   | The GREEN check (no test line changed, the red targets and the quick gate pass) | Stays with the orchestrator, unchanged. |
   | Frozen-test lines | Unchanged: the orchestrator's checks, the PR's checks and the auto-gate's point. |
   | Role separation | The role guard holds the whole role session to its role (S33), and the orchestrator's checks of each handoff stay. |
   | Independent review | Each reviewer is a new session that has seen no earlier transcript, as a fresh subagent is. |
   | The retry budget and step 7 | Stay with the orchestrator: the ladder's length, then `difficult`, then step 7. |
   | The evidence table | Stays, with each run's model and pool from its result. |

   The triage and adopt skills' resolution review and every session template that repeats a dispatch say the same in
   one sentence each. *S34-AC-5.*
6. **The demonstration.** One real node (or one slice of it) on this repository is built under a version 2 policy and
   a catalog, and its PR's evidence table gives, for every tester, implementer and reviewer run, its role, rung, model
   and pool from the role request's result. If the machine has only one pool configured when the node is built, the PR
   says so and the run shows the routing within that pool; crossing pools is then shown by S33's loop case alone, and
   the PR says that too. *S34-AC-6.*

## Gate
- **S34-AC-1** — The node skill says that with `$NOODLEBOT_ROLES` every role dispatch is a role request with its role, rung, agent and the prompt the Agent tool would get, waited on until it has a result, and that a waiting or running answer is not a failure. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-2** — The skill gives the implementer's attempt *k* rung *k* with the budget from `$NOODLEBOT_ROLES ladder`, a new tester after `blocked` or an invalid RED the next rung, a reviewer with no verdict the next rung, and says another model of the same rung is not a new attempt. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-3** — The skill says a role's failed last rung is followed by one `difficult` request with the same agent and history, and then step 7. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-4** — Without `$NOODLEBOT_ROLES` the skill's dispatch and budget sentences are S24's: every `PASS:` line of `plugin/skills/node/ladder.test.sh` and `plugin/skills/node/skill.test.sh` at the base is the same at the head. *Verify:* `sh plugin/skills/node/ladder.test.sh`, `sh plugin/skills/node/skill.test.sh` and `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-5** — The node skill states the table of Changes 5, row by row, and the triage and adopt skills' resolution review and each session template that repeats a dispatch carry the routed sentence. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-6** — A recorded real build of one node or slice under a version 2 policy and a catalog completes the regime (RED, GREEN, review, the PR with its evidence table) and its table gives the role, rung, model and pool of every role run, or the PR's statement that only one pool was configured. *Verify:* a recorded run: the node's PR and its evidence table, linked in issue #345.

## Risks
- The wording checks prove the skill says the rules, not that the orchestrator follows them; S34-AC-6's one run is the
  behaviour's evidence.
- A role session starts a new harness process and reloads the worktree's context, which a subagent did not; small
  slices pay that overhead on every run.
- The orchestrator waits through a request with nothing eligible for as long as it lasts; its own session stays open
  meanwhile, and S19's hang check sees its polling as activity.
