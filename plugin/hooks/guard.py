#!/usr/bin/env python3
"""Role guard: holds a tester, an implementer, a reviewer and an orchestrator to their roles.

  python3 -I guard.py --role ROLE --kind write|shell [--root DIR] [--path=P ...] [--command=C]

ROLE is tester, implementer, reviewer or orchestrator; any other role is not a role and is allowed.
--kind write takes the paths written (none: allowed); --kind shell takes the command.
--root is the repository root (default: the working directory). Nothing is read from
stdin. Exit 0 allows; exit 2 blocks with the reason on stderr. The same decision is
available as check(role, kind, root, paths, command), which returns None to allow and
the reason to block.

  tester        may write only test paths
  implementer   may not write test or spec paths
  reviewer      may write nothing in the repository
  orchestrator  may write anything except test and fixture paths

A git commit during a merge (MERGE_HEAD names exactly one commit) is judged on the staged paths, except those that
git's own merge of HEAD and that commit gives exactly as staged (the same mode and object, or absent from both) and
does not report conflicted: a test or spec path the merge brought in, as git merged it, is not refused for that.
Every other staged path is judged, and so is every path the same command adds, removes or names. While MERGE_HEAD
exists, renames are not detected, so a removal is never hidden behind a similar new file. When git's merge has any
conflict, a staged removal is also judged unless HEAD holds that path as every merge base of the two does (the same mode
and object): a conflict may have moved what the branch changed or added. With more than one commit, when git cannot
compute or read the merge, when a conflicted path has a "~" (git moves a file aside to <path>~<side> in a
file/directory conflict), or when the root is not the top level of the repository, no path is excused.

A staged path is also not excused when an operand of git add, stage, rm, mv or commit in the same command is that
path, a directory above it or something under it, or when add -A/-u/. or commit -a would add it. No path at all is
excused when such an operand cannot be known ($, backquote, braces, a glob or ':' pathspec,
--pathspec-from-file, an unknown directory), is the repository root (except add's "."), or comes with an option
that may reach further (such as -p, --renormalize, or -f with add's "." or -A/-u).

Paths come from `.noodlebot/roles.yaml` in the repository root (`tests:` and `specs:`,
root-relative globs; a key that is present replaces that key's default). A malformed file
blocks role writes with a reason. The shell detection is a heuristic guardrail for
cooperative agents, not a sandbox.
"""
import argparse
import os
import re
import subprocess
import sys

DEFAULTS = {
    "tests": ["**/*.test.sh", "**/*_test.*", "**/test_*", "**/tests/**", "**/testdata/**", "**/fixtures/**"],
    "specs": ["SPEC.md", "AGENTS.md", "CLAUDE.md", "docs/graph.yaml", "nodes/**"],
}
REVIEWER_GIT = {"add", "commit", "rm", "mv", "stash", "restore", "reset", "merge", "rebase",
                "cherry-pick", "apply", "clean", "am", "revert", "pull"}
# an object id (SHA-1 or SHA-256); a conflicted-file record of `git merge-tree --write-tree -z`:
# mode, object id, stage, TAB, path
OID = re.compile(rb"[0-9a-f]{40}|[0-9a-f]{64}")
CONFLICT = re.compile(rb"[0-7]{6} [0-9a-f]{40,64} [1-3]\t(.+)", re.S)
# options of git add, stage, rm and mv that reach no further than the operands; an operand whose text is not its path
PLAIN_OPT = re.compile(r"--|-[fvnqrkAuN]+|--(force|verbose|dry-run|quiet|cached|all|update|no-all|ignore-errors|"
                       r"ignore-unmatch|intent-to-add|sparse|chmod=.*)")
UNKNOWABLE = re.compile(r"^:|^~[+-]|[$`*?\[{\\]")
EVERY = b"."  # among the handled paths: any path may be one


class Block(Exception):
    pass


