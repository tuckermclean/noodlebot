#!/usr/bin/env python3
"""The owner's inference targets (~/.config/noodlebot/inference.json): their check, their list and their snapshot (S49).

  targets.py check FILE          OK (exit 0), or one line per problem, "key.path[i]: kind" (exit 1)
  targets.py list FILE [--json]  the redacted view: one line of words per role and per target; with --json, one object
                                 with the keys roles, ladder, targets, pools and subscriptions (exit 0). A list of an
                                 invalid file prints the check's problem lines (exit 1).
  targets.load(path)             the immutable Snapshot (frozen dataclasses, tuples, read-only mappings); raises
                                 Invalid (.problems: the check's lines) or Unreadable.

A file that cannot be read exits 2 with a message on stderr. Only the file's JSON text is read: no credential file is
opened, and no credential value, endpoint or header value is shown; a problem line never shows a value of the file
(SPEC principle 4). Standard library only.
"""
import dataclasses
import errno
import importlib.util
import json
import math
import os
import re
import stat
import sys
import tempfile
import types
import urllib.parse

sys.dont_write_bytecode = True

VERSION = 1
TOP_KEYS = ("version", "subscriptions", "providers", "pools", "targets", "ladder", "roles")
ROLES = ("orchestrator", "pickup", "triage", "tester", "implementer", "slice_reviewer", "final_reviewer", "difficult")
WINDOWS = ("five_hour", "rolling", "weekly", "monthly")
QUOTA_SOURCES = ("claude-code", "codex", "opencode-go", "none")
APIS = ("native", "anthropic-messages", "openai-chat", "openai-responses")
HARNESSES = ("claude-code", "codex", "fake")
EFFORTS = ("low", "medium", "high", "xhigh", "max")
SUB_KEYS = ("service", "quota", "windows", "models")
PROVIDER_KEYS = ("api", "endpoint", "subscription", "credential", "headers")
POOL_KEYS = ("subscription", "max_sessions", "cooldown_seconds", "reserve_usd", "unknown_usd", "spend_cap_usd", "quota")
TARGET_KEYS = ("harness", "provider", "model", "effort", "pool", "billing")
TARGET_VIEW = ("harness", "provider", "model", "effort", "pool", "subscription", "model_scope", "billing")
RATE_KEYS = ("input_usd_per_mtok", "output_usd_per_mtok", "cache_read_usd_per_mtok", "cache_write_usd_per_mtok")
REF_KINDS = ("file", "env", "native", "none")
SECRET_KEYS = ("api_key", "token", "secret", "password", "credential_value")
SECRET_HEADERS = ("authorization", "proxy-authorization", "x-api-key", "api-key", "cookie")
NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}")
ENV = re.compile(r"[A-Z_][A-Z0-9_]*")
HEADER = re.compile(r"[!#$%&'*+.^_`|~0-9A-Za-z-]+")
WORD = re.compile(r"\S+")


class Invalid(Exception):
    """A file with problems: .problems holds the check's lines, and the message shows no value of the file."""

    def __init__(self, problems):
        self.problems = tuple(problems)
        super().__init__("; ".join(self.problems))


class Unreadable(Exception):
    """A file that cannot be read: missing, a folder, a FIFO or another path that is not a regular file."""


class Obj(dict):
    """A JSON object; dups lists the keys it repeats (the last value of a key is the one kept)."""

    dups = ()


class NonFinite:
    """A NaN or Infinity token: never a number, and never shown."""


@dataclasses.dataclass(frozen=True)
class Subscription:
    service: str
    quota_source: object
    quota_credential: object   # (kind, value) of the credential reference, or None; never opened
    windows: object            # window -> read-only {"max_utilization"?}
    models: object             # identity -> read-only {"ids", "windows", "monthly_usd_equivalent"}


@dataclasses.dataclass(frozen=True)
class Provider:
    api: str
    endpoint: object
    subscription: object
    credential: object
    headers: tuple             # (name, value, source) per header


@dataclasses.dataclass(frozen=True)
class Pool:
    subscription: object       # the subscription's name, or None for a metered pool
    settings: object           # the pool as configured


