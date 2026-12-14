#!/usr/bin/env python3
"""The reviewer (S16): which open PRs a review session may start on, and the refusal to prepare one that is not ready.

  reviewer.py candidates --repo R --state S [--settle SECONDS] [--bot-login LOGIN]
  reviewer.py prepare N --repo R --state S [--settle SECONDS] [--bot-login LOGIN]
  reviewer.py draft JOB FILE
  reviewer.py post N SHA --repo R --state S [--no-verdict]

R is a forge repo spec (forge.py); S is the loop's state folder of that repository (state/<name>). All forge access is
through forge.py under the reviewer profile (NOODLEBOT_FORGE_PROFILE=reviewer is set here, for reads too).

candidates prints one line per open PR whose head the reviewer has not reviewed, ascending by number:
"<number> TAB <head sha> TAB <state>". The state is `eligible` or the first thing the PR waits for: `outside author`
(a fork, a stranger, another bot), `bot login unknown` (a bot PR while --bot-login is missing or empty), `draft PR`,
`CI running`, `settling` (the head was first seen less than --settle seconds ago, default 600), `session live` (a live
session.pid in the PR's unit folder). A head is reviewed when S/review/N/<sha>/record.json exists and does not say `head
moved` or `closed` (post posted nothing), or the forge lists a review by the reviewer's login on that commit. The only file
written is S/review/N/seen ("<sha> <epoch>").

prepare N refuses (exit 1, one line on stderr) a PR whose state is not `eligible`, before anything is fetched or run.
For an eligible PR it writes the job folder S/review/N/<sha>/ (context/: pr.md, diff.patch, commits.txt, discussion.md,
ci.json, prior.json, checks.md with the frozen-line count and the regime checks; draft; prompt.md) and the detached
worktree <root>/worktrees/<name>/review-N at the head, then prints the job folder and the worktree, one per line (exit 0).
<root> is $NOODLEBOT_DATA when set, else the grandparent of S; <name> is S's basename; the clone is <root>/repos/<name>.
A failure after the eligibility check is exit 1 with one line on stderr, and what the run made is removed. prior.json is the
reviewer's threads from `pr threads` (those whose first comment the reviewer's login wrote), each with id, comment, path,
line, url, body, resolved and resolved_by, except the ids listed in S/review/<N>/addressed; [] when there is none.

draft JOB FILE validates the review JSON FILE against JOB/context/{diff.patch,prior.json,ci.json,checks.md}. Valid: it
writes JOB/review.json (a byte copy of FILE) and exits 0. Otherwise it exits 1, writes nothing and prints one line per
problem on stdout, each naming the finding, thread id, job, check or line to correct.

post N SHA posts the review of the job S/review/N/SHA/ (its review.json, as draft wrote it) at SHA, once, through the reviewer
profile, and records it in the job's record.json. Nothing is posted when the PR's head is not SHA (outcome `head moved`), when
the PR is not open (`closed`), or when record.json already holds `posted` or `no verdict` (`already recorded`). Otherwise the
event is APPROVE or REQUEST_CHANGES as the verdict says, or COMMENT when the review names an owner decision or a frozen-line
count (the first `frozen-line count:` line of checks.md, the review's frozen_lines_changed, the last Fresh review's count by a
bot, the owner or the PR's author) is above 0 or unreadable without the owner's `Frozen lines approved at <SHA>` comment; a
COMMENT dismisses the reviewer's earlier CHANGES_REQUESTED reviews. The body's first line is written here (the summary follows
after a blank line); a line the session wrote that begins `Frozen lines approved` is defanged with `> `. --no-verdict posts the
no-verdict COMMENT instead. Its threads (S16-AC-5): the live `pr threads` are matched by id to the review's `threads` and to
prior.json. Each thread marked `addressed` gets one reply `Addressed at <SHA>.` to its root comment, and is resolved unless the
forge already resolved it; its id is appended to the job's `addressed` file (S/review/N/) once those calls succeeded, and
record.json gets `threads` with the ids replied to and resolved. An `outstanding` thread that another author resolved is a body
line `- thread resolved by <login> but still outstanding (<path>:<line>, <url>)`. A thread whose call fails is left out and the
others are still handled; the review stays posted and recorded, and post exits 1 with one line on stderr. Stdout is the outcome
(`posted`, `no verdict`, `head moved`, `closed` or `already recorded`); an error is exit 1 with one line on stderr.
"""
import argparse
import codecs
import fnmatch
import glob
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
import urllib.parse

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
os.environ["NOODLEBOT_FORGE_PROFILE"] = "reviewer"
import forge   # the one interface to the code forge (G04)

DEPLOYED = os.path.realpath(__file__)  # the job's draft runs this file (prepare's own), never the head's reviewer.py
HERE = os.path.dirname(DEPLOYED)
FAILED_CONCLUSIONS = ("failure", "timed_out", "cancelled", "startup_failure")  # the jobs of ci.json's `failing`
GIT_LOCATION = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY",
                "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE")  # variables that would move git off the clone


def log(msg):
    print("reviewer.py: " + msg, file=sys.stderr)