def glob_re(g):
    out, i = "", 0
    while i < len(g):
        if g.startswith("**/", i):
            out, i = out + "(?:.*/)?", i + 3
        elif g.startswith("**", i):
            out, i = out + ".*", i + 2
        elif g[i] == "*":
            out, i = out + "[^/]*", i + 1
        elif g[i] == "?":
            out, i = out + "[^/]", i + 1
        else:
            out, i = out + re.escape(g[i]), i + 1
    return re.compile(out)


def load_config(root):
    cfg = dict(DEFAULTS)
    path = os.path.join(root, ".noodlebot", "roles.yaml")
    if not os.path.isfile(path):
        return cfg
    try:
        import yaml
        with open(path) as f:
            data = yaml.safe_load(f)
    except Exception as e:
        raise Block(f"{path} is malformed or unreadable ({type(e).__name__}); fix it before this role can write")
    if data is None:
        return cfg
    if not isinstance(data, dict):
        raise Block(f"{path} must be a mapping with 'tests' and 'specs' lists")
    for k in ("tests", "specs"):
        if k in data:
            v = data[k]
            if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
                raise Block(f"{path}: '{k}' must be a list of glob strings")
            cfg[k] = v
    return cfg


class Repo:
    def __init__(self, root):
        self.root = os.path.realpath(root)
        self._cfg = None

    def cfg(self):
        if self._cfg is None:
            self._cfg = load_config(self.root)
        return self._cfg

    def rel(self, p):
        """Root-relative path, or None when p is outside the repository or unknowable."""
        if p.startswith(("$", "`")):
            return None
        p = os.path.expanduser(p)
        full = os.path.realpath(p if os.path.isabs(p) else os.path.join(self.root, p))
        r = os.path.relpath(full, self.root)
        return None if r == ".." or r.startswith("../") else r

    def match(self, key, rel):
        return any(glob_re(g).fullmatch(rel) for g in self.cfg()[key])

    def hit(self, key, rel, dirs):
        """rel matches; with dirs, a directory also counts for what lies under it."""
        return self.match(key, rel) or (dirs and self.match(key, rel.rstrip("/") + "/x"))

    def check(self, role, p, strict_outside, dirs=False):
        """Raise Block if role may not write p. strict_outside: outside the repo is a violation.
        dirs: p may be a directory, so writing it writes everything under it."""
        rel = self.rel(p)
        if role == "reviewer":
            if rel is not None or strict_outside:
                raise Block("the reviewer role is read-only: it writes nothing in the repository")
            return
        if rel is None:
            if strict_outside and role == "tester":
                raise Block(f"the tester may write only test paths; {p} is outside the repository")
            if strict_outside and role == "orchestrator":
                raise Block(f"the orchestrator may write only inside the repository; {p} is outside")
            return
        if role == "tester":
            if not self.hit("tests", rel, dirs):
                raise Block(f"the tester may write only test and fixture paths; {rel} is not one")
        elif role == "implementer":
            if self.hit("tests", rel, dirs) or self.hit("specs", rel, dirs) or rel == ".noodlebot/roles.yaml":
                raise Block(f"the implementer may not write test, fixture or spec paths; {rel} is one")
        elif role == "orchestrator":
            if self.hit("tests", rel, dirs):
                raise Block(f"the orchestrator may not write test or fixture paths; {rel} is one")

    def git_z(self, *args):
        """The NUL-separated items of git -C root <args>, as bytes; None when git fails or cannot run."""
        try:
            r = subprocess.run(["git", "-C", self.root, *args], capture_output=True, timeout=20)
        except Exception:
            return None
        if r.returncode != 0:
            return None
        return [x for x in r.stdout.split(b"\0") if x]

    def merge_heads(self):
        """None when no merge is stopped in this worktree; else the lines of MERGE_HEAD, as bytes. [] when git or the
        file cannot say: no path is then excused, and rename detection stays off."""
        try:
            r = subprocess.run(["git", "-C", self.root, "rev-parse", "--git-path", "MERGE_HEAD"],
                               capture_output=True, timeout=20)
            if r.returncode != 0:
                return []
            p = os.path.join(self.root, os.fsdecode(r.stdout).rstrip("\n"))
            if not os.path.isfile(p):
                return None
            with open(p, "rb") as f:
                return f.read().splitlines()
        except Exception:
            return []

    def merge_excused(self, heads, names):
        """The names (bytes) that git's merge of HEAD and the one commit in MERGE_HEAD gives exactly as staged (the same
        mode and object, or absent from both) and does not report conflicted; with any conflict, less the removals of paths
        that HEAD does not hold as every merge base does. Empty unless the root is the top level, MERGE_HEAD holds exactly
        one commit and git computes the merge: exit 0 (clean) or 1 (conflicts), with output that parses."""
        try:
            if not names or len(heads) != 1 or not OID.fullmatch(heads[0]):
                return set()
            if self.git_z("rev-parse", "--show-prefix") != [b"\n"]:  # below the top, handled paths would not match names
                return set()
            head = heads[0].decode()
            r = subprocess.run(["git", "-C", self.root, "merge-tree", "--write-tree", "-z", "HEAD", head],
                               capture_output=True, timeout=20)
            if r.returncode not in (0, 1):
                return set()
            # the tree id, then one record per conflicted file, then an empty record before the messages
            recs = r.stdout.split(b"\0")
            conflicted = set()
            for rec in recs[1:]:
                if rec == b"":
                    break
                m = CONFLICT.fullmatch(rec)
                if m is None:
                    return set()
                conflicted.add(m.group(1))
            else:
                return set()
            if not OID.fullmatch(recs[0]) or (r.returncode == 1) != bool(conflicted):
                return set()
            if any(b"~" in c for c in conflicted):  # a file moved aside: its own path looks untouched
                return set()
            # the index against git's merge tree; an unmerged path differs from it, so it is never equal
            diff = ("diff", "--name-only", "-z", "--no-renames", "--ignore-submodules=none")
            changed = self.git_z(*diff, "--cached", recs[0].decode(), "--")
            if changed is None:
                return set()
            changed = set(changed)
            excused = {n for n in names if n not in conflicted and n not in changed}
            if conflicted:
                removed = self.git_z(*diff, "--cached", "--diff-filter=D", "--")
                bases = self.git_z("merge-base", "--all", "HEAD", head)
                if removed is None or not bases:
                    return set()
                for base in bases[0].decode().split():
                    branch = self.git_z(*diff, base, "HEAD", "--")
                    if branch is None:
                        return set()
                    excused -= set(removed) & set(branch)
            return excused
        except Exception:
            return set()

    def covers(self, p):
        """The handled paths that the knowable operand p stands for: as named, and with every symlink followed."""
        full = os.path.join(self.root, os.path.expanduser(p))
        named = os.path.normpath(full)
        named = os.path.join(os.path.realpath(os.path.dirname(named)), os.path.basename(named))
        rels = (os.path.relpath(x, self.root) for x in (named, os.path.realpath(full)))
        return {os.fsencode(r) for r in rels if r != ".." and not r.startswith("../")}

    def staged(self, handled=frozenset()):
        """The paths staged to commit, decoded for the checks. While MERGE_HEAD exists, rename detection is off and the
        paths that git's own merge gives exactly as staged are left out (merge_excused), unless the command handles
        them: a handled path is the path, is above it or is under it."""
        heads = self.merge_heads()
        args = ["diff", "--cached", "--name-only", "-z"]
        if heads is not None:
            args.append("--no-renames")
        names = self.git_z(*args)
        if names is None:
            return []
        if heads is not None:
            excused = set() if EVERY in handled else self.merge_excused(heads, names)
            excused = {n for n in excused
                       if not any(n == h or n.startswith(h + b"/") or h.startswith(n + b"/") for h in handled)}
            names = [n for n in names if n not in excused]
        return [n.decode("utf-8", "surrogateescape") for n in names]

    def git_list(self, *args):
        try:
            r = subprocess.run(["git", "-C", self.root, *args, "-z"], capture_output=True, timeout=20)
        except Exception:
            return []
        if r.returncode != 0:
            return []
        return [x for x in r.stdout.decode("utf-8", "replace").split("\0") if x]


