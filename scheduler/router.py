#!/usr/bin/env python3
"""The inference market's router (S31, S32): router.py pick chooses the best-value qualified catalog model for a role's rung
whose pool has capacity now, claims that pool through T06's selection and records the decision in state/routes.jsonl.
router.py start (S32) is the pick for a session start of one unit, and router.py refused holds a model a provider refused.

  router.py pick --policy FILE --catalog FILE --role ROLE --rung K [--exclude-model NAME]... [--exclude-pool POOL]...
                 [--pools A,B] [--needs CAPABILITY]... [--priority] [--unit KIND/ID]
                                  the pick, one JSON object (name, pool, harness, model, tier, effort, rung), exit 0; or
                                  "none", then one line per qualified candidate with its reason, exit 1 (no claim held);
                                  exit 2 with a message on stderr when an argument, a file, a role or a rung is no good
  router.py start --state DIR --role ROLE --kind KIND [--policy FILE] [--catalog FILE] [--priority] [--unit KIND/ID]
                 [--read-only]
                                  the pick for the unit whose state folder is DIR (absolute): its rung is k, the integer in
                                  DIR/starts (its failed starts; missing, empty or not a number is 0) plus one, capped at
                                  the ladder's length, and the pick is asked for the rung k-1. Its pools are SCHED_PROFILES
                                  (a comma list) when set and not empty, else SCHED_PROFILE when set and not empty, else
                                  every catalog pool; --needs roles for the kinds node, followup, update and feedback;
                                  --priority when given. --read-only (S17) qualifies only a catalog model whose pool profile
                                  has a read-only start on the OAuth credential (harness.py's check, S17). Excluded: the
                                  models held in state/model-holds.json (a hold that has not ended) and the models
                                  DIR/refused names at that rung. The claim key is DIR and the record's unit is --unit. The
                                  output is pick's, except that after "none" come one line per catalog model of the rung's
                                  tiers and effort, with its reason: "held until TIME", "refused by this unit at this rung",
                                  or pick's reason. DIR/starts is not changed.
  router.py refused --state DIR [--catalog FILE]
                                  the model of DIR/route.json (the pick of the unit's last start) was refused: "<rung>
                                  <name>" is appended to DIR/refused, and the model is held in state/model-holds.json until
                                  now plus its pool's COOLDOWN (the profile's COOLDOWN, else 300 s); exit 0. A route.json
                                  that is missing, empty or not a route: exit 2 with a message, nothing changed.

FILE is a version 2 policy (scheduler/models.py, S31), checked against CATALOG, the S30 catalog (scheduler/catalog.py).
The defaults of start's and refused's files are $HOME/.config/noodlebot/models.json and catalog.json.
A catalog model qualifies when its tier is in the rung's range, its efforts include the rung's effort, neither the model
nor its pool is excluded, its pool is in --pools when that is given, and its pool's harness has every --needs capability
(the backend's capabilities(), scheduler/harness.py; "roles" is the backend's roles_capable()). Every catalog model has an
order key, and the models are ordered by it with a stable sort, so that a tie keeps the catalog's order:
  - a subscription model first, by its pool's most used window: the highest utilization among the pool's windows in
    $NOODLEBOT_DATA/state/capacities.json (T06's ledger, read before any selection). A pool with no reading counts as 0.0,
    and a missing or unreadable ledger gives no readings;
  - then each metered model by its blended price, token_mix.input x input_usd_per_mtok + token_mix.output x
    output_usd_per_mtok with the mix normalised to sum 1, cheapest first.
The candidates are asked in that order, capacity.py select --profiles POOL --claim KEY (with --priority when given), once
per pool. The first pool selected keeps its claim and its reservation, and the model asked for it is the pick; no pool
after it is asked. A refused pool's reason (capacity.py's text after "none: ") is the reason of each of its other
candidates. KEY is the --unit value, which holds the unit's ID; with no --unit it is router/PID; start's KEY is DIR.

Each decision appends one line to state/routes.jsonl under an exclusive lock on state/routes.lock: time, unit, role, rung,
tiers, effort, candidates (the name, key and outcome of every catalog model, in the order above: chosen, refused: REASON,
or not qualified: REASON) and pick (the pick's object, or "none"). A record that cannot be written is a message on stderr;
the decision stands.

A hold is one entry of state/model-holds.json, {"NAME": {"pool": P, "until": EPOCH}}, in force while EPOCH is later than
now. The file is read under no lock; refused writes it under an exclusive lock on state/model-holds.lock, by a temporary
file renamed over it, and drops the holds that have ended. The COOLDOWN is the pool's catalog.profile() setting, in seconds.

Standard library only. The sibling modules are loaded by path, as python3 -I leaves this folder off sys.path.
"""
import argparse
import datetime
import fcntl
import importlib.util
import json
import math
import os
import re
import subprocess
import sys
import time
import uuid
from fractions import Fraction