@dataclasses.dataclass(frozen=True)
class Target:
    harness: str
    provider: str
    model: str
    effort: str
    pool: str
    subscription: object
    model_scope: object
    billing: object            # "subscription" or read-only rates


@dataclasses.dataclass(frozen=True)
class Binding:
    target: object             # a fixed target's name, or None
    rung: object               # a starting rung (1 is the first), or None
    attempts: int              # the work attempts: the rung's suffix length, or 1 for a fixed target


@dataclasses.dataclass(frozen=True)
class Snapshot:
    subscriptions: object
    providers: object
    pools: object
    targets: object
    ladder: tuple
    roles: object


def pairs(items):
    """The object_pairs_hook: an Obj of the pairs, with its repeated keys recorded."""
    o = Obj()
    dups = []
    for k, v in items:
        if k in o:
            dups.append(k)
        o[k] = v
    o.dups = tuple(dups)
    return o


def parse(data):
    """(the parsed JSON, None), or (None, the (top) problem line) when the bytes are not JSON text."""
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return None, "(top): not valid JSON: not UTF-8 text"
    try:
        return json.loads(text, object_pairs_hook=pairs, parse_constant=lambda name: NonFinite()), None
    except (ValueError, RecursionError) as e:
        return None, "(top): not valid JSON: %s" % e


def read(path):
    """The bytes of the regular file at PATH; Unreadable when it is missing, not a regular file or unreadable."""
    try:
        mode = os.stat(path).st_mode
    except (OSError, ValueError) as e:
        raise Unreadable("cannot read %s: %s" % (path, getattr(e, "strerror", None) or "unreadable"))
    if not stat.S_ISREG(mode):
        raise Unreadable("cannot read %s: not a regular file" % path)
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError as e:
        raise Unreadable("cannot read %s: %s" % (path, e.strerror or "unreadable"))


def show(name):
    """A key or name as a problem path shows it: itself when it matches NAME and is at most 32 characters, else "?"."""
    return name if isinstance(name, str) and len(name) <= 32 and NAME.fullmatch(name) else "?"


def sub(path, key):
    return "%s.%s" % (path, show(key)) if path else show(key)


def add(problems, path, kind):
    problems.append("%s: %s" % (path or "(top)", kind))


def repeated(problems, path, v):
    for k in getattr(v, "dups", ()):
        add(problems, sub(path, k), "duplicate key")


def word(v):
    """True for a string of printable characters with no whitespace."""
    return isinstance(v, str) and WORD.fullmatch(v) is not None and v.isprintable()


def printable(v):
    """True for a string with no control or other unprintable character (spaces are allowed)."""
    return isinstance(v, str) and v.isprintable()


def number(v):
    """A finite JSON number that is not a boolean: a NaN, an Infinity or a 1e999 is not one."""
    return type(v) is int or (type(v) is float and math.isfinite(v))


def positive(v):
    return number(v) and v > 0


def nonneg(v):
    return number(v) and v >= 0


def pct(problems, path, v):
    """A utilization limit: a number from 0 to 100."""
    if number(v) and 0 <= v <= 100:
        return True
    add(problems, path, "must be a number from 0 to 100")
    return False


def fields(problems, path, v, allowed, required=()):
    """True when V is an object. Its repeated keys, its unknown keys and its missing required keys are problems."""
    if not isinstance(v, dict):
        add(problems, path, "must be an object")
        return False
    repeated(problems, path, v)
    for k in v:
        if k not in allowed:
            add(problems, sub(path, k), "secret-bearing key, refused" if k in SECRET_KEYS else "unknown key")
    for k in required:
        if k not in v:
            add(problems, sub(path, k), "missing")
    return True


def table(problems, path, v):
    """The entries of V, an object whose keys are names: {name: value}. A key that is no name is a problem."""
    if not isinstance(v, dict):
        add(problems, path, "must be an object")
        return {}
    repeated(problems, path, v)
    out = {}
    for k, x in v.items():
        if NAME.fullmatch(k):
            out[k] = x
        else:
            add(problems, sub(path, k), "a name is letters, digits, _, - or . (at most 64 characters)")
    return out


