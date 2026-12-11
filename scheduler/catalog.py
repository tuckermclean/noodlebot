#!/usr/bin/env python3
"""The owner's model catalog (~/.config/noodlebot/catalog.json): its check and its list (S30).

  catalog.py check FILE          OK (exit 0), or one line per problem, each starting with its key path (exit 1)
  catalog.py list FILE [--json]  one line per model, in the file's order: name, pool, harness, model id and tier,
                                 then the efforts, then the cost (the word subscription, or both prices as JSON
                                 writes them); with --json, one JSON list of objects with the keys name, pool,
                                 harness, model, efforts, tier and cost (exit 0). A list of an invalid file prints
                                 the check's problem lines (exit 1).

A file that cannot be read exits 2 with a message on stderr, and so does a profile file that exists but cannot be
read. A pool is the built-in anthropic or codex profile, or a file $HOME/.config/noodlebot/profiles/NAME (S18, S26).
Of a profile file only METERED (T06's key: 1 is on), HARNESS and COOLDOWN (S32: a refused model's hold, in seconds) are
read, never a credential. A model's harness is its pool's, as S26's selection gives it: codex for the built-in codex;
else the file's HARNESS when it names a backend; else SCHED_HARNESS; else claude-code. A problem line never shows a
profile's text or a credential (SPEC principle 4). Standard library only.
"""
import errno
import json
import math
import os
import re
import stat
import sys

VERSION = 1
EFFORTS = ("low", "medium", "high", "xhigh", "max")
TIER_MAX = 6
MODEL_KEYS = ("name", "pool", "model", "efforts", "tier", "cost")
PRICE_KEYS = ("input_usd_per_mtok", "output_usd_per_mtok")
TOKEN_KEYS = ("input", "output")
BACKENDS = ("claude-code", "codex", "fake")   # the harnesses harness.py loads
POOL = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]*")   # a profile file's name: no "/", so no other folder is read
ONE_WORD = re.compile(r"\S+")   # a name, a pool or a model id is one word, so that a list line's words are its fields


class Unusable(Exception):
    """A file or setting that cannot be used: exit 2 with the message on stderr."""


def reject_constant(name):
    raise ValueError("%s is not JSON" % name)


def key_text(k):
    """A key as it shows in a key path: one line, quotes and control characters escaped."""
    return json.dumps(k)[1:-1]


def short(v):
    """A name or pool as it shows in a problem line: at most 60 characters."""
    return v if len(v) <= 60 else v[:57] + "..."


def word(v):
    """True for a string of one or more printable characters with no whitespace. A lone surrogate (no UTF-8 form) and a
    control character are not printable, so a name, pool or model id that passes is printed whole by any line."""
    return isinstance(v, str) and ONE_WORD.fullmatch(v) is not None and v.isprintable()


def price(v):
    """True for a non-negative finite number that is not a boolean (a JSON true is an int in Python)."""
    if type(v) is int:
        return v >= 0
    return type(v) is float and math.isfinite(v) and v >= 0


def profile(pool):
    """The settings of POOL's profile that the catalog reads (METERED, HARNESS and COOLDOWN), or None when POOL is no
    profile: no file, or a path that is not a regular file (never opened: a FIFO would block). The built-in anthropic
    has no file read ({}), and the built-in codex needs none ({}). Unusable when the file exists and cannot be read."""
    if pool == "anthropic":
        return {}
    path = os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "profiles", pool)
    try:
        mode = os.stat(path).st_mode
    except OSError as e:
        if e.errno in (errno.ENOENT, errno.ENOTDIR):
            return {} if pool == "codex" else None
        raise Unusable("cannot read profile %s: %s" % (pool, e.strerror or "unreadable"))
    if not stat.S_ISREG(mode):
        return {} if pool == "codex" else None
    try:
        with open(path, "rb") as f:
            text = f.read().decode("utf-8", errors="replace")
    except OSError as e:
        raise Unusable("cannot read profile %s: %s" % (pool, e.strerror or "unreadable"))
    settings = {}
    for line in text.splitlines():
        line = line.strip()
        k, sep, v = line.partition("=")
        if sep and not line.startswith("#") and k.strip() in ("HARNESS", "METERED", "COOLDOWN"):
            settings[k.strip()] = v.strip()
    return settings


def pools_of(models):
    """{pool: profile(pool)} for each pool name the models give as a profile name (None: no such profile)."""
    found = {}
    for m in models:
        pool = m.get("pool") if isinstance(m, dict) else None
        if isinstance(pool, str) and POOL.fullmatch(pool) and pool not in found:
            found[pool] = profile(pool)
    return found


