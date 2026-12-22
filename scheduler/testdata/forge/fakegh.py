#!/usr/bin/env python3
"""A GitHub emulator for the conformance suite (G04): the `gh` command, answering the argv forms the GitHub backend uses
from the same fixture content as the fake forge. Its data is a state folder of world.py ($FAKE_GH_DIR); GitHub-shaped
answers are made from it, and writes change it, so a read after a write shows the effect.

Forms: `gh api [-X M] [-f k=v|-F k=v] [--input FILE|-] [--paginate] [-q|--jq EXPR] [-H h] PATH[?query]` for
  repos/R, repos/R/pulls[?state=], repos/R/pulls/N, .../pulls/N/{reviews,comments}, .../pulls/N/comments/ID/replies,
  repos/R/issues[?labels=&state=&sort=&direction=&per_page=], .../issues/N, .../issues/N/{comments[?per_page&page&since],
  events,labels}, .../issues/N/labels/NAME, .../issues/comments/ID/reactions, repos/R/labels[?per_page&page],
  repos/R/commits/SHA/check-runs, repos/R/actions/workflows/WF/runs (-f head_sha, event, branch), gists/ID (PATCH),
  graphql (pinIssue, unpinIssue, resolveReviewThread), and
  `gh pr list [--repo R] [--state S] [--limit N] --json F1,F2 [-q|--jq EXPR]`.
R must be the folder's owner/name, else 404. --paginate prints one JSON array per page of $FAKE_GH_PAGE items (2), like
gh; without it per_page is honoured (at most 100). jq subset: .a.b  .[]  .[].a.b  .[] | "text \(.a.b) \(.a // "x") \(.a != null)".
Every call is appended to $FAKE_GH_DIR/calls.jsonl as {"argv", "method", "path", "body", "gh_token"} (gh_token: the
GH_TOKEN of the call's environment, null when unset). The file $FAKE_GH_DIR/fail makes every call exit 1 with
"HTTP 502". A failed request prints gh's message on stderr (and the API's body on stdout) and exits 1.
"""
import json
import os
import re
import sys
from urllib.parse import parse_qs, unquote, urlparse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import world as W

D = os.environ["FAKE_GH_DIR"]


class Fail(Exception):
    def __init__(self, status, message, body=None):
        self.status, self.message, self.body = status, message, body


def user(u):
    return {"login": u["login"], "type": "Bot" if u["is_bot"] else "User", "id": 1}


def assoc(u):
    return "OWNER" if u["is_owner"] else "NONE"


def base_url(w):
    return "https://github.com/%s/%s" % (w.forge["owner"], w.forge["name"])


def g_pr(w, p):
    return {"number": p["number"], "title": p["title"], "body": p["body"], "state": "open" if p["state"] == "open" else "closed",
            "merged": p["state"] == "merged", "merged_at": p["merged_at"], "closed_at": p["closed_at"],
            "created_at": p["created_at"], "html_url": "%s/pull/%d" % (base_url(w), p["number"]),
            "head": {"ref": p["head"], "sha": p["head_sha"]}, "base": {"ref": p["base"]}, "user": user(p["author"]),
            "author_association": assoc(p["author"]),
            "mergeable": {"MERGEABLE": True, "CONFLICTING": False}.get(p["mergeable"]),
            "mergeable_state": "unknown", "node_id": "PR_node_%d" % p["number"]}


def g_prlist(w, p):
    return {"number": p["number"], "title": p["title"], "body": p["body"], "state": p["state"].upper(),
            "headRefName": p["head"], "headRefOid": p["head_sha"], "baseRefName": p["base"],
            "author": {"login": p["author"]["login"], "is_bot": p["author"]["is_bot"], "id": "U_1", "name": ""},
            "authorAssociation": assoc(p["author"]), "mergeable": p["mergeable"], "createdAt": p["created_at"],
            "mergedAt": p["merged_at"], "closedAt": p["closed_at"], "url": "%s/pull/%d" % (base_url(w), p["number"]),
            "isDraft": False}


def g_issue(w, i):
    return {"number": i["number"], "title": i["title"], "body": i["body"], "state": i["state"],
            "labels": [{"name": n, "color": "ededed"} for n in i["labels"]], "user": user(i["author"]),
            "author_association": assoc(i["author"]), "created_at": i["created_at"], "node_id": "I_node_%d" % i["number"],
            "html_url": "%s/issues/%d" % (base_url(w), i["number"])}


def g_comment(w, c, n):
    return {"id": c["id"], "body": c["body"], "user": user(c["author"]), "author_association": assoc(c["author"]),
            "created_at": c["created_at"], "html_url": "%s/issues/%s#issuecomment-%d" % (base_url(w), n, c["id"])}


def g_review(w, c, n):
    return {"id": c["id"], "state": c["state"], "body": c["body"], "user": user(c["author"]),
            "author_association": assoc(c["author"]), "submitted_at": c["submitted_at"],
            "html_url": "%s/pull/%s#pullrequestreview-%d" % (base_url(w), n, c["id"])}


def g_lc(w, c, n):
    return {"id": c["id"], "body": c["body"], "user": user(c["author"]), "author_association": assoc(c["author"]),
            "path": c["path"], "line": None if c.get("outdated") else c["line"], "original_line": c["line"],
            "in_reply_to_id": c["in_reply_to"], "created_at": c["created_at"],
            "html_url": "%s/pull/%s#discussion_r%d" % (base_url(w), n, c["id"])}


def g_event(e):
    return {"event": e["event"], "label": {"name": e["label"], "color": "ededed"} if e["label"] else None,
            "actor": {"login": e["actor"]} if e["actor"] else None, "created_at": e["created_at"]}


# --- jq subset ---
def get(v, path):
    for k in path.split(".")[1:]:
        if k == "":
            continue
        v = v.get(k) if isinstance(v, dict) else None
    return v


def show(v):
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (dict, list)):
        return json.dumps(v)
    return str(v)


def interp(e, r):
    m = re.fullmatch(r'\s*(\.[\w.]*)\s*(?:(!=|==)\s*(null|"[^"]*")|//\s*"([^"]*)")?\s*', e)
    if not m:
        sys.exit("fake gh: unsupported jq expression: " + e)
    v = get(r, m[1])
    if m[2]:
        return show((v == (None if m[3] == "null" else m[3].strip('"'))) == (m[2] == "=="))
    if m[4] is not None and v is None:
        return m[4]
    return show(v)


def jq(expr, data):
    e = expr.strip()
    if re.fullmatch(r'\.[\w.]*', e):
        return [show(get(data, e))]
    m = re.fullmatch(r'\.\[\]\s*(\.[\w.]*)?', e)
    if m:
        return [show(get(r, m[1] or ".")) for r in data]
    m = re.fullmatch(r'\.\[\]\s*\|\s*"(.*)"', e)
    if m:
        return [re.sub(r'\\\(((?:[^()]|\([^()]*\))*)\)', lambda x: interp(x[1], r), m[1]) for r in data]
    sys.exit("fake gh: unsupported jq expression: " + expr)


def out(data, q):
    if q is not None:
        for line in jq(q, data):
            print(line)
    else:
        print(json.dumps(data))


def paginate(data):
    n = int(os.environ.get("FAKE_GH_PAGE", "2"))
    if not isinstance(data, list):
        return [data]
    return [data[i:i + n] for i in range(0, max(len(data), 1), n)]


def main():
    argv = sys.argv[1:]
    rec = {"argv": argv, "method": None, "path": None, "body": None, "gh_token": os.environ.get("GH_TOKEN")}
    try:
        run(argv, rec)
    except Fail as e:
        log(rec)
        if e.body is not None:
            print(json.dumps(e.body))
        print("gh: %s (HTTP %d)" % (e.message, e.status), file=sys.stderr)
        sys.exit(1)


