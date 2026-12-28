# S50 — target-harness-contract

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S49, S42, S44 | C06, S51, S54 | M |

**Owns:** the target entry points and registry in `scheduler/harness.py`, the Claude Code and Codex backends, the harness README and new adapter conformance tests and fixtures.
**Resolves:** #440

## Purpose

Claude Code and Codex implement a target-oriented harness contract that a third adapter can implement independently. Target operations can be verified offline while the deployed loop still uses its current entry points.

## Tests

- A new conformance suite drives Claude Code, Codex and a synthetic backend through exact argument selection, capability and guard admission, normalized result and events, resume identity, and required provider headers.
- Existing frozen adapter and hook cases remain verbatim at this stage. The target cases exercise the new entry points.

## Changes

1. Implement the SPEC §2 adapter contract alongside the deployed entry points so the cutover can use the new operations as one change. Put provider transport, credentials and CLI syntax behind the registry. *S50-AC-1.*
2. Validate exact model and effort against the backend's endpoint-specific support and capabilities. Pin launch identity and the guard on start. Permit resume only for the same conversation on the same harness, provider route, model, effort and pool, including its subscription identity, subject to capability and guard checks. *S50-AC-2.*
3. Require pre-launch guard installation and effective role restrictions plus the existing independent result check before a guarded handoff. Expose normalized usage, terminal outcomes and result text, preserving the inputs needed for C06 billing. *S50-AC-3.*

4. Apply required provider headers through verified native support or a supported mapping. Keep a required session identifier stable across requests and resume of one conversation, and use a different identifier for a fresh conversation. Mark unsupported header requirements unavailable and keep header secrets out of diagnostics. *S50-AC-4.*

## Gate

- **S50-AC-1** — Registry conformance invokes each adapter through the same target operations and represents unavailable operations explicitly. Adding the fake adapter needs no callers that branch on its name. *Verify:* adapter conformance.
- **S50-AC-2** — The target model and effort reach the supported adapter unchanged in meaning, an unsupported combination such as an unverified Codex `max` fails validation, and changing launch identity prevents resume. *Verify:* fake CLI argv, validation and state tests.
- **S50-AC-3** — Guard installation or result-check failure prevents a guarded handoff, and live event normalization and replay yield the same result and token evidence. *Verify:* adapter conformance and current guard regressions.

- **S50-AC-4** — A fake provider sees the required header, including a stable session ID across requests and resume, through a native header and a mapped header fixture. A fresh conversation has a new ID. A missing capability holds the target and diagnostic output is redacted. *Verify:* adapter request and resume fixtures.

## Risks

- Capability can depend on the installed CLI and the endpoint. A known CLI flag alone supplies no evidence the endpoint honors its value.