def ref(problems, path, v):
    """A credential reference: exactly one of {"file": an absolute or ~/ path}, {"env": an UPPER_NAME}, {"native": true}
    or {"none": true}. Returns (kind, value) or None. The reference is checked here and never opened."""
    n = len(problems)
    if not fields(problems, path, v, REF_KINDS):
        return None
    if len(v) != 1:
        add(problems, path, "must have exactly one of file, env, native or none")
        return None
    kind, val = next(iter(v.items()))
    if kind == "file" and not (printable(val) and (val.startswith("/") or val.startswith("~/"))):
        add(problems, sub(path, kind), "must be an absolute path or a path under ~/, with no control characters")
    elif kind == "env" and not (isinstance(val, str) and ENV.fullmatch(val)):
        add(problems, sub(path, kind), "must be an UPPER_NAME environment variable name")
    elif kind in ("native", "none") and val is not True:
        add(problems, sub(path, kind), "must be true")
    if len(problems) != n or kind not in REF_KINDS:
        return None
    return (kind, val if kind in ("file", "env") else None)


def windows_of(problems, path, v, declared=None):
    """The windows of V, {window: {"max_utilization"?: 0..100}}, checked. A window is one of WINDOWS and, when declared
    is given (a model's or a pool's windows), one that the subscription declares. None when V is no object."""
    if not isinstance(v, dict):
        add(problems, path, "must be an object")
        return None
    repeated(problems, path, v)
    out = {}
    for w, x in v.items():
        wp = sub(path, w)
        if w not in WINDOWS:
            add(problems, wp, "unknown window (five_hour, rolling, weekly or monthly)")
        elif declared is not None and w not in declared:
            add(problems, wp, "window not declared by the subscription")
        out[w] = {}
        if fields(problems, wp, x, ("max_utilization",)) and "max_utilization" in x \
                and pct(problems, sub(wp, "max_utilization"), x["max_utilization"]):
            out[w] = {"max_utilization": x["max_utilization"]}
    return out


def models_of(problems, path, v, declared):
    """The model identities of a subscription: {identity: {"ids", "windows"?, "monthly_usd_equivalent"?}}. An id belongs
    to one identity of its subscription. declared: the subscription's window names (None when they are unknown)."""
    out = {}
    owner = set()
    for ident, m in table(problems, path, v).items():
        ip = sub(path, ident)
        if not fields(problems, ip, m, ("ids", "windows", "monthly_usd_equivalent"), ("ids",)) or "ids" not in m:
            continue
        idp = sub(ip, "ids")
        ids = []
        if not isinstance(m["ids"], list) or not m["ids"]:
            add(problems, idp, "must be a non-empty list of model ids")
        else:
            for j, i in enumerate(m["ids"]):
                jp = "%s[%d]" % (idp, j)
                if not word(i):
                    add(problems, jp, "must be a model id: one printable word with no spaces")
                elif i in ids:
                    add(problems, jp, "repeated model id")
                elif i in owner:
                    add(problems, jp, "id belongs to another identity of this subscription")
                else:
                    ids.append(i)
                    owner.add(i)
        windows = windows_of(problems, sub(ip, "windows"), m["windows"], declared) if "windows" in m else {}
        monthly = m.get("monthly_usd_equivalent")
        if "monthly_usd_equivalent" in m:
            if not positive(monthly):
                add(problems, sub(ip, "monthly_usd_equivalent"), "must be a finite number above 0")
            elif declared is not None and "monthly" not in declared:
                add(problems, sub(ip, "monthly_usd_equivalent"), 'needs a "monthly" window declared by the subscription')
        out[ident] = {"ids": tuple(ids), "windows": windows or {}, "monthly_usd_equivalent": monthly}
    return out


