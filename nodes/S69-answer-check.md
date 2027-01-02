# S69 — answer-check

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S68 | S70 | M |

**Owns:** `scheduler/answerer.py` (new: the rules, the prompt, the decision check and their command line) and `scheduler/answerer.test.sh` (new); `.noodlebot/answer-rules.md` (new); their lines in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
The repository holds written rules for answering a session's question, and a deterministic command builds the answerer's prompt and accepts or refuses a proposed answer. Nothing starts a session or posts anything.

## Tests
- `scheduler/answerer.test.sh` (new): rules files, prompts for two units, and decisions that are good, stale, ungrounded, owner-only and partial, on scratch repositories and state folders.

## Changes
1. `.noodlebot/answer-rules.md` is read from the tip of `origin/main` only. Each rule has a unique ID and permits one class: `retry` (one fresh attempt after a failure), `follows-from-spec`, or `recorded-decision`. No rule can permit an owner-only class of `check-choices.py`: a file that tries, repeats an ID or cannot be read permits nothing. This node writes the first rules, one of each class, and the owner approves them with its PR. *S69-AC-1.*
2. The prompt is a fixed prefix (the instructions, the rules and the recorded owner decisions they name) followed by the unit's evidence: the exact question, the head, prior findings and attempts. *S69-AC-2.*
3. A decision names the question file's hash, the head and, for each numbered question, a class, a rule, the answer and its evidence (path, line and the line's text), and may say the evidence needs a harder pass. The check accepts it only when every question of the file has a permitted class under an existing rule, each evidence line is there at that head, and the question file and head are unchanged with no `ANSWER.md`. Anything else, any owner-only class and any stated doubt leaves the whole file to the owner, with the reason. *S69-AC-3.*

## Gate
- **S69-AC-1** — A valid rules file lists its rules; a file with a duplicate ID, an unknown or owner-only class, or an unreadable body permits nothing and says why; a rules change that is only in a worktree or a PR branch has no effect. *Verify:* `sh scheduler/answerer.test.sh`.
- **S69-AC-2** — The prompts of two units at the same `origin/main` are byte-identical up to the unit's evidence, and each then holds its unit's question, head, prior findings and attempts. *Verify:* `sh scheduler/answerer.test.sh`.
- **S69-AC-3** — The check accepts a grounded decision for every question, and refuses with a reason: a missing rule or wrong class, an evidence line that differs, a changed question or head, an existing `ANSWER.md`, an owner-only class, stated doubt, and a decision that leaves one question out. *Verify:* `sh scheduler/answerer.test.sh`.

## Risks
- The class of a question is the answerer's judgment: the check cannot prove a question is not owner-only. Shadow mode (S70) and the review of the resulting change are the guards.
- Frozen test-line changes are owner-only here, as SPEC §1.1 has them; delegating any of them is not part of this node.
- A unit whose question has no head (a triage) is bound to `origin/main`.