sys.dont_write_bytecode = True   # the modules loaded below leave no __pycache__ in a deployed checkout

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import harness   # share dispatch's adapter registry, including adapters registered at runtime

UNIT = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
REFUSED = "none:"   # the start of capacity.py's line when it selects no profile: "none: " and the reasons
KINDS = ("node", "followup", "update", "feedback", "adopt", "triage", "pickup", "review")
ROLE_KINDS = ("node", "followup", "update", "feedback")   # the kinds whose sessions dispatch role agents (S25 D1, S32)
DEFAULT_COOLDOWN = 300   # seconds: a refused model's hold when its pool's profile gives no COOLDOWN


class Bad(Exception):
    """An argument, file, role or rung that cannot be used (exit 2): each of its lines goes to stderr."""

    def __init__(self, lines):
        super().__init__(lines)
        self.lines = lines


def sibling(name):
    """scheduler/NAME, loaded by its path (as models.py loads catalog.py)."""
    spec = importlib.util.spec_from_file_location(name[:-3], os.path.join(HERE, name))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


models = sibling("models.py")    # the version 2 policy: read_policy, version_2, check_v2, V2_ROLES, show, not_regular
catalog = sibling("catalog.py")  # the S30 catalog: load, pools_of, harness_of, POOL, word


class LazySibling:
    """sibling(name), loaded at its first attribute use rather than at import."""

    def __init__(self, name):
        self._name, self._module = name, None

    def __getattr__(self, attr):
        if self._module is None:
            self._module = sibling(self._name)
        return getattr(self._module, attr)


# Only target code uses capacity.py: legacy pick and start must not run it on import (S45's wrapper of it does work).
target_capacity = LazySibling("capacity.py")


def _target_record(state, record):
    """Append target-route evidence under its state lock; a log failure does not undo a selection."""
    try:
        os.makedirs(state, exist_ok=True)
        with open(os.path.join(state, "routes.lock"), "a") as lk:
            fcntl.flock(lk, fcntl.LOCK_EX)
            with open(os.path.join(state, "routes.jsonl"), "a", encoding="utf-8") as stream:
                stream.write(json.dumps(record, sort_keys=True) + "\n")
    except OSError as e:
        sys.stderr.write("router.py: route decision was not recorded (%s)\n" % (e.strerror or e))


def _blocked_reason(blocked, name, pool, now):
    """A live target or pool refusal from a roles request, else None."""
    if not isinstance(blocked, dict):
        return None
    for held, value in blocked.items():
        if isinstance(value, str):
            scope, until, reason = "target", float("inf"), value
        elif isinstance(value, dict):
            scope = value.get("scope", "target")
            until = value.get("until", float("inf"))
            reason = value.get("reason", "refused")
        else:
            continue
        try:
            active = float(until) > now
        except (TypeError, ValueError, OverflowError):
            active = True
        if active and ((scope == "pool" and value.get("pool", held) == pool)
                       or (scope != "pool" and held == name)):
            return str(reason)
    return None


def _target_static_reason(snap, name, kind, guard):
    target = snap.targets[name]
    provider = snap.providers[target.provider]
    try:
        result = harness.target_validate(target, provider)
        caps = harness.target_capabilities(target, provider)
        if kind not in caps["kinds"] or guard is not None and guard not in caps["roles"]:
            return "unsupported session kind or guard"
        if not all(caps["operations"].get(op) for op in harness.TARGET_OPERATIONS):
            return "missing target operation"
    except Exception as e:
        return "target validation failed (%s)" % type(e).__name__
    if not isinstance(result, dict) or result.get("status") != "ok":
        reasons = result.get("reasons") if isinstance(result, dict) else None
        return "; ".join(str(x) for x in reasons) if reasons else "target is unavailable"
    return None


def _target_window_reason(snap, target, values, now):
    """The active hard quota and soft holds (the five-hour projection and the weekly pace) for one subscription pool."""
    if target.subscription is None:
        return None
    windows = values["windows"]
    pool_limits = snap.pools[target.pool].settings.get("quota", {}).get("max_utilization", {})
    sub_limits = snap.subscriptions[target.subscription].windows
    for name, rec in windows.items():
        if rec["resetsAt"] <= now:
            continue
        # The capacity ledger calls the subscription's weekly window seven_day.
        if name == "seven_day":
            name = "weekly"
        status = rec.get("status", "allowed")
        if status != "allowed" and not (name == "weekly" and status == "allowed_warning"):
            return "%s window %s" % (name.replace("_", "-"), status)
        limit = pool_limits.get(name, sub_limits.get(name, {}).get("max_utilization"))
        if limit is not None and rec["utilization"] >= limit / 100.0:
            return "%s window reached its configured max_utilization" % name.replace("_", "-")
    usage = target_capacity.usage
    if usage is not None:
        # The soft holds that capacity.py's select reads, as usage.holds makes them: the five-hour projection and, with
        # USAGE_7D_PACE=1, the weekly window more than USAGE_7D_MARGIN (default 0.10) ahead of its pace for the week.
        current = {name: dict(rec, status=rec.get("status", "allowed")) for name, rec in windows.items()}
        samples = usage.window_samples(current, values["samples"], now)
        limit = target_capacity.finite(os.environ.get("USAGE_5H_LIMIT"))
        margin = target_capacity.finite(os.environ.get("USAGE_7D_MARGIN"))
        _, soft, _, _, _ = usage.holds(current, samples, now, 0.90 if limit is None else limit,
                                       0.10 if margin is None else margin, os.environ.get("USAGE_7D_PACE") == "1")
        if soft:
            return soft[0]
    return None


