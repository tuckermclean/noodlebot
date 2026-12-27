#!/usr/bin/env python3
"""The owner's model policy file (~/.config/noodlebot/models.json): its check, a role's pair (S23) and a rung (S31).

  models.py check FILE [--profile NAME] [--catalog CATALOG]
                                          OK (exit 0), or one line per problem, each starting with its key path (exit 1)
  models.py resolve FILE ROLE             the role's "TIER EFFORT", one line per rung for implementer (exit 0)
  models.py rung FILE --role ROLE --rung K
                                          "LO HI EFFORT LENGTH": rung K (from 0) of ROLE's ladder, LENGTH the ladder's rungs
                                          (exit 0); past the ladder's end, exit 1 with nothing on stdout

A version 2 file (S31) gives each role of version 1 and difficult a ladder of rungs {"tiers": [LO, HI], "effort": E}, with
0 <= LO <= HI <= 6. Its check needs CATALOG, the S30 catalog (scheduler/catalog.py): each rung needs a catalog model whose
tier is in its range and whose efforts include its effort. Without CATALOG its version line says "version 2 needs the
catalog" (the version 1 checks still run on the rest of the file). --profile plays no part in a version 2 file, whose
pools are the catalog's; a version 1 file ignores --catalog. An invalid catalog is reported with each line prefixed
"catalog: " (exit 1); one that cannot be read exits 2.

A file or profile that cannot be read exits 2 with a message on stderr. A FIFO, a device or another path that is neither a
regular file nor a folder is refused before it is opened (opening a FIFO blocks). A problem line names a key path and the
kind of problem; a model value that is no tier is shown in its line (up to 60 characters), a version or an effort value
never is (SPEC principle 4). A profile is the KEY=value file
$HOME/.config/noodlebot/profiles/NAME that the S18 harness reads; only BASE_URL, HARNESS, MODEL, MODEL_HAIKU,
MODEL_SONNET and MODEL_OPUS are read, never a credential. A codex profile (S26: the built-in codex, or a file with
HARNESS=codex) maps a tier by its MODEL_<TIER> key alone, and the built-in codex needs no file. Standard library only.
"""
import importlib.util
import json
import os
import stat
import sys

sys.dont_write_bytecode = True   # the catalog loaded below must not leave bytecode in a deployed checkout

TIERS = ("haiku", "sonnet", "opus")
EFFORTS = ("low", "medium", "high", "xhigh", "max")
ROLES = ("orchestrator", "triage", "tester", "slice_reviewer", "final_reviewer", "pickup")
V2_ROLES = ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer",
            "difficult")
TIER_MAX = 6   # the catalog's tiers run from 0 to 6 (S30)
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


def check_policy(d, name=None, settings=None, models=None):
    """The problem lines of the parsed policy file d, in the file format's order; none when it is valid. A version 2 file
    is checked against the catalog's model entries models (S31). Without them its version line says that it needs the
    catalog, and the version 1 checks run on the rest of it as they always have (S23)."""
    if not isinstance(d, dict):
        return ["(top): not a JSON object"]
    if version_2(d) and models is not None:
        return check_v2(d, models)
    problems = []
    if "version" not in d:
        problems.append("version: missing")
    elif version_2(d):
        problems.append("version: version 2 needs the catalog")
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


def version_2(d):
    """True when the parsed file d says "version": 2 (the number: a JSON true or the string "2" does not)."""
    return isinstance(d, dict) and type(d.get("version")) is int and d["version"] == 2


def qualifies(m, lo, hi, effort):
    """True when the catalog's model entry m (valid: S30) has a tier from LO to HI and EFFORT among its efforts."""
    return lo <= m["tier"] <= hi and effort in m["efforts"]


