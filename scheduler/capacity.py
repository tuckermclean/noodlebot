#!/usr/bin/env python3
"""The per-profile capacity record: eligibility, selection and its claims, the spending reservations, and refresh (T06 S2).

  capacity.py [--now EPOCH] select --profiles A,B,... --claim KEY [--priority] [--holder PID] [--kind KIND]
  capacity.py [--now EPOCH] release --profile P --claim KEY
  capacity.py [--now EPOCH] settle --profile P --claim KEY --basis reported|unknown|none [--cost USD]
                            [--earlier-cost USD] [--earlier-unknown N]
  capacity.py [--now EPOCH] settle-target --state-dir DIR --claim KEY
  capacity.py [--now EPOCH] hold --profile P --kind cooldown|balance [--until EPOCH]
  capacity.py [--now EPOCH] provider --profile P [--cap USD] [--balance USD]
  capacity.py [--now EPOCH] refresh --profile P
  capacity.py [--now EPOCH] pools

The record is $NOODLEBOT_DATA/state/capacities.json, {"profiles": {NAME: {...}}}, replaced atomically under an exclusive
lock on state/capacities.lock. state/capacities.initialized is written when the ledger is first created. A ledger that is
unreadable or corrupt, or missing after that marker, makes a metered profile ineligible with one status line; a true
first use (neither file) initializes it; a non-metered profile proceeds. A profile's settings are its S18 profile file,
read by the backend's own reader, and a codex profile's (S27) by harness.py's: no credential, never metered (METERED=1 refuses
it), and held by its Codex usage limit until the reset (codex_holds).

A profile is eligible while its credential is readable, no window is rejected and no balance hold is set, no cooldown
runs, no soft hold (the 5-hour projection, the 7-day pace) is set unless --priority, it is under MAX_SESSIONS (live
sessions plus pending claims), and, when METERED=1, the ledger is readable, SPEND_LIMIT_USD is finite, no provider cap or
balance is below it, and exposure plus the new reservation fits within it. A selection claims the profile under KEY and,
when metered, reserves SPEND_RESERVE_USD; release drops the claim; settle releases it and charges the result, and a session
that ended with no result keeps its reservation as exposure and is charged SPEND_UNKNOWN_USD. A claim counts as a running
session while KEY's session.pid names a live session, or, made with --holder, while that process runs (a loop that runs a
probe or a pickup run in the foreground holds its claim, T06-AC-14); any other claim is pending for SCHED_START_GAP
seconds. A resumed session's log holds an attempt per start: settle takes the last one's --basis and --cost, and the
others' reported cost (--earlier-cost) and number without one (--earlier-unknown, each charged SPEND_UNKNOWN_USD). The
admission budget bounds admission only: a running session is never cut off. Status lines go to stderr, one per line, each
naming its profile. A usage.py that cannot be used gives no readings for any profile: the stored windows stand, and a
stored window that is rejected and not yet reset still holds its profile (no other usage hold). S19 amendments (AC-4,
AC-2): a selection under KEY does not count KEY's own live session or claim (its unit folder is KEY: a resume replaces
that session), in the pid scan or the claims, and every other key counts as before; a hold --kind cooldown never
shortens a cooldown that runs longer (a limit end with no reading keeps it), and refresh still clears it.
The monthly budget (T08): $HOME/.config/noodlebot/budget holds MONTHLY_USD=<a finite number, zero or more>, as a
KEY=value line (a blank line and a # comment are skipped, a line without = is refused, the last MONTHLY_USD line
counts). With it a metered selection is refused with "monthly budget" when the spend of its UTC month (the month of
--now) plus its reserve passes MONTHLY_USD. The spend is, across every profile of the ledger, the settled and unknown
charges dated in the month (each profile's "months", each charge dated by the --now of its settle) plus the reservations
held now: the claims, the one being made excepted, and the ended ones dated in the month. No file: no monthly check. A
file that is unreadable or invalid refuses every metered profile, with one status line per select, until it is fixed; a
subscription profile is not affected. The budget bounds admissions only: a running session is never cut off, and its
cost still counts.
S33 amendment (AC-6): live_count does not count a unit folder with an unfinished role request (roles/<n>/request.json with no
result.json beside it), in the pid scan or the claims, so that its session does not hold its pool's MAX_SESSIONS slot
while a role session runs; the claim's spend reservation still counts.
No line repeats a profile file's text: a refusal names the profile, its file and a line's number (SPEC principle 4).
The output of select is the chosen profile's name, or "none: " and the reasons.
With --kind KIND (S28) a selection is for one session kind. node, followup, update and feedback dispatch role agents (S25
D1), so a profile whose harness lacks roles (the codex backend's roles_capable() is False: the built-in codex profile and a
file with HARNESS=codex) is refused for them, with the reason "harness <name> lacks roles" and a status line; the selection
goes on down the order. S17: with --kind review (a read-only review session) a profile whose harness has no read-only start
or whose claude-code credential is not OAuth is refused, with harness.py's reason and a status line, and the selection goes
on down the order. The other kinds, and no --kind, select as before.

W08: pools prints one JSON object, {"pools": [...], "month": ...}, read only. Each recorded pool, in the record's order,
gives its state (eligible, soft_hold, hard_hold or off), the reason select gives it (null when eligible), the epoch it
reopens (null when nothing says when), its harness, its windows, its running sessions and session cap and, for a metered
pool, its spend against its limit. The refusals are view's, as select judges them. month is the UTC month's metered
spend against MONTHLY_USD when the budget file is readable. It takes no lock, claim or reservation, writes nothing (not the
ledger, its marker, the lock or the state folder), makes no provider call and reads the Codex quota from its cache only.
A ledger that is missing, lost or corrupt gives "pools": [].

C06 (C06-AC-2, C06-AC-3): settle-target settles a target session's attempts, one billing record each from
harness.target_billing of DIR (its launch.json and target.attempts), into the pool each attempt names, once each. A
target-priced attempt adds its USD to the pool's settled_usd and to the UTC month's (--now). An unknown metered attempt
adds its unknown_usd to unknown_usd and to the month's, and the claim's reservation is kept as exposure in ended. A
subscription attempt is charged nothing and records the pool's windows observed at --now (observation) with
allowance_delta "unavailable". The records are the pool's settled_attempts, keyed by attempt id: an id already there adds
nothing (a repeat, a resume, a later month). The claim KEY is released; it is kept as ended only when a new attempt is
unknown. DIR's billing.jsonl is rewritten from the ledger's records. settle-target exits 1 and records nothing without
launch.json or attempts, or when the ledger is unreadable or not writable; when billing.jsonl cannot be written it exits 1
after recording the ledger, and the next call rewrites it. observation gives a pool's windows not yet reset at now: []
when there are none (unavailable).
"""
import argparse
import fcntl
import glob
import importlib.util
import json
import math
import os
import re
import stat
import sys
import tempfile
import time
import types

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
try:
    import usage   # the readings, their merge and the holds usage.py makes of them (T06-AC-1, T06-AC-2)
    if not all(callable(getattr(usage, f, None)) for f in ("readings", "merge", "window_samples", "holds")):
        raise AttributeError("usage.py has no readings, merge, window_samples or holds")
    USAGE_ERR = None
except Exception as e:   # no usable usage.py: no readings, so no window is read and no usage.holds
    usage, USAGE_ERR = None, "%s: %s" % (type(e).__name__, e)
try:
    import harness   # the harness's profile reader (S26): a profile file's HARNESS key names the harness that runs it
except (Exception, SystemExit):   # no usable harness.py: no profile file is read as a codex profile's
    harness = None

LEDGER, MARKER, LOCK = "capacities.json", "capacities.initialized", "capacities.lock"
KINDS = ("node", "issue", "pr", "adopt")   # the unit folders whose session.pid is a session (turn.py's rule)
LOG_KINDS = ("node", "issue", "pr", "pickup", "adopt", "probe")   # the unit folders codex_holds reads (usage.py's)
SESSION_KINDS = ("node", "followup", "update", "feedback", "triage", "adopt", "pickup", "probe", "review")   # select --kind (S28, S17)
ROLE_KINDS = ("node", "followup", "update", "feedback")   # the kinds that dispatch role agents (S25 D1)
WEEK = 7 * 86400   # only the logs changed in the last week are read (usage.py's)
GAP = 60.0   # SCHED_START_GAP when it is unset: the seconds a claim with no session stays pending
TOL = 1e-9   # slack on the admission sum, so that an exact fit is admitted
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")
MONTH = re.compile(r"[0-9]{4}-(0[1-9]|1[0-2])\Z")   # a "months" key of a profile's ledger entry: YYYY-MM (T08-AC-2)
_backend = []   # the backend's profile reader, loaded once


class Bad(Exception):
    """A profile whose settings cannot be used: the message is the reason it is refused."""


def finite(v):
    """v as a finite float (a number or a numeral, as a profile file gives it), else None."""
    if v is None or isinstance(v, bool):
        return None
    try:
        x = float(v)
    except (TypeError, ValueError, OverflowError):
        return None
    return x if math.isfinite(x) else None


def number(v):
    """v as a finite float when it is a JSON number, else None: a value the ledger holds is a number or it is corrupt."""
    return finite(v) if isinstance(v, (int, float)) else None


