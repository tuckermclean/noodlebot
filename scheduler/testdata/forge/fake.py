"""The fake forge: a backend of scheduler/forge.py that keeps everything as files (G04, change 7). Frozen after the RED
commit of G04's slice 1: the conformance suite and the loop's end-to-end case drive it.

The loader instantiates `Backend(path)`; `path` is the state folder, whose layout is documented in world.py (next to
this file): forge.json, prs.json, issues.json, comments.json, ... and the `fail` switch. Every call reads the folder
afresh and writes its changes back, so a test may edit the files between calls (merge a PR: state "merged", merged_at,
closed_at). `repo clone-url` is `<path>/repo.git`, a bare repository the test creates; `branch push` pushes to it.

Methods are named <family>_<op> (`-` -> `_`) and take the keyword arguments of the interface; results are the normalised
shapes of the interface (a "url" is added to PRs, issues, comments, reviews and line comments). Failures raise
forge.ForgeError. The backend does not raise CapabilityOff: the core refuses an operation whose capability is off
(visibility: repo visibility; pin: issue pin, issue unpin; resolve_threads: pr resolve-thread; site: site publish);
should one reach this backend anyway, it raises a plain ForgeError, so nothing is silently done.
URLs are fake://<owner>/<name>[/issues/N | /pull/N | /commit/SHA].
"""
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import forge  # the core module: ForgeError (the loader has imported it already)
import world as _world


