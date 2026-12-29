# W08 — pool-data

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W01, W02, T06, S26, S27, T08 | W09, W10 | M |

**Owns:** in `scheduler/capacity.py`, the read-only `pools` command (the public state of each recorded pool, from the same eligibility code as `select`); in `scheduler/site.py`, the build of `pools.json` (its builder, the call of `capacity.py pools` and the sessions' pool record) and its line in the header comment; in `scheduler/harness.py`, `state_backend` reading a session's `harness` file only when it is a regular file (so a FIFO there cannot hang the build); the readers of a session's `profile` file, `capacity.profile_of` and `usage.profile_file`, opening only a regular file and replacing bytes that are not UTF-8; `scheduler/site-pools-schema.json` (new); `scheduler/capacity-w08.test.sh` (new), `scheduler/site-w08.test.sh` (new) and their lines in the `Makefile`'s `TESTS`; the fixtures `scheduler/testdata/site-w08/` (new); in `README.md`, the `pools.json` row of the status-site section.
**Resolves:** #364

## Purpose
After this node the files the status site reads say what each inference pool can do, not only one plan's windows. With
two or more profiles on a machine (T06, S26, S27), `site.py build` writes `pools.json`: for every pool its name and
harness, whether it is eligible now, held softly or hard, or off, with the reason and when it reopens; its windows and
five-hour history as its provider reports them; for a metered pool its spend against its own limit, and the month's
metered spend against the owner's monthly budget (T08), with no money figure for a subscription pool; the pools the
last sessions ran on; and the summary the site's overall line is made of. It reads only what the loops already record,
makes no provider call, and publishes no credential, profile file text, endpoint or repository name. A machine with
one profile, or none, builds exactly today's files: `pools.json` is written only when there are two or more pools.
W09 shows the file, W10 adds the routing trail.

## Tests
- `scheduler/capacity-w08.test.sh` (new), on `capacity.py pools` with a scratch runtime root, the profile files and
  `capacities.json` of T06's fixtures (`scheduler/testdata/lib/capacity-t06.sh`) plus a `codex` pool (S27) and a
  metered pool: one pool per state (eligible, soft-held by the 5-hour projection, hard-held by a rejected window,
  cooling down, over its `MAX_SESSIONS`, over its admission budget, credential missing), each reported with the same
  verdict and reason `capacity.py select` gives that pool, and with its reopening time; the output holds no profile
  file text (a marker value in a fixture's credential, endpoint and model keys is searched for). No claim, reservation
  or write of `capacities.json`.
- `scheduler/site-w08.test.sh` (new), `site.py build` on `scheduler/testdata/site-w08/` (a runtime root with
  `capacities.json`, `usage.json` with `profiles`, session folders with `profile` files across a public and a private
  repository, and a budget file), and on W01's fixture:
  - the file's content for subscription, metered and codex pools, the month's figure, the recent sessions and the
    summary; byte-identical across two builds; valid against the schema;
  - one pool, none, and no capacity record: the output is W01's files exactly, and `scheduler/site.test.sh` passes as at
    the node's base;
  - a publish of the fixture sends `pools.json` in its PATCH, as W02's fake gist records it.
- The existing `scheduler/capacity.test.sh`, `scheduler/capacity-t08.test.sh`, `scheduler/capacity-s27.test.sh`,
  `scheduler/site.test.sh`, unchanged, at the node's base and head: every `PASS:` line the same.

## Changes
1. **The command (`scheduler/capacity.py`).** `capacity.py [--now EPOCH] pools` prints one JSON object of the pools the
   capacity record holds, in the order of the record, each with `name`, `harness` (as S26 gives the profile's),
   `state` (`eligible`, `soft_hold`, `hard_hold` or `off`), `reason` (the refusal `select` would give, or null),
   `reopens` (epoch seconds: a cooldown's end, the reset of the window that holds, or null when nothing but the owner's
   `refresh` reopens it), `windows` (name, utilization, resets_at and status as the pool's provider reported them,
   Codex's usage limit included), `running`, `max_sessions` and, for a metered pool only, `spend` (settled, unknown,
   reserved and the admission limit, T06's figures) and, with T08's budget file, the month (`YYYY-MM`, its metered
   spend and the budget, in the object's `month`). It uses `view`'s eligibility, so it never disagrees with `select`,
   takes no lock for writing, no claim and no reservation, and prints no profile file text, key, endpoint or
   credential. A profile with no credential or an invalid file is `off` with its reason, as `select` reports it.
   *W08-AC-1, W08-AC-2.*
2. **The file (`scheduler/site.py`).** When `capacity.py pools` reports two or more pools, `build` writes
   `pools.json` under `scheduler/site-pools-schema.json`, sorted-key JSON like the other files, with: `pools` (the
   command's objects, each with its `history`, the thinned `samples5h` of that profile in `usage.json`'s `profiles`,
   as `throttle.json` thins the plan's); `month` (the machine-wide metered spend against `MONTHLY_USD`, only with the
   budget file and a metered pool); `recent` (the pool, harness, kind and start time of the last ten sessions across
   every repository, read from the sessions' `profile` records, a session with none counted as `anthropic`, with no
   repository, unit, label or path); and `summary` (`open`, the names of the eligible pools, and `reopens`, the
   earliest `reopens` of the held ones, null when none). Every text goes through the build's one text filter. With
   fewer than two pools, or with no usable capacity record, no `pools.json` is written and the output is as before;
   `throttle.json` is unchanged. The publish step sends it as it sends every built file. *W08-AC-3, W08-AC-4,
   W08-AC-5.*
3. **No money for a subscription, nothing secret.** A subscription pool (not metered, a `codex` pool included) carries
   no `spend` and no money figure; the monthly figure counts metered pools only. No file of the build holds a profile
   file's text, a credential, an endpoint, a repository name from a private repository or a path. *W08-AC-2,
   W08-AC-6.*
4. **The README.** The status-site section lists `pools.json`: when it is written, what it holds and what it never
   holds. *W08-AC-6.*

## Gate
- **W08-AC-1** — `capacity.py pools` reports each fixture pool with the `state`, `reason` and `reopens` that `capacity.py select` gives that pool for the same record (eligible, soft-held, hard-held, cooling down, at `MAX_SESSIONS`, over its admission budget, credential missing), and takes no claim and leaves `capacities.json` byte-identical. *Verify:* `sh scheduler/capacity-w08.test.sh`.
- **W08-AC-2** — `capacity.py pools` gives each pool's `harness` and windows as recorded, a Codex usage limit with its reset included; a metered pool carries `spend` against its limit; a subscription pool carries none; with T08's budget file the month's metered spend and budget are reported once, and without the file no month; no key, endpoint or credential text of a profile file appears in the output. *Verify:* `sh scheduler/capacity-w08.test.sh`.
- **W08-AC-3** — On the fixture with three pools, `site.py build` writes `pools.json` valid against `scheduler/site-pools-schema.json`, whose pools, history, month, recent sessions (the last ten, newest first, across the public and the private repository, with no repository, unit or path) and `summary.open` and `summary.reopens` equal the fixture's expected values; two builds are byte-identical. *Verify:* `sh scheduler/site-w08.test.sh`.
- **W08-AC-4** — With every pool held, `summary.open` is empty and `summary.reopens` is the earliest reopening time; with one pool eligible, `summary.open` names it. *Verify:* `sh scheduler/site-w08.test.sh`.
- **W08-AC-5** — With one pool, with none and with no capacity record, `site.py build` writes exactly W01's files and no `pools.json`, `throttle.json` is as at the node's base, and `scheduler/site.test.sh` passes as at the base; a publish of the fixture with pools sends `pools.json` in its PATCH. *Verify:* `sh scheduler/site-w08.test.sh`, `sh scheduler/site.test.sh`.
- **W08-AC-6** — No file of the build on the fixture holds a marker planted in a profile's credential, endpoint or model key, a private repository's name or a local path, and the README's status-site section lists `pools.json`, when it is written and what it never holds. *Verify:* `sh scheduler/site-w08.test.sh`.

## Risks
- A soft hold is the projection of the moment; `pools.json` is built when the loop publishes, so a pool can read held
  for up to one publish interval after it opened. The site already shows its data's age (W03).
- A session's pool is its `profile` record, written when it starts; a session started before S18 has none and counts
  as `anthropic`, as T06 counts it.
- Showing every pool's windows depends on what each provider reports: a pool with no reading has an empty `windows`
  and no history, and the site shows that rather than a figure.
- `site.py` calls `capacity.py pools`, which reads profile files to know a credential exists; the command and the
  build print none of their text, which W08-AC-2 and W08-AC-6 pin with planted markers.
