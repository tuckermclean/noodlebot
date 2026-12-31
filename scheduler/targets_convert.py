"""scheduler/targets.py convert (S49-AC-2): a candidate inference.json from the model policy, the catalog and the profiles.

targets.py loads this file by path for convert only; run(arguments) is the entry. The checks of the candidate and of a
credential reference are targets.py's own. No credential file is opened and no input is modified. Standard library only.
"""
import errno
import importlib.util
import json
import math
import os
import re
import stat
import sys
import tempfile

sys.dont_write_bytecode = True


def sibling(name):
    """scheduler/<name>.py loaded by path (the script runs with python3 -I, so its folder is not on sys.path)."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


core = sibling("targets")
EFFORTS, NAME, RATE_KEYS, ROLES, VERSION = core.EFFORTS, core.NAME, core.RATE_KEYS, core.ROLES, core.VERSION
Unreadable = core.Unreadable
endpoint_ok, nonneg, parse, read, show, validate, word = (
    core.endpoint_ok, core.nonneg, core.parse, core.read, core.show, core.validate, core.word)

# --- conversion (S49-AC-2) ---------------------------------------------------------------------------------------------

CONVERT_OPTS = ("--policy", "--catalog", "--profiles", "--order", "--choices", "--out")
CHOICES_KEYS = ("models", "billing", "credentials", "efforts", "roles", "ladder")
TIERS = ("haiku", "sonnet", "opus")
TIER_KEYS = {"haiku": "MODEL_HAIKU", "sonnet": "MODEL_SONNET", "opus": "MODEL_OPUS"}
PROFILE_NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]*")
BACKENDS = ("claude-code", "codex", "fake")
SERVICE_CLAUDE = "claude"
FORBIDDEN_EFFORTS = ("low", "medium", "high", "xhigh")
# the keys a codex profile does not take (harness.py refuses them); MODEL is refused there too, but is only noted here
CODEX_KEYS_REFUSED = ("AUTH", "BASE_URL", "TOKEN_FILE", "MODEL_SUBAGENT")
OAUTH_FILE = "~/.config/noodlebot/oauth-token"


class ConvertError(Exception):
    """An input the converter cannot use (exit 2); the message shows no text of a file."""


class Needs(Exception):
    """Choices the owner must make, or a name collision (exit 1): lines go to stdout."""

    def __init__(self, lines):
        self.lines = tuple(lines)
        super().__init__("; ".join(self.lines))


def ask(asks, path, text):
    """Record one ambiguity at choices PATH; the first reason for a path is kept."""
    if path not in asks:
        asks[path] = text


def real(p):
    return os.path.realpath(os.path.abspath(p))


def same_path(a, b):
    if real(a) == real(b):
        return True
    try:
        return os.path.samefile(a, b)
    except OSError:
        return False


def refuse_out(out, protect, profiles_dir):
    """Exit 2 when --out lies inside the profiles folder, is the oauth-token file or is one of the protected files."""
    out_r, prof_r = real(out), real(profiles_dir)
    if out_r == prof_r or (prof_r != os.sep and out_r.startswith(prof_r + os.sep)):
        raise ConvertError("--out lies inside the profiles folder")
    if same_path(out, expand_path(OAUTH_FILE)):
        raise ConvertError("--out is the anthropic profile's oauth-token file")
    for p in protect:
        if p is not None and same_path(out, p):
            raise ConvertError("--out is one of the input files")


def expand_path(p):
    return os.path.join(os.environ.get("HOME", ""), p[2:]) if p.startswith("~/") else p


def sanitize_name(s):
    """A generated target name: every character outside NAME becomes "_", and the first one is made a name start."""
    out = "".join(c if (("A" <= c <= "Z") or ("a" <= c <= "z") or ("0" <= c <= "9") or c in "_.-") else "_"
                  for c in s)
    if not out or not (out[0].isascii() and (out[0].isalnum() or out[0] == "_")):
        out = "_" + out
    return out


def rates_problem(v):
    if not isinstance(v, dict) or getattr(v, "dups", ()):
        return True
    if any(k not in RATE_KEYS for k in v):
        return True
    for k in RATE_KEYS:
        if k in v and not nonneg(v[k]):
            return True
    return any(k not in v for k in ("input_usd_per_mtok", "output_usd_per_mtok"))


def clean_rates(v):
    return {k: v[k] for k in RATE_KEYS if k in v}


def choice_ref(v):
    problems = []
    r = core.ref(problems, "credentials", v)
    if problems or r is None:
        raise ConvertError("choices: an invalid credential reference")
    kind, val = r
    if kind == "file":
        return {"file": val}
    if kind == "env":
        return {"env": val}
    if kind == "native":
        return {"native": True}
    return {"none": True}


def parse_choices(data):
    """The normalized choices file; ConvertError on anything malformed, naming no value of the file."""
    d, top = parse(data)
    if top is not None or not isinstance(d, dict) or getattr(d, "dups", ()):
        raise ConvertError("choices: not a JSON object")
    if any(k not in CHOICES_KEYS for k in d):
        raise ConvertError("choices: unknown key")
    out = {"models": {}, "billing": {}, "credentials": {}, "efforts": {}, "roles": {}, "ladder": None}
    if "models" in d:
        m = d["models"]
        if not isinstance(m, dict) or getattr(m, "dups", ()):
            raise ConvertError("choices.models: must be an object")
        for pool, tiers in m.items():
            if not isinstance(tiers, dict) or getattr(tiers, "dups", ()):
                raise ConvertError("choices.models: must be an object per pool")
            for tier, model in tiers.items():
                if tier not in TIERS or not word(model):
                    raise ConvertError("choices.models: an invalid tier or model id")
            out["models"][pool] = dict(tiers)
    if "billing" in d:
        b = d["billing"]
        if not isinstance(b, dict) or getattr(b, "dups", ()):
            raise ConvertError("choices.billing: must be an object")
        for pool, r in b.items():
            if r == "subscription":
                out["billing"][pool] = "subscription"
            elif rates_problem(r):
                raise ConvertError('choices.billing: must be rates or "subscription"')
            else:
                out["billing"][pool] = clean_rates(r)
    if "credentials" in d:
        c = d["credentials"]
        if not isinstance(c, dict) or getattr(c, "dups", ()):
            raise ConvertError("choices.credentials: must be an object")
        for pool, r in c.items():
            out["credentials"][pool] = choice_ref(r)
    if "efforts" in d:
        e = d["efforts"]
        if not isinstance(e, dict) or getattr(e, "dups", ()):
            raise ConvertError("choices.efforts: must be an object")
        for pool, m in e.items():
            if not isinstance(m, dict) or getattr(m, "dups", ()):
                raise ConvertError("choices.efforts: must be an object per pool")
            for old, new in m.items():
                if old not in EFFORTS or new not in EFFORTS:
                    raise ConvertError("choices.efforts: an invalid effort")
            out["efforts"][pool] = dict(m)
    if "roles" in d:
        r = d["roles"]
        if not isinstance(r, dict) or getattr(r, "dups", ()):
            raise ConvertError("choices.roles: must be an object")
        for role, b in r.items():
            if role not in ROLES:
                raise ConvertError("choices.roles: unknown role")
            if not isinstance(b, dict) or getattr(b, "dups", ()):
                raise ConvertError("choices.roles: a binding must be target or rung")
            if set(b) == {"target"}:
                if not word(b["target"]):
                    raise ConvertError("choices.roles: an invalid target name")
                out["roles"][role] = {"target": b["target"]}
            elif set(b) == {"rung"}:
                if type(b["rung"]) is not int or b["rung"] < 1:
                    raise ConvertError("choices.roles: an invalid rung")
                out["roles"][role] = {"rung": b["rung"]}
            else:
                raise ConvertError("choices.roles: a binding must be target or rung")
    if "ladder" in d:
        l = d["ladder"]
        if not isinstance(l, list) or not l:
            raise ConvertError("choices.ladder: must be a non-empty list of rungs")
        rungs = []
        for rung in l:
            if not isinstance(rung, list) or not rung:
                raise ConvertError("choices.ladder: a rung must be a non-empty list of target names")
            got = []
            for name in rung:
                if not word(name) or name in got:
                    raise ConvertError("choices.ladder: an invalid or repeated target name")
                got.append(name)
            rungs.append(tuple(got))
        out["ladder"] = tuple(rungs)
    return out


def choices_file_refs(ch):
    return [expand_path(r["file"]) for r in ch["credentials"].values() if "file" in r]


def load_profile_c(name, profiles_dir):
    """(the profile's settings, the file path or None): the converter's own loader, from --profiles DIR."""
    if name == "anthropic":
        return {}, None
    if not PROFILE_NAME.fullmatch(name):
        raise ConvertError("profile name is not valid")
    path = os.path.join(profiles_dir, name)
    try:
        mode = os.stat(path).st_mode
    except OSError as e:
        if name == "codex":
            return {"HARNESS": "codex"}, None
        raise ConvertError("profile %s: cannot read %s: %s" % (show(name), path, e.strerror or "unreadable"))
    if not stat.S_ISREG(mode):
        raise ConvertError("profile %s: cannot read %s: not a regular file" % (show(name), path))
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except OSError as e:
        raise ConvertError("profile %s: cannot read %s: %s" % (show(name), path, e.strerror or "unreadable"))
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise ConvertError("profile %s: %s is not UTF-8 text" % (show(name), path))
    settings = {}
    for n, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        k, sep, v = line.partition("=")
        if not sep:
            raise ConvertError("profile %s: %s line %d is not a KEY=value line" % (show(name), path, n))
        settings[k.strip()] = v.strip()
    check_profile(name, settings)
    # a blank value is an unset key to the running loop; check_profile has refused the keys a codex profile may not have
    settings = {k: v for k, v in settings.items() if v != ""}
    if name == "codex":
        settings["HARNESS"] = "codex"
    return settings, path


def check_profile(name, settings):
    """Refuse what the running loop refuses or would read differently; the message names no value of the file."""
    named = settings.get("HARNESS", "")
    if (named and named not in BACKENDS) or (name == "codex" and named not in ("", "codex")):
        raise ConvertError("profile %s: HARNESS names no harness this profile can run" % show(name))
    if settings.get("METERED", "") not in ("", "0", "1"):
        raise ConvertError("profile %s: METERED must be 0 or 1" % show(name))
    if name == "codex" or named == "codex":
        if settings.get("METERED") == "1":
            raise ConvertError("profile %s: the codex harness takes no METERED=1" % show(name))
        for key in CODEX_KEYS_REFUSED:
            if key in settings:
                raise ConvertError("profile %s: the codex harness takes no %s key" % (show(name), key))
    elif settings.get("AUTH", "") not in ("", "oauth", "api-key", "none"):
        raise ConvertError("profile %s: AUTH is not oauth, api-key or none" % show(name))
    url = settings.get("BASE_URL", "")
    if url and not endpoint_ok(url):
        raise ConvertError("profile %s: BASE_URL is not an http or https URL" % show(name))


def catalog_profile(catalog, profiles_dir, pool):
    """catalog.py's profile(), reading the --profiles folder instead of the one under HOME."""
    if pool == "anthropic":
        return {}
    absent = {} if pool == "codex" else None
    path = os.path.join(profiles_dir, pool)
    try:
        if not stat.S_ISREG(os.stat(path).st_mode):
            return absent
        with open(path, "rb") as f:
            text = f.read().decode("utf-8", errors="replace")
    except OSError as e:
        if e.errno in (errno.ENOENT, errno.ENOTDIR):
            return absent
        raise catalog.Unusable("cannot read profile %s: %s" % (show(pool), e.strerror or "unreadable"))
    settings = {}
    for line in text.splitlines():
        line = line.strip()
        k, sep, v = line.partition("=")
        if sep and not line.startswith("#") and k.strip() in ("HARNESS", "METERED", "COOLDOWN"):
            settings[k.strip()] = v.strip()
    return settings


def profile_token_paths(settings_by_pool):
    return [expand_path(s["TOKEN_FILE"]) for s in settings_by_pool.values() if s.get("TOKEN_FILE")]


def profile_value(pool, key, raw, integer):
    try:
        if integer:
            if not re.fullmatch(r"[0-9]+", raw):
                raise ValueError
            v = int(raw)
            if v < 1:
                raise ValueError
        else:
            if re.fullmatch(r"[+-]?[0-9]+", raw):
                v = int(raw)
            else:
                v = float(raw)
            if not (type(v) is int or (type(v) is float and math.isfinite(v))) or v < 0:
                raise ValueError
    except (ValueError, OverflowError):
        raise ConvertError("profile %s: %s is not a valid number" % (show(pool), key))
    return v


def harness_of(pool, settings):
    if pool == "anthropic":
        return "claude-code"
    if pool == "codex" or settings.get("HARNESS") == "codex":
        return "codex"
    if settings.get("HARNESS") in BACKENDS:
        return settings["HARNESS"]
    return "claude-code"


def pool_obj(pool, sizes, metered):
    obj = {}
    for k in ("max_sessions", "cooldown_seconds", "reserve_usd", "unknown_usd"):
        if k in sizes:
            obj[k] = sizes[k]
    if metered:
        if "spend_cap_usd" in sizes:
            obj["spend_cap_usd"] = sizes["spend_cap_usd"]
    else:
        if "spend_cap_usd" in sizes:
            raise ConvertError("profile %s: SPEND_LIMIT_USD is only for a metered profile" % show(pool))
        obj["subscription"] = pool
    return obj


def token_ref(pool, settings):
    tok = settings.get("TOKEN_FILE")
    if tok is None or tok == "":
        return None
    if not (isinstance(tok, str) and tok.isprintable() and (tok.startswith("/") or tok.startswith("~/"))):
        raise ConvertError("profile %s: TOKEN_FILE must be an absolute path or under ~/" % show(pool))
    return {"file": tok}


def credential(pool, settings, ch, asks, notes, native=False):
    """The credential reference of a profile: the chosen one, else what AUTH and TOKEN_FILE give; None when it is asked.
    native: a metered profile without BASE_URL, whose TOKEN_FILE is the credential whatever AUTH is."""
    ref = ch["credentials"].get(pool)
    if ref is not None:
        return ref
    auth = settings.get("AUTH") or None
    if auth == "none" and not native:
        return {"none": True}
    if auth is not None or native:
        ref = token_ref(pool, settings)
    if ref is None:
        text = "a credential reference (file, env, native or none), or AUTH and TOKEN_FILE in the profile"
        if auth == "oauth":
            text += " (the running loop reads %s for AUTH=oauth, the anthropic profile's account)" % OAUTH_FILE
        ask(asks, "credentials." + pool, text)
    elif auth == "oauth":
        notes.append("note: profile %s: the running loop reads %s for AUTH=oauth and ignores TOKEN_FILE, which the "
                     "candidate names; in today's loop this is the same account as the anthropic profile"
                     % (show(pool), OAUTH_FILE))
    return ref


def subscription_plan(pool, settings, ch, sizes, asks, notes):
    """A profile billed by subscription. With BASE_URL it keeps its endpoint and is its own service with no quota
    source: it is never attributed to Claude."""
    url = settings.get("BASE_URL")
    if not url and settings.get("AUTH") in ("api-key", "none"):
        raise ConvertError("profile %s: BASE_URL is missing for its AUTH" % show(pool))
    ref = credential(pool, settings, ch, asks, notes)
    if url:
        service, quota = pool, {"source": "none"}
        prov = {"api": "anthropic-messages", "endpoint": url, "subscription": pool}
    else:
        service, quota = SERVICE_CLAUDE, {"source": "claude-code"}
        prov = {"api": "native", "subscription": pool}
        if ref is not None:
            quota["credential"] = ref
    if ref is not None:
        prov["credential"] = ref
    return {"harness": harness_of(pool, settings), "kind": "subscription",
            "subscription": {"service": service, "quota": quota,
                             "windows": {"five_hour": {}, "weekly": {}}},
            "provider": prov, "pool": pool_obj(pool, sizes, False), "rates": None}


def metered_plan(pool, settings, ch, sizes, asks, notes, v2, bill_choice):
    url = settings.get("BASE_URL")
    ref = credential(pool, settings, ch, asks, notes, native=not url)
    prov = {"api": "anthropic-messages", "endpoint": url} if url else {"api": "native"}
    if ref is not None:
        prov["credential"] = ref
    if "spend_cap_usd" not in sizes:
        notes.append("note: profile %s: no SPEND_LIMIT_USD, so its pool has no spend cap (today's capacity selection "
                     "refuses this profile)" % show(pool))
    rates = bill_choice if isinstance(bill_choice, dict) else None
    if not v2 and rates is None:
        ask(asks, "billing." + pool, "a rates object with input_usd_per_mtok and output_usd_per_mtok")
    return {"harness": harness_of(pool, settings), "kind": "metered", "subscription": None,
            "provider": prov, "pool": pool_obj(pool, sizes, True), "rates": rates}


def plan_pool(pool, settings, ch, v2, asks, notes):
    """The candidate's subscription, provider and pool for POOL, recording its ambiguities in asks."""
    sizes = {}
    for key, dest, integer in (("MAX_SESSIONS", "max_sessions", True),
                               ("COOLDOWN", "cooldown_seconds", False),
                               ("SPEND_RESERVE_USD", "reserve_usd", False),
                               ("SPEND_UNKNOWN_USD", "unknown_usd", False),
                               ("SPEND_LIMIT_USD", "spend_cap_usd", False)):
        if key in settings:
            sizes[dest] = profile_value(pool, key, settings[key], integer)
    harness = harness_of(pool, settings)
    bill_choice = ch["billing"].get(pool)
    if pool == "anthropic" or harness == "codex":
        if isinstance(bill_choice, dict):
            raise ConvertError('choices.billing: a subscription profile takes "subscription"')
        if "max" in ch["efforts"].get(pool, {}).values() and harness == "codex":
            raise ConvertError("choices.efforts.%s: codex has no effort max" % show(pool))
        if "MODEL" in settings and harness == "codex":
            notes.append("note: profile %s: MODEL is not converted (the running loop refuses it for codex)"
                         % show(pool))
        service = SERVICE_CLAUDE if pool == "anthropic" else "openai"
        source = "claude-code" if pool == "anthropic" else "codex"
        return {"harness": harness, "kind": "subscription",
                "subscription": {"service": service, "quota": {"source": source},
                                 "windows": {"five_hour": {}, "weekly": {}}},
                "provider": {"api": "native", "credential": {"native": True}, "subscription": pool},
                "pool": pool_obj(pool, sizes, False), "rates": None}
    if settings.get("METERED") == "1":
        if bill_choice == "subscription":
            raise ConvertError("choices.billing: a metered profile takes rates")
        return metered_plan(pool, settings, ch, sizes, asks, notes, v2, bill_choice)
    if settings.get("AUTH") == "oauth":
        if isinstance(bill_choice, dict):
            raise ConvertError('choices.billing: a subscription profile takes "subscription"')
        return subscription_plan(pool, settings, ch, sizes, asks, notes)
    if bill_choice is None:
        ask(asks, "billing." + pool,
            'a rates object with input_usd_per_mtok and output_usd_per_mtok, or "subscription"')
        return {"harness": harness, "kind": None, "subscription": None, "provider": None,
                "pool": None, "rates": None}
    if bill_choice == "subscription":
        return subscription_plan(pool, settings, ch, sizes, asks, notes)
    return metered_plan(pool, settings, ch, sizes, asks, notes, v2, bill_choice)


def account(harness, provider):
    """The account a subscription's sessions draw from: the one Codex login, else the endpoint and the credential."""
    if harness == "codex":
        return ("codex",)
    kind, val = next(iter(provider["credential"].items()))
    if kind == "native":
        kind, val = "file", OAUTH_FILE
    if kind == "file":
        val = real(expand_path(val))
    return (provider.get("endpoint", "native").rstrip("/"), kind, val)


def refuse_shared_accounts(pools, plans):
    """Exit 2 when two profiles use one account: it is one subscription with one pool (SPEC §2), never two."""
    owner = {}
    for pool in pools:
        plan = plans[pool]
        if plan["kind"] != "subscription" or "credential" not in plan["provider"]:
            continue   # metered, or its billing or credential is still asked
        first = owner.setdefault(account(plan["harness"], plan["provider"]), pool)
        if first != pool:
            raise ConvertError("profiles %s and %s use one account, so one subscription and one pool: convert only one "
                               "of them" % (show(first), show(pool)))


def check_chosen_ladder(ch, targets, impl):
    if ch["ladder"] is None:
        return tuple(tuple(r) for r in impl)
    for rung in ch["ladder"]:
        for name in rung:
            if name not in targets:
                raise ConvertError("choices.ladder: names an unknown target")
    return ch["ladder"]


def target_words(names, targets):
    """Target names in a question. A codex target still at effort max is renamed by the effort chosen for it."""
    words = []
    for name in names:
        t = targets[name]
        pending = t["harness"] == "codex" and t["effort"] == "max"
        words.append(show(name) + (" (its name follows the chosen effort)" if pending else ""))
    return ", ".join(words) or "none"


def rung_words(ladder, targets):
    return "; ".join("rung %d: %s" % (n, target_words(rung, targets)) for n, rung in enumerate(ladder, 1))


def role_question(chosen, old, targets):
    """What a role's question offers: each rung's targets, the targets in no rung, and what the old policy selects."""
    text = "a target name or rung (1 to %d); %s" % (len(chosen), rung_words(chosen, targets))
    others = [name for name in targets if not any(name in rung for rung in chosen)]
    if others:
        text += "; in no rung: " + target_words(others, targets)
    if old:
        text += "; the old policy selects: " + "; then ".join(target_words(rung, targets) for rung in old)
    return text


def bind_roles(role_ladders, chosen, ch, targets, asks, absent=()):
    roles = {}
    for role in ROLES:
        if role in ch["roles"]:
            b = ch["roles"][role]
            if "target" in b:
                if b["target"] not in targets:
                    raise ConvertError("choices.roles: names an unknown target")
                roles[role] = {"target": b["target"]}
            else:
                if not (1 <= b["rung"] <= len(chosen)):
                    raise ConvertError("choices.roles: a rung is not in the ladder")
                roles[role] = {"rung": b["rung"]}
            continue
        rl = role_ladders.get(role)
        text = role_question(chosen, rl, targets)
        if role in absent:
            ask(asks, "roles." + role, text)
            continue
        if not rl or not all(rl):
            ask(asks, "roles." + role, text)
            continue
        if len(rl) == 1 and len(rl[0]) == 1:
            roles[role] = {"target": rl[0][0]}
        else:
            k = len(chosen) - len(rl)
            if k >= 0 and tuple(tuple(r) for r in chosen[k:]) == tuple(tuple(r) for r in rl):
                roles[role] = {"rung": k + 1}
            else:
                ask(asks, "roles." + role, text)
    return roles


def needs_lines(asks):
    return ["choices.%s: %s" % (p, asks[p]) for p in sorted(asks)]


def write_atomic(path, text):
    parent = os.path.dirname(os.path.abspath(path)) or "."
    fd, tmp = tempfile.mkstemp(prefix=".inference.", dir=parent)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def finish_candidate(candidate, out, notes):
    problems, _ = validate(candidate)
    if problems:
        raise ConvertError("the candidate failed its own check (%d problem(s))" % len(problems))
    text = json.dumps(candidate, indent=2, sort_keys=True) + "\n"
    try:
        write_atomic(out, text)
    except OSError as e:
        raise ConvertError("cannot write %s: %s" % (out, e.strerror or "unreadable"))
    sys.stdout.write("wrote %s\n" % out)
    sys.stdout.write("".join(line + "\n" for line in notes))
    return 0


def add_target(targets, owners, name, entity, value):
    if len(name) > 64 or not NAME.fullmatch(name):
        raise ConvertError("a generated target name is not a valid name")
    if name in targets:
        # the same pool, model and mapped effort is one target; anything else under its name is a collision
        if owners.get(name) != entity:
            raise Needs(["targets.%s: two names become one after characters outside a name are replaced"
                         % show(name)])
        return name
    targets[name] = value
    owners[name] = entity
    return name


def convert(opts):
    out = opts["--out"]
    policy = opts["--policy"]
    catalog = opts.get("--catalog")
    choices_path = opts.get("--choices")
    home = os.environ.get("HOME", "")
    profiles_dir = opts.get("--profiles") or os.path.join(home, ".config", "noodlebot", "profiles")
    budget = os.path.join(home, ".config", "noodlebot", "budget")
    protect = [policy, budget]
    if catalog is not None:
        protect.append(catalog)
    if choices_path is not None:
        protect.append(choices_path)
    refuse_out(out, protect, profiles_dir)

    models_mod = sibling("models")
    try:
        d, top = models_mod.read_policy(policy)
    except models_mod.Unreadable as e:
        raise ConvertError(str(e))
    if top is not None or not isinstance(d, dict):
        raise ConvertError("policy: not a valid policy file")
    is_v2 = models_mod.version_2(d)
    if is_v2 and "--order" in opts:
        raise ConvertError("--order is for a version 1 policy: a version 2 policy takes its profiles from the catalog, "
                           "and the SCHED_PROFILES limit is not carried over")
    catalog_models = None
    if is_v2:
        if catalog is None:
            raise ConvertError("policy: a version 2 policy needs --catalog")
        catalog_mod = sibling("catalog")
        catalog_mod.profile = lambda pool: catalog_profile(catalog_mod, profiles_dir, pool)
        try:
            parsed, cat_problems = catalog_mod.load(catalog)
        except catalog_mod.Unusable as e:
            raise ConvertError(str(e))
        if cat_problems:
            raise ConvertError("catalog: invalid (%d problem(s))" % len(cat_problems))
        catalog_models = parsed["models"]
        problems = models_mod.check_policy(d, models=catalog_models)
        if problems:
            raise ConvertError("policy: invalid (%d problem(s))" % len(problems))
    else:
        problems = models_mod.check_policy(d)
        if problems:
            raise ConvertError("policy: invalid (%d problem(s))" % len(problems))

    ch = {"models": {}, "billing": {}, "credentials": {}, "efforts": {}, "roles": {}, "ladder": None}
    if choices_path is not None:
        try:
            raw = read(choices_path)
        except Unreadable as e:
            raise ConvertError(str(e))
        ch = parse_choices(raw)

    asks, notes = {}, []
    if not is_v2:
        order_raw = opts.get("--order", "anthropic")
        order = [n.strip() for n in order_raw.split(",")]
        if (not order or any(not PROFILE_NAME.fullmatch(n) for n in order)
                or len(set(order)) != len(order)):
            raise ConvertError("--order: not a valid profile order")
        settings = {}
        loaded = []
        for name in order:
            settings[name], path = load_profile_c(name, profiles_dir)
            if path:
                loaded.append(path)
        refuse_out(out, protect + loaded + profile_token_paths(settings) + choices_file_refs(ch), profiles_dir)
        plans = {name: plan_pool(name, settings[name], ch, False, asks, notes) for name in order}
        refuse_shared_accounts(order, plans)
        targets, owners, cache = {}, {}, {}

        def v1_target(pool, tier, effort):
            key = (pool, tier, effort)
            if key in cache:
                return cache[key]
            plan = plans[pool]
            harness = plan["harness"]
            if tier in ch["models"].get(pool, {}):
                model = ch["models"][pool][tier]
            elif pool == "anthropic":
                model = None
                ask(asks, "models.%s.%s" % (pool, tier), "the exact model id for tier %s" % tier)
            elif harness == "codex":
                model = settings[pool].get(TIER_KEYS[tier])
                if model is None:
                    ask(asks, "models.%s.%s" % (pool, tier), "the exact model id for tier %s" % tier)
            else:
                model = settings[pool].get(TIER_KEYS[tier]) or settings[pool].get("MODEL")
                if model is None:
                    ask(asks, "models.%s.%s" % (pool, tier), "the exact model id for tier %s" % tier)
            if model is not None and not word(model):
                raise ConvertError("profile %s: a model id is not one printable word" % show(pool))
            eff = effort
            emap = ch["efforts"].get(pool, {})
            if harness == "codex" and effort == "max":
                mapped = emap.get("max")
                if mapped is None:
                    ask(asks, "efforts.%s.max" % pool,
                        "codex has no effort max; use one of %s" % ", ".join(FORBIDDEN_EFFORTS))
                else:
                    eff = mapped
            elif effort in emap:
                eff = emap[effort]
            if plan["kind"] == "subscription":
                billing = "subscription"
            elif plan["kind"] == "metered":
                rates = plan["rates"] if plan["rates"] is not None else ch["billing"].get(pool)
                billing = rates if isinstance(rates, dict) else "subscription"
            else:
                billing = "subscription"
            name = sanitize_name("%s-%s-%s" % (pool, tier, eff))
            name = add_target(targets, owners, name, (pool, tier, eff), {
                "harness": harness, "provider": pool, "model": model if model is not None else "",
                "effort": eff, "pool": pool, "billing": billing})
            cache[key] = name
            return name

        role_ladders = {}
        for role in models_mod.ROLES:
            p = d[role]
            role_ladders[role] = [tuple(v1_target(pool, p["model"], p["effort"]) for pool in order)]
        impl_ladder = [tuple(v1_target(pool, p["model"], p["effort"]) for pool in order)
                       for p in d["implementer"]["ladder"]]
        role_ladders["implementer"] = impl_ladder
        chosen = check_chosen_ladder(ch, targets, impl_ladder)
        roles = bind_roles(role_ladders, chosen, ch, targets, asks, absent=("difficult",))
        if asks:
            raise Needs(needs_lines(asks))
        candidate = {
            "version": VERSION,
            "subscriptions": {pool: plans[pool]["subscription"] for pool in order
                              if plans[pool]["kind"] == "subscription"},
            "providers": {pool: plans[pool]["provider"] for pool in order},
            "pools": {pool: plans[pool]["pool"] for pool in order},
            "targets": targets,
            "ladder": [list(r) for r in chosen],
            "roles": roles,
        }
        return finish_candidate(candidate, out, notes)

    # version 2: rungs select catalog models by tier range and effort, in catalog order
    selections, used, used_set = {}, [], set()
    for role in models_mod.V2_ROLES:
        rl = []
        for rung in d[role]["ladder"]:
            lo, hi = rung["tiers"]
            effort = rung["effort"]
            sel = [(idx, m) for idx, m in enumerate(catalog_models)
                   if lo <= m["tier"] <= hi and effort in m["efforts"]]
            rl.append((effort, sel))
            for _idx, m in sel:
                if m["pool"] not in used_set:
                    used_set.add(m["pool"])
                    used.append(m["pool"])
        selections[role] = rl
    settings = {}
    loaded = []
    for pool in used:
        settings[pool], path = load_profile_c(pool, profiles_dir)
        if path:
            loaded.append(path)
    refuse_out(out, protect + loaded + profile_token_paths(settings) + choices_file_refs(ch), profiles_dir)
    plans = {pool: plan_pool(pool, settings[pool], ch, True, asks, notes) for pool in used}
    refuse_shared_accounts(used, plans)
    targets, owners, cache = {}, {}, {}

    def v2_target(idx, m, effort_policy):
        pool = m["pool"]
        harness = plans[pool]["harness"]
        eff = effort_policy
        emap = ch["efforts"].get(pool, {})
        if harness == "codex" and effort_policy == "max":
            mapped = emap.get("max")
            if mapped is None:
                ask(asks, "efforts.%s.max" % pool,
                    "codex has no effort max; use one of %s" % ", ".join(FORBIDDEN_EFFORTS))
            else:
                eff = mapped
        elif effort_policy in emap:
            eff = emap[effort_policy]
        key = (idx, effort_policy)
        if key in cache:
            return cache[key]
        plan = plans[pool]
        if plan["kind"] == "subscription":
            billing = "subscription"
        elif plan["kind"] == "metered":
            if plan["rates"] is not None:
                billing = plan["rates"]
            elif isinstance(m["cost"], dict):
                billing = clean_rates(m["cost"])
            else:
                billing = "subscription"
                ask(asks, "billing." + pool, "a rates object with input_usd_per_mtok and output_usd_per_mtok")
        else:
            billing = "subscription"
        name = add_target(targets, owners, sanitize_name("%s-%s" % (m["name"], eff)), (idx, eff), {
            "harness": harness, "provider": pool, "model": m["model"],
            "effort": eff, "pool": pool, "billing": billing})
        cache[key] = name
        return name

    role_ladders = {}
    for role in models_mod.V2_ROLES:
        rl = []
        for effort_policy, sel in selections[role]:
            rl.append(tuple(v2_target(idx, m, effort_policy) for idx, m in sel))
        role_ladders[role] = rl
    impl_ladder = role_ladders["implementer"]
    chosen = check_chosen_ladder(ch, targets, impl_ladder)
    roles = bind_roles(role_ladders, chosen, ch, targets, asks)
    if asks:
        raise Needs(needs_lines(asks))
    if "token_mix" in parsed and any(isinstance(t["billing"], dict) for t in targets.values()):
        notes.append("note: the catalog's token_mix, which weighs input and output prices, is not carried over: "
                     "add token_mix to the inference.json candidate by hand")
    # a rates choice is for a whole pool: say where it takes the place of a price the catalog gives
    for pool in used:
        rates = plans[pool]["rates"]
        if rates is not None and any(isinstance(m["cost"], dict) and clean_rates(m["cost"]) != rates
                                     for m in catalog_models if m["pool"] == pool):
            notes.append("note: pool %s: the chosen rates replace the catalog's prices for every model of the pool"
                         % show(pool))
    candidate = {
        "version": VERSION,
        "subscriptions": {pool: plans[pool]["subscription"] for pool in used
                          if plans[pool]["kind"] == "subscription"},
        "providers": {pool: plans[pool]["provider"] for pool in used},
        "pools": {pool: plans[pool]["pool"] for pool in used},
        "targets": targets,
        "ladder": [list(r) for r in chosen],
        "roles": roles,
    }
    return finish_candidate(candidate, out, notes)


def convert_options(a):
    if len(a) % 2:
        return None
    opts = {}
    for name, value in zip(a[0::2], a[1::2]):
        if name not in CONVERT_OPTS or name in opts:
            return None
        opts[name] = value
    if "--policy" not in opts or "--out" not in opts:
        return None
    return opts


def run(argv):
    """The exit code of convert with these arguments, or None when they are not a convert command line."""
    opts = convert_options(argv)
    if opts is None:
        return None
    try:
        return convert(opts)
    except ConvertError as e:
        sys.stderr.write("targets.py: %s\n" % e)
        return 2
    except Needs as e:
        sys.stdout.write("".join(line + "\n" for line in e.lines))
        return 1
