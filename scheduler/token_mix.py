#!/usr/bin/env python3
"""Read final token totals from recorded session logs and compare them with inference.json's token_mix."""
import argparse
import datetime
import json
import math
import os
from pathlib import Path
import re
import sys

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


def final_records(folder, name):
    """Read unique completion records in the raw format written by this folder's harness."""
    path = folder / "session.jsonl"
    records = {}
    try:
        with path.open("r", encoding="utf-8", errors="replace") as stream:
            for line in stream:
                try:
                    item = json.loads(line)
                except (ValueError, RecursionError):
                    continue
                if not isinstance(item, dict):
                    continue
                if name == "claude-code":
                    if item.get("type") != "result":
                        continue
                elif item.get("type") != "turn.completed":
                    continue
                usage = item.get("usage")
                identity = item.get("uuid")
                if not isinstance(identity, str) or not identity:
                    identity = json.dumps(item, sort_keys=True, separators=(",", ":"))
                records[identity] = usage
    except OSError:
        return []
    return list(records.values())


def totals(folder, name):
    """Complete per-run totals, or None when its harness has no final or any bucket is missing."""
    records = final_records(folder, name)
    if not records:
        return None
    keys = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens") \
        if name == "claude-code" else ("input_tokens", "cache_write_tokens", "cached_input_tokens", "output_tokens")
    result = [0, 0, 0, 0]
    for usage in records:
        if not isinstance(usage, dict):
            return None
        values = [usage.get(key) for key in keys]
        if any(not number(value) for value in values):
            return None
        result = [a + b for a, b in zip(result, values)]
    return result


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
    if not state.is_dir():
        return []
    base = state / repo.split("/", 1)[1] if repo else state
    try:
        roots = [base] if repo else [p for p in base.iterdir() if p.is_dir()]
    except OSError:
        return []
    found = []
    for item in roots:
        if not item.is_dir():
            continue
        try:
            logs = item.rglob("session.jsonl")
            for log in logs:
                try:
                    stamp = datetime.datetime.fromtimestamp(log.stat().st_mtime, datetime.timezone.utc).date()
                except OSError:
                    continue
                if since is not None and stamp < since or until is not None and stamp > until:
                    continue
                found.append(log.parent)
        except OSError:
            continue
    return found


def report(args):
    root = runtime_root()
    logs = session_logs(root, args.repo, args.since, args.until)
    sums = [0, 0, 0, 0]
    complete = incomplete = 0
    for folder in logs:
        result = totals(folder, harness_name(folder))
        if result is None:
            incomplete += 1
        else:
            complete += 1
            sums = [a + b for a, b in zip(sums, result)]
    uncached, writes, reads, output = sums
    all_input = uncached + writes + reads
    mix, default = configured_mix()
    return {"repository": args.repo, "since": args.since.isoformat() if args.since else None,
            "until": args.until.isoformat() if args.until else None, "runs": len(logs), "complete": complete,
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
