# T08 — monthly-budget

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T06 | C06, S51, W08 | M |

**Owns:** in `scheduler/capacity.py`, the monthly budget (reading `~/.config/noodlebot/budget`, the month's spend kept
per calendar month in UTC in `capacities.json`, and the admission check across every metered profile); in
`scheduler/report.py`, the monthly budget line of the Usage section; in `scheduler/status.sh`, the same line; in
`README.md`, the budget file and its key in the Tuning table; `scheduler/capacity-t08.test.sh` (new), `scheduler/capacity-t08-month.test.sh` (new),
`scheduler/report-t08.test.sh` (new), `scheduler/status-t08.test.sh` (new), `scheduler/readme-t08.test.sh` (new) and
their lines in the `Makefile`'s `TESTS`.
**Resolves:** #345

## Purpose
After this node the owner sets one monthly inference budget for the whole machine, across every metered pool, in
`~/.config/noodlebot/budget`. T06 admits no metered session whose reservation would take the month's metered spend past
it, on top of each profile's own `SPEND_LIMIT_USD`, and the status issue and `status.sh` show the month's spend against
it next to each profile's. A new month starts from zero by itself. Subscription pools are not counted. Setting or
raising the budget is the owner's edit alone. Without the file nothing changes.

## Tests
- `scheduler/capacity-t08.test.sh` (new), with a fixed clock (`NOODLEBOT_NOW`) and a scratch runtime root: two metered
  profiles and one subscription profile; with `MONTHLY_USD=10` the month's spend sums settled, unknown and reserved
  across both metered profiles, a selection whose reservation would pass 10 is refused with the reason `monthly
  budget`, the subscription profile is selected regardless, and a profile under its own `SPEND_LIMIT_USD` is still
  refused by the month; a result settled in the month counts in it; at the first second of the next UTC month the spend
  is 0 and the selection succeeds; an unreadable budget file, a non-number or a negative value refuses every metered
  selection with one status-log line (fail closed), and no file admits as T06 does.
- `scheduler/report-t08.test.sh` (new): the Usage section's monthly line (month, spend, budget, what remains) and no
  line without the file.
- `scheduler/status-t08.test.sh` (new): `status.sh`'s monthly line, and none without the file.
- `scheduler/readme-t08.test.sh` (new): the Tuning row of `MONTHLY_USD` and the sentence that only the owner sets it.
- The existing `scheduler/capacity.test.sh`, `scheduler/report-t06.test.sh` and `scheduler/status-t06.test.sh`,
  unchanged, at the node's base and head: every `PASS:` line the same.

## Changes
1. **The budget file.** `~/.config/noodlebot/budget` holds `MONTHLY_USD=<non-negative number>`, read by `capacity.py`
   at each selection. No setting, command or session writes it; the scheduler never raises or lowers it. *T08-AC-1.*
2. **The month's spend.** `capacities.json` keeps, per calendar month in UTC (`YYYY-MM`), the settled and unknown
   charges T06 records, by the time of each charge; the month's spend is that month's settled and unknown across every
   metered profile, plus the reservations held now. A new month starts at 0 with nothing to reset. *T08-AC-2.*
3. **Admission.** A metered selection is refused, with the reason `monthly budget`, when the month's spend plus its new
   reservation would pass `MONTHLY_USD`, whatever the profile's own limit allows; a subscription (non-metered) profile
   is not affected. As in T06, this bounds admissions, not what a running session spends. An unreadable or invalid
   budget file refuses every metered selection with one status-log line until it is fixed; no file admits as T06 does.
   *T08-AC-1, T08-AC-3.*
4. **Visibility (`scheduler/report.py`, `scheduler/status.sh`).** With the file, the Usage section and `status.sh` show
   one line: the month, its metered spend (settled, unknown, reserved), the budget and what remains, above the
   per-profile lines. *T08-AC-4.*
5. **The README (`README.md`).** The Tuning table's `MONTHLY_USD` row and the budget file, with the sentence that only
   the owner sets or raises it. *T08-AC-5.*

## Gate
- **T08-AC-1** — With `MONTHLY_USD` set, a metered selection whose reservation would take the month's spend across every metered profile past it is refused with `monthly budget`, even under its own `SPEND_LIMIT_USD`, and a subscription profile is still selected; no file admits as T06 does; an unreadable or invalid file refuses every metered selection with one status-log line. *Verify:* `sh scheduler/capacity-t08.test.sh`.
- **T08-AC-2** — The month's spend counts settled and unknown charges by their UTC month plus the current reservations, and at the first second of the next UTC month it is 0 and the selection succeeds with no owner action. *Verify:* `sh scheduler/capacity-t08.test.sh` and `sh scheduler/capacity-t08-month.test.sh`.
- **T08-AC-3** — A session already running when the budget is reached is not stopped and its actual cost is settled into the month. *Verify:* `sh scheduler/capacity-t08.test.sh`.
- **T08-AC-4** — The status issue's Usage section and `status.sh` show the month, its metered spend, the budget and what remains with the file, and no such line without it. *Verify:* `sh scheduler/report-t08.test.sh` and `sh scheduler/status-t08.test.sh`.
- **T08-AC-5** — The README's Tuning table has `MONTHLY_USD` and says only the owner sets or raises it. *Verify:* `sh scheduler/readme-t08.test.sh`.

## Risks
- Reported costs settle late; a month's spend can pass the budget by what the sessions running at that moment spend.
- A charge is dated when T06 records it, so a session that runs over midnight at a month's end is counted in the
  month it ends in.
- A fail-closed budget file stops all metered work; subscription pools carry on.
