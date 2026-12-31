#!/usr/bin/env python3
"""Read final token totals from recorded session logs and compare them with inference.json's token_mix."""
import argparse
from collections import Counter
import datetime
import json
import os
from pathlib import Path
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import harness
from attempt_stats import repo_list

harness_targets = harness._targets()

DEFAULT = {"input": 3, "output": 1}
OWNER_REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\Z")


def date_arg(value):
    try:
        return datetime.date.fromisoformat(value)
    except ValueError:
        raise argparse.ArgumentTypeError("date must be YYYY-MM-DD") from None


def number(value):
    # Comparing, unlike math.isfinite, cannot overflow on an integer too large for a float; NaN fails it too.
    return type(value) in (int, float) and 0 <= value <= sys.float_info.max


def runtime_root():
    default = os.path.join(os.path.expanduser("~"), ".local/share/noodlebot")
    return Path(os.path.abspath(os.environ.get("NOODLEBOT_DATA") or default))


def attempts(log, name):
    """Pair surviving byte ranges with the UTC start times recorded by run-session."""
    folder = log.parent
    stat = log.stat()
    try:
        stamps = [int(line.split()[0]) for line in (folder / "profiles").read_bytes().splitlines()]
    except (ValueError, IndexError, OSError):
        stamps = []
    claude = harness._load("claude-code")
    positions = claude._offsets(folder / "profiles.pos") or [0]
    if len(stamps) != len(positions):
        stamps = [stat.st_mtime] * len(positions)
    # Fresh starts can truncate the log. Drop overwritten offsets and their dates together.
    starts = {}
    for i, (lo, hi) in enumerate(claude._owned(positions)):
        # Consecutive equal starts mean an empty attempt. Returning to the same offset
        # after a larger start means the old attempt's bytes were overwritten.
        if lo == hi and positions[i + 1] != lo:
            continue
        if lo <= stat.st_size and (hi is None or lo <= hi):
            starts.setdefault(lo, []).append(stamps[i])
    offsets = Counter({pos: len(dates) for pos, dates in starts.items()})
    if name == "codex":
        # Foreground resumes can have their own boundaries without a new profile record.
        boundaries = harness._load(name)._attempt_starts(folder)
        if boundaries:
            offsets = Counter({pos: offsets[pos] or 1 for pos in boundaries if pos <= stat.st_size})
    records = harness_targets._attempt_docs(harness_targets._attempts_bytes(folder))
    if records:
        # Each surviving attempt id owns a range, even when it wrote no bytes. Profile and
        # target records can describe the same start, so merge their counts by maximum.
        surviving = records[harness_targets._replaced(records, stat.st_size):]
        by_id = {d["attempt"]: d["offset"] for d in surviving}
        offsets |= Counter(by_id.values())
    else:
        try:
            last = int((folder / "target.pos").read_bytes())
            if 0 <= last <= stat.st_size:
                offsets.setdefault(last, 1)
        except (OSError, ValueError):
            pass
    offsets.setdefault(0, 1)
    stamp = stat.st_mtime
    boundaries = []
    for start in sorted(starts.keys() | offsets.keys()):
        dates = starts.get(start, [])
        if dates:
            stamp = dates[-1]
        count = offsets[start]
        if count:
            # Keep the latest surviving dates. Foreground resumes inherit the last known date.
            dates = dates[-count:]
            dates.extend([stamp] * (count - len(dates)))
            boundaries.extend((start, date) for date in dates)
    boundaries.append((stat.st_size, None))
    for (start, stamp), (end, _) in zip(boundaries, boundaries[1:]):
        try:
            day = datetime.datetime.fromtimestamp(stamp, datetime.timezone.utc).date()
        except (ValueError, OverflowError, OSError):
            day = datetime.datetime.fromtimestamp(stat.st_mtime, datetime.timezone.utc).date()
        yield day, start, end


def _anonymous(d):
    """A result line with neither a UUID nor a session_id: its identical line is the only identity it has."""
    return not isinstance(d.get("uuid"), str) and not (isinstance(d.get("session_id"), str) and d["session_id"])


def totals(folder, name, start, end):
    """Use the harness's final totals, including its replay and cumulative resume accounting."""
    if not isinstance(name, str) or name not in harness_targets.TARGET_ADAPTERS:
        return None
    if name == "claude-code" and start:
        # A result UUID identifies a replay anywhere in this log, even without a session_id
        # or when the original attempt falls outside the date filter. So does an identical line
        # of a result with neither UUID nor session_id (the adapter's identical-line rule, across attempts).
        adapter = harness_targets._target_module(name)
        data = adapter._log(folder)
        current = adapter._results(data[start:end])
        if not current or adapter._untrusted(data[start:end]):
            return None
        previous = adapter._results(data[:start])
        seen = {d["uuid"] for d, _ in previous if isinstance(d.get("uuid"), str)}
        bare = {json.dumps(d, sort_keys=True) for d, _ in previous if _anonymous(d)}
        current = [(d, cost) for d, cost in current
                   if not (isinstance(d.get("uuid"), str) and d["uuid"] in seen)
                   and not (_anonymous(d) and json.dumps(d, sort_keys=True) in bare)]
        # Only the same conversation supplies a baseline for cumulative modelUsage.
        prior = adapter._distinct([d for d, _ in adapter._same_conversation(previous, current)])
        fresh = adapter._distinct(prior + [d for d, _ in current])[len(prior):]
        tokens = adapter._tokens(fresh, prior)
    else:
        evidence, reason = harness_targets._usage_of(name, folder, start, end)
        if reason or not evidence or not evidence.get("ended"):
            return None
        tokens = evidence["tokens"]
    counts = [tokens.get(k) for k in ("input", "cache_write", "cache_read", "output")]
    return counts if all(type(n) is int and n >= 0 for n in counts) else None


