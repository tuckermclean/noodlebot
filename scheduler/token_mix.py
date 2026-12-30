#!/usr/bin/env python3
"""Read final token totals from recorded session logs and compare them with inference.json's token_mix."""
import argparse
import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import harness

DEFAULT = {"input": 3, "output": 1}
OWNER_REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\Z")


def date_arg(value):
    try:
        return datetime.date.fromisoformat(value)
    except ValueError:
        raise argparse.ArgumentTypeError("date must be YYYY-MM-DD") from None


def number(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def runtime_root():
    default = os.path.join(os.path.expanduser("~"), ".local/share/noodlebot")
    return Path(os.path.abspath(os.environ.get("NOODLEBOT_DATA") or default))


def harness_name(folder):
    path = folder / "harness"
    try:
        if path.is_file():
            name = path.read_text(encoding="utf-8").strip()
            if name in ("claude-code", "codex"):
                return name
    except (OSError, UnicodeError):
        pass
    return "claude-code"


def attempts(log, name):
    """Pair raw byte boundaries with the UTC start times recorded by run-session."""
    folder = log.parent
    fallback = log.stat().st_mtime
    try:
        stamps = [int(line.split()[0]) for line in (folder / "profiles").read_bytes().splitlines()]
        offsets = [int(line) for line in (folder / "profiles.pos").read_bytes().splitlines()]
        if not offsets or offsets[0] != 0 or offsets != sorted(offsets) or offsets[-1] > log.stat().st_size:
            raise ValueError
        if len(stamps) != len(offsets):
            stamps = [fallback] * len(offsets)
    except (ValueError, IndexError, OSError):
        stamps, offsets = [fallback], [0]
    starts = dict(zip(offsets, stamps))
    if name == "codex":
        offsets = harness._load(name)._attempt_starts(str(folder)) or offsets
    try:
        last = int((folder / "target.pos").read_bytes())
        if offsets[-1] < last <= log.stat().st_size:
            offsets.append(last)
    except (OSError, ValueError):
        pass
    with log.open("rb") as stream:
        for index, start in enumerate(offsets):
            end = offsets[index + 1] if index + 1 < len(offsets) else None
            try:
                day = datetime.datetime.fromtimestamp(starts.get(start, fallback), datetime.timezone.utc).date()
            except (ValueError, OverflowError, OSError):
                day = datetime.datetime.fromtimestamp(fallback, datetime.timezone.utc).date()
            yield day, stream.read(end - start if end is not None else -1)


def totals(raw, name, seen):
    """Use the backend's result events and the corresponding raw final usage buckets."""
    backend = harness._load(name)
    reader = backend._Reader(None) if name == "codex" else None
    keys = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens") \
        if name == "claude-code" else ("input_tokens", "cache_write_tokens", "cached_input_tokens", "output_tokens")
    result = [0, 0, 0, 0]
    found = False
    repeated = set()
    for line in raw.splitlines():
        events = reader.feed(line) if reader else backend.translate(line.decode("utf-8", "replace"))
        if not any(event.get("type") == "result" for event in events):
            continue
        item = json.loads(line)
        if item.get("type") not in ("result", "turn.completed"):
            return None
        identity = item.get("uuid")
        if not reader and not identity:
            digest = hashlib.sha256(line).digest()
            if digest in repeated:
                continue
            repeated.add(digest)
        if isinstance(identity, str) and identity in seen:
            continue
        found = True
        usage = item.get("usage")
        if not isinstance(usage, dict):
            return None
        values = [usage.get(key) for key in keys]
        if any(not number(value) for value in values):
            return None
        if isinstance(identity, str) and identity:
            seen.add(identity)
        result = [a + b for a, b in zip(result, values)]
    return result if found else None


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


def session_logs(root, repo, since, until):
    state = root / "state"
    base = state / repo.split("/", 1)[1] if repo else state
    seen = set()
    for log in base.rglob("session.jsonl"):
        name = harness_name(log.parent)
        try:
            for index, (day, raw) in enumerate(attempts(log, name)):
                if since and day < since or until and day > until:
                    continue
                identity = (name, index, hashlib.sha256(raw).digest())
                if raw and identity in seen:
                    continue
                seen.add(identity)
                yield name, raw
        except OSError:
            continue


def report(args):
    root = runtime_root()
    logs = session_logs(root, args.repo, args.since, args.until)
    sums = [0, 0, 0, 0]
    complete = incomplete = 0
    seen = set()
    for name, raw in logs:
        result = totals(raw, name, seen)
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
    if args.repo is not None and not OWNER_REPO.fullmatch(args.repo):
        parser.error("--repo must be owner/name")
    if args.since is not None and args.until is not None and args.since > args.until:
        parser.error("--since must not be after --until")
    data = report(args)
    sys.stdout.write(json.dumps(data, sort_keys=True) + "\n" if args.json else text(data))
    return 0


if __name__ == "__main__":
    sys.exit(main())