def log(rec):
    with open(os.path.join(D, "calls.jsonl"), "a") as f:
        f.write(json.dumps(rec) + "\n")


def run(argv, rec):
    if os.path.exists(os.path.join(D, "fail")):
        log(rec)
        print("gh: fake gh: server error (HTTP 502)", file=sys.stderr)
        sys.exit(1)
    w = W.World(D)
    if argv[:2] == ["pr", "list"]:
        return pr_list(w, argv[2:], rec)
    if not argv or argv[0] != "api":
        log(rec)
        sys.exit("fake gh: unsupported command: %s" % argv[:2])
    method, fields, inp, pag, q, path = None, {}, None, False, None, None
    i = 1
    while i < len(argv):
        a = argv[i]
        if a in ("-X", "--method"):
            method = argv[i + 1]; i += 1
        elif a in ("-f", "-F", "--field", "--raw-field"):
            k, _, v = argv[i + 1].partition("="); fields[k] = v; i += 1
        elif a == "--input":
            inp = argv[i + 1]; i += 1
        elif a == "--paginate":
            pag = True
        elif a in ("-q", "--jq"):
            q = argv[i + 1]; i += 1
        elif a in ("-H", "--header", "--cache"):
            i += 1
        elif not a.startswith("-"):
            path = a
        i += 1
    body = None
    if inp is not None:
        body = json.load(sys.stdin) if inp == "-" else json.load(open(inp))
    if method is None:
        method = "POST" if (body is not None or (fields and False)) else "GET"
    u = urlparse(path)
    qs = {k: v[0] for k, v in parse_qs(u.query).items()}
    if method == "GET":
        qs.update(fields)
    elif body is None and fields:
        body = fields
    rec.update(method=method, path=u.path, body=body)
    log(rec)
    res = route(w, method, u.path.strip("/"), qs, body)
    if res is None:
        raise Fail(404, "Not Found", {"message": "Not Found"})
    if isinstance(res, tuple):  # (data, per_page, page): a list that pages
        data, per, page = res
        if pag:
            for pg in paginate(data):
                print(json.dumps(pg))
            return
        data = data[(page - 1) * per: page * per]
        return out(data, q)
    out(res, q)


def page_of(qs, data):
    return (data, min(int(qs.get("per_page", "30")), 100), int(qs.get("page", "1")))


def route(w, method, path, qs, body):
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    if path == "graphql":
        return graphql(w, body)
    m = re.fullmatch(r"gists/([\w-]+)", path)
    if m and method == "PATCH":
        w.site_publish(m[1], (body or {}).get("files", {}))
        return {"id": m[1]}
    if path != own and not path.startswith(own + "/"):
        return None
    rest = path[len(own):].strip("/")
    n = lambda s: int(s)
    try:
        if rest == "" and method == "GET":
            return {"full_name": "%s/%s" % (w.forge["owner"], w.forge["name"]), "private": bool(w.forge.get("private")),
                    "default_branch": w.forge["default_branch"], "name": w.forge["name"]}
        if rest == "pulls" and method == "GET":
            st = qs.get("state", "open")
            if st not in ("open", "closed", "all"):
                raise Fail(422, "Validation Failed")
            return page_of(qs, [g_pr(w, p) for p in w.pr_list(st)])
        if rest == "pulls" and method == "POST":
            return g_pr(w, w.pr_create(body["head"], body["base"], body["title"], body.get("body", "")))
        m = re.fullmatch(r"pulls/(\d+)", rest)
        if m and method == "GET":
            return g_pr(w, w.find_pr(m[1]))
        if m and method == "PATCH":
            return g_pr(w, w.pr_edit(m[1], body.get("title"), body.get("body")))
        m = re.fullmatch(r"pulls/(\d+)/reviews", rest)
        if m and method == "GET":
            w.find_pr(m[1])
            return page_of(qs, [g_review(w, c, m[1]) for c in w.reviews.get(m[1], [])])
        m = re.fullmatch(r"pulls/(\d+)/comments", rest)
        if m and method == "GET":
            w.find_pr(m[1])
            return page_of(qs, [g_lc(w, c, m[1]) for c in w.line_comments.get(m[1], [])])
        m = re.fullmatch(r"pulls/(\d+)/comments/(\d+)/replies", rest)
        if m and method == "POST":
            w.find_pr(m[1])
            return g_lc(w, w.reply(m[1], m[2], body["body"]), m[1])
        if rest == "issues" and method == "GET":
            lab = qs.get("labels", "")
            st = qs.get("state", "open")
            asc = qs.get("direction") == "asc"
            lst = [i for i in w.issues if (not lab or lab in i["labels"]) and st in ("all", i["state"])]
            lst.sort(key=lambda i: i["number"], reverse=not asc)
            return page_of(qs, [g_issue(w, i) for i in lst])
        if rest == "issues" and method == "POST":
            for lab in body.get("labels", []):
                if not any(l["name"] == lab for l in w.labels):
                    raise Fail(422, "Validation Failed")
            return g_issue(w, w.issue_create(body["title"], body.get("body", ""), body.get("labels")))
        m = re.fullmatch(r"issues/(\d+)", rest)
        if m and method == "GET":
            try:
                return g_issue(w, w.find_issue(m[1]))
            except W.WorldError:  # a PR is an issue too
                p = w.find_pr(m[1])
                return {"number": p["number"], "title": p["title"], "body": p["body"], "state": "open" if p["state"] == "open" else "closed",
                        "labels": [], "user": user(p["author"]), "author_association": assoc(p["author"]),
                        "created_at": p["created_at"], "pull_request": {}, "html_url": "%s/pull/%d" % (base_url(w), p["number"]),
                        "node_id": "PR_node_%d" % p["number"]}
        if m and method == "PATCH":
            return g_issue(w, w.issue_edit(m[1], body.get("title"), body.get("body"), body.get("state")))
        m = re.fullmatch(r"issues/(\d+)/comments", rest)
        if m and method == "GET":
            if not any(x["number"] == int(m[1]) for x in w.issues + w.prs):
                return None
            return page_of(qs, [g_comment(w, c, m[1]) for c in w.comments_of(m[1], qs.get("since"))])
        if m and method == "POST":
            if not any(x["number"] == int(m[1]) for x in w.issues + w.prs):
                return None
            return g_comment(w, w.comment_add(m[1], body["body"]), m[1])
        m = re.fullmatch(r"issues/(\d+)/events", rest)
        if m and method == "GET":
            w.find_issue(m[1])
            return page_of(qs, [g_event(e) for e in w.events.get(m[1], [])])
        m = re.fullmatch(r"issues/(\d+)/labels", rest)
        if m and method == "POST":
            for lab in body["labels"]:
                w.label_add(m[1], lab)
            return [{"name": l} for l in w.find_issue(m[1])["labels"]]
        m = re.fullmatch(r"issues/(\d+)/labels/(.+)", rest)
        if m and method == "DELETE":
            w.label_remove(m[1], unquote(m[2]))
            return [{"name": l} for l in w.find_issue(m[1])["labels"]]
        m = re.fullmatch(r"issues/comments/(\d+)/reactions", rest)
        if m and method == "POST":
            w.react(m[1], body["content"])
            return {"id": 1, "content": body["content"]}
        if rest == "labels" and method == "GET":
            return page_of(qs, list(w.labels))
        if rest == "labels" and method == "POST":
            if not w.label_ensure(body["name"], body.get("color", "ededed"), body.get("description", "")):
                raise Fail(422, "Validation Failed", {"message": "Validation Failed", "errors": [
                    {"resource": "Label", "code": "already_exists", "field": "name"}]})
            return {"name": body["name"], "color": body.get("color", "ededed"), "description": body.get("description", "")}
        m = re.fullmatch(r"commits/([\w]+)/check-runs", rest)
        if m and method == "GET":
            runs = w.checks.get(m[1], [])
            return {"total_count": len(runs), "check_runs": [dict(r, id=k + 1) for k, r in enumerate(runs)]}
        m = re.fullmatch(r"actions/workflows/([\w.-]+)/runs", rest)
        if m and method == "GET":
            runs = [{"id": r["id"], "status": r["status"], "conclusion": r["conclusion"], "head_sha": r["head_sha"],
                     "created_at": r["created_at"], "head_branch": r["branch"], "event": r["event"]}
                    for r in w.ci(m[1], qs.get("head_sha"), qs.get("branch"), qs.get("event"))]
            return {"total_count": len(runs), "workflow_runs": runs}
    except W.WorldError as e:
        raise Fail(404, "Not Found", {"message": str(e)})
    except (KeyError, TypeError) as e:
        raise Fail(422, "Validation Failed: %s" % e)
    return None


