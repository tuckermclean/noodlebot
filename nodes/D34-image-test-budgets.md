# D34 — image-test-budgets

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D03, D06 | D35 | S |

**Owns:** the in-image `make test` step and its budget comment in `.github/workflows/image.yml`, and added checks for that step and its publication gate in `container/container.test.sh`.
**Resolves:** #445

## Purpose

D34 makes timing budgets advisory and keeps every failed check blocking publication. D35 restores suite health. A push to `main` publishes the image to GHCR after the complete suite passes inside the built image and the smoke and manifest checks pass. The image workflow reports timing overruns on pull requests and pushes while preserving the failure exit from `make test`. The suite runs once against the same image that the push job publishes.

## Tests

- Extend `container/container.test.sh` with workflow checks for the in-image command, budget settings and publish dependency. Run the test step's shell command with a stub `docker` that returns a controlled status to check that the step propagates failure. Keep the existing assertions.
- Record the image workflow's run on the node PR. Compare the test runner's `TIME` file list with the checked-out Makefile's `TESTS` list, and record the `TOTAL` line, any `SLOW:` lines and the conclusions of the in-image test, smoke and manifest steps.

## Changes

1. In `.github/workflows/image.yml`, run the full, unsharded `make test` inside the built image with `SITE_TESTS=required` on both supported events. Set timing thresholds of 60 seconds per file and 360 seconds for the suite as advisory diagnostics and omit `TEST_BUDGET_ENFORCE=1`. Keep the job timeout. Add a comment explaining that the sharded `test.yml` workflow enforces time budgets in PR review, and the image workflow verifies the full suite in the built image. *D34-AC-1, D34-AC-3.*
2. Propagate the in-image command's exit status to the workflow. Save and upload the tested image only after the test job's checks pass on a push to `main`, and require that job to succeed before the push job publishes the commit SHA and `latest` tags. *D34-AC-2.*

## Gate

- **D34-AC-1** — Both image workflow events run one in-image invocation of `make test` with `SITE_TESTS=required`, the default Makefile test list, no shard, and advisory budgets of 60 s per file and 360 s total. Budget overruns produce `SLOW:` lines and permit a passing suite to exit successfully. A failing test causes a nonzero exit. *Verify:* `sh container/container.test.sh` for the workflow settings, and the existing D03 runner checks in `sh scheduler/runtests.test.sh` for the exit behavior.
- **D34-AC-2** — A nonzero exit from the container fails the test step and its job. Saving and uploading the image require successful checks on `main`, and the publish job depends on success of the test job and consumes its tested image artifact. The push job runs only for pushes to `main` and retains both GHCR tags. *Verify:* `sh container/container.test.sh` with the stub command and the workflow dependency checks.
- **D34-AC-3** — The node PR's image run executes the full in-image suite once with each test file in the Makefile's `TESTS` listed once in the runner's `TIME` output and the site suite executed. Timing overruns are advisory. Any failing check fails its step and job. *Verify:* link the PR image run and record every failure with its log on issue #451. Compare step and job conclusions with the logs and use the AC-2 stub for the failure path if all checks pass.

## Risks

- A slow suite can still reach the image test job's 45-minute timeout. The timing lines show growth in completed runs.
- Suite failures can block publication until D35 lands. Verify publication resumes on the first green push to `main` containing D35. Check that run for both GHCR tags after the test job succeeds.
