# S74 — review-repair

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S34 | none | M |

**Owns:** `plugin/skills/node/repairs.py` and `plugin/skills/node/repairs.test.sh` (new); the repair cycle in `plugin/skills/node/SKILL.md` and the repeat marking in the reviewer role's instructions (`plugin/agents/reviewer.md`, `.claude/agents/noodlebot-reviewer.md`); its line in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
A new finding from an independent review gets one test-first repair instead of a question, also when the retry budget is spent. A finding that comes back goes to the owner.

## Tests
- `plugin/skills/node/repairs.test.sh` (new): histories with new, repeated and mixed findings, and the sentences of the skill and the reviewer instructions.

## Changes
1. `repairs.py` keeps a unit's finding history (ID, review, head, what it repeats) and answers `repair` for a review whose findings are all new, grouping them into one cycle, and `ask` when any repeats a finding that had its cycle. *S74-AC-1.*
2. One cycle is one guarded tester's RED where behaviour changes, one guarded implementer and a fresh independent reviewer, within the existing spending limits. It applies to the slice, whole-node, re-review and resolution reviews of a node, also past the retry budget. A failed cycle, a repeat, or a repair that needs a weaker test or guard, a CI rerun or a spending change goes to the owner. *S74-AC-2.*
3. The fresh reviewer gets the history and marks each finding as new or as a repeat of an earlier ID. *S74-AC-3.*

## Gate
- **S74-AC-1** — New findings of one review get one `repair` together; a repeat of a repaired finding, alone or among new ones, gets `ask`; the history keeps every finding across sessions. *Verify:* `sh plugin/skills/node/repairs.test.sh`.
- **S74-AC-2** — The node skill states the cycle of Change 2, for those reviews and past the retry budget, and every case that goes to the owner. *Verify:* `sh plugin/skills/node/repairs.test.sh`.
- **S74-AC-3** — The reviewer instructions require each finding to be marked new or a repeat against the given history. *Verify:* `sh plugin/skills/node/repairs.test.sh`.

## Risks
- Whether two findings are the same is the reviewer's judgment. A reworded repeat marked as new gets a second cycle.
- A run of new findings has no fixed end short of the spending limits.
- This cycle is a standing rule, not an answerer's approval, and does not count as S71's one automatic retry.
