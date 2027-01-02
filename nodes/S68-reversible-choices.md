# S68 — reversible-choices

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S17 | S69 | M |

**Owns:** `plugin/skills/node/check-choices.py` and `plugin/skills/node/check-choices.test.sh` (new), with the list of owner-only classes; the reversible-choice rule and the "Choices made" section in `plugin/skills/node/SKILL.md`; the matching sentences in `scheduler/unattended.md` and `scheduler/unattended-review.md`; the choices check in the `checks.md` that `scheduler/reviewer.py prepare` writes; `scheduler/reviewer-s68.test.sh` (new); their lines in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
A build no longer stops for a choice that can be undone. The session takes its own recommendation, lists it in the PR under **Choices made**, and goes on; the reviewer judges the list and the owner reverses an entry with a PR comment.

## Tests
- `plugin/skills/node/check-choices.test.sh` (new): well-formed, malformed, owner-only and absent sections.
- `scheduler/reviewer-s68.test.sh` (new): the `checks.md` of a node PR with a good and with a bad section, and the sentences of the skill, the session template and the review prompt.

## Changes
1. The node skill defines a reversible choice: the session has a recommendation, every option keeps every criterion, test line and spec file as written, and the owner can have the other option later by an ordinary change. It is taken without a question and recorded in the PR. *S68-AC-1.*
2. These are owner-only and never a reversible choice: changing, removing or weakening a frozen test line, an assertion, a check or a guard; spending or budget; model, routing, throttle, policy or scope; permissions or the sandbox; deleting anything or rewriting history; a real trade-off; anything the session is not sure of. The stops of step 7 for a false claim, a contradiction, a `test_spec_conflict`, a spent retry budget and a spec change stay. *S68-AC-1.*
3. Each entry of **Choices made** states the point, the choice taken, the other options, how to reverse it and its class. `check-choices.py` reads a PR body and fails on a missing part or an owner-only class. *S68-AC-2.*
4. The reviewer gets the check's result in `checks.md` and judges every entry: one that is owner-only or cannot be undone is a blocker and goes in `owner_decision`. *S68-AC-3.*
5. A PR comment that picks another option is a point of the node's feedback session: that option is applied test-first and the entry is updated. *S68-AC-4.*

## Gate
- **S68-AC-1** — The node skill and `unattended.md` state that a reversible choice is taken, recorded under **Choices made** and no reason to stop, name every owner-only class, and keep the step 7 stops of Change 2. *Verify:* `sh scheduler/reviewer-s68.test.sh`.
- **S68-AC-2** — `check-choices.py` passes a body with complete entries and a body without the section, and fails, naming the entry, on a missing part, an unknown class or an owner-only class. *Verify:* `sh plugin/skills/node/check-choices.test.sh`.
- **S68-AC-3** — `checks.md` of a node PR carries the check's result, and the review prompt requires a judgment of each entry, with an owner-only or irreversible one a blocker listed in `owner_decision`. *Verify:* `sh scheduler/reviewer-s68.test.sh`.
- **S68-AC-4** — The node skill's feedback step applies another option the owner picks in a PR comment, test-first, and updates the entry. *Verify:* `sh scheduler/reviewer-s68.test.sh`.

## Risks
- The class is the session's own statement. The independent review and the owner's merge are the check on it.
- Existing prompt tests assert sentences of `unattended.md`: sentences are added, none changed.
- A PR with choices is reviewed and merged like any other; the auto-gate (G15) does not hold it longer.
