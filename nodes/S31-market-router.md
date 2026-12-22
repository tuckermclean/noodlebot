# S31 — market-router

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S23, S30 | S32, S35, S47 | M |

**Owns:** in `scheduler/models.py`, the version 2 format (role ladders over catalog tiers), its check against the
catalog (`--catalog`) and the `rung` command; `scheduler/router.py` (new: `pick`, the candidates, their order, the claim
through T06's selection and the decision record `state/routes.jsonl`); `scheduler/models-s31.test.sh` (new),
`scheduler/router.test.sh` (new), `scheduler/readme-s31.test.sh` (new), the fixtures `scheduler/testdata/router/` (new)
and their lines in the `Makefile`'s `TESTS`; in `README.md`, the version 2 part of the model policy section and the
router's order.
**Resolves:** #345

## Purpose
After this node the owner's model policy can name tiers instead of models: `models.json` version 2 gives every role a
ladder of rungs, each a range of S30's catalog tiers and an effort, and adds the role `difficult` (one rung, tiers 5–6
in the shipped example) for a problem a role's own ladder did not resolve. `router.py pick` is the inference market:
for a role's rung it returns the best-value qualified catalog model whose pool has capacity now, subscription allowance
before metered spend, claims that pool through T06's selection and records why. Nothing starts on the router's pick yet
(S32 routes the loop's sessions, S33 and S34 the role dispatches), so the loop still refuses a version 2 file. Version 1
files are unchanged.

## Tests
- `scheduler/models-s31.test.sh` (new): `models.py check` on version 2 fixtures under `scheduler/testdata/router/`: a
  valid file with `--catalog` passes; one invalid file per rule of Changes 1 (a missing role, an empty ladder, a rung
  with no `tiers` or a range outside 0–6 or reversed, a rung lower than the one before, an effort outside the five
  levels, `difficult` with more than one rung, a rung no catalog model qualifies for, a model name or a raw model id
  where a rung belongs); a valid version 2 file without `--catalog` exits 1 with a line saying version 2 needs the
  catalog. `models.py rung` prints the tiers and effort of a role's rung *k* and exits 1 past the ladder's end.
- `scheduler/router.test.sh` (new): `router.py pick` with fixture catalogs, policies, profiles and a capacity record in
  a scratch runtime root, using T06's `capacity.py` itself: the order (two subscription pools, the less used first;
  two metered models, the cheaper blended price first; a subscription before a cheaper metered model; catalog order on
  a tie), a rung's tier range and effort filter, `--exclude-model`, `--exclude-pool`, `--pools`, `--needs` with a
  capability the fake harness lacks, a pool T06 refuses (soft-held, at `MAX_SESSIONS`, past its admission budget, in a
  cooldown) passed over for the next candidate and named with its reason, `--priority` passing a soft hold, `none` with
  every candidate's reason, the claim held by the chosen pool only, and one `routes.jsonl` line per decision.
- The existing `scheduler/models.test.sh` and `scheduler/models-s23-*.test.sh`, unchanged, at the node's base and head:
  every `PASS:` line the same.

## Changes
1. **Version 2 (`scheduler/models.py`).** A file with `"version": 2` has every role of version 1 (`orchestrator`,
   `triage`, `pickup`, `tester`, `slice_reviewer`, `final_reviewer`, `implementer`) and `difficult`, each
   `{"ladder": [...]}`, a non-empty list of rungs `{"tiers": [<lo>, <hi>], "effort"}` with integers
   0 ≤ lo ≤ hi ≤ 6 and an effort among the five levels; a rung's `lo` and `hi` are each at least the previous rung's,
   and `difficult` has exactly one rung. `models.py check <file> --catalog <catalog>` also needs, for each rung, at
   least one catalog model whose tier is in the range and whose efforts include the rung's effort; a problem names the
   role and the rung. Without `--catalog` a version 2 file is a problem ("version 2 needs the catalog"), so S23's loop
   check, which passes no catalog, holds a version 2 file until S32 routes the loop's starts. `--profile` is ignored for
   version 2, whose pools are the catalog's. Version 1 is checked exactly as S23 checks it. *S31-AC-1.*
2. **The rung (`models.py rung <file> --role <r> --rung <k>`).** Prints the rung's `lo`, `hi` and effort, and the
   ladder's length; past the ladder's end it exits 1. *S31-AC-1.*
