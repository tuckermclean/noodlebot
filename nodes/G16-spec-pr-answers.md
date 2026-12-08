# G16 — spec-pr-answers

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | G01, G03, A11 | none | S |

**Owns:** in `scheduler/loop.sh`, in `start_feedback`, the rendering of a spec PR's released answer into the feedback
prompt; in `scheduler/unattended-feedback.md`, the answer line (or its placeholder); `scheduler/loop-g16*.test.sh` (new)
and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #325

## Purpose
A spec PR's question is asked by its feedback session (`/noodlebot:triage --feedback <N>` or `/noodlebot:adopt
--feedback <N>`), which keeps `FEEDBACK.md` for the answered start (G03-AC-5). That start releases the answered
question into `answered/`, but its prompt only points at `answered/`: the session has to find the answer there by
itself. After this node the feedback session that releases an answer receives it: its prompt holds the answer's text
and names the question it answers. A feedback session with no answer to release, and node PRs' feedback prompts, do
not change.

## Tests
- `scheduler/loop-g16.test.sh` (new; split as `scheduler/loop-g16-*.test.sh` if one file is over the budget), over G03's
  fixture `scheduler/testdata/lib/loop-g03.sh` and the shared helpers of `scheduler/testdata/lib/`, as
  `scheduler/loop-g03-question.test.sh` uses them. Cases:
  - **An answered feedback question.** The bot's spec PR N needs no update (no conflict with `main`, no ID clash) and
    has a pending `FEEDBACK.md` and a `QUESTION.md` with an `ANSWER.md` in `pr/<N>/`. The feedback session of N starts
    with that `FEEDBACK.md`; at its start `QUESTION.md` and `ANSWER.md` move into `answered/<ts>-QUESTION.md` and
    `answered/<ts>-ANSWER.md` (one status-log line), and its prompt (`pr/<N>/unattended.md`) holds every line of the
    `ANSWER.md` verbatim (the test's answer has two lines and the characters `&`, `|` and `\`) and names the
    `answered/<ts>-QUESTION.md` it answers.
  - **No answer to carry.** New owner feedback on a spec PR whose unit has no answered question starts a feedback
    session whose prompt holds no answer line and no leftover `@...@` placeholder.
  The file waits for each session and each file rather than sleeping, and stays under `TEST_FILE_BUDGET` (30 s).
- The existing `scheduler/loop-g01*.test.sh`, `scheduler/loop-g03*.test.sh`, `scheduler/loop-g06*.test.sh` and
  `scheduler/loop-a11.test.sh` cases pass unchanged.

## Changes
1. **The feedback start carries the answer.** When `start_feedback` of a spec PR releases an answered question, the
   rendered prompt gets a line (or block) saying that the owner answered the run's earlier question, naming the
   released `answered/<ts>-QUESTION.md` and holding the released `ANSWER.md` text verbatim, as the answer to apply
   in this run. With no answer released the line is removed, so every other prompt renders as before. The template
   holds the line's placeholder, and every other line of it stays as it is. *G16-AC-1, G16-AC-2.*

## Gate
- **G16-AC-1** — When a bot's spec PR N has a `QUESTION.md` with an `ANSWER.md` in `pr/<N>/` and its feedback session starts, the start moves them into `answered/<ts>-QUESTION.md` and `answered/<ts>-ANSWER.md` with one status-log line, and the session's prompt holds every line of the `ANSWER.md` verbatim, `&`, `|` and `\` included, and names the `answered/<ts>-QUESTION.md` it answers. *Verify:* `bash scheduler/loop-g16.test.sh` (or the `scheduler/loop-g16-*.test.sh` it is split into).
- **G16-AC-2** — A spec PR's feedback session started with no answered question to release gets a prompt with no answer line and no leftover `@...@` placeholder, and the existing G01, G03, G06 and A11 loop cases pass unchanged. *Verify:* `bash scheduler/loop-g16.test.sh` (or the `scheduler/loop-g16-*.test.sh` it is split into); the `scheduler/loop-g01*.test.sh`, `scheduler/loop-g03*.test.sh`, `scheduler/loop-g06*.test.sh` and `scheduler/loop-a11.test.sh` cases in the PR's CI run.

## Risks
- Until G17 (issue #329) lands, an update can still release an answer without applying it (issue #325): a spec PR
  that conflicts with `main` or has an ID clash gets its update first, the update's start moves the answered question
  into `answered/`, and the feedback session that follows has no answer to release, so its prompt carries none and
  the session finds the answer in `answered/` as today. G17 closes that path: a spec PR with feedback or an answered
  question gets only its feedback session, never an update.
- The feedback session still waits for its turn: the throttle, the triage's slot and `SCHED_MAX` can hold it for
  hours, as they held PR #317's on 2026-12-08. The answer waits in `pr/<N>/` meanwhile, where `fb_blocked` does not
  hold the feedback (`ANSWER.md` exists).
- The answer is the owner's comment text. Rendered through `sed`, a `&`, `|` or `\` in it could be mangled or break
  the substitution, and a token such as `@N@` in it is replaced by the later expressions of the same `sed` call; the
  test pins the first three, and the implementer renders the text so that none of the template's placeholders apply
  to it (a separate step, or a file the prompt names alongside the quoted text).
- A node PR's feedback start also releases its node's answer (`node/<ID>/`), with the same template. This node does
  not change that prompt; if it should carry the answer too, that is a separate change.
- `scheduler/loop.sh` is executed by running loops: it is replaced by a rename, never edited in place (SPEC §1.6).
  The new test files reuse fixtures the frozen loop fixtures already copy, so no copy line is added.
- Loop cases cost 10–25 s each; the tester measures the file against the 30 s budget at RED and splits it into
  `scheduler/loop-g16-*.test.sh` files if needed.