class Backend:
    name = "fake"

    def __init__(self, path):
        self.path = path
        self.capabilities = frozenset(_world.World(path).capabilities())

    # --- plumbing ---
    def _w(self, need=None):
        w = _world.World(self.path)
        if w.failing():
            raise forge.ForgeError("fake forge: the call failed (the fail switch is on)")
        if need and need not in w.capabilities():
            raise forge.ForgeError("fake forge: capability %s is off but the operation was called" % need)
        return w

    def _do(self, fn, *a, **k):
        try:
            return fn(*a, **k)
        except _world.WorldError as e:
            raise forge.ForgeError("fake forge: %s" % e)

    def _url(self, w, kind, ref=None):
        base = "fake://%s/%s" % (w.forge["owner"], w.forge["name"])
        return base + {"repo": "", "issue": "/issues/%s", "pr": "/pull/%s", "commit": "/commit/%s"}[kind] % ((ref,) if kind != "repo" else ())

    def _with_url(self, w, obj, kind, ref=None):
        out = dict(obj)
        out["url"] = self._url(w, kind, ref if ref is not None else obj.get("number"))
        return out

    def _pr(self, w, p):
        return self._with_url(w, p, "pr")

    def _issue(self, w, i):
        return self._with_url(w, i, "issue")

    def _comments(self, w, lst, number, kind):
        return [dict(c, url=self._url(w, kind, number) + "#c%d" % c["id"]) for c in lst]

    def _lc(self, w, lst, number):
        out = []
        for c in lst:
            d = {k: v for k, v in c.items() if k != "outdated"}
            d["url"] = self._url(w, "pr", number) + "#r%d" % c["id"]
            out.append(d)
        return out

    # --- repo ---
    def repo_visibility(self):
        w = self._w("visibility")
        return "private" if w.forge.get("private") else "public"

    def repo_default_branch(self):
        return self._w().forge["default_branch"]

    def repo_clone_url(self):
        self._w()
        return os.path.join(self.path, "repo.git")

    def repo_url(self, kind="repo", ref=None):
        w = _world.World(self.path)
        if kind not in ("repo", "issue", "pr", "commit"):
            raise forge.ForgeError("fake forge: bad url kind %r" % (kind,))
        return self._url(w, kind, ref)

    def repo_identities(self):
        w = self._w()
        return {"owner": w.forge["owner"], "bot": w.forge.get("bot")}

    # --- pull requests ---
    def pr_list(self, state="open", limit=None, fields=None):
        w = self._w()
        return [self._pr(w, p) for p in self._do(w.pr_list, state, limit)]

    def pr_view(self, number):
        w = self._w()
        return self._pr(w, self._do(w.find_pr, number))

    def pr_create(self, head, base, title, body):
        w = self._w()
        return self._pr(w, self._do(w.pr_create, head, base, title, body))

    def pr_edit(self, number, title=None, body=None):
        w = self._w()
        return self._pr(w, self._do(w.pr_edit, number, title, body))

    def pr_comment(self, number, body):
        w = self._w()
        self._do(w.find_pr, number)
        c = self._do(w.comment_add, number, body)
        return self._comments(w, [c], number, "pr")[0]

    def pr_comments(self, number):
        w = self._w()
        self._do(w.find_pr, number)
        return self._comments(w, w.comments_of(number), number, "pr")

    def pr_reviews(self, number):
        w = self._w()
        self._do(w.find_pr, number)
        return self._comments(w, w.reviews.get(str(int(number)), []), number, "pr")

    def pr_line_comments(self, number):
        w = self._w()
        self._do(w.find_pr, number)
        return self._lc(w, w.line_comments.get(str(int(number)), []), number)

    def pr_reply(self, number, to, body):
        w = self._w()
        self._do(w.find_pr, number)
        return self._lc(w, [self._do(w.reply, number, to, body)], number)[0]

    def pr_resolve_thread(self, thread):
        w = self._w("resolve_threads")
        self._do(w.resolve_thread, thread)
        return {}

    # --- issues ---
    def issue_list(self, label, state="open", oldest_first=False):
        w = self._w()
        return [self._issue(w, i) for i in self._do(w.issue_list, label, state, oldest_first)]

    def issue_view(self, number):
        w = self._w()
        return self._issue(w, self._do(w.find_issue, number))

    def issue_comments(self, number, since=None):
        w = self._w()
        self._do(w.find_issue, number)
        return self._comments(w, w.comments_of(number, since), number, "issue")

    def issue_create(self, title, body, labels=None):
        w = self._w()
        return self._issue(w, self._do(w.issue_create, title, body, labels))

    def issue_edit(self, number, title=None, body=None):
        w = self._w()
        return self._issue(w, self._do(w.issue_edit, number, title, body))

    def issue_comment(self, number, body):
        w = self._w()
        self._do(w.find_issue, number)
        return self._comments(w, [self._do(w.comment_add, number, body)], number, "issue")[0]

    def issue_close(self, number):
        w = self._w()
        return self._issue(w, self._do(w.issue_edit, number, None, None, "closed"))

    def issue_reopen(self, number):
        w = self._w()
        return self._issue(w, self._do(w.issue_edit, number, None, None, "open"))

    def issue_pin(self, number):
        w = self._w("pin")
        self._do(w.pin, number, True)
        return {}

    def issue_unpin(self, number):
        w = self._w("pin")
        self._do(w.pin, number, False)
        return {}

    def issue_events(self, number):
        w = self._w()
        self._do(w.find_issue, number)
        return list(w.events.get(str(int(number)), []))

    def issue_react(self, comment, reaction="+1"):
        w = self._w()
        self._do(w.react, comment, reaction)
        return {}

    # --- labels ---
    def label_list(self):
        return list(self._w().labels)

    def label_ensure(self, name, color, description):
        w = self._w()
        return {"name": name, "created": w.label_ensure(name, color, description)}

    def label_add(self, number, name):
        w = self._w()
        self._do(w.label_add, number, name)
        return {}

    def label_remove(self, number, name):
        w = self._w()
        self._do(w.label_remove, number, name)
        return {}

    # --- checks, CI, site, push ---
    def commit_checks(self, sha):
        return list(self._w().checks.get(sha, []))

    def ci_runs(self, workflow, sha, branch=None, event=None):
        w = self._w()
        return [{k: r[k] for k in ("id", "status", "conclusion", "head_sha", "created_at")}
                for r in w.ci(workflow, sha, branch, event)]

    def site_publish(self, target, input):
        w = self._w("site")
        with open(input) as f:
            body = json.load(f)
        self._do(w.site_publish, target, body["files"])
        return {}

    def branch_push(self, path, branch):
        self._w()
        r = subprocess.run(["git", "-C", path, "push", "--quiet", os.path.join(self.path, "repo.git"), branch],
                           capture_output=True, text=True)
        if r.returncode:
            raise forge.ForgeError("fake forge: push failed: %s" % r.stderr.strip()[:300])
        return {}

    # --- R02-AC-6: the operations of R02's change 6 (added; the methods above are replaced below where they change) ---
    def pr_close(self, number):
        w = self._w()
        p = self._do(w.find_pr, number)
        if p["state"] == "merged":
            raise forge.ForgeError("fake forge: pull request %s is merged" % number)
        if p["state"] == "open":
            p["state"], p["closed_at"] = "closed", _world.NOW
            w.save("prs")
        return self._pr(w, p)

    def ci_rerun(self, run):
        w = self._w()
        r = next((x for x in w.ci_runs if x["id"] == int(run)), None)
        if r is None:
            raise forge.ForgeError("fake forge: run %s not found" % run)
        if r["status"] != "completed":
            raise forge.ForgeError("fake forge: run %s is still in progress" % run)
        r["status"], r["conclusion"] = "queued", None
        w.save("ci_runs")
        return {}

    def repo_permissions(self):
        perm = self._w().forge.get("permissions") or {}
        return {k: bool(perm.get(k, True)) for k in ("read", "write", "admin")}


