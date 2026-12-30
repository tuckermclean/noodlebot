# S51 — target-routing

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S50, S34, T08 | S52 | L |

**Owns:** target selector and admission integration in `scheduler/router.py`, `scheduler/capacity.py` and `scheduler/roles.py`, route records and new test fixtures and Makefile entries; the optional `token_mix` key in `scheduler/targets.py` and its `README.md` text; the `token_mix` note in `scheduler/targets_convert.py`; `scheduler/token_mix.py` (new), its test, fixtures and `README.md` lines.
**Resolves:** #440

## Purpose

The target selector and role request state machine can be exercised before switching the loop. They use the same capacity claims and monthly and pool spend checks that protect the current deployment. The owner can set how metered prices are blended, and can see the token mix recorded usage shows before setting it.

## Tests

- Add deterministic selector, claim and request transition cases for a fixed target, a repeated pool, a mixed rung, hard and soft refusals, a capability hold, terminal failure and one exhausted ladder. Include the difference between a reviewer returning findings and a reviewer failing to deliver a verdict.
- Existing frozen router, roles and capacity regressions stay unchanged pending S52.
- Add `token_mix` cases: the default, a configured value that changes which metered target ranks first, and rejected values.
- `scheduler/token_mix.test.sh` (new), on fixture session logs under `scheduler/testdata/token-mix/`: the four counts, the observed and configured mix, the date and repository options, a replayed or repeated message, a role session, a run without final totals, and an unchanged owner file.

## Changes

1. Resolve the requested step of a role from one validated snapshot. A fixed target has one execution attempt and waits for that target when held. For a rung, rank eligible subscriptions by least used usable allowance, then metered targets by blended price under `token_mix` (SPEC §2), with declaration order breaking ties. The target configuration reader accepts and validates `token_mix`, the README describes it, and the `convert` note says to add it to the candidate by hand (the catalog's value is still not copied). Claim only the selected pool under the existing atomic constraints. *S51-AC-1.*
2. A capacity, quota or provider refusal tries the remaining eligible targets in the same rung. A whole-pool refusal excludes all targets in that pool until eligible again. A target-scoped refusal excludes only that target. When all candidates are held, persist the same rung and attempt count. Terminal work failure alone advances the affected role. One `difficult` request follows exhausted role attempts using its own binding, prior findings and the original guard. *S51-AC-2.*
3. Record rejected and chosen targets and reasons, the role and rung, actual model and effort where observable, pool, target and harness. Thread route and claim identity through start, release, cancellation and settlement. Retain the existing no-slot accounting for waiting orchestrators and role isolation. *S51-AC-3.*
4. Report the observed token mix (`scheduler/token_mix.py`, new). `python3 -I scheduler/token_mix.py [--repo <owner/name>] [--since <date>] [--until <date>] [--json]` reads the session logs kept under `$NOODLEBOT_DATA/state` (every unit's sessions and their role sessions), through the harness that wrote each. It counts uncached input, cache writes, cache reads and output separately, each use once, from each run's final totals. A run with no final totals or a missing count is left out of the sums and counted apart, never as 0. It prints those counts, the cache reads' share of all input, the observed mix (uncached input plus cache writes, to output) and, beside it, the configured `token_mix`, saying when it is the default. It works offline, writes nothing and never changes `inference.json`. It needs neither P05 nor C05. The README names the command, its options and how to set `token_mix` from it. *S51-AC-4.*

## Gate

- **S51-AC-1** — The fixture selects within the declared candidates, applies the agreed rank (metered targets by blended price under `token_mix`, 3 input to 1 output when absent; an invalid `token_mix` is rejected) and capability filters, and never admits a candidate whose claim or budget check fails, including conflicting concurrent claims. *Verify:* target selector and capacity tests.
- **S51-AC-2** — Waiting and pool or target refusal leave the attempt count intact, a failed work attempt advances only its role, and final failure schedules one guarded `difficult` request with history. Reviewer findings go to the implementation workflow. *Verify:* request state tests.
- **S51-AC-3** — Route and claim evidence is attributable to every attempt, and completion, cancellation and retries release or settle the correct reservation once. *Verify:* role and capacity state fixtures.
- **S51-AC-4** — For the fixture logs and range, `token_mix.py` gives uncached input, cache writes, cache reads and output separately, the observed mix beside the configured or default `token_mix`, counts each use once, counts runs without complete totals apart, and writes nothing; the README names it. *Verify:* `sh scheduler/token_mix.test.sh`.

## Risks

- Targets in one rung may share the same pool and endpoint. Claim rejection and model refusal need distinct scope in retry state.
- Per-message counts in a session stream can understate output, so the report must use final totals. Which subagent use a harness puts in its final totals is unverified; the node records what each log format gives.
- Logs that housekeeping or an operator removed are not counted, so the report says how many runs it read.
