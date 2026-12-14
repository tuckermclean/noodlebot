#!/usr/bin/env python3
"""The forge interface (G04): what the scheduler needs from the place its repository lives, behind one module.

Python:  import forge; f = forge.open("owner/name")  (or "github:owner/name", "fake:<state folder>"; no argument reads
         $NOODLEBOT_FORGE_REPO); f.<family>_<op>(**kwargs), e.g. f.issue_list(label="noodlebot", state="open").
CLI:     python3 -I forge.py [--repo SPEC] <family> <op> [--opt value ...]   prints the result as one JSON document.
         forge.py remote-commit-link URL SHA   a commit's web link from an origin remote's URL (exit 1: none).
         forge.py ops   the operations as JSON;   forge.py [--repo SPEC] caps   the forge's capabilities as JSON.
pr review, pr dismiss-review and pr head-ref (G12): a review in one call with its inline comments (CLI: --comments-file, a JSON list),
         its dismissal, and the ref `git fetch` reads a PR's head from.
pr auto-merge, pr auto-merge-off and pr files (G14): squash auto-merge on at a PR's given head and off, and a PR's changed files over
         every page; `pr view` and `pr list` give `auto_merge` (null, or the method and who turned it on) and `labels` (sorted names).
commit status, commit statuses and branch protection (G14): one status set on a commit (and printed), each context's latest status at a
         commit with its creator, and a branch's required checks (the App each must come from), approvals, dismissal and the repository's
         auto-merge and squash settings. The reviewer profile refuses all six: none is in its reads (_READS) or its writes.
         The accepted forms of their arguments (and of the others that are checked) are in forges/README.md, Accepted forms.
Session mark (G14): NOODLEBOT_FORGE_SESSION=1, which forge-cli.sh sets for a session's own forge.py process whatever the caller set
         (read at each call), makes `pr auto-merge` and `commit status` with the context noodlebot/auto-gate in any letter case exit 4
         (`session refuses <op>`) after the arguments are checked and before the backend is called. The loop calls forge.py without the mark.
pr threads --number N and ci jobs --run N [--attempt N] (S16): a PR's review threads (id, resolved, resolved_by, comment ids, every
         page), and a run's jobs as `ci logs` lists them, without their logs (no log is requested).
Exit codes: 0 done; 1 a call failed (one line on stderr, nothing on stdout, never an empty result); 2 usage error,
unknown forge, unknown profile or a value the operation rejects (forge.BadValue, checked before any call); 3 the forge lacks a
capability the operation needs (stderr: `forge <name> lacks <capability>`); 4 the profile or the session mark refuses the operation
(forge.Refused).
Profiles (G12), read from the environment at each open() / CLI start: NOODLEBOT_FORGE_PROFILE unset or empty is the default
profile, `reviewer` is the reviewer App's, any other value is `unknown forge profile <value>` (exit 2, before any call or token script).
The reviewer profile writes only `pr review`, `pr reply`, `pr resolve-thread` and `pr dismiss-review`; any other operation that is not
a known read (_READS) is refused with `reviewer profile refuses <op>` before the capability and value checks and before the backend
is called. A reply, a resolve or a dismissal must be of an item whose thread (or review) the reviewer's login started or wrote,
else it is refused alike; the login is the first line of the file named by NOODLEBOT_FORGE_REVIEWER_LOGIN (default
~/.config/noodlebot/reviewer-login), and without it those three are refused (`reviewer profile has no login`). The GitHub backend's
token under the profile comes only from NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT (`no reviewer App token`, exit 1, otherwise).

Backends are classes `Backend(path)` with methods named <family>_<op> (`-` -> `_`): `github` is scheduler/forges/github.py,
`fake` is scheduler/testdata/forge/fake.py. The capability rule lives here: an operation whose capability the backend lacks
raises CapabilityOff before the backend is called. The operations and result shapes are documented in forges/README.md.
"""
import _thread
import builtins
import json
import os
import re
import sys
import types

sys.dont_write_bytecode = True  # a deployed checkout gets no __pycache__ from the backends loaded here
HERE = os.path.dirname(os.path.abspath(__file__))