def say(text):
    """A status line on stderr; the loop appends it to the profile's status log."""
    sys.stderr.write(text + "\n")
    sys.stderr.flush()


def folder(path):
    return os.path.normpath(os.path.abspath(path))


def start_gap():
    """SCHED_START_GAP in seconds: how long a claim with no session yet counts as pending (T06-AC-6)."""
    g = finite(os.environ.get("SCHED_START_GAP"))
    return GAP if g is None or g < 0 else g


def backend_profiles():
    """The Claude Code backend's S18 profile reader (harnesses/claude_code.py), loaded by its path as harness.py loads its
    backends. The profile files are that backend's; the fake backend keeps none."""
    if not _backend:
        spec = importlib.util.spec_from_file_location("capacity_profiles",
                                                      os.path.join(HERE, "harnesses", "claude_code.py"))
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _backend.append(mod)
    return _backend[0]


def flag(prof, key):
    v = prof.get(key, "") or "0"
    if v not in ("0", "1"):
        raise Bad("%s must be 0 or 1" % key)   # not the value: it is the profile file's text (SPEC principle 4)
    return v == "1"


def max_sessions(prof):
    v = prof.get("MAX_SESSIONS", "")
    if v == "":
        return None
    if not v.isdigit():
        raise Bad("MAX_SESSIONS must be a whole number")
    return int(v)


def amount(prof, key, default):
    """A profile's non-negative finite number, the default when the key is unset (USD or seconds)."""
    v = prof.get(key, "")
    if v == "":
        return default
    x = finite(v)
    if x is None or x < 0:
        raise Bad("%s must be a finite number, zero or more" % key)   # the value is never repeated (SPEC principle 4)
    return x


def regular_file(path):
    """Whether a profile file is a regular file: stat before any open, so a FIFO named as a profile never blocks."""
    try:
        return stat.S_ISREG(os.stat(path).st_mode)
    except OSError:
        return False


def unreadable(name, cc):
    """Why a profile's settings cannot be read, in words that repeat no text of its file (SPEC principle 4): the
    backend's own message quotes a line or a value of the file, so it is never used. It names the profile, its file
    and, for a line that is no KEY=value line, the line's number (as models.py names it)."""
    path = cc._profile_path(name)
    if not regular_file(path):
        return "profile %s: cannot read %s" % (name, path)
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except (OSError, ValueError):
        return "profile %s: cannot read %s" % (name, path)
    for n, line in enumerate(lines, 1):
        line = line.strip()
        if line and not line.startswith("#") and "=" not in line:
            return "profile %s: %s line %d is not a KEY=value line" % (name, path, n)
    return "profile %s: its AUTH or TOKEN_FILE in %s is not usable" % (name, path)


def settings(name):
    """A profile's settings: {"cred": its credential's path or None (AUTH=none), "metered", "max" (MAX_SESSIONS or None),
    "limit" (SPEND_LIMIT_USD when finite, else None), "reserve" and "unknown" (SPEND_RESERVE_USD, SPEND_UNKNOWN_USD) and
    "cooldown" (COOLDOWN, seconds). Bad, with the reason, when the file cannot be read or a key takes no such value;
    the reason repeats no text of the file (see unreadable)."""
    if not NAME.match(name):
        raise Bad("invalid profile name %r" % name)
    if codex_harness(name):
        return codex_settings(name)
    cc = backend_profiles()
    if name != "anthropic" and not regular_file(cc._profile_path(name)):
        raise Bad(unreadable(name, cc))
    try:
        prof = cc._settings(name)
        cred = cc._credential_path(name, prof, prof.get("AUTH", ""))
    except cc.ProfileError:
        raise Bad(unreadable(name, cc))
    return {"cred": cred, "metered": flag(prof, "METERED"), "max": max_sessions(prof),
            "limit": finite(prof.get("SPEND_LIMIT_USD")), "reserve": amount(prof, "SPEND_RESERVE_USD", 1.0),
            "unknown": amount(prof, "SPEND_UNKNOWN_USD", 1.0), "cooldown": amount(prof, "COOLDOWN", 300.0)}


def profile_keys(name):
    """A profile file's KEY=value settings as harness.py reads them: {} for no file, for the anthropic profile (whose file is
    never read) and when harness.py cannot be used."""
    if name == "anthropic" or harness is None or not NAME.match(name):
        return {}
    return harness._profile_settings(name)


def codex_harness(name):
    """Whether profile NAME runs under the codex harness (S27 Changes 2): the built-in codex profile, or a profile file whose
    HARNESS is codex (harness.py's rule, S26)."""
    return name == "codex" or profile_keys(name).get("HARNESS") == "codex"


def codex_settings(name):
    """A codex profile's settings (S27 Changes 2): no credential (Codex's login is its own, and $CODEX_HOME is never read),
    never metered, so no admission budget, no reservation and no spend. METERED=1 in its file refuses it, the reason naming
    the key and never its value (SPEC principle 4). MAX_SESSIONS and COOLDOWN are its file's, as for any profile."""
    prof = profile_keys(name)
    if flag(prof, "METERED"):
        raise Bad("profile %s: METERED is not allowed for the codex harness" % name)
    return {"cred": None, "metered": False, "max": max_sessions(prof), "limit": None, "reserve": 0.0, "unknown": 0.0,
            "cooldown": amount(prof, "COOLDOWN", 300.0)}


def harness_of(name):
    """The name of the harness backend that runs profile NAME, resolved as harness.py's selection() resolves a named profile
    (S26): codex for the built-in codex profile and a file with HARNESS=codex (codex_harness), the file's HARNESS when it
    names a backend, else SCHED_HARNESS (claude-code when unset; the built-in anthropic profile's file is never read). None
    when harness.py cannot be used, or when no backend has the name (its start refuses it, as it always has)."""
    if harness is None:
        return None
    named = "codex" if codex_harness(name) else profile_keys(name).get("HARNESS", "")
    if named not in harness.BACKENDS:   # no HARNESS, or one that names no backend: the default harness
        named = os.environ.get("SCHED_HARNESS") or "claude-code"
    return named if named in harness.BACKENDS else None


def lacks_roles(name):
    """The harness of profile NAME when its backend has no role agents, else None: the backend's roles_capable() is False
    (S25 D1, the codex backend). A backend without roles_capable() has them, as the router's harness_caps asks it."""
    named = harness_of(name)
    if named is None:
        return None
    be = harness._load(named)
    roles = bool(be.roles_capable()) if hasattr(be, "roles_capable") else True
    return None if roles else named


def not_read_only(name):
    """S17: the reason profile NAME cannot run a read-only start, else None: its harness has no read-only start, or its
    claude-code credential is not OAuth (harness.py's helper). None when harness.py cannot be used, as lacks_roles."""
    return harness._read_only_reason(name) if harness is not None else None


def readable(path):
    """A credential's file is readable (its content is never read here); no credential (AUTH=none) is readable."""
    return path is None or (os.path.isfile(path) and os.access(path, os.R_OK))


def values(en):
    """One profile's ledger entry, checked, with its amounts and times as numbers. ValueError when a value is not of the
    record's shape, which makes the whole ledger corrupt (T06-AC-12): a reservation or an amount that is not a number
    must never be read as zero."""
    def amt(key, default=None):
        v = en.get(key)
        if v is None:
            return default
        x = number(v)
        if x is None:
            raise ValueError(key)
        return x
    wins = en.get("windows", {})
    if not isinstance(wins, dict):
        raise ValueError("windows")
    for w in wins.values():
        if not isinstance(w, dict) or number(w.get("resetsAt")) is None or number(w.get("utilization")) is None:
            raise ValueError("window")
        if "observed" in w and number(w["observed"]) is None:
            raise ValueError("observed")
    claims = en.get("claims", {})
    if not isinstance(claims, dict):
        raise ValueError("claims")
    for key, cl in claims.items():
        if not isinstance(cl, dict) or number(cl.get("time")) is None or number(cl.get("reserve")) is None \
                or cl["reserve"] < 0:
            raise ValueError("claim")
        if "metered" in cl and not isinstance(cl["metered"], bool):
            raise ValueError("claim metered")
        if "unknown_usd" in cl and (number(cl["unknown_usd"]) is None or cl["unknown_usd"] < 0):
            raise ValueError("claim unknown_usd")
        h = cl.get("holder")
        if h is not None and not (isinstance(h, dict) and isinstance(h.get("pid"), int) and isinstance(h.get("start"), int)):
            raise ValueError("holder")
        if h is not None and "launch" in h and h["launch"] != os.path.join(key, "session.pid.%d" % h["pid"]):
            raise ValueError("launch")
    ended = en.get("ended", [])
    if not isinstance(ended, list) or any(not isinstance(e, dict) or number(e.get("reserve")) is None
                                          or e["reserve"] < 0 or number(e.get("time")) is None for e in ended):
        raise ValueError("ended")
    months = en.get("months", {})   # the charges by UTC month (T08-AC-2): {"YYYY-MM": {"settled_usd", "unknown_usd"}}
    if not isinstance(months, dict) or any(not MONTH.match(k) or not isinstance(m, dict)
                                           or number(m.get("settled_usd")) is None
                                           or number(m.get("unknown_usd")) is None for k, m in months.items()):
        raise ValueError("months")
    settled = en.get("settled_attempts", {})   # C06-AC-2: the attempts settled into this pool, {attempt id: its record}
    if not isinstance(settled, dict) or any(not isinstance(rec, dict) for rec in settled.values()):
        raise ValueError("settled_attempts")
    hold = en.get("balance_hold", False)
    if not isinstance(hold, bool):
        raise ValueError("balance_hold")
    samples = en.get("samples5h", [])
    if not isinstance(samples, list):
        raise ValueError("samples5h")
    quota_context = en.get("quota_context")
    if quota_context is not None and not isinstance(quota_context, str):
        raise ValueError("quota_context")
    quota_contexts = en.get("quota_contexts", {})
    if not isinstance(quota_contexts, dict):
        raise ValueError("quota_contexts")
    for context, history in quota_contexts.items():
        if not isinstance(context, str) or not isinstance(history, dict):
            raise ValueError("quota_contexts")
        history_windows = history.get("windows", {})
        history_samples = history.get("samples5h", [])
        if not isinstance(history_windows, dict) or not isinstance(history_samples, list):
            raise ValueError("quota_contexts")
        for w in history_windows.values():
            if not isinstance(w, dict) or number(w.get("resetsAt")) is None \
                    or number(w.get("utilization")) is None:
                raise ValueError("quota_contexts")
    return {"settled_usd": amt("settled_usd", 0.0), "unknown_usd": amt("unknown_usd", 0.0),
            "cooldown_until": amt("cooldown_until"), "provider_cap_usd": amt("provider_cap_usd"),
            "balance_usd": amt("balance_usd"), "balance_hold": hold, "windows": wins, "claims": claims,
            "ended": ended, "months": months,
            "samples": [s for s in samples if isinstance(s, list) and len(s) >= 3
                        and all(number(x) is not None for x in s[:3])],
            "quota_context": quota_context, "quota_contexts": quota_contexts}