def graphql(w, body):
    text = json.dumps(body)
    m = re.search(r"mutation[^{]*\{\s*(\w+)", (body or {}).get("query", ""))
    name = m[1] if m else ""
    try:
        if name in ("pinIssue", "unpinIssue"):
            n = re.search(r"I_node_(\d+)", text)
            if not n:
                raise Fail(422, "no issue id")
            w.pin(n[1], name == "pinIssue")
        elif name == "resolveReviewThread":
            t = re.search(r"PRRT_\w+", text)
            if not t:
                raise Fail(422, "no thread id")
            w.resolve_thread(t[0])
        else:
            raise Fail(422, "unsupported graphql: %s" % name)
    except W.WorldError as e:
        raise Fail(404, "Not Found", {"message": str(e)})
    return {"data": {name: {"clientMutationId": None}}}


def pr_list(w, args, rec):
    state, limit, fields, q = "open", 30, None, None
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("--state", "-s"):
            state = args[i + 1]; i += 1
        elif a in ("--limit", "-L"):
            limit = int(args[i + 1]); i += 1
        elif a == "--json":
            fields = args[i + 1].split(","); i += 1
        elif a in ("-q", "--jq"):
            q = args[i + 1]; i += 1
        elif a in ("--repo", "-R", "--base", "--head", "--label", "--author", "--search"):
            i += 1
        i += 1
    rec.update(method="pr list", path=state)
    log(rec)
    try:
        prs = w.pr_list(state, limit)
    except W.WorldError as e:
        sys.exit("gh: %s" % e)
    rows = [g_prlist(w, p) for p in prs]
    if fields is None:
        sys.exit("gh: fake gh: pr list needs --json")
    for r in rows:
        for f in fields:
            if f not in r:
                sys.exit("Unknown JSON field: %r" % f)
    rows = [{f: r[f] for f in fields} for r in rows]
    out(rows, q)


# --- R02-AC-6: what the operations of R02's change 6 need (added; the forms above are unchanged) ---
# pr close (PATCH pulls/N state=closed), the merge commit in a pull request, repo permissions, runs by branch alone
# (GET actions/runs), rerun of a run's failed jobs (POST actions/runs/ID/rerun-failed-jobs).
_g_pr_before_r02 = g_pr
_route_before_r02 = route


def g_pr(w, p):  # noqa: F811 (the pull request as before, with GitHub's merge_commit_sha: a test merge commit while open)
    d = _g_pr_before_r02(w, p)
    d["merge_commit_sha"] = p.get("merge_commit") or (None if p["state"] != "open" else "e" * 40)
    return d


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    try:
        m = re.fullmatch(r"pulls/(\d+)", rest or "")
        if m and method == "PATCH" and (body or {}).get("state") == "closed":
            p = w.find_pr(m[1])
            if p["state"] == "merged":
                raise Fail(422, "Validation Failed")
            if p["state"] == "open":
                p["state"], p["closed_at"] = "closed", W.NOW
                w.save("prs")
            return g_pr(w, p)
        if rest == "actions/runs" and method == "GET":
            runs = [r for r in w.ci_runs if (not qs.get("branch") or r["branch"] == qs["branch"])
                    and (not qs.get("event") or r["event"] == qs["event"]) and (not qs.get("head_sha") or r["head_sha"] == qs["head_sha"])]
            runs.sort(key=lambda r: (r["created_at"], r["id"]), reverse=True)
            return {"total_count": len(runs), "workflow_runs": [
                {"id": r["id"], "status": r["status"], "conclusion": r["conclusion"], "head_sha": r["head_sha"],
                 "created_at": r["created_at"], "head_branch": r["branch"], "event": r["event"]} for r in runs]}
        m = re.fullmatch(r"actions/runs/(\d+)/rerun-failed-jobs", rest or "")
        if m and method == "POST":
            run_ = next((r for r in w.ci_runs if r["id"] == int(m[1])), None)
            if run_ is None:
                return None
            if run_["status"] != "completed":
                raise Fail(403, "Workflow run %s is still in progress" % m[1])
            run_["status"], run_["conclusion"] = "queued", None
            w.save("ci_runs")
            return {}
    except W.WorldError as e:
        raise Fail(404, "Not Found", {"message": str(e)})
    res = _route_before_r02(w, method, path, qs, body)
    if rest == "" and method == "GET" and isinstance(res, dict):  # the repository: the credential's access
        perm = w.forge.get("permissions") or {}
        res = dict(res, permissions={"pull": perm.get("read", True), "push": perm.get("write", True),
                                     "admin": perm.get("admin", True), "maintain": False, "triage": False})
    return res


# --- G08: a run's jobs and a job's log (added; the forms above are unchanged) ---
# GET repos/R/actions/runs/ID/jobs[?per_page=&page=] answers {"total_count", "jobs": [{"id", "run_id", "name", "status",
# "conclusion", "html_url"}]} (404 for a run that does not exist; --paginate prints one such object per page of
# $FAKE_GH_PAGE jobs, like gh; per_page is honoured, at most 100; the default is 30, or $FAKE_GH_JOBS_PER_PAGE). `.jobs[]` and `.jobs[] | ...` work as -q.
# GET repos/R/actions/jobs/ID/logs: GitHub answers 302 to a download address that needs no token and `gh api` follows it,
# so the emulator prints the job's log text as the body, exactly as stored, with no JSON around it and no added newline
# (404 for an unknown job). forge.json "refuse_logs" (true, or a list of job ids) makes it answer 403 ("Resource not
# accessible by integration"), "logs_gone" 410 ("Logs expired"); the stderr is gh's `gh: <message> (HTTP <status>)`.
_route_before_g08, _jq_before_g08, _paginate_before_g08, _out_before_g08 = route, jq, paginate, out


class Raw(str):
    pass


class Jobs(list):
    total = 0

    def __getitem__(self, i):
        if isinstance(i, slice):
            return {"total_count": self.total, "jobs": list(list.__getitem__(self, i))}
        return list.__getitem__(self, i)


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    m = re.fullmatch(r"actions/runs/(\d+)/jobs", rest or "")
    if m and method == "GET":
        lst = W.ci_jobs(w, m[1])
        if lst is None:
            return None
        gj = Jobs({"id": j["id"], "run_id": int(m[1]), "name": j["name"], "status": "completed", "conclusion": j["conclusion"],
                   "html_url": "%s/actions/runs/%s/job/%d" % (base_url(w), m[1], j["id"])} for j in lst)
        gj.total = len(lst)
        if "per_page" not in qs:  # GitHub's default is 30; a run's test sets a smaller one to make paging matter
            qs = dict(qs, per_page=os.environ.get("FAKE_GH_JOBS_PER_PAGE", "30"))
        return page_of(qs, gj)
    m = re.fullmatch(r"actions/jobs/(\d+)/logs", rest or "")
    if m and method == "GET":
        j = W.ci_job(w, m[1])
        if j is None:
            return None
        if W.log_flag(w, "refuse_logs", j["id"]):
            raise Fail(403, "Resource not accessible by integration", {"message": "Resource not accessible by integration"})
        if W.log_flag(w, "logs_gone", j["id"]):
            raise Fail(410, "Logs expired", {"message": "Logs expired"})
        return Raw(j["log"])
    return _route_before_g08(w, method, path, qs, body)


