# S56 — opencode-go-subscription

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T10 | S53 | S |

**Owns:** the OpenCode Go reader in the subscription quota sources, the Go configuration example in `README.md`, and focused offline quota and routing fixtures and their Makefile entries.
**Resolves:** #440

## Purpose

An owner can configure OpenCode Go as one subscription with several model, harness and API routes. A bounded account usage read supplies its shared quota observations independently of model execution.

## Tests

- A fake HTTP transport and controlled clock exercise request authentication, the three meters, partial and invalid responses, authorization and entitlement failures, timeout, and refresh caching by subscription.
- An offline config and selector fixture uses the same Go account and pool for different models, harnesses and API formats. It exercises account-wide holds and published model-specific monthly dollar equivalents.

## Changes

1. Implement the bounded read-only `GET https://opencode.ai/inference/go/v1/usage` with a bearer key resolved from the subscription's external reference. Normalize the `rolling`, `weekly` and `monthly` meters from their `percent`, `resetsAt` and status fields. Preserve the original timestamp of a retained usable reading. Refresh is shared per subscription across its routes, with redacted failure diagnostics and no model turn. *S56-AC-1.*
2. Document and validate an example with Anthropic-compatible and OpenAI-compatible routes sharing one account and pool. Record published per-model monthly dollar equivalents as shared-allowance metadata. Document Go's stable `x-opencode-session` or accepted native session header for model requests and use the S50 capability checks for each route. *S56-AC-2.*

## Gate

- **S56-AC-1** — One authenticated fixture read updates the three account-wide meters with their reported resets and normalized status and utilization. Omitted, malformed, timed-out, unauthorized and unentitled responses establish no new headroom. Concurrent consumers on different routes share one bounded refresh. Diagnostics contain no bearer key. *Verify:* fake HTTP quota source test.
- **S56-AC-2** — Two model routes using different harnesses and API formats resolve to one subscription and pool. A monthly hold affects both routes. The published per-model dollar equivalents remain distinct metadata on that subscription and create no additional allowance. *Verify:* offline config and selector fixture.

## Risks

- Go can fall back to a paid balance when that option is enabled. The subscription example requires the owner to disable paid fallback so use between quota refreshes stays within the subscription. Metered use requires an explicitly configured metered route subject to spend checks.
- The provider can change supported models and allowance figures. The example and tests use provider fixtures and the operator supplies current model metadata. [OpenCode Go documentation](https://opencode.ai/docs/go/)
