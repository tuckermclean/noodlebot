# S24 — escalation-ladder

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | R01, S23 | none | M |

**Owns:** in `plugin/skills/node/SKILL.md`, the implementer retry rule of the slice procedure (the budget, the rung each attempt uses, what each attempt is given), the sentence that names the strongest-model attempt, and the attempt rule of the role section where it repeats the budget; in `scheduler/unattended*.md`, the same sentence wherever a session template repeats the budget; `plugin/skills/node/ladder.test.sh` (new) and its line in the `Makefile`'s `TESTS`.
**Resolves:** #323

## Purpose
After this node a node's implementer escalates along the ordered ladder in the owner's model policy (S23's `implementer.ladder`): attempt *k* runs with rung *k*'s model and effort, each attempt is a fresh agent that receives every earlier finding and every failed diff SHA, and the retry budget is the ladder's length instead of the literal 4. Without a ladder, the budget is 4 and attempts 1–3 use the agent definition's model, attempt 4 the strongest model, as today. A Haiku-led node is built under the regime with the policy, with an escalation if one is needed.

## Tests
- `plugin/skills/node/ladder.test.sh` (new): wording checks of the node skill and the session templates, each one a line of the rule it checks (the budget is the ladder's length, rung *k* as the Agent tool's model and effort, the earlier findings and failed SHAs to every attempt, a new agent per attempt, the stop after the last rung, no other model for a refused rung). Each check is prototyped against a mutant that drops its clause before RED, so that a removed clause fails it (text-check mutation sweep).
- The existing `plugin/skills/node/skill.test.sh`, unchanged, at the node's base and head: every `PASS:` line the same.
- A recorded real run (AC-6): one node built by the orchestrator under the policy on the Haiku tier, with its PR's evidence table giving each implementer attempt's model and effort.

## Changes
1. **The budget (`plugin/skills/node/SKILL.md`).** The slice procedure's retry rule says the budget is the number of rungs of `implementer.ladder` in the file at `$NOODLEBOT_MODELS` (S23's validated copy), and 4 when the session has no such file or the file has no ladder. The literal 4 no longer stands as the budget anywhere in the skill or a session template. *S24-AC-1, S24-AC-2.*
2. **The rung of each attempt.** Attempt *k* is dispatched with rung *k*'s `model` and `effort` as the Agent tool's model and effort parameters, overriding the agent definition's frontmatter. Without a ladder, attempts 1–3 keep the definition's model and attempt 4 is the strongest model the harness offers, as an override. The record line of the attempt (C03's, when it merges) gives the model and effort asked. *S24-AC-3.*
3. **Each attempt is fresh and gets the history.** Every attempt is a new agent, never a resumed transcript, and receives every earlier finding and the SHA of every failed diff for the slice, not only the last attempt's. *S24-AC-4.*
4. **After the last rung.** When the last rung's attempt fails, the slice goes to step 7 of the procedure as it does today. A rung is never retried on another model, and a rung the harness refuses (S23-AC-8) ends the slice's attempt and goes to step 7 as a stop, not to the next rung. *S24-AC-5.*
5. **The session templates.** Each session template that states the budget or the strongest-model attempt (`scheduler/unattended*.md`, found by grep for `implementer attempts` and `strongest`) says the same as the skill, with the ladder's length. *S24-AC-2.*
6. **The demonstration.** One real node, on this repository, is built with a policy whose orchestrator and implementer's first rung are `haiku`, and whose later rungs are `sonnet` and `opus`. The PR records the model and effort of every attempt. If no attempt above the first is needed, the PR says so and AC-6 passes on the recorded first attempt; the escalation itself is then checked by the wording cases of AC-3 and AC-5 only, and the PR says that too. *S24-AC-6.*

## Gate
- **S24-AC-1** — With no policy file, or a file with no `implementer.ladder`, the skill's budget is 4, attempts 1–3 use the agent definition's model and attempt 4 the strongest model, as at the node's base. *Verify:* `plugin/skills/node/ladder.test.sh`, and every `PASS:` line of `plugin/skills/node/skill.test.sh` at the base is the same at the head.
- **S24-AC-2** — With a ladder of N rungs the skill and every session template name N as the budget and the literal 4 no longer appears as a budget. *Verify:* `plugin/skills/node/ladder.test.sh`, the budget checks and the grep of `scheduler/unattended*.md` it runs, recorded in the PR.
- **S24-AC-3** — Attempt *k* is dispatched with rung *k*'s model and effort as the Agent tool's parameters, and the skill says the frontmatter is overridden for that dispatch. *Verify:* `plugin/skills/node/ladder.test.sh`, the rung check, and the dispatches of the S24-AC-6 run in its record.
- **S24-AC-4** — Every attempt is a new agent and gets all earlier findings and every failed diff SHA of the slice. *Verify:* `plugin/skills/node/ladder.test.sh`, the history checks.
- **S24-AC-5** — After the last rung fails, the slice goes to step 7, and no rung is retried on a different model, with a refused rung going to step 7 as a stop. *Verify:* `plugin/skills/node/ladder.test.sh`, the stop checks.
- **S24-AC-6** — A recorded real node build run with the orchestrator and the implementer's first rung on `haiku` completes the regime (RED, GREEN, review, the PR with its criterion-to-evidence table) and its record gives each implementer attempt's model and effort asked, with the escalation the run needed or, if none was needed, the PR's statement that none was. *Verify:* a recorded run: the node's PR and its run's record, linked in the PR and in issue #323.

## Risks
- The wording checks prove the skill says the rule, not that the orchestrator follows it; AC-6's run is the only evidence of behaviour, and it is one run.
- The Agent tool's `effort` parameter is used where the CLI supports it; a CLI that does not reject the dispatch with an error, so a missing effort shows only in the record.
- Attempt 4's strongest model is a judgment of the harness's offer; a ladder that names it explicitly is preferable and the owner's policy decides it.
- The record of each attempt is C03's (PR #307, not merged); until it merges, AC-6's attempt lines are the PR's own evidence table, and the C03 wording (attempt 4 as the strongest-model attempt) needs the same change as the skill when this node merges.
