# Real Codex output (S29)

Real `codex exec --json` output, not built by hand (unlike the fixtures one folder up, which S25 built from Codex's
schema): `codex-cli 0.175.0`, model `gpt-6.2-sol`, on the owner's ChatGPT login, from the unattended run S29 recorded
through `scheduler/run-session.sh` under `SCHED_HARNESS=codex`, on a scratch repository and the fake forge. Both files
are the raw stream (`session.jsonl`) of a session, unedited. Read by `scheduler/harness-s29.test.sh` (S29-AC-3).

- `node-x01-sync.jsonl`: a node build (`$node X01`) that stopped at its first `git merge`: the session found and read
  the node skill, then `git merge --no-edit origin/main` failed (the worktree's git metadata was read-only under the
  `workspace-write` sandbox), it wrote `QUESTION.md` and ended. Four commands, no role dispatched.
- `triage-1.jsonl`: an issue triage (`$triage 1`) that completed: eleven commands, a spec branch in a new worktree, a
  spec PR and a comment on the issue (fake forge).
- `node-x01-rerun.jsonl`: the rerun after the sandbox fix (the argv names the linked worktree's own git dir), a completed
  node build (`$node X01`): it merged, committed RED and GREEN, dispatched four subagent threads and opened a PR on the
  fake forge.
- `triage-1-rerun.jsonl`: the rerun's issue triage (`$triage 1`), completed.
