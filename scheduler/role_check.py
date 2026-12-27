#!/usr/bin/env python3
"""The result check of a role session (S36): the snapshot of a worktree taken before a request's first role session,
the check of a role session's result against its guard role, and the putting back of the worktree to the snapshot.
Standard library only; the repository is read and written through git, every command with the options of GIT_SAFE and with
neither the user's nor the system's git configuration (GIT_CONFIG_GLOBAL, GIT_CONFIG_NOSYSTEM: a filter there never runs).

  role_check.py snapshot --worktree WT --dir SNAP
                                  records WT in SNAP (made if absent): HEAD and the branch, the index's tree, the tree
                                  of the working files (tracked and untracked, the ignored tracked ones included: through
                                  a temporary index seeded from the index's tree: the session's index gets no working file),
                                  the untracked ignored files with sizes, mtimes and (for regular node notes) bytes,
                                  the folders, the nested .git
                                  entries (every .git below the root, the root's own apart: a folder's mode, a file's or a
                                  link's content), a copy of .noodlebot/roles.yaml when there is one, and the git
                                  configuration and hooks (config, config.worktree, hooks, info, commondir and gitdir of the
                                  common git directory and of the worktree's own one, when that is another folder): a copy
                                  of each in SNAP and a digest of each (config and config.worktree by their entries, without
                                  the branch.* ones). `complete` is written last. A SNAP that already holds `complete` is kept
                                  as it is, so a sideways restart is checked against the first snapshot; exit 0.
  role_check.py check --worktree WT --dir SNAP --role ROLE [--guard FILE]
                                  ROLE is tester, implementer or reviewer. The git configuration, hooks, commondir and gitdir
                                  are compared before any git command runs, in the snapshot's git directories (no git command
                                  names them first): a change is a violation (the reviewer's own reason for the reviewer).
                                  Every path changed since the snapshot (in the commits since the snapshot's HEAD, the working
                                  files, the index or the ignored files: committed, staged, untracked, deleted, renamed or
                                  ignored; and a nested .git that is new or changed, as <dir>/.git) is judged by guard.py's
                                  write check for ROLE, with the globs of the snapshot's .noodlebot/roles.yaml, never the
                                  session's copy. A nested .git is refused for every role, whatever the guard says (S36 F2:
                                  no role makes a repository). For the reviewer any change fails, and so does a moved HEAD,
                                  a changed branch or a changed index. Exit 0 passes; exit 2 fails with the reason on stderr,
                                  one line, for the first offending path, or with "the result check could not run" when the
                                  commits cannot be compared. --guard defaults to plugin/hooks/guard.py beside this folder's
                                  parent. The guard is read only when there is a change to judge: with none (for the reviewer,
                                  HEAD, the branch and the index as they were too) the check passes without it.
  role_check.py restore --worktree WT --dir SNAP
                                  puts back the git configuration, hooks, commondir and gitdir that changed, from the copies
                                  and before any git command (a configuration file keeps the branch.* entries it holds now:
                                  S36 F1, another unit's tracking config; a file git cannot read keeps none, and its copy goes
                                  back as it is: S36 S8-R2), then HEAD and the branch, the working files and the
                                  index. The nested .git entries the session made are removed first; the files it created
                                  (ignored ones too), the nested repositories and the symbolic links it made are removed, with
                                  the folders they leave empty; a path that cannot be removed does not stop the rest. A changed
                                  ignored node note is restored from its snapshot bytes, once clear_note_place has cleared what
                                  stands in its place. Other pre-existing ignored files keep only their size and mtime in the
                                  snapshot and are not restored. Exit 0, or 1 with every failure named on stderr.

A linked worktree's `.git` file (its pointer to its own git directory) is saved by snapshot, compared by check before any
other git command, and put back by restore before any other git command. Every git command ignores replace objects
(GIT_NO_REPLACE_OBJECTS), so a replace ref that a session made hides no change from the check.

Any other failure exits 1 with one line on stderr (a SNAP that is not complete, a git call that fails, a guard that
cannot be loaded). A usage error exits 2 (argparse). A caller takes every exit but 0 as a failed check.
Residuals (S36 F5 and what is not judged): a kill between the violation's write and the restore leaves the worktree
unrestored, with the violation recorded (the file holds the reason; role_recheck skips a request that has one, so the loop
does not put the worktree back, and the next request's snapshot starts from that state); <snap>/dotgit is writable by a
Claude role and is not hash-verified; a .git
directory that a role replaced cannot be rebuilt (restore puts back a .git file, never a directory); a worktree owned by
another uid fails closed (no safe.directory is set for it). A nested .git is judged by its path and kind (a folder's mode, a
file's or a link's content): a change inside a nested repository that existed at the snapshot is not judged, as a
submodule's git directory under .git/modules is not. The branch.* entries of the configuration are not judged (F1): a change
to them is neither caught nor put back. Not held either (scheduler/harnesses/README.md, Codex role sessions): a deliberate
attack on the git store (a forged loose object, a hook or a config in the common git directory), two role sessions of one
unit at once, a held index.lock (git write-tree fails: the snapshot and the check exit 1), and a `.gitattributes` the
implementer writes outside the test and spec paths (at the root, or in a folder that holds test files) that changes a
file's bytes but not what git stores.
Run it as python3 -I role_check.py.
"""
import argparse
import base64
import errno
import fcntl
import hashlib
import importlib.util
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager, suppress

