# S70 — answer-shadow

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S52, C07, S69 | S71, W18 | M |

**Owns:** the optional `answerer` role binding in `scheduler/targets.py` and its `README.md` text; in `scheduler/loop.sh`, the step that starts an answerer for a new question and handles its end, and the unit folder `answer/`; `answer` among the unit kinds of `scheduler/turn.py` and the machine budget; the would-be answer in `scheduler/status.sh`; the `answerer` record in `scheduler/role_runs.py`; `scheduler/answerer-s70.test.sh` and `scheduler/loop-s70.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
As soon as a unit writes a question, a separate read-only session proposes an answer under the repository's rules. The proposal is checked and recorded, not posted: the unit waits for the owner as before, and the owner can compare the two.

## Tests
- `scheduler/answerer-s70.test.sh` (new): the binding, the model check, the harder pass and the record.
- `scheduler/loop-s70.test.sh` (new), the node's one end-to-end case: a fake node session writes a question, one read-only answerer runs, its decision is recorded and nothing is posted or released. The wiring is the loop's, so it needs a running loop.

## Changes
1. `inference.json` may bind the role `answerer`; without it, or without usable rules, no answerer starts and the loop is as today. Selection is the ordinary ladder selection: the least used eligible subscription of the rung. The README's example puts the owner's preferred High-effort targets (Claude Opus 5.6, Astra 8.3) in the first rung and a Max or xHigh target in the second. *S70-AC-1.*
2. A new question of any unit starts one answerer for that file's content, through the start queue, throttle, machine budget and spending caps. It is a fresh read-only conversation with no forge credential, never the asking one, on S69's prompt. *S70-AC-2.*
3. A run whose observed model or effort differs from the target asked is discarded. A decision asking for a harder pass gets one more run at the next rung, when the binding has one and the caps admit it; there is never a third. *S70-AC-3.*
4. Each run is a record of role `answerer` in the role-run ledger: model and effort asked and observed, cache usage where the harness reports it, else null, the decision, the check's reason and, once the owner answers, that the owner did. `status.sh` shows each open question's proposal. *S70-AC-4.*

## Gate
- **S70-AC-1** — A configuration with no `answerer` binding stays valid and starts none; with one, the least used eligible target of its first rung is chosen and an unsupported model or effort is a validation error. *Verify:* `sh scheduler/answerer-s70.test.sh`.
- **S70-AC-2** — A question starts exactly one read-only answerer in a conversation of its own, also across ticks and a restart; the checked proposal is recorded, and no comment, `ANSWER.md` or unit start follows from it. *Verify:* `bash scheduler/loop-s70.test.sh`.
- **S70-AC-3** — An observed model or effort other than the one asked voids the run; a harder-pass request runs the second rung once, and a fixed binding, a one-rung ladder or a held cap leaves the question to the owner. *Verify:* `sh scheduler/answerer-s70.test.sh`.
- **S70-AC-4** — The ledger has one `answerer` record per run with the fields of Change 4, unknown values null, and `status.sh` shows the proposal beside the open question. *Verify:* `sh scheduler/answerer-s70.test.sh`.

## Risks
- The exact model ID and effort support of Astra 8.3 are unverified: the adapter's validation must accept them before the owner enables that target.
- An answerer takes a start and quota that a build would otherwise get.
- A new unit kind must be counted by the machine budget and seen by a restarted loop.
- New scheduler modules need copy lines in loop fixtures: lines are added, none changed.