def month_of(now):
    """The UTC month of epoch time now as "YYYY-MM": the month a charge or a reservation is dated in (T08-AC-2)."""
    return time.strftime("%Y-%m", time.gmtime(now))


def budget_file():
    """The monthly budget file, $HOME/.config/noodlebot/budget: beside the profiles, read at each command (T08-AC-1)."""
    return os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "budget")


def read_budget(path):
    """(MONTHLY_USD, None) from the budget file at path: a finite number, zero or more. (None, None) when there is no
    file (T06 as it is). Otherwise (None, why): why names the file and repeats none of its text (SPEC principle 4). The
    lines are KEY=value as a profile's are: a blank line and a # comment are skipped, a line without = is refused, and
    the last MONTHLY_USD line counts."""
    try:
        os.lstat(path)
    except FileNotFoundError:
        return None, None
    except OSError:
        return None, "the monthly budget file %s cannot be read" % path
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except (OSError, ValueError):
        return None, "the monthly budget file %s cannot be read" % path
    value = None
    for n, line in enumerate(lines, 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, sep, val = line.partition("=")
        if not sep:
            return None, "line %d of the monthly budget file %s is not a KEY=value line" % (n, path)
        if key.strip() == "MONTHLY_USD":
            value = val.strip()
    if value is None:
        return None, "the monthly budget file %s has no MONTHLY_USD line" % path
    x = finite(value)
    if x is None or x < 0:
        return None, "MONTHLY_USD in the monthly budget file %s must be a finite number, zero or more" % path
    return x, None


def monthly(led, now, key=None):
    """(the month of now, "YYYY-MM"; the settled, unknown and reserved USD of that month across every profile of the
    ledger; their sum, the spend). The settled and unknown are the profiles' "months" entries for the month. The reserved
    are the claims' reservations held now, key's own excepted (the claim being made), and the ended reservations dated in
    the month. The admission check and the report both read it (T08-AC-2)."""
    month = month_of(now)
    settled = unknown = reserved = 0.0
    for en in led["profiles"].values():
        v = values(en)
        mon = v["months"].get(month, {})
        settled += mon.get("settled_usd", 0.0)
        unknown += mon.get("unknown_usd", 0.0)
        reserved += sum(cl["reserve"] for k, cl in v["claims"].items() if k != key)
        reserved += sum(e["reserve"] for e in v["ended"] if month_of(e["time"]) == month)
    return month, settled, unknown, reserved, settled + unknown + reserved


def target_event(state, route, event, **details):
    """Apply one target route lifecycle event to its matching claim, once.

    A late event for an older claim cannot release a newer claim for the same role folder. Lifecycle evidence is also
    appended to routes.jsonl with the event's own UTC time; a failure to write that evidence is logged and does not
    change admission state.
    """
    def evidence():
        # The form of claim_target's rows (router.utc_text), over any time the route carries.
        row = dict(route, event=event, time=time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time())))
        # Only observed model and effort can supersede fields on the admitted route.
        row.update((k, v) for k, v in details.items() if k not in row or k in ("model", "effort"))
        try:
            with open(os.path.join(state, "routes.lock"), "a", encoding="utf-8") as stream:
                fcntl.flock(stream, fcntl.LOCK_EX)
                with open(os.path.join(state, "routes.jsonl"), "a", encoding="utf-8") as out:
                    out.write(json.dumps(row, sort_keys=True) + "\n")
        except (OSError, TypeError, ValueError) as e:
            sys.stderr.write("capacity.py: route event was not recorded (%s)\n" % type(e).__name__)

    if event not in ("start", "release", "cancel", "settle"):
        sys.stderr.write("capacity.py: unknown target event %s\n" % event)
        return False
    key, pool, ident = route.get("key"), route.get("pool"), route.get("claim_id")
    if not all(isinstance(x, str) and x for x in (key, pool, ident)):
        sys.stderr.write("capacity.py: target event has no claim identity\n")
        return False
    try:
        os.makedirs(state, exist_ok=True)
        fd = lock(state)
        if fd is None:
            raise OSError("capacity ledger cannot be locked")
        try:
            ledger, status = load(state)
            if status not in ("ok", "new"):
                raise ValueError("capacity ledger %s" % status)
            entry = ledger["profiles"].get(pool)
            claims = entry.get("claims", {}) if isinstance(entry, dict) else {}
            claim = claims.get(key) if isinstance(claims, dict) else None
            if not isinstance(claim, dict) or claim.get("claim_id") != ident:
                return False
            if event == "start":
                if "holder" in details:
                    holder = details["holder"]
                    if not isinstance(holder, dict) or set(holder) != {"pid", "start"} \
                            or any(type(v) is not int for v in holder.values()) or not held(details) \
                            or claim.get("holder", holder) != holder:
                        raise ValueError("invalid or conflicting target holder")
                    claim["holder"] = holder
                    write(state, ledger)
                evidence()
                return True
            del claims[key]
            if event == "settle" and claim.get("metered", claim["reserve"] > 0):
                spent = finite(details.get("spent"))   # target billing returns plain decimal strings
                now = time.time()
                field = "settled_usd"
                if spent is None or spent < 0:
                    # As in settle_target, retain the reservation as well as the unknown charge.
                    entry.setdefault("ended", []).append({"claim": key, "time": now, "reserve": claim["reserve"]})
                    field = "unknown_usd"
                    spent = claim.get("unknown_usd", 1.0)
                month = entry.setdefault("months", {}).setdefault(month_of(now), {"settled_usd": 0.0, "unknown_usd": 0.0})
                entry[field] = values(entry)[field] + spent
                month[field] += spent
            write(state, ledger)
        finally:
            os.close(fd)
    except (OSError, ValueError, TypeError, KeyError) as e:
        sys.stderr.write("capacity.py: target event was not applied (%s)\n" % e)
        return False
    evidence()
    return True


def observation(led, pool, now):
    """The observed windows of a pool that have not reset at now (C06-AC-3): [{"window", "utilization", "observed" (epoch or
    None), "resetsAt"}] in the record's order; a window whose resetsAt is not after now is left out. [] (unavailable) when
    the pool has no record or none of its windows is unexpired."""
    en = led["profiles"].get(pool) or {}
    return [{"window": n, "utilization": w["utilization"], "observed": w.get("observed"), "resetsAt": w["resetsAt"]}
            for n, w in values(en)["windows"].items() if w["resetsAt"] > now]


def load(state):
    """(the ledger, its status): ok; new (neither the ledger nor its marker: a first use); lost (the marker without the
    ledger: deleted after it was written); bad (unreadable or corrupt). Any status but ok comes with an empty record."""
    empty = {"profiles": {}}
    path = os.path.join(state, LEDGER)
    if not os.path.lexists(path):
        return empty, ("lost" if os.path.lexists(os.path.join(state, MARKER)) else "new")
    try:
        with open(path, encoding="utf-8") as f:
            led = json.load(f)
        if not isinstance(led["profiles"], dict):
            raise ValueError("profiles")
        for en in led["profiles"].values():
            values(en)
        return led, "ok"
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        return empty, "bad"