def paginate(data):  # noqa: F811
    if isinstance(data, Jobs):
        n = int(os.environ.get("FAKE_GH_PAGE", "2"))
        return [{"total_count": data.total, "jobs": list(data)[i:i + n]} for i in range(0, max(len(data), 1), n)]
    return _paginate_before_g08(data)


def jq(expr, data):  # noqa: F811
    m = re.match(r"\.jobs\[\]\s*(.*)$", expr.strip(), re.S)
    if m and isinstance(data, dict):
        return _jq_before_g08(".[] " + m[1], data["jobs"])
    return _jq_before_g08(expr, data)


def out(data, q):  # noqa: F811
    if isinstance(data, Raw):
        sys.stdout.write(data)
        return
    return _out_before_g08(data, q)


# --- G08 (second round): a page cap, a malformed jobs page, a log written as bytes (added) ---
# $FAKE_GH_JOBS_MAX_PER_PAGE caps the jobs a page holds whatever per_page asks for (GitHub's own cap is 100): a call without
# --paginate gets at most that many jobs, so a backend that does not page loses jobs. forge.json "jobs_page" ("empty": {},
# "null": {"jobs": null}, "list": []) answers the jobs listing with that document at exit 0. A log is written to stdout
# as UTF-8 bytes, unchanged (no newline translation, whatever the locale).
_route_before_g08b, _out_before_g08b = route, out


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    if method == "GET" and re.fullmatch(r"actions/runs/\d+/jobs", rest or ""):
        shape = w.forge.get("jobs_page")
        if shape is not None:
            return {"empty": {}, "null": {"jobs": None}, "list": []}[shape]
        cap = os.environ.get("FAKE_GH_JOBS_MAX_PER_PAGE")
        if cap and "per_page" in qs:
            qs = dict(qs, per_page=str(min(int(qs["per_page"]), int(cap))))
    return _route_before_g08b(w, method, path, qs, body)


def out(data, q):  # noqa: F811
    if isinstance(data, Raw):
        sys.stdout.flush()
        sys.stdout.buffer.write(data.encode("utf-8"))
        sys.stdout.buffer.flush()
        return
    return _out_before_g08b(data, q)


# --- G09: a workflow dispatch, and the jobs of one attempt of a run (added; the forms above are unchanged) ---
# POST repos/R/actions/workflows/WF/dispatches with a JSON body {"ref", "inputs"} (read from stdin with --input -; the body
# is recorded in calls.jsonl as the other bodies are). The answer is set by forge.json "dispatch": "id" 200 with
# {"workflow_run_id", "run_url", "html_url"} (GitHub's return_run_details), "none" (the default) 204 with no body; both add
# one run of WF on the ref (event workflow_dispatch, listed by actions/workflows/WF/runs), and a dispatch whose body is
# not {"ref": str, "inputs": {str: str}} is a 422; "never" answers 204 and adds no run; "two" answers 204 and adds two;
# "403", "404" and "422" answer with that status and add nothing. Every accepted dispatch is also appended to
# $FAKE_GH_DIR/dispatches.json (world.py's dispatch()).
# GET repos/R/actions/runs/ID/attempts/N/jobs answers like .../runs/ID/jobs with the jobs of attempt N from ci_attempts.json
# (404 for a run or an attempt that does not exist; 403 when forge.json has "refuse_attempts"); each job's html_url is the
# repository's web URL and its path in ci_job_urls.json. A job of an attempt that is not in ci_jobs.json has its log read
# through actions/jobs/ID/logs from ci_attempts.json.
_route_before_g09 = route


def _g09_dispatch(w, wf, body):
    mode = w.forge.get("dispatch", "none")
    if mode in ("403", "404", "422"):
        msg = {"403": "Resource not accessible by integration", "404": "Not Found", "422": "Validation Failed"}[mode]
        raise Fail(int(mode), msg, {"message": msg})
    inputs = (body or {}).get("inputs", {}) if isinstance(body, dict) else None
    if (not isinstance(body, dict) or not isinstance(body.get("ref"), str) or not isinstance(inputs, dict)
            or not all(isinstance(k, str) and isinstance(v, str) for k, v in inputs.items())):
        raise Fail(422, "Validation Failed", {"message": "Validation Failed"})
    ids = W.dispatch(w, wf, body["ref"], inputs, {"never": 0, "two": 2}.get(mode, 1))
    if mode == "id":
        return {"workflow_run_id": ids[0], "run_url": "https://api.github.com/repos/%s/%s/actions/runs/%d" % (
            w.forge["owner"], w.forge["name"], ids[0]), "html_url": "%s/actions/runs/%d" % (base_url(w), ids[0])}
    return Raw("")


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    m = re.fullmatch(r"actions/workflows/([\w.-]+)/dispatches", rest or "")
    if m and method == "POST":
        return _g09_dispatch(w, m[1], body)
    m = re.fullmatch(r"actions/runs/(\d+)/attempts/(\d+)/jobs", rest or "")
    if m and method == "GET":
        if w.forge.get("refuse_attempts"):
            raise Fail(403, "Resource not accessible by integration", {"message": "Resource not accessible by integration"})
        lst = W.ci_attempt_jobs(w, m[1], m[2])
        if lst is None:
            return None
        gj = Jobs({"id": j["id"], "run_id": int(m[1]), "run_attempt": int(m[2]), "name": j["name"], "status": "completed",
                   "conclusion": j["conclusion"], "html_url": "%s/%s" % (base_url(w), W.job_path(w, m[1], j["id"]))} for j in lst)
        gj.total = len(lst)
        if "per_page" not in qs:
            qs = dict(qs, per_page=os.environ.get("FAKE_GH_JOBS_PER_PAGE", "30"))
        return page_of(qs, gj)
    res = _route_before_g09(w, method, path, qs, body)
    m = re.fullmatch(r"actions/jobs/(\d+)/logs", rest or "")
    if res is None and m and method == "GET":
        j = W.ci_attempt_job(w, m[1])
        if j is not None:
            return Raw(j["log"])
    return res


# --- G09 (slice 2): the artifacts of a run (added; the forms above are unchanged) ---
# GET repos/R/actions/runs/ID/artifacts answers {"total_count", "artifacts": [{"id", "name", "size_in_bytes", "expired",
# "archive_download_url", ...}]} from ci_artifacts.json (404 for a run that does not exist); a `name` given as a -f field (or
# in the query) keeps only the artifacts of that name, without it all are listed (a backend may filter locally). Expired
# artifacts are listed with "expired": true. The answer is one JSON object (also with --paginate), no jq form is served.
# GET repos/R/actions/artifacts/ID/zip: GitHub answers 302 to a short-lived address that needs no token; `gh api` follows it
# and sends no token to that other host, so the emulator prints the zip archive (world.py artifact_zip) as the body, as
# bytes, and appends {"artifact", "via": "api", "address", "token": false} to $FAKE_GH_DIR/downloads.jsonl. A call whose
# argument is a URL of another host than api.github.com (a backend that follows the redirect itself) for
# https://objects.example.test/artifacts/ID.zip gets the archive too, and its record has "via": "address" and "token": true
# when GH_TOKEN was set in that call (the address must get no token). 404 for an unknown artifact, 410 ("Artifact has
# expired") for an expired one, 403 when forge.json has "refuse_artifacts" true or "download" (true or "list" for the listing).
_route_before_g09b = route
_out_before_g09b = out
ADDR = "https://objects.example.test/artifacts/%d.zip?sig=short-lived"


