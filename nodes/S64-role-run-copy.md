# S64 — role-run-copy

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S47 | none | M |

**Owns:** New `plugin/skills/node/run-in-copy.py`, `plugin/skills/node/run-in-copy.test.sh`, `plugin/skills/node/skill-s64.test.sh`, `scheduler/run-session-s64.test.sh`, their fixtures and Makefile `TESTS` entries. Bytecode suppression in `plugin/skills/node/check-coverage.py`, `check-owns-diff.py` and `owns.py` and in `plugin/hooks/claude_code.py` and `codex.py`. The sentences on copied runs, bytecode and cache cleanup in `plugin/agents/`, `.claude/agents/`, `plugin/skills/node/SKILL.md`, the **Tests:** line of `AGENTS.md` and the bytecode section of `scheduler/harnesses/README.md`.
**Resolves:** #518

## Purpose

A guarded role runs tests and gates on the exact candidate without creating, changing or deleting anything in its worktree that the result check judges, so a valid change is not rejected over a Python cache. The result check, the role boundaries, rollback, retry and rung limits, timeouts and every assertion stay as they are. No bytecode is allowed into protected paths.

Rejected role results have named caches that appeared in the worktree and caches from before the session that the role deleted. The causes found are these. Tests import modules from the checkout with `python3 -I`, including a test a tester has just written. `-I`, `-E` and a cleared environment drop `PYTHONDONTWRITEBYTECODE`. `py_compile` writes bytecode even with `-B`, and the repository's implementer definition asks for it. The ownership checkers and the guard adapters import their siblings without suppressing bytecode. A role cleans up with a search for every `__pycache__` folder.

## Tests

- `plugin/skills/node/run-in-copy.test.sh` runs the helper directly on scratch repositories with linked worktrees: staged, unstaged, untracked, deleted, ignored and tracked-but-ignored files, executable files, symbolic links, a subfolder as the working folder, failing, signalled and terminated commands, and each refusal. It records the source worktree, index, refs and configuration before and after. It also runs the Python launch matrix and the direct checkers and adapters from a fresh copy of the checkout.
- `scheduler/run-session-s64.test.sh` runs the real `run-session.sh`, result check and guard with the fake harness in disposable checkouts that hold the real role policy and forge world module, with no network and no real login state.
- `plugin/skills/node/skill-s64.test.sh` asserts the operative sentences. It asks for no mutation sweep.

## Changes

1. Add `run-in-copy.py`, run as `python3 -I -B run-in-copy.py -- <command> [args]` from a folder in a git worktree. It makes its own scratch folder under `TMPDIR` and in it a repository with the worktree's `HEAD`, branch, history, local branches, `origin` remote-tracking refs, index and working files (tracked, and untracked but not ignored). It runs the command unchanged in the matching folder of that copy, passes its input, output and exit status through, and names `HEAD` and the tree of the copied working files on stderr first. It removes only that scratch folder, after success, failure and termination. *S64-AC-1, S64-AC-2.*
2. Add the guarded regression through the session runner. *S64-AC-3.*
3. Make the ownership checkers and the guard adapters suppress bytecode before their first local import. *S64-AC-4.*
4. Give the instructions to the roles that need them. The node skill puts the helper's absolute path in each role prompt. The plugin's role definitions, which serve any repository, say when to use the helper, how to write and run Python without bytecode and what may be removed. The repository's `AGENTS.md` and role definitions say that role sessions run red targets and the quick gate through the helper. Replace the implementer's `py_compile` check with a syntax check that writes nothing. Point the S47 section of the harness notes at the helper. *S64-AC-5.*
5. Run the frozen commands that the S47 audit lists through the helper and record the results. *S64-AC-6.*

## Gate