# (family op, capability it needs or None, arguments: name -> "str"|"int"|"list"|"bool"|"text"|"path"|"json", a trailing "!" = required;
#  "path" is a local file or folder, a "str" to the CLI; "json" is a JSON document, given to the CLI as a file (--<name>-file))
_OPS = [
    ("repo visibility", "visibility", {}),
    ("repo default-branch", None, {}),
    ("repo clone-url", None, {}),
    ("repo url", None, {"kind": "str!", "ref": "str"}),
    ("repo identities", None, {}),
    ("repo permissions", None, {}),
    ("pr list", None, {"state": "str", "limit": "int", "fields": "list"}),
    ("pr view", None, {"number": "int!"}),
    ("pr create", None, {"head": "str!", "base": "str!", "title": "str!", "body": "text!"}),
    ("pr edit", None, {"number": "int!", "title": "str", "body": "text"}),
    ("pr close", None, {"number": "int!"}),
    ("pr comment", None, {"number": "int!", "body": "text!"}),
    ("pr comments", None, {"number": "int!"}),
    ("pr reviews", None, {"number": "int!"}),
    ("pr line-comments", None, {"number": "int!"}),
    ("pr reply", None, {"number": "int!", "to": "int!", "body": "text!"}),
    ("pr resolve-thread", "resolve_threads", {"thread": "str!"}),
    ("pr review", None, {"number": "int!", "commit": "str!", "event": "str!", "body": "text!", "comments": "json"}),
    ("pr dismiss-review", None, {"number": "int!", "review": "int!", "message": "text!"}),
    ("pr head-ref", None, {"number": "int!"}),
    ("pr auto-merge", "auto_merge", {"number": "int!", "head": "str!"}),
    ("pr auto-merge-off", "auto_merge", {"number": "int!"}),
    ("pr files", None, {"number": "int!"}),
    ("commit status", "commit_status", {"sha": "str!", "context": "str!", "state": "str!", "description": "str!"}),
    ("commit statuses", None, {"sha": "str!"}),
    ("branch protection", None, {"branch": "str!", "app": "str"}),
    ("pr threads", None, {"number": "int!"}),
    ("issue list", None, {"label": "str", "state": "str", "oldest_first": "bool"}),
    ("issue view", None, {"number": "int!"}),
    ("issue comments", None, {"number": "int!", "since": "str"}),
    ("issue create", None, {"title": "str!", "body": "text!", "labels": "list"}),
    ("issue edit", None, {"number": "int!", "title": "str", "body": "text"}),
    ("issue comment", None, {"number": "int!", "body": "text!"}),
    ("issue close", None, {"number": "int!"}),
    ("issue reopen", None, {"number": "int!"}),
    ("issue pin", "pin", {"number": "int!"}),
    ("issue unpin", "pin", {"number": "int!"}),
    ("issue events", None, {"number": "int!"}),
    ("issue react", None, {"comment": "int!", "reaction": "str"}),
    ("label list", None, {}),
    ("label ensure", None, {"name": "str!", "color": "str!", "description": "str!"}),
    ("label add", None, {"number": "int!", "name": "str!"}),
    ("label remove", None, {"number": "int!", "name": "str!"}),
    ("commit checks", None, {"sha": "str!"}),
    ("ci runs", None, {"workflow": "str", "sha": "str", "branch": "str", "event": "str"}),
    ("ci rerun", None, {"run": "int!"}),
    ("ci dispatch", "ci_dispatch", {"workflow": "str!", "ref": "str!", "input": "list"}),
    ("ci logs", "ci_logs", {"run": "int!", "job": "str", "attempt": "int"}),
    ("ci jobs", None, {"run": "int!", "attempt": "int"}),
    ("ci artifact", "ci_artifact", {"run": "int!", "name": "str!", "dir": "path!"}),
    ("site publish", "site", {"target": "str!", "input": "path!"}),
    ("branch push", None, {"path": "path!", "branch": "str!"}),
    ("branch delete", "branch_delete", {"branch": "str!"}),
]
OPERATIONS = [o[0] for o in _OPS]
# The reviewer profile (G12): the operations it may call besides its own writes. An operation in neither list is refused, so a
# write added to _OPS later is refused by default.
_READS = frozenset(("repo visibility", "repo default-branch", "repo clone-url", "repo url", "repo identities", "repo permissions",
                    "pr list", "pr view", "pr comments", "pr reviews", "pr line-comments", "pr head-ref", "pr threads",
                    "issue list", "issue view", "issue comments", "issue events", "label list",
                    "commit checks", "ci runs", "ci logs", "ci jobs", "ci artifact"))  # ci artifact only downloads (Actions read)