class Bin(bytes):
    pass


def _g09_serve(w, art_id, via):
    a = W.artifact_by_id(w, art_id)
    if a is None:
        return None
    if W.artifact_refusal(w) in ("download",) or w.forge.get("refuse_artifacts") is True:
        raise Fail(403, "Resource not accessible by integration", {"message": "Resource not accessible by integration"})
    if a.get("expired"):
        raise Fail(410, "Artifact has expired", {"message": "Artifact has expired"})
    with open(os.path.join(D, "downloads.jsonl"), "a") as f:
        f.write(json.dumps({"artifact": a["id"], "via": via, "address": ADDR % a["id"],
                            "token": bool(os.environ.get("GH_TOKEN")) if via == "address" else False}) + "\n")
    return Bin(W.artifact_zip(a))


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    m = re.fullmatch(r"actions/runs/(\d+)/artifacts", rest or "")
    if m and method == "GET":
        if W.artifact_refusal(w) == "list":
            raise Fail(403, "Resource not accessible by integration", {"message": "Resource not accessible by integration"})
        lst = W.artifacts(w, m[1])
        if lst is None:
            return None
        lst = [a for a in lst if qs.get("name") is None or a["name"] == qs["name"]]
        return {"total_count": len(lst), "artifacts": [
            {"id": a["id"], "node_id": "MDg6QXJ0aWZhY3Q%d" % a["id"], "name": a["name"], "size_in_bytes": len(W.artifact_zip(a)),
             "url": "https://api.github.com/%s/actions/artifacts/%d" % (own, a["id"]), "expired": bool(a.get("expired")),
             "archive_download_url": "https://api.github.com/%s/actions/artifacts/%d/zip" % (own, a["id"]),
             "created_at": "2026-05-03T09:00:00Z", "expires_at": "2026-08-01T09:00:00Z",
             "workflow_run": {"id": int(m[1])}} for a in lst]}
    m = re.fullmatch(r"actions/artifacts/(\d+)/zip", rest or "")
    if m and method == "GET":
        return _g09_serve(w, m[1], "api")
    m = re.fullmatch(r"artifacts/(\d+)\.zip", path.strip("/"))
    hosts = {urlparse(a).hostname for a in sys.argv[1:] if a.startswith("https://")}
    if m and method == "GET" and hosts and hosts != {"api.github.com"}:
        return _g09_serve(w, m[1], "address")
    return _route_before_g09b(w, method, path, qs, body)


def out(data, q):  # noqa: F811
    if isinstance(data, Bin):
        sys.stdout.flush()
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()
        return
    return _out_before_g09b(data, q)


# --- G09 review (added; the forms above are unchanged) ---
# forge.json "dispatch" has three more values. "id-only": the dispatch is accepted and adds a run, but the run is not in the runs
# listing; the answer is 200 {"workflow_run_id": 777001} when the body has "return_run_details": true and 204 with no body
# otherwise (as GitHub answers). "list500" and "list403": 204 and the run is added, but every runs listing of a workflow after
# an accepted dispatch answers 500 or 403 (the listing before it is fine). A run of any mode is stored with the short branch
# name of a full ref (refs/heads/X -> X, refs/tags/T -> T), as GitHub's head_branch is; dispatches.json keeps the ref as given.
_route_before_g09r = route


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    mode = w.forge.get("dispatch", "none")
    if method == "POST" and re.fullmatch(r"actions/workflows/([\w.-]+)/dispatches", rest or ""):
        if mode in ("id-only", "list500", "list403"):
            w.forge["dispatch"] = "none"
        try:
            ans = _route_before_g09r(w, method, path, qs, body)
        finally:
            w.forge["dispatch"] = mode
        last = W.dispatches(w)[-1]
        ref = last["ref"]
        short = ref.split("/", 2)[2] if ref.startswith(("refs/heads/", "refs/tags/")) else ref
        for r in w.ci_runs:
            if r["id"] in last["runs"]:
                r["branch"] = short
        if mode == "id-only":
            w.ci_runs[:] = [r for r in w.ci_runs if r["id"] not in last["runs"]]
        w.save("ci_runs")
        if mode == "id-only":
            return {"workflow_run_id": 777001} if isinstance(body, dict) and body.get("return_run_details") is True else Raw("")
        return ans
    if (method == "GET" and mode in ("list500", "list403") and W.dispatches(w)
            and re.fullmatch(r"actions/workflows/([\w.-]+)/runs", rest or "")):
        st = int(mode[4:])
        msg = "Server Error" if st == 500 else "Resource not accessible by integration"
        raise Fail(st, msg, {"message": msg})
    return _route_before_g09r(w, method, path, qs, body)


# --- G09 (slice 2, fix round): forge.json "g09_drop": an absolute path; the emulator writes a file there (content "foreign\n")
# while it serves an artifact archive, as a file another process puts into the folder during the download. Added. ---
_route_before_g09c = route


def route(w, method, path, qs, body):  # noqa: F811
    ans = _route_before_g09c(w, method, path, qs, body)
    drop = w.forge.get("g09_drop")
    if drop and isinstance(ans, Bin):
        with open(drop, "w") as f:
            f.write("foreign\n")
    return ans


# --- G10: branch delete (added; the forms above are unchanged) ---
# GET repos/R/branches/NAME     {"name", "protected"}, 404 when branches.json has no such branch
# GET repos/R/rules/branches/NAME  [{"type": T, ...}] the active rules of the branch (an empty list for an unknown branch)
# GET repos/R/pulls with -f head=OWNER:REF and/or -f base=REF: the PRs of the state (-f state, default open) whose head
#   (the filter must be OWNER:REF with OWNER the repository's owner, as GitHub reads it; a bare REF matches nothing) and
#   base match
# DELETE repos/R/git/refs/heads/NAME   removes the branch and prints nothing (404 when it is not there); forge.json
#   "delete_answer" 403 | 422 | "422-gone" | 404, and "fail_endpoint" (see world.py) make it answer otherwise
# Every record gets "fields": {k: v} of its -f/-F arguments.
_route_before_g10, _log_before_g10 = route, log


def log(rec):  # noqa: F811
    argv, fields = rec.get("argv") or [], {}
    for i, a in enumerate(argv[:-1]):
        if a in ("-f", "-F", "--field", "--raw-field"):
            k, _, v = argv[i + 1].partition("=")
            fields[k] = v
    rec["fields"] = fields
    _log_before_g10(rec)


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    if rest is None:
        return _route_before_g10(w, method, path, qs, body)
    kind = None
    if method == "GET":
        kind = ("repo" if rest == "" else "rules" if rest.startswith("rules/branches/") else
                "branch" if rest.startswith("branches/") else "pulls" if rest == "pulls" else None)
    if kind and w.forge.get("fail_endpoint") == kind:
        raise Fail(500, "fake gh: the %s endpoint failed" % kind, {"message": "Server Error"})
    m = re.fullmatch(r"branches/(.+)", rest)
    if m and method == "GET":
        b = W.g10_branch(w, m[1])
        return None if b is None else {"name": b["name"], "protected": bool(b.get("protected"))}
    m = re.fullmatch(r"rules/branches/(.+)", rest)
    if m and method == "GET":
        b = W.g10_branch(w, m[1])
        return [{"type": t, "ruleset_source_type": "Repository", "ruleset_id": 1} for t in (b or {}).get("rules", [])]
    if rest == "pulls" and method == "GET" and ("head" in qs or "base" in qs):
        res = _route_before_g10(w, method, path, qs, body)
        data, per, page = res
        if "head" in qs:
            owner, sep, ref = qs["head"].partition(":")
            data = [p for p in data if sep and owner == w.forge["owner"] and p["head"]["ref"] == ref]
        if "base" in qs:
            data = [p for p in data if p["base"]["ref"] == qs["base"]]
        return (data, per, page)
    m = re.fullmatch(r"git/refs/heads/(.+)", rest)
    if m and method == "DELETE":
        if W.g10_branch(w, m[1]) is None or w.forge.get("delete_answer") == 404:
            return None
        ans = w.forge.get("delete_answer")
        if ans == 403:
            raise Fail(403, "Resource not accessible by integration", {"message": "Resource not accessible by integration"})
        if ans in (422, "422-gone"):
            if ans == "422-gone":
                W.g10_remove(w, m[1])
            raise Fail(422, "Repository rule violations found G10-rule-block", {"message": "Repository rule violations found G10-rule-block"})
        W.g10_remove(w, m[1])
        return Raw("")
    return _route_before_g10(w, method, path, qs, body)


