# S61 — role-rung-bounds

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S34 | S52 | M |

**Owns:** in `scheduler/roles.py`, the check of a request's rung against the role's ladder, at `start` and as a command
the loop uses; in `scheduler/loop.sh`, the reason a role request waits with when its rung does not exist or its policy
is unavailable; in `plugin/skills/{node,triage,adopt}/SKILL.md` and `scheduler/unattended*.md`, the sentences on each
role's own ladder, on a refused or unlaunched request and on a startup failure; in `README.md`, how to tell a role
request's states apart; `scheduler/roles-s61.test.sh`, `scheduler/loop-s61.test.sh`, `scheduler/readme-s61.test.sh` and
`plugin/skills/node/skill-s61.test.sh` (new) with their lines in the `Makefile`'s `TESTS`; the lines of
`scheduler/loop-s33-end.test.sh` named under Tests.
**Resolves:** #345

## Purpose
After this node a role request for a rung the role's ladder does not have is refused when it is made, with a message
that says what to do, and leaves nothing behind. Orchestrators check each role's own ladder, testers and reviewers
included, never repeat a rejected step, and count no attempt for a request that never launched. A request that waits
says whether its rung does not exist, its policy is unavailable, the router failed or no model can take it now.

## Tests
- `scheduler/roles-s61.test.sh` (new), on fixture policy copies in a scratch state folder: a three-rung implementer
  (rung 3 accepted, rung 4 refused), a one-rung tester, slice reviewer and final reviewer (rung 1 accepted, rung 2
  refused) and `difficult` (rung 2 refused); after each refusal the state folder holds what it held before. A copy that
  is unreadable, not JSON, not version 2 or without a ladder for the role is refused with the unavailable-policy
  message. Each refusal's message says not to repeat the request. With no copy the request is published. The same cases
  run through the command the loop uses.
- `scheduler/loop-s61.test.sh` (new): the one end-to-end case. A node session's `start` past the ladder is refused and
  no role session, status line or claim follows; an eligible request whose pool is held waits with the router's reason;
  a request planted past the ladder waits with the missing-rung reason and no route. It is end to end because the reason
  is written by the loop's serving of requests. The same case covers the two ways a published review ends without a
  verdict: the eligible waiting review ends `stopped` with no route when its unit's session ends, and a reviewer the
  fake harness launches, which prints output and gives no report, ends with its route, an empty report and that output
  in its `session.jsonl`.
- `plugin/skills/node/skill-s61.test.sh` and `scheduler/readme-s61.test.sh` (new): each asserts the sentences of Changes
  3 and 4, among them one assertion each for not repeating a rejected step, an eligible review stopped before launch,
  a launched review without a verdict, a startup failure and a run that shows neither. No mutation sweep.
- Existing tests keep their `PASS:` lines, with one exception that needs the owner's approval:
  `scheduler/loop-s33-end.test.sh` makes its waiting request with a `tester` rung 2 on a one-rung ladder, which `start`
  refuses. The third request becomes one for a step its ladder has and no pool can take, set up by lines added to that
  file. The changed lines are its header comment on that request, the line that lists the two requests and the name of
  the check that the third one waits. Every assertion that a waiting request holds no route and ends `stopped` with no
  route stays.
- Same-rung refusal and restart stay covered by `scheduler/loop-s33-end.test.sh` and
  `scheduler/loop-s33-limits.test.sh`.

## Changes
1. **The check at `start` (`scheduler/roles.py`).** `start` reads the session's policy copy,
   `$NOODLEBOT_STATE/models.json`, the file the loop serves the request from, before it claims a request folder. A rung
   above the length of the role's ladder exits 2, naming the role, the rung asked and the number of rungs, and saying
   that no higher rung exists, that this request is not to be made again and that `ladder --role` gives the rungs. A
   copy that is there but cannot be read, is no version 2 policy or has no ladder for the role exits 2 saying the policy
   is unavailable, which is not a fault of the rung, and that the request is not to be repeated until `ladder --role`
   reads the role's ladder. Either way nothing is written, so no request, launch, attempt, reservation or spend follows.
   With no copy `start` publishes the request, and Change 2 applies when the loop serves it. A request that is valid and
   held by capacity or quota is published and waits as before. *S61-AC-1, S61-AC-2.*
2. **A published request that cannot be served (`scheduler/loop.sh`, `scheduler/roles.py`).** Before it asks the router,
   the loop checks the request's rung against the ladder of the policy it serves the request from, with the same check.
   A rung that does not exist waits with `waiting: ` and a reason naming the role, the rung, the number of rungs and
   that the request can never start. An unavailable policy waits with a reason that says so. Another router failure
   keeps `the router could not pick (exit <n>)`, and a request no model can take keeps its `no model can take it`
   reason. The loop does not end, edit, move or reassign any of these requests. *S61-AC-3.*
