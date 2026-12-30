#!/usr/bin/env python3
"""The plan's usage, read from the sessions' own usage readings, and whether to hold new sessions.

  usage.py --state-root DIR [--now EPOCH]

The sessions of one inference profile share one budget: this reads every
DIR/<repo>/{node,issue,pr,pickup,adopt,probe}/* session whose log changed in the last 7 days and merges what it finds into
DIR/usage.json. usage.json keeps one entry per profile under `profiles` (S18): each profile's windows, samples and
holds are its own, so a persisted Claude window cannot hold a deepseek run and one profile's entry is never
overwritten by another's. The top-level fields are the selected profile's view: with $SCHED_PROFILE=deepseek only the
deepseek entry is read and written; with no setting (or anthropic) only the anthropic entry is, legacy unprofiled
sessions included, and a configured alternative's entry is kept but never merged into it. A reading belongs to the
attempt whose `start` event is the latest at or before it in its log (the event's profile), else to the session's
`profile` file, else anthropic (S18-AC-5, S18-AC-9, S18-AC-10). The read-modify-write is serialized across repository
loops by an exclusive lock on <state-root>/usage.lock, and usage.json is replaced atomically from a unique temporary
file in the state root, so two writers lose neither profile's observations (S18-AC-15).

A window's current reading is the latest observation among the readings with the window's latest reset time, not the
highest utilization (T06-AC-1). A reading's observation is its event's own time when it has one, else its session log's
mtime; two readings of one log are ordered by their position in it, and an equal observation across logs gives the
higher utilization. usage.json keeps each window's observation as `observed`.

usage.json also has `hard`: true when a window's own status is not "allowed" (rejected, or a 5-hour allowed_warning), false when every reason is soft (only the
5-hour projection and the 7-day pace are soft holds priority may pass), absent with no hold.
It holds new sessions (running ones are never stopped) when:
- a window's status is not "allowed", except a 7-day window that is only "allowed_warning" (the owner's
  decision: the weekly warning does not hold new sessions; a rejected 7-day window still holds);
- the 5-hour window is projected to pass USAGE_5H_LIMIT (default 0.90) by its reset, at the burn rate
  of the last 30 minutes (or of the whole window so far, with too few samples);
- only with USAGE_7D_PACE=1 (the loop passes 1 unless its environment sets it; a run by hand without it keeps the hold off): the 7-day window is more than USAGE_7D_MARGIN (default 0.10)
  ahead of an even pace for the week. The reading is kept in usage.json either way.
Prints one line: "open: ..." or "hold: <reason>"; exits 0 either way (1 only on an error).
"""
import datetime
import fcntl
import glob
import hashlib
import json
import os
import sys
import tempfile
import time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import harness   # the one interface to the agent harness (S08)

FIVE_H, WEEK = 5 * 3600, 7 * 86400
ANTHROPIC = "anthropic"   # the built-in profile: today's one account, every reading merging as before (S18)
CODEX_QUOTA, CODEX_QUOTA_LOCK = "codex-quota", "codex-quota.lock"
CODEX_QUOTA_REFRESH = 60.0


def selected():
    """The inference profile this run selects: $SCHED_PROFILE, unset meaning the built-in anthropic (S18)."""
    return os.environ.get("SCHED_PROFILE") or ANTHROPIC


def profile_file(d):
    """The session's recorded profile (run-session.sh writes it before the harness starts), else anthropic."""
    path = os.path.join(d, "profile")
    if not os.path.isfile(path):   # never open a FIFO
        return ANTHROPIC
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().strip() or ANTHROPIC
    except OSError:
        return ANTHROPIC


def observation(t, mtime):
    """When a reading was observed: its event's own time (the raw line's ISO timestamp, as harness.events gives it)
    when it has one, else its session log's mtime (T06-AC-1). The mtime keeps its full precision."""
    if isinstance(t, str):
        try:
            d = datetime.datetime.fromisoformat(t.replace("Z", "+00:00"))
            return (d if d.tzinfo is not None else d.replace(tzinfo=datetime.timezone.utc)).timestamp()
        except ValueError:
            pass
    return mtime


