# D30 — report-t04-clock

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T04, D03 | none | S |

**Owns:** `scheduler/report-t04.test.sh`, an added line only (the `TZ=UTC` export of Change 1; no existing line of the
file changes); `scheduler/report-d30.test.sh` (new) and its line in the `Makefile`'s `TESTS`; the record of the sweep in
the node's PR. The shared fixtures under `scheduler/testdata/lib/` and every other `scheduler/report*.test.sh` stay
unchanged.
**Resolves:** #298

## Purpose
After this node `scheduler/report-t04.test.sh` passes in any time zone at any hour. At `main` 68b9841 it fails 9
checks whenever the machine's local date differs from the UTC date (a US Pacific clock in the evening, UTC+14 for most
of the day): `sh scheduler/report-t04.test.sh` under `TZ=Pacific/Kiritimati` fails 9 checks, the first being
`FAIL: T04-AC-4 setup: the Usage section of the base's readings is found`, and `TZ=UTC` passes (CI runs in UTC).
Issue #298 and its comments record it blocking S21's PR #371 update (2026-12-11 02:24Z, PST, 9 FAIL) and T08's PR #358
update (2026-12-11 04:28Z), each stopped at the local quick gate.

The cause is two clocks in one file. `ustatus_init` (`scheduler/testdata/lib/report-units.sh`) runs `report.py` on the
shell's own zone, so the status issue it makes is titled `noodlebot log <local date>`; `body()` in the test runs
`report.py` under `env TZ=UTC`, which takes today as the UTC date, opens (or finds) the log issue of that date and
edits it, and the test then reads `db['issues'][$ustatus]['body']`, the older issue's body, which has no Usage section.
The fix gives both one clock: the file exports `TZ=UTC` before it sources the fixture, so `ustatus_init` and every run
of the file are dated in UTC. The issue asks to check the other `report*.test.sh` files for the same gap. Running all
29 files of `scheduler/report*.test.sh` at `main` 68b9841 on 2026-12-11 13:52Z under `TZ=Pacific/Kiritimati` (local date
2026-12-12, one day ahead of UTC) gives 0 FAIL in 28 of them; the 29th is `report-t04.test.sh`. The other files that
run `report.py` under `TZ=UTC` (`report-log`, `report-review`, `report-rollover`, `report-w05`, `report-u04`'s fixed
runs) pin the date of every run with `NOODLEBOT_NOW`, and those that use `ustatus_init` export `TZ=UTC` for the whole
file or run on the local zone throughout, so no other file has the gap at that clock. The node records the sweep at its
head so that the zone on the other side of UTC (the evening case) is covered too.

