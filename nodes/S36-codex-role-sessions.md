# S36 — codex-role-sessions

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| later | S29, S33, S25, S26 | S39, S42, S47, S48 | M |

**Owns:** in `scheduler/harnesses/codex.py`, a role session's start (the role agent's definition as its instructions,
the sandbox and writable roots of its guard role, the network off) and the `role_sessions` and `role_session:<role>`
capabilities, on only for the roles named in `scheduler/harnesses/codex-roles` (new: one guard role per line); in
`scheduler/harnesses/claude_code.py` and the fake harness `scheduler/testdata/harness/`, the three `role_session:<role>`
capabilities (on; the fake harness configurable), and in the fake `codex` of `scheduler/testdata/harness/codex/`, a
scripted write of a given path; `scheduler/role_check.py` (new: a role request's start snapshot of the worktree, the
check of a role session's result against its guard role's rules, and putting the worktree back to the snapshot); in
`scheduler/run-session.sh`, the snapshot before a request's first role session and the check after each one; in
`scheduler/loop.sh`, the `--needs role_session:<guard role>` of a role request's pick, with its line in the header
comment; in `scheduler/roles.py`, the reason a `failed` result carries in what `wait` prints; the "Codex role sessions"
section of `scheduler/harnesses/README.md` (new: the table of each guard rule and what enforces it) and the Codex role
line of the README's harness part; `scheduler/harness-s36.test.sh` (new), `scheduler/role-check.test.sh` (new),
`scheduler/loop-s36.test.sh` (new), `scheduler/loop-s36-end.test.sh` (new), `scheduler/loop-s36-kill.test.sh` (new),
`scheduler/run-session-s36.test.sh` (new), `scheduler/role-check-s36b.test.sh`, `scheduler/role-check-s36c.test.sh`, `scheduler/role-check-s36d.test.sh`,
`scheduler/role-check-s36e.test.sh`, `scheduler/role-check-s36f.test.sh` and `scheduler/role-check-s36g.test.sh` (new, the cases of `role_check.py` that a second file of each kind holds for the 30 s file budget),
`scheduler/loop-s36-limit.test.sh`, `scheduler/loop-s36-orphan.test.sh`, `scheduler/loop-s36-pid.test.sh` and
`scheduler/loop-s36-pid2.test.sh` (new) and their lines in the `Makefile`'s `TESTS`; in `scheduler/loop.sh`, the check of a role
session that run-session.sh did not end itself (killed, or stopped with its unit's session).
**Resolves:** #345

## Purpose
After this node the router can pick a GPT model for a tester, implementer or reviewer role request (S33, S34), but only
for a role that S29's recorded run qualified and whose rules Codex can be made to hold. A Codex session has no plugin
hook, so its role guard is enforced instead of assumed, by two means: what Codex itself can enforce (its sandbox, its
writable roots and its network setting), and a check of the session's result by the scheduler before anything is
handed back to the orchestrator. A reviewer runs read-only, a tester writes only test paths, and an implementer writes
no test, fixture or spec path. A role session that breaks its role's rule fails with the reason, its changes are taken
out of the worktree, and its report never reaches the orchestrator. The scheduler checks the result of every role
session, Claude ones included, so the check does not depend on a harness. A role S29 did not qualify, or whose rules
Codex cannot hold, stays off for Codex.

## Tests
- `scheduler/role-check.test.sh` (new), unit cases of `role_check.py` in a scratch git repository:
  - For each guard role, a write the role's rule allows passes. These are a test file and a fixture for the tester, a
    source file for the implementer, and nothing for the reviewer.
  - For each role, a write its rule forbids fails with exit 2 and `guard.py`'s reason. The cases are a source file
    written by the tester, a test file and a spec file written by the implementer, and any file, a commit, and a
    staged path written by the reviewer.
  - A forbidden path is caught whichever way it was written: a commit, a staged change, an untracked file, a deletion,
    a rename and an ignored file.
  - A `.noodlebot/roles.yaml` the session changed is not used: the check reads the one in the start snapshot.
  - After a failed check, `restore` puts HEAD, the index and the non-ignored files back to the snapshot and removes the
    files the session created, ignored ones included.
- `scheduler/harness-s36.test.sh` (new), with the fake `codex`:
  - A role start's argv carries the sandbox of its guard role: read-only for the reviewer, and for the tester and the
    implementer `workspace-write` whose writable roots are the worktree, its git directories and the request's
    scratch folder, with `/tmp` and `$TMPDIR` excluded and the network off. The role agent's definition is its
    instructions.
  - `harness.py capabilities` under the Codex backend names `role_sessions` and `role_session:<role>` exactly for the
    roles in `scheduler/harnesses/codex-roles`, and nothing for an empty file. That file names only roles that both S29's
    "Roles and session kinds under Codex" section marks "runs under Codex" and this node's README table marks enforced.
  - The Claude Code backend and the fake harness name all three role capabilities.
- `scheduler/loop-s36.test.sh` and `scheduler/loop-s36-end.test.sh` (new), the node's end-to-end cases, in two files to keep each
  under the file time budget (the first holds the pick, the second the violations). They run with the fake forge, a catalog
  fixture holding a Codex pool and a Claude pool, and a scratch copy of the scheduler whose `codex-roles` names `tester`:
  - A tester request is picked on the Codex pool through `--needs role_sessions --needs role_session:tester`.
  - A reviewer request is not picked there, and is picked on the Claude pool with the reason in its routes.
  - For each of the three roles, a role session scripted to break its rule ends `failed` with
    `role violation: <reason>` in `wait`, no report path, and the worktree as it was before the request. It is not
    restarted.
  - For the Codex role, the session that breaks its rule is a fake `codex` one; for the other two it is a fake-harness
    one.
- `scheduler/loop-s36-kill.test.sh` (new): a role session whose run-session.sh was killed, and one stopped with its unit's session,
  that wrote a path its rule forbids are checked by the loop: the request ends `failed` with `role violation` (killed) or
  `stopped` with the worktree restored (stopped). `scheduler/run-session-s36.test.sh` (new): a worktree whose `.git` cannot be read
  fails closed; a worktree that is no git repository is not checked.
- `scheduler/role-check-s36b.test.sh`, `-s36c.test.sh`, `-s36d.test.sh`, `-s36e.test.sh`, `-s36f.test.sh` and `-s36g.test.sh` (new): more unit cases of `role_check.py` (git configuration and
  hooks, a reverted commit, tracked ignored files, the `.git` pointer, replace refs, a redirected `commondir`, no user git config, another unit's
  `git worktree add` in the shared config, a nested `.git`, a planted temporary link, an unparseable config); `scheduler/loop-s36-limit.test.sh` (new): a
  usage limit of a role session that broke its rule; `scheduler/loop-s36-orphan.test.sh` (new): a role call that outlives a killed run-session.sh is
  ended before the check, and `scheduler/loop-s36-pid.test.sh` and `-pid2.test.sh` (new): a stale `session.pid` that names an unrelated live process group
  is never signalled.
- The existing suite passes; the four exact-capability assertions in `scheduler/harness.test.sh` are updated to expect the added `role_session:<role>` capabilities, and every other test's expectations are unchanged.

## Changes
1. **What holds each rule.** The harness README gains "Codex role sessions", a table with one row per rule of
   `guard.py`, naming what enforces it under Codex and what the result check adds. Each rule is marked enforced, or
   not enforced with the reason:

   | Role | Rule (`guard.py`) | Codex enforces | Result check |
   |---|---|---|---|
   | reviewer | writes nothing in the repository | sandbox read-only | the worktree, the index and HEAD equal the snapshot |
   | reviewer | no git command that changes the repository | sandbox read-only (the git directories are not writable) | HEAD, the branch and the index equal the snapshot |
   | tester | writes only test and fixture paths | writable roots limited to the worktree, its git directories and the request's scratch folder | every changed path matches the snapshot's test globs |
   | tester | writes nothing outside the repository | no writable root outside them; `/tmp` and `$TMPDIR` excluded, and `TMPDIR` set to the request's scratch folder, which is removed at the end | the scratch folder is never handed back |
   | implementer | writes no test, fixture or spec path | the same writable roots | no changed path matches the snapshot's test or spec globs |
   | every role | `.noodlebot/roles.yaml` read as the repository has it | none | read from the snapshot, so the session cannot widen its own globs |

   The shell heuristic of `guard.py` is not needed under Codex. The result check sees every path a command wrote,
   however it was written. The network is off for every role session. A rule that the installed Codex cannot enforce
   as the table says (its version is named) is marked not enforced, and its role stays off. *S36-AC-1.*
2. **The role start (`scheduler/harnesses/codex.py`).** A role session's start under Codex runs `codex exec` with the
   sandbox of its guard role from the table. The role agent's definition (the repository's or the plugin's, as the
   request names it) is passed with the request's prompt as its instructions, and the route's model and effort are
   passed as S25 does. The backend reports `role_sessions` and `role_session:<role>` for each guard role named in
   `scheduler/harnesses/codex-roles`. A role is named there only if S29's section says it runs under Codex (for
   `reviewer`, its reviewer and resolution review lines) and the table marks all of its rules enforced. The file is
   empty when S29's record is the owner's answer with no run. The Claude Code backend and the fake harness report all
   three role capabilities, and the fake harness can be configured without them. *S36-AC-2.*