3. **The candidates (`scheduler/router.py`, new).** `router.py pick --policy <file> --catalog <file> --role <r>
   --rung <k>` with the options `--exclude-model <name>`, `--exclude-pool <name>` (each repeatable), `--pools <a,b>`
   (an allowlist, as the loop's `SCHED_PROFILES` or `SCHED_PROFILE` gives it), `--needs <capability>` (repeatable: a
   capability of S08's interface the pool's harness must have), `--priority` and `--unit <kind/id>`. A catalog model
   qualifies when its tier is in the rung's range, its efforts include the rung's effort, it and its pool are not
   excluded, its pool is in the allowlist when one is given and its pool's harness has every capability needed.
   *S31-AC-2.*
4. **The order.** Subscription models come first, the one whose pool's most used window (T06's current reading) is
   least used leading, so the allowance with the most room is spent first; then metered models by their blended price
   (`token_mix.input × input_usd_per_mtok + token_mix.output × output_usd_per_mtok`, the mix normalised to sum 1),
   cheapest first; ties keep the catalog's order. *S31-AC-3.*
5. **The claim.** In that order, the router asks T06's `capacity.py select --profiles <pool>` (with `--priority` when
   given) for each candidate's pool; the first pool selected keeps T06's claim and reservation and its model is the
   pick; a refused pool's reason is kept and its other models are passed over with the same reason. The pick prints one
   JSON object (`name`, `pool`, `harness`, `model`, `tier`, `effort`, `rung`) and exits 0; with no pool selected it
   prints `none` and one line per candidate with its reason, takes no claim and exits 1. *S31-AC-4.*
6. **The record.** Every pick, chosen or none, appends one JSON line to `$NOODLEBOT_DATA/state/routes.jsonl` under a
   lock: the time, the unit, the role, the rung, its tiers and effort, each candidate with its order key and outcome
   (`chosen`, `refused: <reason>`, `not qualified: <reason>`), and the pick. *S31-AC-5.*
7. **The README (`README.md`).** The model policy section gains version 2 (the roles, `difficult`, rungs as tier ranges
   and efforts, the catalog it is checked against) and the router's order. *S31-AC-6.*

## Gate
- **S31-AC-1** — `models.py check --catalog` accepts the valid version 2 fixture and rejects each invalid one with exit 1 and a line naming the role and rung; a version 2 file without `--catalog` exits 1 with a line saying version 2 needs the catalog; `models.py rung` prints a rung's tiers, effort and the ladder's length and exits 1 past its end; every version 1 case of S23 gives the same output as at the node's base. *Verify:* `sh scheduler/models-s31.test.sh` and the unchanged `PASS:` lines of `sh scheduler/models.test.sh`.
- **S31-AC-2** — `router.py pick` considers only catalog models whose tier is in the rung's range and whose efforts include its effort, and passes over a model or pool excluded, a pool outside `--pools` and a pool whose harness lacks a `--needs` capability, each named with its reason. *Verify:* `sh scheduler/router.test.sh`.
- **S31-AC-3** — Among qualified models the pick is a subscription model before any metered one, the subscription whose pool's most used window is least used first, then metered models by blended price, with catalog order on a tie. *Verify:* `sh scheduler/router.test.sh`.
- **S31-AC-4** — A pool T06's selection refuses (soft hold without `--priority`, `MAX_SESSIONS`, admission budget, cooldown) is passed over for the next candidate; the chosen pool alone holds T06's claim and reservation; with nothing selected the router prints `none` with every candidate's reason, holds no claim and exits 1. *Verify:* `sh scheduler/router.test.sh`.
- **S31-AC-5** — Each pick appends one line to `state/routes.jsonl` with the unit, role, rung, tiers, effort, every candidate's order key and outcome, and the pick or `none`. *Verify:* `sh scheduler/router.test.sh`.
- **S31-AC-6** — The README's model policy section names version 2, every role including `difficult`, the rung form, the check against the catalog and the router's order. *Verify:* `sh scheduler/readme-s31.test.sh`.

## Risks
- "Least used" reads T06's latest reading of each pool, which can be minutes old; two loops picking at once may both
  lean on the same pool until its next reading. T06's claim keeps the count right, not the balance.
- This node's order is static apart from the subscription readings: here a metered model that keeps failing stays
  cheapest. S35 closes that loop by ordering a rung's measured models by C05's effective cost per verified slice; it
  changes no tier, price or ladder, which stay the owner's decision, made with C05's numbers.
- A subscription allowance is treated as free at the margin; its real cost is the work it displaces later in the
  window, which T06's pace hold, not the router, guards.
