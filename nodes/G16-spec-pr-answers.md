# G16 — spec-pr-answers

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | G01, G03, A11 | none | S |

**Owns:** in `scheduler/loop.sh`: in `start_update`, the release of a spec PR's answered question while the PR's unit
has a pending `FEEDBACK.md`; in `start_feedback`, the rendering of a spec PR's released answer into the feedback
prompt; their lines in the header comment; in `scheduler/unattended-feedback.md`, the answer line (or its
placeholder); `scheduler/loop-g16*.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #325

## Purpose
A spec PR's question is asked by its feedback session (`/noodlebot:triage --feedback <N>` or `/noodlebot:adopt
--feedback <N>`), which keeps `FEEDBACK.md` for the answered start (G03-AC-5). Its update (`--update <N>`, G01) runs in
the same unit folder `pr/<N>/`, and today an update that starts after the answer releases the answered question
into `answered/` although its prompt never mentions it; the feedback session that follows has to find the answer in
`answered/` by itself. After this node the run that consumes an answer is the run that receives it: an update leaves
the answered question in place, and the feedback session that follows releases it at its start, with the answer's
text and the question it answers in its prompt. An answered question with no pending feedback is released by the
update as before, and node PRs' update and feedback prompts do not change.

## Tests
- `scheduler/loop-g16.test.sh` (new; split as `scheduler/loop-g16-*.test.sh` if one file is over the budget), over G03's
  fixture `scheduler/testdata/lib/loop-g03.sh` and the shared helpers of `scheduler/testdata/lib/`, as
  `scheduler/loop-g03-question.test.sh` and `scheduler/loop-g03-update.test.sh` use them. Cases:
  - **An update before the answered feedback.** The bot's spec PR N has a pending `FEEDBACK.md` and a `QUESTION.md`
    with an `ANSWER.md` in `pr/<N>/`, and conflicts with `main`. The update session of N starts; its prompt
    (`pr/<N>/unattended.md`) holds none of the answer's text, `QUESTION.md` and `ANSWER.md` stay in `pr/<N>/` while it
    runs and after it ends with rc 0, `answered/` gets no copy of them, and the status log has no "released the
    owner's answer" line for PR #N from that start. Then the feedback session of N starts with the same
    `FEEDBACK.md`; at its start `QUESTION.md` and `ANSWER.md` move into `answered/<ts>-QUESTION.md` and
    `answered/<ts>-ANSWER.md` (one status-log line), and its prompt holds every line of the `ANSWER.md` verbatim (the
    test's answer has two lines and the characters `&`, `|` and `\`) and names the `answered/<ts>-QUESTION.md` it
    answers.
  - **No feedback pending.** Spec PR N has a `QUESTION.md` with an `ANSWER.md` in `pr/<N>/`, no `FEEDBACK.md`, and
    conflicts with `main`: the update's start releases them into `answered/` with its "released the owner's answer"
    line, as before.
  - **No answer to carry.** New owner feedback on a spec PR whose unit has no answered question starts a feedback
    session whose prompt holds no answer line and no leftover `@...@` placeholder.
  The file waits for each session and each file rather than sleeping, and stays under `TEST_FILE_BUDGET` (30 s).
- The existing `scheduler/loop-g01*.test.sh`, `scheduler/loop-g03*.test.sh`, `scheduler/loop-g06*.test.sh` and
  `scheduler/loop-a11.test.sh` cases pass unchanged.

## Changes
1. **An update leaves the feedback's answer in place.** `start_update` of a spec PR (no node ID) does not release a
   `QUESTION.md` with its `ANSWER.md` while the unit has a pending `FEEDBACK.md`: they stay in `pr/<N>/` for the
   feedback session. With no pending `FEEDBACK.md` it releases them as now. A node PR's update (`pr/<N>/node`)
   releases its own question as now. *G16-AC-1, G16-AC-3.*
2. **The feedback start carries the answer.** When `start_feedback` of a spec PR releases an answered question, the
   rendered prompt gets a line (or block) saying that the owner answered the run's earlier question, naming the
   released `answered/<ts>-QUESTION.md` and holding the released `ANSWER.md` text verbatim, as the answer to apply
   in this run. With no answer released the line is removed, so every other prompt renders as before. The template
   holds the line's placeholder, and every other line of it stays as it is. *G16-AC-2, G16-AC-4.*
3. **The header comment** of `scheduler/loop.sh` says that a spec PR's answered feedback question waits in `pr/<N>/`
   for the feedback session, which releases it. *G16-AC-1.*

## Gate
- **G16-AC-1** — When a bot's spec PR N that conflicts with `main` has a pending `FEEDBACK.md` and a `QUESTION.md` with an `ANSWER.md` in `pr/<N>/`, its update session's prompt holds none of the answer's text, `QUESTION.md` and `ANSWER.md` stay in `pr/<N>/` (none in `answered/`) while the update runs and after it ends with rc 0, and the status log has no "released the owner's answer" line for PR #N from that start. *Verify:* `bash scheduler/loop-g16.test.sh` (or the `scheduler/loop-g16-*.test.sh` it is split into).
- **G16-AC-2** — After that update ends, the feedback session of PR N starts with the same `FEEDBACK.md`; at its start `QUESTION.md` and `ANSWER.md` move into `answered/<ts>-QUESTION.md` and `answered/<ts>-ANSWER.md` with one status-log line, and its prompt holds every line of the `ANSWER.md` verbatim, `&`, `|` and `\` included, and names the `answered/<ts>-QUESTION.md` it answers. *Verify:* `bash scheduler/loop-g16.test.sh` (or the `scheduler/loop-g16-*.test.sh` it is split into).
- **G16-AC-3** — When a bot's spec PR that conflicts with `main` has a `QUESTION.md` with an `ANSWER.md` in `pr/<N>/` and no `FEEDBACK.md`, its update's start releases them into `answered/` with a "released the owner's answer" status-log line, as before. *Verify:* `bash scheduler/loop-g16.test.sh` (or the `scheduler/loop-g16-*.test.sh` it is split into).
- **G16-AC-4** — A spec PR's feedback session started with no answered question to release gets a prompt with no answer line and no leftover `@...@` placeholder, and the existing G01, G03, G06 and A11 loop cases pass unchanged. *Verify:* `bash scheduler/loop-g16.test.sh` (or the `scheduler/loop-g16-*.test.sh` it is split into); the `scheduler/loop-g01*.test.sh`, `scheduler/loop-g03*.test.sh`, `scheduler/loop-g06*.test.sh` and `scheduler/loop-a11.test.sh` cases in the PR's CI run.

## Risks
- The feedback session still waits for its turn after the update: the throttle, the triage's slot and `SCHED_MAX`
  can hold it for hours, as they held PR #317's on 2026-12-08. The answer now waits in `pr/<N>/` meanwhile, where
  `fb_blocked` does not hold the feedback (`ANSWER.md` exists).
- An update that ends without rc 0 twice writes `FAILED` in `pr/<N>/`, which also holds the feedback (G03-AC-4). The
  answered question then stays in `pr/<N>/` until the owner removes `FAILED`, instead of sitting in `answered/`.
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