def subscription(problems, path, s):
    """One subscription, checked: its normalized form, or None when it has a problem."""
    n = len(problems)
    required = ("service", "quota", "windows")
    if not fields(problems, path, s, SUB_KEYS, required) or any(k not in s for k in required):
        return None
    if not word(s["service"]):
        add(problems, sub(path, "service"), "must be one printable word with no spaces")
    qp = sub(path, "quota")
    cred = None
    if fields(problems, qp, s["quota"], ("source", "credential"), ("source",)):
        if "source" in s["quota"] and s["quota"]["source"] not in QUOTA_SOURCES:
            add(problems, sub(qp, "source"), "must be claude-code, codex, opencode-go or none")
        if "credential" in s["quota"]:
            cred = ref(problems, sub(qp, "credential"), s["quota"]["credential"])
    windows = windows_of(problems, sub(path, "windows"), s["windows"])
    models = {}
    if "models" in s:
        models = models_of(problems, sub(path, "models"), s["models"], None if windows is None else set(windows))
    if len(problems) != n:
        return None
    return {"service": s["service"], "quota_source": s["quota"]["source"], "quota_credential": cred,
            "windows": windows, "models": models,
            "view": {k: s[k] for k in ("service", "windows", "models") if k in s}}


def endpoint_ok(v):
    """True for an http or https URL with a host and no userinfo, query or fragment (a "?" or "#" is one, even an empty
    one). It is one printable word: urlsplit drops some characters that the kept string would still have."""
    if not word(v) or "?" in v or "#" in v:
        return False
    try:
        u = urllib.parse.urlsplit(v)
        _ = u.port
    except ValueError:
        return False
    return u.scheme in ("http", "https") and bool(u.hostname) and "@" not in u.netloc and not u.query


def headers_of(problems, path, v):
    """A provider's request headers: {"name": token, "value": string} or {"name": token, "source": "conversation_id"}.
    Returns the valid ones as (name, value, source) tuples."""
    if not isinstance(v, list):
        add(problems, path, "must be a list")
        return ()
    out = []
    for j, h in enumerate(v):
        hp = "%s[%d]" % (path, j)
        n = len(problems)
        if not fields(problems, hp, h, ("name", "value", "source"), ("name",)) or "name" not in h:
            continue
        if not (isinstance(h["name"], str) and HEADER.fullmatch(h["name"])):
            add(problems, sub(hp, "name"), "must be an HTTP header name (a token)")
        elif h["name"].lower() in SECRET_HEADERS:
            add(problems, sub(hp, "name"), "secret-bearing header, refused")
        if ("value" in h) == ("source" in h):
            add(problems, hp, "needs exactly one of value or source")
        elif "value" in h and not printable(h["value"]):
            add(problems, sub(hp, "value"), "must be a string with no control characters")
        elif "source" in h and h["source"] != "conversation_id":
            add(problems, sub(hp, "source"), "must be conversation_id")
        if len(problems) == n:
            out.append((h["name"], h.get("value"), h.get("source")))
    return tuple(out)


def provider(problems, path, p, sub_names):
    """One provider, checked: its normalized form, or None. sub_names: the names of the file's subscriptions."""
    n = len(problems)
    if not fields(problems, path, p, PROVIDER_KEYS, ("api", "credential")) or "api" not in p or "credential" not in p:
        return None
    api = p["api"]
    if api not in APIS:
        add(problems, sub(path, "api"), "must be native, anthropic-messages, openai-chat or openai-responses")
    elif api == "native" and "endpoint" in p:
        add(problems, sub(path, "endpoint"), "is refused with api native")
    elif api != "native" and "endpoint" not in p:
        add(problems, sub(path, "endpoint"), "missing (an api other than native needs an endpoint)")
    elif api != "native" and not endpoint_ok(p["endpoint"]):
        add(problems, sub(path, "endpoint"), "must be an http or https URL with no spaces, userinfo, query or fragment")
    if "subscription" in p and not (isinstance(p["subscription"], str) and p["subscription"] in sub_names):
        add(problems, sub(path, "subscription"), "unknown subscription")
    cred = ref(problems, sub(path, "credential"), p["credential"])
    headers = headers_of(problems, sub(path, "headers"), p["headers"]) if "headers" in p else ()
    if len(problems) != n:
        return None
    return {"api": api, "endpoint": p.get("endpoint"), "subscription": p.get("subscription"),
            "credential": cred, "headers": headers}