OPS = ["&>>", "<<<", "<<-", "&&", "||", ";;", "|&", "&>", ">>", ">|", ">&", "<&", "<>", "<<",
       ";", "|", "&", "(", ")", "<", ">"]
REDIR = re.compile(r"\d*(?:&>>|&>|<<<|<<-|<<|>>|>\||>&|<&|<>|>|<)")
WRITE_REDIR = {">", ">>", ">|", "&>", "&>>", "<>", ">&"}
PREFIX = {"sudo", "env", "command", "exec", "nohup", "builtin", "time", "!", "if", "then", "else",
          "elif", "do", "while", "until", "{"}


class Word:
    """A shell word: its text with quotes removed (expansions kept as written, so a `$` or a
    backquote in it marks it unknowable) and the command lists of its $( … ) and ` … `."""

    def __init__(self):
        self.text, self.quoted, self.subs = "", False, []


class Lexer:
    """A small shell lexer. Words come out as Word, unquoted operators as strings (a
    redirection carries its fd number, e.g. '2>&'), newlines as '\\n'. Quoting is kept
    visible, backslash-newline joins lines and heredoc bodies are skipped as data."""

    def __init__(self, s):
        self.s, self.i = s, 0

    def _match(self, j, open_, close):
        """Index after the bracket that closes the one opened just before j."""
        depth, s = 1, self.s
        while j < len(s) and depth:
            if s[j] == "\\":
                j += 1
            elif s[j] == open_:
                depth += 1
            elif s[j] == close:
                depth -= 1
            j += 1
        return j

    def _dollar(self, w):
        s, i = self.s, self.i
        if s.startswith("$((", i):
            self.i = self._match(i + 3, "(", ")") + 1
            w.text += s[i:self.i]
        elif s.startswith("$(", i):
            self.i = i + 2
            w.subs.append(self.tokens(close=True))
            w.text += s[i:self.i]
        elif s.startswith("${", i):
            self.i = self._match(i + 2, "{", "}")
            w.text += s[i:self.i]
        else:
            w.text += "$"
            self.i += 1

    def _backquote(self, w):
        s, j = self.s, self.i + 1
        while j < len(s) and s[j] != "`":
            j += 2 if s[j] == "\\" else 1
        w.subs.append(Lexer(s[self.i + 1:j].replace("\\`", "`")).tokens())
        w.text += s[self.i:j + 1]
        self.i = j + 1

    def _double(self, w):
        s = self.s
        self.i += 1
        while self.i < len(s) and s[self.i] != '"':
            c = s[self.i]
            if c == "\\" and self.i + 1 < len(s) and s[self.i + 1] in '$`"\\\n':
                if s[self.i + 1] != "\n":
                    w.text += s[self.i + 1]
                self.i += 2
            elif c == "$":
                self._dollar(w)
            elif c == "`":
                self._backquote(w)
            else:
                w.text += c
                self.i += 1
        self.i += 1

    def _body(self, delim, dash):
        s, j = self.s, self.i
        while j < len(s):
            k = s.find("\n", j)
            line = s[j:] if k < 0 else s[j:k]
            j = len(s) if k < 0 else k + 1
            if (line.lstrip("\t") if dash else line) == delim:
                break
        self.i = j

    def tokens(self, close=False):
        """Tokens up to the end, or with close, up to the ')' that ends a $( (consumed)."""
        s, out, pending, depth = self.s, [], [], 0
        word, delim = None, None

        def flush():
            nonlocal word, delim
            if word is not None:
                out.append(word)
                if delim is not None:
                    pending.append((word.text, delim))
                    delim = None
            word = None

        while self.i < len(s):
            c = s[self.i]
            if s.startswith("\\\n", self.i):
                self.i += 2
            elif c in " \t":
                flush()
                self.i += 1
            elif c == "#" and word is None:
                while self.i < len(s) and s[self.i] != "\n":
                    self.i += 1
            elif c == "\n":
                flush()
                out.append("\n")
                self.i += 1
                for d, dash in pending:
                    self._body(d, dash)
                pending = []
            elif c in "|&;()<>":
                fd = ""
                if c in "<>" and word is not None and not word.quoted and word.text.isdigit() and not word.subs:
                    fd, word = word.text, None
                flush()
                op = next(o for o in OPS if s.startswith(o, self.i))
                self.i += len(op)
                if op == "(":
                    depth += 1
                elif op == ")":
                    if depth == 0 and close:
                        return out
                    depth = max(depth - 1, 0)
                if op in ("<<", "<<-"):
                    delim = op == "<<-"
                out.append(fd + op)
            else:
                if word is None:
                    word = Word()
                if c == "'":
                    k = s.find("'", self.i + 1)
                    k = len(s) if k < 0 else k
                    word.text += s[self.i + 1:k]
                    word.quoted, self.i = True, k + 1
                elif c == '"':
                    word.quoted = True
                    self._double(word)
                elif c == "\\":
                    word.text += s[self.i + 1:self.i + 2]
                    word.quoted, self.i = True, self.i + 2
                elif c == "$":
                    self._dollar(word)
                elif c == "`":
                    self._backquote(word)
                else:
                    word.text += c
                    self.i += 1
        flush()
        return out