- **S64-AC-1** — The command sees the candidate exactly: the same `HEAD` commit and branch, the same staged, unstaged and untracked changes and deletions, the same file bytes, modes and link targets, `origin/main` at the same commit, and no ignored file that is not tracked. The helper names that commit and working tree, runs the command from the matching folder and returns its stdout, stderr and exit status, a signal as 128 plus its number. *Verify:* `sh plugin/skills/node/run-in-copy.test.sh`.
- **S64-AC-2** — The source worktree's files, ignored ones with their times included, its index, refs and git configuration are as before after a passing, failing or terminated command, even one that writes, deletes and commits in the copy. Only the helper's own scratch folder is removed, and a sibling under `TMPDIR` survives; a folder it cannot remove is named on stderr. With no command, outside a worktree, with an argument that names a path inside the source worktree, or when the scratch folder or copy cannot be made, it exits 125 with a `run-in-copy: error:` line and runs the command nowhere. *Verify:* `sh plugin/skills/node/run-in-copy.test.sh`.
- **S64-AC-3** — Through the real session runner and result check, a role that imports the forge world module with `python3 -I` by way of the helper keeps its allowed change, with no violation, after a passing and after a failing command, both with no cache beforehand (none appears) and with one (its bytes and time are unchanged). Controls are still rejected, each naming the path, with `HEAD` and tracked files restored and the failed result kept: the same import run directly in the worktree, deleting the pre-existing cache, and writing and deleting a fixture file. *Verify:* `sh scheduler/run-session-s64.test.sh`.
- **S64-AC-4** — With `PYTHONDONTWRITEBYTECODE=1`, an import writes no cache by itself and writes one under `-I`, `-E` and a cleared environment; `-B` prevents it in each; `py_compile` writes one with `-I -B`. Running `check-coverage.py`, `check-owns-diff.py` and each guard adapter with `python3 -I` from a checkout with no cache leaves none. The PR records, for the rejected results of C09 and D39 named in issue #518, which launch wrote the cache, from retained logs or a replay, or says what was tried and that it is not determined. *Verify:* `sh plugin/skills/node/run-in-copy.test.sh` and the record in the PR.
- **S64-AC-5** — The plugin's tester, implementer and reviewer definitions say: run through the helper any command that can write into the worktree something the result check judges; record the command itself, which `TDD-Red-Target` also names, and its output and status; treat the helper's 125 as neither RED nor GREEN; use `-B` for direct Python commands and in new tests that import checkout modules, since `-I`, `-E` and a cleared environment drop the variable; never use `py_compile` on checkout files; remove only scratch the session made, and never search for and delete caches or ignored files. The node skill puts the helper's path in each role prompt. This repository's `AGENTS.md` and role definitions say that role sessions run red targets and the quick gate through the helper, and none asks for `py_compile`. *Verify:* `sh plugin/skills/node/skill-s64.test.sh`.
- **S64-AC-6** — Each command the S47 audit in `scheduler/harnesses/README.md` lists as leaving bytecode is run through the helper at the candidate commit, from a checkout with no cache and from one with a cache. It ends as it does in a clean detached clone and leaves the source checkout unchanged. A command that fails in both is recorded with its first failing line. *Verify:* the per-command record in the PR, with commit, command, status and before and after listings of ignored files.

## Risks

- This node's own role sessions start with the old instructions, which the live checkout supplies. The build's role prompts ask for `-B`, copied runs and no cache deletion.
- A repository whose tests need installed ignored files, such as a dependency folder, cannot run them in the copy. Its `AGENTS.md` decides how to run them; the helper copies no ignored file.
- The Codex reviewer's read-only sandbox has no writable scratch, so the helper exits 125 there. The sandbox is not widened.
- A path under the scratch folder is longer or lies elsewhere than in the worktree, which some loop tests have been sensitive to. S64-AC-6 and CI keep the real commands as the check.
- What the command writes stays in the copy and goes with it. A role keeps a log by redirecting outside the helper.
- A direct import in the worktree is still rejected. The instructions lower how often it happens and do not weaken the check.
- S60 edits the node skill and the harness notes too. Whichever merges second keeps both sets of sentences.
- The role guard refuses `AGENTS.md` to role sessions, so the orchestrator commits that line.