def _r02_pr_view(self, number):
    w = self._w()
    p = self._do(w.find_pr, number)
    out = self._pr(w, p)
    out["merge_commit"] = p.get("merge_commit") if p["state"] == "merged" else None
    return out


def _r02_ci_runs(self, workflow=None, sha=None, branch=None, event=None):
    w = self._w()
    runs = [r for r in w.ci_runs if (not workflow or r["workflow"] == workflow) and (not sha or r["head_sha"] == sha)
            and (not branch or r["branch"] == branch) and (not event or r["event"] == event)]
    runs.sort(key=lambda r: (r["created_at"], r["id"]), reverse=True)
    return [{k: r[k] for k in ("id", "status", "conclusion", "head_sha", "created_at")} for r in runs]


def _r02_issue_list(self, label=None, state="open", oldest_first=False):
    w = self._w()
    if state not in ("open", "closed", "all"):
        raise forge.ForgeError("fake forge: bad state %r" % (state,))
    out = [i for i in w.issues if (not label or label in i["labels"]) and state in ("all", i["state"])]
    out.sort(key=lambda i: i["number"], reverse=not oldest_first)
    return [self._issue(w, i) for i in out]


_r02_repo_url_before = Backend.repo_url


def _r02_repo_url(self, kind="repo", ref=None):
    if kind == "run":
        if ref is None:
            raise forge.ForgeError("fake forge: bad url kind 'run' without a run id")
        w = _world.World(self.path)
        return "fake://%s/%s/actions/runs/%s" % (w.forge["owner"], w.forge["name"], ref)
    return _r02_repo_url_before(self, kind, ref)


Backend.pr_view, Backend.ci_runs, Backend.issue_list, Backend.repo_url = (
    _r02_pr_view, _r02_ci_runs, _r02_issue_list, _r02_repo_url)


# --- G08: ci logs (added) ---
def _g08_ci_logs(self, run, job=None):
    w = self._w("ci_logs")
    jobs = _world.ci_jobs(w, run)
    if jobs is None:
        raise forge.ForgeError("fake forge: run %s not found" % run)
    out = []
    for j in jobs:
        if job is not None and j["name"] != job:
            continue
        if _world.log_flag(w, "refuse_logs", j["id"]):
            raise forge.CapabilityOff("fake", "ci_logs")
        if _world.log_flag(w, "logs_gone", j["id"]):
            raise forge.ForgeError("fake forge: the log of job %s has expired" % j["id"])
        out.append({"id": j["id"], "name": j["name"], "conclusion": j["conclusion"], "log": j["log"]})
    return out