def strip_prefix(words):
    while words and (re.fullmatch(r"\w+=.*", words[0], re.S) or words[0] in PREFIX):
        words = words[1:]
    return words


def opts_split(args):
    return [a for a in args if not a.startswith("-")], [a for a in args if a.startswith("-")]


def bash_writes(words):
    """Repository-changing paths a simple command writes, by heuristic."""
    words = strip_prefix(words)
    if not words:
        return []
    c, a = os.path.basename(words[0]), words[1:]
    pos, opt = opts_split(a)
    if c == "tee":
        return pos
    tdir = []
    for j, x in enumerate(a):
        if x in ("-t", "--target-directory") and j + 1 < len(a):
            tdir = [a[j + 1]]
        elif x.startswith("--target-directory="):
            tdir = [x.split("=", 1)[1]]
    if tdir:
        pos = [x for x in pos if x not in tdir]
    if c in ("cp", "install", "ln", "mv") and tdir:
        return tdir + (pos if c == "mv" else [])
    if c in ("rm", "touch", "mkdir", "rmdir", "truncate", "mv", "unlink", "shred"):
        return pos
    if c in ("cp", "install", "ln"):
        return pos[-1:]
    if c == "sed" and any(o.startswith("-i") or o == "--in-place" or (o[:2] == "-" + o[1:2] and not o.startswith("--") and "i" in o[1:])
                          for o in opt):
        has_script = any(o in ("-e", "-f") or o.startswith(("--expression", "--file")) for o in opt)
        if has_script:
            # the argument after -e/-f is a script, not a path
            skip = {j + 1 for j, x in enumerate(a) if x in ("-e", "-f", "--expression", "--file")}
            return [x for j, x in enumerate(a) if not x.startswith("-") and j not in skip]
        return pos[1:]
    return []