def quota_context_marks(d):
    """The Codex login and start position recorded before each attempt."""
    out = []
    try:
        with open(os.path.join(d, "codex-quota-contexts"), encoding="utf-8") as stream:
            for line in stream:
                fields = line.split()
                if len(fields) not in (2, 3):
                    continue
                when, context, *position = fields
                try:
                    when = _quota_number(float(when))
                    index = int(position[0]) if position else None
                except (ValueError, OverflowError):
                    continue
                if (when is not None and (index is None or index >= 0)
                        and len(context) == 64 and all(c in "0123456789abcdef" for c in context)):
                    out.append((index, when, context))
    except (OSError, UnicodeError):
        pass
    return out


def quota_attempts(marks, events):
    """Align old unnumbered markers when they account for every earlier start."""
    attempts = {i: (when, context) for i, when, context in marks if i is not None}
    legacy = [(when, context) for i, when, context in marks if i is None]
    starts = sum(e.get("type") == "start" for e in events)
    if len(legacy) == min(attempts, default=starts):
        attempts.update(enumerate(legacy))
    return attempts, starts


def readings(root, now, quota_context=None):
    """{profile: {window: {"resetsAt", "utilization", "status", "observed"}}} from the sessions' usage events. Each
    reading is attributed to the attempt whose `start` event is the latest at or before it in its log (the event's
    profile), else to the session's profile file, else anthropic (S18-AC-10)."""
    out = {}
    pats = [os.path.join(root, "*", k, "*") for k in ("node", "issue", "pr", "pickup", "adopt", "probe")]
    for d in [d for p in pats for d in glob.glob(p)]:
        try:
            log = harness.log_stat(d)
            m = log.get("mtime")   # the raw log's age, not the events file's: the real clock
            if m is None or m < time.time() - WEEK:
                continue
            attributed = quota_context is not None and harness.state_backend(d).NAME == "codex"
            if attributed:
                # Fresh starts replace the raw file before publishing index zero.
                # Resumes append a marker and keep the same file and earlier indices.
                generation = os.stat(log["path"])
            evs = harness.events(d, write=False, types={"usage", "start"})
            if attributed:
                marks = quota_context_marks(d)
                if not os.path.samestat(generation, os.stat(log["path"])):
                    continue
                attempts, starts = quota_attempts(marks, evs)
                m = generation.st_mtime
        except Exception:
            continue
        index = -1
        prof, seen = profile_file(d), {}
        for e in evs:
            if e.get("type") == "start":
                index += 1
                prof = e.get("profile") or prof   # this attempt's profile, as the backend recorded it
            elif e.get("type") == "usage" and not e.get("info_bad"):
                fallback = m
                if attributed:
                    when, context = attempts.get(index, (None, None))
                    if context != quota_context:
                        continue
                    if index < starts - 1 or index + 1 in attempts:
                        fallback = when
                obs = observation(e.get("t"), fallback)
                wins = seen.setdefault(e.get("profile") or prof, {})
                for name, w in (e.get("windows") or {}).items():
                    r = reading_of(w, obs)
                    if r is not None:
                        later(wins, name, r)
        for p, wins in seen.items():   # this log's latest reading of each window goes into the merge across the logs
            for name, r in wins.items():
                merge(out.setdefault(p, {}), name, r)
    return out


def reading_of(w, obs):
    """A window's reading from its event: its reset and utilization as numbers, its status when the event gave one
    (else allowed), observed at obs. None when the reset or the utilization is not a number."""
    try:
        r = {"resetsAt": int(w.get("reset")), "utilization": float(w.get("utilization")), "observed": obs}
    except (TypeError, ValueError, OverflowError):
        return None
    r["status"] = w.get("status") if w.get("has_status") else "allowed"
    return r