def write(state, led, check=None, claim=None):
    """Publish the prepared ledger atomically unless the final admission check gives refusal reasons."""
    fd, tmp = tempfile.mkstemp(prefix="capacities.", suffix=".tmp", dir=state)
    try:
        with os.fdopen(fd, "w+", encoding="utf-8") as f:
            # Reserve enough space for a numeric epoch. Only the private temporary file
            # sees the unique placeholder. No second ledger dump after the final scan.
            if claim is not None:
                claim["time"] = os.urandom(16).hex()
            json.dump(led, f, indent=1, sort_keys=True)
            f.flush()
            if claim is not None:
                marker = json.dumps(claim["time"])
                f.seek(0)
                f.seek(f.read().index(marker))   # json.dump emits ASCII
            if check is not None:
                why = check()
                if why:
                    return why
            if claim is not None:
                claim["time"] = time.time()
                f.write(json.dumps(claim["time"]).rjust(len(marker)))
        os.replace(tmp, os.path.join(state, LEDGER))
        return []
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def mark(state):
    with open(os.path.join(state, MARKER), "w", encoding="utf-8"):
        pass


def lock(state):
    """The exclusive lock on state/capacities.lock: its descriptor, or None when it cannot be taken (the record is then
    read only: a metered profile starts nothing, a non-metered one proceeds without a record)."""
    try:
        fd = os.open(os.path.join(state, LOCK), os.O_RDWR | os.O_CREAT, 0o644)
    except OSError:
        return None
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
    except OSError:
        os.close(fd)
        return None
    return fd


def accounting(state, fd):
    """(the ledger, whether it can be written under the lock, why a metered profile cannot start on it or None). A first
    use creates the ledger, then its marker, under the lock (T06-AC-12)."""
    led, st = load(state)
    if st == "new" and fd is not None:
        try:
            led = {"profiles": {}}
            write(state, led)
            mark(state)
            st = "ok"
        except OSError:
            st = "uncreated"
    if st == "ok" and fd is not None and not os.path.lexists(os.path.join(state, MARKER)):
        try:
            mark(state)   # the ledger without its marker (a marker write that failed earlier): written now
        except OSError:
            pass
    why = {"new": "is not initialized (its state folder cannot be locked)", "uncreated": "cannot be created",
           "lost": "is missing after its initialization marker was written", "bad": "is unreadable or corrupt"}.get(st)
    if st == "ok" and fd is None:
        why = "cannot be written (its state folder cannot be locked)"
    if st == "ok" and fd is not None:
        drop_stale(led)
    return led, st == "ok" and fd is not None, why


def drop_stale(led):
    """Release the claims of a dead loop that never handed its claim to a session: its PID file is still staged, so the
    reservation goes, metered exposure included. A published or paused session keeps its claim for settlement. In memory
    only: accounting writes it under the lock, and pools judges the record as select would."""
    for en in led["profiles"].values():
        claims = en.get("claims", {})
        for key, cl in list(claims.items()):
            h = cl.get("holder") or {}
            if "launch" in h and proc_start(h["pid"]) != h["start"] and os.path.isfile(h["launch"]) \
                    and not os.path.lexists(os.path.join(key, "session.pid")):
                del claims[key]


def live_pid(pidfile):
    """True when the pid in a session.pid names a live process whose command line has run-session.sh (turn.py's rule)."""
    try:
        with open(pidfile, encoding="utf-8") as f:
            pid = int(f.read().strip())
        if pid <= 1:
            return False
        with open("/proc/%d/cmdline" % pid, "rb") as f:
            return b"run-session.sh" in f.read()
    except (OSError, ValueError, OverflowError):
        return False


def proc_start(pid):
    """When process pid started (clock ticks after boot, field 22 of /proc/<pid>/stat), or None when no such process runs
    (none, a zombie, unreadable). With its pid it names one process: a later process given the same pid started later."""
    try:
        with open("/proc/%d/stat" % pid, "rb") as f:
            rest = f.read().rsplit(b")", 1)[1].split()
        return None if rest[0] in (b"Z", b"X") else int(rest[19])
    except (OSError, IndexError, ValueError):
        return None


def held(cl):
    """A foreground holder runs until release. A replacement's loop holds only until it publishes session.pid."""
    h = cl.get("holder")
    return isinstance(h, dict) and isinstance(h.get("pid"), int) and isinstance(h.get("start"), int) \
        and proc_start(h["pid"]) == h["start"] and ("launch" not in h or os.path.exists(h["launch"]))


def profile_of(d):
    """A unit folder's recorded profile: the `profile` file run-session.sh writes before the harness starts, else
    anthropic. usage.profile_file's rule, kept here so that the count does not depend on usage.py (T06-AC-6)."""
    path = os.path.join(d, "profile")
    if not regular_file(path):   # never open a FIFO
        return "anthropic"
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().strip() or "anthropic"
    except OSError:
        return "anthropic"


def unfinished_role(unit):
    """True when the unit folder holds a role request with no result yet: roles/<n>/request.json with no result.json
    beside it (S33-AC-6). The loop writes result.json when the role session ends; until then the unit's session is not
    counted against its pool's MAX_SESSIONS (live_count)."""
    return any(not os.path.exists(os.path.join(os.path.dirname(r), "result.json"))
               for r in glob.glob(os.path.join(glob.escape(unit), "roles", "*", "request.json")))


def replacement(state, key, name, claims, candidate):
    """The local session a priority node will pause, verified under the ledger lock."""
    pid, _, unit = candidate.partition(" ")
    try:
        if not pid.isdigit() or int(pid) <= 1 or not os.path.isabs(unit) or not os.path.isabs(key):
            return None
        root = os.path.realpath(state)
        repo, kind, _ = os.path.relpath(os.path.realpath(key), root).split(os.sep)
        owner, source, _ = os.path.relpath(os.path.realpath(unit), root).split(os.sep)
        if repo == ".." or repo != owner or kind != "node" or source not in KINDS or folder(unit) == folder(key):
            return None
        # Both the direct caller (timeout) and the router inherit the loop's
        # lock on fd 9. A session or an unrelated selector has no such turn.
        if not os.path.samefile("/proc/%d/fd/9" % os.getppid(), os.path.join(root, repo, "loop.lock")):
            return None
        with open(os.path.join(unit, "session.pid"), encoding="utf-8") as f:
            if f.read().strip() != pid:
                return None
        with open("/proc/%s/cmdline" % pid, "rb") as f:
            argv = f.read().split(b"\0")
        if len(argv) < 5 or argv[1] != os.fsencode(os.path.join(HERE, "run-session.sh")) or argv[3] != os.fsencode(unit):
            return None
        if os.path.exists(os.path.join(unit, "session.rc")) or held(claims.get(unit, {})):
            return None
        with open(os.path.join(unit, "profile"), encoding="utf-8") as f:
            return folder(unit) if f.read().strip() == name else None
    except (OSError, ValueError):
        return None


def live_count(state, name, claims, key=None, candidate=None):
    """The live sessions of a profile, each counted once: a unit folder's live session.pid whose profile file names it,
    and each claim whose session has started or whose holder runs (a probe's or a pickup run's folder is none of the unit
    kinds: the loop that runs it holds its claim). key: the claim being made; its unit folder's live session (in the
    pid scan) and its claim are not counted (S19-AC-4: a resume replaces that session, a launch under it has none).
    A unit folder with an unfinished role request is not counted in either place (S33-AC-6). None skips nothing."""
    skip = folder(key) if key else None   # an empty key is no folder: folder("") would be the cwd
    found = set()
    for kind in KINDS:
        for pidf in glob.glob(os.path.join(glob.escape(state), "*", kind, "*", "session.pid")):
            d = folder(os.path.dirname(pidf))
            if d != skip and profile_of(d) == name and live_pid(pidf) and not unfinished_role(d):
                found.add(d)
    # Test the holder first: session.pid may appear between the two checks.
    found.update(folder(k) for k, cl in claims.items()
                 if folder(k) != skip and (held(cl) or live_pid(os.path.join(k, "session.pid")))
                 and not unfinished_role(folder(k)))
    if candidate:
        # Only this selection gets the slot. Pending claims and all spending still count.
        found.discard(replacement(state, key, name, claims, candidate))
    return len(found)


def pending(claims, key, now, gap):
    """The claims that hold a start slot: not the one being made, no live session yet and no holder running (those are
    running sessions), and made less than the start gap ago (T06-AC-6)."""
    return sum(1 for k, cl in claims.items()
               if k != key and now - cl["time"] < gap and not live_pid(os.path.join(k, "session.pid")) and not held(cl))


def codex_holds(state):
    """{codex profile: the time its latest Codex usage limit holds it until} (S27 Changes 1). A rejected usage event (not
    info_bad) of a codex session holds its profile until its reset; a reset that is not a number is no reset, and the hold
    then lasts the profile's COOLDOWN from the log's mtime (Codex's lines carry no time, so the mtime is their observation).
    The latest rejection of a profile counts, the logs taken in mtime order. As usage.readings does, only the logs changed in
    the last week by the real clock are read; a hold is not cut at --now (a log later than --now holds until its reset)."""
    if harness is None:
        return {}
    cands = []
    cutoff = time.time() - WEEK
    for kind in LOG_KINDS:
        units = glob.glob(os.path.join(glob.escape(state), "*", kind, "*"))
        for d in units + [role for unit in units for role in glob.glob(os.path.join(glob.escape(unit), "roles", "*"))]:
            try:
                m = harness.log_stat(d).get("mtime")
                if m is not None and m >= cutoff and harness.state_backend(d).NAME == "codex":
                    cands.append((m, d))
            except Exception:
                continue
    out = {}
    for m, d in sorted(cands):
        try:
            evs = harness.events(d, write=False, types={"usage", "start"})
        except Exception:
            continue
        prof = profile_of(d)
        for e in evs:
            if e.get("type") == "start":
                prof = e.get("profile") or prof   # the attempt's profile, as usage.readings takes it
            elif e.get("type") == "usage" and e.get("status") == "rejected" and not e.get("info_bad"):
                p = e.get("profile") or prof
                if codex_harness(p):
                    reset = number(e.get("reset"))
                    out[p] = reset if reset is not None else m + cooldown_of(p)
    return out