def resolve(base, d):
    """Directory d taken from base (None: unknown); None when it cannot be known."""
    if re.search(r"[$`]", d) or d == "-":
        return None
    d = os.path.expanduser(d)
    if os.path.isabs(d):
        return os.path.normpath(d)
    return os.path.normpath(os.path.join(base, d)) if base else None


class Bash:
    """Walks one Bash call's tokens, tracking the working directory per subshell."""

    def __init__(self, role, repo):
        self.role, self.repo = role, repo
        self.pending = []  # paths a git add/rm earlier in this call will put in the index
        self.handled = set()  # what this call adds, removes, moves or names: never excused during a merge

    def run(self, toks, cwd):
        stack, cur, redirs, k = [], [], [], 0
        while k < len(toks):
            t = toks[k]
            if isinstance(t, Word):
                cur.append(t)
                k += 1
            elif REDIR.fullmatch(t):
                nxt = toks[k + 1] if k + 1 < len(toks) and isinstance(toks[k + 1], Word) else None
                if nxt is not None:
                    redirs.append((t.lstrip("0123456789"), nxt))
                k += 2 if nxt is not None else 1
            else:
                cwd = self.simple(cur, redirs, cwd)
                cur, redirs = [], []
                if t == "(":
                    stack.append(cwd)
                elif t == ")" and stack:
                    cwd = stack.pop()
                k += 1
        self.simple(cur, redirs, cwd)

    def handle(self, operand, path):
        """Record an operand (as written, and path: taken from its directory) as handled."""
        self.handled |= {EVERY} if UNKNOWABLE.search(operand) else self.repo.covers(path)

    def handle_listed(self, *args):
        """Record the paths git lists as handled; every path when it cannot say."""
        names = self.repo.git_z(*args, "-z")
        self.handled |= {EVERY} if names is None else {n.rstrip(b"/") for n in names}

    def handle_operands(self, rest, gdir, at):
        """Record the operands of git commit. A value letter takes the next word only when it ends its cluster
        (`-mfoom d` names d)."""
        value = False
        for j, x in enumerate(rest):
            if value:
                value = False
            elif x == "--":
                for y in rest[j + 1:]:
                    self.handle(y, at(y, gdir))
                break
            elif x.startswith("--"):
                value = x in ("--message", "--file", "--author", "--date", "--template", "--reuse-message",
                              "--reedit-message", "--fixup", "--squash", "--cleanup", "--trailer")
            elif x.startswith("-") and len(x) > 1:
                value = bool(re.fullmatch(r"-[^mFCctSu]*[mFCct]", x))
            else:
                self.handle(x, at(x, gdir))

    def handle_index(self, sub, rest, gdir, at):
        """Record what git add, stage, rm or mv handles."""
        end = rest.index("--") if "--" in rest else len(rest)
        opts = [x for x in rest[:end] if x.startswith("-")]
        ops = [x for x in rest[:end] if not x.startswith("-")] + rest[end + 1:]
        if not all(PLAIN_OPT.fullmatch(x) for x in opts):
            self.handled.add(EVERY)
        if sub in ("add", "stage") and ("." in ops or any(
                x in ("--all", "--update") or re.fullmatch(r"-\w*[Au]\w*", x) for x in opts)):
            if any(x.startswith("--chmod") or x == "--force" or re.fullmatch(r"-\w*f\w*", x) for x in opts):
                self.handled.add(EVERY)
            self.handle_listed("ls-files", "-m", "-o", "--exclude-standard")
            ops = [x for x in ops if x != "."]
        for x in ops:
            self.handle(x, at(x, gdir))

    def simple(self, words, redirs, cwd):
        """Judge one simple command; return the working directory after it."""
        role, repo = self.role, self.repo
        for w in words + [x for _, x in redirs]:
            for sub in w.subs:
                self.run(sub, cwd)

        def at(p, base=cwd):
            if os.path.isabs(p) or p.startswith(("~", "$", "`")):
                return p
            return os.path.join(base, p) if base else "$unknown/" + p

        for op, w in redirs:
            p = w.text
            if op not in WRITE_REDIR or p.startswith("/dev/") or (op == ">&" and re.fullmatch(r"\d*-?", p)):
                continue
            repo.check(role, at(p), False)
        texts = [w.text for w in words]
        for p in bash_writes(texts):
            repo.check(role, at(p), False, True)
        w = strip_prefix(texts)
        if w and w[0] in ("cd", "pushd", "popd"):
            args = [x for x in w[1:] if not x.startswith("-") or x == "-"]
            if w[0] == "popd" or not args:
                return None
            return resolve(cwd, args[0])
        if len(w) < 2 or os.path.basename(w[0]) != "git":
            return cwd
        i, gdir = 1, cwd
        while i < len(w) and w[i].startswith("-"):
            if w[i] == "-C" and i + 1 < len(w):
                gdir = resolve(gdir, w[i + 1]) if w[i + 1] else gdir
                i += 2
            else:
                i += 2 if w[i] in ("-c", "--git-dir", "--work-tree", "--namespace") else 1
        sub = w[i] if i < len(w) else ""
        rest = w[i + 1:]
        if gdir is None and sub in ("add", "stage", "rm", "mv"):
            self.handled.add(EVERY)
        if gdir is None or repo.rel(gdir) is None:
            return cwd  # another repository (or one that cannot be known): not judged
        if role == "reviewer":
            if sub == "stash" and [x for x in rest if not x.startswith("-")][:1] in (["list"], ["show"]):
                return cwd
            if sub in REVIEWER_GIT or (sub in ("checkout", "switch") and any(
                    x in ("-b", "-B", "-c", "-C") for x in rest)):
                raise Block(f"the reviewer role is read-only: 'git {sub}' changes the repository")
            return cwd
        if sub in ("add", "stage", "rm", "mv"):
            self.handle_index(sub, rest, gdir, at)
        if sub in ("add", "rm"):
            ops = [x for x in rest if not x.startswith("-")]
            if sub == "add" and (any(x in ("-A", "--all", "-u", "--update") for x in rest) or "." in ops):
                self.pending += repo.git_list("ls-files", "-m", "-o", "--exclude-standard")
                ops = [x for x in ops if x != "."]
            self.pending += [at(x, gdir) for x in ops]
        elif sub == "commit":
            extra = list(self.pending)
            if any(x in ("-a", "--all") or (re.fullmatch(r"-[a-zA-Z]+", x) and "a" in x[1:]) for x in rest):
                extra += repo.git_list("diff", "--name-only")
                self.handle_listed("diff", "--name-only", "--no-renames")
            elif any(x.startswith("--al") or re.match(r"-[^-mFCctSu]*a", x) for x in rest):  # also -am"a message"
                self.handle_listed("diff", "--name-only", "--no-renames")
            j = 0
            while j < len(rest):
                x = rest[j]
                if x == "--":
                    extra += [at(y, gdir) for y in rest[j + 1:]]
                    break
                if x.startswith("--"):
                    if x.startswith(("--pat", "--int")):  # --patch, --pathspec-from-file, --interactive
                        self.handled.add(EVERY)
                    j += 2 if x in ("--message", "--file", "--author", "--date", "--template",
                                    "--reuse-message", "--reedit-message", "--fixup", "--squash", "--cleanup") else 1
                elif x.startswith("-") and len(x) > 1:
                    # a short option cluster ending in m, F, C or c takes the next word
                    if re.match(r"-[^mFCctSu]*p", x):
                        self.handled.add(EVERY)
                    j += 2 if x[-1] in "mFCc" else 1
                else:
                    extra.append(at(x, gdir))
                    j += 1
            self.handle_operands(rest, gdir, at)
            for rel in repo.staged(self.handled) + extra:
                try:
                    repo.check(role, os.path.join(repo.root, rel), True, True)
                except Block as b:
                    raise Block(f"git commit would commit a path this role may not write: {b}")
        return cwd


