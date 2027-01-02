#!/usr/bin/env python3
"""Run a command on a disposable copy of a git worktree's candidate (S64).

  python3 -I -B <this dir>/run-in-copy.py -- <command> [args...]    (run from a folder of a git worktree)

The copy holds the worktree's HEAD, its branch and history, its local branches, its origin remote-tracking refs, its
index and its working files: the tracked ones and the untracked ones that are not ignored. Ignored files are not
copied. The command runs unchanged in the matching folder of the copy; its stdin, stdout, stderr and exit status pass
through, and a command ended by a signal exits 128 plus the signal's number. Before the command runs, stderr names HEAD
and the tree of the copied working files. The scratch folder under TMPDIR is removed after success, failure and
termination; a folder that cannot be removed is named on stderr.

It refuses, exiting 125 with a `run-in-copy: error:` line and running nothing, when there is no command, the folder is
not in a worktree, an argument names a path in the worktree or in its git folder, alone or inside a longer text such as
a shell string or a path list, or the scratch folder or the copy cannot be made.
"""
import errno
import os
import re
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tempfile

REFUSED = 125
GITLINK = b"160000"
GRACE_SECONDS = 5
# Variables that point git at a repository. Passed on, they would send the command's git to the source worktree.
REPO_VARS = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY",
             "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE")
STOP_SIGNALS = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)
CHILDREN = []  # the commands started; the cleanup ends them


class Refused(Exception):
    """The helper refuses: it exits 125 and the command does not run."""


class Stopped(Exception):
    """A stop signal arrived: the cleanup runs and the helper exits 128 plus the signal's number."""

    def __init__(self, signum):
        super().__init__(signum)
        self.signum = signum


def _on_stop(signum, _frame):
    raise Stopped(signum)


def _ignore_stops():
    for signum in STOP_SIGNALS:
        signal.signal(signum, signal.SIG_IGN)


def _git(folder, env, args, stdin=None):
    """Run git in folder. Its stdin is empty unless given, so the helper never reads the command's input."""
    kwargs = {"input": stdin} if stdin is not None else {"stdin": subprocess.DEVNULL}
    try:
        return subprocess.run(["git", "-C", folder, *args], env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, **kwargs)
    except OSError as err:
        raise Refused(f"cannot run git: {err.strerror or err}") from err


def git(folder, env, *args, stdin=None):
    """The stdout of a git command that must succeed."""
    done = _git(folder, env, args, stdin)
    if done.returncode != 0:
        detail = os.fsdecode(done.stderr).strip().splitlines()
        raise Refused(f"git {args[0]} failed: {detail[-1] if detail else 'no message'}")
    return done.stdout


def text(data):
    return os.fsdecode(data).rstrip("\n")


def lines(items):
    return b"".join(item + b"\n" for item in items)


def inside(path, root):
    return path == root or path.startswith(root.rstrip(os.sep) + os.sep)


def copy_entry(source, copy, rel, gitlinks, protected):
    """Copy one tracked or untracked path of the source. A tracked path the worktree no longer has is skipped. A link
    that resolves into a protected path would let a write in the copy reach the source, so it is refused."""
    # The index can still list children of a directory replaced by a file or link.
    parent = source
    for part in rel.split(os.sep)[:-1]:
        parent = os.path.join(parent, part)
        try:
            if not stat.S_ISDIR(os.lstat(parent).st_mode):
                return
        except FileNotFoundError:
            return
    src = os.path.join(source, rel)
    dst = os.path.join(copy, rel)
    try:
        mode = os.lstat(src).st_mode
    except FileNotFoundError:
        return
    except OSError as err:
        raise Refused(f"cannot copy {rel}: {err.strerror or err}") from err
    try:
        if stat.S_ISDIR(mode):
            if rel in gitlinks:
                if os.listdir(src):
                    raise Refused(f"cannot copy populated gitlink {rel}")
                os.makedirs(dst, exist_ok=True)
            return
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if stat.S_ISLNK(mode):
            target = os.readlink(src)
            # Resolved where the copy will hold the link: a relative target stays in the copy.
            reach = os.path.realpath(os.path.join(os.path.dirname(dst), target))
            if any(inside(reach, root) for root in protected):
                raise Refused(f"cannot copy {rel}: its link names a path in the source worktree or its git folder")
            os.symlink(target, dst)
        elif stat.S_ISREG(mode):
            with open(src, "rb") as reader, open(dst, "xb") as writer:
                shutil.copyfileobj(reader, writer)
            shutil.copystat(src, dst, follow_symlinks=False)
        else:
            raise Refused(f"cannot copy {rel}: it is neither a file nor a link")
    except OSError as err:
        raise Refused(f"cannot copy {rel}: {err.strerror or err}") from err


