# S29 — codex-roles

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S25 | none | M |

**Owns:** the recorded run's command and record, kept in the PR; the real Codex output it records, under
`scheduler/testdata/harness/codex/real/` (new), and its cases in `scheduler/harness-s29.test.sh` (new) and its line in
the `Makefile`'s `TESTS`; in `scheduler/harnesses/codex.py`, the value of the `roles` capability and any translation fix
the recorded output needs; the "Roles and session kinds under Codex" section of `scheduler/harnesses/README.md` (new)
and the matching line of the README's harness part; if the record shows an issue triage cannot complete under Codex,
a `skills` capability (off for Codex, on for the others) and the loop's check that starts no skill session under a
harness without it, in `scheduler/harness.py`, `scheduler/loop.sh` and the fake harness, with its case in
`scheduler/harness-s29.test.sh`.
**Resolves:** #344

## Purpose
After this node what runs under Codex is shown, not assumed. Node builds rely on Claude Code features: the role
subagents (tester, implementer, reviewer), a model and effort per dispatch, hooks (the tester budget) and plugin skills.
One recorded unattended run of a small real node (or a slice of one) and one issue triage under the Codex backend, on
the owner's ChatGPT login and a scratch repository, decides which roles and session kinds work there. The harness README
and the README state the result per role and per session kind, and the Codex backend's capabilities follow it: where a
role cannot run under Codex, the kinds that need it are not started there, rather than the role's rules being weakened.
TDD, frozen tests, role separation and independent review stay as they are.

## Tests
- The record in the PR (Changes 1).
- `scheduler/harness-s29.test.sh` (new): the real output the run recorded translates into S08's events with no
  `garbled` event and the same event types S25's fixtures give for the same situations; the Codex backend's
  capabilities are the ones the harness README's new section states; the section names each role (tester, implementer,
  reviewer, the resolution review) and each session kind (issue triage, node build and follow-up, node-PR update and
  feedback, spec- and adoption-PR update and feedback, adoption mapping, pickup) with "runs under Codex" or "not under
  Codex" and the reason.
- When change 3's `skills` capability is added: one case in `scheduler/harness-s29.test.sh` that the loop's check holds
  an issue triage under a fake harness configured without it, with one status-log line.

## Changes
1. **The recorded run.** One unattended session of a small real node (or one slice of it) with the node skill, and one
   issue triage, each started through `run-session.sh` under the Codex backend on the owner's ChatGPT login, on a scratch
   repository under the graph regime. The record names Codex's version and model, the commands, the session logs, and
   for each role whether it ran as a separate agent with its own context, whether the dispatch's model and effort took
   effect, whether the tester budget hook ran and whether the plugin skills loaded; the RED and GREEN commits, if any;
   the PR or comment each produced; and the outcome. When Codex or the owner's login is not available on the machine,
   the node asks the owner in `QUESTION.md`, the answer is the record, and the capabilities stay as S25 set them.
   *S29-AC-1.*
2. **Roles follow the record.** The Codex backend's `roles` capability is turned on only if the record shows the
   tester, the implementer and the reviewer each ran as a separate agent dispatched by the node skill, with the verified
   RED before GREEN, the frozen test lines and the independent review intact; otherwise it stays off and S25's roles
   check keeps role-dispatching kinds off under Codex. No skill, agent definition or role rule is changed to make a role
   fit Codex. *S29-AC-2, S29-AC-4.*
3. **Triage follows the record.** If the issue triage did not complete under Codex, a `skills` capability is added (off
   for Codex, on for Claude Code and the fake harness) and the loop starts no skill session (a triage or an adoption
   session) under a harness without it, with one status-log line per loop start; if it completed, nothing is added.
   *S29-AC-2.*
4. **Translation fixes.** A difference the real output shows from S25's fixtures is fixed test-first: the real output is
   added under `scheduler/testdata/harness/codex/real/` with its cases, and S25's fixtures and cases are left as they
   are. *S29-AC-3.*
5. **The statement.** The harness README gains "Roles and session kinds under Codex", one line per role and per session
   kind with "runs under Codex" or "not under Codex" and why, from the record; the README's harness line points to it.
   *S29-AC-2.*

## Gate
- **S29-AC-1** — The PR carries a recorded unattended run, through `run-session.sh` under the Codex backend on the owner's ChatGPT login and a scratch repository, of one small real node (or a slice of one) and one issue triage, naming Codex's version and model, the commands, the session logs, for each role whether it ran as a separate agent, took its dispatch's model and effort, ran the tester budget hook and loaded the plugin skills, the RED and GREEN commits if any, the PR or comment and the outcome; or, with Codex or the login unavailable, the owner's answer to `QUESTION.md` is the record and the capabilities stay as S25 set them. *Verify:* the record in the PR.
- **S29-AC-2** — The harness README's "Roles and session kinds under Codex" section states for each role and session kind whether it runs under Codex and why, the README's harness line points to it, and the Codex backend's capabilities match it: `roles` on only when the record shows separate tester, implementer and reviewer agents with the TDD steps intact, and an issue triage that did not complete leaves `skills` off for Codex. *Verify:* `sh scheduler/harness-s29.test.sh`.
- **S29-AC-3** — The real output the run recorded translates into S08's events with no `garbled` event and the event types S25's fixtures give for the same situations, and S25's fixtures and cases are unchanged; when the record is the owner's answer (no run), no real output exists and that answer is this criterion's record. *Verify:* `sh scheduler/harness-s29.test.sh`, or the record in the PR.
- **S29-AC-4** — The node changes no skill, agent definition, hook or role rule: its diff touches none of `plugin/skills/`, `plugin/agents/`, `plugin/hooks/` and `.claude/agents/`. *Verify:* the PR's diff, `git diff --stat origin/main...HEAD` recorded in the PR.

## Risks
- One small node is not every node; a run that works can hide a role that fails on a larger one. The statement names
  what the run covered, and a later failure is a new issue.
- Codex may have no separate-agent dispatch at all; then node builds stay on Claude Code, and running them under Codex
  needs a design for role separation there, which is a later issue, not a weakened rule here.
- The run spends the owner's ChatGPT usage; it is one small node and one triage.
- Codex is not installed on the scheduler's machine today; the owner installs it and signs in before the run, or the
  record is the owner's answer.