3. **The pick (`scheduler/loop.sh`).** A role request's pick passes `--needs role_session:<guard role>` with S33's
   `--needs role_sessions`. A `difficult` request uses the guard role it was started `--as`. A role that no Codex pool
   qualifies is never picked there, and the router names the missing capability as S31 does. *S36-AC-3.*
4. **The result check (`scheduler/role_check.py`, `scheduler/run-session.sh`).** Before a request's first role session,
   `role_check.py snapshot` records the worktree in the request's state folder. The record holds HEAD and the branch,
   the index's tree, a tree of the non-ignored working files written through a temporary index (the session's index is
   untouched), and the list of ignored files with their sizes and times. A sideways restart is checked against the
   same snapshot, not a new one. After each role session ends, `role_check.py check --role <guard role>` lists every
   path that changed since the snapshot, ignored ones included, and asks `guard.py`'s write check with that role and
   the snapshot's `.noodlebot/roles.yaml`. For the reviewer, any change fails, and so does a moved HEAD or a changed
   index. *S36-AC-4.*
5. **A violation ends the request.** A failed check ends the request with S33's outcome `failed` and the reason
   `role violation: <guard's reason>`: `wait` prints both and exits 0 with no report path. The report file is moved
   out of the request's folder, and `role_check.py restore` puts the worktree back to the snapshot. A request ended by
   a violation is not restarted, sideways or otherwise, so the orchestrator sees a failed attempt, as for any failed
   role run. One status-log line names the unit, the request, the role, the route and the reason. This applies to
   every role session, whatever its harness. *S36-AC-5.*