def check_argument(arg, folder, protected):
    """Check the whole argument and paths attached to options or assignments."""
    paths = [arg]
    if "=" in arg:
        paths.append(arg.partition("=")[2])
    if arg.startswith("-") and arg[1:2].isalpha() and arg[2:3] == os.sep:
        paths.append(arg[2:])
    for path in paths:
        target = os.path.realpath(os.path.join(folder, path))
        if any(inside(target, root) for root in protected):
            raise Refused(f"argument {arg!r} names a path in the source worktree or its git folder")


def caller_top(source, top):
    """The worktree's top as the caller's shell names it, which differs from top when a link leads there."""
    seen = os.environ.get("PWD", "")
    if not os.path.isabs(seen) or os.path.realpath(seen) != os.path.realpath(source):
        return top
    while seen != top and inside(os.path.realpath(os.path.dirname(seen)), top):
        seen = os.path.dirname(seen)
    return seen


def check_text(arg, roots):
    """Refuse a source path anywhere in the argument: in a shell string, a path list or a value. It must start where a
    path can (not inside another path, but right after a short option) and end where its name does, so that a sibling
    such as <root>-other is allowed."""
    for root in roots:
        name = re.escape(root).replace(os.sep, os.sep + "+")
        if re.search(r"(?:^|[^\w.~}/-])(?:-\w+)?" + name + r"(?![\w.@+~-])", arg):
            raise Refused(f"argument {arg!r} names a path in the source worktree or its git folder")


def copy_filters(top, copy, env, common):
    """Keep repository filters in config order. Git already inherits system and global filters."""
    settings = _git(top, env, ("config", "-z", "--show-scope", "--get-regexp", r"^filter\."))
    if settings.returncode == 1:
        return
    if settings.returncode:
        raise Refused("cannot read git filters")
    fields = os.fsdecode(settings.stdout).split("\0")
    for scope, entry in zip(fields[::2], fields[1::2]):
        if scope not in ("local", "worktree"):
            continue
        name, separator, value = entry.partition("\n")
        if not separator:
            value = "true"
        protected = (top, common)
        if any(root in value for root in protected):
            raise Refused(f"{name} names a source path")
        try:
            for word in shlex.split(value):
                check_argument(word, copy, protected)
        except (ValueError, Refused) as err:
            raise Refused(f"cannot safely copy {name}") from err
        git(copy, env, "config", "--local", "--add", name, value)


def copy_settings(top, copy, env):
    """Keep worktree interpretation settings. Snapshot external rules beside the copied index."""
    for key in ("fileMode", "autocrlf", "eol", "symlinks", "ignorecase", "precomposeunicode", "safecrlf",
                "excludesFile", "attributesFile"):
        name = "core." + key
        options = ["--path"] if key.endswith("File") else []
        setting = _git(top, env, ("config", "-z", *options, "--get", name))
        if setting.returncode == 1:
            continue
        if setting.returncode:
            raise Refused(f"cannot read {name}")
        value = os.fsdecode(setting.stdout[:-1])
        if options:
            path = os.path.join(top, value)
            value = os.path.join(copy, ".git", key)
            if os.path.isfile(path):
                shutil.copyfile(path, value)
        git(copy, env, "config", "--local", name, value)


