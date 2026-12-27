#!/usr/bin/env python3
"""The attempt figures of the role-run ledgers (C04): per repository, role and model and over all of them, how often an
implementer's attempts pass (at each attempt number), why they fail, how many slices reach attempt 4 or stop, what a
completed slice costs, and how often a reviewer asks for changes.

  attempt_stats.py [--repo <owner/name>] [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--json]

The ledger of owner/name is <root>/state/<name>/role-runs.jsonl (name is the part after the slash), root is
$NOODLEBOT_DATA or ~/.local/share/noodlebot, and the repositories are those listed in ~/.config/noodlebot/repos. A run
counts in the range of its "started" (its local date, both ends included); a slice counts in the range of its last run,
and its figures are grouped by the model of its first implementer attempt. The default range is the last 7 days (today
minus 6 to today). Without --json the output is a table; with --json, the object of stats(): {"version": 1, "since",
"until", "repos", "groups", "skipped": {"ledgers", "lines"}}. A missing ledger is a repository with no runs. A ledger
that exists but cannot be read is skipped and named in skipped.ledgers. Malformed lines, undated runs and unlabeled rows
with ambiguous ownership are counted in skipped.lines. A bad date, an unknown repository or a range that ends before
it starts exits 2 with one line on stderr. Standard library only.
"""
import argparse
import datetime
import json
import math
import os
import re
import stat
import sys

VERSION = 1
ALL = "all"
UNKNOWN = "unknown"
UNRECORDED = "unrecorded"
ATTEMPTS = (1, 2, 3, 4)
FAIL_REASONS = ("gate_failed", "review_rejected", "abandoned")
JUDGED_OUTCOMES = {
    "tester": ("red_ok", "red_invalid"),
    "implementer": ("green", "gate_failed", "review_rejected"),
    "reviewer": ("approve", "request_changes", "test_spec_conflict"),
}
DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}\Z")
STAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|\+00:00)\Z")
REPO = re.compile(r"[^/\s]+/[^/\s]+")  # The owner/name format accepted by role_runs.py.


def day(value):
    """The date of YYYY-MM-DD (a date passes as it is); ValueError for anything else."""
    if isinstance(value, datetime.datetime):
        return value.date()
    if isinstance(value, datetime.date):
        return value
    try:
        if isinstance(value, str) and DAY.match(value):
            return datetime.date(int(value[:4]), int(value[5:7]), int(value[8:]))
    except ValueError:
        pass
    raise ValueError("not a YYYY-MM-DD date: %r" % (value,))


def started(value):
    """The UTC instant of a run's started timestamp, with optional fractional seconds, or None when invalid."""
    if not isinstance(value, str) or not STAMP.match(value):
        return None
    try:
        stamp = value.replace("Z", "+00:00")
        return datetime.datetime.fromisoformat(stamp).astimezone(datetime.timezone.utc)
    except (OverflowError, ValueError):
        return None


def local_date(when):
    """The local date of a UTC instant; None where the local clock cannot show it (the edge of the calendar)."""
    try:
        return when.astimezone().date()
    except (OverflowError, OSError, ValueError):
        return None


def canonical_repo(repo):
    """The configured/recorded GitHub spellings of one repository have the same identity."""
    return repo[len("github:"):] if isinstance(repo, str) and repo.startswith("github:") else repo