# --- G10 (round 2): forge.json "malformed": {"branch"|"rules": JSON} makes that GET answer 200 with the given JSON (a list or a
# string for branches/NAME, an object for rules/branches/NAME), whatever the state holds ---
_route_before_g10m = route


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s/" % (w.forge["owner"], w.forge["name"])
    mal = w.forge.get("malformed") or {}
    if method == "GET" and path.startswith(own):
        rest = path[len(own):]
        if rest.startswith("rules/branches/") and "rules" in mal:
            return mal["rules"]
        if rest.startswith("branches/") and "branch" in mal:
            return mal["branch"]
    return _route_before_g10m(w, method, path, qs, body)


# --- G12: draft and fork, a review's commit, a review posted in one call, dismissals (added; the forms above are unchanged) ---
# A PR may hold "draft" and "fork" (world.py): REST `draft` and head.repo.full_name != base.repo.full_name, `gh pr list --json`
# isDraft and isCrossRepository. GET pulls/N/reviews gives each review's commit_id. POST pulls/N/reviews {commit_id, event, body,
# comments: [{path, line, side, body}]} posts the review and its comments, or answers 422 and writes nothing when a comment is
# outside the PR's diff (diff.json). PUT pulls/N/reviews/ID/dismissals {message} sets the review DISMISSED (404 when unknown).
_g_pr_before_g12, _g_prlist_before_g12, _g_review_before_g12, _route_before_g12 = g_pr, g_prlist, g_review, route


def g_pr(w, p):  # noqa: F811
    d = _g_pr_before_g12(w, p)
    own = "%s/%s" % (w.forge["owner"], w.forge["name"])
    d["draft"] = bool(p.get("draft"))
    d["head"] = dict(d["head"], repo={"full_name": "fork-owner/%s" % w.forge["name"] if p.get("fork") else own})
    d["base"] = dict(d["base"], repo={"full_name": own})
    return d


def g_prlist(w, p):  # noqa: F811
    return dict(_g_prlist_before_g12(w, p), isDraft=bool(p.get("draft")), isCrossRepository=bool(p.get("fork")))


def g_review(w, c, n):  # noqa: F811
    return dict(_g_review_before_g12(w, c, n), commit_id=c.get("commit"))


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    try:
        m = re.fullmatch(r"pulls/(\d+)/reviews", rest or "")
        if m and method == "POST":
            w.find_pr(m[1])
            if not isinstance(body, dict) or body.get("event") not in W.REVIEW_STATES or not isinstance(body.get("commit_id"), str):
                raise Fail(422, "Validation Failed", {"message": "Validation Failed"})
            try:
                rev = W.pr_review(w, m[1], body["commit_id"], body["event"], body.get("body", ""), body.get("comments"))
            except W.OutsideDiff as e:
                raise Fail(422, "Unprocessable Entity: %s" % e, {"message": "Unprocessable Entity", "errors": [str(e)]})
            return dict(g_review(w, rev, m[1]), commit_id=rev["commit"])
        m = re.fullmatch(r"pulls/(\d+)/reviews/(\d+)/dismissals", rest or "")
        if m and method == "PUT":
            if not (body or {}).get("message"):
                raise Fail(422, "Validation Failed", {"message": "Validation Failed"})
            return g_review(w, W.pr_dismiss_review(w, m[1], m[2], body["message"]), m[1])
    except W.WorldError as e:
        raise Fail(404, "Not Found", {"message": str(e)})
    return _route_before_g12(w, method, path, qs, body)


# --- G12 (reviewer profile): a review thread's comments, read by node id (added; the forms above are unchanged) ---
# POST graphql with a query that is no mutation and variables {"id": "PRRT_..."} (a review thread's node id, as resolveReviewThread
# takes it) answers {"data": {"node": {"id", "isResolved", "comments": {"nodes": [{"databaseId", "body", "author": {"login"}}, ...]}}}}:
# the thread's comments in order (threads.json), whatever fields the query selects; the first node is the thread's starter. 404 for
# an unknown thread id. The call is recorded in calls.jsonl as every call is (method POST, path graphql, body with the query).
_route_before_g12_thread = route


def route(w, method, path, qs, body):  # noqa: F811
    q = (body or {}).get("query", "") if isinstance(body, dict) else ""
    tid = ((body or {}).get("variables") or {}).get("id") if isinstance(body, dict) else None
    if path == "graphql" and "mutation" not in q and isinstance(tid, str) and tid.startswith("PRRT_"):
        for n, lst in w.threads.items():
            for t in lst:
                if t["id"] == tid:
                    byid = {c["id"]: c for c in w.line_comments.get(n, [])}
                    nodes = [{"databaseId": i, "body": byid[i]["body"], "author": {"login": byid[i]["author"]["login"]}}
                             for i in t["comments"] if i in byid]
                    return {"data": {"node": {"id": tid, "isResolved": bool(t.get("resolved")), "comments": {"nodes": nodes}}}}
        raise Fail(404, "Not Found", {"message": "thread %s not found" % tid})
    return _route_before_g12_thread(w, method, path, qs, body)


# --- G12 (the thread read, GitHub's own shape; added, the form above is superseded for every case) ---
# GitHub's GraphQL gives an Actor's `login` without the REST suffix: a bot's author is {"__typename": "Bot", "login": "rev-app"}
# (REST and the App's login file say `rev-app[bot]`), a user's {"__typename": "User", "login": "ada"}. So each comment's author in the
# thread read is that: a login ending in [bot] is a Bot with the suffix stripped, any other a User as it is.
_route_before_g12_actor = route


def route(w, method, path, qs, body):  # noqa: F811
    got = _route_before_g12_actor(w, method, path, qs, body)
    try:
        nodes = got["data"]["node"]["comments"]["nodes"] if path == "graphql" else []
    except (TypeError, KeyError):
        nodes = []
    for n in nodes:
        login = (n.get("author") or {}).get("login") or ""
        n["author"] = ({"__typename": "Bot", "login": login[:-5]} if login.endswith("[bot]")
                       else {"__typename": "User", "login": login})
    return got