def quota_facts(c):
    """The shared Codex observation for one Codex profile (T12): the first retained window whose reset is ahead, five-hour
    before seven-day, else the first past one, each with its own read time and reset. missing when no usable window is
    retained; expired when its reset has passed or its
    read is over 120 seconds old; stale when over 60 seconds; current otherwise. The status refuses nothing by itself:
    reserve_held decides the five-hour reserve, whatever the read's age."""
    if not isinstance(c.quota, dict):
        return {"status": "missing", "age_seconds": None, "window": None, "error": None}
    windows = c.quota.get("windows") if isinstance(c.quota.get("windows"), dict) else {}
    error = c.quota.get("error")
    names = [k for k in ("five_hour", "seven_day") if isinstance(windows.get(k), dict)]
    name = next((k for k in names if (number(windows[k].get("resetsAt")) or 0) > c.now), names[0] if names else None)
    window = windows.get(name) if name else None
    observed = number(window.get("observed")) if window else None
    reset = number(window.get("resetsAt")) if window else None
    used = number(window.get("utilization")) if window else None
    if observed is None or reset is None or used is None:
        return {"status": "missing", "age_seconds": None, "window": None, "error": error}
    age = c.now - observed
    if age < 0 or age > 120 or reset <= c.now:
        status = "expired"
    elif age > 60:
        status = "stale"
    else:
        status = "current"
    return {"status": status, "age_seconds": max(0, int(age)), "observed": observed,
            "resetsAt": reset, "utilization": used, "window": name, "error": error}


def window_states(wins, now):
    """What the capacity output says of each Codex window without a reading ahead of its reset (T12): expired, with its
    read age and no percentage, or not reported. With no window at all the reading is missing, which select says."""
    out = []
    for key, label in (("five_hour", "five-hour"), ("seven_day", "seven-day")) if wins else ():
        w = wins.get(key)
        if w is None:
            out.append("%s window not reported" % label)
        elif (number(w.get("resetsAt")) or 0) <= now:
            observed = number(w.get("observed"))
            age = "" if observed is None else ", read %ds ago" % max(0, int(now - observed))
            out.append("%s window expired (reset passed%s)" % (label, age))
    return out


def cooldown_text(until):
    """The refusal of a profile in its cooldown (view's text; pools matches a refusal to its end by it)."""
    return "cooldown until %d" % until


def usage_limit_text(until):
    """The refusal of a Codex profile held by its usage limit (codex_refusals' text; pools matches it likewise)."""
    return "usage limit until %d" % until


def reserve_text(used, limit):
    """The refusal of a Codex profile whose five-hour quota is at its reserve (codex_refusals' text)."""
    return "Codex five-hour quota %.0f%% used reaches reserve %.0f%%" % (used * 100, limit * 100)


def reserve_held(c, quota):
    """Whether the retained five-hour reading holds the throttle's reserve (T12-AC-3): its reset is ahead and its use is
    at the limit, whatever the read's age. A missing or five-hour-less reading holds nothing, and so does SCHED_THROTTLE=0."""
    return bool(quota) and bool(c.quota_gate) and quota.get("window") == "five_hour" and quota["resetsAt"] > c.now \
        and quota["utilization"] >= c.lim5


def codex_refusals(name, c, quota):
    reasons = []
    until = c.codex.get(name)   # S27's provider rejection holds through its reset.
    if until is not None and until > c.now:
        reasons.append(usage_limit_text(until))
    if reserve_held(c, quota):   # T12: a missing, stale or expired reading refuses nothing; only the reserve holds
        reasons.append(reserve_text(quota["utilization"], c.lim5))
    return reasons


def window_holds(c, wins, samples):
    """(hard, soft): the holds on the windows at c's time, as usage.holds makes them (T06-AC-2). Without a usable
    usage.py there is no reading, and a stored window rejected and not yet reset still holds (T06 Q4), with no soft hold."""
    if usage is not None:
        hard, soft, _, _, _ = usage.holds(wins, samples, c.now, c.lim5, c.margin7, c.pace7)
        return hard, soft
    # resetsAt is a finite number here: values() checks every stored window
    return ["%s window rejected" % w.replace("_", "-") for w, r in wins.items()
            if r.get("status") == "rejected" and r["resetsAt"] > c.now], []


def view(name, c, key=None, priority=False, candidate=None):
    """(the record fields of profile NAME at c's time, the reasons it cannot be selected now, the reservation a selection
    of it makes). key: the claim being made, which is not counted against itself (a unit holds one reservation).
    priority passes the soft holds and nothing else (T06-AC-5). The fields carry the reasons as "refuse" (the list a
    plain selection would be refused for), so the report shows what select does and not a second reading of the fields."""
    v = values(c.led["profiles"].get(name) or {})
    try:
        s, perr = settings(name), None
    except Bad as e:
        s, perr = None, str(e)
    codex = codex_harness(name)
    wins = {w: dict(r) for w, r in v["windows"].items()}   # the stored windows stand when usage.py is unusable (T06-AC-4)
    samples = v["samples"]   # kept as stored when usage.py is unusable
    quota_contexts = dict(v["quota_contexts"])
    quota_context = v["quota_context"] if usage is None else c.quota_context
    context_changed = codex and v["quota_context"] != quota_context
    if context_changed:
        old_context = v["quota_context"]
        if old_context:
            previous = dict(quota_contexts.get(old_context, {}))
            previous.update(windows=wins, samples5h=samples)
            quota_contexts[old_context] = previous
        saved = quota_contexts.get(c.quota_context, {}) if c.quota_context else {}
        saved_windows = saved.get("windows") if isinstance(saved, dict) else None
        saved_samples = saved.get("samples5h") if isinstance(saved, dict) else None
        wins = {w: dict(r) for w, r in saved_windows.items()} if isinstance(saved_windows, dict) else {}
        samples = ([s for s in saved_samples if isinstance(s, list) and len(s) >= 3
                    and all(number(x) is not None for x in s[:3])] if isinstance(saved_samples, list) else [])
    if usage is not None:   # the readings merged into the stored windows
        readings = c.readings.get(name) or {}
        for w, r in readings.items():
            # a reading whose reset or utilization is not a finite number is left out, as a corrupt log's values are
            if number(r["resetsAt"]) is not None and number(r["utilization"]) is not None:
                usage.merge(wins, w, r)
        quota_windows = c.quota.get("windows", {}) if codex and isinstance(c.quota, dict) else {}
        for w, r in quota_windows.items():
            if w in ("five_hour", "seven_day") and number(r.get("resetsAt")) is not None \
                    and number(r.get("utilization")) is not None:
                usage.merge(wins, w, r)
        samples = usage.window_samples(wins, samples, c.now)
    hard, soft = window_holds(c, wins, samples)   # usage.py's holds, or the stored rejected windows without it
    if v["balance_hold"]:
        hard.append("balance hold")
    quota = quota_facts(c) if codex else {}
    hard += codex_refusals(name, c, quota)
    cool = v["cooldown_until"]
    cool_on = cool is not None and cool > c.now
    claims = v["claims"]
    running = live_count(c.state, name, claims, key, candidate)
    waiting = pending(claims, key, c.now, c.gap)
    reserved = sum(cl["reserve"] for k, cl in claims.items() if k != key) + sum(e["reserve"] for e in v["ended"])
    expo = v["settled_usd"] + v["unknown_usd"] + reserved
    cred = s is not None and readable(s["cred"])
    metered = s is not None and s["metered"]
    refuse = []
    if s is None:
        refuse.append(perr)
    elif not cred:
        refuse.append("credential missing or unreadable")
    refuse += hard
    if soft and not priority:
        refuse += soft
    if cool_on:
        refuse.append(cooldown_text(cool))
    if s is not None and s["max"] is not None and running + waiting >= s["max"]:
        refuse.append("session cap %d reached: %d running, %d pending" % (s["max"], running, waiting))
    if metered:
        limit = s["limit"]
        if c.acct is not None:
            refuse.append("capacities.json %s" % c.acct)
        elif limit is None:
            refuse.append("no finite SPEND_LIMIT_USD")
        else:
            for what, cap in (("provider cap", v["provider_cap_usd"]), ("balance", v["balance_usd"])):
                if cap is not None and cap < limit:
                    refuse.append("%s %.2f is below the admission budget %.2f" % (what, cap, limit))
            if expo + s["reserve"] > limit + TOL:
                refuse.append("admission budget %.2f: exposure %.2f plus reserve %.2f" % (limit, expo, s["reserve"]))
        if c.budget_err is not None:   # an unusable budget file refuses every metered profile (T08-AC-1)
            refuse.append(c.budget_err)
        elif c.budget is not None:     # the month's spend with this reserve, whatever the profile's own limit allows
            month, _, _, _, spend = monthly(c.led, c.now, key)
            if spend + s["reserve"] > c.budget + TOL:
                refuse.append("monthly budget %.2f for %s: spend %.2f plus reserve %.2f"
                              % (c.budget, month, spend, s["reserve"]))
    fields = {"windows": wins, "samples5h": samples, "hard": bool(hard), "soft": soft,
              "available": cred and not hard and not cool_on, "cooldown_until": cool, "running": running,
              "max_sessions": s["max"] if s else None, "metered": metered, "settled_usd": v["settled_usd"],
              "reserved_usd": reserved, "unknown_usd": v["unknown_usd"], "exposure_usd": expo,
              "admission_limit_usd": s["limit"] if s else None, "provider_cap_usd": v["provider_cap_usd"],
              "quota_reading": dict(quota),
              "quota_applies": codex, "quota_gate": c.quota_gate, "quota_limit": c.lim5,
              "quota_context": quota_context if codex else None,
              "balance_usd": v["balance_usd"], "balance_hold": v["balance_hold"], "refuse": refuse}
    if codex:
        fields["usage_limit_until"] = c.codex.get(name)
        if usage is None and quota_context:
            fields["quota_reading"] = quota_contexts.get(quota_context, {}).get("quota_reading", fields["quota_reading"])
        if c.quota_context:
            quota_contexts[c.quota_context] = {k: fields[k] for k in (
                "windows", "samples5h", "quota_reading", "soft", "quota_gate", "quota_limit")}

        fields["quota_contexts"] = quota_contexts
    return fields, refuse, (s["reserve"] if metered else 0.0)