Backend.ci_logs = _g08_ci_logs


# --- G11: a record of the calls (added) ---
# With $FAKE_FORGE_CALLS set to a file, each call of a public method is appended to it as {"op", "args", "kwargs"}
# before the method runs, so a test can read whether the backend was called at all (fakegh.py's calls.jsonl, for the
# GitHub backend). Without the variable nothing is recorded and nothing changes.
def _g11_getattribute(self, name):
    attr = object.__getattribute__(self, name)
    rec = os.environ.get("FAKE_FORGE_CALLS")
    if not rec or name.startswith("_") or not callable(attr):
        return attr

    def logged(*args, **kwargs):
        with open(rec, "a") as f:
            f.write(json.dumps({"op": name, "args": list(args), "kwargs": kwargs}, default=str) + "\n")
        return attr(*args, **kwargs)
    return logged


Backend.__getattribute__ = _g11_getattribute


# --- G09: ci dispatch, and ci logs with an attempt and each job's web page (added) ---
# ci_dispatch(workflow, ref, input=None): input is a list of "name=value" strings (split at the first "=") or a dict; the
# world records the dispatch (ref and inputs) and adds a run, the result is {"id": <the run>}. forge.json "dispatch" "403"
# is the forge refusing (CapabilityOff ci_dispatch), "404" and "422" a rejected dispatch (ForgeError). ci_logs(run, job=None,
# attempt=None): attempt n gives that attempt's jobs (ForgeError when the run has no such attempt, CapabilityOff ci_logs
# when forge.json has "refuse_attempts"); every job has "html_url", fake://<owner>/<name>/<ci_job_urls.json path>.
def _g09_inputs(input):
    if isinstance(input, dict):
        return {str(k): str(v) for k, v in input.items()}
    out = {}
    for s in input or []:
        k, _, v = s.partition("=")
        out[k] = v
    return out


def _g09_ci_dispatch(self, workflow, ref, input=None):
    w = self._w("ci_dispatch")
    mode = w.forge.get("dispatch")
    if mode == "403":
        raise forge.CapabilityOff("fake", "ci_dispatch")
    if mode in ("404", "422"):
        raise forge.ForgeError("fake forge: the dispatch was rejected (HTTP %s)" % mode)
    return {"id": _world.dispatch(w, workflow, ref, _g09_inputs(input), 1)[0]}


_g09_ci_logs_before = Backend.ci_logs


def _g09_ci_logs(self, run, job=None, attempt=None):
    w = self._w("ci_logs")
    if attempt is None:
        out = _g09_ci_logs_before(self, run, job)
    else:
        if w.forge.get("refuse_attempts"):
            raise forge.CapabilityOff("fake", "ci_logs")
        jobs = _world.ci_attempt_jobs(w, run, attempt)
        if jobs is None:
            raise forge.ForgeError("fake forge: run %s has no attempt %s" % (run, attempt))
        out = [{"id": j["id"], "name": j["name"], "conclusion": j["conclusion"], "log": j["log"]}
               for j in jobs if job is None or j["name"] == job]
    base = "fake://%s/%s/" % (w.forge["owner"], w.forge["name"])
    return [dict(j, html_url=base + _world.job_path(w, run, j["id"])) for j in out]


Backend.ci_dispatch, Backend.ci_logs = _g09_ci_dispatch, _g09_ci_logs