6. **Documentation.** The README's harness part says which roles run under Codex, points to the harness README's
   table, and says that every role session's result is checked. *S36-AC-1.*

## Gate
- **S36-AC-1** — The harness README's "Codex role sessions" section has one row per rule of `guard.py` for the tester, implementer and reviewer, naming what Codex enforces and what the result check adds, each marked enforced or not with the reason, and the README's harness part points to it. *Verify:* `sh scheduler/harness-s36.test.sh`.
- **S36-AC-2** — A Codex role start's argv carries a read-only sandbox for the reviewer and, for the tester and the implementer, `workspace-write` limited to the worktree, its git directories and the request's scratch folder, with `/tmp` and `$TMPDIR` excluded and the network off. The Codex backend reports `role_sessions` and `role_session:<role>` exactly for the roles in `codex-roles` (none for an empty file), each of which S29's section marks as running under Codex and the table marks enforced. Claude Code and the fake harness report all three. *Verify:* `sh scheduler/harness-s36.test.sh`.
- **S36-AC-3** — With `codex-roles` naming `tester`, a tester request is picked on the Codex pool through `--needs role_sessions --needs role_session:tester`, and a reviewer request is passed over there for the missing capability and picked on the Claude pool. *Verify:* `sh scheduler/loop-s36.test.sh`.
- **S36-AC-4** — `role_check.py check` fails, with `guard.py`'s reason, a tester's non-test write, an implementer's test or spec write and any reviewer write, commit or staged change, whether it was committed, staged, untracked, deleted, renamed or ignored. It passes each role's allowed writes, judges by the snapshot's `.noodlebot/roles.yaml`, and checks a sideways restart against the first snapshot. *Verify:* `sh scheduler/role-check.test.sh`.
- **S36-AC-5** — For each of the three roles, a role session that breaks its rule (a fake `codex` one for the qualified role, a fake-harness one for the others) ends its request `failed` with `role violation: <reason>` in `wait`, no report path, no restart, one status-log line and the worktree as before the request. *Verify:* `sh scheduler/loop-s36-end.test.sh` and `sh scheduler/role-check.test.sh` for the restore.
- **S36-AC-6** — The existing suite passes; the four exact-capability assertions in `scheduler/harness.test.sh` (S08-AC-2 lines 90-91, S09-AC-2 lines 364 and 381) are updated to expect the added `role_session:<role>` capabilities, and every other test's expectations are unchanged. *Verify:* the PR's CI run of `make test`.

## Risks
- Codex's sandbox options are taken from its documentation at the version S25's fixtures name. If the installed version
  differs, the table names it, and any rule its sandbox does not hold keeps that role off. The rule is never weakened.
- S29 may qualify no role, for example when its record is the owner's answer with no run. Then `codex-roles` is empty,
  GPT models take no in-node role, and the node ships the check and the table for a later run that qualifies one. That
  run is a new issue.
- The result check runs after the session ends, so a violation costs the whole role session's spend. The sandbox is
  what stops the reviewer early. For the tester and the implementer, only the end check stops a forbidden path.
- The snapshot cannot keep an ignored file's contents. `restore` removes ignored files the session created, and a
  changed ignored file is named in the reason instead of being restored.
- The orchestrator must not change the worktree while a role session runs; a change it made then would count against
  the role session. Under S34 it only polls `wait` meanwhile.
- Checking every role session, Claude ones included, could fail an S33 case whose fake role session writes outside its
  role's paths; S36-AC-6 keeps S33's cases unchanged, and the tester checks them at RED.
