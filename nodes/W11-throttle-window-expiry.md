# W11 — throttle-window-expiry

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | P01, T06, W01, W06 | none | M |

**Owns:** five-hour sampling in `scheduler/usage.py`, the throttle output in `scheduler/site.py` and `scheduler/api.py`, the corresponding fields in `scheduler/site-schema.json` and `scheduler/api-schema/v1/throttle.json`, the throttle view in `site/views.js`, and the focused usage, site, API and browser-view tests and fixtures.
**Resolves:** #428

## Purpose

The throttle page and `GET /v1/throttle` report current utilization only while a usage window is active. Each displayed window shows when its last reading was observed, including after its reset. The five-hour chart shows samples for the current window, and scheduler admission continues to use its existing hold policy.

## Tests

- `scheduler/usage.test.sh` uses `--now` before, exactly at and after a five-hour reset. It checks sampling, a subsequent fresh reading and the existing hold results.
- `scheduler/site.test.sh` builds `throttle.json` with its existing `--now` clock. Its fixtures cover current and expired windows, a recently rewritten ledger with older observations, and previously recorded post-reset samples.
- `scheduler/api-sessions.test.sh` exercises the throttle route against a controlled request clock. It checks the window fields and schema for current, expired and missing readings, including a current 0% reading.
- `site/test/views.test.mjs` renders current and expired snapshots with a controlled page clock, including a snapshot fetched before reset and rendered again at reset.
- The API and site fixtures include legacy readings without an observation timestamp. Any frozen test changes required by the new field or clock follow the node skill's approval step.

## Changes

1. Append five-hour samples only while the selected window's reset is in the future. Retain the observation and reset in the ledger when the window expires so readers can report when quota was last seen. Keep the existing admission rules and active-window sampling, including the window's history bounds. *W11-AC-1.*
2. Evaluate each window at the site build time or API request time. Keep the recorded reset and observation as metadata. Represent expired utilization and provider status as JSON null, and use null for utilization when the API has no reading. Expose each window's `observed_at` as epoch seconds or null. Report the five-hour projection only while its window is current and the projection is available. Publish history only for the active five-hour window and exclude samples timestamped at or after that window's reset. Describe the fields in both schemas. *W11-AC-2, W11-AC-3.*

   The owner approves making `utilization`, `status` and `projected_5h` nullable in place in `GET /v1/throttle` and its v1 schema. This exception to [P01 change 8](P01-api.md#changes) applies only to making these three fields nullable in W11. All other breaking schema changes require `/v2/` under that rule.

3. Render an expired window as “Unknown” with its last observation time when available. Display observation times for current windows too, alongside the existing percentage, meter, reset and status. Evaluate the reset against the page clock so the current reading and five-hour chart disappear at reset even if the browser is still using the last snapshot. *W11-AC-4.*

## Gate

- **W11-AC-1** — At and after the five-hour reset, repeated updates append no samples for that window and retain its last observation and reset. A fresh window resumes current-window sampling. The sampler change preserves the existing hold results for both expired and current fixtures. *Verify:* `sh scheduler/usage.test.sh`.
- **W11-AC-2** — At build time an expired entry in `throttle.json` has null utilization and provider status and retains its own observation and reset time, even when the ledger was just updated. A current entry retains its utilization, status and reset and carries its observation. Published history contains only pre-reset samples of the active five-hour window and is empty when that window expires. A missing legacy observation is null. *Verify:* `sh scheduler/site.test.sh`.
- **W11-AC-3** — At request time `GET /v1/throttle` represents expired and missing utilization as null and a measured 0% as zero. An expired entry keeps its observation and reset time with null provider status. A reading with no recorded observation has null `observed_at`. The five-hour projection is null when its window has expired or has no reading. Responses retain `"version": 1` and validate against the updated v1 throttle schema. Current values and the recorded hold and reason retain their meaning. *Verify:* `sh scheduler/api-sessions.test.sh`.
- **W11-AC-4** — At the reset boundary the throttle page shows “Unknown” and the last observation time for the expired window, with no utilization meter, old provider status or active reset countdown. The current history chart is cleared when the five-hour window expires, including for a cached snapshot that was current when fetched. A still-current window keeps its percentage, meter, reset and status and shows its observation time if known. *Verify:* `sh site/site.test.sh` covers the view tests.

## Risks

- A recent ledger update can contain old readings. Only per-window observation times identify when those readings were taken.
- API clients that assume utilization and projections are numbers need to handle null. The bundled `nbctl` already accepts null in both fields.
- Cached snapshots can outlive a reset. Publication and rendering use their own clocks so a successful build alone cannot keep a stale snapshot current.