3. **The orchestrator's rules.** The node skill says, keeping its existing sentences:
   - each role has its own ladder; before a request above rung 1 the orchestrator runs `ladder --role <that role>`, and
     the implementer's number is the implementer's budget only;
   - no rung past a ladder's last is asked; what follows the last rung is the one `difficult` request at rung 1, with
     the same agent and guard role, where the skill calls for it, and otherwise step 7;
   - a `difficult` request made for a tester or a reviewer is no implementer attempt;
   - a refused `start` used no rung and no attempt, and the same call is never made again at once. A bad argument or an
     unreadable prompt file is corrected first. After a refused rung or an unavailable policy the orchestrator first
     runs `ladder --role <that role>`: a rung the ladder does not have is never asked again, and the next request is the
     step these rules allow on that ladder. When the policy or the next allowed step cannot be established, the run
     goes to step 7;
   - a published request whose rung the ladder has, and whose result lists no route (stopped before launch) or only
     `refused`, `limit` or `error` routes, used no rung and no attempt and is asked again at the same rung, a review by
     a new session, after the same `ladder` check. A published request whose rung the ladder does not have used none
     either and is never asked again;
   - a startup failure is a run whose `roles/<n>/session.stderr` holds the shell's error that it could not execute the
     runner or the harness (`Argument list too long`, issue #506) and whose `session.jsonl` holds no harness output. It
     used no rung and no attempt. The same request would fail the same way, so it is not made again and the run goes
     to step 7, naming the error;
   - a launched run is one whose `session.jsonl` holds the harness's output. A launched review that ends with no verdict
     keeps the rule of one rung up, or `difficult` from the last rung;
   - a route alone does not show a launch, and an empty log alone does not show that none happened. A run with a route,
     no report and neither evidence above goes to step 7.

   Ordinary waiting and the scheduler's sideways moves stay as they are, and no rule here adds a retry. The triage and
   adopt skills' resolution review and each `scheduler/unattended*.md` template that states the role request rule say
   that each role's rungs are counted by its own ladder, that a rejected step is not repeated, and that the node skill's
   rules for refused, unlaunched and startup-failed requests apply. *S61-AC-4.*
4. **Telling the states apart (`README.md`).** A short table gives, for each state, what `wait` prints and which files
   of `roles/<n>/` show it: refused at `start`; not served yet; a rung that does not exist; an unavailable policy; a
   router failure; no model can take it (a quota or capacity hold); running; ended with no route (never launched); a
   startup failure (the shell's error in `session.stderr` and no harness output, issue #506); launched with no verdict
   (harness output in `session.jsonl`, no report); not established (a route, no report and neither of those). It says
   how to find requests already stranded: no `result.json`, no `route.json`, and a `rung` in `request.json` above the
   role's ladder in the unit's `models.json`, and that noodlebot does not edit or reassign them. Ending the unit's
   session stops such a request with no route. *S61-AC-5.*

## Gate
- **S61-AC-1** — With a version 2 policy copy, `start` at a rung past the role's ladder exits 2 with the role, the rung asked and the number of rungs, and says not to make the request again, and leaves the state folder unchanged, for a multi-rung implementer, a one-rung tester, slice reviewer and final reviewer and for `difficult`; every rung the ladder has is published. *Verify:* `sh scheduler/roles-s61.test.sh`.
- **S61-AC-2** — A policy copy that is present and unusable makes `start` exit 2 with a message that says the policy is unavailable and not to repeat the request until the ladder can be read, and leaves the state folder unchanged; with no copy the request is published. *Verify:* `sh scheduler/roles-s61.test.sh`.
- **S61-AC-3** — A published request waits with a different reason for a rung that does not exist, an unavailable policy and a step no model can take now, the first naming the rung and the number of rungs, and none of the first two gets a route, a role session or a claim; `request.json` stays as written and the loop writes no result for it while its unit's session runs. *Verify:* `sh scheduler/roles-s61.test.sh` and `sh scheduler/loop-s61.test.sh`.
- **S61-AC-4** — The skills and session templates state the rules of Change 3, among them that a rejected step is not repeated, that an eligible review stopped before launch uses no attempt, that a launched review without a verdict keeps the bounded rule and that a startup failure is told by the shell's error and uses no attempt, and the sentences the existing skill tests assert are unchanged. *Verify:* `sh plugin/skills/node/skill-s61.test.sh`, `sh plugin/skills/node/skill-s34.test.sh` and `sh plugin/skills/node/ladder.test.sh`.
- **S61-AC-5** — The README gives the states of Change 4 and how to identify a stranded request. *Verify:* `sh scheduler/readme-s61.test.sh`.
- **S61-AC-6** — The third request of `scheduler/loop-s33-end.test.sh` waits for a step its ladder has and ends `stopped` with no route, and no other existing test line changes; the PR lists the lines before and after with the owner's approval. *Verify:* `sh scheduler/loop-s33-end.test.sh` and the PR's recorded approval.
- **S61-AC-7** — In the loop, an eligible review request stopped before launch ends with an empty route list, and a launched review that gives no report ends with its route, an empty report and the harness's output in its `session.jsonl`. *Verify:* `sh scheduler/loop-s61.test.sh`.

## Risks
- The frozen lines of `scheduler/loop-s33-end.test.sh` change only with the owner's approval: without it recorded on
  issue #345, the node writes `QUESTION.md` with the lines before and after and ends before changing them.
- With no policy copy `start` cannot check the rung; the loop's reason is then the only sign.
- A resume copies the policy again, so a ladder the owner shortens can strand a request published before; it waits with
  the missing-rung reason.
- An orchestrator follows the rules of Change 3 by instruction; the refusal at `start` is the enforcement.
- The startup-failure evidence is the shell's error text in `session.stderr`; a start that fails without one is not
  established and goes to step 7.
- S51 changes `scheduler/roles.py` and S60 changes role admission and the skills' dispatch sentences; whichever merges
  second merges `main`. A refused `start` publishes nothing, so it takes no worktree admission and C07 has nothing to
  record.
- An extra attempt on a ladder's last rung uses a rung the ladder has, so the check admits it.
- The delivery of an oversized prompt (issue #506) is not corrected here.
