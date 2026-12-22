"""Part of the GitHub backend (forges/github.py): a PR's comments, reviews and line comments, its review threads (S16), a reply,
resolving a thread (feedback.py).

Not a module of its own: github.py compiles this file into its own namespace the first time a call needs one of these
operations (so a process compiles only the families it uses), and the functions named in _register at the end become
methods of its Backend. Everything github.py defines is in scope here; `gh` itself is run only by github.py's _run.
"""


def _review(o):
    return {"id": o["id"], "state": o.get("state"), "body": o.get("body") or "",
            "author": _user(o.get("user"), o.get("author_association")), "submitted_at": o.get("submitted_at"),
            "url": o.get("html_url") or "", "commit": o.get("commit_id")}


def _line_comment(o):
    line = o.get("line") if o.get("line") is not None else o.get("original_line")
    return {"id": o["id"], "body": o.get("body") or "", "author": _user(o.get("user"), o.get("author_association")),
            "path": o.get("path"), "line": line, "in_reply_to": o.get("in_reply_to_id"),
            "created_at": o.get("created_at"), "url": o.get("html_url") or "",
            "review": o.get("pull_request_review_id")}


def _paginate(self, path):
    out = self._gh(["api", "--paginate", path], None, "gh api --paginate " + path)
    dec, i, items = json.JSONDecoder(), 0, []
    try:
        while True:
            while i < len(out) and out[i].isspace():
                i += 1
            if i >= len(out):
                return items
            val, i = dec.raw_decode(out, i)
            items.extend(val if isinstance(val, list) else [val])
    except ValueError:
        raise forge.ForgeError("gh api --paginate %s: the answer is not JSON" % path)


def pr_comments(self, number):
    return [_comment(o) for o in self._paginate(self._r("/issues/%d/comments" % int(number)))]


def pr_reviews(self, number):
    return [_review(o) for o in self._paginate(self._r("/pulls/%d/reviews" % int(number)))]


def pr_line_comments(self, number):
    return [_line_comment(o) for o in self._paginate(self._r("/pulls/%d/comments" % int(number)))]


def pr_reply(self, number, to, body):
    return _line_comment(self._obj("POST", self._r("/pulls/%d/comments/%d/replies" % (int(number), int(to))),
                                   {"body": body}))


def pr_resolve_thread(self, thread):
    self._graphql("mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{id}}}", thread)
    return {}


def pr_review(self, number, commit, event, body, comments=None):
    """One review at `commit` with its inline comments, posted in one call: a comment GitHub refuses (outside the PR's
    diff) refuses the whole review, so none is left. The failure names the comments."""
    req = {"commit_id": commit, "event": event, "body": body}
    if comments:
        req["comments"] = [{"path": c["path"], "line": c["line"], "side": c.get("side", "RIGHT"), "body": c["body"]} for c in comments]
    try:
        got = self._obj("POST", self._r("/pulls/%d/reviews" % int(number)), req)
    except forge.ForgeError as e:
        if e.status != 422 or not comments:
            raise
        where = ", ".join("%s:%s" % (c["path"], c["line"]) for c in comments)
        raise forge.ForgeError("pr review of #%d refused, no review posted (an inline comment may be outside the diff: %s): %s"
                               % (int(number), where, e), 422)
    return {"id": got["id"], "state": got.get("state"), "head": got.get("commit_id"), "url": got.get("html_url") or ""}


def pr_dismiss_review(self, number, review, message):
    return _review(self._obj("PUT", self._r("/pulls/%d/reviews/%d/dismissals" % (int(number), int(review))), {"message": message}))


def pr_head_ref(self, number):
    """The ref `git fetch <clone url> REF` reads the PR's head from (a fork's too); the PR must exist."""
    self._obj("GET", self._r("/pulls/%d" % int(number)))
    return "refs/pull/%d/head" % int(number)


