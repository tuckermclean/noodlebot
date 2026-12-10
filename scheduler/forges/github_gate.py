"""Part of the GitHub backend (forges/github.py): squash auto-merge on at a PR's head and off (GraphQL mutations, every value a
variable), a PR's changed files (pr files, every page), a commit's statuses (commit status, commit statuses) and a branch's
protection (branch protection: its rules, the App each required check names, the repository's merge settings).

Not a module of its own: github.py compiles this file into its own namespace the first time a call needs one of these
operations (so a process compiles only the families it uses), and the functions named in _register at the end become
methods of its Backend. Everything github.py defines is in scope here; `gh` itself is run only by github.py's _run.
"""

# The mutations of the auto-merge operations: every value is a variable, none is spliced into the query text (the enum SQUASH is
# the query's own text). Auto-merge is always squash (the repository's convention for node PRs), and the enable call names the
# head it expects, so GitHub refuses a call at another head by itself (a push after the call is not covered by that).
_ENABLE = ("mutation($id: ID!, $sha: GitObjectID!) { enablePullRequestAutoMerge(input: {pullRequestId: $id, expectedHeadOid: $sha, "
           "mergeMethod: SQUASH}) { clientMutationId } }")
_DISABLE = "mutation($id: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $id}) { clientMutationId } }"


def _auto_merge_call(self, query, variables):
    """One mutation of the auto-merge operations. GitHub's refusal because the repository does not allow auto-merge is the
    capability off (exit 3); any other refusal, "clean status" included, is a failed call carrying the forge's message."""
    try:
        self._api("POST", "graphql", {"query": query, "variables": variables})
    except forge.ForgeError as e:
        if "Auto merge is not allowed" in str(e):
            raise forge.CapabilityOff(self.name, "auto_merge")
        raise


def pr_auto_merge(self, number, head):
    """Squash auto-merge on while the PR's head is `head`: a PR at another head is a failed call and nothing is sent. Gives the
    PR's auto_merge as the forge reads it after the call."""
    n = int(number)
    got = self._obj("GET", self._r("/pulls/%d" % n))
    sha = (got.get("head") or {}).get("sha")
    if sha != head:
        raise forge.ForgeError("pr auto-merge of #%d not turned on: its head is %s, not %s" % (n, sha, head))
    self._auto_merge_call(_ENABLE, {"id": got.get("node_id"), "sha": head})
    return {"number": n, "auto_merge": _auto_merge(self._obj("GET", self._r("/pulls/%d" % n)).get("auto_merge"))}


def pr_auto_merge_off(self, number):
    """Squash auto-merge off. A PR that has it off already gets no call: the same answer, exit 0."""
    n = int(number)
    got = self._obj("GET", self._r("/pulls/%d" % n))
    if got.get("auto_merge") is not None:
        self._auto_merge_call(_DISABLE, {"id": got.get("node_id")})
    return {"number": n, "auto_merge": None}


def pr_files(self, number):
    """Every file the PR changes, from every page of the forge's list (100 a page; GitHub lists at most 3000): {path, status,
    previous_path} each, previous_path the old path of a renamed file and null otherwise. `complete` is false when the PR changes
    more files than the list gives, or its count is missing (a PR that changes 3000 files and lists 3000 is complete)."""
    n = int(number)
    got = self._obj("GET", self._r("/pulls/%d" % n))
    rows = [{"path": f.get("filename"), "status": f.get("status"), "previous_path": f.get("previous_filename")}
            for f in self._paginate(self._r("/pulls/%d/files?per_page=100" % n))]
    changed = got.get("changed_files")
    return {"files": rows, "complete": isinstance(changed, int) and changed <= len(rows)}


def _seg(value, option):
    """A value taken as one segment of a request path: percent-encoded, a "/" too. "." and ".." are no segment: a BadValue
    (exit 2), and no request is sent."""
    if value in (".", ".."):
        raise forge.BadValue("bad value for --%s: %r" % (option, value))
    return quote(value, safe="")


def _status(o):
    """A commit status as commit_status and commit_statuses give it: its context, state, description, time and creator (the login
    and the bot flag; a bot's login carries its [bot] suffix, as the other REST answers of this backend give it)."""
    who = _user(o.get("creator"))
    login = who["login"]
    if who["is_bot"] and login and not login.endswith("[bot]"):
        login += "[bot]"
    return {"context": o.get("context"), "state": o.get("state"), "description": o.get("description") or "",
            "created_at": o.get("created_at"), "creator": {"login": login, "is_bot": who["is_bot"]}}


