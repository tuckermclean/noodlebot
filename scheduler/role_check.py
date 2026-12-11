#!/usr/bin/env python3
"""The result check of a role session (S36): the snapshot of a worktree taken before a request's first role session,
the check of a role session's result against its guard role, and the putting back of the worktree to the snapshot.
Standard library only; the repository is read and written through git.

  role_check.py snapshot --worktree WT --dir SNAP
                                  records WT in SNAP (made if absent): HEAD and the branch, the index's tree, the tree
                                  of the non-ignored working files (tracked and untracked, through a temporary index, so
                                  the session's index is untouched), the ignored files with their sizes and mtimes, the
                                  folders, and a copy of .noodlebot/roles.yaml when there is one. `complete` is written
                                  last. A SNAP that already holds `complete` is kept as it is, so a sideways restart is
                                  checked against the first snapshot; exit 0.
  role_check.py check --worktree WT --dir SNAP --role ROLE [--guard FILE]
                                  ROLE is tester, implementer or reviewer. Every path changed since the snapshot (in the
                                  working files, the index or the ignored files: committed, staged, untracked, deleted,
                                  renamed or ignored) is judged by guard.py's write check for ROLE, with the globs of the
                                  snapshot's .noodlebot/roles.yaml, never the session's copy. For the reviewer any change
                                  fails, and so does a moved HEAD, a changed branch or a changed index. Exit 0 passes;
                                  exit 2 fails with guard.py's reason on stderr, one line, for the first offending path.
                                  --guard defaults to plugin/hooks/guard.py beside this folder's parent. The guard is read
                                  only when there is a change to judge: with none (for the reviewer, HEAD, the branch and
                                  the index as they were too) the check passes without it.
  role_check.py restore --worktree WT --dir SNAP
                                  puts HEAD and the branch back to the snapshot, then the non-ignored working files and
                                  the index, and removes the files the session created, ignored ones too, and the folders
                                  they leave empty. A changed ignored file that existed is not restored. Exit 0.

Any other failure exits 1 with one line on stderr (a SNAP that is not complete, a git call that fails, a guard that
cannot be loaded). A usage error exits 2 (argparse). A caller takes every exit but 0 as a failed check.
Run it as python3 -I role_check.py.
"""
import argparse
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile

COMPLETE = "complete"
RECORD = "record.json"
ROLES = ("tester", "implementer", "reviewer")
GUARD = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "plugin", "hooks", "guard.py")
GIT_LOCATION = ("GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_DIR", "GIT_INDEX_FILE",
                "GIT_OBJECT_DIRECTORY", "GIT_WORK_TREE")
TIMEOUT = 300


class Failure(Exception):
    """A check or a restore that cannot be made (exit 1)."""


def git(wt, *args, index=None, codes=(0,)):
    """Standard output of git in wt (bytes). The caller's repository location variables are not passed on; index is
    the index file to use instead of the worktree's; a return code outside codes is a Failure."""
    env = {k: v for k, v in os.environ.items() if k not in GIT_LOCATION}
    if index is not None:
        env["GIT_INDEX_FILE"] = index
    try:
        r = subprocess.run(["git", "-C", wt, *args], env=env, capture_output=True, timeout=TIMEOUT)
    except (OSError, subprocess.SubprocessError) as e:
        raise Failure(f"git {args[0]}: {e}")
    if r.returncode not in codes:
        raise Failure(f"git {args[0]} failed: {r.stderr.decode('utf-8', 'replace')}")
    return r.stdout


def names(data):
    """The names in git's NUL-separated output."""
    return [x for x in data.decode("utf-8", "surrogateescape").split("\0") if x]


def word(data):
    return data.decode("utf-8", "surrogateescape").strip()


def write_atomic(path, data):
    with open(path + ".tmp", "wb") as f:
        f.write(data)
    os.replace(path + ".tmp", path)


def worktree_tree(wt, index):
    """The tree of the non-ignored working files (tracked and untracked), built through the temporary index file."""
    git(wt, "add", "-A", index=index)
    return word(git(wt, "write-tree", index=index))