_REVIEWER_WRITES = frozenset(("pr review", "pr reply", "pr resolve-thread", "pr dismiss-review"))
_REVIEWER_OWN = frozenset(("pr reply", "pr resolve-thread", "pr dismiss-review"))  # of an item the reviewer's login wrote
_CAP = {o[0]: o[1] for o in _OPS}
_ARGS = {o[0]: o[2] for o in _OPS}
_METHODS = {o.replace(" ", "_").replace("-", "_"): o for o in OPERATIONS}
CAPABILITIES = ("visibility", "pin", "resolve_threads", "site", "ci_logs", "ci_dispatch", "ci_artifact", "branch_delete",
                "auto_merge", "commit_status")
BACKENDS = {"github": os.path.join(HERE, "forges", "github.py"),
            "fake": os.path.join(HERE, "testdata", "forge", "fake.py")}


class ForgeError(Exception):
    """A backend call failed. .status is the HTTP status when the forge answered with one."""

    def __init__(self, message="", status=None):
        Exception.__init__(self, message)
        self.status = status


class BadValue(ForgeError):
    """A value an operation takes into a request path, a query, a web URL or a git argument is not in its accepted form
    (the message names the option); raised before the backend is called, the CLI's exit 2."""


class Refused(ForgeError):
    """The profile or the session mark refuses the operation (the CLI's exit 4); raised before the backend is called."""


class CapabilityOff(ForgeError):
    def __init__(self, forge, capability):
        ForgeError.__init__(self, "forge %s lacks %s" % (forge, capability))
        self.capability = capability


class UnknownForge(ValueError):
    pass


def parse(spec):
    """'owner/name' | 'github:owner/name' | 'fake:<path>' -> (forge name, path); anything else is UnknownForge."""
    if not spec:
        raise UnknownForge("no forge given (--repo SPEC or $NOODLEBOT_FORGE_REPO)")
    name, sep, path = spec.partition(":")
    if not sep:
        name, path = "github", spec
    if name not in BACKENDS:
        raise UnknownForge("unknown forge %r in %r" % (name, spec))
    if not path or (name == "github" and not re.fullmatch(r"[\w.-]+/[\w.-]+", path)):
        raise UnknownForge("bad repository %r for forge %s (want owner/name)" % (path, name))
    return name, path


_LOADED = {}  # the backend modules, loaded once per process (the GitHub backend keeps its token cache in its module)
_LOAD_LOCK = _thread.allocate_lock()  # threads opening a forge at once share one module (one token cache, one token lock)


def _load(name):
    with _LOAD_LOCK:
        if name not in _LOADED:
            _LOADED[name] = _load_file(name)
        return _LOADED[name]


def _load_file(name):
    """A backend's module from its source file, compiled here (no bytecode is written; importlib's loader is not needed)."""
    path = BACKENDS[name]
    mod = types.ModuleType("forge_backend_" + name)
    mod.__file__ = path
    _exec_file(path, mod.__dict__)
    return mod


def _exec_file(path, namespace):
    with builtins.open(path, encoding="utf-8") as f:
        code = compile(f.read(), path, "exec")
    exec(code, namespace)


def _num(v):
    return (isinstance(v, int) and not isinstance(v, bool) and v >= 0) or (isinstance(v, str) and re.fullmatch(r"[0-9]+", v) is not None)


def _sha(v):
    return isinstance(v, str) and re.fullmatch(r"[0-9a-fA-F]{4,64}", v) is not None


def _sha_7_40(v):
    """A commit's sha as the gate takes it (a PR's head, a status's commit): 7 to 40 hex digits, fullmatch (a line break is none)."""
    return isinstance(v, str) and re.fullmatch(r"[0-9a-fA-F]{7,40}", v) is not None


def _description(v):
    """commit status --description: at most 140 characters, none a control character (C0, DEL or C1: Unicode's category Cc)."""
    return isinstance(v, str) and len(v) <= 140 and not any(ord(c) < 32 or 127 <= ord(c) <= 159 for c in v)


