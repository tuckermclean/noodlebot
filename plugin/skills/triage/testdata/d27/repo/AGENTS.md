# AGENTS.md

Guidance for sessions working in this repository. The design is in `SPEC.md`.

## Building a node
- **Spec checker:** `python3 -I plugin/skills/node/check-regime.py` (PROBLEMS 0).
- **Tests:** the unit tests are `tests/unit.sh`, which source `lib/tally.sh` and call its functions. The one
  end-to-end test is `tests/e2e.sh`, which runs `bin/tally` on files and on standard input. Run both with `sh`; each
  prints `PASS` or `FAIL` lines and exits non-zero on a failure. A new function gets a case in `tests/unit.sh`.
- **Porting rules:** none.