def _thread_author(self, thread):
    """The login of the first comment of a review thread given by its node id (None when it has none); not an operation."""
    got = self._api("POST", "graphql", {"query": "query($id:ID!){node(id:$id){... on PullRequestReviewThread{id comments(first:1){nodes{databaseId author{__typename login}}}}}}",
                                        "variables": {"id": thread}})
    try:
        nodes = got["data"]["node"]["comments"]["nodes"]
        if not nodes:
            return None
        author = nodes[0].get("author") or {}
        login = author.get("login")
        return login + "[bot]" if login and author.get("__typename") == "Bot" else login
    except (TypeError, KeyError, IndexError, AttributeError):
        raise forge.ForgeError("gh api graphql: no thread %s in the answer" % thread)


# A PR's review threads (S16): the threads 100 per page, each thread's comments 100 per page (the first page of each comes with
# its thread); every further page is read with the `after` cursor its predecessor gives.
_THREADS_QUERY = ("query($owner:String!,$name:String!,$number:Int!,$after:String){repository(owner:$owner,name:$name){"
                  "pullRequest(number:$number){reviewThreads(first:100,after:$after){pageInfo{hasNextPage endCursor} "
                  "nodes{id isResolved resolvedBy{__typename login} comments(first:100){pageInfo{hasNextPage endCursor} "
                  "nodes{databaseId}}}}}}}")
_COMMENTS_QUERY = ("query($id:ID!,$after:String){node(id:$id){... on PullRequestReviewThread{"
                   "comments(first:100,after:$after){pageInfo{hasNextPage endCursor} nodes{databaseId}}}}}")


def _next_cursor(page, used):
    """The `after` cursor of the page after one read with `used` (None for the first page); None when there is no next page.
    A page that says it has more must give a new end cursor, else the reads would not end."""
    if not (page or {}).get("hasNextPage"):
        return None
    nxt = page.get("endCursor")
    if not nxt or nxt == used:
        raise forge.ForgeError("gh api graphql: the page after %s gives no new cursor" % (used or "the first page"))
    return nxt


def _comment_ids(self, conn, thread):
    """The database ids of a thread's comments: those of its comments connection, then of each further page of it."""
    ids, used = [], None
    while True:
        ids += [c["databaseId"] for c in conn["nodes"]]
        nxt = _next_cursor(conn.get("pageInfo"), used)
        if nxt is None:
            return ids
        got = self._api("POST", "graphql", {"query": _COMMENTS_QUERY, "variables": {"id": thread, "after": nxt}})
        try:
            conn = got["data"]["node"]["comments"]
        except (TypeError, KeyError):
            raise forge.ForgeError("gh api graphql: no comments of thread %s in the answer" % thread)
        used = nxt


def pr_threads(self, number):
    """Every review thread of a PR in the forge's order, every page: [{"id" (the thread's node id), "resolved", "resolved_by"
    (the login that resolved it, a bot's with [bot] as `_thread_author` gives it; None when no one is named), "comments" (the
    database ids of its comments)}]. Read-only; [] for a PR with no thread."""
    owner, _, name = self.repo.partition("/")
    out, used = [], None
    while True:
        got = self._api("POST", "graphql", {"query": _THREADS_QUERY, "variables": {
            "owner": owner, "name": name, "number": int(number), "after": used}})
        try:
            conn = got["data"]["repository"]["pullRequest"]["reviewThreads"]
        except (TypeError, KeyError):
            raise forge.ForgeError("gh api graphql: no review threads of PR %d in the answer" % int(number))
        for n in conn["nodes"]:
            by = n.get("resolvedBy") or {}
            login = by.get("login")
            if login and by.get("__typename") == "Bot":
                login += "[bot]"
            out.append({"id": n["id"], "resolved": bool(n.get("isResolved")), "resolved_by": login or None,
                        "comments": _comment_ids(self, n["comments"], n["id"])})
        nxt = _next_cursor(conn.get("pageInfo"), used)
        if nxt is None:
            return out
        used = nxt


_register(_thread_author, _paginate, pr_comments, pr_reviews, pr_line_comments, pr_reply, pr_resolve_thread, pr_review, pr_dismiss_review, pr_head_ref,
          pr_threads)