def repo_list(home):
    """The listed repositories, parsed as scheduler/api.py's repo_list parses ~/.config/noodlebot/repos."""
    try:
        with open(os.path.join(home, ".config", "noodlebot", "repos"), encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError:
        text = ""
    out = []
    for line in text.splitlines():
        line = re.sub(r"\s", "", line.split("#", 1)[0])
        if not line or line.startswith("/") or line.endswith("/") or line.count("/") != 1:
            continue
        line = canonical_repo(line)
        if line not in out:
            out.append(line)
    return out


def ledger_path(root, repo):
    return os.path.join(root, "state", repo.split("/", 1)[1], "role-runs.jsonl")


def file_key(info):
    """Identify an opened file version, including when a rename changes its link count."""
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns


def ledger_location(path):
    """Sample every replaceable ledger entry on the way to the file version."""
    for _ in range(2):
        try:
            # Verify the exact traversal first, even for paths containing "..".
            key = file_key(os.stat(path))
        except OSError:
            return (), None
        entries = []
        current = path
        try:
            # Resolve only the parent at each hop. A relative link starts
            # there, and C03 can rename over any link in this chain.
            for _ in range(41):  # Linux follows up to 40 links.
                parent, name = os.path.split(current)
                parent = os.path.realpath(parent or ".", strict=True)
                directory = os.stat(parent)
                entries.append((directory.st_dev, directory.st_ino, name))
                current = os.path.join(parent, name)
                if not stat.S_ISLNK(os.lstat(current).st_mode):
                    if file_key(os.stat(current)) == key == file_key(os.stat(path)):
                        return tuple(entries), key
                    break
                current = os.path.join(parent, os.readlink(current))
        except OSError:
            pass
        # A rename may have landed between the two samples.
    return (), key


def cached_snapshot(path, by_entry):
    """Reuse a snapshot if both paths still go through a shared entry, even after a rename there."""
    entries, key = ledger_location(path)
    for entry in entries:
        for previous, source in by_entry.get(entry, ()):
            source_entries, _ = ledger_location(source)
            entries, key = ledger_location(path)
            if entry in source_entries and entry in entries:
                return previous, entries, key
    return None, entries, key


def read_snapshot(path, entries, snapshots):
    """Get the opened version and its bytes, retrying once if the path changed targets."""
    for retry in (True, False):
        try:
            ledger = open(path, "rb")
        except (FileNotFoundError, NotADirectoryError):
            return None
        with ledger:
            opened = file_key(os.fstat(ledger.fileno()))
            after_entries, after_key = ledger_location(path)
            if after_key != opened and entries != after_entries:
                if after_entries and retry:
                    # The first open raced with a symlink replacement. Sample
                    # the new destination separately from the old target.
                    entries = after_entries
                    continue
                after_entries = ()
            raw = ledger.read() if opened not in snapshots else None
        return opened, after_entries, raw


def open_ledgers(paths_by_repo, selected):
    """Read selected snapshots with one descriptor at a time; stat other ledgers."""
    by_path = {}
    for repo, path in paths_by_repo.items():
        by_path.setdefault(path, set()).add(repo)

    snapshots, owners, unreadable = {}, {}, set()
    by_entry, stat_only = {}, {}
    for path, aliases in by_path.items():
        requested = selected & aliases
        if not requested:
            stat_only[path] = aliases
            continue
        opened, entries, _ = cached_snapshot(path, by_entry)
        if opened is None:
            try:
                snapshot = read_snapshot(path, entries, snapshots)
            except OSError:
                unreadable.update(requested)
                stat_only[path] = aliases
                continue
            if snapshot is None:
                continue
            opened, entries, raw = snapshot
            if raw is not None:
                snapshots[opened] = parse_ledger(raw.split(b"\n"))
        owners.setdefault(opened, set()).update(aliases)
        for entry in entries:
            by_entry.setdefault(entry, []).append((opened, path))

    # A failed open or read can still identify an owner of a readable
    # snapshot. Recheck it like an unselected path in case it diverged.
    for path, aliases in stat_only.items():
        previous, _, key = cached_snapshot(path, by_entry)
        shared = previous if previous is not None else key
        if shared in snapshots:
            owners[shared].update(aliases)
    return snapshots, owners, unreadable


def positive_integer(value):
    return type(value) is int and value > 0


def valid_record(obj):
    """Whether a row has the producer fields needed for its kind and ownership."""
    kind, outcome = obj.get("kind"), obj.get("outcome")
    if not isinstance(outcome, str) or not outcome:
        return False
    node = obj.get("node")
    has_node = isinstance(node, str) and bool(node)
    if kind == "node":
        return has_node and (outcome in ("passed", "stopped")
                             or (outcome == "pr_opened" and positive_integer(obj.get("pr"))))
    if kind == "slice":
        return (has_node and positive_integer(obj.get("slice"))
                and (outcome == "stopped" or (outcome == "passed" and positive_integer(obj.get("passed_at")))))
    if kind != "run":
        return False
    # C03 writes dispatch metadata as a pair. Older fixtures may have a
    # matched flag without a dispatch key, so only validate a present key.
    if "matched" in obj:
        matched = obj["matched"]
        if type(matched) is not bool:
            return False
        dispatch = obj.get("dispatch")
        if matched is True and "dispatch" in obj and (not isinstance(dispatch, str) or not dispatch):
            return False
        if matched is False and (dispatch is not None or obj.get("started") is not None):
            return False
    role = obj.get("role")
    if outcome == UNRECORDED and "role" in obj:
        # Older ledgers wrote the ordinary run key with null slice fields for
        # dispatches that had no recognized role; keep those fixture/legacy rows.
        if ("node" in obj and "slice" in obj and "attempt" in obj and role is None
                and obj["node"] is None and obj["slice"] is None and obj["attempt"] is None):
            return True
        # C03's dispatch-only line has no node, slice or attempt. Its session,
        # dispatch, role and label identify a real producer row; fill metadata
        # such as cost, tokens and started is deliberately not required.
        if (role in (None, "tester", "implementer", "reviewer")
                and isinstance(obj.get("session"), str) and bool(obj["session"])
                and isinstance(obj.get("dispatch"), str) and bool(obj["dispatch"])
                and "label" in obj and (obj["label"] is None or isinstance(obj["label"], str))):
            return True
    if not isinstance(role, str) or role not in JUDGED_OUTCOMES:
        return False
    # An unjudged handoff can be abandoned in any role. Legacy runs
    # can also have an ordinary slice key with an unrecorded outcome.
    if outcome not in (UNRECORDED, "abandoned") and outcome not in JUDGED_OUTCOMES[role]:
        return False
    review = obj.get("review")
    if role == "reviewer" and review in ("fresh", "resolution"):
        return ("slice" in obj and obj["slice"] is None
                and "attempt" in obj and obj["attempt"] is None
                and (has_node or (review == "resolution" and "node" in obj and node is None
                                  and positive_integer(obj.get("pr")))))
    return (has_node and (review == "slice" if role == "reviewer" else review is None)
            and positive_integer(obj.get("slice")) and positive_integer(obj.get("attempt")))


def parse_ledger(lines):
    """Pair each valid producer record with its canonical label, if any. Malformed records count once.
    Undated runs remain for slice and reviewer attribution even though their date is counted as skipped."""
    items, skipped = [], 0
    for raw in lines:
        try:
            text = raw.decode("utf-8") if isinstance(raw, bytes) else raw
        except UnicodeDecodeError:
            skipped += 1
            continue
        text = text.strip()
        if not text:
            continue
        try:
            obj = json.loads(text)
        except (ValueError, RecursionError):
            obj = None
        if not isinstance(obj, dict) or not valid_record(obj):
            skipped += 1
            continue
        label = obj.get("repo")
        if label is None or label == "":
            label = None
        else:
            label = canonical_repo(label)
            if not isinstance(label, str) or not REPO.fullmatch(label):
                skipped += 1
                continue
        if obj.get("kind") == "run":
            when = started(obj.get("started"))
            local = local_date(when) if when is not None else None
            obj["_utc"], obj["_date"] = when, local
            if local is None:
                skipped += 1
                if obj.get("started") is not None:
                    continue  # Only null or missing timestamps represent undated C03 runs.
        items.append((label, obj))
    return items, skipped


def model_of(obj):
    model = obj.get("model")
    return model if isinstance(model, str) and model else UNKNOWN


def outcome_of(obj):
    outcome = obj.get("outcome")
    return outcome if isinstance(outcome, str) else UNKNOWN


def attempt_of(obj):
    number = obj.get("attempt")
    return number if type(number) is int else None


def slice_key(obj):
    return json.dumps([obj.get("node"), obj.get("slice")])


def known_cost(value):
    """The cost in USD, or None when it is unknown: null, not a number, or not finite."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    try:
        number = float(value)
    except OverflowError:
        return None
    return number if math.isfinite(number) else None


def rate(n, d):
    return n / d if d else None


def first_implementer(impls):
    """The attempt 1 run of a slice, else its lowest-numbered implementer run (the first in file order), or None."""
    for obj in impls:
        if attempt_of(obj) == 1:
            return obj
    numbered = [obj for obj in impls if attempt_of(obj) is not None]
    if numbered:
        return min(numbered, key=attempt_of)
    return impls[0] if impls else None


def reviewed_model(runs, number):
    """The model of the implementer run of the same slice and attempt number that a reviewer reviewed, or unknown."""
    if number is not None:
        for obj in runs:
            if obj.get("role") == "implementer" and attempt_of(obj) == number:
                return model_of(obj)
    return UNKNOWN


class Figures:
    """The counts of one group: a repository, role and model, or one of the all-groups of them."""

    def __init__(self):
        self.runs = 0
        self.outcomes = {}
        self.green = dict.fromkeys(ATTEMPTS, 0)
        self.total = dict.fromkeys(ATTEMPTS, 0)
        self.attempts = 0
        self.fail = dict.fromkeys(FAIL_REASONS, 0)
        self.slices = 0
        self.reached4 = 0
        self.stopped = 0
        self.passed = 0
        self.known = 0
        self.cost = 0.0
        self.reviews = 0
        self.request_changes = 0

    def count(self, outcome):
        self.outcomes[outcome] = self.outcomes.get(outcome, 0) + 1

    def add_attempt(self, outcome, number):
        self.count(outcome)
        if outcome == UNRECORDED:
            return
        self.attempts += 1
        if outcome in self.fail:
            self.fail[outcome] += 1
        if number in self.total:
            self.total[number] += 1
            if outcome == "green":
                self.green[number] += 1

    def add_run(self, outcome):
        self.runs += 1
        self.count(outcome)

    def add_review(self, outcome):
        if outcome == UNRECORDED:
            return
        self.reviews += 1
        if outcome == "request_changes":
            self.request_changes += 1

    def add_slice(self, outcome, reached4, cost):
        self.slices += 1
        if reached4:
            self.reached4 += 1
        if outcome == "stopped":
            self.stopped += 1
        if outcome == "passed":
            self.passed += 1
            if cost is not None:
                self.known += 1
                self.cost += cost


def figures(groups, repo, role, model):
    """The groups a run or slice counts in: its repository and model, its repository's all models, the model over all
    repositories and all repositories' all models. Each is made on first use."""
    keys = {(repo, model), (repo, ALL), (ALL, model), (ALL, ALL)}
    return [groups.setdefault((r, role, m), Figures()) for r, m in keys]


def count_repo(groups, repo, items, since, until):
    """Adds one repository's parsed ledger to the groups, for the runs and slices in the range since..until."""
    by_key, slices = {}, {}
    for obj in items:
        if obj.get("kind") == "run":
            by_key.setdefault(slice_key(obj), []).append(obj)
        elif obj.get("kind") == "slice":
            slices[slice_key(obj)] = obj  # of several slice lines for one slice, the last in the file wins
    for obj in items:
        if obj.get("kind") != "run" or obj["_date"] is None or not since <= obj["_date"] <= until:
            continue
        role, model, outcome = obj.get("role"), model_of(obj), outcome_of(obj)
        if role == "implementer":
            for f in figures(groups, repo, role, model):
                f.add_attempt(outcome, attempt_of(obj))
        elif role == "tester":
            for f in figures(groups, repo, role, model):
                f.add_run(outcome)
        elif role == "reviewer" and obj.get("review") == "slice":
            reviewed = reviewed_model(by_key.get(slice_key(obj), []), attempt_of(obj))
            for f in figures(groups, repo, role, reviewed):
                f.add_review(outcome)
    for key, slice_obj in slices.items():
        runs = by_key.get(key, [])
        dated = [o for o in runs if o["_date"] is not None]
        if not dated:
            continue  # no dated run: the slice is left out
        last = max(dated, key=lambda o: o["_utc"])
        if not since <= last["_date"] <= until:
            continue
        impls = [o for o in runs if o.get("role") == "implementer"]
        first = first_implementer(impls)
        model = model_of(first) if first is not None else UNKNOWN
        reached4 = slice_obj.get("passed_at") == 4 or any(attempt_of(o) == 4 for o in impls)
        cost = known_cost(slice_obj.get("cost_usd"))
        for f in figures(groups, repo, "implementer", model):
            f.add_slice(outcome_of(slice_obj), reached4, cost)


def group_owned(items, configured):
    """Group a ledger's records by owner, counting ambiguity once per row."""
    labels = {label for label, _ in items if label is not None}
    owner = next(iter(configured)) if len(configured) == 1 and len(labels) <= 1 else None
    owned, skipped = {}, 0
    for label, obj in items:
        repo = label if label is not None else owner
        if repo is None:
            # The parser already counted an undated run using the date it assigned.
            if obj["kind"] != "run" or obj["_date"] is not None:
                skipped += 1
        else:
            owned.setdefault(repo, []).append(obj)
    return owned, skipped


def group_row(key, f):
    repo, role, model = key
    row = {"repo": repo, "role": role, "model": model}
    if role == "implementer":
        attempts = {str(n): {"green": f.green[n], "total": f.total[n], "rate": rate(f.green[n], f.total[n])}
                    for n in ATTEMPTS}
        row.update(
            outcomes=dict(sorted(f.outcomes.items())),
            attempts=attempts,
            first_attempt_pass_rate=dict(attempts["1"]),
            fail={r: {"count": f.fail[r], "total": f.attempts, "rate": rate(f.fail[r], f.attempts)}
                  for r in FAIL_REASONS},
            slices={
                "count": f.slices,
                "reached_4": {"count": f.reached4, "rate": rate(f.reached4, f.slices)},
                "stopped": {"count": f.stopped, "rate": rate(f.stopped, f.slices)},
            },
            cost={
                "passed": f.passed,
                "mean_usd": f.cost / f.known if f.known else None,
                "known": f.known,
                "unknown": f.passed - f.known,
            },
        )
    elif role == "reviewer":
        row["reviews"] = {"count": f.reviews, "request_changes": f.request_changes,
                          "rate": rate(f.request_changes, f.reviews)}
    else:
        row.update(runs=f.runs, outcomes=dict(sorted(f.outcomes.items())))
    return row


def stats(root, repos, since, until, *, state_dirs=None, ownership_repos=None):
    """The version-1 object of the figures of the repositories' ledgers under root, for the runs and slices in the range
    since..until (YYYY-MM-DD or dates, both ends included). state_dirs can override a repository's state directory;
    ownership is checked against the selected repositories and, by default, all listed repositories."""
    since, until = day(since), day(until)
    repos = list(dict.fromkeys(canonical_repo(repo) for repo in repos))
    if ownership_repos is None:
        ownership_repos = repo_list(os.path.expanduser("~"))
    population = dict.fromkeys(repos)
    population.update(dict.fromkeys(canonical_repo(repo) for repo in ownership_repos))

    def path_for(repo):
        if state_dirs:
            for name, path in state_dirs.items():
                if canonical_repo(name) == repo:
                    return os.path.join(path, "role-runs.jsonl")
        return ledger_path(root, repo)

    paths_by_repo = {repo: path_for(repo) for repo in population}
    selected = set(repos)
    groups, lines = {}, 0
    snapshots, owners, unreadable = open_ledgers(paths_by_repo, selected)
    for key, snapshot in snapshots.items():
        items, skipped = snapshot
        requested = (selected & owners[key]) - unreadable
        owned, ambiguous = group_owned(items, owners[key])
        lines += skipped + ambiguous
        for repo in requested:
            count_repo(groups, repo, owned.get(repo, ()), since, until)
    return {
        "version": VERSION,
        "since": since.isoformat(),
        "until": until.isoformat(),
        "repos": repos,
        "groups": [group_row(key, groups[key]) for key in sorted(groups)],
        "skipped": {"ledgers": [repo for repo in repos if repo in unreadable], "lines": lines},
    }


def frac(n, d):
    """'n/d (share)' with the share to one decimal, or n/a when d is 0."""
    return "%d/%d (%s)" % (n, d, "%.1f%%" % (100.0 * n / d) if d else "n/a")


def outcomes_text(outcomes):
    return ", ".join("%s %d" % kv for kv in sorted(outcomes.items())) or "none"


def block(g):
    head = "  %s %s" % (g["role"], "all models" if g["model"] == ALL else g["model"])
    if g["role"] == "reviewer":
        r = g["reviews"]
        return [head, "    slice reviews: request_changes %s" % frac(r["request_changes"], r["count"])]
    if g["role"] == "tester":
        return [head, "    runs %d: %s" % (g["runs"], outcomes_text(g["outcomes"]))]
    a, s, c = g["attempts"], g["slices"], g["cost"]
    passes = ["%s %s" % ("1 (first)" if n == "1" else n, frac(a[n]["green"], a[n]["total"]))
              for n in ("1", "2", "3", "4")]
    fails = ["%s %s" % (r, frac(g["fail"][r]["count"], g["fail"][r]["total"])) for r in FAIL_REASONS]
    mean = "n/a" if c["mean_usd"] is None else "$%.3f" % c["mean_usd"]
    return [
        head,
        "    pass by attempt: " + ", ".join(passes),
        "    fail by reason: " + ", ".join(fails),
        "    slices %d: reached attempt 4 %s, stopped %s" % (
            s["count"], frac(s["reached_4"]["count"], s["count"]), frac(s["stopped"]["count"], s["count"])),
        "    cost per completed slice %s (%d passed; %d with a known cost, %d with an unknown cost left out)" % (
            mean, c["passed"], c["known"], c["unknown"]),
        "    outcomes: " + outcomes_text(g["outcomes"]),
    ]


def table(obj):
    sk = obj["skipped"]
    skipped = "skipped: %d malformed, undated, or ambiguously owned line(s)" % sk["lines"]
    if sk["ledgers"]:
        skipped += "; unreadable ledger(s): " + ", ".join(sk["ledgers"])
    out = [
        "attempt stats, %s to %s (local dates; a slice counts in the range of its last run)"
        % (obj["since"], obj["until"]),
        "repositories: " + (", ".join(obj["repos"]) or "none listed"),
        skipped,
    ]
    by_repo = {}
    for g in obj["groups"]:
        by_repo.setdefault(g["repo"], []).append(g)
    sections = [(repo, repo) for repo in obj["repos"]]
    if ALL in by_repo:
        sections.append((ALL, "all repositories"))
    for repo, title in sections:
        out += ["", title]
        if repo in sk["ledgers"]:
            out.append("  ledger unreadable: skipped")
            continue
        rows = sorted(by_repo.get(repo, []), key=lambda g: (g["role"], g["model"] == ALL, g["model"]))
        if not rows:
            out.append("  no role runs in the range")
        for g in rows:
            out += block(g)
    return "\n".join(out) + "\n"


class Parser(argparse.ArgumentParser):
    def error(self, message):
        self.exit(2, "%s: %s\n" % (self.prog, message))


def main(argv):
    ap = Parser(prog="attempt_stats.py", description="The attempt figures of the role-run ledgers for a date range.")
    ap.add_argument("--repo", metavar="owner/name", help="only this listed repository (default: all of them)")
    ap.add_argument("--since", metavar="YYYY-MM-DD", help="the first local date (default: six days before --until)")
    ap.add_argument("--until", metavar="YYYY-MM-DD", help="the last local date (default: today)")
    ap.add_argument("--json", action="store_true", help="print the object of stats() instead of the table")
    a = ap.parse_args(argv)
    dates = {}
    for name in ("since", "until"):
        text = getattr(a, name)
        if text is not None:
            try:
                dates[name] = day(text)
            except ValueError as e:
                ap.error("--%s: %s" % (name, e))
    until = dates.get("until", datetime.date.today())
    since = dates.get("since") or datetime.date.fromordinal(max(until.toordinal() - 6, 1))
    if since > until:
        ap.error("--since %s is after --until %s" % (since, until))
    listed = repo_list(os.path.expanduser("~"))
    selected = canonical_repo(a.repo) if a.repo is not None else None
    if selected is not None and selected not in listed:
        ap.error("--repo %s is not a listed repository (~/.config/noodlebot/repos)" % a.repo)
    repos = [selected] if selected is not None else listed
    root = os.path.abspath(os.environ.get("NOODLEBOT_DATA")
                           or os.path.join(os.path.expanduser("~"), ".local/share/noodlebot"))
    obj = stats(root, repos, since, until, ownership_repos=listed)
    sys.stdout.write(json.dumps(obj, indent=2, sort_keys=True) + "\n" if a.json else table(obj))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