def _target_capacity_reason(snap, target, state, led, key, now, reserve):
    """The pool, spend and monthly admission checks under the capacities ledger lock."""
    settings = snap.pools[target.pool].settings
    values = target_capacity.values(led["profiles"].get(target.pool, {}))
    quota = _target_window_reason(snap, target, values, now)
    if quota:
        return quota
    if any(key in profile.get("claims", {}) for profile in led["profiles"].values()):
        return "session already claimed"
    if values["balance_hold"]:
        return "balance hold"
    if (values["cooldown_until"] or 0) > now:
        return target_capacity.cooldown_text(values["cooldown_until"])
    claims = values["claims"]
    maximum = settings.get("max_sessions")
    if isinstance(maximum, int):
        running = target_capacity.live_count(state, target.pool, claims)
        pending = target_capacity.pending(claims, None, now, target_capacity.start_gap())
        if running + pending >= maximum:
            return "session cap %d reached" % maximum
    if target.subscription is None:
        exposure = values["settled_usd"] + values["unknown_usd"]
        exposure += sum(v["reserve"] for v in claims.values())
        exposure += sum(v["reserve"] for v in values["ended"])
        cap = settings.get("spend_cap_usd")
        for label, ceiling in (("provider cap", values["provider_cap_usd"]), ("balance", values["balance_usd"])):
            if ceiling is not None and ceiling < (cap if cap is not None else exposure + reserve):
                return "%s below admission budget" % label
        if isinstance(cap, (int, float)) and exposure + reserve > cap + target_capacity.TOL:
            return "pool spend cap %.2f would be exceeded" % cap
        budget, problem = target_capacity.read_budget(target_capacity.budget_file())
        if problem:
            return problem
        if budget is not None:
            month, _, _, _, spent = target_capacity.monthly(led, now)
            if spent + reserve > budget + target_capacity.TOL:
                return "monthly budget %.2f for %s would be exceeded" % (budget, month)
    return None