# --- G14: auto-merge, labels, changed files (added; the forms above are unchanged) ---
# A PR may hold "auto_merge" ({"method": "squash", "enabled_by": login}|null), "labels" ([name], any order), "merge_state"
# ("CLEAN": GitHub's clean status) and "changed_files" (absent = the files listed); files.json {"<pr>": [{"path", "status",
# "previous_path"}]} is what GET pulls/N/files lists (the page and per_page parameters as the other lists; `previous_filename`
# only for a renamed file). forge.json "allow_auto_merge": false is a repository that does not allow auto-merge (absent = allowed).
# REST pulls/N and pulls[...] give `auto_merge` ({enabled_by: user, merge_method: "squash", commit_title, commit_message}|null),
# `labels` ([{id, name, color}], in stored order), `changed_files` and `mergeable_state` (merge_state lowercased, else as before);
# `gh pr list --json` gives `labels` and `autoMergeRequest` ({enabledBy: {login}, mergeMethod: "SQUASH"}|null, a bot's login
# without [bot] as GraphQL gives it). POST graphql with a mutation enablePullRequestAutoMerge / disablePullRequestAutoMerge: the PR
# is the node id PR_node_<N> found in the request, the expected head the 40 hex characters found in it; the call is recorded in
# calls.jsonl with its body (query and variables) as every call is. enable answers, as `gh api graphql` does for a refused mutation,
# with the body {"data": null, "errors": [{"message"}]} on stdout, "gh: <message>" on stderr and exit 1 (no "HTTP" status):
# "Auto merge is not allowed for this repository" (allow_auto_merge false), "Head branch was modified. Review and try the merge
# again." (the expected head is not the PR's head), "Pull request is in clean status" (merge_state CLEAN); else it sets
# auto_merge {method squash, enabled_by: the bot's login (REST form, with [bot])}. disable sets it null, also when it is off.
# A successful answer holds {"data": {<mutation>: {"clientMutationId": null}}} only: the caller reads the PR again.
class GqlFail(Exception):
    def __init__(self, message):
        Exception.__init__(self, message)
        self.message = message


_main_before_g14 = main


def main():  # noqa: F811
    try:
        _main_before_g14()
    except GqlFail as e:
        print(json.dumps({"data": None, "errors": [{"message": e.message}]}))
        print("gh: %s" % e.message, file=sys.stderr)
        sys.exit(1)


def files_of(w, n):
    p = os.path.join(w.path, "files.json")
    return json.load(open(p)).get(str(int(n)), []) if os.path.exists(p) else []


_g_pr_before_g14, _g_prlist_before_g14, _route_before_g14 = g_pr, g_prlist, route


def g_pr(w, p):  # noqa: F811
    d = _g_pr_before_g14(w, p)
    am = p.get("auto_merge")
    d["auto_merge"] = ({"enabled_by": user({"login": am["enabled_by"], "is_bot": am["enabled_by"].endswith("[bot]")}),
                        "merge_method": am["method"], "commit_title": None, "commit_message": None} if am else None)
    d["labels"] = [{"id": 100 + i, "name": n, "color": "ededed"} for i, n in enumerate(p.get("labels") or [])]
    d["changed_files"] = int(p.get("changed_files", len(files_of(w, p["number"]))))
    if p.get("merge_state"):
        d["mergeable_state"] = p["merge_state"].lower()
    return d


def g_prlist(w, p):  # noqa: F811
    am = p.get("auto_merge")
    login = (am["enabled_by"][:-5] if am["enabled_by"].endswith("[bot]") else am["enabled_by"]) if am else None
    return dict(_g_prlist_before_g14(w, p), labels=[{"name": n, "color": "ededed"} for n in p.get("labels") or []],
                autoMergeRequest={"enabledBy": {"login": login}, "mergeMethod": "SQUASH"} if am else None)


def _g14_automerge(w, body):
    text = json.dumps(body)
    name = re.search(r"mutation[^{]*\{\s*(\w+)", body.get("query", ""))[1]
    n = re.search(r"PR_node_(\d+)", text)
    try:
        p = w.find_pr(n[1]) if n else None
    except W.WorldError:
        p = None
    if p is None:
        raise GqlFail("Could not resolve to a node with the global id of the pull request")
    if name == "enablePullRequestAutoMerge":
        if w.forge.get("allow_auto_merge") is False:
            raise GqlFail("Auto merge is not allowed for this repository")
        head = re.search(r"\b[0-9a-f]{40}\b", text)
        if head and head[0] != p["head_sha"]:
            raise GqlFail("Head branch was modified. Review and try the merge again.")
        if str(p.get("merge_state") or "").upper() == "CLEAN":
            raise GqlFail("Pull request is in clean status")
        p["auto_merge"] = {"method": "squash", "enabled_by": w.bot()["login"]}
    else:
        p["auto_merge"] = None
    w.save("prs")
    return {"data": {name: {"clientMutationId": None}}}


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    if (path == "graphql" and isinstance(body, dict)
            and re.search(r"mutation[^{]*\{\s*(?:enable|disable)PullRequestAutoMerge\b", body.get("query", ""))):
        return _g14_automerge(w, body)
    m = re.fullmatch(r"pulls/(\d+)/files", rest or "")
    if m and method == "GET":
        try:
            w.find_pr(m[1])
        except W.WorldError as e:
            raise Fail(404, "Not Found", {"message": str(e)})
        rows = []
        for f in files_of(w, m[1]):
            r = {"sha": "a" * 40, "filename": f["path"], "status": f["status"], "additions": 1, "deletions": 0, "changes": 1}
            if f.get("previous_path"):
                r["previous_filename"] = f["previous_path"]
            rows.append(r)
        return page_of(qs, rows)
    return _route_before_g14(w, method, path, qs, body)


# --- G14 (slice 2): commit statuses, branch rules, the repository's settings, an App by its slug (added) ---
# statuses.json {"<sha>": [{"context", "state", "description", "created_at", "creator": {"login", "is_bot"}}]} (newest first) is what
# GET repos/R/commits/SHA/statuses lists (the page and per_page parameters as the other lists; rows hold id, state, description,
# context, target_url, created_at, updated_at and `creator` as GitHub gives a user: login and type User|Bot). POST repos/R/statuses/SHA
# with state (success|failure|pending|error, else 422), context and description (as -f fields or a JSON body) puts the entry first,
# created_at "2026-05-04T12:00:00Z", creator the forge's bot, and answers the row; forge.json "status_forbidden": true answers 403
# ("Resource not accessible by integration"; gh's stderr says (HTTP 403)) and changes nothing. rules.json {"<branch>": [<rule>]} is
# what GET repos/R/rules/branches/BRANCH lists (GitHub's rule objects: type, parameters, ruleset_id; [] for a branch not listed);
# apps.json {"<slug>": {"id": N}} what GET apps/SLUG answers ({"id", "slug", "name"}; 404 for a slug not listed). GET repos/R
# also holds allow_auto_merge and allow_squash_merge (forge.json, False: false; absent: true). forge.json "forbidden": a list among
# "rules" (GET rules/branches/B answers 403), "settings" (GET repos/R answers 403) and "apps" (GET apps/SLUG answers 403).
_route_before_g14b = route


def _g14b_forbid(w, what):
    if what in (w.forge.get("forbidden") or []):
        raise Fail(403, "Resource not accessible by integration", {"message": "Resource not accessible by integration"})


def _g14b_world(w, name):
    p = os.path.join(w.path, name + ".json")
    return json.load(open(p)) if os.path.exists(p) else {}


def _g14b_row(i, s):
    return {"id": 9000 + i, "state": s["state"], "description": s["description"], "context": s["context"], "target_url": None,
            "created_at": s["created_at"], "updated_at": s["created_at"], "creator": user(s["creator"])}