def harness_of(pool, settings):
    """The harness of a pool, as S26's selection gives it: codex for the built-in codex; else the profile file's HARNESS
    when it names a backend; else SCHED_HARNESS (unset or empty: claude-code)."""
    if pool == "codex":
        return "codex"
    if settings.get("HARNESS") in BACKENDS:
        return settings["HARNESS"]
    default = os.environ.get("SCHED_HARNESS") or "claude-code"
    if default not in BACKENDS:
        raise Unusable("SCHED_HARNESS names no harness (the harnesses are %s)" % ", ".join(BACKENDS))
    return default


def read_catalog(path):
    """(the parsed catalog, None), or (None, its (top) problem line) when it is not valid JSON. Unusable when the file
    cannot be read: missing, a folder, a FIFO or another path that is not a regular file (a FIFO is never opened: it
    would block)."""
    try:
        mode = os.stat(path).st_mode
    except OSError as e:
        raise Unusable("cannot read %s: %s" % (path, e.strerror or "unreadable"))
    if not stat.S_ISREG(mode):
        raise Unusable("cannot read %s: not a regular file" % path)
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError as e:
        raise Unusable("cannot read %s: %s" % (path, e.strerror or "unreadable"))
    try:
        return json.loads(data.decode("utf-8"), parse_constant=reject_constant), None
    except UnicodeDecodeError:
        # the decoder's message names a byte of the file: the kind of problem is named instead
        return None, "(top): not valid JSON: not UTF-8 text"
    except (ValueError, RecursionError) as e:
        return None, "(top): not valid JSON: %s" % e


def efforts_problems(p, e):
    if not isinstance(e, list):
        return ["%s.efforts: not a list" % p]
    if not e:
        return ["%s.efforts: empty, it needs at least one effort" % p]
    problems, seen = [], set()
    for j, v in enumerate(e):
        if not (isinstance(v, str) and v in EFFORTS):
            problems.append("%s.efforts[%d]: not an effort level (low, medium, high, xhigh or max)" % (p, j))
        elif v in seen:
            problems.append("%s.efforts[%d]: duplicate effort %s" % (p, j, v))
        else:
            seen.add(v)
    return problems


def cost_problems(p, c):
    problems = ["%s.cost.%s: unknown key" % (p, key_text(k)) for k in c if k not in PRICE_KEYS]
    for k in PRICE_KEYS:
        if k not in c:
            problems.append("%s.cost.%s: missing" % (p, k))
        elif not price(c[k]):
            problems.append("%s.cost.%s: must be a non-negative number" % (p, k))
    return problems


def model_problems(i, m, names, pools):
    """The problem lines of model I, the parsed entry m. names maps each name seen so far to its index; pools is
    pools_of()."""
    p = "models[%d]" % i
    if not isinstance(m, dict):
        return ["%s: not an object" % p]
    problems = ["%s.%s: unknown key" % (p, key_text(k)) for k in m if k not in MODEL_KEYS]
    problems += ["%s.%s: missing" % (p, k) for k in MODEL_KEYS if k not in m]
    label = short(m["name"]) if word(m.get("name")) else p
    if "name" in m:
        if not word(m["name"]):
            problems.append("%s.name: must be a short label: one printable word with no spaces" % p)
        elif m["name"] in names:
            problems.append("%s.name: duplicate of models[%d].name" % (p, names[m["name"]]))
        else:
            names[m["name"]] = i
    known = None   # (the pool's name, its settings) when the pool is a profile: the cost is compared with METERED then
    if "pool" in m:
        pool = m["pool"]
        if not (isinstance(pool, str) and POOL.fullmatch(pool)):
            problems.append("%s.pool: not a profile name (letters, digits, _, - and . only)" % p)
        elif pools[pool] is None:
            problems.append("%s.pool: unknown pool %s (neither built-in nor a profile file)" % (p, short(pool)))
        else:
            known = (short(pool), pools[pool])
    if "model" in m and not word(m["model"]):
        problems.append("%s.model: must be a model id: one printable word with no spaces" % p)
    if "efforts" in m:
        problems += efforts_problems(p, m["efforts"])
    if "tier" in m and (type(m["tier"]) is not int or not 0 <= m["tier"] <= TIER_MAX):
        problems.append("%s.tier: must be an integer from 0 to %d" % (p, TIER_MAX))
    if "cost" in m:
        c = m["cost"]
        if isinstance(c, dict):
            problems += cost_problems(p, c)
        elif c != "subscription":
            problems.append(
                '%s.cost: must be "subscription" or an object with input_usd_per_mtok and output_usd_per_mtok' % p)
        if known is not None:
            pool_name, settings = known
            metered = settings.get("METERED") == "1"
            if isinstance(c, dict) and not metered:
                problems.append("%s.cost: model %s is metered (a price per million tokens), but its pool %s does not "
                                "set METERED=1" % (p, label, pool_name))
            if c == "subscription" and metered:
                problems.append("%s.cost: model %s is a subscription, but its pool %s sets METERED=1"
                                % (p, label, pool_name))
    return problems