def claim_target(snap, state, key, role, rung, blocked=None, kind=None, guard=None):
    """Resolve and claim one target for a role attempt from an immutable S49 snapshot.

    The rung is the role attempt number: a binding beginning at rung K tries K for attempt 1, K+1 for attempt 2, and so on.
    The selected pool claim and spend reservation are published under capacities.lock before the route is returned.
    """
    if not isinstance(key, str) or not key.strip() or "\0" in key:
        raise ValueError("invalid target claim key")
    now = time.time()
    binding = snap.roles.get(role)
    names = []
    actual_rung = None
    if binding is not None and binding.target is not None:
        if type(rung) is int and rung == 1:
            names = [binding.target]
        actual_rung = binding.rung
    elif binding is not None and type(rung) is int and rung >= 1:
        actual_rung = binding.rung + rung - 1
        if 1 <= actual_rung <= len(snap.ladder):
            names = list(snap.ladder[actual_rung - 1])
    if not names:
        result = {"target": None, "rejected": {}, "reason": "role or rung has no target", "key": key,
                  "role": role, "rung": actual_rung or rung, "pool": None, "harness": None, "claim_id": None}
        _target_record(state, dict(result, time=utc_text(now)))
        return result

    rejected = {}
    static = {}
    if role in ("tester", "implementer", "slice_reviewer", "final_reviewer", "difficult"):
        kind = kind or "roles"
        if role != "difficult":
            guard = "reviewer" if role.endswith("_reviewer") else role
    else:
        kind = kind or {"pickup": "adopt", "triage": "issue"}.get(role, "node")
    for name in names:
        if role == "difficult" and guard not in ("tester", "implementer", "reviewer"):
            rejected[name] = "missing or invalid original guard"
            continue
        reason = _target_static_reason(snap, name, kind, guard)
        if reason:
            rejected[name] = reason
        else:
            static[name] = snap.targets[name]
    mix = snap.token_mix

    def rank(name):
        target = static[name]
        if target.subscription is not None:
            # Use the most used active window in the same pool record as admission.
            windows = target_capacity.observation(ledger, target.pool, now)
            used = max((w["utilization"] for w in windows), default=0.0)
            return (0, used, names.index(name))
        # The divisor is common to every candidate. Preserve exact decimal ties.
        rates = target.billing
        price = sum(Fraction(str(mix[side])) * Fraction(str(rates[side + "_usd_per_mtok"]))
                    for side in ("input", "output"))
        return (1, price, names.index(name))

    ordered = list(static)

    try:
        os.makedirs(state, exist_ok=True)
        fd = target_capacity.lock(state)
        if fd is None:
            raise OSError("capacities.json cannot be locked")
    except OSError as e:
        reason = "capacities.json cannot be locked"
        for name in ordered:
            rejected.setdefault(name, reason)
        result = {"target": None, "rejected": rejected, "reason": reason, "key": key, "role": role,
                  "rung": actual_rung or rung, "pool": None, "harness": None, "claim_id": None}
        _target_record(state, dict(result, time=utc_text(now)))
        return result

    chosen = None
    try:
        ledger, writable, issue = target_capacity.accounting(state, fd)
        if not writable:
            for name in ordered:
                rejected.setdefault(name, "capacities.json %s" % issue)
        else:
            now = time.time()
            ordered.sort(key=rank)
            refused_pools = {}
            for name in ordered:
                target = static[name]
                reason = _blocked_reason(blocked, name, target.pool, now)
                if reason:
                    rejected[name] = reason
                    continue
                if target.pool in refused_pools:
                    rejected[name] = refused_pools[target.pool]
                    continue
                settings = snap.pools[target.pool].settings
                metered = target.subscription is None
                reserve = settings.get("reserve_usd", 1.0) if metered else 0.0
                reason = _target_capacity_reason(snap, target, state, ledger, key, now, reserve)
                if reason:
                    rejected[name] = reason
                    refused_pools[target.pool] = reason
                    continue
                entry = ledger["profiles"].setdefault(target.pool, {})
                claims = entry.setdefault("claims", {})
                cl = {"time": now, "reserve": reserve, "claim_id": uuid.uuid4().hex, "metered": metered,
                      "unknown_usd": settings.get("unknown_usd", 1.0) if metered else 0.0}
                claims[key] = cl
                try:
                    result = target_capacity.write(state, ledger, claim=cl)
                except OSError:
                    result = ["capacities.json cannot be written"]
                if result:
                    claims.pop(key, None)
                    rejected[name] = "; ".join(result)
                    refused_pools[target.pool] = rejected[name]
                    continue
                chosen = (name, target, cl)
                break
    finally:
        os.close(fd)

    selected_name = chosen[0] if chosen else None
    for name in ordered:
        if name != selected_name and name not in rejected:
            rejected[name] = "not selected after another target was admitted"
    if chosen:
        name, target, cl = chosen
        result = {"target": name, "rejected": rejected, "reason": "admitted after candidate checks", "key": key,
                  "role": role, "rung": actual_rung or rung, "pool": target.pool, "harness": target.harness,
                  "model": target.model, "effort": target.effort, "claim_id": cl["claim_id"],
                  "metered": cl["metered"], "unknown_usd": cl["unknown_usd"], "reserve": cl["reserve"]}
    else:
        reason = "; ".join(dict.fromkeys(rejected.values())) if rejected else "no eligible target"
        result = {"target": None, "rejected": rejected, "reason": reason, "key": key, "role": role,
                  "rung": actual_rung or rung, "pool": None, "harness": None, "claim_id": None}
    _target_record(state, dict(result, time=utc_text(now)))
    return result


def rung_arg(s):
    if not (s.isascii() and s.isdigit()):
        raise argparse.ArgumentTypeError("the rung is a whole number from 0 (the ladder's first rung is 0)")
    return int(s)


def unit_arg(s):
    if not UNIT.fullmatch(s):
        raise argparse.ArgumentTypeError("the unit is KIND/ID, for example node/S31")
    return s


def pool_names(s):
    """The pool names of a comma list, blanks and empty items left out."""
    return frozenset(p.strip() for p in s.split(",") if p.strip())


def pools_arg(s):
    pools = pool_names(s)
    if not pools:
        raise argparse.ArgumentTypeError("the pools are a comma list of pool names")
    return pools


def runtime_root():
    """$NOODLEBOT_DATA, else ~/.local/share/noodlebot (as capacity.py finds it)."""
    default = os.path.join(os.path.expanduser("~"), ".local/share/noodlebot")
    return os.path.abspath(os.environ.get("NOODLEBOT_DATA") or default)


def home_file(name):
    """$HOME/.config/noodlebot/NAME: the default policy and catalog of start and refused."""
    return os.path.join(os.path.expanduser("~"), ".config", "noodlebot", name)


