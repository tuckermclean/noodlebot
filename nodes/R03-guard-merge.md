# R03 — guard-merge

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | R01, R02, S42 | none | S |

**Owns:** the role guard's judgment of `git commit` during a merge in `plugin/hooks/guard.py`; `plugin/hooks/guard-merge.test.sh` (new) and its line in the `Makefile`'s `TESTS`.
**Resolves:** #461

## Purpose
After this node a role can commit a merge from `main` that carries test or spec files it may not write, when git itself produced their content. The guard excuses a staged path only when git's own merge of the two commits gives exactly that result without a conflict. A conflict resolution or an edit of such a path is still refused.

## Tests
- `plugin/hooks/guard-merge.test.sh` (new): each case builds a scratch repository with real branches, merges with `--no-commit` or stops on a conflict, and asks `guard.py` for its decision on a `git commit` command. It covers the allowed and refused cases of the criteria.
- The existing `plugin/hooks/guard.test.sh`, `guard-git.test.sh`, `guard-shell.test.sh` and `guard-s33.test.sh`, unchanged, give the same `PASS:` lines at the node's base and head.

## Changes
1. **Git's own merge.** While `MERGE_HEAD` names one commit, the guard computes git's merge of `HEAD` and that commit without touching the index or the work tree (`git merge-tree --write-tree`), and leaves out of the staged paths it judges each path that this merge does not report as conflicted and whose staged mode and content, or absence, equal the merge's. *R03-AC-1, R03-AC-2.*
2. **Everything else is still judged.** While `MERGE_HEAD` exists, the staged paths are listed with rename detection off, so a removal is never hidden behind a similar added file. The paths that the same command adds, removes or names to commit are judged as today, whatever the index holds for them. *R03-AC-3, R03-AC-4, R03-AC-5.*
3. **No excuse on doubt.** When `MERGE_HEAD` names more than one commit, or git cannot compute the merge or be read (a failed or timed-out command), no path is excused. A failure here never raises: the guard's entry point allows a command on an internal error. *R03-AC-5.*

   The guard also excuses less where its own checks cannot show an excuse is safe: when the merge has any conflict, a removal of a path that `HEAD` does not hold as every merge base does; when a conflicted path has a `~` (a file git moved aside); when the guard's root is below the top of the repository; and, for the paths the same command handles, when they reach a staged path through a directory, `mv` or `stage`, or cannot be known (all excuses are then dropped). *R03-AC-3, R03-AC-4, R03-AC-5.*
4. **The guard's header comment** states the rule for a commit during a merge. *R03-AC-1.*

## Gate
- **R03-AC-1** — In a merge stopped on a conflict in a non-test file, then resolved and staged, `git commit` is allowed for the orchestrator when the incoming commit changed, added and removed test files the branch had not touched, and for the implementer when it also carries such spec files. *Verify:* `sh plugin/hooks/guard-merge.test.sh`.
- **R03-AC-2** — A test file that the two sides changed in different places, which git merges without a conflict into a result that differs from both parents, does not cause a refusal when staged as git merged it. *Verify:* `sh plugin/hooks/guard-merge.test.sh`.
- **R03-AC-3** — In a merge, the orchestrator's `git commit` is refused, naming the path, when the staged result of a test path differs from both `HEAD` and git's merge: a line edited in a test file the incoming commit changed, a new test file that neither parent has, a test file only the branch changed replaced by the incoming version, or a test file only the branch added removed, also when the incoming commit adds a file similar enough for git to report a rename. *Verify:* `sh plugin/hooks/guard-merge.test.sh`.
- **R03-AC-4** — A test path that git's merge reports as conflicted is never excused: a staged resolution that differs from `HEAD`, whether it takes the incoming side whole, keeps both sides' lines or removes a file one side modified and the other removed, is refused. *Verify:* `sh plugin/hooks/guard-merge.test.sh`.
- **R03-AC-5** — No path is excused that the same command adds, removes or names to commit, and none when there is no `MERGE_HEAD`, when it names more than one commit, or when git cannot compute the merge (unrelated histories); the existing guard tests pass unchanged. *Verify:* `sh plugin/hooks/guard-merge.test.sh` and the unchanged `PASS:` lines of the four existing `plugin/hooks/guard*.test.sh` files.

## Risks
- When both sides conflict inside a test file, the guarded orchestrator cannot commit a resolution that differs from `HEAD`, for example keeping both appended test blocks as the node skill asks; someone else commits that merge.
- Putting a test file back to the branch's own version during a merge drops the incoming change, and the guard does not judge it: the path is not staged against `HEAD`, as before this node.
- The guard judges the index before the command runs. A command that changes a test file by `git checkout` or `git restore` and commits in the same call is judged on the earlier index, as outside a merge.
- The excuse covers whatever the merged commit carries, from `main` or any other ref. `git merge` and `git merge --continue` already commit without the guard judging the paths; the guard is a guardrail for cooperative agents, not a sandbox.
- `git merge-tree --write-tree` needs git 2.38 or later; with an older git no path is excused and the refusal stays as before. A merge made with a strategy option (`-X theirs`) differs from git's plain merge where it chose a side, so those test paths are refused.
- In a clean merge where the incoming commit renames a test file the branch changed, removing the new name drops the branch's change unjudged: the old name's absence is git's merge and the new name is not in `HEAD`.
- In a conflicted merge, a clean incoming rename or removal of a test file the branch changed is refused.
- A command that changes the index in a way the guard does not recognise (for example through `xargs`, `bash -c` or `git update-index`) and commits in the same call is judged on the earlier index.