COMPLETE = "complete"
RECORD = "record.json"
DOTGIT = "dotgit"  # the snapshot's copy of a linked worktree's .git file
ROLES = ("tester", "implementer", "reviewer")
GUARD = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "plugin", "hooks", "guard.py")
GIT_LOCATION = ("GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_DIR",
                "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_WORK_TREE")
# every git command runs with these: no fsmonitor script, no hook, the file modes as the index records them
GIT_SAFE = ("-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.fileMode=true")
# what each git directory holds of its configuration and hooks, and the two files that name the common directory (commondir)
# and the worktree (gitdir) of a git directory: compared, copied and put back
GIT_PARTS = ("config", "config.worktree", "hooks", "info", "commondir", "gitdir")
# the configuration files among them: judged by their entries without the branch.* ones (S36 F1), and put back keeping those
CONFIGS = ("config", "config.worktree")
TIMEOUT = 300


class Failure(Exception):
    """A check or a restore that cannot be made (exit 1)."""


def git(wt, *args, index=None, codes=(0,)):
    """Standard output of git in wt (bytes). The caller's repository location variables are not passed on, and GIT_SAFE
    comes before the command; index is the index file to use instead of the worktree's; a return code outside codes is a
    Failure. Replace objects are never read (GIT_NO_REPLACE_OBJECTS): the objects the check and the restore see are the
    repository's own. The user's and the system's git configuration are not read either (S36 rework C): a filter or an
    attributes file there would run in the add of every snapshot, check and restore."""
    env = {k: v for k, v in os.environ.items() if k not in GIT_LOCATION}
    env["GIT_NO_REPLACE_OBJECTS"] = "1"
    env["GIT_CONFIG_GLOBAL"] = "/dev/null"
    env["GIT_CONFIG_NOSYSTEM"] = "1"
    if index is not None:
        env["GIT_INDEX_FILE"] = index
    try:
        r = subprocess.run(["git", *GIT_SAFE, "-C", wt, *args], env=env, capture_output=True, timeout=TIMEOUT)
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


def git_dirs(wt):
    """The git directories of wt: the common one, and the worktree's own when that is another folder (a linked worktree)."""
    common = os.path.abspath(os.path.join(wt, word(git(wt, "rev-parse", "--git-common-dir"))))
    own = os.path.abspath(word(git(wt, "rev-parse", "--absolute-git-dir")))
    return [common] if os.path.realpath(own) == os.path.realpath(common) else [common, own]


def dotgit_entry(wt):
    """What the worktree's .git entry is, read directly (no git command runs): none, dir, link <target>, other <mode>, or
    file <SHA-256 of its bytes>."""
    path = os.path.join(wt, ".git")
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return "none"
    if stat.S_ISLNK(st.st_mode):
        return "link " + os.readlink(path)
    if stat.S_ISDIR(st.st_mode):
        return "dir"
    if stat.S_ISREG(st.st_mode):
        with open(path, "rb") as f:
            return "file " + hashlib.sha256(f.read()).hexdigest()
    return "other %o" % st.st_mode