def make_copy(source, top, env, common, copy):
    """Fill the new folder copy with a repository of the source worktree's candidate. Returns HEAD, the branch (or
    "a detached HEAD") and the tree of the working files. Paths are listed from top, whatever the working folder."""
    probe = _git(source, env, ("rev-parse", "--verify", "--quiet", "HEAD"))
    if probe.returncode != 0:
        raise Refused("the worktree has no commit")
    head = text(probe.stdout)
    named = _git(source, env, ("symbolic-ref", "--quiet", "HEAD"))
    ref = text(named.stdout) if named.returncode == 0 else ""
    index = text(git(source, env, "rev-parse", "--path-format=absolute", "--git-path", "index"))
    os.mkdir(copy)
    git(copy, env, "init", "-q")
    # HEAD names no branch until it is set below, so the fetch may write every branch of the source. A shallow source
    # passes its boundary on; without --update-shallow git would skip the refs that reach it.
    git(copy, env, "symbolic-ref", "HEAD", "refs/run-in-copy/unborn")
    git(copy, env, "fetch", "-q", "--no-tags", "--update-shallow", top, "+refs/*:refs/*", head)
    if ref:
        git(copy, env, "symbolic-ref", "HEAD", ref)
        label = ref.removeprefix("refs/heads/")
    else:
        git(copy, env, "update-ref", "--no-deref", "HEAD", head)
        label = "a detached HEAD"
    if text(git(copy, env, "rev-parse", "--verify", "HEAD^{commit}")) != head:
        raise Refused("the copy's HEAD is not the worktree's")
    copy_settings(top, copy, env)
    copy_index = os.path.join(copy, ".git", "index")
    if os.path.isfile(index):
        shutil.copyfile(index, copy_index)
    for name in ("exclude", "attributes"):
        rules = os.path.join(common, "info", name)
        if os.path.isfile(rules):
            shutil.copyfile(rules, os.path.join(copy, ".git", "info", name))
    tracked, gitlinks, shas = set(), set(), set()
    for record in git(top, env, "ls-files", "-s", "-z").split(b"\0"):
        if record:
            meta, _, path = record.partition(b"\t")
            mode, sha, _stage = meta.split(b" ")
            tracked.add(os.fsdecode(path))
            if mode == GITLINK:
                gitlinks.add(os.fsdecode(path))
            else:
                shas.add(sha)
    untracked = git(top, env, "ls-files", "-z", "--others", "--exclude-standard")
    # Git lists an embedded repository as a single directory, without its contents.
    if any(path.endswith(b"/") for path in untracked.split(b"\0")):
        raise Refused("cannot copy an untracked nested repository")
    for rel in sorted(tracked | {os.fsdecode(path) for path in untracked.split(b"\0") if path}):
        copy_entry(top, copy, rel, gitlinks, (top, common))
    copy_filters(top, copy, env, common)
    # Blobs the index names that no ref reaches (staged content) are not in the fetch: copy them too.
    if shas:
        listing = git(copy, env, "cat-file", "--batch-check", stdin=lines(sorted(shas)))
        missing = [row.split(b" ")[0] for row in listing.splitlines() if row.endswith(b" missing")]
        if missing:
            pack = git(top, env, "pack-objects", "-q", "--stdout", stdin=lines(missing))
            git(copy, env, "unpack-objects", "-q", stdin=pack)
    # The tree of the working files, from a copy of the copied index that lives beside the copy, not in it.
    tree_index = copy + ".index"
    if os.path.isfile(copy_index):
        shutil.copyfile(copy_index, tree_index)
    tree_env = dict(env, GIT_INDEX_FILE=tree_index)
    git(copy, tree_env, "add", "-A")
    return head, label, text(git(copy, tree_env, "write-tree"))


def signal_group(pid, signum):
    try:
        os.killpg(pid, signum)
    except ProcessLookupError:
        pass


def end_group(proc):
    """End the command and what it left in its group: TERM, a grace period for the command, then KILL."""
    signal_group(proc.pid, signal.SIGTERM)
    try:
        proc.wait(timeout=GRACE_SECONDS)
    except subprocess.TimeoutExpired:
        pass
    signal_group(proc.pid, signal.SIGKILL)
    proc.wait()


