# S65 — subscription-ranking

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S52 | S66 | M |

**Owns:** the optional `subscription_ranking` key in `scheduler/targets.py`; the ranking of subscription targets and its route record in `scheduler/router.py`; the pool window and claim reads that ranking needs in `scheduler/capacity.py` and `scheduler/usage.py`; the setting's text in `README.md`; `scheduler/router-s65.test.sh`, `scheduler/loop-s65.test.sh` and `scheduler/readme-s65.test.sh` (new), their fixtures under `scheduler/testdata/s65/` and their Makefile `TESTS` entries.
**Resolves:** #543

## Purpose

The owner can turn on, each by itself, a comparison of subscriptions on the usage windows they all report and a preference, on an exact tie, for the pool with fewer running and pending claims. Both are off by default, and selection then chooses as before. Each selection records why a subscription won, and tests show that a full preferred pool passes the request to the next pool in the same selection.

## Tests

- `scheduler/router-s65.test.sh` drives the target selector with fixture snapshots, a fixture capacity ledger and quota observations and a controlled clock: both usage orderings, exact ties, missing, past-reset and left-out windows, a pool with no reading, several targets on one pool, two concurrent selections, orchestrator and role starts, every refusal kind, a dead loop's staged claim and a metered candidate. No provider is called.
- `scheduler/loop-s65.test.sh` has one end-to-end case with two subscription pools and the fake harness, for the wiring between the start queue and the selector: a queued unit waits while the machine budget is full or the start gap has not passed, then starts on the second pool because the preferred one is at its session cap.
- `scheduler/readme-s65.test.sh` checks the README's sentences.
- Existing target, router, capacity and turn tests stay unchanged.

## Changes

1. Accept the optional top-level object `subscription_ranking` in `inference.json`, with the optional booleans `shared_windows` and `fewer_claims_on_tie`, each false when absent. Another key or a value that is not a boolean is a problem of `targets.py check`. A selection uses the value in its session's snapshot. The offline converter writes no such object. *S65-AC-1.*
2. With `shared_windows`, compare the subscription pools of the candidates that pass every admission check of this selection. A pool reports an account-wide window kind when its record holds a window of that kind whose reset is ahead, or one past its reset that still stands. A past-reset window read one window at a time (Claude Code's logs) stands. A past-reset window of a source that reads all windows in one reply (the Codex quota read) stands only if the latest successful read carried it, and otherwise is not reported. Each pool that reports at least one kind is ranked by the highest use among the kinds that all such pools report, with a past-reset window as 0. A pool that reports no kind ranks as unused and does not narrow the shared kinds. When the reporting pools share no kind, the order is the one with the setting off. *S65-AC-2.*
3. Change only the order among admitted subscription candidates. Compatibility, quota holds, hard ceilings, provider refusals, cooldowns, session caps, spend limits and the monthly budget read every reported window and pool value, compared or not. Subscriptions stay ahead of metered targets, metered targets keep their price order, and a fixed binding claims or waits on its target whatever any pool's use. *S65-AC-3.*
4. With `fewer_claims_on_tie`, order subscription candidates of exactly equal compared use by the number of running and pending claims of their pool, then declaration order. The number is the one the pool's session cap counts, read under the same lock that publishes the claim. One subscription has one pool, so several targets of it share one number. *S65-AC-4.*
5. Add to each selection's row in `routes.jsonl` a `comparison` field: the two settings, for each admitted subscription candidate its pool, compared use, the window kinds compared and the pool's claim number, and the rule that placed the chosen one first (use, claim number or declaration order). The existing fields keep their meaning. It holds names and numbers only. *S65-AC-5.*
6. The same-pass fallback and the start queue's controls exist. Add no second path: a pool that refuses leaves the next admitted candidate to the same selection, and a start that the queue or the loop holds reaches no selection and claims nothing. *S65-AC-6.*
7. Document both settings, their defaults, the comparison rule with this example and the cold start in the README: Anthropic at 30% five-hour and 10% weekly against Codex at 12% weekly with no five-hour window. With `shared_windows` off Codex is chosen. With it on Anthropic is chosen, and its five-hour use does not affect the order until that window reaches a hold or limit. A pool with no reading can still be chosen over a pool with a low reading. *S65-AC-7.*

## Gate

- **S65-AC-1** — With `subscription_ranking` absent or both settings false, each fixture selects the target and claim that the node's base selects; a converted configuration has no such object; and `targets.py check` refuses another key or a non-boolean value. *Verify:* `sh scheduler/router-s65.test.sh` and the unchanged existing target and router tests.
- **S65-AC-2** — With `shared_windows` on, the README's example chooses Anthropic (off, Codex); pools reporting the same kinds are ordered by their highest use in either order; a standing past-reset window counts as 0; a past-reset window that the latest Codex quota read left out is not compared for any pool; a pool with no reading ranks as unused without narrowing the kinds; and pools that share no kind are ordered as with the setting off. *Verify:* `sh scheduler/router-s65.test.sh`.
- **S65-AC-3** — With the settings on, a subscription candidate with a limit or rejection on a window outside the comparison, a cooldown, a balance hold, a full session cap, a provider refusal or a missing capability is refused with that reason and another is chosen; a metered candidate is chosen only when no subscription is admitted and its spend checks pass; a fixed binding is unaffected by use; and a selection makes one claim at most and no provider call. *Verify:* `sh scheduler/router-s65.test.sh`.
- **S65-AC-4** — With `fewer_claims_on_tie` on, and with `shared_windows` on or off, exactly equal use chooses the pool with fewer running and pending claims and equal numbers choose declaration order; unequal use chooses the less used whatever the numbers; two concurrent selections at equal use over two empty pools claim one pool each; and a released claim or a dead loop's staged claim is not counted. *Verify:* `sh scheduler/router-s65.test.sh`.
- **S65-AC-5** — The route row of an orchestrator start and of a role start gives the `comparison` field with the compared use, window kinds, claim numbers and deciding rule, and each refused candidate's reason, with no credential, endpoint or header value. *Verify:* `sh scheduler/router-s65.test.sh`.
- **S65-AC-6** — With the preferred pool at its session cap and another free, one selection claims the other; and a queued unit claims nothing while the machine budget is full or the start gap has not passed, although a pool is free. *Verify:* `sh scheduler/router-s65.test.sh` and `sh scheduler/loop-s65.test.sh`.
- **S65-AC-7** — The README names both settings and their default, gives the 30%, 10% and 12% example with both outcomes, and states that a pool with no reading ranks as unused and that holds apply to windows outside the comparison. *Verify:* `sh scheduler/readme-s65.test.sh`.

## Risks

- With `shared_windows`, a window that only one pool reports does not affect the order, so that pool can take work until the window reaches a hold or limit.
- A pending claim counts for `SCHED_START_GAP` seconds, as for the session cap. With a gap of 0 a session that has not started is not counted and two starts can take the same pool on a tie.
- Two subscription entries for one real account are two pools. The configuration cannot tell.
- S59 changes the same ranking code. Its ordered selection ignores use, so these settings change nothing there; the node that merges second keeps the other's cases.
- A release from before this node refuses a file with `subscription_ranking`. Remove it before a rollback.
- Neither setting is turned on by this node. The owner edits `inference.json`.