# --- G09 (slice 2): ci artifact (added) ---
# ci_artifact(run, name, dir): the world's artifacts of the run (ci_artifacts.json) by name; none of that name, or an expired
# one, is a ForgeError naming the artifact and the run ("expired" for an expired one); forge.json "refuse_artifacts" (true,
# "list" or "download") is the forge refusing: CapabilityOff `ci_artifact`. A non-empty existing `dir` is a ForgeError before
# anything is written; an entry that is absolute, holds ".." or is a link is a ForgeError and nothing is written. The files
# are written under `dir` (created when missing; removed again on a failure when the call created it) with the exact bytes,
# and the result is {"id", "name", "dir", "files"} (files: paths relative to dir, in archive order).
def _g09_ci_artifact(self, run, name, dir):
    w = self._w("ci_artifact")
    if _world.artifact_refusal(w):
        raise forge.CapabilityOff("fake", "ci_artifact")
    lst = _world.artifacts(w, run)
    if lst is None:
        raise forge.ForgeError("fake forge: run %s not found" % run)
    got = [a for a in lst if a["name"] == name]
    if not got:
        raise forge.ForgeError("fake forge: run %s has no artifact named %r" % (run, name))
    art = got[0]
    if art.get("expired"):
        raise forge.ForgeError("fake forge: the artifact %r of run %s has expired" % (name, run))
    if os.path.isdir(dir) and os.listdir(dir):
        raise forge.ForgeError("fake forge: %s exists and is not empty" % dir)
    for e in art.get("entries", []):
        why = _world.entry_problem(e)
        if why:
            raise forge.ForgeError("fake forge: the artifact %r of run %s is refused: %s" % (name, run, why))
    made = not os.path.exists(dir)
    try:
        os.makedirs(dir, exist_ok=True)
        files = []
        for e in art.get("entries", []):
            p = os.path.join(dir, *e["name"].split("/"))
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "wb") as f:
                f.write(_world.entry_bytes(e))
            files.append(e["name"])
    except BaseException:
        if made:
            import shutil
            shutil.rmtree(dir, ignore_errors=True)
        raise
    return {"id": art["id"], "name": name, "dir": dir, "files": files}


Backend.ci_artifact = _g09_ci_artifact


# --- G10: branch delete (added) ---
# A branch is a head of repo.git. The checks, in order: a branch repo.git does not have is `gone`; the default branch, a
# protected branch (forge.json "protected_branches"), a branch whose rules (forge.json "branch_rules") list `deletion` and
# a branch that is the head or base of an open PR are refused with a ForgeError naming the branch and the reason; a deletion
# the world refuses (forge.json "refuse_branch_delete") is CapabilityOff `branch_delete`; else the head is removed.
def _g10_heads(self):
    r = subprocess.run(["git", "--git-dir", os.path.join(self.path, "repo.git"), "for-each-ref", "--format=%(refname:short)",
                        "refs/heads/"], capture_output=True, text=True)
    if r.returncode:
        raise forge.ForgeError("fake forge: cannot read the branches: %s" % r.stderr.strip()[:200])
    return r.stdout.split("\n")


def _g10_branch_delete(self, branch):
    w = self._w()
    if branch not in _g10_heads(self):
        return {"branch": branch, "result": "gone"}

    def refuse(why):
        raise forge.ForgeError("fake forge: branch %s is not deleted: %s" % (branch, why))
    if branch == w.forge["default_branch"]:
        refuse("it is the default branch")
    if branch in w.forge.get("protected_branches", []):
        refuse("it is a protected branch")
    if "deletion" in w.forge.get("branch_rules", {}).get(branch, []):
        refuse("a rule protects it from deletion")
    for p in w.prs:
        if p["state"] == "open" and branch in (p["head"], p["base"]):
            refuse("it is the head or base of the open pull request #%d" % p["number"])
    if _world.g10_flag(w, "refuse_branch_delete", branch):
        raise forge.CapabilityOff("fake", "branch_delete")
    r = subprocess.run(["git", "--git-dir", os.path.join(self.path, "repo.git"), "update-ref", "-d", "refs/heads/" + branch],
                       capture_output=True, text=True)
    if r.returncode:
        raise forge.ForgeError("fake forge: the deletion of %s failed: %s" % (branch, r.stderr.strip()[:200]))
    return {"branch": branch, "result": "deleted"}


Backend.branch_delete = _g10_branch_delete


# --- G12: draft and fork on a PR, `commit` on a review, pr review, pr dismiss-review, pr head-ref (added) ---
_g12_pr_before = Backend._pr
_g12_pr_reviews_before = Backend.pr_reviews


