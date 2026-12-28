# S32 — routed-sessions

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S31, S19 | S33, W10 | M |

**Owns:** in `scheduler/router.py`, the `start` command (a session start's rung from the unit's starts, its exclusions
from the unit's refusals) and the model hold (`state/model-holds.json`); in `scheduler/loop.sh`, the policy check with
`--catalog` when the catalog exists, the routed selection before each start under a version 2 policy (in place of S19's
profile selection for that start), the no-route wait line and the start's status line naming the model and pool, with
their lines in the header comment; in `scheduler/run-session.sh`, the session's `route.json`, the route given to the
backend and `NOODLEBOT_MODELS` set only for a version 1 copy; in `scheduler/harness.py`, `scheduler/harnesses/claude_code.py` and the fake harness, the model id and effort
taken from a session's route, and the refusal of a resume whose route differs; `scheduler/router-s32.test.sh` (new),
`scheduler/harness-s32.test.sh` (new), `scheduler/loop-s32.test.sh` (new), `scheduler/readme-s32.test.sh` (new), their fixture `scheduler/testdata/lib/loop-s32.sh` (new) and the fake
harness's record of a route's model and effort (`scheduler/testdata/harness/fake.py`), in `scheduler/pickup.py` the copy of the
pickup's route into the run folder it starts, and their lines in the `Makefile`'s `TESTS`; in `README.md`, the routed starts in the model policy section.
**Resolves:** #345

## Purpose
After this node a version 2 policy and a valid catalog decide every session the loop starts: a node build, follow-up,
update, feedback, adopt, triage, pickup and any session given a role key (the reviewer App's review session, S17)
runs on the model `router.py` picks for its role, on that model's pool, with the rung's effort. A unit climbs its
role's ladder only on its own failed starts; a pool that runs out, a provider error or a model the provider refuses
moves the next start sideways to another model of the same rung, never up; a rung with nothing eligible waits. Version
1 and no file are unchanged.

## Tests
- `scheduler/router-s32.test.sh` (new): `router.py start` on fixture unit state folders: the rung is the unit's failed
  starts plus one, capped at the ladder's length; a start that ended on a hard limit, a provider error or a model
  refusal adds no rung; a refused model is held for its pool's `COOLDOWN` (else 300 s) in `state/model-holds.json` and
  excluded from picks until the hold ends; a pool S19 marked hard-limited is excluded through T06; the session kind's
  needs (`roles` for a role-dispatching kind, S28's rule) and the pool allowlist (`SCHED_PROFILES`, else `SCHED_PROFILE`,
  else every catalog pool) are passed to the pick.
- `scheduler/harness-s32.test.sh` (new): with a `route.json`, the Claude Code backend's argv carries `--model` with the
  catalog's model id and `--effort` with the route's effort, under the built-in `anthropic` profile and under a fixture
  profile with a `BASE_URL`; the fake harness records the same; a resume whose recorded route differs from the
  session's runs no command and exits 2; without a route, the argv is S23's.
- `scheduler/loop-s32.test.sh` (new): the one end-to-end case, with the fake `claude`, a fixture catalog of two
  subscription models of one tier on two fixture pools, and a version 2 policy: the waiting node starts on the first
  model with its id and effort in the argv and the model and pool in the status line; the fake `claude` refuses that
  model, the unit's start count is unchanged and the next start runs on the second model of the same rung; with both
  held, the node waits with one status-log line naming the rung and the reasons, and no start.
- The existing `scheduler/loop-s23*.test.sh`, `scheduler/loop-s19*.test.sh` and `scheduler/harness-s26.test.sh`,
  unchanged, at the node's base and head: every `PASS:` line the same.

## Changes
1. **The check (`scheduler/loop.sh`).** When `~/.config/noodlebot/catalog.json` exists, the tick's policy check passes
   it as `--catalog`, so a valid version 2 file no longer holds starts; a version 2 file with no catalog still holds
   them (S31). *S32-AC-1.*
2. **The session's rung (`router.py start`).** `router.py start --state <unit state folder> --role <r> --kind <kind>`
   computes the rung, *k* = the unit's failed starts (S07's count) + 1, capped at the role's ladder length, and calls
   the pick with the exclusions below, the loop's `--pools` (`SCHED_PROFILES` when set, else `SCHED_PROFILE` when set,
   else every pool of the catalog), `--priority` for a unit T07 lets pass a soft hold, and
   `--needs roles` for a kind that dispatches role agents. A start that S19 ended on a hard limit or provider error, or
   that ended on a model refusal, is not a failed start and adds no rung. *S32-AC-2.*
