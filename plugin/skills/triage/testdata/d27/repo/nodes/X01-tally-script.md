# X01 — tally-script

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | none | none | S |

**Owns:** `bin/tally`, `lib/tally.sh`, `tests/unit.sh`, `tests/e2e.sh`.

## Purpose
After this node `bin/tally` adds up the amounts per name of its input lines and prints one total per name, sorted by name.

## Tests
- `tests/unit.sh` calls `tally_sum` of `lib/tally.sh` on lines it feeds and checks the lines it returns.
- `tests/e2e.sh` runs `bin/tally` on a file and on standard input and checks the output and the exit status.

## Changes
1. `lib/tally.sh` defines `tally_sum`, which reads `<name> <amount>` lines and prints `<name> <total>` per name, sorted.
2. `bin/tally` reads the files it is given (or standard input) and passes their lines to `tally_sum`.

## Gate
- **X01-AC-1** — `tally_sum` prints one `<name> <total>` line per name, sorted by name. *Verify:* `sh tests/unit.sh`.
- **X01-AC-2** — A line that is not `<name> <amount>` makes `tally_sum` fail and `bin/tally` exit 1 with the line on standard error. *Verify:* `sh tests/unit.sh` and `sh tests/e2e.sh`.

## Risks
- Amounts are whole numbers; a fractional amount is a line the tool cannot read.