def entries(path):
    """{path: digest} for what is at path: a link (its target), a folder (its mode and what it holds), a file (its mode and
    the SHA-256 of its content) or another kind of entry (its mode). Nothing at path gives nothing."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return {}
    if stat.S_ISLNK(st.st_mode):
        return {path: "link " + os.readlink(path)}
    if stat.S_ISDIR(st.st_mode):
        found = {path: "folder %o" % stat.S_IMODE(st.st_mode)}
        for name in sorted(os.listdir(path)):
            found.update(entries(os.path.join(path, name)))
        return found
    if stat.S_ISREG(st.st_mode):
        with open(path, "rb") as f:
            digest = hashlib.sha256(f.read()).hexdigest()
        return {path: "file %o %s" % (stat.S_IMODE(st.st_mode), digest)}
    return {path: "other %o" % st.st_mode}


def is_regular(path):
    """True when path is a regular file (a link is not, whatever it points to; nothing there is not)."""
    try:
        return stat.S_ISREG(os.lstat(path).st_mode)
    except OSError:
        return False


def config_items(gdir, path):
    """The entries of the git configuration file path, as `git config --file --no-includes --list -z` gives them, in the file's
    order: each NUL-terminated item is `key`, or `key` newline `value`. Git reads the file and runs nothing (no include is
    followed); gdir is only the folder git runs in."""
    return [x for x in git(gdir, "config", "--file", path, "--no-includes", "--list", "-z").split(b"\0") if x]


def config_entries(gdir, path):
    """{path: digest} of a git configuration file, judged by its parsed entries with the branch.* ones left out: another unit's
    `git worktree add -b` writes its branch tracking (branch.<name>.remote, .merge) into the shared config, and that is no
    change a role made (S36 F1). A file with no other entry is judged as no file at all ({}), so one that holds only branch.*
    entries is no change either. A file git cannot read (a syntax error, S36 S8-R2) is judged as the file it is (entries), so any
    change to it is a change. A file that is not a regular one is judged as entries() judges it."""
    if not is_regular(path):
        return entries(path)
    try:
        items = config_items(gdir, path)
    except Failure:
        return entries(path)
    kept = [x for x in items if not x.startswith(b"branch.")]
    return {path: "keys " + hashlib.sha256(b"\0".join(kept)).hexdigest()} if kept else {}


def git_manifest(gdirs):
    """{path: digest} of the git configuration and hooks of the git directories: GIT_PARTS of each, the configuration files by
    their entries (config_entries)."""
    found = {}
    for gdir in gdirs:
        for part in GIT_PARTS:
            path = os.path.join(gdir, part)
            found.update(config_entries(gdir, path) if part in CONFIGS else entries(path))
    return found


def differing(now, rec):
    """The paths whose digests differ between now and rec (a path in one of them only counts too), sorted."""
    return sorted(p for p in set(now) | set(rec) if now.get(p) != rec.get(p))


def copy_entry(src, dst):
    """A copy of the link, file or folder src at dst, modes kept; a link is copied as a link, never followed."""
    if os.path.islink(src):
        os.symlink(os.readlink(src), dst)
    elif os.path.isdir(src):
        shutil.copytree(src, dst, symlinks=True)
    else:
        shutil.copy2(src, dst, follow_symlinks=False)


def remove_entry(path):
    """Removes the link, file or folder tree at path (a link is unlinked, never followed); nothing there is no error."""
    if os.path.isdir(path) and not os.path.islink(path):
        shutil.rmtree(path)
    elif os.path.lexists(path):
        os.unlink(path)


def save_git(gdirs, d):
    """Copies the git configuration, hooks, commondir and gitdir (the parts that exist) of each git directory into d/git/<its
    number>."""
    root = os.path.join(d, "git")
    if os.path.lexists(root):
        shutil.rmtree(root)
    for n, gdir in enumerate(gdirs):
        for part in GIT_PARTS:
            src = os.path.join(gdir, part)
            if os.path.lexists(src):
                os.makedirs(os.path.join(root, str(n)), exist_ok=True)
                copy_entry(src, os.path.join(root, str(n), part))


def save_dotgit(wt, d):
    """Records the worktree's .git entry: a regular file is copied to d (DOTGIT), its mode and times kept as save_git keeps
    them. Returns the entry, as dotgit_entry gives it."""
    entry = dotgit_entry(wt)
    saved = os.path.join(d, DOTGIT)
    if os.path.lexists(saved):
        os.unlink(saved)
    if entry.startswith("file "):
        copy_entry(os.path.join(wt, ".git"), saved)
    return entry


def restore_git(rec, d):
    """Puts back, from the copies in d, the git configuration, hooks, commondir and gitdir of the snapshot's git directories that
    changed, before any git command runs (a part that is as it was is not written: the common directory is shared with other
    worktrees; a configuration file whose branch.* entries alone changed is not written either). Returns the failures, each
    named by its path."""
    failed = []
    for n, gdir in enumerate(rec["gitdirs"]):
        for part in GIT_PARTS:
            dst, src = os.path.join(gdir, part), os.path.join(d, "git", str(n), part)
            was = {p: v for p, v in rec["gitcfg"].items() if p == dst or p.startswith(dst + os.sep)}
            try:
                if part in CONFIGS:
                    if config_entries(gdir, dst) != was:
                        put_back_config(gdir, dst, src)
                elif entries(dst) != was:
                    remove_entry(dst)
                    if os.path.lexists(src):
                        copy_entry(src, dst)
            except (OSError, Failure) as e:
                failed.append(f"{dst}: {e}")
    return failed


def put_back_config(gdir, dst, src):
    """Puts the git configuration file dst back as the snapshot's copy src holds it, except that the branch.* entries dst holds
    now are kept (S36 F1: another unit's tracking config): the copy's own branch.* entries are unset, then the current ones are
    added after the rest. dst is read through git only when it is a regular file, never through a link. A file that git cannot
    read keeps nothing, and the copy goes back as it is, its own branch.* entries too (S36 S8-R2: nothing is written through git
    then). A copy that is a link or a folder is put back as it is. Nothing is written when there is no copy and no branch.* entry
    to keep. A config.restore that a session left (a link planted there, S36 S8-R1) is removed, never followed; the temporary
    file is made exclusively under a new name, and removed on failure."""
    remove_entry(dst + ".restore")
    keep, live = [], False  # live: the branch.* entries dst holds now are known
    if is_regular(dst):
        try:
            keep, live = [x for x in config_items(gdir, dst) if x.startswith(b"branch.")], True
        except Failure:
            pass
    if os.path.lexists(src) and not is_regular(src):
        remove_entry(dst)
        copy_entry(src, dst)
        return
    if not keep and not os.path.lexists(src):
        remove_entry(dst)
        return
    fd, tmp = tempfile.mkstemp(dir=gdir, prefix="config.restore.")
    os.close(fd)
    try:
        if os.path.lexists(src):
            copy_entry(src, tmp)
            if live:
                for key in sorted({x.partition(b"\n")[0] for x in config_items(gdir, tmp) if x.startswith(b"branch.")}):
                    git(gdir, "config", "--file", tmp, "--unset-all", key.decode("utf-8", "surrogateescape"))
        for item in keep:  # a valueless key is written as true, which git reads the same way
            key, sep, value = item.partition(b"\n")
            git(gdir, "config", "--file", tmp, "--add", key.decode("utf-8", "surrogateescape"),
                value.decode("utf-8", "surrogateescape") if sep else "true")
        if not is_regular(dst):
            remove_entry(dst)
        os.replace(tmp, dst)
    finally:
        if os.path.lexists(tmp):
            os.unlink(tmp)


def put_back_dotgit(wt, rec, d):
    """Writes the snapshot's .git file back over what the session left in its place, before any git command runs. A symbolic
    link or an empty folder there is removed first; a folder with files in it is not removed, and that fails. A snapshot that
    holds no file (a folder, or nothing) has nothing to write back, so any change to its .git fails."""
    path = os.path.join(wt, ".git")
    if dotgit_entry(wt) == rec["dotgit"]:
        return
    saved = os.path.join(d, DOTGIT)
    if not rec["dotgit"].startswith("file ") or not os.path.isfile(saved):
        raise Failure(f"the snapshot holds no .git file to put back (it held {rec['dotgit']})")
    if os.path.islink(path):
        os.unlink(path)
    elif os.path.isdir(path):
        if os.listdir(path):
            raise Failure("a folder with files in it stands where .git was: it is not removed")
        os.rmdir(path)
    fd, tmp = tempfile.mkstemp(dir=wt, prefix=".git.", suffix=".tmp")
    os.close(fd)
    try:
        copy_entry(saved, tmp)
        os.replace(tmp, path)
    except BaseException:
        if os.path.lexists(tmp):
            os.unlink(tmp)
        raise


def worktree_tree(wt, index, tree):
    """The tree of the working files (tracked, the ignored tracked ones included, and untracked), built through the temporary
    index file, which starts as the index's tree (tree): no working file is staged in the session's own index."""
    git(wt, "read-tree", tree, index=index)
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


def nested_entry(path):
    """What a nested .git is, as the check compares it: a folder with its mode (what it holds is not compared), or a file or a
    link as entries() gives it."""
    if os.path.isdir(path) and not os.path.islink(path):
        return "folder %o" % stat.S_IMODE(os.lstat(path).st_mode)
    return entries(path)[path]


def unlisted(err):
    """os.walk's onerror: a folder that cannot be listed is an error, not a folder with nothing in it (a nested .git in it would
    go unseen)."""
    raise err


def nested_git(wt):
    """{path: entry} of every .git below the worktree root, the root's own apart: path is the .git's (src/.git) and entry is what
    nested_entry gives it. The walk is folders()'s (ignored folders too), so a nested .git is recorded and never entered; no git
    command runs. S36 F2: git never lists a .git inside a tracked folder, so the check cannot find one through git."""
    found = {}
    for root, dirs, files in os.walk(wt, onerror=unlisted):
        if ".git" in dirs or ".git" in files:
            path = os.path.join(root, ".git")
            if os.path.relpath(path, wt) != ".git":
                found[os.path.relpath(path, wt)] = nested_entry(path)
        dirs[:] = [d for d in dirs if d != ".git"]
    return found


def state(wt, tmp):
    """The worktree as it is now: HEAD, the branch, the index's tree, the working files' tree, the ignored files and the nested
    .git entries."""
    index = word(git(wt, "write-tree"))
    return {
        "head": word(git(wt, "rev-parse", "--verify", "HEAD")),
        "branch": word(git(wt, "symbolic-ref", "-q", "HEAD", codes=(0, 1))),
        "index": index,
        "tree": worktree_tree(wt, os.path.join(tmp, "index"), index),
        "ignored": ignored_files(wt),
        "nested": nested_git(wt),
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


def snapshot(wt, d, request=None):
    """Records the worktree in d, unless d is complete already."""
    os.makedirs(d, exist_ok=True)
    if os.path.isfile(os.path.join(d, COMPLETE)):
        return
    dotgit = save_dotgit(wt, d)
    gdirs = git_dirs(wt)
    save_git(gdirs, d)
    gitcfg = git_manifest(gdirs)
    with tempfile.TemporaryDirectory(dir=d) as tmp:
        rec = state(wt, tmp)
    # The snapshot owns its own copy. Neither check nor restore reads the editable note store.
    baseline = note_baseline(wt)
    rec["ignored_notes"] = {path: [data, os.lstat(os.path.join(wt, path)).st_mode & 0o777]
                            for path, data in baseline.items() if path in rec["ignored"]}
    if request:
        prepare_notes(request, baseline)
    rec["folders"] = folders(wt)
    rec["roles"] = save_roles(wt, d)
    rec["dotgit"] = dotgit
    rec["gitdirs"], rec["gitcfg"] = gdirs, gitcfg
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


def note_matches(wt, path, data):
    """A missing file or a link in place of a regular note is a change too."""
    try:
        return read_relative(wt, note_parts(path)) == data
    except Failure:
        return False


def changed_paths(wt, rec, now):
    """Every path changed since the snapshot: in the commits since the snapshot's HEAD (both sides of a rename), in the working
    files and the index, among the ignored files, and the nested .git entries that are new or changed (as <dir>/.git)."""
    out = set()
    for key in ("head", "tree", "index"):
        if rec[key] != now[key]:
            out.update(names(git(wt, "diff-tree", "-r", "--no-renames", "--name-only", "-z", rec[key], now[key])))
    out.update(p for p, sig in now["ignored"].items() if rec["ignored"].get(p) != sig)
    out.update(p for p in rec["ignored"] if p not in now["ignored"])
    for path, (encoded, _) in rec.get("ignored_notes", {}).items():
        if path not in out and not note_matches(wt, path, base64.b64decode(encoded, validate=True)):
            out.add(path)
    out.update(differing(now["nested"], rec["nested"]))
    return out


def reviewer_refusal(guard, root, changed):
    """guard.py's reason for a reviewer's change: the reviewer writes nothing in the repository."""
    try:
        guard.Repo(root).check("reviewer", "./" + (changed[0] if changed else "."), True)
    except guard.Block as b:
        return str(b)
    raise Failure("the role guard did not refuse the reviewer's change")


def check(wt, d, role, guard_file):
    """None when the session's changes are the role's to make, else the reason for the first path it may not write. The .git
    file, then the git configuration, hooks, commondir and gitdir, are compared first, before any other git command: a change
    is the reason (the reviewer's own reason for the reviewer). The git directories are the snapshot's (rec["gitdirs"]), not
    named by git: a commondir that was redirected is never followed. The guard is read only for a change to judge: a worktree
    that did not change since the snapshot passes without it (for the reviewer, HEAD, the branch and the index as they were
    too), so a guard that cannot be loaded fails only a check with a change."""
    rec = load(d)
    if dotgit_entry(wt) != rec["dotgit"]:  # first: git would read another repository through a changed pointer
        cfg = [os.path.join(wt, ".git")]
    else:
        cfg = differing(git_manifest(rec["gitdirs"]), rec["gitcfg"])
    if cfg and role != "reviewer":
        return f"git configuration or hooks changed ({cfg[0]}): no role may change them"
    with tempfile.TemporaryDirectory(dir=d) as tmp:
        changed = []
        if not cfg:
            try:
                now = state(wt, tmp)
            except Failure:
                # git cannot add the worktree (a nested repository with no commit in a new folder): the nested .git entries alone
                # still judge the change; with none, the failure stands
                changed = differing(nested_git(wt), rec["nested"])
                if not changed:
                    raise
            else:
                try:
                    changed = sorted(changed_paths(wt, rec, now))
                except Failure:
                    return "the result check could not run"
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
        reason = guard.check(role, "write", root, ["./" + p for p in changed])
        nested = [p for p in changed if os.path.basename(p) == ".git"]
        if reason is None and nested:  # a folder the guard lets the role write: a nested repository is none of a role's to make
            reason = f"no role may make or change a nested git repository; {nested[0]} is one"
        return reason


def safe_parts(rel):
    parts = rel.split("/")
    if not rel or any(x in ("", ".", "..", ".git") for x in parts):
        raise Failure(f"refusing to touch {rel!r}")
    return parts


def remove_path(wt, rel, kept):
    """Removes what the session left at rel, then the folders it leaves empty, except the snapshot's (kept). A rel with a
    trailing slash is a folder, a nested repository as ls-files lists it: its whole tree goes, when it lies inside the worktree
    and is no link. A link is unlinked, never followed. A folder where a file was listed is left alone: the files in it are
    listed on their own."""
    folder = rel.endswith("/")
    parts = safe_parts(rel.rstrip("/"))
    for k in range(1, len(parts)):
        if os.path.islink(os.path.join(wt, *parts[:k])):
            raise Failure("a symbolic link stands in its folder")
    full = os.path.join(wt, *parts)
    if os.path.isdir(full) and not os.path.islink(full):
        if not folder:
            return
        if not os.path.realpath(full).startswith(os.path.realpath(wt) + os.sep):
            raise Failure("it resolves outside the worktree")
        shutil.rmtree(full)
    elif os.path.lexists(full):
        os.unlink(full)
    for k in range(len(parts) - 1, 0, -1):
        sub = "/".join(parts[:k])
        if sub in kept:
            break
        try:
            os.rmdir(os.path.join(wt, sub))
        except OSError:
            break  # not empty, or not there


def remove_nested(wt, rec):
    """Removes the nested .git entries the session made: those there now that the snapshot did not record. A nested .git that
    the snapshot recorded and that changed is judged by check, not put back (restore puts back nothing else). safe_parts is
    given the folder that holds the .git, never the .git itself; the folders that the removal leaves empty go too, except the
    snapshot's. Returns the failures, each named by its path."""
    failed, kept = [], set(rec["folders"])
    try:
        found = nested_git(wt)
    except OSError as e:
        return [f"the nested .git entries could not be listed: {e}"]
    for rel in sorted(found):
        if rel in rec["nested"]:
            continue
        try:
            parts = safe_parts(os.path.dirname(rel))
            for k in range(1, len(parts) + 1):
                if os.path.islink(os.path.join(wt, *parts[:k])):
                    raise Failure("a symbolic link stands in its folder")
            remove_entry(os.path.join(wt, rel))
            for k in range(len(parts), 0, -1):
                sub = "/".join(parts[:k])
                if sub in kept:
                    break
                try:
                    os.rmdir(os.path.join(wt, sub))
                except OSError:
                    break  # not empty, or not there
        except (Failure, OSError) as e:
            failed.append(f"{rel}: {e}")
    return failed


def restore(wt, d):
    """Puts the worktree back to the snapshot in d: the .git file first, then the git configuration and hooks, the nested .git
    entries the session made, then HEAD and the branch, the working files and the index. A .git that cannot be put back runs
    no git command: the failure is named, exit 1. A path that cannot be removed does not stop the rest: the failures are named,
    exit 1."""
    rec = load(d)
    open_up_tree(wt)  # before anything is listed or removed
    try:
        put_back_dotgit(wt, rec, d)  # before any git command: from here on git reads the worktree's own .git
    except (Failure, OSError) as e:
        failed = restore_git(rec, d)
        raise Failure("could not restore " + "; ".join([f"{os.path.join(wt, '.git')}: {e}"] + failed))
    failed = restore_git(rec, d)
    failed += remove_nested(wt, rec)  # before the first git command of the restore below
    with tempfile.TemporaryDirectory(dir=d) as tmp:
        index = os.path.join(tmp, "index")
        present = set(names(git(wt, "ls-files", "-z"))) | set(names(git(wt, "ls-files", "-o", "-z")))
        keep = set(names(git(wt, "ls-tree", "-r", "-z", "--name-only", rec["tree"]))) | set(rec["ignored"])
        if rec["branch"]:
            git(wt, "symbolic-ref", "HEAD", rec["branch"])
            git(wt, "update-ref", rec["branch"], rec["head"])
        else:
            git(wt, "update-ref", "--no-deref", "HEAD", rec["head"])
        for rel in sorted(present):
            if rel.rstrip("/") in keep:
                continue
            try:
                remove_path(wt, rel, set(rec["folders"]))
            except (Failure, OSError) as e:
                failed.append(f"{rel}: {e}")
        git(wt, "read-tree", rec["tree"], index=index)
        git(wt, "checkout-index", "-a", "-f", index=index)
        for path, (encoded, mode) in rec.get("ignored_notes", {}).items():
            try:
                data = base64.b64decode(encoded, validate=True)
                mtime = rec["ignored"][path][1]
                if not note_matches(wt, path, data) or os.lstat(os.path.join(wt, path)).st_mtime_ns != mtime:
                    parts = note_parts(path)
                    clear_note_place(wt, parts)
                    write_relative(wt, parts, data, mode, replace_link=True, mtime_ns=mtime)
            except (Failure, OSError, ValueError) as e:
                failed.append(f"{path}: {e}")
        git(wt, "read-tree", rec["index"])  # the index last
    if failed:
        raise Failure("could not restore " + "; ".join(failed))


def note_parts(path):
    """A node evidence path, relative to the current worktree, with no path traversal or git metadata."""
    parts = path.split("/")
    if (path.startswith("/") or "\\" in path or "\0" in path or len(parts) < 4 or
            parts[:2] != ["out", "node"] or
            any(x in ("", ".", "..", ".git") or x.endswith(".tmp") for x in parts)):
        raise Failure("--path must be a relative out/node/<ID>/<name> path")
    return parts


def open_root(root):
    """Open a directory without following a link at its final component."""
    try:
        return os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except OSError as e:
        raise Failure("unsafe note directory %s: %s" % (root, e.strerror or e))


def open_parent(root, parts, create=False):
    """Open the leaf's parent by directory fd, never following a symlink in the path."""
    fd = open_root(root)
    try:
        for part in parts[:-1]:
            try:
                child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            except FileNotFoundError:
                if not create:
                    os.close(fd)
                    return None, parts[-1]
                try:
                    os.mkdir(part, 0o755, dir_fd=fd)
                except FileExistsError:
                    pass
                child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            os.close(fd)
            fd = child
        return fd, parts[-1]
    except OSError as e:
        os.close(fd)
        raise Failure("unsafe note path: %s" % (e.strerror or e)) from e


def read_relative(root, parts):
    """Read a regular file by path without following symlinks; missing paths return None."""
    if not os.path.lexists(root):
        return None
    parent, leaf = open_parent(root, parts)
    if parent is None:
        return None
    try:
        try:
            fd = os.open(leaf, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
        except FileNotFoundError:
            return None
        try:
            if not stat.S_ISREG(os.fstat(fd).st_mode):
                raise Failure("unsafe note destination: %s" % "/".join(parts))
            with os.fdopen(fd, "rb") as stream:
                fd = -1
                return stream.read()
        finally:
            if fd >= 0:
                os.close(fd)
    except OSError as e:
        raise Failure("cannot read note destination %s: %s" % ("/".join(parts), e.strerror or e))
    finally:
        os.close(parent)


def open_up(name, dir_fd=None):
    """Gives the owner read, write and search on the folder name (in the folder dir_fd) where a session took them away. The
    folder is opened as a path only, without following a link, and changed through that descriptor, so nothing else is."""
    fd = os.open(name, os.O_PATH | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=dir_fd)
    try:
        mode = stat.S_IMODE(os.fstat(fd).st_mode)
        if mode & stat.S_IRWXU != stat.S_IRWXU:
            os.chmod("/proc/self/fd/%d" % fd, mode | stat.S_IRWXU)
    finally:
        os.close(fd)


def open_up_tree(wt):
    """open_up on every folder of the worktree, the root's own .git apart, each before it is listed, so that the restore
    sees and can remove what a session left in them. A folder that cannot be changed is left for the restore to name."""
    with suppress(OSError):
        open_up(wt)
    for root, dirs, _files in os.walk(wt):
        if root == wt and ".git" in dirs:
            dirs.remove(".git")
        for name in dirs:
            path = os.path.join(root, name)
            if not os.path.islink(path):
                with suppress(OSError):
                    open_up(path)


def remove_folder_tree(parent, name):
    """Removes the folder name, in the folder parent (a directory fd), and what stands in it, bottom-up: folders, and the
    FIFOs, sockets and links in them, which are unlinked, never opened or followed. A regular file is never removed: it is a
    Failure. An empty folder goes by rmdir, whatever its permissions."""
    try:
        os.rmdir(name, dir_fd=parent)
        return
    except OSError as e:
        if e.errno != errno.ENOTEMPTY:
            raise
    open_up(name, parent)
    fd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
    try:
        for entry in os.listdir(fd):
            st = os.stat(entry, dir_fd=fd, follow_symlinks=False)
            if stat.S_ISDIR(st.st_mode):
                remove_folder_tree(fd, entry)
            elif stat.S_ISREG(st.st_mode):
                raise Failure("a folder that holds a file stands where the note is: the file is not removed")
            else:
                os.unlink(entry, dir_fd=fd)
    finally:
        os.close(fd)
    os.rmdir(name, dir_fd=parent)


def clear_note_place(root, parts):
    """Clears what stands in the way of the note at parts, below root, before the note is written there (S48: restore and the
    publication both call it). The folders above the note, and the root, get their owner's permissions back. A FIFO, a
    socket or another entry that is neither a folder, a regular file nor a link is unlinked, never opened, at the note's place
    or above it. A folder at the note's place is removed by remove_folder_tree. A regular file or a link above the note is
    refused; at the note's place they are left to the write, which replaces a regular file atomically and a link only where
    it may."""
    try:
        open_up(root)
        fd = open_root(root)
    except OSError as e:
        raise Failure("cannot clear the place of %s: %s" % ("/".join(parts), e.strerror or e))
    try:
        for n, part in enumerate(parts):
            try:
                st = os.stat(part, dir_fd=fd, follow_symlinks=False)
            except FileNotFoundError:
                return  # nothing stands there: the write makes the folders
            leaf = n == len(parts) - 1
            if stat.S_ISDIR(st.st_mode):
                if leaf:
                    remove_folder_tree(fd, part)
                    return
                open_up(part, fd)
                child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
                os.close(fd)
                fd = child
            elif not (stat.S_ISREG(st.st_mode) or stat.S_ISLNK(st.st_mode)):
                os.unlink(part, dir_fd=fd)
                return
            elif not leaf:
                raise Failure("unsafe note path: %s" % part)
    except OSError as e:
        raise Failure("cannot clear the place of %s: %s" % ("/".join(parts), e.strerror or e))
    finally:
        os.close(fd)


def write_relative(root, parts, data, mode, replace_link=False, mtime_ns=None):
    """Atomically write bytes below root, with directory fds preventing symlink traversal."""
    parent, leaf = open_parent(root, parts, create=True)
    tmp = None
    try:
        try:
            existing = os.stat(leaf, dir_fd=parent, follow_symlinks=False)
        except FileNotFoundError:
            existing = None
        if (existing is not None and not stat.S_ISREG(existing.st_mode)
                and not (replace_link and stat.S_ISLNK(existing.st_mode))):
            raise Failure("unsafe note destination: %s" % "/".join(parts))
        for attempt in range(20):
            candidate = ".note.%d.%d.%d.tmp" % (os.getpid(), time.time_ns(), attempt)
            try:
                fd = os.open(candidate, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode, dir_fd=parent)
                tmp = candidate
                break
            except FileExistsError:
                continue
        else:
            raise Failure("cannot allocate a temporary note file for %s" % "/".join(parts))
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            if mtime_ns is not None:
                os.fchmod(stream.fileno(), mode)
                os.utime(stream.fileno(), ns=(mtime_ns, mtime_ns))
            os.fsync(stream.fileno())
        os.replace(tmp, leaf, src_dir_fd=parent, dst_dir_fd=parent)
        tmp = None
        os.fsync(parent)
    except OSError as e:
        raise Failure("cannot write note %s: %s" % ("/".join(parts), e.strerror or e))
    finally:
        if tmp is not None:
            try:
                os.unlink(tmp, dir_fd=parent)
            except OSError:
                pass
        os.close(parent)


NOTE_STORE = "orchestrator-notes.json"


@contextmanager
def note_store(request):
    """Serialize baseline capture, note edits and final publication."""
    parent = open_root(request)
    try:
        flags = os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK
        fd = os.open("orchestrator-notes.lock", flags, 0o600, dir_fd=parent)
        with os.fdopen(fd, "wb") as lock:
            if not stat.S_ISREG(os.fstat(lock.fileno()).st_mode):
                raise Failure("the orchestrator note lock is not a regular file")
            fcntl.flock(lock, fcntl.LOCK_EX)
            raw = read_relative(request, [NOTE_STORE])
            yield json.loads(raw) if raw is not None else {"baseline": None, "notes": {}, "sealed": False}
    finally:
        os.close(parent)


def save_notes(request, store):
    write_relative(request, [NOTE_STORE], json.dumps(store).encode("ascii"), 0o600)


def note_baseline(wt):
    """Capture regular evidence files before any role starts, including ignored files."""
    baseline = {}
    try:
        parent, leaf = open_parent(wt, ["out", "node"])
    except Failure as e:
        if isinstance(e.__cause__, NotADirectoryError):
            return baseline  # out is not a directory we can traverse without following links
        raise
    if parent is None:
        return baseline
    try:
        try:
            fd = os.open(leaf, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
        except (FileNotFoundError, NotADirectoryError):
            return baseline
        try:
            for root, dirs, files, dirfd in os.fwalk(".", dir_fd=fd, onerror=unlisted):
                dirs[:] = [name for name in dirs if name != ".git" and not name.endswith(".tmp")]
                for name in files:
                    rel = os.path.normpath(os.path.join("out", "node", root, name))
                    if len(rel.split("/")) < 4 or name == ".git" or name.endswith(".tmp") or "\\" in rel:
                        continue
                    if stat.S_ISREG(os.stat(name, dir_fd=dirfd, follow_symlinks=False).st_mode):
                        data = read_relative(wt, note_parts(rel))
                        if data is not None:
                            baseline[rel] = base64.b64encode(data).decode("ascii")
        finally:
            os.close(fd)
    finally:
        os.close(parent)
    return baseline


def prepare_notes(request, baseline):
    with note_store(request) as store:
        if store["baseline"] is None:
            store["baseline"] = baseline
            save_notes(request, store)


def note(wt, request, path, append, read):
    parts = note_parts(path)
    data = b"" if read else sys.stdin.buffer.read()
    with note_store(request) as store:
        notes = store["notes"]
        if not read and (store["sealed"] or os.path.exists(os.path.join(request, "result.json"))):
            raise Failure("the request is closing or finished; write to the evidence path after handoff")
        if read or append:
            if path in notes:
                previous = base64.b64decode(notes[path], validate=True)
            elif store["baseline"] is not None:
                previous = base64.b64decode(store["baseline"].get(path, ""), validate=True)
            elif not os.path.exists(os.path.join(request, "snapshot", COMPLETE)):
                previous = read_relative(wt, parts) or b""  # waiting for the first start
            else:
                raise Failure("this request has no pre-role note baseline")
            if read:
                sys.stdout.buffer.write(previous)
                return
            data = previous + data
        notes[path] = base64.b64encode(data).decode("ascii")
        save_notes(request, store)


def publish_notes(wt, request):
    """Seal the store under the writer lock before publishing, retaining bytes for retry or read."""
    with note_store(request) as store:
        if not store["sealed"]:
            store["sealed"] = True
            save_notes(request, store)
        failures = []
        for path, encoded in store["notes"].items():
            try:
                parts = note_parts(path)
                clear_note_place(wt, parts)  # folders, FIFOs, sockets and lost permissions do not block its publication
                # Replace a link at a formerly regular note without opening its target.
                write_relative(wt, parts, base64.b64decode(encoded, validate=True), 0o666,
                               replace_link=path in (store["baseline"] or {}))
            except (Failure, OSError, ValueError) as e:
                failures.append(f"{path}: {e}")
        if failures:
            raise Failure("could not publish orchestrator notes: " + "; ".join(failures))


def main(argv=None):
    ap = argparse.ArgumentParser(prog="role_check.py", description="The result check of a role session (S36).")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("snapshot", "check", "restore", "prepare-notes", "note", "publish-notes"):
        p = sub.add_parser(name)
        p.add_argument("--worktree", required=True)
        p.add_argument("--dir", required=True)
        if name == "snapshot":
            p.add_argument("--request", help="capture the request's note baseline before the snapshot")
        if name == "note":
            p.add_argument("--path", required=True)
            mode = p.add_mutually_exclusive_group()
            mode.add_argument("--append", action="store_true")
            mode.add_argument("--read", action="store_true")
        if name == "check":
            p.add_argument("--role", required=True, choices=ROLES)
            p.add_argument("--guard", default=GUARD)
    a = ap.parse_args(argv)
    try:
        if a.cmd == "snapshot":
            snapshot(a.worktree, a.dir, a.request)
        elif a.cmd == "prepare-notes":
            if not os.path.isfile(os.path.join(a.dir, "snapshot", COMPLETE)):
                prepare_notes(a.dir, note_baseline(a.worktree))
        elif a.cmd == "note":
            note(a.worktree, a.dir, a.path, a.append, a.read)
        elif a.cmd == "publish-notes":
            publish_notes(a.worktree, a.dir)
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