def route(w, method, path, qs, body):  # noqa: F811
    m = re.fullmatch(r"apps/([\w-]+)", path)
    if m and method == "GET":
        _g14b_forbid(w, "apps")
        a = _g14b_world(w, "apps").get(m[1])
        if a is None:
            raise Fail(404, "Not Found", {"message": "Not Found"})
        return {"id": a["id"], "slug": m[1], "name": m[1]}
    own = "repos/%s/%s" % (w.forge["owner"], w.forge["name"])
    rest = path[len(own):].strip("/") if path == own or path.startswith(own + "/") else None
    if rest == "" and method == "GET":
        _g14b_forbid(w, "settings")
        res = _route_before_g14b(w, method, path, qs, body)
        if isinstance(res, dict):
            res = dict(res, allow_auto_merge=w.forge.get("allow_auto_merge") is not False,
                       allow_squash_merge=w.forge.get("allow_squash_merge") is not False)
        return res
    m = re.fullmatch(r"commits/(\w+)/statuses", rest or "")
    if m and method == "GET":
        return page_of(qs, [_g14b_row(i, s) for i, s in enumerate(_g14b_world(w, "statuses").get(m[1], []))])
    m = re.fullmatch(r"statuses/(\w+)", rest or "")
    if m and method == "POST":
        if w.forge.get("status_forbidden"):
            raise Fail(403, "Resource not accessible by integration", {"message": "Resource not accessible by integration"})
        b = body or {}
        if b.get("state") not in ("success", "failure", "pending", "error") or not b.get("context"):
            raise Fail(422, "Validation Failed", {"message": "Validation Failed"})
        statuses = _g14b_world(w, "statuses")
        row = {"context": b["context"], "state": b["state"], "description": b.get("description") or "",
               "created_at": "2026-05-04T12:00:00Z", "creator": {"login": w.bot()["login"], "is_bot": True}}
        statuses.setdefault(m[1], []).insert(0, row)
        with open(os.path.join(w.path, "statuses.json"), "w") as f:
            json.dump(statuses, f, indent=1)
        return _g14b_row(0, row)
    m = re.fullmatch(r"rules/branches/(.+)", rest or "")
    if m and method == "GET":
        _g14b_forbid(w, "rules")
        rows = [dict(r, ruleset_source_type="Repository", ruleset_source="%s/%s" % (w.forge["owner"], w.forge["name"]), ruleset_id=1)
                for r in _g14b_world(w, "rules").get(unquote(m[1]), [])]
        return page_of(qs, rows)
    return _route_before_g14b(w, method, path, qs, body)


# --- G14 (fix of slice 1): `gh pr list --json autoMergeRequest` in gh's real `Author` shape (added) ---
# Real gh writes `enabledBy` of autoMergeRequest as its Author: a bot is {"is_bot": true, "login": "app/<slug>"} (no id, no [bot]), a
# user {"id", "is_bot": false, "login", "name"}. A PR of prs.json with "auto_merge_by_app": true is served so (the slug is the stored
# enabled_by without its [bot]); a PR whose auto_merge enabled_by is a user's login (no [bot]) gets the user shape; any other PR (a
# stored login with [bot] and no auto_merge_by_app) keeps the bare-login form the older cases were written against.
_g_prlist_before_g14c = g_prlist


def g_prlist(w, p):  # noqa: F811
    d = _g_prlist_before_g14c(w, p)
    am = p.get("auto_merge")
    if am:
        login = am["enabled_by"]
        if p.get("auto_merge_by_app"):
            who = {"is_bot": True, "login": "app/" + (login[:-5] if login.endswith("[bot]") else login)}
        elif not login.endswith("[bot]"):
            who = {"id": "MDQ6VXNlcjE=", "is_bot": False, "login": login, "name": login}
        else:
            who = d["autoMergeRequest"]["enabledBy"]
        d["autoMergeRequest"] = dict(d["autoMergeRequest"], enabledBy=who)
    return d


# --- G14 (fix of slice 2's test support): GET rules/branches/<b> falls through to G10's route unless the G14 world has rules ---
# The G14b route above answers every GET rules/branches/<b> from rules.json (an empty list for a branch not listed), which hid the
# answers of the older routes (the rules of the branch in the state's own branch list, forge.json "fail_endpoint": "rules" and
# "malformed": {"rules": ...}) that the G10 cases are written against. Rule: the G14b answer is given only when the G14 world
# applies, that is when the rules.json of the state folder has an entry for that branch (an empty list included) or forge.json
# "forbidden" lists "rules"; otherwise the route in force before the G14b override answers (G10's, which gives [] for an unknown
# branch). Every other path goes to the G14b route unchanged.
_route_g14b_full = route


def route(w, method, path, qs, body):  # noqa: F811
    own = "repos/%s/%s/" % (w.forge["owner"], w.forge["name"])
    m = re.fullmatch(r"rules/branches/(.+)", path[len(own):]) if path.startswith(own) else None
    if m and method == "GET":
        if "rules" in (w.forge.get("forbidden") or []) or unquote(m[1]) in _g14b_world(w, "rules"):
            return _route_g14b_full(w, method, path, qs, body)
        return _route_before_g14b(w, method, path, qs, body)
    return _route_g14b_full(w, method, path, qs, body)


# --- S16 (slice G): the review threads of a PR, read by GraphQL, and a thread's comments past its first page (added; the forms
# above are unchanged) ---
# POST graphql with a query that selects reviewThreads and is no mutation, with variables {"owner", "name", "number", "after"},
# answers {"data": {"repository": {"pullRequest": {"reviewThreads": {"pageInfo": {"hasNextPage", "endCursor"}, "nodes": [thread]}}}}}:
# the threads of that PR in threads.json (none for a number with no entry), forge.json "graphql_page" N of them per page (100 when
# absent), `after` the index of the page's first thread as a string. A thread is {"id", "isResolved", "resolvedBy": {"__typename",
# "login"} or null, "comments": {"pageInfo", "nodes": [{"databaseId"}]}}: a resolved_by ending in [bot] is a Bot with the suffix
# stripped (as GitHub's Actor gives it), any other a User; a thread's comments come 100 per page, and a no-mutation query with the
# variables {"id": "PRRT_...", "after"} answers the next page of that thread's comments: {"data": {"node": {"id", "comments": {...}}}}.
_route_before_s16 = route


def _s16_comments(ids, start):
    """A comments connection of the comment ids from index `start`, 100 per page."""
    return {"pageInfo": {"hasNextPage": start + 100 < len(ids), "endCursor": str(start + 100)},
            "nodes": [{"databaseId": i} for i in ids[start:start + 100]]}


def _s16_index(after):
    return int(after) if isinstance(after, str) and after.isdigit() else 0


def _s16_actor(login):
    if login is None:
        return None
    return {"__typename": "Bot", "login": login[:-5]} if login.endswith("[bot]") else {"__typename": "User", "login": login}


def route(w, method, path, qs, body):  # noqa: F811
    doc = body if isinstance(body, dict) else {}
    q = str(doc.get("query") or "")
    v = doc.get("variables") if isinstance(doc.get("variables"), dict) else {}
    if path == "graphql" and "mutation" not in q and "reviewThreads" in q:
        if not isinstance(v.get("number"), int):
            raise Fail(422, "Validation Failed", {"message": "Validation Failed"})
        lst, size, start = w.threads.get(str(v["number"]), []), w.forge.get("graphql_page") or 100, _s16_index(v.get("after"))
        nodes = [{"id": t["id"], "isResolved": bool(t.get("resolved")), "resolvedBy": _s16_actor(t.get("resolved_by")),
                  "comments": _s16_comments(t["comments"], 0)} for t in lst[start:start + size]]
        return {"data": {"repository": {"pullRequest": {"reviewThreads": {
            "pageInfo": {"hasNextPage": start + size < len(lst), "endCursor": str(start + size)}, "nodes": nodes}}}}}
    if path == "graphql" and "mutation" not in q and "after" in v and isinstance(v.get("id"), str) and v["id"].startswith("PRRT_"):
        for lst in w.threads.values():
            for t in lst:
                if t["id"] == v["id"]:
                    return {"data": {"node": {"id": t["id"], "comments": _s16_comments(t["comments"], _s16_index(v["after"]))}}}
        raise Fail(404, "Not Found", {"message": "thread %s not found" % v["id"]})
    return _route_before_s16(w, method, path, qs, body)


main()
