"""Part of the GitHub backend (forges/github.py): squash auto-merge on at a PR's head and off (GraphQL mutations, every value a
variable), and a PR's changed files (pr files, every page).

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


_register(pr_auto_merge, pr_auto_merge_off, pr_files, _auto_merge_call)