def finite(v):
    return type(v) in (int, float) and math.isfinite(v)


def readings(data):
    """{pool: its most used window's utilization}, from state/capacities.json. A pool with no reading is not in it. A
    missing ledger gives none; a ledger that cannot be read gives none too, and that is said on stderr."""
    path = os.path.join(data, "state", "capacities.json")
    try:
        if models.not_regular(path):
            raise OSError("not a regular file")
        with open(path, encoding="utf-8") as f:
            led = json.load(f)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError, RecursionError) as e:
        sys.stderr.write("router.py: %s gives no readings (%s)\n" % (path, e))
        return {}
    out = {}
    profiles = led.get("profiles") if isinstance(led, dict) else None
    for pool, rec in (profiles.items() if isinstance(profiles, dict) else ()):
        windows = rec.get("windows") if isinstance(rec, dict) else None
        values = [w.get("utilization") for w in (windows.values() if isinstance(windows, dict) else ())
                  if isinstance(w, dict)]
        values = [v for v in values if finite(v)]
        if values:
            out[pool] = max(values)
    return out


def order_key(m, used, mix):
    """(the sort key, the key's text) of the catalog model m (valid): a subscription model's (0, its pool's most used
    window, 0.0 with no reading), a metered model's (1, its blended price per million tokens); mix is token_mix."""
    if m["cost"] == "subscription":
        u = used.get(m["pool"], 0.0)
        return (0, u), "subscription, most used window %g" % u
    total = mix["input"] + mix["output"]
    t_in, t_out = mix["input"] / total, mix["output"] / total
    price = t_in * m["cost"]["input_usd_per_mtok"] + t_out * m["cost"]["output_usd_per_mtok"]
    return (1, price), "metered, blended %g USD per million tokens" % price


def harness_caps(name):
    """The capabilities of the backend called name: its capabilities(), and "roles" when its roles_capable() says so. That
    is harness.roles_capable()'s rule, asked of this backend rather than of the environment's (roles is no line of
    capabilities(), S25 D1); a backend without roles_capable() has the role agents."""
    be = harness._load(name)
    have = set(be.capabilities())
    roles = bool(be.roles_capable()) if hasattr(be, "roles_capable") else True
    if roles:
        have.add("roles")
    return have


def reasons(m, harness_name, a, lo, hi, effort, caps):
    """The reasons the catalog model m does not qualify for the rung (none: it qualifies). caps: the capabilities of the
    harnesses looked up so far, by name."""
    why = []
    if m["name"] in a.exclude_model:
        why.append("model excluded (--exclude-model)")
    if m["pool"] in a.exclude_pool:
        why.append("pool %s excluded (--exclude-pool)" % m["pool"])
    if a.pools is not None and m["pool"] not in a.pools:
        why.append("pool %s is outside --pools %s" % (m["pool"], ",".join(sorted(a.pools))))
    if not lo <= m["tier"] <= hi:
        why.append("tier %d is outside the rung's %d-%d" % (m["tier"], lo, hi))
    if effort not in m["efforts"]:
        why.append("effort %s is not among its efforts (%s)" % (effort, ", ".join(m["efforts"])))
    if a.needs:
        if harness_name not in caps:
            caps[harness_name] = harness_caps(harness_name)
        lacks = [c for c in dict.fromkeys(a.needs) if c not in caps[harness_name]]
        if lacks:
            why.append("harness %s lacks %s" % (harness_name, ", ".join(lacks)))
    if getattr(a, "read_only", False):   # S17: a review start asks for a read-only-capable OAuth pool
        ro = harness._read_only_reason(m["pool"])
        if ro:
            why.append(ro)
    return why


def select(pool, claim, priority):
    """capacity.py select for POOL under CLAIM: (True, "") when it selects the pool, else (False, the reason it gives). Its
    status lines on stderr name their profile and are passed on; a run that gives no selection refuses the pool."""
    cmd = [sys.executable, "-I", os.path.join(HERE, "capacity.py"), "select", "--profiles", pool, "--claim", claim]
    if priority:
        cmd.append("--priority")
    run = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding="utf-8", errors="replace")
    sys.stderr.write(run.stderr)
    line = run.stdout.strip()
    if run.returncode == 0 and line == pool:
        return True, ""
    if line.startswith(REFUSED):
        return False, line[len(REFUSED):].strip() or "capacity.py gave no reason"   # capacity.py's own text, as is
    return False, "capacity.py gave no selection (exit %d)" % run.returncode


