# attempt-stats fixtures (C04)

Ledgers for `scheduler/attempt_stats.test.sh`. The test copies `state/` to `<scratch>/data/state/`, `repos` to
`<scratch>/home/.config/noodlebot/repos`, and runs `attempt_stats.py` with `HOME`, `NOODLEBOT_DATA` and `TZ=XXX-2`
(a fixed zone, UTC+2, no daylight saving) set. The ledger of `owner/name` is `<root>/state/<name>/role-runs.jsonl`.
Listed repositories: `acme/widgets` and `acme/gears` (ledgers here), `acme/gadgets` (the test makes a directory at its
ledger path: unreadable, skipped) and `acme/ghost` (no ledger: no runs, no skip).

All expected figures below were worked out by hand from the lines of the two ledgers, not from any program's output.
Models: H = `claude-haiku-5-5`, S = `claude-sonnet-5-5`, O = `claude-opus-5-5`. A run's model is its `model` key (the
one that ran), not `model_asked`. Costs are multiples of 0.25 so the floats are exact; rates that are not exact (2/7
and the like) are compared with a tolerance of 1e-9.

## The JSON shape the test pins

`{"version": 1, "since": "YYYY-MM-DD", "until": "YYYY-MM-DD", "repos": ["owner/name", ...], "groups": [G, ...],
"skipped": {"ledgers": ["owner/name", ...], "lines": n}}`. A group G has `repo` (`owner/name` or `all`), `role`
(`tester`, `implementer`, `reviewer`) and `model` (a model id, `unknown`, or `all`), and by role:

- implementer: `outcomes` {outcome: count} (`unrecorded` included); `attempts` {"1".."4": {green, total, rate}} (total =
  attempts at that number with an outcome other than `unrecorded`; rate null when total is 0);
  `first_attempt_pass_rate` {green, total, rate} (= attempts "1"); `fail` {gate_failed, review_rejected, abandoned:
  {count, total, rate}} (total = all attempts with an outcome other than `unrecorded`); `slices` {count, reached_4:
  {count, rate}, stopped: {count, rate}} (over slices with a slice line, grouped by the model of the slice's first
  implementer attempt; reached 4 = an attempt numbered 4 or passed_at 4); `cost` {passed, mean_usd, known, unknown}
  (passed slices; mean over the known costs; unknown = passed slices with a null cost, left out).
- reviewer: `reviews` {count, request_changes, rate}, `model` = the implementer model reviewed (the implementer run of
  the same node, slice and attempt number); slice reviews only, `unrecorded` left out.
- tester: `runs` n, `outcomes` {...}.

`all` rows sum the counts of the rows they cover (a mean is the sum of known costs over the known count).
Rows exist only for repositories with runs in the range: none for `acme/gadgets` and `acme/ghost`.

## The ledgers

Range used below: `--since 2026-03-10 --until 2026-03-12`, local dates (UTC+2): a run `started` between
`2026-03-09T22:00:00Z` and `2026-03-12T21:59:59Z` is in. A slice counts in the range of its last run.

`acme/widgets` (`state/widgets/role-runs.jsonl`), slices by node and number:

| slice | model of attempt 1 | runs | slice line | in range? |
|---|---|---|---|---|
| N1 s1 (A) | H | tester red_ok; impl a1 green; reviewer a1 approve | passed at 1, cost 1.0 | yes |
| N1 s2 (B) | H | tester; impl a1 gate_failed, a2 green; reviewer a2 approve | passed at 2, cost 1.25 | yes |
| N2 s1 (C) | H | tester (local 03-09 23:30, out); impl a1 review_rejected (03-09T22:00Z = local 03-10 00:00, in), a2 gate_failed, a3 review_rejected, a4 green (O); reviewers a1 request_changes, a3 request_changes, a4 approve | passed at 4, cost 3.75 | yes |
| N2 s2 (D) | S | tester; impl a1 green with cost null; reviewer a1 approve at local 03-12 23:59:59 | passed at 1, cost null, runs_unknown 1 | yes |
| N3 s1 (E) | S | tester red_invalid; impl a1 review_rejected, a2 abandoned, a3 gate_failed; reviewer a1 request_changes | stopped, cost 1.75 | yes |
| N4 s1 | H | one implementer a1 `unrecorded`; plus a role-null `unrecorded` line | none | yes (the attempt) |
| N5 s1 | model null | impl a1 green | passed at 1, cost 0.25 | yes |
| N6 s1 | S (asked haiku) | impl a1 green; reviewer a1 approve | passed at 1, cost 0.75 | yes |
| N0 s1 (G) | H | impl a1 green; reviewer; at local 03-09 23:30-23:45 | passed at 1, cost 0.75 | no (before) |
| N0 s2 (G2) | H | impl a1 gate_failed 03-08 (out), a2 green 03-10 (in); reviewer a2 approve | passed at 2, cost 1.0 | yes (last run in) |
| N9 s1 | H | impl a1 gate_failed at 03-12T22:30Z = local 03-13 00:30 | none | no (after) |
| N9 s2 | S | impl a1 green at 03-13 | passed at 1, cost 0.5 | no (after) |

Two lines are skipped and counted: a truncated JSON line, and an implementer line of N8 whose `started` is null (it
cannot be placed in a range). So `skipped.lines` = 2 and `skipped.ledgers` = [`acme/gadgets`].

`acme/gears`: N1 s1 passes at 1 on H (tester red_ok S; impl a1 green H; reviewer a1 approve; cost 0.75, 03-11); N1 s2
has an implementer a1 `gate_failed` on S at 03-12 and no slice line.