def quota(problems, path, q, declared):
    """A subscription pool's quota: opt_out (true or false) and max_utilization for each window the subscription
    declares (declared: its window names, or None when they are unknown)."""
    if not fields(problems, path, q, ("opt_out", "max_utilization")):
        return
    if "opt_out" in q and type(q["opt_out"]) is not bool:
        add(problems, sub(path, "opt_out"), "must be true or false")
    if "max_utilization" not in q:
        return
    mp = sub(path, "max_utilization")
    if not isinstance(q["max_utilization"], dict):
        add(problems, mp, "must be an object")
        return
    repeated(problems, mp, q["max_utilization"])
    for w, x in q["max_utilization"].items():
        wp = sub(mp, w)
        if w not in WINDOWS:
            add(problems, wp, "unknown window (five_hour, rolling, weekly or monthly)")
        elif declared is not None and w not in declared:
            add(problems, wp, "window not declared by the subscription")
        else:
            pct(problems, wp, x)


def pool(problems, path, pl, sub_names, subs, claimed):
    """One pool, checked: {"subscription", "settings"} (settings: the pool as configured), or None. subs: the valid
    subscriptions; claimed: the subscriptions that a pool before this one already has."""
    n = len(problems)
    if not fields(problems, path, pl, POOL_KEYS):
        return None
    metered = "subscription" not in pl
    name = pl.get("subscription")
    if not metered:
        if not (isinstance(name, str) and name in sub_names):
            add(problems, sub(path, "subscription"), "unknown subscription")
        elif name in claimed:
            add(problems, path, "another pool already has this subscription (one pool per subscription)")
        else:
            claimed.add(name)
    if "max_sessions" in pl and not (type(pl["max_sessions"]) is int and pl["max_sessions"] >= 1):
        add(problems, sub(path, "max_sessions"), "must be an integer of at least 1")
    for k in ("cooldown_seconds", "reserve_usd", "unknown_usd"):
        if k in pl and not nonneg(pl[k]):
            add(problems, sub(path, k), "must be a finite number of at least 0")
    if "spend_cap_usd" in pl:
        if not metered:
            add(problems, sub(path, "spend_cap_usd"), "only a metered pool (without a subscription) has a spend cap")
        elif not nonneg(pl["spend_cap_usd"]):
            add(problems, sub(path, "spend_cap_usd"), "must be a finite number of at least 0")
    if "quota" in pl:
        if metered:
            add(problems, sub(path, "quota"), "only a subscription pool has a quota")
        else:
            known = isinstance(name, str) and name in subs
            quota(problems, sub(path, "quota"), pl["quota"], set(subs[name]["windows"]) if known else None)
    if len(problems) != n:
        return None
    return {"subscription": None if metered else name, "settings": pl}


