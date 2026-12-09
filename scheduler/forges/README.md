# Forges

`scheduler/forge.py` is the one interface the scheduler's core uses to reach the code forge (G04). A backend is a class
`Backend(path)` with a method per operation, named `<family>_<op>` with `-` as `_`; GitHub's is `forges/github.py`
(the `gh` CLI; its operations are in the parts `forges/github_<part>.py`, each compiled into github.py the first time a
process calls one of its operations, so a process compiles only what it uses: no bytecode is written), the fake forge's
is `testdata/forge/fake.py` (a folder of JSON files). A forge is named `owner/name` or `github:owner/name` (GitHub) or
`fake:<state folder>`; any other `<x>:...` is an unknown forge (exit 2).

Python: `f = forge.open(spec)`, then `f.<family>_<op>(**kwargs)`. CLI: `python3 -I scheduler/forge.py [--repo SPEC]
<family> <op> [--opt value ...]` prints one JSON document (the CLI's code is `forges/cli.py`, compiled into forge.py when
it runs: a process that uses only the Python interface does not compile it). Exit 1: the call failed (one line on stderr, nothing on
stdout, never an empty result); 2: usage error, unknown forge or a rejected value (`forge.BadValue`, see Accepted forms); 3: the forge lacks a capability
(`forge <name> lacks <capability>`); 4: the reviewer profile refuses the operation (`forge.Refused`, see The reviewer profile). Capabilities: `visibility` (repo visibility), `pin` (issue pin, issue unpin),
`resolve_threads` (pr resolve-thread), `site` (site publish), `auto_merge` (pr auto-merge, pr auto-merge-off); every other operation is always available, and the core
refuses an operation whose capability is off before the backend is called.

Two helpers outside the operation table turn an `origin` remote URL into something without a forge call (module
functions of `forge.py`; the GitHub backend does the parsing): `commit_link(url, sha)` (CLI: `forge.py remote-commit-link URL SHA`,
exit 1 when the URL is no repository the forge knows; version.sh's signature link) and `repo_of_remote(url)` (nodes.py's
repository when `$NOODLEBOT_FORGE_REPO` is unset).

Credentials (GitHub): a `GH_TOKEN` in the caller's environment is used as given; else the token script named by
`NOODLEBOT_FORGE_TOKEN_SCRIPT` runs once per process and repository (one exception: `ci dispatch` runs it again before each runs listing it polls, a token lasts an hour; a caller's `GH_TOKEN` stays as given) (`<script> <owner/name>`), the token kept in memory;
else no token (`gh` uses its own login). A failing token script is not run again in that process either: every later
call for the repository fails with the same error. The token reaches `gh` and `git` only through the child's
environment, never an argument, output, log, file or Git configuration.
The loop exports `NOODLEBOT_FORGE_TOKEN_SCRIPT` for its own helpers; a session does not have it: `run-session.sh` unsets it
and exports `NOODLEBOT_FORGE=scheduler/forge-cli.sh`, the wrapper that sets it for its own process only: a value the
caller set is kept; else `~/.config/noodlebot/token` when that file is executable; else it stays unset (no token).

## Inventory

Every place the core (everything under `scheduler/` and `plugin/` but tests, test data and these backends) reaches the
forge or names a forge URL, at this node's base (G02 and G03 merged), with the interface operation that replaces it.

| Call site | Operation | Reads |
|---|---|---|
| `scheduler/loop.sh:123` | `repo default-branch` | no call today (`git clone` on this line checks out the default branch itself); an interface operation sessions use to name the branch, listed against the clone it accompanies |
| `scheduler/loop.sh:123` | `repo clone-url` | the repository's clone URL (git clone) |
| `scheduler/loop.sh:211` | `repo visibility` | `private` of the repository (vis_ask) |
| `scheduler/loop.sh:1374` | `pr list` | merged PRs: number, head branch (merged-prs.tsv) |
| `scheduler/loop.sh:1376` | `pr list` | open PRs: number, head branch, head SHA, author is a bot, mergeable (open-prs.tsv) |
| `scheduler/loop.sh:1380` | `pr list` | closed PRs: number, head branch, closed time, merged or not (closed-prs.tsv) |
| `scheduler/loop.sh:992` | `site publish` | the site's files, sent to the gist (site.py publish, with the gist token) |
| `scheduler/deploy.sh:218` | `ci runs` | the CI workflow's push runs for a commit and branch: status, conclusion, id |
| `scheduler/status.sh:97` | `pr list` | open PRs but dependabot's: number, title |
| `plugin/skills/triage/nodes.py:62` | `pr list` | open PRs: number, head branch (spec PRs) |
| `plugin/skills/triage/nodes.py:111` | `pr list` | all PRs: number, state, head branch (node PR state) |
| `scheduler/report.py:673` | `issue list` | issues with the status label, by state |
| `scheduler/report.py:687` | `issue view` | an issue's state |
| `scheduler/report.py:698` | `issue list` | open issues with the status label |
| `scheduler/report.py:709` | `label ensure` | the status label |
| `scheduler/report.py:714` | `issue create` | the day's log issue |
| `scheduler/report.py:740` | `issue view` | an issue's node id (for pin) |
| `scheduler/report.py:741` | `issue pin` | pin the new log issue (GraphQL pinIssue) |
| `scheduler/report.py:741` | `issue unpin` | unpin the replaced log issue (GraphQL unpinIssue, the same line) |
| `scheduler/report.py:787` | `issue close` | the rolled-over log issue |
| `scheduler/report.py:844` | `issue list` | open issues with the status label |
| `scheduler/report.py:857` | `issue close` | a stale log issue |
| `scheduler/report.py:893` | `issue comments` | an issue's comments since a time |
| `scheduler/report.py:1019` | `issue comment` | a comment on an issue |
| `scheduler/report.py:1061` | `label ensure` | the unit label |
| `scheduler/report.py:1067` | `issue list` | open issues with the unit label |
| `scheduler/report.py:1073` | `issue create` | a unit issue |
| `scheduler/report.py:1255` | `issue comments` | an issue's comments |
| `scheduler/report.py:1349` | `issue react` | a +1 reaction on an answered comment |
| `scheduler/report.py:1361` | `issue comments` | an issue's comments since a time |
| `scheduler/report.py:1399` | `issue react` | a +1 reaction on a comment |
| `scheduler/report.py:1411` | `issue comments` | an issue's comments since a time |
| `scheduler/report.py:1592` | `issue view` | an issue's state |
| `scheduler/report.py:1596` | `issue reopen` | reopen an issue |
| `scheduler/report.py:1628` | `issue view` | an issue's state |
| `scheduler/report.py:1638` | `issue close` | close an issue |
| `scheduler/report.py:1710` | `issue comments` | a PR's conversation comments, page by page |
| `scheduler/report.py:1756` | `commit checks` | the check runs of a commit: name, status, conclusion |
| `scheduler/report.py:1841` | `pr list` | open PRs (REST list) |
| `scheduler/report.py:1865` | `issue comments` | an issue's comments |
| `scheduler/report.py:1920` | `issue edit` | an issue's body |
| `scheduler/issues.py:29` | `issue events` | an issue's events: who labelled it |
| `scheduler/issues.py:69` | `issue list` | open issues with the noodlebot label, oldest first |
| `scheduler/issues.py:93` | `label ensure` | the done label |
| `scheduler/issues.py:98` | `label add` | the done label on an issue |
| `scheduler/issues.py:100` | `label remove` | the noodlebot label from an issue |
| `scheduler/labels.py:42` | `label list` | the repository's labels, page by page |
| `scheduler/labels.py:59` | `label ensure` | the noodlebot labels |
| `scheduler/feedback.py:130` | `pr comments` | a PR's conversation comments (every page) |
| `scheduler/feedback.py:130` | `pr line-comments` | a PR's line comments (every page) |
| `scheduler/feedback.py:130` | `pr reviews` | a PR's reviews (every page) |
| `scheduler/site.py:362` | `repo url` | an issue's web URL |
| `scheduler/site.py:499` | `repo url` | an issue's web URL |
| `scheduler/site.py:612` | `site publish` | the gist PATCH with the site's files (gh_patch) |
| `scheduler/api.py:423` | `repo url` | an issue's web URL (a pure function, no call) |
| `scheduler/api.py:731` | `repo url` | an issue's web URL (a pure function, no call) |
| `scheduler/nbctl.py:233` | `repo url` | an issue's web URL (a pure function, no call) |
| `scheduler/status.sh:22` | `repo url` | an issue's web URL |
| `scheduler/version.sh:24` | `repo url` | a commit's web URL (from the remote URL) |

## Credentials

Where the core fetches a token or runs a helper with one today; each becomes the interface's one rule (a caller's
`GH_TOKEN`, else the token script once per process, else none). The loop stops holding a tick token.