## Expected figures, range 2026-03-10 to 2026-03-12

### acme/widgets, implementer H
- attempts (outcome not `unrecorded`): a1: A green, B gate_failed, C review_rejected = 1/3. a2: B green, C gate_failed,
  G2 green = 2/3. a3: C review_rejected = 0/1. a4: 0/0, rate null. first_attempt_pass_rate = 1/3.
- outcomes: green 3 (A a1, B a2, G2 a2), gate_failed 2, review_rejected 2, unrecorded 1 (N4). Attempts total 7.
- fail: gate_failed 2/7, review_rejected 2/7, abandoned 0/7.
- slices (A, B, C, G2): count 4, reached_4 1 (C) = 0.25, stopped 0 = 0.0.
- cost: passed 4, costs 1.0 + 1.25 + 3.75 + 1.0 = 7.0, known 4, unknown 0, mean 1.75.

### acme/widgets, implementer S
- attempts: a1: D green, N6 green, E review_rejected = 2/3. a2: E abandoned = 0/1. a3: E gate_failed = 0/1. a4 0/0.
- outcomes: green 2, review_rejected 1, abandoned 1, gate_failed 1. Attempts total 5. fail: 1/5 each.
- slices (D, E, N6): count 3, reached_4 0/3, stopped 1/3 (E, whose cost 1.75 is known but left out: not passed).
- cost: passed 2 (D, N6), known 1, unknown 1 (D), mean 0.75 (N6 alone).

### acme/widgets, implementer O and `unknown`
- O: a4 1/1 (C), a1 to a3 0/0, outcomes green 1; slices count 0 (no slice's first attempt ran on O).
- `unknown` (N5): a1 1/1, slices count 1, cost passed 1, known 1, mean 0.25.

### acme/widgets, implementer `all`
- a1: 1/3 + 2/3 + 1/1 = 4/7; a2: 2/3 + 0/1 = 2/4; a3 0/2; a4 1/1. Attempts total 7 + 5 + 1 + 1 = 14; fail
  gate_failed 3/14, review_rejected 3/14, abandoned 1/14. Slices 4 + 3 + 1 = 8, reached_4 1, stopped 1.
- cost: passed 7, known 6, unknown 1, mean (7.0 + 0.75 + 0.25) / 6 = 8/6.

### acme/widgets, reviewer (slice reviews, by implementer model reviewed)
- H: A, B, C a1, C a3, G2 = 5 reviews, request_changes 2 (C a1, C a3), rate 0.4.
- O (C a4): 1 review, 0 request_changes. S: D, E, N6 = 3, request_changes 1 (E), rate 1/3. `all`: 9, 3, 1/3.
- G's review (before the range) is out.

### acme/widgets, tester (model S)
- A, B, D, E in range (C's tester is local 03-09 23:30, out): runs 4, red_ok 3, red_invalid 1. `all` row the same.

### acme/gears (range 2026-03-10 to 2026-03-12)
- implementer H: a1 1/1, attempts total 1, fail 0/1 each, slices 1 (reached_4 0/1, stopped 0/1), cost passed 1, known
  1, mean 0.75. Implementer S: a1 0/1, fail gate_failed 1/1, slices count 0 (no slice line: counts in attempts only).
- reviewer H: 1 review, 0 request_changes. tester S: 1 run, red_ok 1.
- implementer `all` model: a1 1/2.

### repo `all`
- implementer H: a1 (1+1)/(3+1) = 2/4; attempts total 8, gate_failed 2/8; slices 5; cost passed 5, known 5, mean
  (7.0 + 0.75) / 5 = 1.55. reviewer H: 6 reviews, 2 request_changes. Implementer `all` model: a1 5/9.

## Other ranges
- `--since 2026-03-11 --until 2026-03-11` (local 03-11 only), acme/widgets: implementer S: a1 1/2 (N6 green, E
  review_rejected), a2 0/1, a3 0/1, attempts total 4, fail 1/4 each reason; slices 2 (E, N6), stopped 1/2; cost passed
  1, known 1, mean 0.75. Implementer H: only the `unrecorded` N4 line, so a1 total 0 (C's a1 at local 03-10 00:00 is
  out). Reviewer S: 2 reviews, 1 request_changes. Tester S: 1 run, red_invalid 1.
- `--since 2026-03-13` (until defaults to today): acme/widgets implementer H a1 0/1 (N9 s1 gate_failed, local 03-13
  00:30), slices 0; implementer S a1 1/1 (N9 s2), slices count 1, cost mean 0.5. `until` is today's local date.
- `--repo acme/gears --since 2026-03-10 --until 2026-03-12`: `repos` = [`acme/gears`], no group of another repository,
  its `all` row = its own rows (implementer H a1 1/1), `skipped` = {ledgers [], lines 0} (the other ledgers are not read).

## Variant ledger (`variant/widgets-cost0.jsonl`)
The same as `state/widgets/role-runs.jsonl` but N2 s2 (D) has `cost_usd` 0 on its implementer run and on its slice
line, `runs_unknown` 0. D's cost is then known, 0: implementer S in widgets has passed 2, known 2, unknown 0, mean
(0 + 0.75) / 2 = 0.375 (not 0.75); implementer H unchanged (mean 1.75, known 4); `all`: known 7, unknown 0, mean
8.0 / 7.

## Default range
The test writes ledgers of its own at run time with dates relative to today (the real clock): runs 5 and 3 days ago
(in), 8 and 10 days ago (out). Without options the command prints a table of the last 7 days: `--until` today, `--since`
today minus 6 days, local dates.
