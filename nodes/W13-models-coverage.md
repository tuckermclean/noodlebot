# W13 — models-coverage

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W12 | none | M |

**Owns:** Models & attempts in `site/views.js`, `site/app.js`, `site/style.css`, `site/test/ladder.test.mjs`, `scheduler/site-w13.test.sh`, its fixture and Makefile entry, and the reconciliation procedure in README.md.
**Resolves:** #296

## Purpose

Make the full attempt history and gaps visible at #/models and give the operator a repeatable comparison with the deployed page.

## Tests

- DOM fixtures exercise filters, old and partial files, missing counters, dangerous strings, stale observations and mobile layout via the existing site runner.
- One offline integration case starts with saved role evidence, runs C07 fill, C09 and W12 build and renders the result with the real view. Use local fakes and fixed time. Retain W07 and the other site tests.

## Changes

1. Display roles, models, pools and totals with counts and denominators for every observed attempt through five and beyond, difficult fallback, passes, failure reasons, provider refusals, retries, reviewer results and change requests by reviewed model. Show slice reach, stops and known completed costs with exclusions. Sum counts before division. Preserve repo and inclusive day filters and URL state. *W13-AC-1.*
2. Distinguish absent data, covered ranges with no attempts, measured zero passes and unavailable figures. Show the latest evidenced day, warn when it predates the selected end or the published interval is behind today, and flag incomplete evidence even with a fresh heartbeat. Clearly identify legacy coverage and preserve other views. *W13-AC-2.*
3. Compare rendered counts to hand totals and the command for identical dates and public repositories. Document the post-deployment comparison using the same publication snapshot and local time boundary. After deployment provide the owner with sanitized real aggregate comparisons for issue #296 through the authorized reporting channel, including remaining gaps and discrepancies. If deployment or access is pending at review, record the offline result and outstanding owner check, with the live comparison due after rollout. *W13-AC-3.*

## Gate

- **W13-AC-1** — An unequal-volume fixture gives the exact weighted totals for all and filtered ranges after reload, with fifth, higher and difficult attempts separately visible. Long labels remain readable on a phone and hostile values render as inert text *Verify:* sh site/site.test.sh.
- **W13-AC-2** — Missing, old, empty, stale, reviewer-only, unmatched and partially priced fixtures have distinct appropriate messages or unknown markers. A measured zero over positive attempts shows 0%. A zero denominator shows a dash *Verify:* sh site/site.test.sh.
- **W13-AC-3** — Saved mixed Claude and Codex evidence through rendered counters agrees for launches, judged attempts, retries, verdicts, completed slices and costs, excluding foreign and private rows. The PR records the fixture totals and the deployment verification status *Verify:* sh scheduler/site-w13.test.sh and reviewer inspection of the comparison record.

## Risks

- Publication can move during comparison. Record the public data window and repeat on a stable snapshot. Use existing permissions and saved evidence only.