## Tests
- `scheduler/report-d30.test.sh` (new, added to the `Makefile`'s `TESTS`): a unit-level case that runs `sh
  scheduler/report-t04.test.sh` (the file, with no change to how it runs) under each of four zones, `America/Los_Angeles`,
  `Pacific/Kiritimati`, `Etc/GMT-14` (UTC+14) and `Etc/GMT+12` (UTC−12), and expects each run to print no `FAIL:` line
  and to exit 0. It also runs the file under `TZ=UTC` as the reference. Its precondition check is that, at the moment of
  the run, at least one of the four zones has a local date different from the UTC date (`date +%F` under that `TZ`
  against `TZ=UTC date +%F`): `Etc/GMT-14` differs from UTC for UTC hours 10 to 23 and `Etc/GMT+12` for UTC hours 0 to
  11, so one of them always does, and the case is RED at the base at any hour. The test takes each zone's date before and after its runs, counts a run as valid only when the two agree (else it runs
  the file once more), and names the zone it relies on; it adds no sleep, no harness and no fake of its own (the file it runs
  has them). The runs take about 1.5 s each.
- `scheduler/report-t04.test.sh` itself: at the head every `PASS:` line it printed at the base under `TZ=UTC` is the
  same `PASS:` line (no check, name or expected value changes).
- The recorded sweep of Change 2: every `scheduler/report*.test.sh` under `Etc/GMT-14` and under `Etc/GMT+12`, at the
  node's base and at its head. This is the node's only check of the other files; it adds no test.

## Changes
1. **One clock for the file.** `scheduler/report-t04.test.sh` gets one line, `TZ=UTC; export TZ` with a comment saying
   why (the status issue the fixture makes and the one `report.py` writes are the log issue of one date; `report.py`
   dates its runs from the zone it runs in, so the fixture and every run use UTC), before the line that sources
   `testdata/lib/report-units.sh` and calls `ustatus_init`. No existing line of the file changes: the `env TZ=UTC` of
   `body()` stays, and so do the checks, the expected sections and their names. The added line is not a changed
   frozen line (it adds no case and changes no check); the PR says so and lists the one added line. *D30-AC-1.*
2. **Sweep the other files.** Run every `scheduler/report*.test.sh` once under `TZ=Etc/GMT-14` and once under
   `TZ=Etc/GMT+12`, at the node's base and at its head, with the runs bounded as the repository's `AGENTS.md` asks (one
   file at a time, or the quick gate's own worker count). The PR lists, per file and zone, the number of `FAIL:`
   lines at the base and at the head. A file other than `report-t04.test.sh` with a `FAIL:` at the base in one of the
   two zones, whose cause is the clock (the date of an issue the fixture made against one `report.py` wrote), is fixed the
   same way if one added line does it; if it needs a changed or removed line of a frozen test or fixture, the node
   stops with a question to the owner for that file (QUESTION.md) and does not change it. A file that fails in the sweep
   at the base for another cause is listed, not fixed (it is not this node's). If no other file fails, that record is
   the answer to the issue's question. *D30-AC-2.*
3. **Show it holds.** The quick gate (`scheduler/report-d30.test.sh` and `scheduler/report-t04.test.sh`) passes in the
   local zone and under `TZ=UTC`; CI passes on the PR. *D30-AC-3.*

## Gate
- **D30-AC-1** — `scheduler/report-t04.test.sh` gives the fixture's status issue and `report.py` one clock: it exports `TZ=UTC` before sourcing the fixture, so under each of `America/Los_Angeles`, `Pacific/Kiritimati`, `Etc/GMT-14` and `Etc/GMT+12` (and under `TZ=UTC`) it prints no `FAIL:` line and exits 0, at any hour; the change adds that one line (and its comment) and changes, removes or renames no existing line; every `PASS:` line of the file in a base run under `TZ=UTC` is the same `PASS:` line at the head. *Verify:* `sh scheduler/report-d30.test.sh`, which runs the file under those four zones and `TZ=UTC` and fails at the base (the zone whose local date differs from the UTC date gives 9 `FAIL:` lines there), passes at the head, plus the diff of `scheduler/report-t04.test.sh` and the sorted `PASS:` lines of a base run and a head run, recorded in the PR.
- **D30-AC-2** — The sweep of every `scheduler/report*.test.sh` under `Etc/GMT-14` and under `Etc/GMT+12`, at the base and at the head, is recorded in the PR with its per-file, per-zone `FAIL:` counts, and at the head every file passes in both zones, or each file that does not has its cause named in the PR (a question put to the owner for a frozen line, or a failure unrelated to the clock that the base run has too); no file outside **Owns** changes. *Verify:* the recorded runs under `out/node/D30/` at the base and at the head with their counts in the PR, and `git diff <base>..HEAD --stat` showing only the files **Owns** names, checked by the fresh reviewer.
- **D30-AC-3** — The quick gate (`scheduler/report-d30.test.sh` and `scheduler/report-t04.test.sh`) passes at the head in the local zone and under `TZ=UTC`, and CI passes on the PR. *Verify:* the quick gate's output and the CI run URL, in the PR.

## Risks
- `Etc/GMT-14` and `Etc/GMT+12` are POSIX-sign zones (the sign is inverted: `Etc/GMT-14` is UTC+14); they and the two
  named zones need the system's tz database, which CI's runner and this machine have. A runner without it reads an
  unknown `TZ` as UTC, the zones' dates then equal UTC's, the test's precondition (one zone with a different date)
  fails visibly and the test says the zone data is missing rather than passing.
- A run that straddles midnight in a zone changes its date during the file's 1.5 s; the test takes each zone's date
  before and after its runs and counts a run as valid only when the two agree, else it runs the file once more.
- The sweep exports no `NOODLEBOT_NOW`, so a case that waits for the real clock to move between runs behaves as in CI;
  a file that fails the sweep at the base for that reason is listed and not fixed (Change 2).
- Exporting `TZ=UTC` for the whole of `report-t04.test.sh` also sets the zone of its `awk`/`sed`/`date` helpers; the
  file calls none of them with a date, and the head's `PASS:` lines equal the base's (D30-AC-1) confirm it.