def v2_rung_problems(path, r):
    """The problem lines of the rung r at key path path (S31): {"tiers": [LO, HI], "effort": E}, 0 <= LO <= HI <= 6."""
    if not isinstance(r, dict):
        return ['%s: not a rung, which is {"tiers": [LO, HI], "effort": E}: a model belongs in the catalog' % path]
    problems = []
    for k in r:
        if k == "model":
            problems.append("%s.model: a rung names tiers, not a model (the models are the catalog's)" % path)
        elif k not in ("tiers", "effort"):
            problems.append("%s.%s: unknown key" % (path, key_text(k)))
    if "tiers" not in r:
        problems.append("%s.tiers: missing" % path)
    elif not (isinstance(r["tiers"], list) and len(r["tiers"]) == 2 and all(type(t) is int for t in r["tiers"])):
        problems.append("%s.tiers: not a list of two integers, [LO, HI]" % path)
    elif not all(0 <= t <= TIER_MAX for t in r["tiers"]):
        problems.append("%s.tiers: outside 0-%d" % (path, TIER_MAX))
    elif r["tiers"][0] > r["tiers"][1]:
        problems.append("%s.tiers: reversed, LO is above HI" % path)
    if "effort" not in r:
        problems.append("%s.effort: missing" % path)
    elif not (isinstance(r["effort"], str) and r["effort"] in EFFORTS):
        problems.append("%s.effort: not an effort level (low, medium, high, xhigh or max)" % path)
    return problems


def check_v2_role(role, v, models):
    """The problem lines of the version 2 role entry v, {"ladder": [rung, ...]} with at least one rung (exactly one for
    difficult). models: the catalog's model entries, or None when the file is checked without a catalog."""
    if not isinstance(v, dict):
        return ["%s: not an object" % role]
    problems = ["%s.%s: unknown key" % (role, key_text(k)) for k in v if k != "ladder"]
    if "ladder" not in v:
        return problems + ["%s.ladder: missing" % role]
    ladder = v["ladder"]
    if not isinstance(ladder, list):
        return problems + ["%s.ladder: not a list" % role]
    if not ladder:
        return problems + ["%s.ladder: empty, it needs at least one rung" % role]
    if role == "difficult" and len(ladder) != 1:
        problems.append("%s.ladder: has %d rungs, it needs exactly one" % (role, len(ladder)))
    before = None   # the tiers of the rung before, when that rung is valid
    for i, r in enumerate(ladder):
        path = "%s.ladder[%d]" % (role, i)
        rung_problems = v2_rung_problems(path, r)
        problems += rung_problems
        if rung_problems:
            before = None
            continue
        lo, hi = r["tiers"]
        if before is not None and (lo < before[0] or hi < before[1]):
            problems.append("%s.tiers: lower than ladder[%d], the rung before: LO and HI are each at least its"
                            % (path, i - 1))
        if models is not None and not any(qualifies(m, lo, hi, r["effort"]) for m in models):
            problems.append("%s: no catalog model has a tier from %d to %d with the rung's effort" % (path, lo, hi))
        before = (lo, hi)
    return problems


def check_v2(d, models=None):
    """The problem lines of the version 2 policy file d (S31), in the file format's order; none when it is valid. models:
    the catalog's model entries, each rung needs one that qualifies for it; None checks the file without the catalog."""
    problems = []
    for role in V2_ROLES:
        if role in d:
            problems += check_v2_role(role, d[role], models)
        else:
            problems.append("%s: missing" % role)
    problems += ["%s: unknown key" % key_text(k) for k in d if k not in ("version",) + V2_ROLES]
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


def is_v2_file(path):
    """True when the policy file at PATH is valid JSON that says "version": 2. An unreadable file, or one that is not JSON,
    is not: the version 1 check reports it, as it always has."""
    try:
        d, top = read_policy(path)
    except Unreadable:
        return False
    return top is None and version_2(d)


def file_problems(path, name=None, settings=None, models=None):
    """(parsed policy file, its problem lines); the lines are empty when the file is valid."""
    d, top = read_policy(path)
    if top is not None:
        return None, [top]
    return d, check_policy(d, name, settings, models)