def later(into, name, r):
    """Of two readings of one log, the one with the latest reset, then the later observation, is kept. A tie goes to
    the reading that comes later in the log: its position orders two readings that share an observation (T06-AC-1)."""
    cur = into.get(name)
    if cur is None or (r["resetsAt"], r["observed"]) >= (cur["resetsAt"], cur["observed"]):
        into[name] = r


def merge(into, name, r):
    """Keep a window's current reading: the one with the latest reset, then the latest observation (T06-AC-1). An equal
    observation keeps the higher utilization, and a non-allowed status holds a tie."""
    cur = into.get(name)
    if cur is None or rank(r) > rank(cur):
        into[name] = r


def rank(r):
    """A reading's rank among a window's readings (see merge). An entry an older usage.json kept has no observation, and
    any observation ranks above it."""
    obs = r.get("observed")
    return (r["resetsAt"], obs if isinstance(obs, (int, float)) else float("-inf"), r["utilization"],
            r.get("status", "allowed") != "allowed")


def entries(prev):
    """{profile: {"windows", "samples5h"}} from usage.json. An older file (no `profiles`) has today's single account's
    top-level windows and samples as the anthropic entry's, so an upgrade keeps its readings; a malformed entry is
    ignored for its profile while the others stand."""
    out = {}
    src = prev.get("profiles") if isinstance(prev, dict) else None
    if isinstance(src, dict):
        for name, en in src.items():
            if isinstance(name, str) and isinstance(en, dict):
                out[name] = {"windows": dict(en.get("windows")) if isinstance(en.get("windows"), dict) else {},
                             "samples5h": [s for s in en.get("samples5h") or []
                                           if isinstance(s, list) and len(s) >= 3]}
    elif isinstance(prev, dict):
        win = prev.get("windows") if isinstance(prev.get("windows"), dict) else {}
        smp = [s for s in prev.get("samples5h") or [] if isinstance(s, list) and len(s) >= 3]
        if win or smp:
            out[ANTHROPIC] = {"windows": dict(win), "samples5h": smp}
    return out


def window_samples(win, samples, now):
    """Keep up to 60 samples from the last five hours matching this reset. While the window is active, sample a
    changed reading or one more than five minutes after the last sample."""
    five = win.get("five_hour")
    samples = sorted((s for s in samples if five and isinstance(s[0], (int, float)) and s[2] == five["resetsAt"]),
                     key=lambda s: s[0])
    if five and five["resetsAt"] > now and (not samples or samples[-1][1] != five["utilization"] or now - samples[-1][0] > 300):
        samples.append([now, five["utilization"], five["resetsAt"]])
    return [s for s in samples if s[0] >= now - FIVE_H][-60:]


def view(ents, reading, prof, now):
    """(windows, samples) of the selected profile's view. The selected profile's entry is the only one read and written:
    with no setting (or anthropic) it is the anthropic entry, legacy unprofiled sessions included, and a configured
    alternative's entry is kept but never merged into it (S18-AC-5, S18-AC-9)."""
    en = ents.setdefault(prof, {"windows": {}, "samples5h": []})
    for window, r in (reading.get(prof) or {}).items():
        merge(en["windows"], window, r)
    en["samples5h"] = window_samples(en["windows"], en["samples5h"], now)
    return en["windows"], en["samples5h"]


def projection(five, samples, now):
    """The 5-hour window's utilization at its reset: its utilization plus the burn rate of its samples in the last 30
    minutes, or of the whole window so far when there are too few (capped at 9.99)."""
    u, left = five["utilization"], five["resetsAt"] - now
    recent = [s for s in samples if s[0] >= now - 1800]
    if len(recent) >= 2 and recent[-1][0] - recent[0][0] >= 300:
        rate = (recent[-1][1] - recent[0][1]) / (recent[-1][0] - recent[0][0])
    else:
        elapsed = max(FIVE_H - left, 600)
        rate = u / elapsed
    return min(u + max(rate, 0) * left, 9.99)


