# S33 — role-sessions

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S32, R01, T06 | C05, S34, S36, S42, T10 | M |

**Owns:** `scheduler/roles.py` (new: the in-session role request command, `start`, `wait` and `ladder`, and the request and
result files under a session's `roles/` folder); in `scheduler/loop.sh`, serving role requests at each tick (the pick,
the start of a role session, a sideways restart, the end of a unit's role sessions when its session ends) and the
`NOODLEBOT_ROLES` command given to a session of a role-dispatching kind under a version 2 policy, with their lines in the
header comment; in `scheduler/run-session.sh`, the session kind `role` (its state folder under the unit's, the unit's
worktree, `NOODLEBOT_ROLE`, and the removal of the forge variables, `NOODLEBOT_ROLES` and `NOODLEBOT_MODELS` from its
environment); in `scheduler/harness.py`, `scheduler/harnesses/claude_code.py`, `scheduler/harnesses/codex.py` and the
fake harness, the `role_sessions` capability and the start of a session as a named agent, with its row in
`scheduler/harnesses/README.md`; in `scheduler/capacity.py`, the rule that a session waiting on a role request is not
counted against its own pool's `MAX_SESSIONS`; in `plugin/hooks/claude_code.py`, the role taken from `NOODLEBOT_ROLE`
when the hook input names no role agent; `scheduler/roles.test.sh` (new), `scheduler/harness-s33.test.sh` (new),
`scheduler/capacity-s33.test.sh` (new), `scheduler/loop-s33.test.sh` (new), `scheduler/loop-s33-end.test.sh` (new), `scheduler/loop-s33-limits.test.sh` (new), `scheduler/loop-s33-resume.test.sh` (new),
`scheduler/run-session-s33.test.sh` (new), `plugin/hooks/guard-s33.test.sh` (new) and
their lines in the `Makefile`'s `TESTS`.
**Resolves:** #345

## Purpose
After this node a node session can have a role run as its own session on whatever model the inference market picks,
even on another pool or harness than its own. The orchestrator asks with `$NOODLEBOT_ROLES start`, and the loop, which
alone holds the pools' credentials, serves the request at its tick: it routes it (S31), starts a role session in the
unit's worktree as the role's agent, and hands the result back to `$NOODLEBOT_ROLES wait`. A role session is held to its
role by the plugin's role guard over the whole session, sees no forge credential, and moves sideways to another model of
the same rung when its pool runs out or its model is refused. Nothing dispatches through it yet: S34 changes the skill.
Version 1 and no file are unchanged.

## Tests
- `scheduler/roles.test.sh` (new): `roles.py start` writes `roles/<n>/request.json` and the prompt's copy in the
  session's state folder, by write and rename, and prints `<n>`; it refuses an unknown role, a rung below 1, an
  unreadable prompt file and a missing `NOODLEBOT_STATE`; `roles.py wait --id <n>` prints `running`, `waiting: <reason>`
  or the result, exits 3 while unfinished and 0 with a result, and returns by its timeout (default 300 s, at most
  540 s) with no fixed sleep longer than its poll interval; `roles.py ladder` prints a role's ladder length from a
  fixture policy copy.
- `plugin/hooks/guard-s33.test.sh` (new): with no `agent_type` in the hook input and `NOODLEBOT_ROLE=tester`, a write
  outside the test paths is blocked as the tester's is; `implementer` and `reviewer` the same for theirs; with no
  `NOODLEBOT_ROLE` the session is allowed as before; an `agent_type` naming a role agent keeps its role.
- `scheduler/harness-s33.test.sh` (new): the Claude Code and fake backends report `role_sessions` (the Codex backend's
  value is S36's, which turns it on only for qualified roles, so this file makes no assertion about Codex); a role start's argv names the agent (Claude Code: `--agent <name>`) and its environment has
  `NOODLEBOT_ROLE` and no forge variable, `NOODLEBOT_ROLES` or `NOODLEBOT_MODELS`, with marker values.
- `scheduler/capacity-s33.test.sh` (new): with `MAX_SESSIONS=1` on a pool, a session of that pool with an unfinished
  role request is not counted as running there, so a role session can be admitted on it; once the request has a
  result, it counts again.
- `scheduler/loop-s33.test.sh` (new): the one end-to-end case, with the fake harness scripted to make one role request
  from a node session: the loop starts a role session on the router's pick within one tick, in the unit's worktree,
  with `NOODLEBOT_ROLE` and the named agent; it takes no start and no `SCHED_MAX` slot; the role session's result
  reaches `wait`.
- `scheduler/loop-s33-end.test.sh`, `scheduler/loop-s33-limits.test.sh` (new): a request whose first model is refused,
  or whose role session ends by a hard limit or a provider error, is restarted on another model of the same rung, with
  both routes in its result; the request is served within one tick and takes no queue turn; when the node session ends,
  a running role session is stopped and its request marked `stopped`, a waiting one too. `scheduler/loop-s33-resume.test.sh`
  (new): a resumed node session keeps `NOODLEBOT_STATE` and `NOODLEBOT_ROLES`. `scheduler/run-session-s33.test.sh` (new): a
  role session's end runs no role-run fill, and `run-session.sh` leaves the forge variables, `NOODLEBOT_ROLES` and
  `NOODLEBOT_MODELS` out of its environment. They are separate files because the loop files cost 10 to 25 s a case against
  a 30 s budget for each file.
- The existing `plugin/hooks/guard.test.sh` and `scheduler/capacity.test.sh`, unchanged, at the node's base and head:
  every `PASS:` line the same.

## Changes
1. **The request (`scheduler/roles.py`, new).** Under a valid version 2 policy, a session of a role-dispatching kind
   gets `NOODLEBOT_ROLES` (the command line of `roles.py` with its state folder) and `NOODLEBOT_STATE`. `start --role <r>
   --rung <k> --agent <name> [--as <guard role>] --prompt-file <f>` takes a policy role (`tester`, `implementer`, `slice_reviewer`,
   `final_reviewer`, `difficult`), a rung from 1, the role agent to run (the repository's or the plugin's, as the skill
   chooses it) and the prompt, and writes `roles/<n>/request.json` (with the agent's guard role: `tester`,
   `implementer` or `reviewer`, which `difficult` takes from `--as`) and `roles/<n>/prompt.md`. `wait --id <n>
   [--timeout <s>]` reports `running`, `waiting: <reason>` or the result: the outcome (`ended`, `failed`, `stopped`),
   the path of the role session's final report, and each route it ran on. `ladder --role <r>` prints the length of the
   role's ladder in the session's policy copy. *S33-AC-1.*
2. **Serving it (`scheduler/loop.sh`).** At each tick, for each running session's unstarted request, the loop calls
   `router.py pick` with the request's role and rung, `--needs role_sessions`, the unit, and the models and pools the
   request was refused on excluded; on a pick it starts a role session (change 3) and records the route; on `none` the
   request waits, its reason written for `wait` and one status-log line per change of reason. A role session takes no
   start, no queue turn and no `SCHED_MAX` or `SCHED_MACHINE_MAX` slot (its unit's session already holds them); it takes
   its pool's capacity through the pick (T06's claim and reservation, settled at its result). *S33-AC-2.*
3. **The role session (`scheduler/run-session.sh`, the backends).** Kind `role` runs in the unit's worktree, with its
   state folder `roles/<n>/` under the unit's, the request's prompt, the route's pool, model and effort (S32), the named
   agent (the backend's new `role_sessions` capability: Claude Code's `--agent <name>`; on in the fake harness, off in
   the Codex backend until S36 turns it on per qualified role), `NOODLEBOT_ROLE` set to the guard role, and no forge variable, `NOODLEBOT_ROLES` or
   `NOODLEBOT_MODELS`. Its last text is saved as the report. *S33-AC-3.*
4. **The guard (`plugin/hooks/claude_code.py`).** When the hook input's `agent_type` names no role agent and
   `NOODLEBOT_ROLE` is `tester`, `implementer` or `reviewer`, the hook asks `guard.py` with that role, so every write
   and shell command of a role session is checked as a dispatched role agent's is; otherwise the hook is unchanged.
   *S33-AC-4.*
5. **Sideways and the end.** A role session ended by a hard limit, a provider error or a model refusal (S19, S32) is
   restarted fresh at the next tick on another pick of the same rung, over the worktree as it was left, and the result
   lists every route; its rung never changes. When the unit's session ends for any reason, the loop stops the unit's
   running role sessions and marks their requests `stopped`. *S33-AC-5.*
6. **No deadlock on a pool's cap (`scheduler/capacity.py`).** A session with an unfinished role request is not counted
   in its own pool's running sessions for `MAX_SESSIONS`; its spend exposure still counts. *S33-AC-6.*

## Gate
- **S33-AC-1** — `roles.py start` writes the request and the prompt by write and rename and prints its id, refusing an unknown role, a rung below 1, an unreadable prompt or a missing state folder; `wait` prints `running`, `waiting: <reason>` or the result and exits 3 or 0, returning by its timeout; `ladder` prints a role's ladder length. *Verify:* `sh scheduler/roles.test.sh`.
- **S33-AC-2** — A node session's request is started within one tick on the router's pick with `--needs role_sessions`, takes no start, queue turn or `SCHED_MAX` slot, and with nothing eligible waits with its reason in `wait` and one status-log line. *Verify:* `sh scheduler/loop-s33.test.sh`, `sh scheduler/loop-s33-limits.test.sh` and `sh scheduler/loop-s33-resume.test.sh`.
- **S33-AC-3** — A role session runs in the unit's worktree as the named agent with `NOODLEBOT_ROLE` and its route's model and effort, its environment holds no forge variable, `NOODLEBOT_ROLES` or `NOODLEBOT_MODELS`, and the Claude Code and fake backends report `role_sessions`. *Verify:* `sh scheduler/harness-s33.test.sh`, `sh scheduler/loop-s33.test.sh` and `sh scheduler/run-session-s33.test.sh`.
- **S33-AC-4** — With no role agent in the hook input and `NOODLEBOT_ROLE` set, the hook blocks what `guard.py` blocks for that role; with neither, it allows as before; every existing guard case passes unchanged. *Verify:* `sh plugin/hooks/guard-s33.test.sh` and the unchanged `PASS:` lines of `sh plugin/hooks/guard.test.sh`.
- **S33-AC-5** — A role session ended by a model refusal is restarted on another model of the same rung with both routes in its result, and a unit's session that ends stops its running role sessions and marks their requests `stopped`. *Verify:* `sh scheduler/loop-s33-end.test.sh` and `sh scheduler/loop-s33-limits.test.sh`.
- **S33-AC-6** — With `MAX_SESSIONS=1`, a session with an unfinished role request does not count against its own pool's cap, and counts again once the request has a result. *Verify:* `sh scheduler/capacity-s33.test.sh`.

## Risks
- A request waits for the loop's next tick, so each role run starts up to one tick late; the orchestrator's `wait`
  polls meanwhile.
- A role session and its waiting orchestrator are two processes, while the machine budget counts the unit once; a
  machine short of memory relies on S12's per-session ceiling.
- The guard's shell check is a heuristic (R01); a role session runs longer unsupervised than a subagent between the
  orchestrator's checks, which stay the real enforcement (S34).
- A fresh restart after a limit continues over a half-done worktree; the orchestrator's checks of the result are what
  catch a partial change.
- The Codex backend does not report `role_sessions` here, so the router never picks a GPT model for a role request and
  the plugin's role guard always holds a role session. GPT models take in-node roles (tester, implementer, reviewer)
  only through S36 codex-role-sessions: for the roles S29's recorded run qualified, each held by Codex's sandbox and a
  check of the session's result against its role's rules; until S36 that gap stays open.