def catalog_module():
    """scheduler/catalog.py, loaded by its path: this script runs isolated (python3 -I), where its own folder is not on
    sys.path, so an import by name would not find it."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "catalog.py")
    spec = importlib.util.spec_from_file_location("catalog", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def catalog_models(path):
    """(the model entries of the catalog at PATH, None), or (None, its problem lines, each prefixed "catalog: ") when it is
    invalid. Unreadable when it cannot be read."""
    catalog = catalog_module()
    try:
        parsed, problems = catalog.load(path)
    except catalog.Unusable as e:
        raise Unreadable(str(e))
    if problems:
        return None, ["catalog: %s" % p for p in problems]
    return parsed["models"], None


def report(problems):
    """The problem lines on stdout and exit 1; the line OK and exit 0 when there are none."""
    if problems:
        sys.stdout.write("".join("%s\n" % p for p in problems))
        return 1
    sys.stdout.write("OK\n")
    return 0


def check(path, name, catalog=None):
    if is_v2_file(path):
        # S31: --profile plays no part in a version 2 file; with the catalog, its rungs are checked against its models
        models, problems = (None, None) if catalog is None else catalog_models(catalog)
        if problems is None:
            _, problems = file_problems(path, models=models)
        return report(problems)
    settings = load_profile(name) if name is not None else None
    _, problems = file_problems(path, name, settings)
    return report(problems)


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


def rung(path, role, k):
    """The rung K (from 0) of ROLE's ladder in the version 2 policy file at PATH, as "LO HI EFFORT LENGTH" (exit 0), LENGTH
    the ladder's rungs. Exit 1 with the reason on stderr when the file is no valid version 2 file, ROLE is no version 2
    role or K is past the ladder's end (nothing on stdout then)."""
    d, top = read_policy(path)
    if top is not None:
        problems = [top]
    elif not version_2(d):
        problems = ["version: rung needs a version 2 file"]
    else:
        problems = check_v2(d)
    if problems:
        sys.stderr.write("".join("%s\n" % p for p in problems))
        return 1
    if role not in V2_ROLES:
        sys.stderr.write("unknown role %s (roles: %s)\n" % (show(role), ", ".join(V2_ROLES)))
        return 1
    ladder = d[role]["ladder"]
    if k >= len(ladder):
        sys.stderr.write("%s has rungs 0 to %d, so rung %d is past its end\n" % (role, len(ladder) - 1, k))
        return 1
    tiers = ladder[k]["tiers"]
    sys.stdout.write("%d %d %s %d\n" % (tiers[0], tiers[1], ladder[k]["effort"], len(ladder)))
    return 0


def options(a, names):
    """{NAME: VALUE} of the option pairs a (NAME VALUE, ...), each NAME one of names and given at most once; None when a is
    not such a list."""
    if len(a) % 2:
        return None
    opts = {}
    for name, value in zip(a[0::2], a[1::2]):
        if name not in names or name in opts:
            return None
        opts[name] = value
    return opts


def main(argv):
    # a line of output cannot fail to encode: a character the locale's encoding lacks is written as an escape
    sys.stdout.reconfigure(errors="backslashreplace")
    sys.stderr.reconfigure(errors="backslashreplace")
    op, a = (argv[0], argv[1:]) if argv else ("", [])
    try:
        if op == "check" and a:
            opts = options(a[1:], ("--profile", "--catalog"))
            if opts is not None:
                return check(a[0], opts.get("--profile"), opts.get("--catalog"))
        if op == "resolve" and len(a) == 2:
            return resolve(a[0], a[1])
        if op == "rung" and a:
            opts = options(a[1:], ("--role", "--rung"))
            if opts is not None and len(opts) == 2 and opts["--rung"].isascii() and opts["--rung"].isdigit():
                return rung(a[0], opts["--role"], int(opts["--rung"]))
    except Unreadable as e:
        sys.stderr.write("models.py: %s\n" % e)
        return 2
    sys.stderr.write("usage: models.py check FILE [--profile NAME] [--catalog CATALOG] | models.py resolve FILE ROLE | "
                     "models.py rung FILE --role ROLE --rung K\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