def configured_mix():
    path = Path(os.path.expanduser("~")) / ".config/noodlebot/inference.json"
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return dict(DEFAULT), True
    except (OSError, ValueError, UnicodeError, RecursionError):
        return None, False
    if not isinstance(value, dict) or "token_mix" not in value:
        return dict(DEFAULT), True
    mix = value["token_mix"]
    if not isinstance(mix, dict) or set(mix) != {"input", "output"} \
            or any(not number(mix.get(k)) for k in ("input", "output")) \
            or mix["input"] + mix["output"] == 0:
        return None, False
    return {"input": mix["input"], "output": mix["output"]}, False


def review_copy(log):
    """Only the current review head can be a copy of the unit's still-present log."""
    unit = log.parent.parent
    original = unit / log.name
    if not original.is_file():
        return False
    size = log.stat().st_size
    for marker in ("sha", "head"):
        try:
            head = (unit / marker).read_text(encoding="utf-8").strip()
        except FileNotFoundError:
            continue
        if head != log.parent.name:
            return False
        break
    else:
        # Older reviews lack a head marker. An empty prefix is no evidence of a copy.
        if not size:
            return False
    with original.open("rb") as source:
        return source.read(size) == log.read_bytes()


def session_logs(root, repo, since, until):
    state = root / "state"
    base = state / repo.split("/", 1)[1] if repo else state
    for log in base.rglob("session.jsonl"):
        folder = log.parent
        if not log.is_file():
            continue
        try:
            launch = harness.target_launch(folder)
            name = launch.get("harness") if launch else harness.state_backend(folder).NAME
            # review_ended copies the unit log to review/<number>/<head> without its harness or dates.
            # Match only that unit, before date filtering, even if the original has since grown.
            if folder.parent.parent.name == "review" and folder.parent.name.isdigit():
                if review_copy(log):
                    continue
                if not launch and not (folder / "harness").exists():
                    with log.open("rb") as stream:
                        if b'"thread.started"' in stream.readline():
                            name = "codex"
            for day, start, end in attempts(log, name):
                if since and day < since or until and day > until:
                    continue
                yield totals(folder, name, start, end)
        except (OSError, ValueError, harness_targets.TargetError) as e:
            sys.stderr.write("token_mix.py: could not read %s (%s)\n" % (log, type(e).__name__))


def report(args):
    root = runtime_root()
    logs = session_logs(root, args.repo, args.since, args.until)
    sums = [0, 0, 0, 0]
    complete = incomplete = 0
    for result in logs:
        if result is None:
            incomplete += 1
        else:
            complete += 1
            sums = [a + b for a, b in zip(sums, result)]
    uncached, writes, reads, output = sums
    all_input = uncached + writes + reads
    mix, default = configured_mix()
    return {"repository": args.repo, "since": args.since.isoformat() if args.since else None,
            "until": args.until.isoformat() if args.until else None, "runs": complete + incomplete, "complete": complete,
            "incomplete": incomplete, "uncached_input": uncached, "cache_writes": writes, "cache_reads": reads,
            "output": output, "cache_read_share": reads / all_input if all_input else 0.0,
            "observed": {"input": uncached + writes, "output": output}, "configured": mix, "default": default}


def text(data):
    configured = data["configured"]
    if configured is None:
        setting = "unavailable"
    else:
        setting = "%s input to %s output%s" % (configured["input"], configured["output"],
                                                " (default)" if data["default"] else "")
    return ("Runs read: {runs} ({complete} complete, {incomplete} incomplete)\n"
            "Uncached input: {uncached_input}\nCache writes: {cache_writes}\nCache reads: {cache_reads}\n"
            "Output: {output}\nCache read share of all input: {cache_read_share:.1%}\n"
            "Observed mix: {observed[input]} input to {observed[output]} output\n"
            "Configured token_mix: {setting}\n").format(setting=setting, **data)


def main(argv=None):
    parser = argparse.ArgumentParser(prog="token_mix.py", allow_abbrev=False)
    parser.add_argument("--repo", help="limit the report to one owner/name repository")
    parser.add_argument("--since", type=date_arg, help="include logs on or after this UTC date")
    parser.add_argument("--until", type=date_arg, help="include logs on or before this UTC date")
    parser.add_argument("--json", action="store_true", help="print one JSON object")
    args = parser.parse_args(argv)
    if args.repo is not None and (not OWNER_REPO.fullmatch(args.repo)
                                  or any(part in (".", "..") for part in args.repo.split("/"))):
        parser.error("--repo must be owner/name")
    if args.repo is not None:
        name = args.repo.split("/", 1)[1]
        owners = [repo for repo in repo_list(Path.home()) if repo.split("/", 1)[1] == name]
        if owners != [args.repo]:
            parser.error("--repo must identify a unique listed repository")
    if args.since is not None and args.until is not None and args.since > args.until:
        parser.error("--since must not be after --until")
    data = report(args)
    sys.stdout.write(json.dumps(data, sort_keys=True) + "\n" if args.json else text(data))
    return 0


if __name__ == "__main__":
    sys.exit(main())