def refresh(c, names):
    """Each named profile's record as of c's time, into the ledger in memory; the caller writes it."""
    for name in names:
        c.led["profiles"].setdefault(name, {}).update(view(name, c)[0])


def publication_refusals(name, c):
    """The quota lock excludes cache changes. Scan for new rejections, then check the clock just before publication."""
    c.codex = codex_holds(c.state)
    c.now = c.fixed_now if c.fixed_now is not None else time.time()
    return codex_refusals(name, c, quota_facts(c))


def select(a, c, writable, state):
    """The first eligible profile of --profiles claims the selection under --claim and is the output; else "none: " and
    each refused profile's reasons (T06-AC-4 to -6, -10, -12)."""
    names = [n for n in a.profiles.split(",") if n]
    if usage is None and names:   # said once for the selection, naming every profile it tries (T06-AC-4)
        say("capacity: %s: no usage window is read (usage.py: %s)" % (",".join(names), USAGE_ERR))
    refused, chosen, budget_refused = [], None, []
    candidate = os.environ.get("NOODLEBOT_REPLACE") if a.priority and a.holder is None else None
    launcher = None
    if candidate:
        # Both direct and routed starts name the loop, not the short-lived selector or router.
        owner, _, candidate = candidate.partition(" ")
        start = proc_start(int(owner)) if owner.isdigit() else None
        staged = os.path.join(a.claim, "session.pid." + owner)
        if not writable or start is None or not os.path.isfile(staged):
            return "none: cannot reserve the replacement slot"
        launcher = {"pid": int(owner), "start": start, "launch": staged}
    for name in names:
        fields, why, reserve = view(name, c, a.claim, a.priority, candidate)
        quota = fields["quota_reading"]
        codex = codex_harness(name)
        if codex and quota["status"] != "current":
            age = " (read %ds ago)" % quota["age_seconds"] if quota["age_seconds"] is not None else ""
            detail = "" if quota["error"] is None else "; refresh %s" % quota["error"]
            unavailable = "; unavailable, it holds nothing" if quota["status"] == "missing" else ""
            say("capacity: %s: Codex quota reading %s%s%s%s" % (name, quota["status"], age, detail, unavailable))
        for text in window_states(fields["windows"], c.now) if codex else ():
            say("capacity: %s: %s" % (name, text))
        lacks = lacks_roles(name) if a.kind in ROLE_KINDS else None   # S28: a role-dispatching kind needs roles
        if lacks:
            say("capacity: %s: harness %s lacks roles" % (name, lacks))
            why = ["harness %s lacks roles" % lacks] + why
        ro = not_read_only(name) if a.kind == "review" else None   # S17: a review session starts read-only on an OAuth profile
        if ro:
            say("capacity: %s: %s" % (name, ro))
            why = [ro] + why
        if fields["metered"] and c.acct is not None:
            say("capacity: %s: not eligible, capacities.json %s; it starts nothing until it is readable" % (name, c.acct))
        if fields["metered"] and c.budget_err is not None:
            budget_refused.append(name)   # said once for the whole selection, below (T08-AC-1)
        if why:
            refused.append("%s: %s" % (name, "; ".join(why)))
            continue
        if codex:
            revalidate(c)
            fields, why, reserve = view(name, c, a.claim, a.priority, candidate)
            if why:
                refused.append("%s: %s" % (name, "; ".join(why)))
                continue
        check = (lambda: publication_refusals(name, c)) if codex else None
        if writable:
            cl = {"time": c.now, "reserve": reserve}
            start = proc_start(a.holder) if a.holder is not None else None
            if start is not None:   # counts as running while its holder runs (T06-AC-14)
                cl["holder"] = {"pid": a.holder, "start": start}
            elif launcher:
                cl["holder"] = launcher
            claims = c.led["profiles"].setdefault(name, {}).setdefault("claims", {})
            previous = claims.get(a.claim)
            claims[a.claim] = cl
            refresh(c, names)
            try:
                why = write(state, c.led, check, cl if c.fixed_now is None else None)
            except OSError:
                # A replacement needs its published slot before displacing a session.
                why = check() if check else []
                if fields["metered"] or candidate:
                    say("capacity: %s: not eligible, capacities.json cannot be written; it starts nothing until it can be"
                        % name)
                    why.append("capacities.json cannot be written")
            if why:
                if previous is None:
                    claims.pop(a.claim)
                else:
                    claims[a.claim] = previous
        elif check:
            why = check()
        if why:
            refused.append("%s: %s" % (name, "; ".join(why)))
            continue
        chosen = name
        break
    if budget_refused:
        say("capacity: %s: %s; no metered profile is selected until it is fixed"
            % (",".join(budget_refused), c.budget_err))
    if chosen is None and writable:
        refresh(c, names)
        try:
            write(state, c.led)
        except OSError:
            pass
    if chosen is not None:
        return chosen
    return "none: " + ("; ".join(refused) if refused else "no profile given")


def revalidate(c):
    """Refresh admission facts immediately before a Codex claim while the quota and ledger locks are held in that order."""
    c.led, c.writable, c.acct = accounting(c.state, c.ledger_fd)
    c.now = c.fixed_now if c.fixed_now is not None else time.time()
    c.readings = usage.readings(c.state, c.now, c.quota_context) if usage is not None else {}
    c.codex = codex_holds(c.state)
    if usage is not None:   # the committed observation, whether or not the quota lock was taken (T12-AC-3)
        try:
            c.quota = usage.read_codex_quota(c.state)
        except Exception:
            c.quota = None
            say("capacity: Codex quota observation cannot be read; the reading is unavailable")


def cooldown_of(name):
    try:
        return settings(name)["cooldown"]
    except Bad:
        return 300.0


def settle(en, a, c):
    """A session's outcome (T06-AC-5, -10, -11). A result releases the claim's reservation; a reported cost that is a
    finite number is spent, and any other basis is charged SPEND_UNKNOWN_USD as unknown, never as zero. A session that
    ended with no result keeps its reservation as exposure (it is never released, not even by a later selection of the
    same unit) and is charged SPEND_UNKNOWN_USD. --basis and --cost are the last attempt's; a resumed session's earlier
    attempts are spent too (--earlier-cost) and each one without an authoritative cost is charged SPEND_UNKNOWN_USD
    (--earlier-unknown). A profile that is not metered has no spend record: only its claim goes."""
    claim = en.get("claims", {}).pop(a.claim, None)
    try:
        s = settings(a.profile)
    except Bad:
        s = None   # settings that cannot be read: charged as a metered profile's unknown (fails closed)
    if s is not None and not s["metered"]:
        return
    v = values(en)
    unit = s["unknown"] if s else 1.0
    spent, unk = a.earlier_cost, unit * a.earlier_unknown   # the charges this settle adds, dated now (T08-AC-2)
    settled, unknown = v["settled_usd"] + spent, v["unknown_usd"] + unk
    cost = finite(a.cost) if a.basis == "reported" else None
    if a.basis == "none":
        if claim is not None:
            en.setdefault("ended", []).append({"claim": a.claim, "time": c.now, "reserve": claim["reserve"]})
        unknown += unit
        unk += unit
    elif cost is not None and cost >= 0:
        settled += cost
        spent += cost
    else:
        unknown += unit
        unk += unit
    en["settled_usd"], en["unknown_usd"] = settled, unknown
    mon = en.setdefault("months", {}).setdefault(month_of(c.now), {"settled_usd": 0.0, "unknown_usd": 0.0})
    mon["settled_usd"] += spent
    mon["unknown_usd"] += unk