def record(data, rec):
    """Appends REC to state/routes.jsonl as one line, under an exclusive lock on state/routes.lock. A record that cannot be
    written is a message on stderr: the decision stands."""
    state = os.path.join(data, "state")
    try:
        os.makedirs(state, exist_ok=True)
        with open(os.path.join(state, "routes.lock"), "a") as lk:
            fcntl.flock(lk, fcntl.LOCK_EX)
            with open(os.path.join(state, "routes.jsonl"), "a", encoding="utf-8") as f:
                f.write(json.dumps(rec, sort_keys=True) + "\n")
    except OSError as e:
        sys.stderr.write("router.py: the decision is not recorded in routes.jsonl (%s)\n" % (e.strerror or e))


def load(a):
    """(the parsed catalog, the role's ladder). Bad when the catalog, the policy or the role cannot be used; models.Unreadable
    and catalog.Unusable when a file or a profile cannot be read."""
    parsed, problems = catalog.load(a.catalog)
    if problems:
        raise Bad(["catalog: %s" % p for p in problems])
    d, top = models.read_policy(a.policy)
    if top is not None:
        raise Bad([top])
    if not models.version_2(d):
        raise Bad(["version: the router picks from a version 2 policy"])
    problems = models.check_v2(d, parsed["models"])
    if problems:
        raise Bad(problems)
    if a.role not in models.V2_ROLES:
        raise Bad(["unknown role %s (roles: %s)" % (models.show(a.role), ", ".join(models.V2_ROLES))])
    return parsed, d[a.role]["ladder"]


def tiers(role, ladder, rung):
    """(LO, HI, effort) of the ladder's rung (from 0). Bad when the rung is past the ladder's end."""
    if rung >= len(ladder):
        raise Bad(["%s has rungs 0 to %d, so rung %d is past its end" % (role, len(ladder) - 1, rung)])
    lo, hi = ladder[rung]["tiers"]
    return lo, hi, ladder[rung]["effort"]


def choose(a, parsed, ladder, claim, notes):
    """The pick for a's role and rung under the claim key CLAIM: the candidates asked in order, the record, and the output.
    notes: None for pick; for start, {model name: its reason} for the models held or refused, whose reason the listing
    after "none" gives in place of pick's."""
    lo, hi, effort = tiers(a.role, ladder, a.rung)
    data = runtime_root()
    settings = catalog.pools_of(parsed["models"])
    used = readings(data)   # read before any selection: the selections below change the ledger
    mix = parsed.get("token_mix")
    caps = {}
    entries = []
    for m in parsed["models"]:
        h = catalog.harness_of(m["pool"], settings[m["pool"]])
        rank, text = order_key(m, used, mix)
        entries.append({"name": m["name"], "pool": m["pool"], "harness": h, "model": m["model"], "tier": m["tier"],
                        "efforts": m["efforts"], "rank": rank, "text": text,
                        "why": reasons(m, h, a, lo, hi, effort, caps)})
    order = sorted(range(len(entries)), key=lambda i: entries[i]["rank"])   # stable: a tie keeps the catalog's order
    outcome = {}
    chosen = None
    refused = {}   # pool -> the reason its selection gave
    for i in order:
        e = entries[i]
        if e["why"]:
            outcome[i] = "not qualified: " + "; ".join(e["why"])
        elif chosen is not None:
            outcome[i] = "not qualified: not tried, %s was chosen" % entries[chosen]["name"]
        elif e["pool"] in refused:
            outcome[i] = "refused: " + refused[e["pool"]]
        else:
            ok, reason = select(e["pool"], claim, a.priority)
            if ok:
                chosen = i
                outcome[i] = "chosen"
            else:
                refused[e["pool"]] = reason
                outcome[i] = "refused: " + reason
    result = None
    if chosen is not None:
        e = entries[chosen]
        result = {"name": e["name"], "pool": e["pool"], "harness": e["harness"], "model": e["model"], "tier": e["tier"],
                  "effort": effort, "rung": a.rung}
    record(data, {"time": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                  "unit": a.unit, "role": a.role, "rung": a.rung, "tiers": [lo, hi], "effort": effort,
                  "candidates": [{"name": entries[i]["name"], "key": entries[i]["text"], "outcome": outcome[i]}
                                 for i in order],
                  "pick": "none" if result is None else result})
    if result is None:
        if getattr(a, "read_only", False):
            # S17: as a refused capacity.py select does, leave the capacity record initialized and unclaimed after a hold
            select("", claim, a.priority)
        sys.stdout.write("none\n")
        for i in order:
            e = entries[i]
            if notes is None:
                if not e["why"]:
                    sys.stdout.write("%s %s\n" % (e["name"], outcome[i]))
            elif lo <= e["tier"] <= hi and effort in e["efforts"]:
                sys.stdout.write("%s %s\n" % (e["name"], notes.get(e["name"]) or outcome[i]))
        return 1
    sys.stdout.write(json.dumps(result, sort_keys=True) + "\n")
    return 0


def pick(a):
    parsed, ladder = load(a)
    return choose(a, parsed, ladder, a.unit or "router/%d" % os.getpid(), None)


