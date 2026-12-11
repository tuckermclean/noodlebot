#!/usr/bin/env python3
"""The inference market's router (S31): router.py pick chooses the best-value qualified catalog model for a role's rung
whose pool has capacity now, claims that pool through T06's selection and records the decision in state/routes.jsonl.

  router.py pick --policy FILE --catalog FILE --role ROLE --rung K [--exclude-model NAME]... [--exclude-pool POOL]...
                 [--pools A,B] [--needs CAPABILITY]... [--priority] [--unit KIND/ID]
                                  the pick, one JSON object (name, pool, harness, model, tier, effort, rung), exit 0; or
                                  "none", then one line per qualified candidate with its reason, exit 1 (no claim held);
                                  exit 2 with a message on stderr when an argument, a file, a role or a rung is no good

FILE is a version 2 policy (scheduler/models.py, S31), checked against CATALOG, the S30 catalog (scheduler/catalog.py).
A catalog model qualifies when its tier is in the rung's range, its efforts include the rung's effort, neither the model
nor its pool is excluded, its pool is in --pools when that is given, and its pool's harness has every --needs capability
(the backend's capabilities(), scheduler/harness.py). Every catalog model has an order key, and the models are ordered by
it with a stable sort, so that a tie keeps the catalog's order:
  - a subscription model first, by its pool's most used window: the highest utilization among the pool's windows in
    $NOODLEBOT_DATA/state/capacities.json (T06's ledger, read before any selection). A pool with no reading counts as 0.0,
    and a missing or unreadable ledger gives no readings;
  - then each metered model by its blended price, token_mix.input x input_usd_per_mtok + token_mix.output x
    output_usd_per_mtok with the mix normalised to sum 1, cheapest first.
The candidates are asked in that order, capacity.py select --profiles POOL --claim KEY (with --priority when given), once
per pool. The first pool selected keeps its claim and its reservation, and the model asked for it is the pick; no pool
after it is asked. A refused pool's reason (capacity.py's text after "none: ") is the reason of each of its other
candidates. KEY is the --unit value, which holds the unit's ID; with no --unit it is router/PID.

Each decision appends one line to state/routes.jsonl under an exclusive lock on state/routes.lock: time, unit, role, rung,
tiers, effort, candidates (the name, key and outcome of every catalog model, in the order above: chosen, refused: REASON,
or not qualified: REASON) and pick (the pick's object, or "none"). A record that cannot be written is a message on stderr;
the decision stands. Standard library only. The sibling modules are loaded by path, as python3 -I leaves this folder off
sys.path.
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

sys.dont_write_bytecode = True   # the modules loaded below leave no __pycache__ in a deployed checkout

HERE = os.path.dirname(os.path.abspath(__file__))
UNIT = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
REFUSED = "none:"   # the start of capacity.py's line when it selects no profile: "none: " and the reasons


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
catalog = sibling("catalog.py")  # the S30 catalog: load, pools_of, harness_of
harness = sibling("harness.py")  # the backends, by name, for their capabilities()


def rung_arg(s):
    if not (s.isascii() and s.isdigit()):
        raise argparse.ArgumentTypeError("the rung is a whole number from 0 (the ladder's first rung is 0)")
    return int(s)


def unit_arg(s):
    if not UNIT.fullmatch(s):
        raise argparse.ArgumentTypeError("the unit is KIND/ID, for example node/S31")
    return s


def pools_arg(s):
    pools = frozenset(p.strip() for p in s.split(",") if p.strip())
    if not pools:
        raise argparse.ArgumentTypeError("the pools are a comma list of pool names")
    return pools


def runtime_root():
    """$NOODLEBOT_DATA, else ~/.local/share/noodlebot (as capacity.py finds it)."""
    default = os.path.join(os.path.expanduser("~"), ".local/share/noodlebot")
    return os.path.abspath(os.environ.get("NOODLEBOT_DATA") or default)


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
            caps[harness_name] = set(harness._load(harness_name).capabilities())
        lacks = [c for c in dict.fromkeys(a.needs) if c not in caps[harness_name]]
        if lacks:
            why.append("harness %s lacks %s" % (harness_name, ", ".join(lacks)))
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
    """(the parsed catalog, the rung's LO, HI and effort). Bad when the catalog, the policy, the role or the rung cannot be
    used; models.Unreadable and catalog.Unusable when a file or a profile cannot be read."""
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
    ladder = d[a.role]["ladder"]
    if a.rung >= len(ladder):
        raise Bad(["%s has rungs 0 to %d, so rung %d is past its end" % (a.role, len(ladder) - 1, a.rung)])
    lo, hi = ladder[a.rung]["tiers"]
    return parsed, lo, hi, ladder[a.rung]["effort"]


def pick(a):
    parsed, lo, hi, effort = load(a)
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
                        "rank": rank, "text": text, "why": reasons(m, h, a, lo, hi, effort, caps)})
    order = sorted(range(len(entries)), key=lambda i: entries[i]["rank"])   # stable: a tie keeps the catalog's order
    claim = a.unit or "router/%d" % os.getpid()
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
        sys.stdout.write("none\n")
        for i in order:
            if not entries[i]["why"]:
                sys.stdout.write("%s %s\n" % (entries[i]["name"], outcome[i]))
        return 1
    sys.stdout.write(json.dumps(result, sort_keys=True) + "\n")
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
    a = ap.parse_args(argv)
    try:
        return pick(a)
    except Bad as e:
        for line in e.lines:
            sys.stderr.write("router.py: %s\n" % line)
        return 2
    except Exception as e:   # the reason, never a traceback (a file or a profile that cannot be read: its message)
        sys.stderr.write("router.py: %s\n" % e)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