def _pos(v):
    """A number of 1 or more (an int or a digit string): a PR number or a review id in a request path."""
    return (isinstance(v, int) and not isinstance(v, bool) and v >= 1) or (isinstance(v, str) and re.fullmatch(r"[0-9]+", v) is not None and int(v) >= 1)


def _comments(v):
    """pr review --comments: a list of {path, line, side, body} (path and body strings, line 1 or more, side LEFT or RIGHT)."""
    return isinstance(v, list) and all(
        isinstance(c, dict) and isinstance(c.get("path"), str) and c["path"] != "" and isinstance(c.get("body"), str)
        and isinstance(c.get("line"), int) and not isinstance(c.get("line"), bool) and c["line"] >= 1
        and c.get("side", "RIGHT") in ("LEFT", "RIGHT") for c in v)


def _branch(v):
    """git check-ref-format --branch for the characters [A-Za-z0-9._/-], with no leading '-' (no git is run)."""
    if not isinstance(v, str) or not re.fullmatch(r"[A-Za-z0-9._/-]+", v) or v.startswith("-") or v in ("@", "HEAD"):
        return False
    return all(c and not c.startswith(".") and not c.endswith(".lock") and ".." not in c for c in v.split("/")) and not v.endswith(".")


THROWAWAY_PREFIXES = ("ci-probe/",)  # `branch delete` deletes only branches under these


def _ref_name(v):
    """The shape of a branch name `branch delete` takes: `/`-separated segments of [A-Za-z0-9._-], none empty, none starting with
    a dot, containing `..` or ending in .lock; the name does not end in a dot."""
    return isinstance(v, str) and all(re.fullmatch(r"[A-Za-z0-9._-]+", c) and not c.startswith(".") and not c.endswith(".lock")
                                      and ".." not in c for c in v.split("/")) and not v.endswith(".")


def _str_ok(pattern):
    return lambda v: isinstance(v, str) and re.fullmatch(pattern, v) is not None