def allowed_pools():
    """The --pools of a start: SCHED_PROFILES (a comma list) when set and not empty, else SCHED_PROFILE when set and not
    empty, else None (every catalog pool)."""
    for var in ("SCHED_PROFILES", "SCHED_PROFILE"):
        text = os.environ.get(var, "")
        if text:
            pools = pool_names(text)
            if not pools:
                raise Bad(["%s names no pool" % var])
            return pools
    return None


def starts_of(state):
    """The unit's failed starts, S07's count: the integer in DIR/starts. A missing, empty or non-numeric file is 0."""
    try:
        with open(os.path.join(state, "starts"), encoding="utf-8", errors="replace") as f:
            text = f.read().strip()
    except OSError:
        return 0
    return int(text) if text.isascii() and text.isdigit() else 0


def refused_names(state, rung):
    """The models DIR/refused names at the rung (from 0): its lines "<rung> <name>". A missing file names none, and a line
    that is not of that form is left out."""
    try:
        with open(os.path.join(state, "refused"), encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except OSError:
        return []
    names = []
    for line in lines:
        parts = line.split()
        if len(parts) == 2 and parts[0].isascii() and parts[0].isdigit() and int(parts[0]) == rung:
            names.append(parts[1])
    return names


def read_holds(data):
    """{model name: {"pool": P, "until": EPOCH}} from state/model-holds.json, the holds as written (the ended ones too). A
    missing file gives none; a file that cannot be read gives none, and that is said on stderr. An entry that is no hold
    is left out."""
    path = os.path.join(data, "state", "model-holds.json")
    try:
        if models.not_regular(path):
            raise OSError("not a regular file")
        with open(path, encoding="utf-8") as f:
            raw = json.load(f)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError, RecursionError) as e:
        sys.stderr.write("router.py: %s gives no holds (%s)\n" % (path, getattr(e, "strerror", None) or e))
        return {}
    if not isinstance(raw, dict):
        sys.stderr.write("router.py: %s gives no holds (not an object)\n" % path)
        return {}
    return {k: v for k, v in raw.items() if isinstance(v, dict) and finite(v.get("until"))}


def hold(data, name, pool, until, now):
    """Holds model NAME on POOL until UNTIL in state/model-holds.json, under an exclusive lock on state/model-holds.lock. The
    holds that have ended by NOW are dropped. The file is written as a temporary file that is renamed over it."""
    state = os.path.join(data, "state")
    os.makedirs(state, exist_ok=True)
    with open(os.path.join(state, "model-holds.lock"), "a") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        holds = {k: v for k, v in read_holds(data).items() if v["until"] > now}
        holds[name] = {"pool": pool, "until": until}
        path = os.path.join(state, "model-holds.json")
        tmp = "%s.%d.tmp" % (path, os.getpid())
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(json.dumps(holds, sort_keys=True) + "\n")
        os.replace(tmp, path)


def cooldown(pool, settings):
    """The pool's COOLDOWN in seconds: the value of its profile's settings (catalog.profile), DEFAULT_COOLDOWN when it has
    none. Bad when the value is not a finite number, zero or more (the value itself is not repeated)."""
    text = (settings or {}).get("COOLDOWN", "")
    if text == "":
        return DEFAULT_COOLDOWN
    try:
        seconds = float(text)
    except ValueError:
        seconds = math.nan
    if not math.isfinite(seconds) or seconds < 0:
        raise Bad(["profile %s: COOLDOWN must be a finite number, zero or more" % pool])
    return seconds


def read_route(state):
    """DIR/route.json, the pick of the unit's last start: {"name", "pool", "rung"}. Bad when the file is missing, cannot be
    read, is empty, is not JSON or is no route."""
    path = os.path.join(state, "route.json")
    try:
        if models.not_regular(path):
            raise OSError("not a regular file")
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except (OSError, ValueError) as e:
        raise Bad(["%s cannot be read (%s)" % (path, getattr(e, "strerror", None) or e)])
    if not text.strip():
        raise Bad(["%s is empty: the unit has no route" % path])
    try:
        route = json.loads(text)
    except (ValueError, RecursionError):
        raise Bad(["%s is not JSON" % path])
    if not isinstance(route, dict):
        route = {}
    name, pool, rung = route.get("name"), route.get("pool"), route.get("rung")
    if not (catalog.word(name) and isinstance(pool, str) and catalog.POOL.fullmatch(pool)
            and type(rung) is int and rung >= 0):
        raise Bad(["%s is no route: it needs the name, the pool and the rung of a pick" % path])
    return {"name": name, "pool": pool, "rung": rung}