def holds(win, samples, now, lim5, margin7, pace7):
    """The holds on one profile's windows at now, as usage.py and capacity.py both read them (T06-AC-2): (hard, soft,
    why, proj, pace). hard: a window's own status is not "allowed" (rejected, or a 5-hour allowed_warning; a 7-day
    allowed_warning is no hold), which refuses priority starts too. soft: the 5-hour projection past lim5, and with
    pace7 the 7-day window more than the margin ahead of an even pace; priority starts may pass these. why: the summary
    lines; proj and pace: the 5-hour projection and the week's elapsed share, None when that window is not current."""
    hard, soft, why, proj, pace = [], [], [], None, None
    for name, w in win.items():
        if name == "seven_day" and w["status"] == "allowed_warning":
            continue   # the weekly warning is not a hold (a rejected 7-day window still holds)
        if w["resetsAt"] > now and w["status"] != "allowed":
            hard.append("%s window %s" % (name.replace("_", "-"), w["status"]))
    five = win.get("five_hour")
    if five and five["resetsAt"] > now:
        u = five["utilization"]
        proj = projection(five, samples, now)
        why.append("5-hour %.0f%%, projected %.0f%% at its reset" % (u * 100, proj * 100))
        if proj >= lim5:
            soft.append("5-hour window projected to reach %.0f%% before it resets (limit %.0f%%)" % (proj * 100, lim5 * 100))
    seven = win.get("seven_day")
    if seven and seven["resetsAt"] > now:
        pace = min(max(1 - (seven["resetsAt"] - now) / WEEK, 0), 1)
        why.append("7-day %.0f%% at %.0f%% of the week" % (seven["utilization"] * 100, pace * 100))
        if pace7 and seven["utilization"] > pace + margin7:
            soft.append("7-day window %.0f%% used at %.0f%% of the week (more than %.0f%% ahead of pace)"
                        % (seven["utilization"] * 100, pace * 100, margin7 * 100))
    return hard, soft, why, proj, pace


