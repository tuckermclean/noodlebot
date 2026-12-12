# S34 — routed-dispatch

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S33, S24, S36 | S40 | M |

**Owns:** in `plugin/skills/node/SKILL.md`, the routed dispatch under `$NOODLEBOT_ROLES` (a paragraph of the role
section, and the sentences of the slice procedure, the fresh review, the feedback and update procedures and the
resolution review that dispatch a role agent), the rung each dispatch uses, the `difficult` attempt, and the table of
what moves and how each guard is kept; in `plugin/skills/triage/SKILL.md` (update procedure, step 4) and
`plugin/skills/adopt/SKILL.md`, the resolution review's routed dispatch; in `scheduler/unattended*.md`, the same rule
wherever a session template repeats the dispatch or the budget; in `scheduler/router.py`, the routed pick of a
role-dispatching session kind whose roles are role requests; in `scheduler/loop.sh` and `scheduler/run-session.sh`, the
roles gate under routed dispatch and the check of a node, update or feedback session's own result, with their lines in
the header comments; in `scheduler/role_check.py`, the orchestrator's rule over a session's own changes and the snapshot
that separates them from its role requests; `plugin/skills/node/skill-s34.test.sh` (new), `scheduler/router-s34.test.sh`
(new), `scheduler/loop-s34.test.sh` (new), `scheduler/loop-s34-check.test.sh` (new) and their lines in the `Makefile`'s
`TESTS`.
**Resolves:** #345

## Purpose
After this node a node build under a version 2 policy runs every role on the best-value model of its rung at that
moment, on any pool: each tester, implementer, slice reviewer, whole-node reviewer and resolution review is a role
request (S33) instead of an Agent tool dispatch, with the same prompt. The orchestrator still decides the rung (up only
on an attempt's actual failure or a reviewer's findings) and the market decides the model within it (sideways on a
pool's exhaustion). One `difficult` attempt follows a ladder that is used up, before the slice stops to ask the owner.
Only the dispatch moves out of the session; TDD, the frozen-test lines, the role guard and independent review are kept
as the table in Changes 5 says. Version 1 and no file keep S24's rules exactly.

Under routed dispatch it also makes a node build, a node-PR update and a feedback session run on any pool of the
catalog, Codex included: their roles are role requests (S33), so the session needs no role agent dispatch of its own and
the loop's roles gate does not hold it. A Codex session has no plugin hook, so the scheduler holds the orchestrator's own
rule instead: at a session's end it checks the session's own changes as S36 checks a role session's, and a test or
fixture path the session changed itself fails it and is put back. Without routed dispatch nothing changes: a harness
without role dispatch still runs no node build, update or feedback.

## Tests
- `plugin/skills/node/skill-s34.test.sh` (new): wording checks, each asserting the sentence of one rule of Changes 1–5
  in the node skill, and the routed resolution review's sentence in the triage and adopt skills and in each session
  template that repeats the dispatch (found by grep for `implementer attempts` and `dispatch`): the role request with
  its role, rung, agent and prompt; the wait; the rungs of the implementer, the tester and the reviewers; the budget as
  the ladder's length from `$NOODLEBOT_ROLES ladder`; the `difficult` attempt and then step 7; a waiting request never a
  rung change; S24's rules without `$NOODLEBOT_ROLES`; each row of the table. No mutation sweep (D27).
- The existing `plugin/skills/node/skill.test.sh` and `plugin/skills/node/ladder.test.sh`, unchanged, at the node's
  base and head: every `PASS:` line the same.
- `scheduler/router-s34.test.sh` (new): the routed pick of a role-dispatching kind whose roles are role requests does
  not ask for `roles` and picks the Codex pool; without it the pick asks for `roles` and passes that pool over. Unit
  cases of `router.py`, one per kind and one for the control.
- `scheduler/loop-s34.test.sh` (new): the end-to-end case, with the fake forge, a catalog fixture holding a Codex pool
  and a Claude pool, and the fake `codex` (S28's). Under routed dispatch a node build, a node-PR update and a feedback
  session each start on the Codex pool; without a version 2 policy or without a catalog the S25/S28 rule holds and no
  Codex session starts. Cases split from the check file to keep each under the 30 s file budget.
- `scheduler/loop-s34-check.test.sh` (new): a routed node session scripted to write a test path itself ends with
  `role violation: <reason>`, its change is put back and a FAILED names it; a session whose test changes all came
  through a role request passes; one that changes only spec files and `out/` passes; a merge of `origin/main` is not
  the session's own change.
- The existing `scheduler/loop-s25.test.sh`, `scheduler/loop-s28.test.sh` and `scheduler/router-s32.test.sh`, unchanged,
  at the node's base and head: every `PASS:` line the same (they run without routed dispatch, where S25 D7's and S28's
  rules stand).
- The recorded real run (one node build under a version 2 policy and a catalog, with role runs on more than one pool
  including Codex) is S40's, not this node's: S40-AC-1.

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
6. **The demonstration moved.** The recorded real build, one node under a version 2 policy and a catalog whose role
   runs land on more than one pool with Codex among them, is S40's Change 1, as the owner decided on issue #345 (Q1,
   option (a)). This node changes no text for it. *S34-AC-6 (moved to S40-AC-1).*