def utc_text(epoch):
    """An epoch second written as the record's UTC time (the number itself when the calendar cannot show it)."""
    try:
        return datetime.datetime.fromtimestamp(epoch, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except (OverflowError, OSError, ValueError):
        return str(epoch)


def start(a):
    """router.py start: the pick for the unit's next session start (the module's header says what it asks)."""
    if not os.path.isdir(a.state):
        raise Bad(["--state %s is not a folder" % a.state])
    parsed, ladder = load(a)
    rung = min(starts_of(a.state) + 1, len(ladder)) - 1
    now = int(time.time())
    held = {k: v for k, v in read_holds(runtime_root()).items() if v["until"] > now}
    here = refused_names(a.state, rung)
    names = sorted(set(held) | set(here))
    notes = {}
    for name in names:
        parts = []
        if name in held:
            parts.append("held until %s" % utc_text(held[name]["until"]))
        if name in here:
            parts.append("refused by this unit at this rung")
        notes[name] = "; ".join(parts)
    pa = argparse.Namespace(role=a.role, rung=rung, exclude_model=names, exclude_pool=[], pools=allowed_pools(),
                            needs=["roles"] if a.kind in ROLE_KINDS else [], priority=a.priority, unit=a.unit,
                            read_only=a.read_only)
    return choose(pa, parsed, ladder, a.state, notes)


def refuse(a):
    """router.py refused: the model of the unit's last start is held for its pool's COOLDOWN, and its refusal is the unit's
    at the route's rung. Nothing changes when DIR/route.json cannot be used or the catalog is not valid (Bad)."""
    route = read_route(a.state)
    parsed, problems = catalog.load(a.catalog)
    if problems:
        raise Bad(["catalog: %s" % p for p in problems])
    now = int(time.time())
    seconds = cooldown(route["pool"], catalog.pools_of(parsed["models"]).get(route["pool"]))
    hold(runtime_root(), route["name"], route["pool"], int(now + seconds), now)
    with open(os.path.join(a.state, "refused"), "a", encoding="utf-8") as f:
        f.write("%d %s\n" % (route["rung"], route["name"]))
    return 0


def main(argv):
    sys.stdout.reconfigure(errors="backslashreplace")
    sys.stderr.reconfigure(errors="backslashreplace")
    ap = argparse.ArgumentParser(prog="router.py", allow_abbrev=False)
    sub = ap.add_subparsers(dest="command", required=True)
    p = sub.add_parser("pick", allow_abbrev=False, help="the best-value qualified model whose pool has capacity")
    p.add_argument("--policy", required=True, help="the version 2 policy file")
    p.add_argument("--catalog", required=True, help="the S30 catalog file")
    p.add_argument("--role", required=True)
    p.add_argument("--rung", required=True, type=rung_arg, help="the rung, from 0")
    p.add_argument("--exclude-model", action="append", default=[], metavar="NAME")
    p.add_argument("--exclude-pool", action="append", default=[], metavar="POOL")
    p.add_argument("--pools", type=pools_arg, metavar="A,B", help="the pools allowed, a comma list")
    p.add_argument("--needs", action="append", default=[], metavar="CAPABILITY")
    p.add_argument("--priority", action="store_true", help="a soft hold does not refuse (capacity.py --priority)")
    p.add_argument("--unit", type=unit_arg, metavar="KIND/ID", help="the unit the claim and the record name")
    s = sub.add_parser("start", allow_abbrev=False,
                       help="the pick for a session start of a unit (its rung from its starts)")
    s.add_argument("--state", required=True, metavar="DIR", help="the unit's state folder")
    s.add_argument("--role", required=True)
    s.add_argument("--kind", required=True, choices=KINDS)
    s.add_argument("--policy", default=home_file("models.json"),
                   help="the version 2 policy file (default: ~/.config/noodlebot/models.json)")
    s.add_argument("--catalog", default=home_file("catalog.json"),
                   help="the S30 catalog file (default: ~/.config/noodlebot/catalog.json)")
    s.add_argument("--priority", action="store_true", help="a soft hold does not refuse (capacity.py --priority)")
    s.add_argument("--read-only", action="store_true",
                   help="only a model whose pool profile has a read-only start on the oauth credential (S17)")
    s.add_argument("--unit", type=unit_arg, metavar="KIND/ID", help="the unit the record names")
    r = sub.add_parser("refused", allow_abbrev=False, help="hold the model of the unit's last start, which was refused")
    r.add_argument("--state", required=True, metavar="DIR", help="the unit's state folder")
    r.add_argument("--catalog", default=home_file("catalog.json"),
                   help="the S30 catalog file (default: ~/.config/noodlebot/catalog.json)")
    a = ap.parse_args(argv)
    run = {"pick": pick, "start": start, "refused": refuse}[a.command]
    try:
        return run(a)
    except Bad as e:
        for line in e.lines:
            sys.stderr.write("router.py: %s\n" % line)
        return 2
    except Exception as e:   # the reason, never a traceback (a file or a profile that cannot be read: its message)
        sys.stderr.write("router.py: %s\n" % e)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