def _g12_pr(self, w, p):
    out = _g12_pr_before(self, w, p)
    out["draft"], out["fork"] = bool(p.get("draft")), bool(p.get("fork"))
    return out


def _g12_pr_reviews(self, number):
    return [dict(r, commit=r.get("commit")) for r in _g12_pr_reviews_before(self, number)]


def _g12_pr_review(self, number, commit, event, body, comments=None):
    w = self._w()
    rev = self._do(_world.pr_review, w, number, commit, event, body, comments)
    return {"id": rev["id"], "state": rev["state"], "head": commit, "url": self._url(w, "pr", number) + "#review%d" % rev["id"]}


def _g12_pr_dismiss_review(self, number, review, message):
    w = self._w()
    rev = self._do(_world.pr_dismiss_review, w, number, review, message)
    return dict(rev, commit=rev.get("commit"), url=self._url(w, "pr", number) + "#review%d" % rev["id"])


def _g12_pr_head_ref(self, number):
    """A ref repo.git has: refs/pull/N/head, else the PR's branch."""
    w = self._w()
    p = self._do(w.find_pr, number)
    for ref in ("refs/pull/%d/head" % p["number"], "refs/heads/" + str(p["head"])):
        r = subprocess.run(["git", "--git-dir", os.path.join(self.path, "repo.git"), "rev-parse", "--verify", "--quiet", ref],
                           capture_output=True, text=True)
        if r.returncode == 0:
            return ref
    raise forge.ForgeError("fake forge: repo.git has no head of pull request %s" % number)


Backend._pr, Backend.pr_reviews = _g12_pr, _g12_pr_reviews
Backend.pr_review, Backend.pr_dismiss_review, Backend.pr_head_ref = _g12_pr_review, _g12_pr_dismiss_review, _g12_pr_head_ref


# --- G12 (reviewer profile): the author of a review thread's first comment, for the profile's author check (added) ---
# Not an operation (a leading underscore): forge.py asks it before a resolve-thread of the reviewer profile. threads.json
# gives the thread's comment ids, line_comments.json their authors; ForgeError when the thread is not there.
def _g12_thread_author(self, thread):
    w = self._w()
    for n, lst in w.threads.items():
        for t in lst:
            if t["id"] == thread:
                byid = {c["id"]: c for c in w.line_comments.get(n, [])}
                first = next((byid[i] for i in t["comments"] if i in byid), None)
                return ((first or {}).get("author") or {}).get("login")
    raise forge.ForgeError("fake forge: thread %s not found" % thread)


Backend._thread_author = _g12_thread_author


# --- G14: a PR's auto-merge state, labels and changed files; pr auto-merge, pr auto-merge-off, pr files (added) ---
# prs.json: a PR may hold "auto_merge" ({"method": "squash", "enabled_by": login} or null), "labels" ([name], any order),
# "merge_state" ("CLEAN" = the forge would merge it now: auto-merge is refused; absent = not mergeable yet) and "changed_files"
# (the number of files the PR changes; absent = the number files.json lists). files.json (new): {"<pr number>": [{"path",
# "status", "previous_path"}]} the files the forge lists for a PR. `pr view`/`pr list` give "auto_merge" and "labels" (sorted)
# for every PR. The fake forge keeps auto_merge as a capability like the four of world.py: forge.json "capabilities" must
# list it (absent = the four of world.ALL_CAPS, which do not include it).
_g14_pr_before = Backend._pr


def _g14_pr(self, w, p):
    out = _g14_pr_before(self, w, p)
    am = p.get("auto_merge")
    out["auto_merge"] = {"method": am["method"], "enabled_by": am["enabled_by"]} if am else None
    out["labels"] = sorted(p.get("labels") or [])
    return out


def _g14_files(w, number):
    path = os.path.join(w.path, "files.json")
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return json.load(f).get(str(int(number)), [])


