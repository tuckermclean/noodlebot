# S53 — meta-claude-target

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S56 | none | S |

**Owns:** the Claude Code backend's Anthropic-compatible endpoint integration, its target documentation, and focused endpoint fixtures and tests.
**Resolves:** #440

## Purpose

The owner can configure Muse Ember through an owner-configured Anthropic-compatible provider route, including OpenCode Go using the Claude Code adapter and the same guard, quota and accounting contract.

## Tests

- A new backend test verifies the fake endpoint and credential reference, exact model and effort, guard application, redacted refusal and token settlement. No frozen tests or fixtures change.
- One bounded owner-authorized endpoint qualification in a scratch worktree records the installed harness version, effective model and effort evidence, guard and result, and sample billing or quota disposition.

## Changes

1. Document and exercise the owner-configured endpoint, exact provider model ID and supported effort, credential reference, pool and billing. For a Go route, reuse its subscription account, quota source and provider session-header support. Treat unsupported or unverified combinations as unavailable. *S53-AC-1.*
2. Record the real qualification or the observed prerequisite or provider blocker. Production eligibility requires guard and result evidence and an established billing and quota policy. *S53-AC-2.*

## Gate

- **S53-AC-1** — A fake Go endpoint receives the requested Muse Ember model and supported effort through Claude Code, with an accepted conversation header and a credential from the configured reference. The target uses the same subscription and quota observations as another Go model on a different route. A separately configured metered endpoint uses its own credential reference and rate card. *Verify:* endpoint fixture test.
- **S53-AC-2** — The scratch record substantiates effective use and the guarded handoff, or describes the blocker with the target ineligible pending qualification. *Verify:* sanitized run or blocker record and eligibility evidence.

## Risks

- An Anthropic-compatible endpoint can accept requests while ignoring effort or omitting billing evidence. The real qualification checks what the endpoint actually exposes.
