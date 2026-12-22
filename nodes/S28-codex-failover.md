# S28 — codex-failover

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S19, S27 | D33, S42 | S |

**Owns:** in `scheduler/capacity.py`, the `--kind` option of `select` (a profile whose harness lacks `roles` is not
eligible for a role-dispatching session kind) and its reason; in `scheduler/loop.sh`, the session kind each selection
passes and the wait of a unit no profile runs (no turn, no start, one status line per streak); in `scheduler/unattended-triage.md`, the profile-switch block of its resume section (as `scheduler/unattended.md` has
one, S19-AC-4), so that a triage restarted on another profile is told so; `scheduler/capacity-s28.test.sh` (new), `scheduler/loop-s28.test.sh` (new), `scheduler/loop-s28b.test.sh` (new), `scheduler/loop-s28c.test.sh` (new), `scheduler/loop-s28d.test.sh` (new) and their lines in the `Makefile`'s
`TESTS`.
**Resolves:** #344

## Purpose
After this node `codex` can stand in `SCHED_PROFILES` like any profile. S19's selection learns the session kind it is
choosing for, so a profile whose harness cannot run that kind (Codex for a node build while its `roles` capability is
off, S25) is skipped for it and stays eligible for the kinds it runs. A restart that moves a unit between Claude Code and
Codex is a fresh conversation over the same worktree and state, with the brief, frozen tests and evidence kept, never a
resume across providers.

## Tests
- `scheduler/capacity-s28.test.sh` (new): `select --profiles codex,anthropic --kind node` prints `anthropic` with the
  reason that harness codex lacks roles, `--kind triage` prints `codex`, and a profile whose harness has `roles` is
  selected for every kind as before; without `--kind` the selection is T06's.
- `scheduler/loop-s28.test.sh` (new), the node's one end-to-end case, with the fake forge, the fake `claude` and S25's
  fake `codex`, `SCHED_PROFILES=anthropic,codex`: an issue triage left idle by a rejected `anthropic` window whose reset
  has not passed is restarted fresh on `codex` (`codex exec`, no resume of either harness) in the same state folder, and
  its rendered resume section names both profiles; a ready node meanwhile does not start (no start used, no turn, no
  FAILED) and one status-log line per streak says no eligible profile runs it.
- `scheduler/loop-s28b.test.sh` (new), the same fixtures, kept apart so that `loop-s28.test.sh` stays within its time budget: an idle
  node session on a profile at its session cap is resumed with `SCHED_PROFILES=work,codex` as it is without `codex`.
- `scheduler/loop-s28c.test.sh` (new), the same fixtures, kept apart so that each file starts two loops at a time (four at once
  starve on a CI shard): a ready node takes no turn and starts nothing while the only free profile lacks `roles` and the other
  is held softly.
- `scheduler/loop-s28d.test.sh` (new), the same fixtures: the control of `loop-s28.test.sh`, the same ready node with `anthropic` free
  starts on `anthropic` (one loop, moved out of `loop-s28.test.sh` so that each file starts at most two loops at a time).

## Changes
1. **The kind in the selection.** The loop passes each start's session kind (node, follow-up, update, feedback, triage,
   adopt, pickup, probe) to `capacity.py select --kind`; a profile whose harness lacks `roles` is not eligible for the
   kinds S25's roles check names, with that reason, and the selection goes on down the order. A unit no profile can run
   waits as S19's no-eligible-profile wait does. *S28-AC-1, S28-AC-2.*
2. **Across harnesses, always fresh.** A unit restarted on a profile of another harness starts a new conversation
   through that profile's backend in the same worktree and state folder, by S19's fresh restart; S26's refusal of a
   cross-harness resume is the backstop. *S28-AC-2.*

## Gate
- **S28-AC-1** — `capacity.py select --profiles codex,anthropic --kind node` prints `anthropic` with the reason that harness codex lacks roles, `--kind triage` prints `codex`, a profile whose harness has `roles` is selected for every kind, and without `--kind` the selection is unchanged. *Verify:* `sh scheduler/capacity-s28.test.sh`.
- **S28-AC-2** — With `SCHED_PROFILES=anthropic,codex` and `anthropic` held, an idle issue triage is restarted fresh on `codex` in the same state folder with no resume of either harness and a resume section naming both profiles, while a ready node starts nothing (no start, no turn, no FAILED) and the status log says once per streak why. *Verify:* `sh scheduler/loop-s28.test.sh`, `sh scheduler/loop-s28b.test.sh`, `sh scheduler/loop-s28c.test.sh` and `sh scheduler/loop-s28d.test.sh`.

## Risks
- With `roles` off for Codex, a failover to `codex` keeps issue triage and adoption mapping moving while node builds
  wait for a Claude profile; S29's record decides whether that changes.
- A fresh restart loses the previous conversation; a triage's work lives in its spec branch and the issue, which the new
  session reads again.