def read_text(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except (OSError, ValueError):
        return None


def write_atomic(path, text):
    """Writes text (a str, as UTF-8, or bytes as they are) to path by a rename."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp%d" % os.getpid()
    with open(tmp, "wb") as f:
        f.write(text if isinstance(text, bytes) else text.encode("utf-8"))
    os.replace(tmp, path)


def alive(pidfile):
    text = read_text(pidfile)
    try:
        pid = int((text or "").split()[0])
        if pid <= 0:
            return False
        os.kill(pid, 0)
    except PermissionError:
        return True
    except (IndexError, ValueError, OSError):
        return False
    return True


def unit_dirs(state, pr):
    head = pr.get("head") or ""
    n = pr["number"]
    dirs = [os.path.join(state, "pr", str(n))]
    m = re.match(r"node/([^/]+?)-", head)
    if m:
        dirs.append(os.path.join(state, "node", m.group(1)))
    m = re.match(r"spec/triage-(\d+)-", head)
    if m:
        dirs.append(os.path.join(state, "issue", m.group(1)))
    if head.startswith("spec/adopt"):
        dirs += sorted(glob.glob(os.path.join(state, "adopt", "*")))
    return dirs


def posted_nothing(path):
    """Whether the record.json at path says that post posted nothing: its outcome is `head moved` or `closed`. A record that does
    not read does not say so (it still counts as a record, as before: post refuses to post on one that does not read)."""
    try:
        with open(path, encoding="utf-8") as f:
            rec = json.load(f)
    except (OSError, ValueError, RecursionError):
        return False
    return isinstance(rec, dict) and rec.get("outcome") in ("head moved", "closed")


def reviewed(fg, state, pr, login):
    n, sha = pr["number"], pr["head_sha"]
    path = os.path.join(state, "review", str(n), sha, "record.json")
    if os.path.exists(path) and not posted_nothing(path):
        return True
    return any(((r.get("author") or {}).get("login") == login and r.get("commit") == sha) for r in fg.pr_reviews(number=n))


def author_state(pr, bot_login):
    a = pr.get("author") or {}
    if pr.get("fork"):
        return "outside author"
    if a.get("is_bot"):
        if not bot_login:
            return "bot login unknown"
        return None if a.get("login") == bot_login else "outside author"
    return None if a.get("is_owner") else "outside author"


def settled(state, pr, settle):
    path = os.path.join(state, "review", str(pr["number"]), "seen")
    parts = (read_text(path) or "").split()
    now = int(time.time())
    if len(parts) == 2 and parts[0] == pr["head_sha"] and parts[1].isdigit():
        return now - int(parts[1]) >= settle
    write_atomic(path, "%s %d\n" % (pr["head_sha"], now))
    return settle <= 0


def pr_state(fg, state, pr, settle, bot_login):
    s = author_state(pr, bot_login)
    if s:
        return s
    if pr.get("draft"):
        return "draft PR"
    if any(r.get("status") != "completed" for r in fg.ci_runs(sha=pr["head_sha"])):
        return "CI running"
    if not settled(state, pr, settle):
        return "settling"
    if any(alive(os.path.join(d, "session.pid")) for d in unit_dirs(state, pr)):
        return "session live"
    return "eligible"


def candidates(a):
    """[(number, head sha, state)] of the open PRs not reviewed at their head, ascending."""
    fg = forge.open(a.repo)
    login = forge._reviewer_login()
    out = []
    for pr in sorted(fg.pr_list(state="open"), key=lambda p: p["number"]):
        if reviewed(fg, a.state, pr, login):
            continue
        out.append((pr["number"], pr["head_sha"], pr_state(fg, a.state, pr, a.settle, a.bot_login)))
    return out


def cmd_candidates(a):
    for n, sha, s in candidates(a):
        print("%d\t%s\t%s" % (n, sha, s))
    return 0


# --- prepare: the job folder, the worktree and the prompt of an eligible PR

class PrepareError(Exception):
    """A step of prepare failed; the message is the one line reported."""


def one_line(text):
    return " ".join(str(text).split())[:400]


def git(clone, *args):
    """git -C CLONE ARGS, as an argument list (no shell), with no terminal prompt and none of GIT_LOCATION; its stdout as bytes.
    A failure is a PrepareError carrying git's first message."""
    env = {k: v for k, v in os.environ.items() if k not in GIT_LOCATION}
    env["GIT_TERMINAL_PROMPT"] = "0"
    r = subprocess.run(["git", "-C", clone] + list(args), stdin=subprocess.DEVNULL, capture_output=True, env=env)
    if r.returncode:
        raise PrepareError("git %s failed: %s" % (args[0], one_line(r.stderr.decode("utf-8", "replace")) or "exit %d" % r.returncode))
    return r.stdout


def full_ref(clone, ref):
    """The ref the forge gave, if it is a full ref name git accepts (else PrepareError)."""
    if isinstance(ref, str) and ref.startswith("refs/"):
        try:
            git(clone, "check-ref-format", ref)
            return ref
        except PrepareError:
            pass
    raise PrepareError("the forge gave an invalid ref name %r" % (ref,))


def fetch(clone, url, ref, dest):
    """Fetches the ref of the forge's clone URL into the clone's ref dest (forced); gives the commit it names."""
    git(clone, "fetch", "--no-tags", "--quiet", url, "+%s:%s" % (full_ref(clone, ref), dest))
    return git(clone, "rev-parse", "--verify", "--quiet", dest + "^{commit}").decode("utf-8").strip()


def paths(a, sha):
    """The clone, the review worktree and the job folder of PR a.number at sha. The root is $NOODLEBOT_DATA when set, else the
    grandparent of the state folder (S is <root>/state/<name>). The sha must be a commit id: it names a folder that is removed."""
    if not re.fullmatch(r"[0-9a-fA-F]{4,64}", sha or ""):
        raise PrepareError("candidates gave %r as the head of PR %d, which is not a commit id" % (sha, a.number))
    state = os.path.abspath(a.state)
    root = os.path.abspath(os.environ.get("NOODLEBOT_DATA") or os.path.dirname(os.path.dirname(state)))
    name = os.path.basename(state)
    if not name:
        raise PrepareError("the state folder %s has no name to take the clone and the worktrees by" % a.state)
    return {"clone": os.path.join(root, "repos", name),
            "wt": os.path.join(root, "worktrees", name, "review-%d" % a.number),
            "scratch": os.path.join(root, "worktrees", name, "merged-%d" % a.number),
            "job": os.path.join(state, "review", str(a.number), sha)}


def remove_path(path):
    """Removes the file, link or folder tree at path; nothing when there is none."""
    if os.path.isdir(path) and not os.path.islink(path):
        shutil.rmtree(path)
    elif os.path.lexists(path):
        os.unlink(path)


def drop_worktree(clone, wt):
    """Removes the worktree wt: `git worktree remove --force`, a folder git does not know removed as it is, then prune."""
    if os.path.lexists(wt):
        try:
            git(clone, "worktree", "remove", "--force", wt)
        except PrepareError:
            pass
        remove_path(wt)
    git(clone, "worktree", "prune")


def login_of(item):
    return (item.get("author") or {}).get("login") or "unknown"


def pr_markdown(pr):
    """pr.md: the title as a heading, a blank line, then the body (ending in a newline)."""
    body = pr.get("body") or ""
    if body and not body.endswith("\n"):
        body += "\n"
    return "# %s\n\n%s" % (pr.get("title") or "", body)


def discussion(fg, number):
    """discussion.md: every conversation comment, review (with its commit) and line comment (with its path and line) so far,
    each under a heading with its author's login, in time order."""
    items = [(c.get("created_at"), "conversation comment by %s" % login_of(c), c.get("body"))
             for c in fg.pr_comments(number=number)]
    items += [(r.get("submitted_at"), "review %s by %s at commit %s" % (r.get("state") or "?", login_of(r), r.get("commit") or "?"),
               r.get("body")) for r in fg.pr_reviews(number=number)]
    items += [(c.get("created_at"), "line comment by %s on %s:%s" % (login_of(c), c.get("path") or "?", c.get("line") or "?"),
               c.get("body")) for c in fg.pr_line_comments(number=number)]
    items.sort(key=lambda it: it[0] or "")
    return "".join("## %s, %s\n\n%s\n\n" % (t or "time unknown", what, body or "") for t, what, body in items)


def ci_json(fg, head):
    """ci.json: the runs at the head (integer ids, no log text) with their jobs and conclusions, and `failing`: every job at the
    head whose conclusion is one of FAILED_CONCLUSIONS, as {check, run, job}. The forge's runs give no name: a run's name is null."""
    runs, failing = [], []
    for r in fg.ci_runs(sha=head):
        run = int(r["id"])
        jobs = []
        for j in fg.ci_jobs(run=run):
            jobs.append({"id": int(j["id"]), "name": j["name"], "conclusion": j["conclusion"]})
            if j["conclusion"] in FAILED_CONCLUSIONS:
                failing.append({"check": j["name"], "run": run, "job": jobs[-1]["id"]})
        runs.append({"id": run, "name": None, "status": r.get("status"), "conclusion": r.get("conclusion"),
                     "url": fg.repo_url(kind="run", ref=run), "jobs": jobs})
    return {"head": head, "runs": runs, "failing": failing}


def prior_json(fg, number, addressed):
    """prior.json: the reviewer's threads of PR `number` in the order `pr threads` gives them, as {id, comment (the root comment's
    id), path, line, url and body (the root comment's), resolved, resolved_by}. A thread is in it when its first comment was
    written by the reviewer's login and its id is not a line of the file `addressed` (none when the file is absent); a thread
    whose root comment is not among the line comments is skipped."""
    login = forge._reviewer_login()
    done = {x.strip() for x in (read_text(addressed) or "").splitlines() if x.strip()}
    line_comments = {c["id"]: c for c in fg.pr_line_comments(number=number)}
    out = []
    for t in fg.pr_threads(number=number):
        root = line_comments.get(t["comments"][0]) if t["comments"] else None
        if root is None or login_of(root) != login or t["id"] in done:
            continue
        out.append({"id": t["id"], "comment": root["id"], "path": root.get("path"), "line": root.get("line"),
                    "url": root.get("url"), "body": root.get("body"),
                    "resolved": t["resolved"], "resolved_by": t["resolved_by"]})
    return out


# --- checks.md: the frozen-line count (S16-AC-2; U05 kind (a)), counted here, never copied from the session

DEFAULT_SPEC = ["SPEC.md", "docs/graph.yaml", "nodes/"]  # the spec files when the base's AGENTS.md has no **Spec files:** line


def building_section(agents):
    """The lines of the "Building a node" section of AGENTS.md text, from its ## heading to the next ## heading."""
    out, on = [], False
    for line in agents.splitlines():
        if line.startswith("## "):
            if on:
                break
            on = line[3:].strip().lower().startswith("building a node")
        elif on:
            out.append(line)
    return "\n".join(out)


def sentence_with(text, phrase):
    """The first sentence of text that holds phrase: blocks are split at blank lines and bullets, a block's wrapped lines are
    joined, and a sentence ends at a period followed by a space."""
    for block in re.split(r"\n\s*\n|\n(?=\s*- )", text):
        for sentence in re.split(r"(?<=\.) ", " ".join(block.split())):
            if phrase in sentence:
                return sentence
    return None


def spec_files(agents):
    """The spec files: the backticked paths of the **Spec files:** line of that section, read as check-spec-diff.py reads it,
    or DEFAULT_SPEC when there is no such line or it names no path."""
    for line in building_section(agents).split("\n"):
        if "**Spec files:**" in line:
            return re.findall(r"`([^`]+)`", line) or DEFAULT_SPEC
    return DEFAULT_SPEC


def in_spec(path, spec):
    """A path is a spec file when it equals an entry, or lies under an entry that ends in "/"."""
    return any(path == s or (s.endswith("/") and path.startswith(s)) for s in spec)


def frozen_paths(agents):
    """The backticked paths of the sentence that names `the frozen paths` in that section (that sentence's only), or None when
    there is no such sentence or it names no path."""
    s = sentence_with(building_section(agents), "the frozen paths")
    paths = re.findall(r"`([^`]+)`", s) if s else []
    return paths or None


def frozen_match(path, patterns):
    """Whether path is under a frozen pattern: a folder by its trailing "/", a glob without "/" by basename anywhere, otherwise
    an exact file or an fnmatch glob on the whole path."""
    for pat in patterns:
        if pat.endswith("/"):
            hit = path.startswith(pat)
        elif "/" not in pat and any(c in pat for c in "*?["):
            hit = fnmatch.fnmatchcase(os.path.basename(path), pat)
        else:
            hit = path == pat or fnmatch.fnmatchcase(path, pat)
        if hit:
            return True
    return False


def diff_old_path(text):
    """The path a diff's `---` line names (text is what follows `--- `): the path without its `a/`, or None for /dev/null. Git
    quotes a name with special bytes as a C string, which is unescaped here."""
    name = text.split("\t")[0]
    if len(name) > 1 and name[0] == name[-1] == '"':
        name = codecs.escape_decode(name[1:-1].encode("utf-8"))[0].decode("utf-8", "surrogateescape")
    return name[2:] if name.startswith("a/") else None


def removed_lines(patch):
    """{path: its `-` lines} of the hunks of a git diff, by the path the file had (its `---` side, so it exists at the merge
    base). A `---` line names a file only before the file's first `@@`; inside a hunk every `-` line counts, even one whose
    text starts with `--`."""
    out, old, in_hunk = {}, None, False
    for ln in patch.split("\n"):
        if ln.startswith("diff --git "):
            old, in_hunk = None, False
        elif in_hunk:
            if ln.startswith("-") and old is not None:
                out[old] = out.get(old, 0) + 1
        elif ln.startswith("--- "):
            old = diff_old_path(ln[4:])
        elif ln.startswith("@@ "):
            in_hunk = True
    return out


def checks_md(clone, base, mb, head):
    """checks.md (S16-AC-2): the informational section `### frozen-line count`. The count is the `-` lines of the hunks of a diff
    made here without rename detection (not diff.patch, which keeps it for GitHub's own diff), in the files under the frozen paths
    of the base tip's AGENTS.md (never the head's), so a frozen file renamed away counts all its lines. 0 for a PR that changes
    only spec files, and `unreadable` with a line naming the cause when the base names no frozen paths."""
    try:
        agents = git(clone, "show", base + ":AGENTS.md").decode("utf-8", "replace")
    except PrepareError:
        agents = ""  # no AGENTS.md at the base: it names no frozen paths
    names = git(clone, "diff", "--name-only", "--no-renames", "-z", mb, head).decode("utf-8", "surrogateescape")
    changed = [p for p in names.split("\0") if p]
    spec = spec_files(agents)
    if changed and all(in_spec(p, spec) for p in changed):
        line = "frozen-line count: 0\n"
    else:
        paths = frozen_paths(agents)
        if paths is None:
            line = "frozen-line count: unreadable\nthe base's AGENTS.md names no frozen paths\n"
        else:
            patch = git(clone, "diff", "--no-color", "--no-ext-diff", "--no-renames", "--src-prefix=a/", "--dst-prefix=b/", mb, head)
            removed = removed_lines(patch.decode("utf-8", "surrogateescape"))
            line = "frozen-line count: %d\n" % sum(n for p, n in removed.items() if frozen_match(p, paths))
    return "### frozen-line count\n\n" + line


# --- checks.md: the regime checks (S16-AC-2; E2b), run once the worktree exists: the deployed checkers, never the head's

CHECKERS = os.path.join(HERE, "..", "plugin", "skills", "node")  # the deployed noodlebot's checkers (beside this file's folder)
CHECK_TIMEOUT = 600  # seconds; a checker that runs longer is a failed section (exit 124)
SPEC_CHECKS = ("check-regime.py", "check-coverage.py", "check-spec-diff.py")  # the spec-only PR's three checks
CLOSING = re.compile(r"\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\b:?[ \t]*#[0-9]+", re.IGNORECASE)  # a closing keyword
OWNS_KEY = re.compile(r"(?m)(?:^|[\s{,\[-])owns[ \t]*:")  # an `owns` key in a graph (docs/graph.yaml)
MERGE_IDENTITY = ("-c", "user.name=review-scratch", "-c", "user.email=review-scratch@invalid", "-c", "commit.gpgSign=false")


def checker_env():
    """The environment a checker runs with: the parent's, without every NOODLEBOT_FORGE* variable and every variable whose name
    holds TOKEN (any case)."""
    return {k: v for k, v in os.environ.items() if not k.startswith("NOODLEBOT_FORGE") and "token" not in k.lower()}


def run_checker(name, args, cwd):
    """Runs the deployed checker `name` as `python3 -I <checker> ARGS` (an argument list, no shell) in cwd. Gives (the command
    line, the exit status, the output). A checker that cannot start is exit 127 with the error, and one that runs too long 124."""
    path = os.path.join(CHECKERS, name)
    cmd = ["python3", "-I", path] + list(args)
    shown = shlex.join(cmd)
    if not os.path.isfile(path):
        return shown, 127, "cannot start: no file at %s\n" % path
    try:
        r = subprocess.run(cmd, cwd=cwd, env=checker_env(), stdin=subprocess.DEVNULL, capture_output=True, timeout=CHECK_TIMEOUT)
    except subprocess.TimeoutExpired:
        return shown, 124, "timed out after %d seconds\n" % CHECK_TIMEOUT
    except OSError as e:
        return shown, 127, "cannot start: %s\n" % e
    return shown, r.returncode, (r.stdout + r.stderr).decode("utf-8", "replace")


def git_rc(clone, *args):
    """git -C CLONE ARGS as git() runs it, but a failed command is not raised: (its exit status, its output as text)."""
    env = {k: v for k, v in os.environ.items() if k not in GIT_LOCATION}
    env["GIT_TERMINAL_PROMPT"] = "0"
    r = subprocess.run(["git", "-C", clone] + list(args), stdin=subprocess.DEVNULL, capture_output=True, env=env)
    return r.returncode, (r.stdout + r.stderr).decode("utf-8", "replace")


def fenced(text):
    """The text in a Markdown code fence longer than any run of backticks in it; the text's last line ends with a newline."""
    longest = max([0] + [len(run) for run in re.findall(r"`+", text)])
    fence = "`" * max(3, longest + 1)
    body = text if not text or text.endswith("\n") else text + "\n"
    return "%s\n%s%s\n" % (fence, body, fence)


def check_section(heading, cmd, code, text):
    """A checks.md section with an exit status: the command, the exit and the output in a fence."""
    return "### %s\ncommand: %s\nexit: %d\n\n%s" % (heading, cmd, code, fenced(text))


def info_section(heading, lines):
    """An informational checks.md section (no exit line, so never a failed check): its lines, or `none`."""
    return "### %s\n%s\n" % (heading, "\n".join(lines) if lines else "none")


def commits(clone, mb, head):
    """[(sha, parent count, raw message)] of mb..head, oldest first, merges included."""
    out = git(clone, "log", "-z", "--reverse", "--format=%H%x09%P%x09%B", "%s..%s" % (mb, head)).decode("utf-8", "replace")
    recs = []
    for rec in out.split("\0"):
        rec = rec.strip("\n")
        if rec:
            sha, parents, msg = rec.split("\t", 2)
            recs.append((sha, len(parents.split()), msg))
    return recs


def subject(msg):
    return msg.split("\n", 1)[0]


def base_graph(clone, base):
    """The base tip's docs/graph.yaml, or "" when it has none."""
    try:
        return git(clone, "show", base + ":docs/graph.yaml").decode("utf-8", "replace")
    except PrepareError:
        return ""


def fresh_review(fg, number):
    """The first line of the last conversation comment or review whose first line starts `Fresh review (`, or None."""
    items = [(c.get("created_at"), c.get("body")) for c in fg.pr_comments(number=number)]
    items += [(r.get("submitted_at"), r.get("body")) for r in fg.pr_reviews(number=number)]
    found = None
    for _, body in sorted(items, key=lambda it: it[0] or ""):
        first = (body or "").split("\n", 1)[0]
        if first.startswith("Fresh review ("):
            found = one_line(first)
    return found


def merged_checks(clone, scratch, base, head):
    """The spec-only checks of the head merged onto the base's tip, run in the scratch worktree, which is removed afterwards
    (also on errors). A merge that conflicts, or a scratch worktree that cannot be made, gives each of the three a non-zero exit
    with git's output. Gives [(heading, command, exit status, output)]."""
    heads = [n + " (merged onto the base)" for n in SPEC_CHECKS]
    try:
        drop_worktree(clone, scratch)
        git(clone, "worktree", "add", "--quiet", "--detach", scratch, head)
        code, text = git_rc(scratch, *MERGE_IDENTITY, "merge", "--no-edit", base)
        if code:
            why = ("not run: git merge --no-edit %s failed" % base, code, text)
            return [(h,) + why for h in heads]
        merged = git(scratch, "rev-parse", "--verify", "HEAD^{commit}").decode("utf-8").strip()
        args = {"check-regime.py": [], "check-coverage.py": [], "check-spec-diff.py": [base, merged]}
        return [(h,) + run_checker(n, args[n], scratch) for h, n in zip(heads, SPEC_CHECKS)]
    except (PrepareError, OSError) as e:
        why = ("not run: the merged tree could not be made", 1, one_line(e) + "\n")
        return [(h,) + why for h in heads]
    finally:
        try:
            drop_worktree(clone, scratch)
        except (PrepareError, OSError):
            pass


def regime_checks(fg, number, pr, p, base, mb, head, ci):
    """The checks.md sections after the frozen-line count, as text (S16-AC-2): for a spec-only PR the three spec checks at the
    head and on the head merged onto the base; for a node PR the RED and GREEN commits, the last Fresh review and, when the
    base's graph has owns, check-owns-diff.py; then `closing keywords` and `CI result` for every PR. A checker that fails is a
    section with its exit status; nothing here raises for one."""
    clone, wt = p["clone"], p["wt"]
    recs = commits(clone, mb, head)
    parts = []
    decided = run_checker("check-spec-diff.py", [base, head], wt)
    if decided[1] == 0:  # a spec-only PR: its checks at the head, then merged onto the base
        for name in SPEC_CHECKS[:2]:
            parts.append(check_section(name, *run_checker(name, [], wt)))
        parts.append(check_section("check-spec-diff.py", *decided))
        parts += [check_section(*s) for s in merged_checks(clone, p["scratch"], base, head)]
    elif decided[1] != 1:  # 1 is a PR with a file outside the spec (no section); anything else is a checker that did not judge
        parts.append(check_section("check-spec-diff.py", *decided))
    node = re.match(r"node/([^/]+?)-", pr.get("head") or "")
    if node:
        ident = node.group(1)
        red = [c for c in recs if subject(c[2]).startswith("test(%s)" % ident)]
        green = [c for c in recs if c[1] < 2 and c not in red]
        parts.append(info_section("RED commits", ["- %s %s" % (c[0], subject(c[2])) for c in red]))
        parts.append(info_section("GREEN commits", ["- %s %s" % (c[0], subject(c[2])) for c in green]))
        found = fresh_review(fg, number)
        parts.append(info_section("Fresh review", [found] if found else []))
        if OWNS_KEY.search(base_graph(clone, base)):
            parts.append(check_section("check-owns-diff.py", *run_checker("check-owns-diff.py", [ident, base, head], wt)))
    hits = ["PR body: %s" % m.group(0) for m in CLOSING.finditer(pr.get("body") or "")]
    hits += ["commit %s: %s" % (c[0], m.group(0)) for c in recs for m in CLOSING.finditer(c[2])]
    parts.append(check_section("closing keywords", "reviewer.py: the PR body and the commit messages of %s..%s" % (mb, head),
                               1 if hits else 0, "\n".join(hits) or "none"))
    runs = ci.get("runs") or []
    lines = ["head %s" % ci.get("head")]
    lines += ["run %s: status %s, conclusion %s" % (r.get("id"), r.get("status"), r.get("conclusion")) for r in runs]
    parts.append(info_section("CI result", lines if runs else lines + ["no run at the head"]))
    return "".join("\n" + part for part in parts)


def make_job(a, sha, p, made):
    """Writes the job folder p["job"] and the worktree p["wt"] of PR a.number at sha. Every read (the forge, the fetches, the
    git reads) comes before anything is removed or written. `made` lists what this run touched, for undo when a step fails."""
    clone, wt, job = p["clone"], p["wt"], p["job"]
    if not os.path.isdir(clone):
        raise PrepareError("no clone at %s (the loop keeps one per repository)" % clone)
    fg = forge.open(a.repo)
    pr = fg.pr_view(number=a.number)
    url = fg.repo_clone_url()
    refs = "refs/noodlebot/review/%d" % a.number
    head = fetch(clone, url, fg.pr_head_ref(number=a.number), refs + "/head")
    if head.lower() != sha.lower():
        raise PrepareError("the head moved: PR %d is at %s on its head ref, not %s (candidates)" % (a.number, head, sha))
    base = fetch(clone, url, "refs/heads/" + (pr.get("base") or ""), refs + "/base")
    mb = git(clone, "merge-base", head, base).decode("utf-8").strip()
    addressed = os.path.join(os.path.dirname(job), "addressed")  # S/review/N/addressed: the thread ids post answered, one a line
    # diff.patch keeps rename detection (-M, so that git config cannot turn it off): it is GitHub's own diff, and draft and post
    # anchor inline comments only inside its hunks (a comment outside them makes GitHub refuse the whole review).
    texts = {"pr.md": pr_markdown(pr),
             "diff.patch": git(clone, "diff", "--no-color", "--no-ext-diff", "-M", "--src-prefix=a/", "--dst-prefix=b/", mb, head),
             "commits.txt": git(clone, "log", "--reverse", "--format=%H %s", "%s..%s" % (mb, head)),
             "discussion.md": discussion(fg, a.number),
             "ci.json": json.dumps(ci_json(fg, head), indent=2) + "\n",
             "prior.json": json.dumps(prior_json(fg, a.number, addressed), indent=2) + "\n"}
    texts["checks.md"] = checks_md(clone, base, mb, head)
    with open(os.path.join(HERE, "unattended-review.md"), "rb") as f:
        prompt = f.read().decode("utf-8").replace("{job}", job).replace("{worktree}", wt)
    made.append(("worktree", wt))
    drop_worktree(clone, wt)  # an earlier review worktree of this PR
    made.append(("job", job))
    remove_path(job)  # an earlier job folder at this head
    for name, data in texts.items():
        write_atomic(os.path.join(job, "context", name), data)
    draft = os.path.join(job, "draft")
    write_atomic(draft, "#!/bin/sh\nexec python3 -I %s draft %s \"$1\"\n" % (shlex.quote(DEPLOYED), shlex.quote(job)))
    os.chmod(draft, 0o755)
    write_atomic(os.path.join(job, "prompt.md"), prompt)
    os.makedirs(os.path.dirname(wt), exist_ok=True)
    git(clone, "worktree", "add", "--quiet", "--detach", wt, head)
    regime = regime_checks(fg, a.number, pr, p, base, mb, head, json.loads(texts["ci.json"]))
    write_atomic(os.path.join(job, "context", "checks.md"), texts["checks.md"] + regime)  # the frozen-line section, unchanged
    return job, wt


def undo(clone, made):
    """Removes what this run touched, newest first (best effort: the failure itself is reported by the caller)."""
    for kind, path in reversed(made):
        try:
            if kind == "worktree":
                drop_worktree(clone, path)
            else:
                remove_path(path)
        except (OSError, PrepareError):
            pass
    try:
        git(clone, "worktree", "prune")
    except (OSError, PrepareError):
        pass


def cmd_prepare(a):
    found = {n: (sha, s) for n, sha, s in candidates(a)}
    if a.number not in found:
        log("PR %d is not an open PR awaiting review" % a.number)
        return 1
    sha, state = found[a.number]
    if state != "eligible":
        log("PR %d is not eligible: %s" % (a.number, state))
        return 1
    made, p = [], None
    try:
        p = paths(a, sha)
        job, wt = make_job(a, sha, p, made)
    except Exception as e:  # noqa: BLE001 (any failure after the eligibility check: one line, and what this run made is removed)
        if made:
            undo(p["clone"], made)
        log("prepare of PR %d failed: %s" % (a.number, one_line(e) or type(e).__name__))
        return 1
    print(job)
    print(wt)
    return 0


# --- draft: the review JSON against the job folder

SEVERITIES = ("blocker", "major", "minor", "nit")
REQUIRED = ("verdict", "summary", "findings", "threads", "frozen_lines_changed", "owner_decision", "ci")


def diff_lines(text):
    """{path: set of new-side line numbers inside a hunk (added or context lines)} of a unified diff."""
    out = {}
    path = None
    left_old = left_new = 0
    new_no = 0
    for ln in (text or "").split("\n"):
        if left_old > 0 or left_new > 0:
            c = ln[:1]
            if c == "\\":
                continue
            if path is not None and c in (" ", "+", ""):
                if c != "":
                    out[path].add(new_no)
                new_no += 1
                left_new -= 1
                if c != "+":
                    left_old -= 1
                continue
            if c == "-":
                left_old -= 1
                continue
            left_old = left_new = 0
        if ln.startswith("diff --git "):
            path = None
        elif ln.startswith("+++ "):
            name = ln[4:].split("\t")[0]
            path = name[2:] if name.startswith("b/") else None
            if path is not None:
                out.setdefault(path, set())
        else:
            m = re.match(r"@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", ln)
            if m and path is not None:
                left_old = int(m.group(1) if m.group(1) is not None else 1)
                left_new = int(m.group(3) if m.group(3) is not None else 1)
                new_no = int(m.group(2))
    return out


def failed_checks(text):
    """Names of the sections of checks.md whose `exit:` line is not 0 (sections without one are informational)."""
    out = []
    name = None
    for ln in (text or "").split("\n"):
        if ln.startswith("### "):
            name = ln[4:].strip()
        elif name is not None and ln.startswith("exit:"):
            if ln[5:].strip() != "0":
                out.append(name)
            name = None
    return out


def load_json(path, default=None):
    text = read_text(path)
    if text is None:
        return default
    try:
        return json.loads(text)
    except ValueError:
        return default


def scalar(v):
    return isinstance(v, str) or is_int(v)


def is_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def validate(rev, diff, prior, ci, checks):
    """The list of problems of review JSON `rev` (empty when valid)."""
    if not isinstance(rev, dict):
        return ["review: the JSON is not an object"]
    probs = ["review: key %s is missing" % k for k in REQUIRED if k not in rev]
    verdict = rev.get("verdict")
    if "verdict" in rev and verdict not in ("approve", "request_changes"):
        probs.append("verdict: %r is neither approve nor request_changes" % (verdict,))
    for k, t in (("summary", str), ("findings", list), ("threads", list), ("owner_decision", list), ("ci", list)):
        if k in rev and not isinstance(rev[k], t):
            probs.append("%s: must be a %s" % (k, "string" if t is str else "list"))
    if isinstance(rev.get("owner_decision"), list) and not all(isinstance(x, str) and x.strip() for x in rev["owner_decision"]):
        probs.append("owner_decision: every entry must be non-empty text")
    fl = rev.get("frozen_lines_changed")
    if "frozen_lines_changed" in rev and not ((is_int(fl) and fl >= 0) or fl == "unreadable"):
        probs.append("frozen_lines_changed: must be a count or \"unreadable\"")
    findings = [f for f in rev.get("findings", []) if isinstance(f, dict)] if isinstance(rev.get("findings"), list) else []
    if isinstance(rev.get("findings"), list) and len(findings) != len(rev["findings"]):
        probs.append("findings: every finding must be an object")
    texts = [("summary", rev.get("summary"))]
    heavy = False
    for i, f in enumerate(findings, 1):
        tag = "finding %d" % i
        sev = f.get("severity")
        if sev not in SEVERITIES:
            probs.append("%s: severity %r is not one of %s" % (tag, sev, "|".join(SEVERITIES)))
        elif "job" in f and not scalar(f.get("job")):
            probs.append("%s: job must be a number or text" % tag)
        if sev in ("blocker", "major"):
            heavy = True
        if not isinstance(f.get("body"), str) or not f.get("body"):
            probs.append("%s: body is missing" % tag)
        texts.append((tag + " body", f.get("body")))
        if "path" in f:
            path, line = f.get("path"), f.get("line")
            if not isinstance(path, str) or not is_int(line):
                probs.append("%s: path and line must be a string and an integer" % tag)
            elif f.get("outside_diff") is not True and line not in diff.get(path, ()):
                probs.append("%s: %r line %d is not on a diff line (mark it outside_diff)" % (tag, path, line))
    for what, t in texts:
        if isinstance(t, str) and any(x.lstrip().startswith("Frozen lines approved") for x in t.splitlines()):
            probs.append("%s: a line begins \"Frozen lines approved\", which only the owner's approval writes" % what)
    status = {}
    count = {}
    prior_ids = {t.get("id") for t in prior if isinstance(t, dict) and isinstance(t.get("id"), str)}
    for t in rev.get("threads", []) if isinstance(rev.get("threads"), list) else []:
        if isinstance(t, dict) and isinstance(t.get("id"), str):
            count[t["id"]] = count.get(t["id"], 0) + 1
            if t["id"] not in prior_ids:
                probs.append("thread %r: not a thread of prior.json" % t["id"])
            elif t.get("status") in ("addressed", "outstanding"):
                status[t["id"]] = t["status"]
            else:
                probs.append("thread %r: status must be addressed or outstanding" % t["id"])
        else:
            probs.append("threads: an entry has no id")
    for tid, k in count.items():
        if k > 1:
            probs.append("thread %r: listed more than once in threads (repeated; each thread id takes one status)" % tid)
    for t in prior:
        tid = t.get("id") if isinstance(t, dict) else None
        if isinstance(tid, str) and tid not in status and not any(
                isinstance(x, dict) and x.get("id") == tid for x in rev.get("threads", []) if isinstance(rev.get("threads"), list)):
            probs.append("thread %r: no status (addressed or outstanding)" % tid)
    failing = {}
    failing_entries = ci.get("failing") if isinstance(ci, dict) else None
    if not isinstance(failing_entries, list):
        probs.append("ci.json: failing is missing or not a list (the failing CI jobs cannot be read)")
        failing_entries = []
    for x in failing_entries:
        if isinstance(x, dict) and scalar(x.get("job")):
            failing[x.get("job")] = x
        else:
            probs.append("ci.json: a failing entry has no job id of number or text")
    named = {f.get("job") for f in findings if f.get("severity") in ("blocker", "major") and "job" in f and scalar(f.get("job"))}
    for j in sorted(named, key=str):
        if j not in failing:
            probs.append("job %r: a finding names a job that is not failing" % (j,))
    for i, e in enumerate(rev.get("ci", []) if isinstance(rev.get("ci"), list) else [], 1):
        if not isinstance(e, dict):
            probs.append("ci entry %d: not an object" % i)
            continue
        who = "ci entry %d (check %r, run %r, job %r)" % (i, e.get("check"), e.get("run"), e.get("job"))
        for k in ("check", "run", "job"):
            if e.get(k) is None or (isinstance(e.get(k), str) and not e.get(k)):
                probs.append("%s: %s is missing" % (who, k))
        if not isinstance(e.get("reason"), str) or not e["reason"].strip():
            probs.append("%s: reason is missing" % who)
        j = e.get("job")
        if j is None or j == "":
            continue
        if not scalar(j):
            probs.append("%s: job must be a number or text" % who)
            continue
        named.add(j)
        if j not in failing:
            probs.append("%s: job %r is not a failing job of ci.json" % (who, j))
        elif e.get("run") not in (None, "") and e.get("run") != failing[j].get("run"):
            probs.append("%s: job %r ran in run %r, not %r" % (who, j, failing[j].get("run"), e.get("run")))
        elif e.get("check") not in (None, "") and e.get("check") != failing[j].get("check"):
            probs.append("%s: job %r has check %r in ci.json, not %r" % (who, j, failing[j].get("check"), e.get("check")))
    for j, x in sorted(failing.items(), key=lambda kv: str(kv[0])):
        if j not in named:
            probs.append("job %r: failing CI job (check %r, run %r) is named neither in ci nor by a blocker or major finding"
                         % (j, x.get("check"), x.get("run")))
    if not any(f.get("severity") == "blocker" for f in findings):
        for c in failed_checks(checks):
            probs.append("check %r: failed (exit not 0) and no blocker finding" % c)
    outstanding = [k for k, v in status.items() if v == "outstanding"]
    if verdict in ("approve", "request_changes"):
        want = "request_changes" if heavy or outstanding else "approve"
        if verdict != want:
            probs.append("verdict: %s does not follow the findings (blocker/major findings or outstanding threads: %s)"
                         % (verdict, "yes" if want == "request_changes" else "none"))
    return probs


def cmd_draft(a):
    rev_bytes = None
    try:
        with open(a.file, "rb") as f:
            rev_bytes = f.read()
        rev = json.loads(rev_bytes.decode("utf-8"))
    except (OSError, ValueError, RecursionError) as e:
        print("review: %s does not parse as JSON: %s" % (a.file, e))
        return 1
    ctx = os.path.join(a.job, "context")
    probs = []
    got = {}
    for name in ("ci.json", "prior.json", "checks.md", "diff.patch"):
        text = read_text(os.path.join(ctx, name))
        if text is None:
            probs.append("%s: missing or unreadable in the job's context folder" % name)
        elif name.endswith(".json"):
            try:
                text = json.loads(text)
            except (ValueError, RecursionError):
                probs.append("%s: does not parse as JSON" % name)
                continue
            if name == "prior.json" and not isinstance(text, list):
                probs.append("prior.json: must be a list")
                continue
            if name == "ci.json" and not isinstance(text, dict):
                probs.append("ci.json: must be an object")
                continue
        got[name] = text
    if probs:
        for p in probs:
            print(p)
        return 1
    probs = validate(rev, diff_lines(got["diff.patch"]), got["prior.json"], got["ci.json"], got["checks.md"])
    probs = [" ".join(p.splitlines()) for p in probs]
    if probs:
        for p in probs:
            print(p)
        return 1
    dest = os.path.join(a.job, "review.json")
    tmp = dest + ".tmp%d" % os.getpid()
    with open(tmp, "wb") as f:
        f.write(rev_bytes)
    os.replace(tmp, dest)
    return 0


# --- post: the one review of a head, composed in code and posted through the reviewer profile (S16-AC-5, AC-6, AC-8, AC-9)

NO_VERDICT = "No verdict at %s: the review session gave no valid review; this head is left to the owner."
READY = "Ready at %s apart from the owner's approval of its frozen test lines."
CODE_UNREADABLE = "Not approved at %s: the base's AGENTS.md names no frozen paths, so the frozen-line count could not be made."
REVIEW_UNREADABLE = "Not approved at %s: the review's frozen-line count could not be read."
FRESH_UNREADABLE = "Not approved at %s: the frozen-line count of its last Fresh review could not be read."
VERDICTS = {"approve": ("APPROVE", "Approved at %s."), "request_changes": ("REQUEST_CHANGES", "Changes requested at %s.")}
APPROVAL_LINE = re.compile(r"\s*frozen lines approved", re.IGNORECASE)  # a line that would read as the owner's approval
FROZEN_TEXT = re.compile(r"^.*Frozen test lines changed:.*$", re.M | re.I)  # the lines holding the text, in any letter case
FROZEN_VALUE = re.compile(r"[^\w>\n]*Frozen test lines changed:[*_` \t]*(none|[1-9][0-9]*)[*_` \t\r]*")  # a line U07 reads


class PostError(Exception):
    """A step of post failed or refused to post; the message is the one line reported."""


def defang(text):
    """The text with `> ` before each line that begins (after its leading whitespace, any case) `Frozen lines approved`: the
    owner's approval comment is the only text that may start such a line."""
    return "\n".join("> " + ln if APPROVAL_LINE.match(ln) else ln for ln in str(text).split("\n"))


def flatten(text):
    """The text as one line: defanged, its words joined by single spaces."""
    return " ".join(defang(text).split())


def checks_count(text):
    """The code's frozen-line count (S16-AC-2) from checks.md: the number on its FIRST `frozen-line count:` line, or "unreadable"
    when there is no such line or it holds no count. Later sections hold checkers' output, which the head steers: never read."""
    for ln in (text or "").split("\n"):
        if ln.startswith("frozen-line count:"):
            value = ln[len("frozen-line count:"):].strip()
            return int(value) if re.fullmatch(r"[0-9]+", value) else "unreadable"
    return "unreadable"


def review_count(rev):
    """The review's frozen_lines_changed: its count, or "unreadable" (anything else, a missing key included)."""
    n = rev.get("frozen_lines_changed")
    return n if is_int(n) and n >= 0 else "unreadable"


def frozen_value(body):
    """The count the `Frozen test lines changed:` lines of a comment give, read as U07 reads them (report.py): each such line
    must parse (`none` is 0, a number above 0 is itself; a quoted line, more text, a word, `0` or a leading zero do not) and all
    of them must give one value. "unreadable" otherwise; None when no line holds the text."""
    vals = set()
    for ln in FROZEN_TEXT.findall(body or ""):
        m = FROZEN_VALUE.fullmatch(ln)
        if m is None:
            vals.add("unreadable")
        else:
            vals.add(0 if m.group(1) == "none" else int(m.group(1)))
    if not vals:
        return None
    return vals.pop() if len(vals) == 1 else "unreadable"


def fresh_author(c, pr_login):
    """Whether the comment c is by a bot, by the owner (is_owner) or by the PR's author (login pr_login): the authors whose
    Fresh review counts (a stranger's does not)."""
    author = c.get("author") or {}
    return bool(author.get("is_bot") or author.get("is_owner") or (pr_login and author.get("login") == pr_login))


def fresh_count(comments, pr_login):
    """The count of the PR's last `Fresh review`: the last conversation comment by a bot, the owner or the PR's author (pr_login)
    whose first line starts `Fresh review (`, by created_at, ties by order. None when there is no such comment; else its
    frozen_value, and "unreadable" when that gives none."""
    fresh = [c for c in comments if (c.get("body") or "").split("\n", 1)[0].startswith("Fresh review (")
             and fresh_author(c, pr_login)]
    if not fresh:
        return None
    last = sorted(fresh, key=lambda c: c.get("created_at") or "")[-1]
    n = frozen_value(last.get("body"))
    return "unreadable" if n is None else n


def owner_approved(comments, head):
    """Whether the owner (is_owner, not a bot) wrote a conversation comment whose first line is `Frozen lines approved at <head>`
    (trailing whitespace aside; a prefix of the head does not count)."""
    want = "Frozen lines approved at %s" % head
    for c in comments:
        author = c.get("author") or {}
        if author.get("is_owner") and not author.get("is_bot") and (c.get("body") or "").split("\n", 1)[0].rstrip() == want:
            return True
    return False


def review_shape(rev):
    """Why post cannot post the review JSON rev (draft has checked the rest of it), or None."""
    if not isinstance(rev, dict):
        return "the review is not a JSON object"
    if not isinstance(rev.get("verdict"), str) or rev.get("verdict") not in VERDICTS:
        return "its verdict is neither approve nor request_changes"
    if not isinstance(rev.get("summary", ""), str):
        return "its summary is not text"
    findings = rev.get("findings", [])
    if not isinstance(findings, list) or not all(isinstance(f, dict) and isinstance(f.get("body"), str) for f in findings):
        return "its findings are not objects with a body"
    reasons = rev.get("owner_decision", [])
    if not isinstance(reasons, list) or not all(isinstance(r, str) and r.strip() for r in reasons):
        return "its owner_decision is not a list of reasons"
    ci = rev.get("ci", [])
    if not isinstance(ci, list) or not all(isinstance(e, dict) and isinstance(e.get("reason"), str) for e in ci):
        return "its ci is not a list of entries with a reason"
    return None


def read_review(job):
    """The job's review.json (as draft wrote it): PostError when it is missing or cannot be used."""
    path = os.path.join(job, "review.json")
    if not os.path.isfile(path):
        raise PostError("no review.json in %s (draft writes it): nothing posted" % job)
    try:
        with open(path, encoding="utf-8") as f:
            rev = json.load(f)
    except (OSError, ValueError, RecursionError) as e:
        raise PostError("%s does not read as JSON (%s): nothing posted" % (path, e))
    why = review_shape(rev)
    if why:
        raise PostError("%s: %s: nothing posted" % (path, why))
    return rev


def read_record(job):
    """The job's record.json as a dict, or None when there is none. PostError when there is one that does not read: nothing is
    posted on a guess about what it held."""
    path = os.path.join(job, "record.json")
    if not os.path.lexists(path):
        return None
    try:
        with open(path, encoding="utf-8") as f:
            rec = json.load(f)
    except (OSError, ValueError, RecursionError) as e:
        raise PostError("%s does not read (%s): nothing posted" % (path, e))
    if not isinstance(rec, dict):
        raise PostError("%s is not a record object: nothing posted" % path)
    return rec


def write_record(job, rec):
    write_atomic(os.path.join(job, "record.json"), json.dumps(rec, indent=2, sort_keys=True) + "\n")


def decide(fg, number, rev, job, head, pr_login):
    """(event, first line) of the review rev at head. COMMENT when it names an owner decision, or when a frozen-line count (the
    code's, the review's, the last Fresh review's) is above 0 or unreadable and the owner has not approved the frozen lines at this
    head; else the verdict's event. The first line of a COMMENT is the first of these reasons that holds, written here. pr_login
    is the PR author's login (its Fresh review counts)."""
    comments = fg.pr_comments(number=number)
    counts = (checks_count(read_text(os.path.join(job, "context", "checks.md"))), review_count(rev),
              fresh_count(comments, pr_login))
    reasons = [flatten(r) for r in rev.get("owner_decision", [])]
    above = any(is_int(c) and c > 0 for c in counts)
    unread = any(c == "unreadable" for c in counts)
    if not reasons and not ((above or unread) and not owner_approved(comments, head)):
        event, line = VERDICTS[rev["verdict"]]
        return event, line % head
    if reasons:
        return "COMMENT", "Needs the owner's decision at %s: %s." % (head, "; ".join(reasons))
    if above:
        return "COMMENT", READY % head
    if counts[0] == "unreadable":
        return "COMMENT", CODE_UNREADABLE % head
    if counts[1] == "unreadable":
        return "COMMENT", REVIEW_UNREADABLE % head
    return "COMMENT", FRESH_UNREADABLE % head


def link(repo, head, path, line):
    return "%s/blob/%s/%s#L%d" % (repo, head, urllib.parse.quote(path, safe="/"), line)


def compose(fg, rev, head, first, diff, thread_lines=()):
    """(the body, the inline comments) of the review rev at head: the first line, a blank line, the summary, a blank line, then one
    line per finding that is not inline (linked at head when it has a path and a line), the thread_lines (the outstanding threads
    another author resolved, S16-AC-5) and one per `ci` entry. A finding on a diff line (not outside_diff) is an inline comment on
    the RIGHT side, its body `<severity>: <body>`."""
    inline, lines, repo = [], [], None
    for f in rev.get("findings", []):
        sev, path, line = str(f.get("severity")), f.get("path"), f.get("line")
        anchored = isinstance(path, str) and is_int(line)
        if anchored and f.get("outside_diff") is not True and line in diff.get(path, ()):
            inline.append({"path": path, "line": line, "side": "RIGHT", "body": defang("%s: %s" % (sev, f["body"]))})
            continue
        item = "- %s: %s" % (flatten(sev), flatten(f["body"]))
        if anchored:
            repo = repo or fg.repo_url(kind="repo")
            item += " (%s:%d, %s)" % (flatten(path), line, link(repo, head, path, line))
        lines.append(item)
    lines.extend(thread_lines)
    for e in rev.get("ci", []):
        lines.append("- %s: run %s, job %s: %s" % (flatten(e.get("check")), flatten(e.get("run")), flatten(e.get("job")),
                                                flatten(e["reason"])))
    parts = [first]
    summary = rev.get("summary", "").strip("\r\n")
    if summary.strip():
        parts.append(defang(summary))
    if lines:
        parts.append("\n".join(lines))
    return "\n\n".join(parts) + "\n", inline


# --- the threads of a review (S16-AC-5): read live before the post, answered after it

def read_prior(job):
    """The job's prior.json (prepare wrote it): its entries that have a thread id; [] when there is no such file. PostError when
    the file does not read as a list: nothing is posted on a guess about the threads."""
    path = os.path.join(job, "context", "prior.json")
    if not os.path.lexists(path):
        return []
    try:
        with open(path, encoding="utf-8") as f:
            prior = json.load(f)
    except (OSError, ValueError, RecursionError) as e:
        raise PostError("%s does not read as JSON (%s): nothing posted" % (path, e))
    if not isinstance(prior, list):
        raise PostError("%s is not a list: nothing posted" % path)
    return [t for t in prior if isinstance(t, dict) and isinstance(t.get("id"), str)]


def marks_of(rev):
    """[(thread id, status)] of the review's `threads` entries in their order (draft has checked them against prior.json)."""
    entries = rev.get("threads") if isinstance(rev.get("threads"), list) else []
    return [(t["id"], t["status"]) for t in entries
            if isinstance(t, dict) and isinstance(t.get("id"), str) and t.get("status") in ("addressed", "outstanding")]


def outstanding_lines(marks, prior, live, login):
    """The body lines of the outstanding threads that another author resolved: `- thread resolved by <login> but still outstanding
    (<path>:<line>, <url>)`, the login `unknown` when the forge names none. A thread the reviewer's login resolved has no line,
    nor has one that is not live or not in prior.json."""
    by_id = {t["id"]: t for t in prior}
    out = []
    for tid, status in marks:
        p, lv = by_id.get(tid), live.get(tid)
        if status == "outstanding" and p is not None and lv is not None and lv["resolved"] and lv["resolved_by"] != login:
            out.append("- thread resolved by %s but still outstanding (%s:%s, %s)" % (
                flatten(lv["resolved_by"] or "unknown"), flatten(p.get("path") or "?"), flatten(str(p.get("line") or "?")),
                flatten(p.get("url") or "?")))
    return out


def answer_threads(fg, number, head, job, marks, prior, live):
    """The reply to each addressed thread of the review: `Addressed at <head>.` to its root comment, then a resolve when the live
    thread is open. Its id is appended to the job's sibling file `addressed` once those calls succeeded. A thread whose call fails
    is left out and the others are still handled. Returns (replied ids, resolved ids, [(thread id, what failed)])."""
    by_id = {t["id"]: t for t in prior}
    replied, resolved, failed = [], [], []
    for tid, status in marks:
        if status != "addressed" or tid not in by_id:
            continue
        if tid not in live:
            failed.append((tid, "not a thread of the PR"))
            continue
        try:
            fg.pr_reply(number=number, to=by_id[tid].get("comment"), body="Addressed at %s." % head)
        except forge.ForgeError as e:
            failed.append((tid, "reply: %s" % one_line(e)))
            continue
        replied.append(tid)
        if not live[tid]["resolved"]:
            try:
                fg.pr_resolve_thread(thread=tid)
            except forge.ForgeError as e:
                failed.append((tid, "resolve: %s" % one_line(e)))
                continue
            resolved.append(tid)
        try:
            with open(os.path.join(os.path.dirname(job), "addressed"), "a", encoding="utf-8") as f:
                f.write(tid + "\n")
        except OSError as e:
            failed.append((tid, "addressed file: %s" % one_line(e)))
    return replied, resolved, failed


def post(a):
    """post N SHA: posts the job's review at SHA once (or the no-verdict COMMENT with --no-verdict), records it, answers its
    addressed threads, and prints the outcome. Nothing is posted on a head that moved, a closed PR, or a record that already
    holds the post."""
    sha = (a.sha or "").lower()
    if not re.fullmatch(r"[0-9a-f]{4,64}", sha):
        raise PostError("%r is not a commit id" % a.sha)
    job = paths(a, sha)["job"]
    old = read_record(job)
    if old and old.get("outcome") in ("posted", "no verdict"):
        print("already recorded")
        return 0
    fg = forge.open(a.repo)
    pr = fg.pr_view(number=a.number)
    head = str(pr.get("head_sha") or "").lower()
    if head != sha:
        write_record(job, {"outcome": "head moved"})
        print("head moved")
        return 0
    if pr.get("state") != "open":
        write_record(job, {"outcome": "closed"})
        print("closed")
        return 0
    login, marks, prior, live = None, [], [], {}  # the reviewer's login and the threads of a verdict (none on --no-verdict)
    if a.no_verdict:
        event, first = "COMMENT", NO_VERDICT % head
        body, inline, rec = first + "\n", [], {"outcome": "no verdict", "verdict": None}
    else:
        rev = read_review(job)
        diff = diff_lines(read_text(os.path.join(job, "context", "diff.patch")) or "")
        event, first = decide(fg, a.number, rev, job, head, (pr.get("author") or {}).get("login"))
        login = forge._reviewer_login()  # the reviewer's own threads, and the earlier reviews it dismisses
        prior = read_prior(job)
        live = {t["id"]: t for t in fg.pr_threads(number=a.number)}
        marks = marks_of(rev)
        body, inline = compose(fg, rev, head, first, diff, outstanding_lines(marks, prior, live, login))
        rec = {"outcome": "posted", "verdict": rev["verdict"]}
    rec.update(event=event, first_line=first)
    now = fg.pr_view(number=a.number)  # the open state and head must still hold when the review is posted
    if str(now.get("head_sha") or "").lower() != sha:
        write_record(job, {"outcome": "head moved"})
        print("head moved")
        return 0
    if now.get("state") != "open":
        write_record(job, {"outcome": "closed"})
        print("closed")
        return 0
    got = fg.pr_review(number=a.number, commit=head, event=event, body=body, comments=inline)
    rid = got.get("id")
    unread = None  # the read-back failure: the review stays posted and recorded, and its threads are still answered
    try:
        reviews = fg.pr_reviews(number=a.number)
        mine = [r for r in reviews if str(r.get("id")) == str(rid)]
        if not mine:
            raise PostError("pr reviews does not list the posted review %s" % rid)
        rec["review"] = {"id": rid, "state": mine[0].get("state"), "head": mine[0].get("commit")}
    except (forge.ForgeError, PostError) as e:
        rec["review"] = None
        unread = "review %s at %s is posted, but reading it back failed: %s" % (rid, head, one_line(e))
    write_record(job, rec)
    replied, resolved, failed = [], [], []
    if not a.no_verdict:
        replied, resolved, failed = answer_threads(fg, a.number, head, job, marks, prior, live)
        rec["threads"] = {"replied": replied, "resolved": resolved}
        write_record(job, rec)
    if unread is not None:  # the dismissal below needs the reviews that were not read back: it is skipped here
        if failed:
            unread += "; these threads were not all answered: %s" % "; ".join("%s (%s)" % f for f in failed)
        raise PostError(unread)
    if event == "COMMENT" and login:
        for r in reviews:
            if str(r.get("id")) != str(rid) and login_of(r) == login and r.get("state") == "CHANGES_REQUESTED":
                fg.pr_dismiss_review(number=a.number, review=int(r["id"]), message="Superseded by the review at %s." % head)
    print(rec["outcome"])
    if failed:
        raise PostError("the review is posted and recorded, but these threads were not all answered: %s"
                        % "; ".join("%s (%s)" % f for f in failed))
    return 0


def cmd_post(a):
    try:
        return post(a)
    except (PostError, PrepareError) as e:
        log("post of PR %d at %s failed: %s" % (a.number, a.sha, one_line(e)))
        return 1


def main(argv):
    ap = argparse.ArgumentParser(prog="reviewer.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name, fn in (("candidates", cmd_candidates), ("prepare", cmd_prepare)):
        p = sub.add_parser(name)
        if name == "prepare":
            p.add_argument("number", type=int)
        p.add_argument("--repo", required=True)
        p.add_argument("--state", required=True)
        p.add_argument("--settle", type=int, default=600)
        p.add_argument("--bot-login", default="")
        p.set_defaults(fn=fn)
    p = sub.add_parser("draft")
    p.add_argument("job")
    p.add_argument("file")
    p.set_defaults(fn=cmd_draft)
    p = sub.add_parser("post")
    p.add_argument("number", type=int)
    p.add_argument("sha")
    p.add_argument("--repo", required=True)
    p.add_argument("--state", required=True)
    p.add_argument("--no-verdict", action="store_true")
    p.set_defaults(fn=cmd_post)
    a = ap.parse_args(argv)
    try:
        return a.fn(a)
    except (forge.ForgeError, forge.UnknownForge, OSError) as e:
        log(str(e))
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