def commit_status(self, sha, context, state, description):
    """One status on the commit (POST statuses/SHA), given back as the forge keeps it. A refusal with 403 is the forge refusing the
    token's status write: the capability off (exit 3); any other failure is a failed call."""
    path = self._r("/statuses/%s" % _seg(sha, "sha"))
    try:
        got = self._obj("POST", path, {"state": state, "context": context, "description": description})
    except forge.ForgeError as e:
        if e.status == 403:
            raise forge.CapabilityOff(self.name, "commit_status")
        raise
    return _status(got)


def commit_statuses(self, sha):
    """Each context's latest status at the commit: the first entry of each context over every page of the forge's per-status list
    (newest first), in the order the contexts first appear. The combined status (no creator) is not read."""
    out, seen = [], set()
    for o in self._paginate(self._r("/commits/%s/statuses?per_page=100" % _seg(sha, "sha"))):
        if o.get("context") not in seen:
            seen.add(o.get("context"))
            out.append(_status(o))
    return out


def _app_id(self, path):
    """The id of the App at `path` (GET apps/SLUG), or None when it cannot be read (a refusal, an App that does not exist, any other
    failure): the required checks that name that App then say "unknown"."""
    try:
        got = self._obj("GET", path)
    except forge.ForgeError:
        return None
    i = got.get("id")
    return i if isinstance(i, int) and not isinstance(i, bool) else None


def branch_protection(self, branch, app=None):
    """What a branch requires before a merge: `required_checks` (each {context, app_id, app}, one per (context, app_id) pair of the
    branch's active rules, in the order each pair first appears: app_id is the integration id the check must come from, null for any
    source; app is the slug `app` names when that is the App of the id, null for another App, any source or no `app`, "unknown" when
    the App's id cannot be read), `required_approvals` and `dismiss_stale` (from the branch's active rules on every page: the largest
    approval count of the pull_request rules, and true when one of them dismisses on a push), and the repository's
    `allow_auto_merge` and `allow_squash_merge` (each "unknown" when the answer omits it, as GitHub does without push access). A part
    the token may not read (the rules: 403; the settings: 403) is "unknown"; any other failure is a failed call."""
    rules_path = self._r("/rules/branches/%s?per_page=100" % _seg(branch, "branch"))
    app_path = None if app is None else "apps/%s" % _seg(app, "app")  # both values are checked before any request
    out = {"required_checks": "unknown", "required_approvals": "unknown", "dismiss_stale": "unknown",
           "allow_auto_merge": "unknown", "allow_squash_merge": "unknown"}
    try:
        rules = self._paginate(rules_path)
    except forge.ForgeError as e:
        if e.status != 403:
            raise
    else:
        checks, approvals, dismiss, seen = [], 0, False, set()
        for r in rules:
            params = r.get("parameters") or {}
            if r.get("type") == "required_status_checks":
                for c in params.get("required_status_checks") or []:
                    # a (context, app id) pair is one requirement: the same pair again, in another rule, is dropped
                    pair = (c.get("context"), c.get("integration_id"))
                    if pair not in seen:
                        seen.add(pair)
                        checks.append({"context": pair[0], "app_id": pair[1]})
            elif r.get("type") == "pull_request":
                approvals = max(approvals, params.get("required_approving_review_count") or 0)
                dismiss = dismiss or params.get("dismiss_stale_reviews_on_push") is True
        # the App is read once, and only when a check names one
        app_id = self._app_id(app_path) if app_path and any(c["app_id"] is not None for c in checks) else None
        for c in checks:
            c["app"] = None
            if app_path is not None and c["app_id"] is not None:
                c["app"] = "unknown" if app_id is None else app if c["app_id"] == app_id else None
        out.update(required_checks=checks, required_approvals=approvals, dismiss_stale=dismiss)
    try:
        repo = self._obj("GET", self._r())
    except forge.ForgeError as e:
        if e.status != 403:
            raise
        repo = {}
    for key in ("allow_auto_merge", "allow_squash_merge"):
        if isinstance(repo.get(key), bool):
            out[key] = repo[key]
    return out


_register(pr_auto_merge, pr_auto_merge_off, pr_files, _auto_merge_call, commit_status, commit_statuses, _app_id, branch_protection)
