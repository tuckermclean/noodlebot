# D37 — root-file-deleter

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D35, D36 | none | M |

**Owns:** the script or test code the diagnosis shows removes files from the top folder of a checkout, with its regression case; a comment in `.github/workflows/image.yml` that makes the image job run on the node's PR.
**Resolves:** #471

## Purpose
No test run loses `.containerignore` or `.gitignore`. The code that removes them is found from what CI records, corrected there, and repeated runs show that the loss is gone.

## Tests
- A regression case for each cause found, beside the test file of the script it concerns. It runs the code under the recorded condition in a scratch folder that holds a tracked dotfile, never in a checkout a session works in. An existing test line changes only with the owner's approval.

## Changes
1. **Inventory.** The losses at the start, each a `LOST missing: .containerignore .gitignore` line of the check in `runtests.sh`, on the code of PR #474 with `TEST_JOBS=4` in the image; five of 44 CI runs lost the files. The files that could have removed them are the one that ended and those started and not yet reported:

   | CI run | Job | Ended | Started and not yet reported |
   |---|---|---|---|
   | 52597713824 | image | `loop-s03` | `loop-s01-closed`, `loop-s01-fail`, `loop-s01-takeover` |
   | 52598281421 | image | `report-s21` | `loop-s25`, `loop-s18`, `usage-s18` |
   | 52615595165 | image | `loop-s01-fail` | `loop-s03`, `loop-s01-closed`, `loop-s01-takeover` |
   | 52615883254 | image | `loop-s45` | none |
   | 52616161994 | `test (2)` | `loop-s45` | none |

   No file is in every window. The cause is therefore not one test file's own lines: it is code that several files run (a scheduler script, a shared helper or fake), a process that outlives its file, or more than one cause. *D37-AC-1.*
2. **Recording.** The loss shows in CI, and ten local runs under D36 did not reproduce it, so the diagnosis records removals where it happens: commits on the node's branch make its CI runs report, for each removal or rename of a tracked top-folder file, the process (command line, working folder, its chain of parents and the test file whose `NBRT_` mark it carries). A Linux audit watch on the runner (it sees the container's processes too), `strace -f` or a wrapper of `rm` first on `PATH` are ways to do it; a wrapper sees only `rm`. These commits may touch the workflows and `runtests.sh`, and none of that stays in the final diff. A lead from D36, not a diagnosis: losing the top folder's dotfiles and no folder fits a non-recursive `rm -f .*` there, as `rm -f "$prefix".*` runs with an empty prefix. *D37-AC-1.*
3. **Correction.** Each demonstrated cause is corrected at its source. Putting a file back, running the suite in a copy of the checkout or skipping a test hides the loss and does not correct it. *D37-AC-2.*
4. **Repeat runs.** The image job runs on a PR only when the PR changes one of its paths, so the node's PR holds a comment change in `image.yml`. A repeat run is an empty commit on the branch, which runs both workflows; `ci rerun` repeats only failed jobs. *D37-AC-3.*

## Gate
- **D37-AC-1** — The PR records the losses of Change 1 and any later one with their run URLs and `LOST` lines, and one of two outcomes. Found: it names the code that removes the files and the condition under which it does, shown by a recorded removal (command line, working folder, process chain, test file) or by a case that reproduces the loss from that condition, and says which recorded windows this explains and which it does not. Not reproduced: twenty consecutive runs of the image job with removals recorded, with the test shards of the same heads, each reach their `TOTAL` line with no loss, the record lists what was examined, and the issue is then closed as not reproduced. *Verify:* review of the PR's record against the named CI runs.
- **D37-AC-2** — Each cause found is corrected so that under its condition no file outside that code's own is removed, and its regression case fails at the base commit and passes at the head. With no cause found, no scheduler or test code changes. *Verify:* each regression case run at the base and at the head, and the PR diff.
- **D37-AC-3** — With a cause found, twenty consecutive runs of the image job on the node's final code, with the three test shards of the same heads, each reach their `TOTAL` line and print no `LOST` line; a loss in them is a further cause under D37-AC-1. With no cause found, the runs of D37-AC-1 serve. In both cases the check of D36 and the D06 checks are unchanged and nothing puts a removed file back. *Verify:* the CI logs, their URLs recorded, and the PR diff.

## Risks
- The loss is intermittent: it showed in 4 of about 22 image runs and 1 of about 22 shard runs. Twenty clean image runs would be unlikely at that rate (about 2 in 100) but do not prove it gone; the D36 check stays.
- Recording changes timing and may hide the loss while it is on.
- A test that fails can stop before it reaches the removing code, so a run with many failed files says less than a passing one.
- A case that reproduces the loss deletes dotfiles for real. In the wrong folder it takes a worktree's `.git` file with them.
- The twenty repeats cost about 27 minutes of image job each; they can run at once.
