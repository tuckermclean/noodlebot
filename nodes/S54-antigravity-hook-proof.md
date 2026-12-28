# S54 — antigravity-hook-proof

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S50 | S55 | S |

**Owns:** the Antigravity CLI qualification record in the harness README and an isolated qualification fixture.
**Resolves:** #440

## Purpose

A bounded, owner-authorized scratch run establishes whether the installed Antigravity CLI fires PreToolUse and denies a harmless write in unattended mode. The record determines what the later adapter can advertise.

## Tests

- Use one disposable worktree and record invocation, attempted write and final filesystem state. Include a successful denial, an allowed scratch control and a deliberately failed hook control in the disposable boundary. No existing frozen tests or fixtures change.

## Changes

1. Record the installed CLI version, unattended invocation mode, hook firing and whether its explicit denial prevents a write. Check the reported crash behavior with a harmless scratch marker in an isolated environment. Link sanitized logs and before/after worktree observations. *S54-AC-1.*
2. If the binary or credentials are unavailable, the hook does not fire, or a required block fails, record the blocker and keep guarded capabilities off. If hook failure permits the marker write, require independent confinement before any guarded capability can be advertised. *S54-AC-2.*

## Gate

- **S54-AC-1** — The record shows hook firing and the denial result in unattended mode with read and write controls, or captures why the test could not establish those facts. *Verify:* recorded scratch checks and CLI version.
- **S54-AC-2** — The failed-hook result and production eligibility decision are recorded. A hook that can fail open cannot be the sole enforcement of the role boundary. *Verify:* scratch failure control and capability note.

## Risks

- Interactive hook behavior can differ from unattended runs. The proof uses the same mode proposed for the adapter.