_CHECKS = {
    ("ci runs", "workflow"): lambda v: isinstance(v, str) and (re.fullmatch(r"[A-Za-z0-9._-]+\.ya?ml|[0-9]+", v) is not None),
    ("ci logs", "attempt"): lambda v: isinstance(v, int) and not isinstance(v, bool) and v >= 1,
    ("commit checks", "sha"): _sha,
    ("issue comments", "since"): _str_ok(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z"),
    ("site publish", "target"): _str_ok(r"[A-Za-z0-9]+"),
    ("label remove", "name"): lambda v: isinstance(v, str) and v not in ("", ".", ".."),
    ("branch push", "branch"): _branch,
    ("ci artifact", "dir"): lambda v: isinstance(v, str) and v != "",
    ("branch delete", "branch"): _ref_name,
    ("pr review", "number"): _pos,
    ("pr review", "commit"): _sha,
    ("pr review", "event"): _str_ok(r"APPROVE|REQUEST_CHANGES|COMMENT"),
    ("pr review", "comments"): _comments,
    ("pr dismiss-review", "number"): _pos,
    ("pr dismiss-review", "review"): _pos,
    ("pr head-ref", "number"): _pos,
    ("pr auto-merge", "head"): _sha_7_40,
    ("commit status", "sha"): _sha_7_40,
    ("commit statuses", "sha"): _sha_7_40,
    ("commit status", "context"): _str_ok(r"[A-Za-z0-9._/-]{1,100}"),
    ("commit status", "state"): _str_ok(r"(success|failure|pending|error)"),
    ("commit status", "description"): _description,
    ("branch protection", "branch"): _branch,
    ("branch protection", "app"): _str_ok(r"[a-z0-9][a-z0-9-]{0,99}"),
    ("pr threads", "number"): _pos,
    ("ci jobs", "run"): _pos,
}
_CHECKS[("ci dispatch", "workflow")] = _CHECKS[("ci runs", "workflow")]  # the same form: a file name or a numeric id
_CHECKS[("ci jobs", "attempt")] = _CHECKS[("ci logs", "attempt")]  # the same form: an attempt of 1 or more
_CHECKS[("ci dispatch", "input")] = lambda v: (isinstance(v, list) and all(isinstance(s, str) and "=" in s and not s.startswith("=") for s in v)
                                               and len({s.partition("=")[0] for s in v}) == len(v))


def _bad(option, value):
    return BadValue("bad value for --%s: %.60r" % (option.replace("_", "-"), value))


def check_ref(kind, ref):
    """repo url --ref: a number for issue, pr and run, 4 to 64 hex digits for commit (other kinds: the backend decides)."""
    if (kind in ("issue", "pr", "run") and not _num(ref)) or (kind == "commit" and not _sha(ref)):
        raise _bad("ref", ref)


def _check(op, args, kwargs):
    kw = dict(zip(_ARGS[op], args))
    kw.update(kwargs)
    for name, value in kw.items():
        if value is not None and (op, name) in _CHECKS and not _CHECKS[(op, name)](value):
            raise _bad(name, value)
    if op == "repo url" and kw.get("kind") is not None and kw.get("ref") is not None:
        check_ref(kw["kind"], kw["ref"])


class Forge:
    """A backend with the capability rule in front of it."""

    def __init__(self, name, path, backend, profile=""):
        self.name, self.path, self._backend, self.profile = name, path, backend, profile
        self.capabilities = frozenset(backend.capabilities)

    def has(self, capability):
        return capability in self.capabilities

    def __getattr__(self, attr):
        op = _METHODS.get(attr)
        if op is None or attr.startswith("_"):
            raise AttributeError(attr)
        fn, cap = getattr(self._backend, attr), _CAP[op]

        def call(*args, **kwargs):
            login = None
            if self.profile == "reviewer":
                if op not in _READS and op not in _REVIEWER_WRITES:
                    raise Refused("reviewer profile refuses %s" % op)
                if op in _REVIEWER_OWN:
                    login = _reviewer_login()
            if cap and cap not in self.capabilities:
                raise CapabilityOff(self.name, cap)
            _check(op, args, kwargs)
            if _session_refuses(op, dict(zip(_ARGS[op], args), **kwargs)):
                raise Refused("session refuses %s" % op)
            if op == "branch delete":
                name = dict(zip(_ARGS[op], args), **kwargs).get("branch")
                if not isinstance(name, str) or not _ref_name(name):
                    raise _bad("branch", name)
                if not name.startswith(THROWAWAY_PREFIXES):
                    raise ForgeError("branch %s is outside the throwaway prefix (%s), not deleted" % (name, ", ".join(THROWAWAY_PREFIXES)))
            try:
                if login is not None:
                    self._own_item(op, dict(zip(_ARGS[op], args), **kwargs), login)
                return fn(*args, **kwargs)
            except ForgeError:
                raise
            except Exception as e:  # noqa: BLE001 (bad data from a backend is a failed call, never a raw traceback)
                raise ForgeError("%s %s failed: %s" % (self.name, attr.replace("_", " ", 1), type(e).__name__))
        call.__name__ = attr
        return call


GATE_CONTEXT = "noodlebot/auto-gate"  # the commit status the gate reads: only the loop sets it (G14-AC-7)


def _session_refuses(op, kw):
    """The session mark (NOODLEBOT_FORGE_SESSION=1, which forge-cli.sh sets for its own process; read at each call): a session may
    not turn auto-merge on, nor set the gate's status in any letter case (GitHub's status context is case-insensitive). No mark
    refuses nothing; every other operation and context is allowed."""
    if os.environ.get("NOODLEBOT_FORGE_SESSION") != "1":
        return False
    context = kw.get("context")  # any letter case: _CHECKS ran first, so the context is ASCII and lower() folds only ASCII letters
    return op == "pr auto-merge" or (op == "commit status" and isinstance(context, str) and context.lower() == GATE_CONTEXT)


def _profile():
    """The profile NOODLEBOT_FORGE_PROFILE names now: "" (unset or empty) or "reviewer"; any other value is UnknownForge."""
    value = os.environ.get("NOODLEBOT_FORGE_PROFILE") or ""
    if value not in ("", "reviewer"):
        raise UnknownForge("unknown forge profile %s" % value)
    return value


def _reviewer_login():
    """The reviewer App's login, from the file NOODLEBOT_FORGE_REVIEWER_LOGIN names (default ~/.config/noodlebot/reviewer-login),
    read at each call; Refused when the file is missing or holds no login."""
    path = os.environ.get("NOODLEBOT_FORGE_REVIEWER_LOGIN") or os.path.join(os.path.expanduser("~"), ".config", "noodlebot", "reviewer-login")
    try:
        with builtins.open(path, encoding="utf-8") as f:
            login = f.readline().strip()
    except (OSError, ValueError):
        login = ""
    if not login:
        raise Refused("reviewer profile has no login")
    return login


def _own_item(self, op, kw, login):
    """Refused unless the item of a reply, a resolve or a dismissal is the reviewer's: the thread's starter (the root of the
    in_reply_to chain, or the first comment of the thread) or the review's author is `login`. A reply's comment or a review that cannot
    be found is not the reviewer's (refused, exit 4); a thread that cannot be read raises ForgeError (exit 1), nothing written. The reads are the backend's own (a backend supplies `_thread_author` for a thread given by its id)."""
    b = self._backend
    if op == "pr reply":
        byid = {c["id"]: c for c in b.pr_line_comments(kw["number"])}
        c, seen = byid.get(int(kw["to"])), set()
        while c is not None and c.get("in_reply_to") is not None and c["id"] not in seen:
            seen.add(c["id"])
            c = byid.get(c["in_reply_to"]) if c["in_reply_to"] in byid else None
        who = ((c or {}).get("author") or {}).get("login")
    elif op == "pr resolve-thread":
        who = b._thread_author(kw["thread"])
    else:
        r = next((r for r in b.pr_reviews(kw["number"]) if r["id"] == int(kw["review"])), None)
        who = ((r or {}).get("author") or {}).get("login")
    if not who or who != login:
        raise Refused("reviewer profile refuses %s: not an item of %s" % (op, login))


Forge._own_item = _own_item


def open(spec=None):  # noqa: A001 (the interface's name)
    profile = _profile()
    name, path = parse(spec if spec is not None else os.environ.get("NOODLEBOT_FORGE_REPO"))
    backend = _load(name).Backend(path)
    if profile:
        backend._profile = profile  # the GitHub backend keeps the profile's token apart from the default one
    return Forge(name, path, backend, profile)


def web_url(spec, kind, ref=None):
    """The web URL of the repository or of one issue, PR, commit or run; no call for GitHub."""
    name, path = parse(spec)
    if kind != "repo" and ref is not None:
        check_ref(kind, ref)
    if name == "github":
        return _load("github").web_url(path, kind, ref)
    return open(spec).repo_url(kind=kind, ref=ref)


def repo_of_remote(url):
    """The repository spec of an origin remote URL, for a caller that has no NOODLEBOT_FORGE_REPO (nodes.py): a GitHub
    remote gives owner/name; any other remote (a local path) gives its last two path components, which no forge call
    will find (the call fails and the caller says so), None when it has fewer."""
    repo = _load("github").repo_of_remote(url)
    if repo:
        return repo
    parts = [x for x in re.sub(r"\.git/?$", "", (url or "").strip()).replace(":", "/").split("/") if x]
    return "/".join(parts[-2:]) if len(parts) >= 2 and re.fullmatch(r"[\w.-]+", parts[-1]) and re.fullmatch(r"[\w.-]+", parts[-2]) else None


def commit_link(url, sha):
    """The web link of a commit from the origin remote's URL, or None when no backend knows the URL (no forge call)."""
    if sha:
        check_ref("commit", sha)
    return _load("github").commit_link(url, sha)


# ---- CLI -------------------------------------------------------------------------------------------------------
def main(argv, out=None, err=None):
    """The CLI; out/err (default stdout/stderr) take what it prints, so a process can run it in a thread (loop.sh's pr_tsvs).
    Its code is forges/cli.py, compiled into this module's namespace on the first call (once, also under threads)."""
    if "_cli_main" not in globals():
        with _LOAD_LOCK:
            if "_cli_main" not in globals():
                _exec_file(os.path.join(HERE, "forges", "cli.py"), globals())
    return _cli_main(argv, out, err)  # noqa: F821 (defined by forges/cli.py)


if __name__ == "__main__":
    sys.modules.setdefault("forge", sys.modules["__main__"])
    sys.exit(main(sys.argv[1:]))
