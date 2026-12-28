# S44 — codex-result-text

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S42 | S43, S50 | S |

**Owns:** the successful turn's closing text in the Codex event adapter in
`scheduler/harnesses/codex.py`, a focused adapter test and its fixture, the test's line in
`Makefile`, the Codex result event description in `scheduler/harnesses/README.md`, and the
Codex result subtype check in `scheduler/loop.sh`'s model refusal reader.
**Resolves:** #345

## Purpose

A successful Codex role session returns its final report through the existing S33 result path.
A real Codex reviewer completed a read-only check and passed S36's result check. Its raw stream
contained an `agent_message` in the `final_answer` phase, while the successful normalized result
had null text. The orchestrator reads that result field when it gathers a role report.

## Tests

- One focused offline adapter test using the shape of a real Codex JSONL trace. Cover an
  intermediate assistant message, a tool result, a multiline final answer longer than the
  display event limit, and succeeding, failing, resumed and incomplete turns.
- Replay the reviewer trace through the adapter and show that the existing role-report reader
  receives the final answer verbatim. The demonstration of a complete reviewed node is S43.

## Changes

1. Record the Codex CLI's final answer from the current turn in the successful result's
   `text` field without the shortening or whitespace folding used by display events.
   Intermediate text and tool output do not become a final answer. A turn without an
   identifiable final answer leaves successful result text null. If supporting a different
   CLI event shape, identify its final-answer signal in a recorded fixture. *S44-AC-1.*
2. Preserve turn boundaries across failures, restarts and resumed attempts. Keep error
   result text, usage-limit behavior, and existing tool events. Live translation and rebuild
   from the raw log produce equivalent results. *S44-AC-2.*
3. Show that the existing S33 report reader receives the recovered multiline answer.
   The handoff preserves S36's result check and S42's hooks. *S44-AC-3.*

## Gate
- **S44-AC-1** — For a successful Codex turn, the normalized result contains the complete, verbatim final answer. Intermediate assistant text and tool output do not populate that field, and a successful turn without a final answer retains null text. *Verify:* the focused Codex adapter test.
- **S44-AC-2** — A failed or incomplete turn cannot leak its text into a later result, including across a resumed attempt. Error text, usage-limit events, and tool events retain their existing semantics, and the rebuilt results match live recording. *Verify:* the focused Codex adapter test and affected harness regression tests.
- **S44-AC-3** — The unchanged S33 role-report reader retrieves a Codex reviewer's final answer from a replay of its real trace. Guard registration and the result check continue to apply, and the quick gate passes. *Verify:* recorded trace replay and quick-gate output.

## Risks

Current Codex traces distinguish final answers from progress text. Treat a trace without a
verified final-answer signal as incomplete evidence. A successful process exit alone does
not establish a reviewer verdict.
