#!/usr/bin/env python3
"""The owner's model policy file (~/.config/noodlebot/models.json): its check and a role's pair (S23).

  models.py check FILE [--profile NAME]   OK (exit 0), or one line per problem, each starting with its key path (exit 1)
  models.py resolve FILE ROLE             the role's "TIER EFFORT", one line per rung for implementer (exit 0)

A file or profile that cannot be read exits 2 with a message on stderr. A FIFO, a device or another path that is neither a
regular file nor a folder is refused before it is opened (opening a FIFO blocks). A problem line names a key path and the
kind of problem; a model value that is no tier is shown in its line (up to 60 characters), a version or an effort value
never is (SPEC principle 4). A profile is the KEY=value file
$HOME/.config/noodlebot/profiles/NAME that the S18 harness reads; only BASE_URL, HARNESS, MODEL, MODEL_HAIKU,
MODEL_SONNET and MODEL_OPUS are read, never a credential. A codex profile (S26: the built-in codex, or a file with
HARNESS=codex) maps a tier by its MODEL_<TIER> key alone, and the built-in codex needs no file. Standard library only.
"""
import json
import os
import stat
import sys

TIERS = ("haiku", "sonnet", "opus")
EFFORTS = ("low", "medium", "high", "xhigh", "max")
ROLES = ("orchestrator", "triage", "tester", "slice_reviewer", "final_reviewer", "pickup")
TIER_KEY = {"haiku": "MODEL_HAIKU", "sonnet": "MODEL_SONNET", "opus": "MODEL_OPUS"}
PROFILE_KEYS = ("BASE_URL", "HARNESS", "MODEL", "MODEL_HAIKU", "MODEL_SONNET", "MODEL_OPUS")


class Unreadable(Exception):
    """A file or profile that cannot be read: exit 2."""


def key_text(k):
    """A key as it shows in a key path: one line, quotes and control characters escaped."""
    return json.dumps(k)[1:-1]


def show(v):
    """A value as one short line of JSON."""
    s = json.dumps(v)
    return s if len(s) <= 60 else s[:57] + "..."


def not_regular(path):
    """True when PATH exists and is neither a regular file nor a folder (a FIFO, a socket, a device): opening it can block or
    never end, so it is refused before it is opened. A path that cannot be stat'ed is left to the open that follows."""
    try:
        mode = os.stat(path).st_mode
    except OSError:
        return False
    return not (stat.S_ISREG(mode) or stat.S_ISDIR(mode))


def load_profile(name):
    """The settings of profile NAME; None for the built-in anthropic profile (native, its file is never read).
    The built-in codex profile needs no file (S26): an absent one is no settings. Its settings hold HARNESS=codex,
    as a file with HARNESS=codex does: the built-in codex is a codex profile whatever its file says."""
    if name == "anthropic":
        return None
    path = os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "profiles", name)
    if not_regular(path):
        raise Unreadable("profile %s: cannot read %s: not a regular file" % (name, path))
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except FileNotFoundError as e:
        if name != "codex":
            raise Unreadable("profile %s: cannot read %s: %s" % (name, path, e.strerror))
        text = ""
    except UnicodeDecodeError:
        # the decoder's message names a byte of the file: the kind of problem is named instead
        raise Unreadable("profile %s: %s is not UTF-8 text" % (name, path))
    except (OSError, ValueError) as e:
        raise Unreadable("profile %s: cannot read %s: %s" % (name, path, getattr(e, "strerror", None) or e))
    settings = {}
    for n, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        k, sep, v = line.partition("=")
        if not sep:
            # the line's text is never printed (SPEC principle 4): a key pasted into a profile must not reach a log
            raise Unreadable("profile %s: %s line %d is not a KEY=value line" % (name, path, n))
        k = k.strip()
        if k in PROFILE_KEYS:
            settings[k] = v.strip()
    if name == "codex":
        settings["HARNESS"] = "codex"
    return settings


def tier_unmapped(settings, tier):
    """True when a profile maps no value for TIER. A codex profile (S26) maps it by its own tier key alone: MODEL and
    BASE_URL play no part. Otherwise a profile with a BASE_URL maps it by its own key or MODEL, and one without maps
    every tier."""
    if settings and settings.get("HARNESS") == "codex":
        return not settings.get(TIER_KEY[tier])
    if not settings or not settings.get("BASE_URL"):
        return False
    return not (settings.get(TIER_KEY[tier]) or settings.get("MODEL"))


def not_tier(key, value):
    """The problem line of a model that is no tier alias; a raw model id has a digit, a slash or a dot."""
    raw = isinstance(value, str) and any(c in "0123456789/." for c in value)
    kind = "a raw model id, not" if raw else "not"
    return "%s: %s is %s a tier alias (haiku, sonnet or opus)" % (key, show(value), kind)


