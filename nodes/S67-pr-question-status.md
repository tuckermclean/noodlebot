# S67 — pr-question-status

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | M01, G06 | none | S |

**Owns:** the `pr/<N>/` rows of the "waiting on you" list in `scheduler/loops.sh status` and `scheduler/status.sh`; `scheduler/loops-s67.test.sh` (new) and its line in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
Every open question is listed. A question a PR update or a PR feedback session wrote (`pr/<N>/QUESTION.md`) shows in `loops.sh status` and `status.sh`, as a node's or a triage's does.

## Tests
- `scheduler/loops-s67.test.sh` (new): both commands on scratch state folders holding `pr/<N>/` units with a question, an answered question, `FAILED`, and none of these.

## Changes
1. Both commands read `state/<name>/pr/*/` with the markers they already read for the other units, naming each `PR #<N>`. *S67-AC-1.*

## Gate
- **S67-AC-1** — With `pr/7/QUESTION.md`, `loops.sh status` and `status.sh` list `PR #7 QUESTION`; with `ANSWER.md` too they list `PR #7 answered`; with `FAILED`, `PR #7 FAILED`; a `pr/<N>/` folder with no marker adds no row, and the rows of node, triage and adoption units are as before. *Verify:* `sh scheduler/loops-s67.test.sh`.

## Risks
- `loops.sh` and `status.sh` may be running: each is replaced by a rename.
- Frozen tests count the status line with no `pr/` unit; a loop with none must print the same line.
