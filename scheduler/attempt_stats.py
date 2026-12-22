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
that exists but cannot be read is skipped and named in skipped.ledgers. A malformed line, or a run whose started is not
a UTC timestamp, is skipped and counted in skipped.lines. A bad date, an unknown repository or a range that ends before
it starts exits 2 with one line on stderr. Standard library only.
"""
import argparse
import datetime
import json
import math
import os
import re
import sys

VERSION = 1
ALL = "all"
UNKNOWN = "unknown"
UNRECORDED = "unrecorded"
ATTEMPTS = (1, 2, 3, 4)
FAIL_REASONS = ("gate_failed", "review_rejected", "abandoned")
DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}\Z")
STAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|\+00:00)\Z")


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


def read_ledger(path):
    """The byte lines of a ledger: [] when missing, None when it exists but cannot be read."""
    try:
        with open(path, "rb") as f:
            return f.readlines()
    except (FileNotFoundError, NotADirectoryError):
        return []
    except OSError:
        return None


def parse_ledger(lines):
    """The run and slice lines, with dated runs marked by their UTC instant and local date. Malformed records count once;
    undated runs remain for slice and reviewer attribution even though their date is counted as skipped."""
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
        if not isinstance(obj, dict):
            skipped += 1
            continue
        if obj.get("kind") == "run":
            when = started(obj.get("started"))
            local = local_date(when) if when is not None else None
            obj["_utc"], obj["_date"] = when, local
            if local is None:
                obj["_skip_counted"] = True
                skipped += 1
        items.append(obj)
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


def label_repo(obj):
    label = obj.get("repo")
    if isinstance(label, str) and label:
        label = canonical_repo(label)
        return label or None
    return None


def items_for_repo(items, repo, configured, shared):
    """Select owned records from a ledger, counting each ambiguous unlabeled row once."""
    selected, skipped = [], 0
    owner = next(iter(configured)) if len(configured) == 1 else None
    for obj in items:
        label = label_repo(obj)
        if label is not None:
            if label == repo:
                selected.append(obj)
            continue
        if shared or owner is None:
            if not obj.get("_skip_counted"):
                skipped += 1
            continue
        if owner == repo:
            selected.append(obj)
    return selected, skipped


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
    the four-argument root-based call remains the public default."""
    since, until = day(since), day(until)
    selected = []
    seen = set()
    for requested in repos:
        repo = canonical_repo(requested)
        if repo not in seen:
            selected.append((repo, requested))
            seen.add(repo)

    population, population_seen = [], set()
    for requested in (ownership_repos if ownership_repos is not None else repos):
        repo = canonical_repo(requested)
        if repo not in population_seen:
            population.append(repo)
            population_seen.add(repo)
    for repo, _ in selected:
        if repo not in population_seen:
            population.append(repo)
            population_seen.add(repo)

    def path_for(repo):
        if state_dirs:
            for name, path in state_dirs.items():
                if canonical_repo(name) == repo:
                    return os.path.join(path, "role-runs.jsonl")
        return ledger_path(root, repo)

    def path_key(path):
        """Identify aliases without changing the path used to open the selected ledger."""
        try:
            info = os.stat(path)
        except OSError:
            return "path", path
        return "inode", info.st_dev, info.st_ino

    selected_paths = [(repo, path_for(repo)) for repo, _ in selected]
    owners_by_path = {}
    for repo in population:
        owners_by_path.setdefault(path_key(path_for(repo)), set()).add(repo)

    repos = [repo for repo, _ in selected]
    groups, ledgers, lines = {}, [], 0
    paths, seen_paths = [], set()
    for _, path in selected_paths:
        key = path_key(path)
        if key not in seen_paths:
            paths.append((key, path))
            seen_paths.add(key)
    for key, path in paths:
        selected_for_path = [repo for repo, repo_path in selected_paths if path_key(repo_path) == key]
        raw = read_ledger(path)
        if raw is None:
            ledgers.extend(selected_for_path)
            continue
        items, skipped = parse_ledger(raw)
        lines += skipped
        labels = {label_repo(obj) for obj in items}
        labels.discard(None)
        configured = owners_by_path.get(key, set())
        shared = len(configured) > 1 or len(labels) > 1
        for index, repo in enumerate(selected_for_path):
            owned, ambiguous = items_for_repo(items, repo, configured, shared)
            if index == 0:
                lines += ambiguous
            count_repo(groups, repo, owned, since, until)
    return {
        "version": VERSION,
        "since": since.isoformat(),
        "until": until.isoformat(),
        "repos": repos,
        "groups": [group_row(key, groups[key]) for key in sorted(groups)],
        "skipped": {"ledgers": ledgers, "lines": lines},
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