def target_records(folder_):
    """harness.target_billing(folder_): one billing record per attempt of a target session, in order (C06-AC-2). Only
    settle-target reads them, so harness.py is imported here, and the module's other commands run without it."""
    import harness
    return harness.target_billing(folder_)


def write_lines(path, lines):
    """path replaced atomically by lines: a temporary file beside it, then os.replace (C06-AC-2)."""
    fd, tmp = tempfile.mkstemp(prefix="billing.", suffix=".tmp", dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.writelines(lines)
        os.replace(tmp, path)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def settle_target(state, folder_, key, now):
    """settle-target (C06-AC-1 and -2, the ledger side): the target session in folder_ settles each of its attempts into the
    pool the attempt names, once, and into the UTC month of now. Exit 0 when recorded; 1 with nothing recorded without a
    launch.json or attempts, or when the ledger is unreadable or cannot be written; 1 also when billing.jsonl cannot be
    written, after the ledger is recorded (the next call rewrites it). Per attempt, in order: a target-priced
    attempt adds its usd to settled_usd and to the month's; an unknown metered attempt adds its unknown_usd to unknown_usd
    and to the month's, and the claim's reservation is kept in ended; a subscription attempt is charged nothing and keeps
    the pool's windows observed at now, with allowance_delta "unavailable". Each record is the attempt's billing record
    plus "time", kept under the attempt's id in the pool's settled_attempts: an id already there adds nothing. The claim
    is popped once per pool and kept as ended only when one of that pool's new attempts is unknown. Then folder_'s
    billing.jsonl is rewritten from the ledger's records of its attempts, which repairs a write that was lost. The records
    are read and billing.jsonl is written while the ledger lock is held, so two calls cannot leave an older list in place.
    settle-target is called only after the session's CLI has ended and before the next claim under the same key."""
    if not folder_ or not key:
        say("capacity: settle-target needs a state folder and a claim key; nothing is recorded")
        return 1
    folder_ = folder(folder_)
    if not os.path.isfile(os.path.join(folder_, "launch.json")):
        say("capacity: settle-target: %s has no launch.json; nothing is recorded" % folder_)
        return 1
    try:
        os.makedirs(state, exist_ok=True)
    except OSError:
        pass   # the lock below then fails, and nothing is recorded
    fd = lock(state)
    if fd is None:
        say("capacity: settle-target: capacities.json cannot be locked; nothing is recorded")
        return 1
    try:
        led, writable, acct = accounting(state, fd)
        if not writable:
            say("capacity: settle-target: capacities.json %s; nothing is recorded" % acct)
            return 1
        recs = target_records(folder_)   # under the lock (C06-AC-2): read with the ledger, then billing.jsonl below
        if not recs:
            say("capacity: settle-target: %s has no target attempts; nothing is recorded" % folder_)
            return 1
        if any(not isinstance(r.get("pool"), str) or not r["pool"] for r in recs):
            say("capacity: settle-target: an attempt of %s names no pool; nothing is recorded" % folder_)
            return 1
        where = {att: name for name, en in led["profiles"].items() for att in en.get("settled_attempts", {})}
        touched = {}   # pool -> whether one of its new attempts is unknown
        for r in recs:
            pool = r["pool"]
            touched.setdefault(pool, False)
            if r["attempt"] in where:
                continue   # settled already: a repeat, a resume's earlier attempt or a later month (C06-AC-2)
            en = led["profiles"].setdefault(pool, {})
            v = values(en)
            rec = dict(r, time=now)
            if r.get("billing") == "subscription":
                rec["allowance_delta"] = "unavailable"
                rec["windows"] = {w["window"]: {k: w[k] for k in ("utilization", "observed", "resetsAt")}
                                  for w in observation(led, pool, now)}
            else:
                mon = en.setdefault("months", {}).setdefault(month_of(now), {"settled_usd": 0.0, "unknown_usd": 0.0})
                if r.get("basis") == "target-priced" and r.get("usd") is not None:
                    en["settled_usd"] = v["settled_usd"] + float(r["usd"])
                    mon["settled_usd"] += float(r["usd"])
                else:
                    en["unknown_usd"] = v["unknown_usd"] + float(r["unknown_usd"])
                    mon["unknown_usd"] += float(r["unknown_usd"])
                    touched[pool] = True
            en.setdefault("settled_attempts", {})[r["attempt"]] = rec
            where[r["attempt"]] = pool
        for pool, unknown in touched.items():
            en = led["profiles"].get(pool, {})   # a pool with no record holds no claim
            claim = en.get("claims", {}).pop(key, None)
            if claim is not None and unknown:
                en.setdefault("ended", []).append({"claim": key, "time": now, "reserve": claim["reserve"]})
        try:
            write(state, led)
        except OSError as e:
            say("capacity: settle-target: capacities.json cannot be written (%s)" % (e.strerror or e))
            return 1
        lines, seen = [], set()
        for r in recs:
            if r["attempt"] not in seen:
                seen.add(r["attempt"])
                rec = led["profiles"][where[r["attempt"]]]["settled_attempts"][r["attempt"]]
                lines.append(json.dumps(rec, sort_keys=True) + "\n")
        path = os.path.join(folder_, "billing.jsonl")
        try:
            write_lines(path, lines)
        except OSError as e:
            say("capacity: settle-target: %s cannot be written (%s)" % (path, e.strerror or e))
            return 1
    finally:
        os.close(fd)
    return 0


def change(a, c, writable, state):
    """release, settle, hold, provider or refresh: one profile's record changes and is written (T06-AC-4, -10, -13 to -15).
    Exit 0, or 1 when nothing could be recorded."""
    if not writable:
        say("capacity: %s: capacities.json %s; nothing is recorded" % (a.profile, c.acct))
        return 1
    en = c.led["profiles"].setdefault(a.profile, {})
    if a.command == "release":
        en.get("claims", {}).pop(a.claim, None)
    elif a.command == "settle":
        settle(en, a, c)
    elif a.command == "hold":
        if a.kind == "balance":
            en["balance_hold"] = True
        else:   # never shortens a longer cooldown (S19-AC-2: a limit end with no reading keeps it)
            u = a.until if a.until is not None else c.now + cooldown_of(a.profile)
            en["cooldown_until"] = max(u, en.get("cooldown_until") or 0)
    elif a.command == "provider":
        if a.cap is not None:
            en["provider_cap_usd"] = a.cap
        if a.balance is not None:
            en["balance_usd"] = a.balance
    elif a.command == "refresh":
        en["balance_hold"] = False
        en["cooldown_until"] = None
    fields, why, _ = view(a.profile, c)
    en.update(fields)
    try:
        write(state, c.led)
    except OSError as e:
        say("capacity: %s: capacities.json cannot be written (%s)" % (a.profile, e.strerror or e))
        return 1
    if a.command == "refresh":
        say("capacity: %s refreshed, balance hold and cooldown cleared; %s"
            % (a.profile, "still refused: " + "; ".join(why) if why else "eligible again"))
    return 0


def run(a, now, state, fixed_now=None):
    """(the output line or None, the exit status) of one command, under the lock."""
    try:
        os.makedirs(state, exist_ok=True)
    except OSError:
        pass   # a state folder that cannot be made: nothing is locked or written, and a metered profile starts nothing
    bud, bud_err = read_budget(budget_file())   # MONTHLY_USD, or why the file cannot be used (T08-AC-1)
    names = [n for n in a.profiles.split(",") if n] if a.command == "select" else []
    codex_profiles = [n for n in names if codex_harness(n)] if a.command == "select" else (
        [a.profile] if codex_harness(a.profile) else [])
    quota_gate = os.environ.get("SCHED_THROTTLE", "1") == "1"
    quota = None
    quota_fd = None
    if codex_profiles and usage is not None:
        if a.command == "select":
            try:
                usage.refresh_codex_quota(state, fixed_now)
            except Exception:
                say("capacity: Codex quota refresh or cache failed; the reading is unavailable")
    # A selecting process takes the per-login quota lock before the shared ledger lock.
    # Refresh has finished above, outside the ledger lock; holding both here prevents a
    # quota publication from crossing the final claim. Other ledger commands never take
    # the quota lock, so the order cannot cycle.
    if a.command == "select" and codex_profiles and quota_gate and usage is not None:
        try:
            quota_fd = usage.codex_quota_lock(state)
        except Exception:
            say("capacity: Codex quota lock failed; the committed reading is used")
    fd = lock(state)
    try:
        # Re-read the clock and S27 events after waiting for the ledger lock. The quota app-server
        # refresh above is outside this lock, so the final admission uses the facts current now.
        decision_now = fixed_now if fixed_now is not None else time.time()
        quota_context = usage.codex_quota_context() if usage is not None else None
        readings = usage.readings(state, decision_now, quota_context) if usage is not None else {}
        codex = codex_holds(state)
        if codex_profiles and usage is not None:
            try:
                # The atomic committed cache read: it never waits for the app server, and a failed quota lock
                # still uses it (T12-AC-3).
                quota = usage.read_codex_quota(state)
            except Exception:
                say("capacity: Codex quota observation cannot be read; the reading is unavailable")
        led, writable, acct = accounting(state, fd)
        c = types.SimpleNamespace(
            now=decision_now, state=state, led=led, acct=acct, readings=readings, codex=codex, gap=start_gap(),
            lim5=float(os.environ.get("USAGE_5H_LIMIT", "0.90")),
            margin7=float(os.environ.get("USAGE_7D_MARGIN", "0.10")),
            pace7=os.environ.get("USAGE_7D_PACE") == "1", budget=bud, budget_err=bud_err,
            quota=quota, quota_gate=quota_gate,
            quota_context=quota_context, fixed_now=fixed_now,
            ledger_fd=fd)
        if a.command == "select":
            return select(a, c, writable, state), 0
        return None, change(a, c, writable, state)
    finally:
        if fd is not None:
            os.close(fd)
        if quota_fd is not None:
            os.close(quota_fd)


def ends_of(c, fields):
    """{refusal text: when its hold ends} for the holds that have an end (W08 Contract, reopens): a window's hold at its
    reset, the cooldown and the Codex usage limit at theirs, and a Codex five-hour quota at its reserve at its reset. The
    texts are view's, so a refusal is matched to its end by its text."""
    ends = {}
    for w, r in fields["windows"].items():
        hard, soft = window_holds(c, {w: r}, fields["samples5h"])
        ends.update(dict.fromkeys(hard + soft, int(r["resetsAt"])))
    cool = fields["cooldown_until"]
    if cool is not None and cool > c.now:
        ends[cooldown_text(cool)] = int(cool)
    until = fields.get("usage_limit_until")
    if until is not None and until > c.now:
        ends[usage_limit_text(until)] = int(until)
    quota = quota_facts(c) if fields["quota_applies"] else {}
    if reserve_held(c, quota):
        ends[reserve_text(quota["utilization"], c.lim5)] = int(quota["resetsAt"])
    return ends


def reopens_of(c, fields, why):
    """When a refused pool reopens (W08 Contract): the latest end among its refusals, or None when it has none, or when
    one of them has no end (a balance hold, a budget, the session cap, the credential or the settings)."""
    ends = ends_of(c, fields)
    if not why or any(r not in ends for r in why):
        return None
    return max(ends[r] for r in why)


def pool_report(name, c):
    """One recorded pool as `pools` reports it (W08 Contract). Its refusals are view's, judged as select judges them:
    off when its settings or its credential cannot be read, eligible when nothing refuses it, soft_hold when only the
    soft holds do (a priority start would take it), else hard_hold. Every time it reports is a whole epoch second (an
    integer, truncated as ends_of truncates a reopening time), though a stored or logged reset may be fractional."""
    fields, why, _ = view(name, c)
    try:
        off = not readable(settings(name)["cred"])
    except Bad:
        off = True
    if off:
        state = "off"
    elif not why:
        state = "eligible"
    elif view(name, c, priority=True)[1]:
        state = "hard_hold"
    else:
        state = "soft_hold"
    wins = [{"name": n, "utilization": w["utilization"], "resets_at": int(w["resetsAt"]), "status": w["status"]}
            for n, w in fields["windows"].items()]
    until = fields.get("usage_limit_until")
    if until is not None and until > c.now:
        wins.append({"name": "usage_limit", "utilization": None, "resets_at": int(until), "status": "rejected"})
    spend = None
    if fields["metered"]:
        spend = {"settled_usd": fields["settled_usd"], "unknown_usd": fields["unknown_usd"],
                 "reserved_usd": fields["reserved_usd"], "limit_usd": fields["admission_limit_usd"]}
    return {"name": name, "harness": harness_of(name), "state": state, "reason": "; ".join(why) or None,
            "reopens": reopens_of(c, fields, why), "windows": sorted(wins, key=lambda w: w["name"]),
            "running": fields["running"], "max_sessions": fields["max_sessions"], "spend": spend}


def pools(state, now):
    """The `pools` report (W08-AC-1, -2): {"pools": [pool_report of each recorded pool, in the record's order],
    "month": ...}. Read only: no lock, claim, reservation or write (of the ledger, its marker, the lock or the state
    folder), no provider call and no Codex quota refresh (the quota's cache is read). A ledger that is missing, lost or
    corrupt gives no pool."""
    led, st = load(state)
    if st != "ok":
        return {"pools": [], "month": None}
    drop_stale(led)   # select's release of a dead loop's staged claim, in memory
    quota_context = usage.codex_quota_context() if usage is not None else None
    bud, bud_err = read_budget(budget_file())
    c = types.SimpleNamespace(
        now=now, state=state, led=led, acct=None, codex=codex_holds(state), gap=start_gap(),
        readings=usage.readings(state, now, quota_context) if usage is not None else {},
        quota=usage.read_codex_quota(state) if usage is not None else None, quota_context=quota_context,
        quota_gate=os.environ.get("SCHED_THROTTLE", "1") == "1", lim5=float(os.environ.get("USAGE_5H_LIMIT", "0.90")),
        margin7=float(os.environ.get("USAGE_7D_MARGIN", "0.10")), pace7=os.environ.get("USAGE_7D_PACE") == "1",
        budget=bud, budget_err=bud_err)
    out = {"pools": [pool_report(name, c) for name in led["profiles"]], "month": None}
    if bud is not None:
        month, _, _, _, spend = monthly(led, now)
        out["month"] = {"month": month, "spend_usd": spend, "budget_usd": bud}
    return out


def finite_arg(s):
    x = finite(s)
    if x is None:
        raise argparse.ArgumentTypeError("not a finite number: %r" % s)
    return x


def spent_arg(s):
    x = finite(s)
    if x is None or x < 0:
        raise argparse.ArgumentTypeError("not a finite number, zero or more: %r" % s)
    return x


def count_arg(s):
    if not s.isdigit():
        raise argparse.ArgumentTypeError("not a whole number: %r" % s)
    return int(s)


def main():
    ap = argparse.ArgumentParser(prog="capacity.py")
    ap.add_argument("--now", type=finite_arg, help="the time the decisions are made at (default: the clock's)")
    sub = ap.add_subparsers(dest="command", required=True)
    s = sub.add_parser("select", help="the first eligible profile, claimed under --claim")
    s.add_argument("--profiles", required=True, help="the profiles in the order to try")
    s.add_argument("--claim", required=True, help="the unit's folder: the claim's key")
    s.add_argument("--priority", action="store_true", help="a soft hold does not refuse")
    s.add_argument("--holder", type=int, help="the pid that holds the claim: it counts as a running session while that runs")
    s.add_argument("--kind", choices=SESSION_KINDS,
                   help="the session kind: a harness without roles is refused for node, followup, update and feedback (S28); "
                        "review needs a read-only OAuth profile (S17)")
    r = sub.add_parser("release", help="drop a claim and its reservation (a failed turn or start)")
    r.add_argument("--profile", required=True)
    r.add_argument("--claim", required=True)
    t = sub.add_parser("settle", help="a session's result: its cost is spent, or it is charged as unknown")
    t.add_argument("--profile", required=True)
    t.add_argument("--claim", required=True)
    t.add_argument("--basis", required=True, choices=("reported", "unknown", "none"))
    t.add_argument("--cost", help="the result's cost in USD (reported only)")
    t.add_argument("--earlier-cost", type=spent_arg, default=0.0,
                   help="the reported cost in USD of the session's earlier attempts (a resumed session's), spent too")
    t.add_argument("--earlier-unknown", type=count_arg, default=0,
                   help="how many earlier attempts had no authoritative cost: each is charged as unknown")
    st = sub.add_parser("settle-target",
                        help="a target session's attempts settled into their pool and UTC month, each once (C06)")
    st.add_argument("--state-dir", required=True, help="the session's state folder: its launch.json and target.attempts")
    st.add_argument("--claim", required=True, help="the claim's key: the unit folder")
    h = sub.add_parser("hold", help="a provider-error cooldown, or a balance hold")
    h.add_argument("--profile", required=True)
    h.add_argument("--kind", required=True, choices=("cooldown", "balance"))
    h.add_argument("--until", type=finite_arg, help="the cooldown's end in epoch seconds (default: now + COOLDOWN)")
    pv = sub.add_parser("provider", help="the provider's own cap and balance, recorded beside the admission budget")
    pv.add_argument("--profile", required=True)
    pv.add_argument("--cap", type=finite_arg)
    pv.add_argument("--balance", type=finite_arg)
    f = sub.add_parser("refresh", help="clear a balance hold and a cooldown")
    f.add_argument("--profile", required=True)
    sub.add_parser("pools", help="each recorded pool's state, reason and reopening time, read only: nothing is written")
    a = ap.parse_args()
    now = a.now if a.now is not None else time.time()
    data = os.path.abspath(os.environ.get("NOODLEBOT_DATA") or os.path.join(os.path.expanduser("~"), ".local/share/noodlebot"))
    try:
        if a.command == "pools":
            print(json.dumps(pools(os.path.join(data, "state"), now), sort_keys=True))
            return 0
        if a.command == "settle-target":
            return settle_target(os.path.join(data, "state"), a.state_dir, a.claim, now)
        out, rc = run(a, now, os.path.join(data, "state"), fixed_now=a.now)
    except Exception as e:   # the reason on stderr and exit 1: a crash starts nothing, as a refusal does
        print("capacity.py: %s" % e, file=sys.stderr)
        return 1
    if out is not None:
        print(out)
    return rc


if __name__ == "__main__":
    sys.exit(main())