def check_pair(path, v, name, settings):
    """The problems of one {"model", "effort"} pair at key path path (name, settings: the profile, if checked)."""
    if not isinstance(v, dict):
        return ["%s: not an object" % path]
    problems = ["%s.%s: unknown key" % (path, key_text(k)) for k in v if k not in ("model", "effort")]
    if "model" not in v:
        problems.append("%s.model: missing" % path)
    elif not (isinstance(v["model"], str) and v["model"] in TIERS):
        problems.append(not_tier(path + ".model", v["model"]))
    elif name is not None and tier_unmapped(settings, v["model"]):
        problems.append("%s.model: tier %s is not mapped by profile %s" % (path, v["model"], name))
    if "effort" not in v:
        problems.append("%s.effort: missing" % path)
    elif not (isinstance(v["effort"], str) and v["effort"] in EFFORTS):
        problems.append("%s.effort: not an effort level (low, medium, high, xhigh or max)" % path)
    return problems


def check_implementer(v, name, settings):
    """The problems of the implementer entry: {"ladder": [pair, ...]} with at least one rung."""
    if not isinstance(v, dict):
        return ["implementer: not an object"]
    problems = ["implementer.%s: unknown key" % key_text(k) for k in v if k != "ladder"]
    if "ladder" not in v:
        return problems + ["implementer.ladder: missing"]
    if not isinstance(v["ladder"], list):
        return problems + ["implementer.ladder: not a list"]
    if not v["ladder"]:
        return problems + ["implementer.ladder: empty, it needs at least one rung"]
    for i, rung in enumerate(v["ladder"]):
        problems += check_pair("implementer.ladder[%d]" % i, rung, name, settings)
    return problems


def check_policy(d, name=None, settings=None):
    """The problem lines of the parsed policy file d, in the file format's order; none when it is valid."""
    if not isinstance(d, dict):
        return ["(top): not a JSON object"]
    problems = []
    if "version" not in d:
        problems.append("version: missing")
    elif type(d["version"]) is not int or d["version"] != 1:
        problems.append("version: must be the number 1")
    for role in ROLES:
        if role in d:
            problems += check_pair(role, d[role], name, settings)
        else:
            problems.append("%s: missing" % role)
    if "implementer" in d:
        problems += check_implementer(d["implementer"], name, settings)
    else:
        problems.append("implementer: missing")
    problems += ["%s: unknown key" % key_text(k) for k in d if k not in ("version", "implementer") + ROLES]
    return problems


def read_policy(path):
    """(parsed file, None), or (None, the (top) problem line) when it is not valid JSON; Unreadable if unreadable."""
    if not_regular(path):
        raise Unreadable("cannot read %s: not a regular file" % path)
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError as e:
        raise Unreadable("cannot read %s: %s" % (path, e.strerror or e))
    try:
        return json.loads(data.decode("utf-8")), None
    except UnicodeDecodeError:
        # the decoder's message names a byte of the file: the kind of problem is named instead
        return None, "(top): not valid JSON: not UTF-8 text"
    except (ValueError, RecursionError) as e:
        return None, "(top): not valid JSON: %s" % e


def file_problems(path, name=None, settings=None):
    """(parsed policy file, its problem lines); the lines are empty when the file is valid."""
    d, top = read_policy(path)
    if top is not None:
        return None, [top]
    return d, check_policy(d, name, settings)


def check(path, name):
    settings = load_profile(name) if name is not None else None
    _, problems = file_problems(path, name, settings)
    if problems:
        sys.stdout.write("".join("%s\n" % p for p in problems))
        return 1
    sys.stdout.write("OK\n")
    return 0


def role_pair(path, role):
    """(model, effort) of the session role ROLE in the policy file at PATH: the pair a session of that role runs with
    (S23, the backend's; the same rules as resolve). ValueError, with no text of the file in it, when the file is not
    valid or ROLE is not a session role (the implementer has a ladder, not one pair); Unreadable when it cannot be read."""
    d, problems = file_problems(path)
    if problems or role not in ROLES:
        raise ValueError("no session pair")
    return d[role]["model"], d[role]["effort"]


def resolve(path, role):
    d, problems = file_problems(path)
    if problems:
        sys.stderr.write("".join("%s\n" % p for p in problems))
        return 1
    if role == "implementer":
        rungs = d["implementer"]["ladder"]
    elif role in ROLES:
        rungs = [d[role]]
    else:
        sys.stderr.write("unknown role %s (roles: %s, implementer)\n" % (show(role), ", ".join(ROLES)))
        return 1
    sys.stdout.write("".join("%s %s\n" % (r["model"], r["effort"]) for r in rungs))
    return 0


def main(argv):
    op, a = (argv[0], argv[1:]) if argv else ("", [])
    try:
        if op == "check" and (len(a) == 1 or (len(a) == 3 and a[1] == "--profile")):
            return check(a[0], a[2] if len(a) == 3 else None)
        if op == "resolve" and len(a) == 2:
            return resolve(a[0], a[1])
    except Unreadable as e:
        sys.stderr.write("models.py: %s\n" % e)
        return 2
    sys.stderr.write("usage: models.py check FILE [--profile NAME] | models.py resolve FILE ROLE\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
