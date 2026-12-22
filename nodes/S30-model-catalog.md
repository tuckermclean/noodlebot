# S30 — model-catalog

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S23, S26, T06 | S31, S49 | M |

**Owns:** `scheduler/catalog.py` (new: the catalog's check and its `list` command), `scheduler/catalog.test.sh` (new),
`scheduler/loop-s30.test.sh` (new), `scheduler/readme-s30.test.sh` (new), the fixtures `scheduler/testdata/catalog/`
(new) and their lines in the `Makefile`'s `TESTS`; in `scheduler/loop.sh`, the catalog check at the start of each tick
next to S23's policy check and the hold it sets on new starts, with its line in the header comment; in `README.md`, the
model catalog section (the file, its keys, the validation and the hold).
**Resolves:** #345

## Purpose
After this node the owner lists every model the machine may run in one file, `~/.config/noodlebot/catalog.json`: for
each model its pool, its model id within that pool, the reasoning efforts it supports, its tier (0 to 6, provisional and
the owner's) and its marginal cost, either a subscription or a price per million tokens. A pool is an S18 inference
profile, so T06's capacity record is the pool's record and several catalog models can share one pool; a model's
harness is its pool's (S26's `HARNESS` key). The loop checks the file before any start, as it checks S23's policy, and
holds new starts while it is invalid. No model, tier or price lives in code. Nothing reads the catalog to choose a
model yet: S31's router does. Without the file nothing changes.

## Tests
- `scheduler/catalog.test.sh` (new): `catalog.py check` on fixtures under `scheduler/testdata/catalog/`: a valid file
  with a subscription model on the built-in `anthropic` profile and a metered model on a fixture profile with
  `METERED=1`; one invalid file per rule of Changes 1 (an unknown key, no `version`, a duplicate name, an unknown pool,
  an empty model id, an empty or unknown effort, a tier outside 0–6 or not an integer, a cost that is neither
  `subscription` nor two non-negative prices, a metered cost on a pool without `METERED=1`, a subscription on a pool
  with `METERED=1`, a metered model with no `token_mix`, a non-object); an unreadable path. `catalog.py list` on the
  valid fixture prints each model with its pool, harness, tier, efforts and cost, the harness taken from the pool.
- `scheduler/loop-s30.test.sh` (new): one end-to-end case with the fake `claude` and the shared loop helpers: an
  invalid catalog holds the waiting node with one status-log line for 3 loop ticks (counted by the tick counter or the
  fake clock), and the fixed file starts it at the next tick; a valid catalog with no policy file starts it with the
  argv and environment unchanged.
- `scheduler/readme-s30.test.sh` (new): the README section's sentences.
- The existing `scheduler/models*.test.sh` and `scheduler/loop-s23*.test.sh`, unchanged, at the node's base and head:
  every `PASS:` line the same.

## Changes
1. **The catalog and its check (`scheduler/catalog.py`, new).** `catalog.py check <file>` exits 0 with `OK`, 1 with one
   line per problem naming its key path, or 2 when the file cannot be read. The file is a JSON object with
   `"version": 1`, `models` (a non-empty list) and, when any model is metered, `token_mix`
   (`{"input": <n>, "output": <n>}`, non-negative, not both 0: the share of input and output tokens the router weighs a
   metered price by). Each model is `{"name", "pool", "model", "efforts", "tier", "cost"}`, every key required and no
   other allowed: `name` a short label unique in the file; `pool` the name of an inference profile that exists (the
   built-in `anthropic` or `codex`, or a file under `~/.config/noodlebot/profiles/`); `model` the non-empty model id the
   pool's harness is given; `efforts` a non-empty list of distinct levels among `low`, `medium`, `high`, `xhigh`, `max`;
   `tier` an integer from 0 to 6; `cost` either the string `subscription` or
   `{"input_usd_per_mtok": <n>, "output_usd_per_mtok": <n>}` with non-negative numbers. A metered cost on a pool whose
   profile does not set `METERED=1`, and a subscription on one that does, are problems (T06's key). Standard library
   only. *S30-AC-1.*
2. **The list (`catalog.py list <file>`).** One line per model: name, pool, the pool's harness (from S26's selection:
   the built-in profile's, the profile file's `HARNESS`, else `SCHED_HARNESS`), model id, tier, efforts and cost; with
   `--json`, the same as a JSON list. A model's harness is never a key of the catalog, so it cannot disagree with its
   pool. *S30-AC-2.*
3. **The hold (`scheduler/loop.sh`).** At each tick, next to S23's policy check and before any start, the loop checks
   `~/.config/noodlebot/catalog.json` when it exists. Absent, or present and valid: starts go on as before. Present and
   invalid: the loop starts no new session (any kind S23's hold names; running sessions are untouched) and writes one
   status-log line naming the file and its first problem, once per change of that problem; the fixed file starts
   sessions again at the next tick. *S30-AC-3.*
4. **The README (`README.md`).** A model catalog section: the file, every key, the tiers 0 to 6 as the owner's
   provisional ranking, the two cost forms and `token_mix`, the check and its hold, that a pool is an inference profile
   and a model's harness is its pool's, and that without the file nothing changes. *S30-AC-4.*

## Gate
- **S30-AC-1** — `catalog.py check` accepts the valid fixture and rejects each invalid fixture in `scheduler/testdata/catalog/` with exit 1 and a line naming the key path, the metered-on-unmetered and subscription-on-metered fixtures each with a line naming the model and the pool; an unreadable file exits 2. *Verify:* `sh scheduler/catalog.test.sh`.
- **S30-AC-2** — `catalog.py list` prints each model of the valid fixture with its pool, the harness its pool's profile selects, its model id, tier, efforts and cost, and `--json` the same fields. *Verify:* `sh scheduler/catalog.test.sh`.
- **S30-AC-3** — With an invalid catalog the loop starts no new session for 3 loop ticks and writes one status-log line naming the file and its first problem; after the fix the next tick starts the waiting node; with a valid catalog and no policy file, the fake `claude`'s argv and environment are the same as without the catalog. *Verify:* `sh scheduler/loop-s30.test.sh`.
- **S30-AC-4** — The README's model catalog section names the file, every key, the tiers 0 to 6, both cost forms and `token_mix`, the check and its hold, that a pool is an inference profile whose harness the model takes, and that without the file nothing changes. *Verify:* `sh scheduler/readme-s30.test.sh`.

## Risks
- The prices are the owner's, for routing only: T06 still settles each session's spend from the cost its result
  reports, and a catalog price that is out of date makes the router's order wrong without changing the accounting.
- `token_mix` is one ratio for every role; a role whose runs read far more than they write (a reviewer) is weighed
  like an implementer. C05's measured effective cost is the check on it.
- Cache reads and writes have no price of their own in the catalog; a provider whose cached tokens are much cheaper
  looks dearer than it is.
- An invalid catalog holds every start, like an invalid policy, even while no version 2 policy uses it.