def run(command, folder, env):
    """Run the command in a group of its own, so that a stop reaches all of it. Returns its exit status."""
    try:
        proc = subprocess.Popen(command, cwd=folder, env=env, start_new_session=True)
    except OSError as err:
        sys.stderr.write(f"run-in-copy: error: cannot run {command[0]}: {err.strerror or err}\n")
        return 127 if err.errno == errno.ENOENT else 126
    CHILDREN.append(proc)
    code = proc.wait()
    return 128 - code if code < 0 else code


def make_writable(path):
    """Give the owner rights on a folder of the scratch folder: a command may have made it read-only."""
    try:
        os.chmod(path, stat.S_IMODE(os.lstat(path).st_mode) | stat.S_IRWXU)
    except OSError:
        pass


def remove(scratch):
    """Remove the scratch folder and everything in it. A folder that cannot be removed is named on stderr."""
    try:
        make_writable(scratch)
        for root, folders, _files in os.walk(scratch):
            for name in folders:
                path = os.path.join(root, name)
                if not os.path.islink(path):
                    make_writable(path)
        shutil.rmtree(scratch)
    except OSError as err:
        where = getattr(err, "filename", None) or scratch
        sys.stderr.write(f"run-in-copy: warning: could not remove {where}: {err.strerror or err}\n")


def main(argv):
    for signum in STOP_SIGNALS:
        signal.signal(signum, _on_stop)
    scratch = None
    try:
        if len(argv) < 2 or argv[0] != "--":
            raise Refused("no command given; usage: run-in-copy.py -- <command> [args...]")
        command = argv[1:]
        env = {name: value for name, value in os.environ.items() if name not in REPO_VARS}
        try:
            source = os.getcwd()
        except OSError as err:
            raise Refused(f"cannot read the working folder: {err.strerror}") from err
        inside_worktree = _git(source, env, ("rev-parse", "--is-inside-work-tree"))
        if inside_worktree.returncode != 0 or inside_worktree.stdout.strip() != b"true":
            raise Refused(f"{source} is not in a git worktree")
        top = os.path.realpath(text(git(source, env, "rev-parse", "--show-toplevel")))
        common = os.path.realpath(text(git(source, env, "rev-parse", "--path-format=absolute", "--git-common-dir")))
        prefix = text(git(source, env, "rev-parse", "--show-prefix"))
        protected = (top, common)
        for arg in command:
            check_text(arg, {*protected, caller_top(source, top)})
        base = os.environ.get("TMPDIR") or tempfile.gettempdir()
        try:
            scratch = os.path.realpath(tempfile.mkdtemp(prefix="run-in-copy.", dir=base))
        except OSError as err:
            raise Refused(f"cannot make a scratch folder in {base}: {err.strerror or err}") from err
        if any(inside(scratch, root) for root in protected):
            raise Refused(f"the scratch folder {scratch} lies in the source worktree")
        copy = os.path.join(scratch, "copy")
        try:
            head, label, tree = make_copy(source, top, env, common, copy)
            folder = os.path.join(copy, prefix)
            os.makedirs(folder, exist_ok=True)
        except OSError as err:
            raise Refused(f"cannot make the copy: {err.strerror or err}") from err
        # Resolved in the copy, where the command runs, so that a link the copy carries counts where it points.
        for arg in command:
            check_argument(arg, folder, protected)
        # The command's shell must not reach the source through its old folder (cd -).
        env["PWD"] = env["OLDPWD"] = folder
        sys.stderr.write(f"run-in-copy: HEAD {head} on {label}; working tree {tree}; command in {folder}\n")
        sys.stderr.flush()
        return run(command, folder, env)
    except Refused as refusal:
        sys.stderr.write(f"run-in-copy: error: {refusal}\n")
        return REFUSED
    except Stopped as stopped:
        return 128 + stopped.signum
    finally:
        _ignore_stops()
        for proc in CHILDREN:
            end_group(proc)
        if scratch is not None:
            remove(scratch)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