def ignored_files(wt):
    """The untracked ignored files with their sizes and mtimes: {name: [size, mtime_ns]}."""
    found = {}
    for name in names(git(wt, "ls-files", "-o", "-i", "--exclude-standard", "-z")):
        try:
            st = os.lstat(os.path.join(wt, name))
        except OSError:
            continue  # gone since git listed it
        found[name] = [st.st_size, st.st_mtime_ns]
    return found


def folders(wt):
    """Every folder of the worktree, git's own folder apart."""
    found = []
    for root, dirs, _files in os.walk(wt):
        dirs[:] = [d for d in dirs if d != ".git"]
        found += [os.path.relpath(os.path.join(root, d), wt) for d in dirs]
    return sorted(found)


def state(wt, tmp):
    """The worktree as it is now: HEAD, the branch, the index's tree, the working files' tree and the ignored files."""
    return {
        "head": word(git(wt, "rev-parse", "--verify", "HEAD")),
        "branch": word(git(wt, "symbolic-ref", "-q", "HEAD", codes=(0, 1))),
        "index": word(git(wt, "write-tree")),
        "tree": worktree_tree(wt, os.path.join(tmp, "index")),
        "ignored": ignored_files(wt),
    }


def load(d):
    """The record of the snapshot in d, which must be complete."""
    if not os.path.isfile(os.path.join(d, COMPLETE)):
        raise Failure(f"no complete snapshot in {d}")
    with open(os.path.join(d, RECORD), encoding="ascii") as f:
        return json.load(f)


def save_roles(wt, d):
    """Copies the worktree's .noodlebot/roles.yaml into the snapshot folder d; True when the worktree has one."""
    src, dst = os.path.join(wt, ".noodlebot", "roles.yaml"), os.path.join(d, "roles.yaml")
    if os.path.isfile(src):
        with open(src, "rb") as f:
            write_atomic(dst, f.read())
        return True
    if os.path.lexists(dst):
        os.unlink(dst)
    return False


def snapshot(wt, d):
    """Records the worktree in d, unless d is complete already."""
    os.makedirs(d, exist_ok=True)
    if os.path.isfile(os.path.join(d, COMPLETE)):
        return
    with tempfile.TemporaryDirectory(dir=d) as tmp:
        rec = state(wt, tmp)
    rec["folders"] = folders(wt)
    rec["roles"] = save_roles(wt, d)
    write_atomic(os.path.join(d, RECORD), json.dumps(rec, sort_keys=True).encode("ascii"))
    write_atomic(os.path.join(d, COMPLETE), b"complete\n")


def load_guard(path):
    """guard.py loaded from its file. Loading it writes no bytecode into the plugin folder it lives in."""
    spec = importlib.util.spec_from_file_location("role_guard", path)
    if spec is None:
        raise Failure(f"cannot load the role guard {path}")
    module = importlib.util.module_from_spec(spec)
    saved, sys.dont_write_bytecode = sys.dont_write_bytecode, True
    try:
        spec.loader.exec_module(module)
    finally:
        sys.dont_write_bytecode = saved
    return module


def changed_paths(wt, rec, now):
    """Every path changed since the snapshot: in the working files, in the index, among the ignored files."""
    out = set()
    for key in ("tree", "index"):
        if rec[key] != now[key]:
            out.update(names(git(wt, "diff-tree", "-r", "--no-renames", "--name-only", "-z", rec[key], now[key])))
    out.update(p for p, sig in now["ignored"].items() if rec["ignored"].get(p) != sig)
    out.update(p for p in rec["ignored"] if p not in now["ignored"])
    return out


def reviewer_refusal(guard, root, changed):
    """guard.py's reason for a reviewer's change: the reviewer writes nothing in the repository."""
    try:
        guard.Repo(root).check("reviewer", "./" + (changed[0] if changed else "."), True)
    except guard.Block as b:
        return str(b)
    raise Failure("the role guard did not refuse the reviewer's change")


