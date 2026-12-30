# W12 — public-ladder-data

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C09, W07 | W13 | M |

**Owns:** The stats build and publish path in `scheduler/site.py`, `scheduler/site-stats-schema.json`, `scheduler/site-w12.test.sh`, its fixtures and Makefile entry.
**Resolves:** #296

## Purpose

Publish C09's daily totals and coverage for the existing static page while deployed W07 clients continue to read their counters.

## Tests

- Use the real builder with scratch ledgers, a fixed clock and fake gist transport. Validate all published keys and compare sums to C09 across the 90-day boundary and a two-day slice.
- Keep W01, W02 and W07 tests. Include a large ladder and only private data in separate fixtures.

## Changes

1. Extend stats.json compatibly with versioned daily counts for every observed attempt, difficult fallback, model, pool and role and explicit unduplicated totals. Reuse C09 for each public repository over W07's 90 local days, including reviews, failure and retry reasons, stops, known costs by basis and exclusions. Preserve the old rows for older readers. *W12-AC-1.*
2. Include the reporting interval, last evidenced day and safe counts of incomplete or undated records attributable to each public repo. Keep undated counts explicitly outside date selections. Use W01 visibility and C04 ownership before computing any public totals or coverage. Publish only bounded public model and pool names validated against trusted publishable dimensions (unknown for arbitrary ledger strings) and enumerated reasons, dates and numeric aggregates. *W12-AC-2.*
3. Use W02's publish path, handling disappearance of previously public counters on visibility changes and failure to read current inputs. Preserve the no-ledger file set. Keep the data's observation date independent of the gist heartbeat. *W12-AC-3.*

## Gate

- **W12-AC-1** — Schema validation and summing the selected days give the same counts as C09 for all public repos and each one. A midnight retry incurs its own usage and credits one completed slice. Legacy rows remain readable *Verify:* sh scheduler/site-w12.test.sh and sh scheduler/site-w07.test.sh.
- **W12-AC-2** — A public ledger containing only unmatched rows exposes a coverage gap. Private, ambiguous and foreign rows cannot affect any public field. Injected prompts, credentials, paths, raw log text and internal IDs in dimensions and error strings appear nowhere in built files or fake publish payloads *Verify:* sh scheduler/site-w12.test.sh.
- **W12-AC-3** — A fake publish sequence through loss of visibility removes stale public figures. A keepalive leaves the last run date intact. Missing and unreadable ledgers cannot produce fabricated zero successes *Verify:* sh scheduler/site-w12.test.sh and sh scheduler/site.test.sh.

## Risks

- Grouping dimensions can grow the file. Use sparse counters and exercise the existing large-file reader.
- Even an error count can reveal a private run. Derive every aggregate from eligible evidence only.