def _g14_pr_auto_merge(self, number, head):
    w = self._w("auto_merge")
    p = self._do(w.find_pr, number)
    if head != p["head_sha"]:
        raise forge.ForgeError("fake forge: pull request %s is at %s, not at %s" % (p["number"], p["head_sha"], head))
    if str(p.get("merge_state") or "").upper() == "CLEAN":
        raise forge.ForgeError("fake forge: Pull request is in clean status")
    p["auto_merge"] = {"method": "squash", "enabled_by": w.bot()["login"]}
    w.save("prs")
    return {"number": p["number"], "auto_merge": dict(p["auto_merge"])}


def _g14_pr_auto_merge_off(self, number):
    w = self._w("auto_merge")
    p = self._do(w.find_pr, number)
    p["auto_merge"] = None
    w.save("prs")
    return {"number": p["number"], "auto_merge": None}


def _g14_pr_files(self, number):
    w = self._w()
    p = self._do(w.find_pr, number)
    files = _g14_files(w, p["number"])
    rows = [{"path": f["path"], "status": f["status"], "previous_path": f.get("previous_path")} for f in files]
    return {"files": rows, "complete": int(p.get("changed_files", len(files))) <= len(files)}


Backend._pr = _g14_pr
Backend.pr_auto_merge, Backend.pr_auto_merge_off, Backend.pr_files = _g14_pr_auto_merge, _g14_pr_auto_merge_off, _g14_pr_files


# --- G14 (slice 2): commit status, commit statuses, branch protection (added) ---
# Files of the state folder read by these functions only (not in world.FILES):
#   statuses.json  {"<sha>": [{"context", "state", "description", "created_at", "creator": {"login", "is_bot"}}]} each list newest
#                  first (the forge's per-status list); commit status puts the new entry first, with created_at "2026-05-04T12:00:00Z"
#                  and the forge's bot (forge.json "bot", default noodlebot[bot]) as its creator, and prints it.
#   rules.json     {"<branch>": [<rule>]}: the branch's active rules in GitHub's shape ({"type": "required_status_checks",
#                  "parameters": {"required_status_checks": [{"context", "integration_id"?}]}}, {"type": "pull_request",
#                  "parameters": {"required_approving_review_count", "dismiss_stale_reviews_on_push"}}, ...); a branch not listed has none.
#   apps.json      {"<slug>": {"id": N}}: the Apps whose id can be read (a slug not listed cannot be read).
#   forge.json     "allow_auto_merge" / "allow_squash_merge" (False: not allowed; absent: allowed), "forbidden": a list of what the
#                  token may not read, among "rules", "settings" and "apps" (each such part is "unknown" in branch protection).
# commit statuses gives the first entry of each context, in the order the contexts first appear; branch protection gives
# {"required_checks": [{"context", "app_id", "app"}], "required_approvals", "dismiss_stale", "allow_auto_merge", "allow_squash_merge"}.
_G14B_TIME = "2026-05-04T12:00:00Z"


def _g14b_read(w, name):
    path = os.path.join(w.path, name + ".json")
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        return json.load(f)


def _g14b_commit_status(self, sha, context, state, description):
    w = self._w("commit_status")
    statuses = _g14b_read(w, "statuses")
    row = {"context": context, "state": state, "description": description, "created_at": _G14B_TIME,
           "creator": {"login": w.bot()["login"], "is_bot": True}}
    statuses.setdefault(sha, []).insert(0, row)
    with open(os.path.join(w.path, "statuses.json"), "w") as f:
        json.dump(statuses, f, indent=1)
    return dict(row)


def _g14b_commit_statuses(self, sha):
    w = self._w()
    out, seen = [], set()
    for s in _g14b_read(w, "statuses").get(sha, []):
        if s["context"] not in seen:
            seen.add(s["context"])
            out.append({"context": s["context"], "state": s["state"], "description": s["description"],
                        "created_at": s["created_at"], "creator": dict(s["creator"])})
    return out