- Token script calls: `scheduler/loop.sh:218` (label step), `scheduler/loop.sh:1370` (the tick's PR lists),
  `scheduler/deploy.sh:214` (D07's CI-run lookup), `scheduler/status.sh:97` (open PRs).
- Helpers run with `GH_TOKEN`: `scheduler/loop.sh:220` (labels.py), `scheduler/loop.sh:411` and `scheduler/loop.sh:1427`
  (issues.py), `scheduler/loop.sh:972` (report.py), `scheduler/loop.sh:1626` (`fb_launch`: feedback.py), and
  `scheduler/loop.sh:992` (site.py publish with the gist token, the one `GH_TOKEN` a caller puts in the environment
  on purpose).

## The reviewer profile

`NOODLEBOT_FORGE_PROFILE` is read at each `forge.open()` and CLI start. Unset or empty is the default profile; `reviewer` is the
reviewer App's; any other value exits 2 with `unknown forge profile <value>` before any call or token script, on every backend.
Under `reviewer` the core (`forge.py`, before the backend is called, so every backend gets it) writes only `pr review`,
`pr reply`, `pr resolve-thread` and `pr dismiss-review`; every other operation that is not a known read is refused with exit 4
(`forge.Refused`; stderr `reviewer profile refuses <op>`), checked before the capability and value checks, with no call sent. The
reads are the repo, pr list/view/comments/reviews/line-comments/head-ref, issue list/view/comments/events, label list, commit checks
and ci runs/logs/artifact operations (`ci artifact` only downloads). A new operation is a write, so refused, until it is listed as a read.

Author checks: a `pr reply`, `pr resolve-thread` or `pr dismiss-review` goes through only for an item the reviewer's login wrote: a
reply's thread is judged by its starter (the root of the `in_reply_to` chain), a resolved thread by its first comment (GitHub: a
GraphQL read of the thread node), a dismissed review by its author. The read comes first and the write only when the author is
the login; anything else, or a reply's comment or a review that cannot be found, exits 4 `reviewer profile refuses <op>`; a thread that
cannot be read exits 1 (a forge error) for `pr resolve-thread`, with nothing written. The login is the first line of the
file `NOODLEBOT_FORGE_REVIEWER_LOGIN` names (default `~/.config/noodlebot/reviewer-login`, holding the App's `<slug>[bot]`), read at
each call; a missing or empty file exits 4 `reviewer profile has no login` for those three operations before anything is read or sent.

Token (GitHub): only the script `NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT` (`<script> <owner/name>`, once per process and repository, cached
apart from the default token). `NOODLEBOT_FORGE_TOKEN_SCRIPT` and a caller's `GH_TOKEN` are never used under the profile; with no
script, a failing one or one printing nothing the call exits 1 with `no reviewer App token`, before any `gh` call. The token reaches
`gh` through the child's environment only. The fake forge needs no token; its `forge.json` `bot` is the login of what it writes.

## GitHub argv forms

The GitHub backend keeps each call site's `gh` argv as it was, choosing among forms by the arguments of `pr list`; the
fields below are the arguments (not result keys: callers read the guaranteed keys only, `author`'s `is_bot` among them).

- `state=merged`, `fields=[number, head]`: `gh pr list --state merged --json number,headRefName -q ...` (loop.sh).
- `state=open`, `fields=[number, head, head_sha, author_is_bot, mergeable]`: `gh pr list --state open --json
  number,headRefName,headRefOid,author,mergeable -q ...` (loop.sh). `author_is_bot` is a field of this form only; of the `author` it gives only `is_bot` (`login` is null,
  `is_owner` false). `mergeable` is reliable only from this form and from `pr view`.
- `state=closed`, `fields=[number, head, closed_at, merged]`: `gh pr list --state closed --json
  number,headRefName,closedAt,mergedAt -q ...` (loop.sh). `merged` is a field of this form only; it gives `state`.
- `state=open`, `fields=[number, title]`: `gh pr list --state open --json number,title,author -q ...` (status.sh).
  status.sh's display form: it leaves out dependabot's PRs and its `title` is cut at 90 characters.
- The fields of a form match as a set (their order does not matter); the argv of a form is fixed.
- The four forms above read gh's `-q` output a line at a time as the shell does, and never refuse a line: only a
  non-zero gh exit fails the call. Every line is a row (in gh's order, none dropped), and each row also has `line`,
  the line exactly as gh printed it (without its newline), so a caller can write the loop's `merged-prs.tsv`,
  `open-prs.tsv` and `closed-prs.tsv` byte for byte (each row's `line` and a newline). The other keys split the line
  as `cut -d' '` does (one space separates fields): a missing or empty field is `null`; a line without a space is
  the `head` (`cut -d' ' -f2` passes it whole) with `number` `null`; a `number` that is not digits is `null`;
  `author_is_bot` and `merged` are `true` or `false` only for those words, else `null` (the loop counts a PR closed
  unmerged only on `false`); a closed row's `state` is `merged`, `closed` or `null` by `merged`. A status line that
  does not start with `#` (after spaces) has `number` `null` and the line, trimmed, as `title`.
- other `fields` without `author` (nodes.py): `gh pr list --json` of the matching gh fields, no `-q` (`auto_merge` is gh's `autoMergeRequest`, `labels` is `labels`).
- no `fields`, or `author` among them (report.py): `gh api -X GET repos/R/pulls?state=S&per_page=100` (further pages
  `&page=P`); `author_association` gives `is_owner`. `merged` and `closed` map to REST `closed`; `merged` keeps the pulls
  with a `merged_at`. The REST list has no `mergeable`, so `mergeable` is always `UNKNOWN` here (use `pr view`).
  `gh pr list` has no `authorAssociation` field, so it is never asked for.
- `limit` omitted (`None`): no `--limit` for `gh pr list`, every page for REST.

## Accepted forms

A value that reaches a request path, a query, a web URL or a git argument has one accepted form, checked in the
interface before the backend is called (so on every backend, and for `forge.web_url` and `forge.commit_link`, which do
their own check). Any other value is `forge.BadValue`, a `forge.ForgeError`, and the CLI's exit 2 (one stderr line
naming the option, nothing on stdout; `remote-commit-link URL SHA` too).

- `ci runs` `--workflow`: a workflow file name (`[A-Za-z0-9._-]+` ending in `.yml` or `.yaml`) or a numeric id (digits only).
- `ci dispatch` `--workflow`: the same form as `ci runs`. Each `--input` (Python: `input`, a list) is `name=value`, split at the first `=`: no `=`, an empty name or a name given twice is `forge.BadValue` naming `input`. `ci logs` `--attempt`: 1 or more.
- `commit checks` `--sha`: 4 to 64 hex digits (4 is git's shortest abbreviation); `commit_link(url, sha)` takes the same.
- `issue comments` `--since`: a UTC timestamp `YYYY-MM-DDTHH:MM:SSZ` with optional fractional seconds.
- `site publish` `--target`: a gist id, one or more letters and digits.
- `label remove` `--name`: not empty, not `.` and not `..`; any other name is percent-encoded as one path segment.
- `repo url` `--ref`: a number (an int or a digit string) for `issue`, `pr` and `run`; 4 to 64 hex digits for `commit`; `web_url(spec, kind, ref)` takes the same.
- `branch push` `--branch`: only `[A-Za-z0-9._/-]`, accepted by git's check-ref-format --branch rules (checked in Python, no git runs) and no leading `-`; so no `+`, `:`, `@`, `#` or `%`.
- `branch delete` `--branch`: `/`-separated segments of `[A-Za-z0-9._-]`, none empty, none starting with `.`, containing `..` or ending in `.lock`, and the name not ending in `.`; a well-formed name outside the throwaway prefix (`ci-probe/`) is refused (exit 1) before any call.
- `pr review` `--number`, `pr dismiss-review` `--number` and `--review`, `pr head-ref` `--number`: 1 or more (an int or a digit string).
- `pr review` `--commit`: 4 to 64 hex digits, as `commit checks --sha`. `--event`: `APPROVE`, `REQUEST_CHANGES` or `COMMENT`, nothing else. `--comments` (Python: `comments`, the CLI's `--comments-file` names a JSON file; kind `json`): a list of `{path, line, side, body}`, `path` and `body` strings, `line` 1 or more, `side` `LEFT` or `RIGHT` (default `RIGHT`).

An argument that names a local file or folder (`site publish --input`, `branch push --path`) has the kind `path` in the
operation table (`forge.py`'s `_OPS`); the CLI parses it as a string and it is not checked as a value.

## Operations

`pr review --number N --commit SHA --event E --body-file F [--comments-file C]` posts one review at SHA with its inline comments, in one call, and gives `{"id", "state", "head", "url"}` (`state` is `APPROVED`, `CHANGES_REQUESTED` or `COMMENTED` for the events `APPROVE`, `REQUEST_CHANGES`, `COMMENT`; `head` is SHA). An inline comment outside the PR's diff fails the whole call (exit 1, the message names the comments) and leaves no review and no comment. `pr dismiss-review --number N --review ID --message-file F` sets that review to `DISMISSED` and gives the review as `pr reviews` does. `pr head-ref --number N` gives the ref (a JSON string) `git fetch <repo clone-url> REF` reads the PR's head from, a fork's too. `pr view` and `pr list` give `draft` and `fork` (booleans; `fork`: the head is in another repository than the base; `pr list --fields` takes `draft` and `fork`), and `pr reviews` gives each review's `commit` (the sha it was posted at, null when the forge does not say). `pr line-comments` gives each comment's `review` (the id of the review it was posted with, null when it has none; GitHub's `pull_request_review_id`).

`pr auto-merge --number N --head SHA` turns squash auto-merge on while PR N's head is SHA and gives `{"number", "auto_merge"}` as the forge reads it after the call. `auto_merge` is `{"method": "squash", "enabled_by": LOGIN}` (LOGIN is who turned it on: a bot's `<slug>[bot]`), or null when it is off. On GitHub, `GET /repos/R/pulls/N` gives the PR's node id and head: a PR at another head is a failed call (exit 1, one line naming both shas) and nothing is sent; otherwise one GraphQL mutation runs with `mergeMethod: SQUASH` and `expectedHeadOid` in its query and the node id and the sha as variables, so GitHub refuses a head that has moved. A refusal of a PR that can already merge (GitHub's clean status) is a failed call carrying the forge's message; a refusal because the repository does not allow auto-merge is the capability off (exit 3). `pr auto-merge-off --number N` turns it off (one `disablePullRequestAutoMerge`, and none for a PR with it already off) and gives `{"number", "auto_merge": null}`. `pr files --number N` gives `{"files": [{"path", "status", "previous_path"}], "complete"}`: every changed file over every page, both paths of a rename (`previous_path` is null unless the file was renamed), and `complete` false when the PR changes more files than the forge lists (GitHub lists at most 3000). `pr view` and `pr list` give `auto_merge` and `labels` (the label names, sorted) on every PR; `pr list --fields` takes both, and a bot's `enabled_by` is `<slug>[bot]` there too, as in `pr view` (gh's `--json` form gives the App as `app/<slug>`, which the backend names so).

`ci dispatch --workflow WF --ref REF [--input name=value ...]` makes one dispatch and gives `{"id": N}`, the id of the run it
started; the GitHub backend sends `ref`, `inputs` and `"return_run_details": true` (GitHub then names the run in its answer) as a JSON body on stdin (never as fields or arguments) and, when the
forge's answer does not name the run, lists the workflow's dispatched runs on the ref until exactly one new one appears
within `$FORGE_DISPATCH_WAIT` seconds (default 60; `$FORGE_DISPATCH_POLL` seconds between listings, default 2, at least 0.05; a value that is not finite and above 0 is the default). A full `--ref` (`refs/heads/X`, `refs/tags/T`) is sent as given, the listings filter by the short name. A runs listing that fails after the accepted dispatch is a failed call (exit 1) saying so, never a capability off. A run not
found says the dispatch was accepted and sends the caller to `ci runs`, two new runs are a failed call naming both; no id is
guessed. A forge that refuses the dispatch (403) lacks `ci_dispatch`. `ci artifact --run N --name NAME --dir DIR` unpacks the artifact NAME of run N into DIR (created with its parents when missing; an existing folder must be empty, else the call fails before any download) and gives `{"id", "name", "dir", "files"}`: the artifact's id, the name, DIR as given and the sorted `/`-separated paths of the files below DIR. The archive is read into a temporary file in `$TMPDIR` (the default folder, never DIR) and every entry is checked before anything is written: an absolute path, a `..` component or a link (any non-regular entry) refuses the archive. A missing artifact, a failed unpack and an expired artifact (the message says `expired`) are failed calls leaving no file and no folder the call created; a refused listing or download (403) lacks `ci_artifact`. `ci logs [--attempt N]` gives a list of
`{"id", "name", "conclusion", "log", "html_url"}`, of attempt N when given (an attempt the run lacks is a failed call, a
refused attempt listing lacks `ci_logs`), else of the latest attempt.

One row per operation of `forge.OPERATIONS`: the call each forge makes, linked to its API documentation. GitLab, Gitea
and Forgejo are on paper only (no backend until a node adds one); nothing here runs against them. GitLab calls a PR a
merge request (`iid`), Gitea and Forgejo share issue comments with pulls and mark merged pulls with a `merged` flag.

| Operation | GitHub | GitLab | Gitea | Forgejo |
|---|---|---|---|---|
| `repo visibility` | [`GET /repos/R` `.private`](https://docs.github.com/en/rest/repos/repos#get-a-repository) | [`GET /projects/:id` `.visibility`](https://docs.gitlab.com/ee/api/projects.html#get-single-project) | [`GET /repos/{o}/{r}` `.private`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGet) | [`GET /repos/{o}/{r}` `.private`](https://codeberg.org/api/swagger#/repository/repoGet) |
| `repo default-branch` | [`GET /repos/R` `.default_branch`](https://docs.github.com/en/rest/repos/repos#get-a-repository) | [`GET /projects/:id` `.default_branch`](https://docs.gitlab.com/ee/api/projects.html#get-single-project) | [`GET /repos/{o}/{r}` `.default_branch`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGet) | [`GET /repos/{o}/{r}` `.default_branch`](https://codeberg.org/api/swagger#/repository/repoGet) |
| `repo clone-url` | [`https://github.com/R` (built, no call)](https://docs.github.com/en/rest/repos/repos#get-a-repository) | [`http_url_to_repo` of the project](https://docs.gitlab.com/ee/api/projects.html#get-single-project) | [`clone_url` of the repository](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGet) | [`clone_url` of the repository](https://codeberg.org/api/swagger#/repository/repoGet) |
| `repo url` | [`html_url` forms `/issues/N`, `/pull/N`, `/commit/SHA`, `/actions/runs/ID` for a run (built, no call)](https://docs.github.com/en/rest/repos/repos#get-a-repository) | [`web_url` forms `/-/issues/N`, `/-/merge_requests/N`, `/-/commit/SHA`](https://docs.gitlab.com/ee/api/projects.html#get-single-project) | [`html_url` forms `/issues/N`, `/pulls/N`, `/commit/SHA`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGet) | [`html_url` forms `/issues/N`, `/pulls/N`, `/commit/SHA`](https://codeberg.org/api/swagger#/repository/repoGet) |
| `repo identities` | [owner from `owner/name`; bots carry `type: Bot`](https://docs.github.com/en/rest/users/users#get-a-user) | [`GET /user` of the token; `namespace.path`](https://docs.gitlab.com/ee/api/users.html#for-normal-users) | [`GET /user` of the token; `owner.login`](https://docs.gitea.com/api/1.22/#tag/user/operation/userGetCurrent) | [`GET /user` of the token; `owner.login`](https://codeberg.org/api/swagger#/user/userGetCurrent) |
| `repo permissions` | [`GET /repos/R` `.permissions` (`pull`, `push`, `admin`)](https://docs.github.com/en/rest/repos/repos#get-a-repository) | [`GET /projects/:id` `.permissions` (access levels)](https://docs.gitlab.com/ee/api/projects.html#get-single-project) | [`GET /repos/{o}/{r}` `.permissions`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGet) | [`GET /repos/{o}/{r}` `.permissions`](https://codeberg.org/api/swagger#/repository/repoGet) |
| `pr list` | [`GET /repos/R/pulls?state=` (or `gh pr list --json`)](https://docs.github.com/en/rest/pulls/pulls#list-pull-requests) | [`GET /projects/:id/merge_requests?state=opened, merged or closed`](https://docs.gitlab.com/ee/api/merge_requests.html#list-project-merge-requests) | [`GET /repos/{o}/{r}/pulls?state=` (`merged` flag on closed)](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoListPullRequests) | [`GET /repos/{o}/{r}/pulls?state=` (`merged` flag on closed)](https://codeberg.org/api/swagger#/repository/repoListPullRequests) |
| `pr view` | [`GET /repos/R/pulls/N` (`merge_commit` from `merge_commit_sha`, only when merged, else null)](https://docs.github.com/en/rest/pulls/pulls#get-a-pull-request) | [`GET /projects/:id/merge_requests/:iid`](https://docs.gitlab.com/ee/api/merge_requests.html#get-single-mr) | [`GET /repos/{o}/{r}/pulls/{index}`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGetPullRequest) | [`GET /repos/{o}/{r}/pulls/{index}`](https://codeberg.org/api/swagger#/repository/repoGetPullRequest) |
| `pr create` | [`POST /repos/R/pulls`](https://docs.github.com/en/rest/pulls/pulls#create-a-pull-request) | [`POST /projects/:id/merge_requests`](https://docs.gitlab.com/ee/api/merge_requests.html#create-mr) | [`POST /repos/{o}/{r}/pulls`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoCreatePullRequest) | [`POST /repos/{o}/{r}/pulls`](https://codeberg.org/api/swagger#/repository/repoCreatePullRequest) |
| `pr edit` | [`PATCH /repos/R/pulls/N`](https://docs.github.com/en/rest/pulls/pulls#update-a-pull-request) | [`PUT /projects/:id/merge_requests/:iid`](https://docs.gitlab.com/ee/api/merge_requests.html#update-mr) | [`PATCH /repos/{o}/{r}/pulls/{index}`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoEditPullRequest) | [`PATCH /repos/{o}/{r}/pulls/{index}`](https://codeberg.org/api/swagger#/repository/repoEditPullRequest) |
| `pr close` | [`PATCH /repos/R/pulls/N` `state=closed`](https://docs.github.com/en/rest/pulls/pulls#update-a-pull-request) | [`PUT /projects/:id/merge_requests/:iid` `state_event=close`](https://docs.gitlab.com/ee/api/merge_requests.html#update-mr) | [`PATCH /repos/{o}/{r}/pulls/{index}` `state=closed`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoEditPullRequest) | [`PATCH /repos/{o}/{r}/pulls/{index}` `state=closed`](https://codeberg.org/api/swagger#/repository/repoEditPullRequest) |
| `pr comment` | [`POST /repos/R/issues/N/comments`](https://docs.github.com/en/rest/issues/comments#create-an-issue-comment) | [`POST /projects/:id/merge_requests/:iid/notes`](https://docs.gitlab.com/ee/api/notes.html#create-new-merge-request-note) | [`POST /repos/{o}/{r}/issues/{index}/comments` (pulls share issue comments)](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueCreateComment) | [`POST /repos/{o}/{r}/issues/{index}/comments` (pulls share issue comments)](https://codeberg.org/api/swagger#/issue/issueCreateComment) |
| `pr comments` | [`GET /repos/R/issues/N/comments` (paginated)](https://docs.github.com/en/rest/issues/comments#list-issue-comments) | [`GET /projects/:id/merge_requests/:iid/notes`](https://docs.gitlab.com/ee/api/notes.html#list-all-merge-request-notes) | [`GET /repos/{o}/{r}/issues/{index}/comments`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueGetComments) | [`GET /repos/{o}/{r}/issues/{index}/comments`](https://codeberg.org/api/swagger#/issue/issueGetComments) |
| `pr reviews` | [`GET /repos/R/pulls/N/reviews` (paginated)](https://docs.github.com/en/rest/pulls/reviews#list-reviews-for-a-pull-request) | [`GET /projects/:id/merge_requests/:iid/approvals` and review notes](https://docs.gitlab.com/ee/api/merge_request_approvals.html#get-configuration-1) | [`GET /repos/{o}/{r}/pulls/{index}/reviews`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoListPullReviews) | [`GET /repos/{o}/{r}/pulls/{index}/reviews`](https://codeberg.org/api/swagger#/repository/repoListPullReviews) |
| `pr line-comments` | [`GET /repos/R/pulls/N/comments` (paginated)](https://docs.github.com/en/rest/pulls/comments#list-review-comments-on-a-pull-request) | [`GET /projects/:id/merge_requests/:iid/discussions` (diff notes)](https://docs.gitlab.com/ee/api/discussions.html#list-project-merge-request-discussion-items) | [`GET /repos/{o}/{r}/pulls/{index}/reviews/{id}/comments`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGetPullReviewComments) | [`GET /repos/{o}/{r}/pulls/{index}/reviews/{id}/comments`](https://codeberg.org/api/swagger#/repository/repoGetPullReviewComments) |
| `pr reply` | [`POST /repos/R/pulls/N/comments/ID/replies`](https://docs.github.com/en/rest/pulls/comments#create-a-reply-for-a-review-comment) | [`POST /projects/:id/merge_requests/:iid/discussions/:id/notes`](https://docs.gitlab.com/ee/api/discussions.html#add-note-to-existing-merge-request-thread) | [`POST /repos/{o}/{r}/pulls/{index}/reviews` with a comment on the same line](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoCreatePullReview) | [`POST /repos/{o}/{r}/pulls/{index}/reviews` with a comment on the same line](https://codeberg.org/api/swagger#/repository/repoCreatePullReview) |
| `pr resolve-thread` | [GraphQL `resolveReviewThread`](https://docs.github.com/en/graphql/reference/mutations#resolvereviewthread) | [`PUT /projects/:id/merge_requests/:iid/discussions/:id` `resolved=true`](https://docs.gitlab.com/ee/api/discussions.html#resolve-a-merge-request-thread) | none: capability off (the API has no endpoint to resolve a review thread; [API](https://docs.gitea.com/api/next/)) | none: capability off (the API has no endpoint to resolve a review thread; [API](https://codeberg.org/api/swagger)) |
| `pr review` | [`POST /repos/R/pulls/N/reviews` with `commit_id`, `event`, `body` and `comments`, one call (a comment outside the diff is a 422 and no review is left)](https://docs.github.com/en/rest/pulls/reviews#create-a-review-for-a-pull-request) | [`POST /projects/:id/merge_requests/:iid/discussions` per comment, then `POST .../approve`](https://docs.gitlab.com/ee/api/discussions.html#create-a-new-thread-in-the-merge-request-diff) | [`POST /repos/{o}/{r}/pulls/{index}/reviews` with `commit_id`, `event`, `body` and `comments`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoCreatePullReview) | [`POST /repos/{o}/{r}/pulls/{index}/reviews` with `commit_id`, `event`, `body` and `comments`](https://codeberg.org/api/swagger#/repository/repoCreatePullReview) |
| `pr dismiss-review` | [`PUT /repos/R/pulls/N/reviews/ID/dismissals` with `message`](https://docs.github.com/en/rest/pulls/reviews#dismiss-a-review-for-a-pull-request) | [`POST /projects/:id/merge_requests/:iid/unapprove`](https://docs.gitlab.com/ee/api/merge_request_approvals.html#unapprove-merge-request) | [`POST /repos/{o}/{r}/pulls/{index}/reviews/{id}/dismissals` with `message`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoDismissPullReview) | [`POST /repos/{o}/{r}/pulls/{index}/reviews/{id}/dismissals` with `message`](https://codeberg.org/api/swagger#/repository/repoDismissPullReview) |
| `pr head-ref` | [`refs/pull/N/head` (built; `GET /repos/R/pulls/N` first, so a PR that does not exist fails)](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/reviewing-changes-in-pull-requests/checking-out-pull-requests-locally) | [`refs/merge-requests/IID/head`](https://docs.gitlab.com/ee/user/project/merge_requests/merge_request_troubleshooting.html#check-out-merge-requests-locally-through-the-head-ref) | [`refs/pull/{index}/head`](https://docs.gitea.com/usage/pull-request) | [`refs/pull/{index}/head`](https://forgejo.org/docs/latest/user/pull-requests-and-git-flow/) |
| `pr auto-merge` | [GraphQL `enablePullRequestAutoMerge` (`mergeMethod: SQUASH`, `expectedHeadOid`, the PR's node id and head from `GET /repos/R/pulls/N` first)](https://docs.github.com/en/graphql/reference/mutations#enablepullrequestautomerge) | [`PUT /projects/:id/merge_requests/:iid/merge` with `merge_when_pipeline_succeeds=true`, `squash=true` and `sha` (the head)](https://docs.gitlab.com/ee/api/merge_requests.html#merge-a-merge-request) | [`POST /repos/{o}/{r}/pulls/{index}/merge` with `Do: squash`, `merge_when_checks_succeed: true` and `head_commit_id`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoMergePullRequest) | [`POST /repos/{o}/{r}/pulls/{index}/merge` with `Do: squash`, `merge_when_checks_succeed: true` and `head_commit_id`](https://codeberg.org/api/swagger#/repository/repoMergePullRequest) |
| `pr auto-merge-off` | [GraphQL `disablePullRequestAutoMerge` (the PR's node id from `GET /repos/R/pulls/N` first; no call when it is off)](https://docs.github.com/en/graphql/reference/mutations#disablepullrequestautomerge) | [`POST /projects/:id/merge_requests/:iid/cancel_merge_when_pipeline_succeeds`](https://docs.gitlab.com/ee/api/merge_requests.html#cancel-merge-when-pipeline-succeeds) | [`DELETE /repos/{o}/{r}/pulls/{index}/merge` (cancels the scheduled merge)](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoCancelScheduledAutoMerge) | [`DELETE /repos/{o}/{r}/pulls/{index}/merge` (cancels the scheduled merge)](https://codeberg.org/api/swagger#/repository/repoCancelScheduledAutoMerge) |
| `pr files` | [`GET /repos/R/pulls/N/files?per_page=100` (every page; GitHub lists at most 3000 files), after `GET /repos/R/pulls/N` for `changed_files`](https://docs.github.com/en/rest/pulls/pulls#list-pull-requests-files) | [`GET /projects/:id/merge_requests/:iid/diffs` (every page; each diff's old and new path)](https://docs.gitlab.com/ee/api/merge_requests.html#list-merge-request-diffs) | [`GET /repos/{o}/{r}/pulls/{index}/files`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoGetPullRequestFiles) | [`GET /repos/{o}/{r}/pulls/{index}/files`](https://codeberg.org/api/swagger#/repository/repoGetPullRequestFiles) |
| `issue list` | [`GET /repos/R/issues?labels=&state=` (`labels` only when a label is given; `state` may be `all`; `per_page`, `sort`, `direction`)](https://docs.github.com/en/rest/issues/issues#list-repository-issues) | [`GET /projects/:id/issues?labels=&state=opened or closed`](https://docs.gitlab.com/ee/api/issues.html#list-project-issues) | [`GET /repos/{o}/{r}/issues?labels=&state=&type=issues`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueListIssues) | [`GET /repos/{o}/{r}/issues?labels=&state=&type=issues`](https://codeberg.org/api/swagger#/issue/issueListIssues) |
| `issue view` | [`GET /repos/R/issues/N`](https://docs.github.com/en/rest/issues/issues#get-an-issue) | [`GET /projects/:id/issues/:iid`](https://docs.gitlab.com/ee/api/issues.html#single-project-issue) | [`GET /repos/{o}/{r}/issues/{index}`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueGetIssue) | [`GET /repos/{o}/{r}/issues/{index}`](https://codeberg.org/api/swagger#/issue/issueGetIssue) |
| `issue comments` | [`GET /repos/R/issues/N/comments?per_page=&page=&since=`](https://docs.github.com/en/rest/issues/comments#list-issue-comments) | [`GET /projects/:id/issues/:iid/notes`](https://docs.gitlab.com/ee/api/notes.html#list-project-issue-notes) | [`GET /repos/{o}/{r}/issues/{index}/comments?since=`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueGetComments) | [`GET /repos/{o}/{r}/issues/{index}/comments?since=`](https://codeberg.org/api/swagger#/issue/issueGetComments) |
| `issue create` | [`POST /repos/R/issues`](https://docs.github.com/en/rest/issues/issues#create-an-issue) | [`POST /projects/:id/issues`](https://docs.gitlab.com/ee/api/issues.html#new-issue) | [`POST /repos/{o}/{r}/issues`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueCreateIssue) | [`POST /repos/{o}/{r}/issues`](https://codeberg.org/api/swagger#/issue/issueCreateIssue) |
| `issue edit` | [`PATCH /repos/R/issues/N`](https://docs.github.com/en/rest/issues/issues#update-an-issue) | [`PUT /projects/:id/issues/:iid`](https://docs.gitlab.com/ee/api/issues.html#edit-an-issue) | [`PATCH /repos/{o}/{r}/issues/{index}`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueEditIssue) | [`PATCH /repos/{o}/{r}/issues/{index}`](https://codeberg.org/api/swagger#/issue/issueEditIssue) |
| `issue comment` | [`POST /repos/R/issues/N/comments`](https://docs.github.com/en/rest/issues/comments#create-an-issue-comment) | [`POST /projects/:id/issues/:iid/notes`](https://docs.gitlab.com/ee/api/notes.html#create-new-issue-note) | [`POST /repos/{o}/{r}/issues/{index}/comments`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueCreateComment) | [`POST /repos/{o}/{r}/issues/{index}/comments`](https://codeberg.org/api/swagger#/issue/issueCreateComment) |
| `issue close` | [`PATCH /repos/R/issues/N` `state=closed`](https://docs.github.com/en/rest/issues/issues#update-an-issue) | [`PUT /projects/:id/issues/:iid` `state_event=close`](https://docs.gitlab.com/ee/api/issues.html#edit-an-issue) | [`PATCH /repos/{o}/{r}/issues/{index}` `state=closed`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueEditIssue) | [`PATCH /repos/{o}/{r}/issues/{index}` `state=closed`](https://codeberg.org/api/swagger#/issue/issueEditIssue) |
| `issue reopen` | [`PATCH /repos/R/issues/N` `state=open`](https://docs.github.com/en/rest/issues/issues#update-an-issue) | [`PUT /projects/:id/issues/:iid` `state_event=reopen`](https://docs.gitlab.com/ee/api/issues.html#edit-an-issue) | [`PATCH /repos/{o}/{r}/issues/{index}` `state=open`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueEditIssue) | [`PATCH /repos/{o}/{r}/issues/{index}` `state=open`](https://codeberg.org/api/swagger#/issue/issueEditIssue) |
| `issue pin` | [GraphQL `pinIssue` (node id from `GET /repos/R/issues/N`)](https://docs.github.com/en/graphql/reference/mutations#pinissue) | none: capability off (the issues API has no pin endpoint; [API](https://docs.gitlab.com/ee/api/issues.html)) | [`POST /repos/{o}/{r}/issues/{index}/pin` (Gitea 1.21+; Forgejo)](https://docs.gitea.com/api/1.22/#tag/issue/operation/pinIssue) | [`POST /repos/{o}/{r}/issues/{index}/pin` (Gitea 1.21+; Forgejo)](https://codeberg.org/api/swagger#/issue/pinIssue) |
| `issue unpin` | [GraphQL `unpinIssue`](https://docs.github.com/en/graphql/reference/mutations#unpinissue) | none: capability off (the issues API has no pin endpoint; [API](https://docs.gitlab.com/ee/api/issues.html)) | [`DELETE /repos/{o}/{r}/issues/{index}/pin`](https://docs.gitea.com/api/1.22/#tag/issue/operation/unpinIssue) | [`DELETE /repos/{o}/{r}/issues/{index}/pin`](https://codeberg.org/api/swagger#/issue/unpinIssue) |
| `issue events` | [`GET /repos/R/issues/N/events`](https://docs.github.com/en/rest/issues/events#list-issue-events) | [`GET /projects/:id/issues/:iid/resource_label_events`](https://docs.gitlab.com/ee/api/resource_label_events.html#list-project-issue-label-events) | [`GET /repos/{o}/{r}/issues/{index}/timeline` (label events)](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueGetCommentsAndTimeline) | [`GET /repos/{o}/{r}/issues/{index}/timeline` (label events)](https://codeberg.org/api/swagger#/issue/issueGetCommentsAndTimeline) |
| `issue react` | [`POST /repos/R/issues/comments/ID/reactions` `content=+1`](https://docs.github.com/en/rest/reactions/reactions#create-reaction-for-an-issue-comment) | [`POST /projects/:id/issues/:iid/notes/:id/award_emoji` `name=thumbsup`](https://docs.gitlab.com/ee/api/emoji_reactions.html#add-a-new-emoji-reaction) | [`POST /repos/{o}/{r}/issues/comments/{id}/reactions` `content=+1`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issuePostCommentReaction) | [`POST /repos/{o}/{r}/issues/comments/{id}/reactions` `content=+1`](https://codeberg.org/api/swagger#/issue/issuePostCommentReaction) |
| `label list` | [`GET /repos/R/labels?per_page=100&page=`](https://docs.github.com/en/rest/issues/labels#list-labels-for-a-repository) | [`GET /projects/:id/labels`](https://docs.gitlab.com/ee/api/labels.html#list-labels) | [`GET /repos/{o}/{r}/labels`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueListLabels) | [`GET /repos/{o}/{r}/labels`](https://codeberg.org/api/swagger#/issue/issueListLabels) |
| `label ensure` | [`POST /repos/R/labels` (a 422 `already_exists` = present; any other 422 fails)](https://docs.github.com/en/rest/issues/labels#create-a-label) | [`POST /projects/:id/labels` (an existing name is refused)](https://docs.gitlab.com/ee/api/labels.html#create-a-new-label) | [`POST /repos/{o}/{r}/labels` (an existing name is refused)](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueCreateLabel) | [`POST /repos/{o}/{r}/labels` (an existing name is refused)](https://codeberg.org/api/swagger#/issue/issueCreateLabel) |
| `label add` | [`POST /repos/R/issues/N/labels`](https://docs.github.com/en/rest/issues/labels#add-labels-to-an-issue) | [`PUT /projects/:id/issues/:iid` `add_labels=`](https://docs.gitlab.com/ee/api/issues.html#edit-an-issue) | [`POST /repos/{o}/{r}/issues/{index}/labels`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueAddLabel) | [`POST /repos/{o}/{r}/issues/{index}/labels`](https://codeberg.org/api/swagger#/issue/issueAddLabel) |
| `label remove` | [`DELETE /repos/R/issues/N/labels/NAME`](https://docs.github.com/en/rest/issues/labels#remove-a-label-from-an-issue) | [`PUT /projects/:id/issues/:iid` `remove_labels=`](https://docs.gitlab.com/ee/api/issues.html#edit-an-issue) | [`DELETE /repos/{o}/{r}/issues/{index}/labels/{id}`](https://docs.gitea.com/api/1.22/#tag/issue/operation/issueRemoveLabel) | [`DELETE /repos/{o}/{r}/issues/{index}/labels/{id}`](https://codeberg.org/api/swagger#/issue/issueRemoveLabel) |
| `commit checks` | [`GET /repos/R/commits/SHA/check-runs`](https://docs.github.com/en/rest/checks/runs#list-check-runs-for-a-git-reference) | [`GET /projects/:id/repository/commits/:sha/statuses`](https://docs.gitlab.com/ee/api/commits.html#list-the-statuses-of-a-commit) | [`GET /repos/{o}/{r}/commits/{ref}/statuses`](https://docs.gitea.com/api/1.22/#tag/repository/operation/repoListStatuses) | [`GET /repos/{o}/{r}/commits/{ref}/statuses`](https://codeberg.org/api/swagger#/repository/repoListStatuses) |
| `ci runs` | [`GET /repos/R/actions/workflows/WF/runs?head_sha=&event=&branch=` (with no workflow, `GET /repos/R/actions/runs` with the same query; workflow and sha optional)](https://docs.github.com/en/rest/actions/workflow-runs#list-workflow-runs-for-a-workflow) | [`GET /projects/:id/pipelines?sha=&ref=&source=push`](https://docs.gitlab.com/ee/api/pipelines.html#list-project-pipelines) | [`GET /repos/{o}/{r}/actions/runs?head_sha=&event=&branch=` (Gitea 1.24+)](https://docs.gitea.com/api/next/) | [`GET /repos/{o}/{r}/actions/tasks` (Forgejo's task list; head_sha, branch and event are filtered by the caller)](https://codeberg.org/api/swagger#/repository/ListActionTasks) |
| `ci rerun` | [`POST /repos/R/actions/runs/ID/rerun-failed-jobs`](https://docs.github.com/en/rest/actions/workflow-runs#re-run-failed-jobs-from-a-workflow-run) | [`POST /projects/:id/pipelines/:id/retry`](https://docs.gitlab.com/ee/api/pipelines.html#retry-jobs-in-a-pipeline) | [`POST /repos/{o}/{r}/actions/runs/{run}/rerun` (Gitea 1.24+)](https://docs.gitea.com/api/next/) | [`POST /repos/{o}/{r}/actions/runs/{run}/rerun` (Forgejo 11+)](https://codeberg.org/api/swagger#/repository/rerunActionRun) |
| `ci dispatch` | [`POST /repos/R/actions/workflows/WF/dispatches` with the JSON body `{"ref", "inputs", "return_run_details": true}` (the answer names `workflow_run_id`; else the workflow's `workflow_dispatch` runs on the ref are listed before and after, `GET /repos/R/actions/workflows/WF/runs?event=workflow_dispatch&branch=REF`, the short name of a full ref)](https://docs.github.com/en/rest/actions/workflows#create-a-workflow-dispatch-event) | [`POST /projects/:id/pipeline` with `ref` and `variables` (runs the project's whole pipeline: GitLab has no single-workflow dispatch; a pipeline answers with its id)](https://docs.gitlab.com/ee/api/pipelines.html#create-a-new-pipeline) | [`POST /repos/{o}/{r}/actions/workflows/{workflow_id}/dispatches` (ActionsDispatchWorkflow)](https://gitea.com/api/swagger#/repository/ActionsDispatchWorkflow) | [`POST /repos/{owner}/{repo}/actions/workflows/{workflowfilename}/dispatches` (DispatchWorkflow)](https://codeberg.org/api/swagger#/repository/DispatchWorkflow) |
| `ci logs` | [`GET /repos/R/actions/runs/ID/jobs?per_page=100` (list jobs), then `GET /repos/R/actions/jobs/ID/logs` per job (a redirect)](https://docs.github.com/en/rest/actions/workflow-jobs#list-jobs-for-a-workflow-run) ([logs](https://docs.github.com/en/rest/actions/workflow-jobs#download-job-logs-for-a-workflow-run)); with `--attempt N`, `GET /repos/R/actions/runs/ID/attempts/N/jobs?per_page=100` in place of the first call ([attempt jobs](https://docs.github.com/en/rest/actions/workflow-jobs#list-jobs-for-a-workflow-run-attempt)); each job carries its `html_url` | [`GET /projects/:id/pipelines/:pipeline_id/jobs` (list jobs), then `GET /projects/:id/jobs/:job_id/trace` per job](https://docs.gitlab.com/ee/api/jobs.html#list-pipeline-jobs) ([trace](https://docs.gitlab.com/ee/api/jobs.html#get-a-log-file)) | [`GET /repos/{o}/{r}/actions/runs/{run}/jobs` (list jobs), then `GET /repos/{o}/{r}/actions/jobs/{job_id}/logs` per job (Gitea 1.25+)](https://docs.gitea.com/api/next/) | [`GET /repos/{o}/{r}/actions/runs/{run_id}/jobs` (list jobs), then `GET /repos/{o}/{r}/actions/jobs/{job_id}/logs` per job (Forgejo v16+)](https://codeberg.org/api/swagger#/repository/ListActionRunJobs) |
| `ci artifact` | [`GET /repos/R/actions/runs/ID/artifacts` with `-f name=NAME` (list the run's artifacts), then `GET /repos/R/actions/artifacts/ID/zip` (a redirect; the archive goes to a temporary file)](https://docs.github.com/en/rest/actions/artifacts#list-workflow-run-artifacts) ([download](https://docs.github.com/en/rest/actions/artifacts#download-an-artifact)) | [`GET /projects/:id/jobs/:job_id/artifacts` (job artifacts archive)](https://docs.gitlab.com/ee/api/job_artifacts.html#download-the-artifacts-archive) | [`GET /repos/O/R/actions/runs/RUN/artifacts` (list a run's artifacts), then `GET /repos/O/R/actions/artifacts/ID/zip` (download, a redirect)](https://docs.gitea.com/api/next/) (Gitea 1.23+) | none: capability off ([API](https://codeberg.org/api/swagger)) |
| `site publish` | [`PATCH /gists/ID`](https://docs.github.com/en/rest/gists/gists#update-a-gist) | [`PUT /snippets/:id`](https://docs.gitlab.com/ee/api/snippets.html#update-snippet) | none: capability off (no gist-like store in the API; [API](https://docs.gitea.com/api/next/)) | none: capability off (no gist-like store in the API; [API](https://codeberg.org/api/swagger)) |
| `branch push` | [`git push <clone-url> BRANCH` with the token from the environment](https://docs.github.com/en/get-started/git-basics/about-remote-repositories) | [`git push <clone-url> BRANCH` with the token from the environment](https://docs.gitlab.com/ee/user/project/repository/) | [`git push <clone-url> BRANCH` with the token from the environment](https://docs.gitea.com/development/api-usage) | [`git push <clone-url> BRANCH` with the token from the environment](https://forgejo.org/docs/latest/user/api-usage/) |
| `branch delete` | [`GET /repos/R`, `GET /repos/R/branches/NAME`, `GET /repos/R/rules/branches/NAME`, `GET /repos/R/pulls` (open, by head and by base), then `DELETE /repos/R/git/refs/heads/NAME`](https://docs.github.com/en/rest/git/refs#delete-a-reference) ([rules](https://docs.github.com/en/rest/repos/rules#get-rules-for-a-branch)) | [`DELETE /projects/:id/repository/branches/:branch`](https://docs.gitlab.com/ee/api/branches.html#delete-repository-branch) | [`DELETE /repos/{o}/{r}/branches/{branch}`](https://docs.gitea.com/api/next/) | [`DELETE /repos/{o}/{r}/branches/{branch}`](https://codeberg.org/api/swagger#/repository/repoDeleteBranch) |