def target(problems, path, t, names, provs, pools, subs):
    """One target, checked: its normalized form, or None. names: the provider and pool names the file declares; provs,
    pools and subs: the normalized providers, pools and subscriptions that have no problem."""
    n = len(problems)
    if not fields(problems, path, t, TARGET_KEYS, TARGET_KEYS) or any(k not in t for k in TARGET_KEYS):
        return None
    if t["harness"] not in HARNESSES:
        add(problems, sub(path, "harness"), "must be claude-code, codex or fake")
    if t["effort"] not in EFFORTS:
        add(problems, sub(path, "effort"), "must be low, medium, high, xhigh or max")
    if not word(t["model"]):
        add(problems, sub(path, "model"), "must be a model id: one printable word with no spaces")
    prov, pool_name, billing = t["provider"], t["pool"], t["billing"]
    if not (isinstance(prov, str) and prov in names["providers"]):
        add(problems, sub(path, "provider"), "unknown provider")
    if not (isinstance(pool_name, str) and pool_name in names["pools"]):
        add(problems, sub(path, "pool"), "unknown pool")
    if isinstance(billing, dict):
        bp = sub(path, "billing")
        if fields(problems, bp, billing, RATE_KEYS, ("input_usd_per_mtok", "output_usd_per_mtok")):
            for k in RATE_KEYS:
                if k in billing and not nonneg(billing[k]):
                    add(problems, sub(bp, k), "must be a finite number of at least 0")
    elif billing != "subscription":
        add(problems, sub(path, "billing"), 'must be "subscription" or an object of rates')
    known = isinstance(prov, str) and prov in provs and isinstance(pool_name, str) and pool_name in pools
    if known:
        psub, vsub = pools[pool_name]["subscription"], provs[prov]["subscription"]
        if billing == "subscription":
            if psub is None:
                add(problems, sub(path, "billing"), "subscription billing needs a subscription pool")
            elif vsub != psub:
                add(problems, sub(path, "provider"), "provider does not name the subscription of its pool")
        elif isinstance(billing, dict):
            if psub is not None:
                add(problems, sub(path, "billing"), "rates need a metered pool")
            elif vsub is not None:
                add(problems, sub(path, "provider"), "a metered target's provider names a subscription")
    if len(problems) != n or not known:
        return None
    psub = pools[pool_name]["subscription"]
    scope = None
    if psub is not None:
        if psub not in subs:
            return None   # the subscription's own problem is already reported
        scope = t["model"]
        for ident, m in subs[psub]["models"].items():
            if t["model"] in m["ids"]:
                scope = ident
                break
    return {"harness": t["harness"], "provider": prov, "model": t["model"], "effort": t["effort"],
            "pool": pool_name, "subscription": psub, "model_scope": scope, "billing": billing}


def ladder_of(problems, v, names):
    """The ladder, checked: a non-empty list of non-empty rungs, each of distinct target names. None with a problem."""
    if not isinstance(v, list):
        add(problems, "ladder", "must be a list of rungs")
        return None
    if not v:
        add(problems, "ladder", "must not be empty: it needs at least one rung")
        return None
    n = len(problems)
    rungs = []
    for i, rung in enumerate(v):
        rp = "ladder[%d]" % i
        if not isinstance(rung, list) or not rung:
            add(problems, rp, "must be a non-empty list of target names")
            continue
        got = []
        for j, name in enumerate(rung):
            jp = "%s[%d]" % (rp, j)
            if not (isinstance(name, str) and name in names):
                add(problems, jp, "unknown target")
            elif name in got:
                add(problems, jp, "target repeated in this rung")
            else:
                got.append(name)
        rungs.append(tuple(got))
    return tuple(rungs) if len(problems) == n else None


def roles_of(problems, v, names, nrungs):
    """The eight role bindings, checked: {"target": name} or {"rung": k}, k a rung of the ladder (1 to nrungs). None
    when there is a problem; nrungs is None when the ladder itself has one (its problem is already reported)."""
    if not fields(problems, "roles", v, ROLES, ROLES):
        return None
    for r in ROLES:
        if r not in v:
            continue
        rp = sub("roles", r)
        b = v[r]
        if not fields(problems, rp, b, ("target", "rung")):
            continue
        if ("target" in b) == ("rung" in b):
            add(problems, rp, "needs exactly one of target or rung")
        elif "target" in b:
            if not (isinstance(b["target"], str) and b["target"] in names):
                add(problems, sub(rp, "target"), "unknown target")
        elif nrungs is not None and not (type(b["rung"]) is int and 1 <= b["rung"] <= nrungs):
            add(problems, sub(rp, "rung"), "must be a rung of the ladder (from 1 to its last rung)")
    if problems:
        return None
    out = {}
    for r in ROLES:
        b = v[r]
        out[r] = {"target": b["target"]} if "target" in b else {"rung": b["rung"], "attempts": nrungs - b["rung"] + 1}
    return out