def _g14b_branch_protection(self, branch, app=None):
    w = self._w()
    forbidden = w.forge.get("forbidden") or []
    out = {"required_checks": "unknown", "required_approvals": "unknown", "dismiss_stale": "unknown",
           "allow_auto_merge": "unknown", "allow_squash_merge": "unknown"}
    if "settings" not in forbidden:
        out["allow_auto_merge"] = w.forge.get("allow_auto_merge") is not False
        out["allow_squash_merge"] = w.forge.get("allow_squash_merge") is not False
    if "rules" not in forbidden:
        rules = _g14b_read(w, "rules").get(branch, [])
        app_id = None
        if app is not None and "apps" not in forbidden:
            app_id = (_g14b_read(w, "apps").get(app) or {}).get("id")
        checks, approvals, dismiss = [], 0, False
        for r in rules:
            if r["type"] == "required_status_checks":
                for c in r["parameters"]["required_status_checks"]:
                    iid = c.get("integration_id")
                    checks.append({"context": c["context"], "app_id": iid,
                                   "app": None if (app is None or iid is None) else (app if app_id == iid else "unknown" if app_id is None else None)})
            elif r["type"] == "pull_request":
                approvals = r["parameters"].get("required_approving_review_count", 0)
                dismiss = bool(r["parameters"].get("dismiss_stale_reviews_on_push", False))
        out.update(required_checks=checks, required_approvals=approvals, dismiss_stale=dismiss)
    return out


Backend.commit_status, Backend.commit_statuses, Backend.branch_protection = (
    _g14b_commit_status, _g14b_commit_statuses, _g14b_branch_protection)


# --- G14 (slice 2 fix): the fake forge's branch protection lists a required check once (added) ---
# each (context, app_id) pair once, in the order of first appearance across the active rules; the same context with two app ids stays twice.
_g14e_bp_before = Backend.branch_protection


def _g14e_branch_protection(self, branch, app=None):
    out = _g14e_bp_before(self, branch, app=app)
    if isinstance(out.get("required_checks"), list):
        seen, checks = set(), []
        for c in out["required_checks"]:
            if (c["context"], c["app_id"]) not in seen:
                seen.add((c["context"], c["app_id"]))
                checks.append(c)
        out["required_checks"] = checks
    return out


Backend.branch_protection = _g14e_branch_protection


# --- S16 (slice G): pr threads and ci jobs (added) ---
# pr_threads(number): the threads of threads.json for that PR, in the file's order, each {"id", "resolved", "resolved_by" (the login
# given there, absent = null), "comments"}; a number with no entry has none (the fake forge makes no PR check). ci_jobs(run,
# attempt=None): the jobs ci_logs gives, with id, name, conclusion and html_url, and no log: no request for one, no capability
# check, and the failures of ci_logs' listing (an unknown run, an attempt the run has not, forge.json "refuse_attempts").
def _s16_pr_threads(self, number):
    w = self._w()
    return [{"id": t["id"], "resolved": bool(t["resolved"]), "resolved_by": t.get("resolved_by"), "comments": list(t["comments"])}
            for t in w.threads.get(str(int(number)), [])]


def _s16_ci_jobs(self, run, attempt=None):
    w = self._w()
    if attempt is None:
        jobs = _world.ci_jobs(w, run)
        if jobs is None:
            raise forge.ForgeError("fake forge: run %s not found" % run)
    else:
        if w.forge.get("refuse_attempts"):
            raise forge.ForgeError("fake forge: the attempts of run %s are refused" % run)
        jobs = _world.ci_attempt_jobs(w, run, attempt)
        if jobs is None:
            raise forge.ForgeError("fake forge: run %s has no attempt %s" % (run, attempt))
    base = "fake://%s/%s/" % (w.forge["owner"], w.forge["name"])
    return [{"id": j["id"], "name": j["name"], "conclusion": j["conclusion"], "html_url": base + _world.job_path(w, run, j["id"])}
            for j in jobs]


Backend.pr_threads, Backend.ci_jobs = _s16_pr_threads, _s16_ci_jobs