def token_mix_problems(t):
    if not isinstance(t, dict):
        return ["token_mix: not an object"]
    problems = ["token_mix.%s: unknown key" % key_text(k) for k in t if k not in TOKEN_KEYS]
    for k in TOKEN_KEYS:
        if k not in t:
            problems.append("token_mix.%s: missing" % k)
        elif not price(t[k]):
            problems.append("token_mix.%s: must be a non-negative number" % k)
    if all(k in t and price(t[k]) for k in TOKEN_KEYS) and t["input"] == 0 and t["output"] == 0:
        problems.append("token_mix: input and output are both 0, one must be above 0")
    return problems


def catalog_problems(d):
    """The problem lines of the parsed catalog d, in the file format's order; none when it is valid."""
    if not isinstance(d, dict):
        return ["(top): not a JSON object"]
    problems = []
    if "version" not in d:
        problems.append("version: missing")
    elif type(d["version"]) is not int or d["version"] != VERSION:
        problems.append("version: must be the number 1")
    models = d.get("models")
    if "models" not in d:
        problems.append("models: missing")
    elif not isinstance(models, list):
        problems.append("models: not a list")
    elif not models:
        problems.append("models: empty, it needs at least one model")
    else:
        pools = pools_of(models)
        names = {}
        for i, m in enumerate(models):
            problems += model_problems(i, m, names, pools)
    metered = isinstance(models, list) and any(
        isinstance(m, dict) and isinstance(m.get("cost"), dict) for m in models)
    if "token_mix" in d:
        problems += token_mix_problems(d["token_mix"])
    elif metered:
        problems.append("token_mix: missing (a model with a metered cost needs it)")
    problems += ["%s: unknown key" % key_text(k) for k in d if k not in ("version", "models", "token_mix")]
    return problems


def load(path):
    """(the parsed catalog, its problem lines): the lines are empty when the catalog is valid."""
    d, top = read_catalog(path)
    if top is not None:
        return None, [top]
    return d, catalog_problems(d)


def report(problems):
    sys.stdout.write("".join("%s\n" % p for p in problems))
    return 1


def check(path):
    _, problems = load(path)
    if problems:
        return report(problems)
    sys.stdout.write("OK\n")
    return 0


def row_line(r):
    """A model as one line of words: name, pool, harness, model id and tier, then the efforts, then the cost."""
    c = r["cost"]
    cost = c if isinstance(c, str) else " ".join("%s=%s" % (k, json.dumps(c[k])) for k in PRICE_KEYS)
    return " ".join([r["name"], r["pool"], r["harness"], r["model"], str(r["tier"])] + r["efforts"] + [cost])


def listing(path, as_json):
    d, problems = load(path)
    if problems:
        return report(problems)
    pools = pools_of(d["models"])
    rows = [{"name": m["name"], "pool": m["pool"], "harness": harness_of(m["pool"], pools[m["pool"]]),
             "model": m["model"], "efforts": m["efforts"], "tier": m["tier"], "cost": m["cost"]}
            for m in d["models"]]
    if as_json:
        sys.stdout.write(json.dumps(rows) + "\n")
    else:
        sys.stdout.write("".join(row_line(r) + "\n" for r in rows))
    return 0


def main(argv):
    # a line of output cannot fail to encode: a character the locale's encoding lacks is written as an escape
    sys.stdout.reconfigure(errors="backslashreplace")
    op, a = (argv[0], argv[1:]) if argv else ("", [])
    try:
        if op == "check" and len(a) == 1:
            return check(a[0])
        if op == "list" and (len(a) == 1 or (len(a) == 2 and a[1] == "--json")):
            return listing(a[0], len(a) == 2)
    except Unusable as e:
        sys.stderr.write("catalog.py: %s\n" % e)
        return 2
    sys.stderr.write("usage: catalog.py check FILE | catalog.py list FILE [--json]\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
