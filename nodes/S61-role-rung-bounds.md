# S61 — role-rung-bounds

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S34 | S52 | M |

**Owns:** in `scheduler/roles.py`, the check of a request's rung against the role's ladder, at `start` and as a command
the loop uses; in `scheduler/loop.sh`, the reason a role request waits with when its rung does not exist or its policy is
unavailable; in `plugin/skills/{node,triage,adopt}/SKILL.md` and `scheduler/unattended*.md`, the sentences on each role's
own ladder and on a request that never launched; in `README.md`, how to tell a role request's states apart;
`scheduler/roles-s61.test.sh`, `scheduler/loop-s61.test.sh`, `scheduler/readme-s61.test.sh` and
`plugin/skills/node/skill-s61.test.sh` (new) with their lines in the `Makefile`'s `TESTS`; the lines of
`scheduler/loop-s33-end.test.sh` named under Tests.
**Resolves:** #345

## Purpose
After this node a role request for a rung the role's ladder does not have is refused when it is made, with a message
that says what to do, and leaves nothing behind. Orchestrators check each role's own ladder, testers and reviewers
included, and count no attempt for a request that never launched. A request that waits says whether its rung does not
exist, its policy is unavailable, the router failed or no model can take it now.

## Tests
- `scheduler/roles-s61.test.sh` (new), on fixture policy copies in a scratch state folder: a three-rung implementer
  (rung 3 accepted, rung 4 refused), a one-rung tester, slice reviewer and final reviewer (rung 1 accepted, rung 2
  refused) and `difficult` (rung 2 refused); after each refusal the state folder holds what it held before. A copy that
  is unreadable, not JSON, not version 2 or without a ladder for the role is refused with the unavailable-policy message.
  With no copy the request is published. The same cases run through the command the loop uses.
- `scheduler/loop-s61.test.sh` (new): the one end-to-end case. A node session's `start` past the ladder is refused and no
  role session, status line or claim follows; an eligible request whose pool is held waits with the router's reason; a
  request planted past the ladder waits with the missing-rung reason and no route. It is end to end because the reason
  is written by the loop's serving of requests.
- `plugin/skills/node/skill-s61.test.sh` and `scheduler/readme-s61.test.sh` (new): each asserts the sentences of Changes
  3 and 4. No mutation sweep.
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
   that no higher rung exists. A copy that is there but cannot be read, is no version 2 policy or has no ladder for the
   role exits 2 saying the policy is unavailable, which is not a fault of the rung. Either way nothing is written, so no
   request, launch, attempt, reservation or spend follows. With no copy `start` publishes the request, and Change 2
   applies when the loop serves it. A request that is valid and held by capacity or quota is published and waits as
   before. *S61-AC-1, S61-AC-2.*
2. **A published request that cannot be served (`scheduler/loop.sh`, `scheduler/roles.py`).** Before it asks the router,
   the loop checks the request's rung against the ladder of the policy it serves the request from, with the same check.
   A rung that does not exist waits with `waiting: ` and a reason naming the role, the rung, the number of rungs and that
   the request can never start. An unavailable policy waits with a reason that says so. Another router failure keeps
   `the router could not pick (exit <n>)`, and a request no model can take keeps its `no model can take it` reason. The
   loop does not end, edit, move or reassign any of these requests. *S61-AC-3.*
3. **The orchestrator's rules.** The node skill says, keeping its existing sentences:
   - each role has its own ladder; before a request above rung 1 the orchestrator runs `ladder --role <that role>`, and
     the implementer's number is the implementer's budget only;
   - no rung past a ladder's last is asked; what follows the last rung is the one `difficult` request at rung 1, with the
     same agent and guard role, where the skill calls for it, and otherwise step 7;
   - a `difficult` request made for a tester or a reviewer is no implementer attempt;
   - a request `start` refuses, and a request whose result lists no route or only `refused`, `limit` or `error` routes,
     used no rung and no attempt and is asked again at the same rung, a review by a new session.

   A launched review that ends with no verdict keeps the rule of one rung up, or `difficult` from the last rung. The
   triage and adopt skills' resolution review and each `scheduler/unattended*.md` template that states the role request
   rule say that each role's rungs are counted by its own ladder. *S61-AC-4.*
4. **Telling the states apart (`README.md`).** A short table gives, for each state, what `wait` prints and which files of
   `roles/<n>/` show it: refused at `start`; not served yet; a rung that does not exist; an unavailable policy; a router
   failure; no model can take it (a quota or capacity hold); running; ended with no route (never launched); ended with a
   route and no report (launched, no verdict); ended `failed` with no session log (the harness did not start, issue
   #506). It says how to find requests already stranded: no `result.json`, no `route.json`, and a `rung` in
   `request.json` above the role's ladder in the unit's `models.json`, and that noodlebot does not edit or reassign them.
   Ending the unit's session stops such a request with no route. *S61-AC-5.*

## Gate
- **S61-AC-1** — With a version 2 policy copy, `start` at a rung past the role's ladder exits 2 with the role, the rung asked and the number of rungs, and leaves the state folder unchanged, for a multi-rung implementer, a one-rung tester, slice reviewer and final reviewer and for `difficult`; every rung the ladder has is published. *Verify:* `sh scheduler/roles-s61.test.sh`.
- **S61-AC-2** — A policy copy that is present and unusable makes `start` exit 2 with a message that says the policy is unavailable and leaves the state folder unchanged; with no copy the request is published. *Verify:* `sh scheduler/roles-s61.test.sh`.
- **S61-AC-3** — A published request waits with a different reason for a rung that does not exist, an unavailable policy and a step no model can take now, the first naming the rung and the number of rungs, and none of the first two gets a route, a role session or a claim; `request.json` stays as written and the loop writes no result for it while its unit's session runs. *Verify:* `sh scheduler/roles-s61.test.sh` and `sh scheduler/loop-s61.test.sh`.
- **S61-AC-4** — The skills and session templates state the rules of Change 3, and the sentences the existing skill tests assert are unchanged. *Verify:* `sh plugin/skills/node/skill-s61.test.sh`, `sh plugin/skills/node/skill-s34.test.sh` and `sh plugin/skills/node/ladder.test.sh`.
- **S61-AC-5** — The README gives the states of Change 4 and how to identify a stranded request. *Verify:* `sh scheduler/readme-s61.test.sh`.
- **S61-AC-6** — The third request of `scheduler/loop-s33-end.test.sh` waits for a step its ladder has and ends `stopped` with no route, and no other existing test line changes; the PR lists the lines before and after with the owner's approval. *Verify:* `sh scheduler/loop-s33-end.test.sh` and the PR's recorded approval.

## Risks
- The frozen lines of `scheduler/loop-s33-end.test.sh` change only with the owner's approval: without it recorded on
  issue #345, the node writes `QUESTION.md` with the lines before and after and ends before changing them.
- With no policy copy `start` cannot check the rung; the loop's reason is then the only sign.
- A resume copies the policy again, so a ladder the owner shortens can strand a request published before; it waits with
  the missing-rung reason.
- An orchestrator follows the rules of Change 3 by instruction; the refusal at `start` is the enforcement.
- S51 changes `scheduler/roles.py` and S60 changes role admission and the skills' dispatch sentences; whichever merges
  second merges `main`. A refused `start` publishes nothing, so it takes no worktree admission and C07 has nothing to
  record.
- An extra attempt on a ladder's last rung uses a rung the ladder has, so the check admits it.
- A harness that fails to start (issue #506) is not corrected here.
