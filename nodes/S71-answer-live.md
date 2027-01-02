# S71 — answer-live

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S70, U01 | none | M |

**Owns:** in `scheduler/loop.sh`, the posting of a checked answer, its release, its bound and the owner's override; the automatic-answer sentences in the session templates (`scheduler/unattended*.md`); the `~/.config/noodlebot/answerer-live` setting and its `README.md` text; the list of automatic answers in `scheduler/status.sh` and `scheduler/loops.sh status`; `scheduler/answerer-s71.test.sh` and `scheduler/loop-s71.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
Once the owner turns it on, a checked answer is posted where the question was, names its rule and restarts the unit. It is bounded, visible and reversible, and never stands for the owner's approval.

## Tests
- `scheduler/answerer-s71.test.sh` (new): the bound, the override, the template sentences and the listing on scratch state.
- `scheduler/loop-s71.test.sh` (new), the node's one end-to-end case: a question, a posted automatic answer, the unit's restart with it, and an owner comment that stops that session and restarts the unit with the comment. Posting, stopping and restarting are the loop's, so it needs a running loop.

## Changes
1. Without `answerer-live` the loop stays in S70's shadow mode. With it, an accepted decision is checked again just before posting, posted on the unit's home issue as an automatic answer naming each rule, and releases the unit. An escalated question posts nothing more. *S71-AC-1.*
2. A unit gets at most one automatic `retry` until the owner next answers it, and no question is answered automatically twice. The next failure goes to the owner. The counts survive a restart. *S71-AC-2.*
3. An owner comment on the home issue after an automatic answer, and before the unit's PR is open, replaces it: a running session is stopped, and the next start is handed the comment as the owner's answer and uses no start. A unit whose PR is open lists the automatic answer under **Choices made**, and the owner reverses it there. *S71-AC-3.*
4. Every session template tells an automatic answer from the owner's: it permits only what its rule permits and is no owner approval of a frozen test line or of anything owner-only. *S71-AC-4.*
5. Both status commands list each automatic answer still in force with its unit, rule and time. *S71-AC-5.*

## Gate
- **S71-AC-1** — With the setting, an accepted decision is posted as an automatic answer naming its rule and the unit restarts with it; without the setting, or when the question, head or owner answer changed before posting, nothing is posted. *Verify:* `bash scheduler/loop-s71.test.sh` and `sh scheduler/answerer-s71.test.sh`.
- **S71-AC-2** — After one automatic retry the unit's next question is left to the owner, as is a repeated question, also after a restart; an owner answer resets the count. *Verify:* `sh scheduler/answerer-s71.test.sh`.
- **S71-AC-3** — An owner comment before the PR replaces the automatic answer, stops its session and reaches the next start, using no start; after the PR is open, the PR lists the answer as a choice to reverse. *Verify:* `bash scheduler/loop-s71.test.sh` and `sh scheduler/answerer-s71.test.sh`.
- **S71-AC-4** — Each template that reads `ANSWER.md` states that an automatic answer is not the owner's approval and permits only what its rule does. *Verify:* `sh scheduler/answerer-s71.test.sh`.
- **S71-AC-5** — Both status commands list the automatic answers in force, and an overridden one is gone from the list. *Verify:* `sh scheduler/answerer-s71.test.sh`.

## Risks
- A wrong answer can cost a session before the owner sees it. Shadow records show the error rate before the setting is turned on.
- Text posted by the bot goes through the same redaction as its other comments.
- An owner comment made while the answer is being posted must win: the check before posting reads the comments again.