3. **Sideways, never up.** A model refusal holds that catalog model for its pool's `COOLDOWN` (300 s without one) in
   `$NOODLEBOT_DATA/state/model-holds.json`, under a lock, and the pick excludes a held model; a pool S19 marked
   ineligible is refused by T06's selection. The next start therefore takes another model of the same rung. When no
   model of the rung is eligible, the unit waits: no start, its place kept, one status-log line per change of the
   reasons, naming the role, the rung and each candidate's reason. *S32-AC-3.*
4. **The start (`scheduler/loop.sh`, `scheduler/run-session.sh`).** Under a valid version 2 policy each start's pool
   and model are the router's pick, which replaces S19's profile selection for that start (the claim is T06's, taken by
   the pick). `run-session.sh` writes the pick to the session's state folder as `route.json`, the pool as its
   `profile`, and the start's status line names the model and the pool. It writes the session's policy copy as S23 does
   but sets `NOODLEBOT_MODELS` only for a version 1 copy: S24's dispatch rules read that file's version 1 pairs, so in a
   version 2 session they find no file and each dispatch uses its frontmatter, as S24 says without the file, until S34
   routes the dispatches. *S32-AC-4.*
5. **The backend (`scheduler/harness.py`, `scheduler/harnesses/claude_code.py`, the fake harness).** A session with a
   `route.json` is started with the route's model id and effort (Claude Code: `--model <id> --effort <effort>`; the
   Codex backend: S25's model and effort options with the route's id) instead of the role's tier alias; the pool's
   environment (S18's endpoint, credential and tier aliases, S26's harness) is unchanged. A resume is on the session's
   recorded route only; a route that differs refuses the resume with exit 2, and S19's fresh restart runs instead.
   *S32-AC-5.*
6. **The README (`README.md`).** The model policy section says how version 2 routes each session: the rung from the
   unit's failed starts, sideways on a limit, error or refusal, the wait when nothing is eligible, and `route.json`.
   *S32-AC-6.*

## Gate
- **S32-AC-1** — With a catalog, the loop's check passes it as `--catalog` and a valid version 2 file starts the waiting node; a version 2 file without a catalog holds starts with S23's line. *Verify:* `sh scheduler/loop-s32.test.sh`.
- **S32-AC-2** — `router.py start` picks rung *k* = failed starts + 1, capped at the ladder's length, adds no rung for a start ended by a hard limit, a provider error or a model refusal, passes `--needs roles` for a role-dispatching kind, `--priority` for a no-throttle unit and as `--pools` `SCHED_PROFILES`, else `SCHED_PROFILE`, else every catalog pool. *Verify:* `sh scheduler/router-s32.test.sh`.
- **S32-AC-3** — A refused model is held for its pool's `COOLDOWN` and excluded until the hold ends, and the next start of the same unit runs another model of the same rung with no start used; with nothing eligible the unit waits with one status-log line naming the role, the rung and each candidate's reason. *Verify:* `sh scheduler/router-s32.test.sh` and `sh scheduler/loop-s32.test.sh`.
- **S32-AC-4** — Under a valid version 2 policy a started session's state folder has `route.json` with the pick and `profile` with its pool, the start's status line names the model and the pool, and the session's environment has no `NOODLEBOT_MODELS`; under version 1 it has S23's. *Verify:* `sh scheduler/loop-s32.test.sh`.
- **S32-AC-5** — With a `route.json` the backend's argv carries the route's model id and effort under the native and a `BASE_URL` profile, a resume on a different route runs no command and exits 2, and without a route the argv is S23's. *Verify:* `sh scheduler/harness-s32.test.sh`.
- **S32-AC-6** — The README's model policy section names the routed start, the rung from failed starts, the sideways move, the wait and `route.json`. *Verify:* `sh scheduler/readme-s32.test.sh`.

## Risks
- A raw model id now reaches a session's argv, which S23 refuses in a policy file: the catalog binds each id to its
  pool, so an id only goes to the pool the owner listed it under; a wrong pairing shows as a refusal, held and routed
  around, not as a silent fallback.
- A unit whose every rung model is refused waits indefinitely; the status line names why, and the owner fixes the
  catalog.
- Inside a version 2 session, role dispatches still run as subagents on the session's own pool, on their frontmatter's
  model, until S34 routes them; an owner who wants S24's per-role pairs meanwhile keeps a version 1 file.