def lock(root):
    """Take the exclusive lock on <state-root>/usage.lock: the ledger's read-modify-write is serialized across
    repository loops (S18-AC-15). The caller closes the fd, releasing the lock after the replace."""
    fd = os.open(os.path.join(root, "usage.lock"), os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
    except OSError:
        os.close(fd)
        raise
    return fd


def replace(path, state):
    """Replace usage.json atomically from a unique temporary file in its state root; the fixed usage.json.tmp is nobody's
    (S18-AC-15). The temporary file is removed on an error, never left behind."""
    root = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(prefix="usage.json.", suffix=".tmp", dir=root)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(state, f, indent=1)
        os.replace(tmp, path)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def codex_quota_context():
    """A non-reversible cache key for the configured Codex login folder; never a display value."""
    home = os.environ.get("CODEX_HOME") or os.path.join(os.environ.get("HOME", os.path.expanduser("~")), ".codex")
    context = os.path.realpath(os.path.abspath(os.path.expanduser(home)))
    return hashlib.sha256(os.fsencode(context)).hexdigest()


def _codex_quota_paths(root):
    """Cache and lock names scoped to the configured Codex login folder without publishing that folder."""
    key = codex_quota_context()
    return (os.path.join(root, "%s-%s.json" % (CODEX_QUOTA, key)),
            os.path.join(root, "%s-%s" % (CODEX_QUOTA_LOCK, key)))


def codex_quota_lock(root):
    """The cross-loop lock for one Codex login context, separate from the capacity ledger lock."""
    os.makedirs(root, exist_ok=True)
    _, lock_path = _codex_quota_paths(root)
    fd = os.open(lock_path, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
    except OSError:
        os.close(fd)
        raise
    return fd


def _quota_number(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    try:
        number = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    return number if number == number and abs(number) != float("inf") else None


def read_codex_quota(root):
    """The sanitized atomically committed observation for this login context (T12-AC-1, -3): each window it keeps has its
    own reset and observation, and no window needs another (a five-hour window is not required). Unknown fields are
    never retained."""
    try:
        quota_path, _ = _codex_quota_paths(root)
        with open(quota_path, encoding="utf-8") as stream:
            raw = json.load(stream)
    except (OSError, ValueError, TypeError):
        raw = {}
    attempted = _quota_number(raw.get("attempted")) if isinstance(raw, dict) else None
    windows = {}
    source = raw.get("windows") if isinstance(raw, dict) else None
    if isinstance(source, dict):
        for key in ("five_hour", "seven_day"):
            window = source.get(key)
            if not isinstance(window, dict):
                continue
            reset = _quota_number(window.get("resetsAt"))
            used = _quota_number(window.get("utilization"))
            observed = _quota_number(window.get("observed"))
            if reset is None or used is None or not 0 <= used <= 1 or observed is None or reset <= observed:
                continue
            windows[key] = {"resetsAt": int(reset) if reset.is_integer() else reset,
                            "utilization": used, "observed": observed, "status": "allowed"}
    error = raw.get("error") if isinstance(raw, dict) else None
    if error not in (None, "timeout", "remote-error", "invalid-response", "unavailable"):
        error = "unavailable"
    return {"attempted": attempted, "windows": windows, "error": error}


def _write_codex_quota(root, state):
    quota_path, _ = _codex_quota_paths(root)
    fd, tmp = tempfile.mkstemp(prefix="codex-quota.", suffix=".tmp", dir=root)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(state, stream, separators=(",", ":"))
        os.replace(tmp, quota_path)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def refresh_codex_quota(root, now):
    """Reuse a recent observation or make one serialized, bounded Codex read; retain normalized data only (T12-AC-1, -3).
    A reply's usable windows replace those windows of the committed observation, each with its own reset and read
    time. A window the reply does not carry, and every window when the read fails, keeps its earlier reset and read time."""
    fd = codex_quota_lock(root)
    try:
        cached = read_codex_quota(root)
        if now is None:   # Measure real attempts after waiting for the previous reader.
            now = time.time()
        attempted = cached["attempted"]
        if attempted is not None and now - attempted <= CODEX_QUOTA_REFRESH:
            return cached
        cached["attempted"] = now
        _write_codex_quota(root, cached)   # the attempt is shared before the external process starts
        try:
            windows, error = harness.codex_quota(now)
        except Exception:
            windows, error = None, "unavailable"
        if isinstance(windows, dict) and windows:
            cached["windows"].update(windows)
            cached["error"] = None
        else:
            cached["error"] = error if error in ("timeout", "remote-error", "invalid-response", "unavailable") else "unavailable"
        _write_codex_quota(root, cached)
        return read_codex_quota(root)
    finally:
        os.close(fd)


def main():
    a = sys.argv
    root = a[a.index("--state-root") + 1]
    now = float(a[a.index("--now") + 1]) if "--now" in a else time.time()
    lim5 = float(os.environ.get("USAGE_5H_LIMIT", "0.90"))
    margin7 = float(os.environ.get("USAGE_7D_MARGIN", "0.10"))
    pace7 = os.environ.get("USAGE_7D_PACE") == "1"
    path = os.path.join(root, "usage.json")
    fd = lock(root)
    try:
        try:
            with open(path, encoding="utf-8") as f:
                prev = json.load(f)
        except (OSError, ValueError):
            prev = {}
        prof = selected()
        ents = entries(prev)
        win, samples = view(ents, readings(root, now), prof, now)

        hard, soft, why, proj, pace = holds(win, samples, now, lim5, margin7, pace7)
        hold = hard + soft

        state = {"updated": now, "windows": win, "samples5h": samples, "projected5h": proj, "weekElapsed": pace,
                 "hold": bool(hold), "reason": "; ".join(hold) if hold else "", "summary": "; ".join(why) or "no reading yet",
                 **({"hard": bool(hard)} if hold else {}),
                 "profiles": ents,
                 "limits": {"five_hour": lim5, "seven_day_margin": margin7, "seven_day_pace": pace7}}
        replace(path, state)
    finally:
        os.close(fd)   # release the lock after the replace
    print(("hold: " + state["reason"]) if hold else ("open: " + state["summary"]))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        print("usage.py: %s" % e, file=sys.stderr)
        sys.exit(1)