7. **The routed kinds on any pool.** Under routed dispatch (the session has the role request command: a version 2
   policy and a catalog) the loop's roles gate does not hold a node build, a follow-up, a node-PR update or a feedback
   start or resume, and the routed pick for such a kind does not ask for `roles`: a pool whose harness has no role agent
   dispatch (the Codex backend) is eligible for it, because its roles are role requests (Change 1). Without routed
   dispatch the gate is S25 D7's and S28's, unchanged: a harness whose `harness.py roles` exits 1 starts no node build,
   update or feedback, and a selection for such a kind passes its pool over. The router keeps its default — a
   role-dispatching kind asks for `roles` — for a caller that does not say the kind's roles are role requests; the loop
   says so for a routed start. *S34-AC-7.*
8. **The orchestrator's own result check.** Under routed dispatch, when a node build, a node-PR update or a feedback
   session ends, the scheduler checks the session's own changes as S36 checks a role session's: a snapshot of the
   worktree is taken at the session's start and refreshed after each role request's check, so a role request's own
   writes are its check's and not this one's. The paths changed by the session's own non-merge commits and its changed
   working files are judged against the orchestrator's rule, which takes the test and fixture globs from the snapshot's
   `.noodlebot/roles.yaml`: no test or fixture path. A path a merge of `origin/main` changed is not the session's own.
   A violation ends the session with `role violation: <reason>`, puts the worktree back to the snapshot and holds the
   unit by a FAILED that names the violation; it is not resumed. A session that changes no test or fixture path itself
   passes, including one that changes only spec files, `out/` or other paths. Without routed dispatch the check does not
   run: the plugin hook and the orchestrator's rules are as they are today. *S34-AC-8.*

## Gate
- **S34-AC-1** — The node skill says that with `$NOODLEBOT_ROLES` every role dispatch is a role request with its role, rung, agent and the prompt the Agent tool would get, waited on until it has a result, and that a waiting or running answer is not a failure. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-2** — The skill gives the implementer's attempt *k* rung *k* with the budget from `$NOODLEBOT_ROLES ladder`, a new tester after `blocked` or an invalid RED the next rung, a reviewer with no verdict the next rung, and says another model of the same rung is not a new attempt. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-3** — The skill says a role's failed last rung is followed by one `difficult` request with the same agent and history, and then step 7. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-4** — Without `$NOODLEBOT_ROLES` the skill's dispatch and budget sentences are S24's: every `PASS:` line of `plugin/skills/node/ladder.test.sh` and `plugin/skills/node/skill.test.sh` at the base is the same at the head. *Verify:* `sh plugin/skills/node/ladder.test.sh`, `sh plugin/skills/node/skill.test.sh` and `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-5** — The node skill states the table of Changes 5, row by row, and the triage and adopt skills' resolution review and each session template that repeats a dispatch carry the routed sentence. *Verify:* `sh plugin/skills/node/skill-s34.test.sh`.
- **S34-AC-6** — Moved: the recorded real build under a version 2 policy and a catalog is not a criterion of this node. It is S40-AC-1, with the owner's added requirements on the build (role runs on more than one pool with Codex among them), as the owner decided on issue #345 (Q1, option (a)); the numbering of this node's other criteria is kept. *Verify:* superseded by S40-AC-1.
- **S34-AC-7** — Under routed dispatch the loop starts and resumes a node build, a node-PR update and a feedback session on a pool whose harness has no role agent dispatch (Codex), its routed pick for such a kind not asking for `roles`; without routed dispatch S25 D7's and S28's rules stand and every `PASS:` line of `scheduler/loop-s25.test.sh`, `scheduler/loop-s28.test.sh` and `scheduler/router-s32.test.sh` at the base is the same at the head. *Verify:* `sh scheduler/router-s34.test.sh` and `sh scheduler/loop-s34.test.sh`, with the unchanged `sh scheduler/loop-s25.test.sh`, `sh scheduler/loop-s28.test.sh` and `sh scheduler/router-s32.test.sh`.
- **S34-AC-8** — At the end of a routed node build, node-PR update or feedback session, the scheduler checks the session's own changes against the orchestrator's rule (no test or fixture path, the paths of its own non-merge commits and its working files, a role request's writes and a merged `origin/main`'s paths excluded): a violation ends the session with `role violation: <reason>`, puts the worktree back and holds the unit by a FAILED that names it; a session whose test changes all came through role requests, and one changing only spec files or `out/`, passes. *Verify:* `sh scheduler/loop-s34-check.test.sh`.

## Risks
- The wording checks prove the skill says the rules, not that the orchestrator follows them; S40's one run is the
  behaviour's evidence.
- A role session starts a new harness process and reloads the worktree's context, which a subagent did not; small
  slices pay that overhead on every run.
- The orchestrator waits through a request with nothing eligible for as long as it lasts; its own session stays open
  meanwhile, and S19's hang check sees its polling as activity.
- The orchestrator's result check runs after the session ends, so a test edit it made is held only then; the session
  acts on a bad edit meanwhile. The snapshot refreshed after each role request's check is what keeps a role's own
  writes out of that rule; a path both the session and a merge of `origin/main` changed is judged as the session's.
- A Codex node session spends the owner's ChatGPT plan. The recorded run of one is S40's, which asks the owner before
  its first Codex node session as it does before its first Codex role run; this node's evidence is the fake harness.