def validate(d):
    """(the problem lines, the normalized file): the normalized file is None exactly when there is a problem."""
    problems = []
    if not isinstance(d, dict):
        add(problems, "", "not a JSON object")
        return problems, None
    fields(problems, "", d, TOP_KEYS, TOP_KEYS)
    if "version" in d and not (type(d["version"]) is int and d["version"] == VERSION):
        add(problems, "version", "must be the number 1")
    raw = {k: table(problems, k, d.get(k, {})) for k in ("subscriptions", "providers", "pools", "targets")}
    subs = {}
    for name, s in raw["subscriptions"].items():
        v = subscription(problems, sub("subscriptions", name), s)
        if v is not None:
            subs[name] = v
    provs = {}
    for name, p in raw["providers"].items():
        v = provider(problems, sub("providers", name), p, raw["subscriptions"])
        if v is not None:
            provs[name] = v
    pools = {}
    claimed = set()
    for name, pl in raw["pools"].items():
        v = pool(problems, sub("pools", name), pl, raw["subscriptions"], subs, claimed)
        if v is not None:
            pools[name] = v
    names = {"providers": raw["providers"], "pools": raw["pools"]}
    targets = {}
    for name, t in raw["targets"].items():
        v = target(problems, sub("targets", name), t, names, provs, pools, subs)
        if v is not None:
            targets[name] = v
    ladder = None
    nrungs = None
    if "ladder" in d:
        ladder = ladder_of(problems, d["ladder"], raw["targets"])
        if isinstance(d["ladder"], list) and d["ladder"]:
            nrungs = len(d["ladder"])
    roles = roles_of(problems, d["roles"], raw["targets"], nrungs) if "roles" in d else None
    if problems:
        return problems, None
    return problems, {"subscriptions": subs, "providers": provs, "pools": pools, "targets": targets,
                      "ladder": ladder, "roles": roles}


def analyse(path):
    """(the problem lines, the normalized file or None) of the file at PATH. Unreadable when it cannot be read."""
    d, top = parse(read(path))
    if top is not None:
        return [top], None
    return validate(d)


def view(doc):
    """The redacted view of a valid file: no credential reference, endpoint or header value."""
    return {
        "roles": doc["roles"],
        "ladder": [list(rung) for rung in doc["ladder"]],
        "targets": {n: {k: t[k] for k in TARGET_VIEW} for n, t in doc["targets"].items()},
        "pools": {n: dict(p["settings"], subscription=p["subscription"]) for n, p in doc["pools"].items()},
        "subscriptions": {n: s["view"] for n, s in doc["subscriptions"].items()},
    }


def shown(v):
    return "none" if v is None else v


def text_lines(doc):
    """One line of words per role, then one per target."""
    lines = []
    for r in ROLES:
        b = doc["roles"][r]
        if "target" in b:
            lines.append("role %s target %s" % (r, b["target"]))
        else:
            lines.append("role %s rung %d attempts %d" % (r, b["rung"], b["attempts"]))
    for n, t in doc["targets"].items():
        billing = "subscription" if t["billing"] == "subscription" else "metered " + " ".join(
            "%s=%s" % (k, json.dumps(v)) for k, v in t["billing"].items())
        lines.append("target %s harness %s provider %s model %s effort %s pool %s subscription %s model_scope %s "
                     "billing %s" % (n, t["harness"], t["provider"], t["model"], t["effort"], t["pool"],
                                     shown(t["subscription"]), shown(t["model_scope"]), billing))
    return lines


def frozen(v):
    """V as read-only data: a dict as a mapping proxy, a list or tuple as a tuple, each part frozen in turn."""
    if isinstance(v, dict):
        return types.MappingProxyType({k: frozen(x) for k, x in v.items()})
    if isinstance(v, (list, tuple)):
        return tuple(frozen(x) for x in v)
    return v