def check(wt, d, role, guard_file):
    """None when the session's changes are the role's to make, else the reason for the first path it may not write. The guard
    is read only for a change to judge: a worktree that did not change since the snapshot passes without it (for the reviewer,
    HEAD, the branch and the index as they were too), so a guard that cannot be loaded fails only a check with a change."""
    rec = load(d)
    with tempfile.TemporaryDirectory(dir=d) as tmp:
        now = state(wt, tmp)
        changed = sorted(changed_paths(wt, rec, now))
        moved = any(now[k] != rec[k] for k in ("head", "branch", "index"))
        if not changed and not (role == "reviewer" and moved):
            return None
        guard = load_guard(guard_file)
        # a folder holding only the snapshot's roles.yaml, so the guard judges by the snapshot's globs
        root = os.path.join(tmp, "root")
        os.mkdir(root)
        if rec["roles"]:
            os.mkdir(os.path.join(root, ".noodlebot"))
            shutil.copyfile(os.path.join(d, "roles.yaml"), os.path.join(root, ".noodlebot", "roles.yaml"))
        if role == "reviewer":
            return reviewer_refusal(guard, root, changed)
        return guard.check(role, "write", root, ["./" + p for p in changed])


def safe_parts(rel):
    parts = rel.split("/")
    if not rel or any(x in ("", ".", "..", ".git") for x in parts):
        raise Failure(f"refusing to touch {rel!r}")
    return parts


def remove_file(wt, rel, kept):
    """Removes the file rel from the worktree, then the folders it leaves empty, except the snapshot's (kept)."""
    parts = safe_parts(rel)
    for k in range(1, len(parts)):
        if os.path.islink(os.path.join(wt, *parts[:k])):
            raise Failure(f"cannot restore {rel}: a symbolic link stands in its folder")
    full = os.path.join(wt, *parts)
    if os.path.isdir(full) and not os.path.islink(full):
        return  # a folder took the file's place; the files in it are listed on their own
    if os.path.lexists(full):
        os.unlink(full)
    for k in range(len(parts) - 1, 0, -1):
        sub = "/".join(parts[:k])
        if sub in kept:
            break
        try:
            os.rmdir(os.path.join(wt, sub))
        except OSError:
            break  # not empty, or not there


def restore(wt, d):
    """Puts the worktree back to the snapshot in d: HEAD and the branch, the non-ignored working files, the index."""
    rec = load(d)
    with tempfile.TemporaryDirectory(dir=d) as tmp:
        index = os.path.join(tmp, "index")
        present = set(names(git(wt, "ls-files", "-z"))) | set(names(git(wt, "ls-files", "-o", "-z")))
        keep = set(names(git(wt, "ls-tree", "-r", "-z", "--name-only", rec["tree"]))) | set(rec["ignored"])
        if rec["branch"]:
            git(wt, "symbolic-ref", "HEAD", rec["branch"])
            git(wt, "update-ref", rec["branch"], rec["head"])
        else:
            git(wt, "update-ref", "--no-deref", "HEAD", rec["head"])
        for rel in sorted(present - keep):
            remove_file(wt, rel, set(rec["folders"]))
        git(wt, "read-tree", rec["tree"], index=index)
        git(wt, "checkout-index", "-a", "-f", index=index)
        git(wt, "read-tree", rec["index"])  # the index last


def main(argv=None):
    ap = argparse.ArgumentParser(prog="role_check.py", description="The result check of a role session (S36).")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("snapshot", "check", "restore"):
        p = sub.add_parser(name)
        p.add_argument("--worktree", required=True)
        p.add_argument("--dir", required=True)
        if name == "check":
            p.add_argument("--role", required=True, choices=ROLES)
            p.add_argument("--guard", default=GUARD)
    a = ap.parse_args(argv)
    try:
        if a.cmd == "snapshot":
            snapshot(a.worktree, a.dir)
        elif a.cmd == "restore":
            restore(a.worktree, a.dir)
        else:
            reason = check(a.worktree, a.dir, a.role, a.guard)
            if reason is not None:
                print(reason.replace("\r", " ").replace("\n", " "), file=sys.stderr)
                return 2
    except Exception as e:  # not a pass, whatever the failure was
        print("role_check: " + " ".join(str(e).split()), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
