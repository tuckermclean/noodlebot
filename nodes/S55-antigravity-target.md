# S55 — antigravity-target

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S52, S54, T10 | none | M |

**Owns:** the Antigravity CLI backend, adapter registry entry, hook wiring and harness README, plus new conformance fixtures and tests.
**Resolves:** #500, #440

## Purpose

A Gemini target through Antigravity CLI exercises the same target contract as Claude Code and Codex. The running loop keeps building on its established targets while Antigravity capabilities are qualified.

## Tests

- Extend the conformance matrix with fake start, resume, guard denial and guard unavailability, event and token replay and result rejection. Exercise available and unavailable quota through the configured subscription source.
- Exercise a bounded unattended scratch run for the proposed capability, using the S54 version and controls. The shared hold and spend tests stay as they are. No existing frozen assertion or fixture needs replacement.

## Changes

1. Implement the backend using the target contract. Keep configuration validation, transport, hook wiring, parsing and capability evidence in the adapter. Use the shared quota policy including its default for missing readings. *S55-AC-1.*
2. Require the S54 hook proof, independent fail-closed confinement where needed, and the role result check before advertising a guarded capability. Qualify specific roles and kinds, including any claimed resume support. Where evidence is unavailable, report the unsupported capability and let the router continue using qualified targets. *S55-AC-2.*

## Gate

- **S55-AC-1** — The shared harness and quota conformance suite handles the Gemini target and reports the correct execution identity, result, normalized usage and subscription quota availability without a harness-specific branch in core. *Verify:* adapter and fake quota conformance.
- **S55-AC-2** — Any advertised guarded kind or role has an unattended proof of blocking an unauthorized scratch write with active result validation. When startup, registration or guard evidence is missing or a hook fails, the independent boundary denies the write or the capability is disabled. *Verify:* fake denial fixtures and recorded qualification or disabled-capability evidence.

## Risks

- The installed CLI may supply incomplete event metadata or change its hook protocol. Capability and billing reports reflect the verified version and observations.