def snapshot(doc):
    subs = {n: Subscription(s["service"], s["quota_source"], frozen(s["quota_credential"]), frozen(s["windows"]),
                            frozen(s["models"])) for n, s in doc["subscriptions"].items()}
    provs = {n: Provider(p["api"], p["endpoint"], p["subscription"], frozen(p["credential"]), frozen(p["headers"]))
             for n, p in doc["providers"].items()}
    pools = {n: Pool(p["subscription"], frozen(p["settings"])) for n, p in doc["pools"].items()}
    targets = {n: Target(t["harness"], t["provider"], t["model"], t["effort"], t["pool"], t["subscription"],
                         t["model_scope"], frozen(t["billing"])) for n, t in doc["targets"].items()}
    roles = {r: Binding(b.get("target"), b.get("rung"), b.get("attempts", 1)) for r, b in doc["roles"].items()}
    return Snapshot(types.MappingProxyType(subs), types.MappingProxyType(provs), types.MappingProxyType(pools),
                    types.MappingProxyType(targets), tuple(doc["ladder"]), types.MappingProxyType(roles))


def load(path):
    """The immutable Snapshot of the file at PATH. Raises Invalid (.problems: the check's lines) or Unreadable."""
    problems, doc = analyse(path)
    if problems:
        raise Invalid(problems)
    return snapshot(doc)


def report(problems):
    sys.stdout.write("".join("%s\n" % p for p in problems))
    return 1


def check(path):
    problems, _ = analyse(path)
    if problems:
        return report(problems)
    sys.stdout.write("OK\n")
    return 0


def listing(path, as_json):
    problems, doc = analyse(path)
    if problems:
        return report(problems)
    if as_json:
        sys.stdout.write(json.dumps(view(doc), sort_keys=True) + "\n")
    else:
        sys.stdout.write("".join(line + "\n" for line in text_lines(doc)))
    return 0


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


def sibling(name):
    """scheduler/<name>.py loaded by path (the script runs with python3 -I, so its folder is not on sys.path)."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py")
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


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
    """Exit 2 when --out lies inside the profiles folder or is one of the protected input files."""
    out_r, prof_r = real(out), real(profiles_dir)
    if out_r == prof_r or (prof_r != os.sep and out_r.startswith(prof_r + os.sep)):
        raise ConvertError("--out lies inside the profiles folder")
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
    r = ref(problems, "credentials", v)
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
            text += " (the running loop reads %s for AUTH=oauth)" % OAUTH_FILE
        ask(asks, "credentials." + pool, text)
    elif auth == "oauth":
        notes.append("note: profile %s: the running loop reads %s for AUTH=oauth and ignores TOKEN_FILE, which the "
                     "candidate names" % (show(pool), OAUTH_FILE))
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


def check_chosen_ladder(ch, targets, impl):
    if ch["ladder"] is None:
        return tuple(tuple(r) for r in impl)
    for rung in ch["ladder"]:
        for name in rung:
            if name not in targets:
                raise ConvertError("choices.ladder: names an unknown target")
    return ch["ladder"]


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
        text = "a target name or rung (1 to %d)" % len(chosen)
        if role in absent:
            ask(asks, "roles." + role, text)
            continue
        rl = role_ladders.get(role)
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
        order = order_raw.split(",")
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


def main(argv):
    # a line of output cannot fail to encode: a character the locale's encoding lacks is written as an escape
    sys.stdout.reconfigure(errors="backslashreplace")
    sys.stderr.reconfigure(errors="backslashreplace")
    op, a = (argv[0], argv[1:]) if argv else ("", [])
    try:
        if op == "check" and len(a) == 1:
            return check(a[0])
        if op == "list" and (len(a) == 1 or (len(a) == 2 and a[1] == "--json")):
            return listing(a[0], len(a) == 2)
        if op == "convert":
            opts = convert_options(a)
            if opts is not None:
                return convert(opts)
    except Unreadable as e:
        sys.stderr.write("targets.py: %s\n" % e)
        return 2
    except ConvertError as e:
        sys.stderr.write("targets.py: %s\n" % e)
        return 2
    except Needs as e:
        sys.stdout.write("".join(line + "\n" for line in e.lines))
        return 1
    except Exception:
        sys.stderr.write("targets.py: %s failed\n" % (op or "targets.py"))
        return 2
    sys.stderr.write("usage: targets.py check FILE | targets.py list FILE [--json] | targets.py convert --policy FILE "
                     "[--catalog FILE] [--profiles DIR] [--order a,b] [--choices FILE] --out FILE\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
