# S39 — codex-reviewer-qualify

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S36 | S40, S42 | S |

**Owns:** `scheduler/harnesses/codex-roles` (it names `reviewer`); in `scheduler/harnesses/README.md`, the "Codex role
sessions" sentence that says `codex-roles` is empty, the `role_sessions` section's Codex sentence, the reviewer's line,
the resolution-review line and "The capabilities" paragraph of "Roles and session kinds under Codex", the paragraph on
why the tester and the implementer stay out, and the `op:capabilities` row; in the root `README.md`, the `SCHED_HARNESS`
row's role-session sentence and the `scheduler/harness.py`, `harnesses/` row's role-session sentence; and the lines of
`scheduler/harness-s29.test.sh`, `scheduler/harness-s36.test.sh` and `scheduler/harness-s25.test.sh` that pin those
(frozen test lines: the owner's approval is asked before the change and recorded in the answer, and the lines are then
changed on the node branch, test-first).
**Resolves:** #345

## Purpose
After this node Codex offers a role session for the reviewer: `scheduler/harnesses/codex-roles` names `reviewer`, the one
guard role whose every row of S36's sandbox-and-result-check table is `enforced`, so under a version 2 policy the router
may pick a GPT model for a reviewer role request; `scheduler/harnesses/README.md` states the change in its Codex role
sentences and in S29's section, and the S29 and S36 tests pin the new statement. The qualification rests on S36's table,
which holds the reviewer's rules by Codex's read-only sandbox and the result check; the recorded build that shows the
qualified role in use is S40's, because the live router reads the deployed `codex-roles` in the checkout the loop runs,
not a node branch's: during this node's own build the live checkout still names no role, so a build inside this node
could route no reviewer run to Codex. Naming the role here lets the first build after this node is merged and deployed
show it (S40), whose recorded run is the evidence the held request on issue #345 asked for and whose stop takes the role
back out if that run records a violation.

## Tests
- `scheduler/harness-s29.test.sh` and `scheduler/harness-s36.test.sh`, changed only in the lines that pin
  `codex-roles`'s emptiness and the reviewer's line of the README section (Change 1): every other `PASS:` line is the
  same, and the changed lines check the new statement.
- `scheduler/harness-s25.test.sh`, changed only in the line that pins the shipped `codex-roles`'s capabilities: every
  other `PASS:` line is the same (the owner's answer on #345, Q3).

## Changes
1. **The reviewer role named.** `scheduler/harnesses/codex-roles` names `reviewer`, the guard role whose every row of
   S36's sandbox-and-result-check table is `enforced`; `scheduler/harnesses/README.md` states what the qualification
   changes, in the "Codex role sessions" sentence about an empty file and in the reviewer's line of "Roles and session
   kinds under Codex"; the S29 and S36 case lines that pin the old statement are changed to the new one, and no other
   case besides `scheduler/harness-s25.test.sh`'s capability line (the owner's answer on #345, Q3). *S39-AC-1.*
2. **The stop.** Before making the change the node writes `QUESTION.md` asking the owner's go and, together, approval of
   each frozen test line Change 1 changes, and ends; the session resumed after the answer makes the change. *S39-AC-1.*

## Gate
- **S39-AC-1** — `scheduler/harnesses/codex-roles` names `reviewer` and no other role; `scheduler/harnesses/README.md` states the new statement in the "Codex role sessions" sentence and in the reviewer's line of "Roles and session kinds under Codex"; and `scheduler/harness-s29.test.sh` and `scheduler/harness-s36.test.sh` pin it, every other `PASS:` line the same as at the base. *Verify:* `sh scheduler/harness-s29.test.sh`, `sh scheduler/harness-s36.test.sh` and `sh scheduler/harness-s25.test.sh`.

## Risks
- Naming the role changes only the file the live router reads, and only once this node is merged and deployed; until then
  no build routes a reviewer run to Codex.
- Once deployed, a build under a version 2 policy may route a reviewer run to Codex and spend the owner's ChatGPT plan;
  S40's recorded run is the evidence, and its stop takes `reviewer` back out of `codex-roles` if that run's result check
  records a violation.
- S36's table marks only the reviewer's rules `enforced`; the tester and the implementer stay off Codex until the
  follow-up those rows name.
- The qualification changes frozen lines of S29's and S36's tests; until the owner approves them in the answer, the node
  changes none.
- S29's section records a real run whose reviewer was dispatched as a subagent thread and so was not independent; the
  changed line states the role session S36 gives it, which is a different mechanism, and must not claim that run showed
  one.