def decide(role, repo, kind, paths, command):
    if kind == "write":
        if role == "reviewer":
            raise Block("the reviewer role is read-only: it may not write")
        for p in paths:
            repo.check(role, p, True)
    elif kind == "shell":
        Bash(role, repo).run(Lexer(command or "").tokens(), repo.root)


def check(role, kind, root=None, paths=(), command=""):
    """None when the role may do this, else the reason it may not."""
    if role not in ("tester", "implementer", "reviewer", "orchestrator"):
        return None
    try:
        decide(role, Repo(root or os.getcwd()), kind, list(paths), command)
    except Block as b:
        return str(b)
    return None


def main(argv=None):
    ap = argparse.ArgumentParser(prog="guard.py")
    ap.add_argument("--role", required=True, help="tester, implementer, reviewer or orchestrator")
    ap.add_argument("--kind", required=True, choices=["write", "shell"])
    ap.add_argument("--root")
    ap.add_argument("--path", action="append", default=[])
    ap.add_argument("--command", default="")
    a = ap.parse_args(argv)
    try:
        reason = check(a.role, a.kind, a.root, a.path, a.command)
    except Exception as e:  # a bug here must not block unrelated work
        print(f"noodlebot role guard: ignored internal error: {e!r}", file=sys.stderr)
        return 0
    if reason is not None:
        print(f"noodlebot role guard: {reason}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
