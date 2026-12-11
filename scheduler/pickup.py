#!/usr/bin/env python3
"""The pickup step (S09): a small agent with no tools sorts the owner comments that report.py cannot place; the loop, not
the agent, carries out what it decides and replies once to each comment.

  pickup.py --repo SPEC --state DIR --owner LOGIN [--clone DIR] [--worktrees DIR] [--version V] [--signature S] items
  pickup.py ... run                 one tick's step: no items, nothing; else one run, then its apply; prints one status line
  pickup.py ... apply --run RUNDIR  check and carry out the decisions of one run (again: nothing is done or posted twice)

SPEC is the forge (forge.py: OWNER/NAME, github:OWNER/NAME, fake:FOLDER); nothing is taken from its shape. DIR is
state/<name>; the open PRs are DIR/open-prs.tsv.

Items: report.py --pickup writes each owner comment it cannot place to DIR/pickup/pending/<comment id>.json (with the reply it
would have posted). `items` prints {"items", "questions", "prs", "units"}: the pending comments by the owner, minus those whose
URL is recorded as an answer (ANSWER.md, answered/*-ANSWER.md) or as feedback (FEEDBACK.md, answered/*-FEEDBACK.md) of a unit, those
in DIR/pickup/handled (one comment id per line) and those in a run whose actions are being finished.

Work scope (S20): with SCHED_SCOPE_ISSUES in the environment, an item counts only on the home thread of a listed issue (never a
log-issue comment, nor a thread that is only a node's Build issue), and the open questions, PRs and units are those whose
home issue is listed (scope.py's mapping, over --clone). Every other item stays pending, with no run and no reply, and a
decision naming a unit or PR out of scope is refused. A setting with no valid number, or one that cannot be decided, holds.

Run: DIR/pickup/<UTC timestamp>/ holds items.json, prompt.md (scheduler/pickup.md and the items), the session's log and events
(harness.py small-start: the small model, no tools, one turn) and state.json (what was done per item). The agent's whole
output (the last `result` event's text; a single ```json fence around the list is tolerated and stripped) is a JSON list, one object per item: {"item": id or url, "action": "answer" | "feedback" |
"request" | "note", "unit", "pr", "title", "reason"}.

Apply: a decision is refused when its action is not one of the four, when `answer` names a unit with no open question, or when
`feedback` names a PR that is not an open bot PR (node/<ID>-... or spec/...); all decisions are refused when the run used a tool
or its output is not such a list with exactly one decision per item. A refused item gets the pending file's reply (report.py's
own, signed) and one line "pickup.py: refused <url>: <reason>" on stderr. An accepted one is carried out, once:
  answer    ANSWER.md as report.py records an answer (its URL, a +1, the answer-received milestone);
  feedback  feedback.py add: the item in the PR unit's FEEDBACK.md;
  request   one new issue quoting the comment and linking it, with no label;
  note      nothing.
and gets one reply on its thread (what was done, and the start clause). An item is recorded as done before its reply, and goes
into the handled record once the reply is posted; a failed post (exit 1) is retried by the next apply (and by `run`).
Nothing outside DIR is written but the budget record (below).

Budget (start_allowed, before each run): $NOODLEBOT_DATA/state/pickup.json, read and written under flock (pickup.json.lock
beside it; one record for every loop of the runtime), keeps [start time, window] of the runs of the last five hours (the first format, a count, is read as runs at the start of
its window). A run counts in the window it started in and in every window whose span (resetsAt - 5 h .. resetsAt) holds its
start time; resetsAt is that of
usage.json's five_hour window, else the window is a stand-in of five hours from the first run counted. At most PICKUP_RUNS (default 12) start in a window. No run starts when a
window of usage.json that is not past its reset is rejecting requests (allowed_warning is not a rejection) or is at or above
PICKUP_CEILING (default 90%; "90%", "90" and "0.9" all mean 90 percent); usage.json's hold and reason (the pace holds) are
never read. With no run the items get their pending file's reply and are handled, stderr names the reason, and the first such
tick of a window prints one stdout line "pickup: no run: <reason>". Without NOODLEBOT_DATA there is no record and no ceiling.
An answer a run records writes DIR/pickup/answered (the loop ticks again at once, as for report.py's exit 3).

Cleanup (S10): each `run` step removes the run folders whose items are all done and whose last change (the newest mtime of the
folder and of everything in it) is more than seven days old. Unfinished runs, the handled record and pickup.json stay; a failed
removal is logged and ignored.
"""
import argparse
import fcntl
import glob
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import feedback   # add(): the hand-over of an item from outside the PR (G03, S09)
import forge      # the one interface to the code forge (G04)
import harness    # the one interface to the agent harness (S08)
import report     # the unit and answer bookkeeping: record_answer, start_clause, waiting, the signature

ACTIONS = ("answer", "feedback", "request", "note")
MAX_ITEMS = 40        # items in one run: the prompt is one argument (Linux caps it at 128 KiB)
MAX_TEXT = 1500       # characters of one item's text in the prompt
MAX_LIST = 40         # lines of each list of what is open
MAX_PROMPT = 90000    # bytes (UTF-8) of the whole prompt, well under the 128 KiB of one argument
SESSION_TIMEOUT = 120


class Busy(Exception):
    """A step must wait (feedback.py add exited 3): no reply, nothing handled, the next apply retries."""


class Permanent(Exception):
    """A step failed for good: the item ends as a refusal."""


def log(msg):
    print("pickup.py: " + msg, file=sys.stderr)


def write_json(path, data):
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1)
    os.replace(path + ".tmp", path)


def read_json(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def pdir(a):
    return os.path.join(a.state, "pickup")


# --- the items ------------------------------------------------------------------------------------------------------

def handled_ids(a):
    try:
        with open(os.path.join(pdir(a), "handled"), encoding="utf-8") as f:
            return {l.strip() for l in f if l.strip()}
    except OSError:
        return set()


def run_dirs(a):
    return sorted(d for d in glob.glob(os.path.join(pdir(a), "*")) if os.path.isfile(os.path.join(d, "items.json")))


KEEP_SECONDS = 7 * 24 * 3600   # a finished run folder is kept this long after its last change


def last_change(d):
    t = os.path.getmtime(d)
    for root, dirs, files in os.walk(d):
        for n in dirs + files:
            try:
                t = max(t, os.lstat(os.path.join(root, n)).st_mtime)
            except OSError:
                pass
    return t


def clean_runs(a):
    """Remove the finished run folders that nothing has changed for seven days."""
    for d in run_dirs(a):
        try:
            st = read_json(os.path.join(d, "state.json"), {})
            items = read_json(os.path.join(d, "items.json"), None)
            if not isinstance(items, list) or not items:
                continue  # unreadable or empty: not known to be finished
            if any(not st.get(str(c["id"]), {}).get("done") for c in items):
                continue
            if time.time() - last_change(d) > KEEP_SECONDS:
                shutil.rmtree(d)
        except Exception as e:
            log("cleanup of %s failed: %s" % (d, e))


def in_flight(a):
    """The ids of the items some run has started on (their actions are done or being finished)."""
    out = set()
    for d in run_dirs(a):
        out |= set(read_json(os.path.join(d, "state.json"), {}))
    return out


def unit_dirs(a):
    return sorted(glob.glob(os.path.join(a.state, "node", "*")) + glob.glob(os.path.join(a.state, "issue", "*")) +
                  glob.glob(os.path.join(a.state, "pr", "*")))


def recorded_urls(a):
    """The URLs recorded as an answer or as feedback in any unit's state folder."""
    urls = set()
    for d in unit_dirs(a):
        urls |= feedback.answer_urls(d)
        for p in [os.path.join(d, "FEEDBACK.md")] + glob.glob(os.path.join(d, "answered", "*-FEEDBACK.md")):
            try:
                with open(p, encoding="utf-8", errors="replace") as f:
                    urls |= {m.group(1) for m in re.finditer(r"^url: (\S+)[ \t]*$", f.read(), re.M)}
            except OSError:
                pass
    return urls


def scope_issues():
    """None with SCHED_SCOPE_ISSUES unset, else the listed issues ([] holds everything)."""
    value = os.environ.get("SCHED_SCOPE_ISSUES")
    if value is None:
        return None
    try:
        import scope   # only with a scope
        return scope.parse_value(value)[0]
    except Exception as e:
        log("cannot read the work scope, everything is held: %s" % e)
        return []


def unit_ok(a, unit):
    issues = scope_issues()
    return issues is None or report.in_scope(a, unit, issues)


def item_ok(a, c):
    """Whether the comment's thread is in the work scope: a listed issue's own thread, not only a node's Build issue."""
    issues = scope_issues()
    if issues is None:
        return True
    try:
        n = int(c["issue"])
        if c.get("where") != "home" or n not in issues:
            return False
        if os.path.isdir(os.path.join(a.state, "issue", str(n))):
            return True
        import scope
        for p in glob.glob(os.path.join(a.state, "node", "*", "issue")):
            node = os.path.basename(os.path.dirname(p))
            if scope.recorded(a.state, "node", node, "issue") == n and \
                    scope.node_home(node, report.clone_of(a), a.state) == (n, True):
                return False
        return True
    except Exception as e:
        log("cannot tell whether %s is in the work scope, it is held: %s" % (c.get("url"), e))
        return False


def pending_items(a):
    """The pending records of the owner's comments in the work scope, not recorded, handled or in flight, oldest first."""
    skip = handled_ids(a) | in_flight(a)
    urls = recorded_urls(a)
    out = []
    for p in glob.glob(os.path.join(pdir(a), "pending", "*.json")):
        c = read_json(p, None)
        try:
            u = c["author"]
            if not (u["login"] == a.owner and u["is_owner"] and not u["is_bot"]):
                continue
            if str(c["id"]) in skip or c["url"] in urls:
                continue
            c["id"], c["issue"], c["body"], c["reply"]   # the fields the run needs
        except (KeyError, TypeError):
            continue
        if item_ok(a, c):
            out.append(c)
    return sorted(out, key=lambda c: c["id"])


def first_line(path, n=200):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for l in f:
                if l.strip():
                    return l.strip()[:n]
    except OSError:
        pass
    return ""


def bot_prs(a):
    """{PR number: branch} of the open bot PRs on node/<ID>-... or spec/... (feedback.py's rule)."""
    out = {}
    try:
        with open(os.path.join(a.state, "open-prs.tsv"), encoding="utf-8") as f:
            for line in f:
                p = line.split()
                if len(p) >= 4 and p[0].isdigit() and p[3] == "true" and feedback.unit_dir(a.state, int(p[0]), p[1]):
                    out[int(p[0])] = p[1]
    except OSError:
        pass
    return out


def pr_unit(branch, n):
    m = re.match(r"node/([A-Z][0-9][0-9])-", branch)
    return m.group(1) if m else "PR #%d" % n


def context(a):
    """The short lines of what is open: questions, bot PRs, units."""
    questions = []
    for u in report.waiting(a.state):
        if not unit_ok(a, u):
            continue
        d = report.tdir(a.state, u)
        try:
            issue = " (issue #%d)" % int(open(os.path.join(d, "issue")).read().split()[0])
        except (OSError, ValueError, IndexError):
            issue = ""
        questions.append("%s%s: %s" % (u, issue, first_line(os.path.join(d, "QUESTION.md"))))
    prs = ["#%d %s (unit %s)" % (n, b, pr_unit(b, n)) for n, b in sorted(bot_prs(a).items()) if unit_ok(a, pr_unit(b, n))]
    units = []
    for u in report.nodes(a.state):
        if not unit_ok(a, u):
            continue
        st = "question open" if u in report.waiting(a.state) else \
            "answered" if report.has(a.state, u, "QUESTION.md") else \
            "feedback pending" if report.has(a.state, u, "FEEDBACK.md") else "idle"
        units.append("%s: %s" % (u, st))
    return questions[:MAX_LIST], prs[:MAX_LIST], units[:MAX_LIST]


def cmd_items(a):
    q, prs, units = context(a)
    print(json.dumps({"items": [{"id": c["id"], "url": c["url"], "issue": c["issue"], "text": c["body"]}
                                for c in pending_items(a)],
                      "questions": q, "prs": prs, "units": units}))
    return 0


# --- the run --------------------------------------------------------------------------------------------------------

def ceiling():
    """PICKUP_CEILING as a fraction: "90%" and "90" (above 1) are percent, "0.9" (up to 1) a fraction; default 90%."""
    raw = os.environ.get("PICKUP_CEILING", "").strip()
    try:
        v = float(raw[:-1] if raw.endswith("%") else raw)
        return v / 100 if raw.endswith("%") or v > 1 else v
    except ValueError:
        return 0.9


def runs_limit():
    try:
        n = int(os.environ.get("PICKUP_RUNS", "").strip())
        return n if n > 0 else 12
    except ValueError:
        return 12


def usage_limit(root, now):
    """(window reset epoch or None, reason or "") from usage.json: a rejecting window or one at the ceiling stops a run.
    A window past its reset counts for nothing; the file's hold and reason (the pace holds) are never read."""
    u = read_json(os.path.join(root, "usage.json"), {})
    ws = u.get("windows") if isinstance(u, dict) else None
    reset, why, top = None, "", ceiling()
    for name, w in (ws.items() if isinstance(ws, dict) else ()):
        try:
            r = float(w["resetsAt"])
        except (KeyError, TypeError, ValueError):
            continue
        if name == "five_hour" and r > now:
            reset = r
        if r <= now:
            continue
        util = w.get("utilization")
        if w.get("status") == "rejected":
            why = why or "the %s window is rejecting requests" % name
        elif isinstance(util, (int, float)) and not isinstance(util, bool) and util >= top:
            why = why or "the %s window is at %d%%, the ceiling is %d%%" % (name, round(util * 100), round(top * 100))
    return reset, why


def start_allowed(a):
    """(True, "") when a run may start now, and then it is counted. Else (False, reason): a window of usage.json rejects
    requests or is at PICKUP_CEILING ("ceiling" / "rejecting"), or PICKUP_RUNS runs started in this five-hour window
    ("budget"). The record is the state root's pickup.json under flock (every loop of the runtime shares it). Sets
    a.say when this refusal is the first of its window: the caller prints one line. Without NOODLEBOT_DATA: no record,
    no ceiling."""
    a.say = False
    data = os.environ.get("NOODLEBOT_DATA", "")
    if not data:
        return True, ""
    root = os.path.join(data, "state")
    now = time.time()
    try:
        os.makedirs(root, exist_ok=True)
        lock = os.open(os.path.join(root, "pickup.json.lock"), os.O_CREAT | os.O_RDWR, 0o644)
    except OSError as e:
        log("no budget record: %s" % e)
        return True, ""
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        path = os.path.join(root, "pickup.json")
        rec = read_json(path, {})
        if not isinstance(rec, dict):
            rec = {}
        reset, why = usage_limit(root, now)
        win = rec.get("window")
        runs = rec.get("runs", [])
        if isinstance(runs, (int, float)) and not isinstance(runs, bool) and isinstance(win, (int, float)):
            runs = [[win - 5 * 3600, win]] * max(0, int(runs))   # the first format: a count, at unknown times, in its window
        runs = [r for r in runs if isinstance(r, list) and len(r) == 2 and all(
            isinstance(x, (int, float)) and not isinstance(x, bool) for x in r)] if isinstance(runs, list) else []
        if reset is not None and win != reset or not isinstance(win, (int, float)) or (reset is None and win <= now):
            win = reset if reset is not None else now + 5 * 3600
            rec["said"] = False
        runs = [r for r in runs if r[0] > now - 5 * 3600]   # the record stays small: older runs are in no window
        n = sum(1 for t, w in runs if w == win or win - 5 * 3600 <= t <= win)
        if why:
            why = ("rejecting: " if "rejecting" in why else "ceiling: ") + why
        elif n >= runs_limit():
            why = "budget: %d runs started in this five-hour window" % n
        if not why:
            runs.append([now, win])
        elif not rec.get("said"):
            rec["said"] = a.say = True
        rec.update(window=win, runs=runs)
        write_json(path, rec)
        return (False, why) if why else (True, "")
    finally:
        os.close(lock)   # releases the flock


def deny(a, items, why):
    """No run: each item gets its pending file's deterministic reply (as a refused one does) and is handled."""
    ctx = None
    for c in items:
        key = str(c["id"])
        try:
            ctx = ctx or Ctx(a)
            report.comment(ctx.a, c["issue"], c["reply"])
        except Exception as e:
            log("the reply to %s was not posted: %s" % (c["url"], e))
            continue
        with open(os.path.join(pdir(a), "handled"), "a", encoding="utf-8") as f:
            f.write(key + "\n")
        try:
            os.remove(os.path.join(pdir(a), "pending", key + ".json"))
        except OSError:
            pass


def new_rundir(a):
    base = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
    for i in range(1000):
        d = os.path.join(pdir(a), base + ("" if i == 0 else "-%d" % i))
        try:
            os.makedirs(d)
            return d
        except FileExistsError:
            continue
    raise OSError("cannot make a run folder")


def prompt_text(a, items):
    with open(os.path.join(HERE, "pickup.md"), encoding="utf-8") as f:
        text = f.read().rstrip("\n") + "\n"
    q, prs, units = context(a)
    for title, lines in (("Open questions", q), ("Open pull requests of the bot", prs), ("Units", units)):
        text += "\n## %s\n\n" % title + ("".join("- %s\n" % l for l in lines) or "(none)\n")
    text += "\n## Items\n"
    for c in items:
        body = c["body"].strip()
        if len(body) > MAX_TEXT:
            body = body[:MAX_TEXT] + " (cut)"
        text += "\n### item %s (on #%s, %s)\n\n%s\n" % (c["id"], c["issue"], c["url"], body)
    return text


def decision_line(c, ent):
    if ent.get("ok"):
        return "%s %s%s" % (c["id"], ent["action"], " " + str(ent["detail"]) if ent.get("detail") else "")
    return "%s refused" % c["id"]


def cmd_run(a):
    for d in run_dirs(a):   # replies that failed earlier are retried first
        st = read_json(os.path.join(d, "state.json"), {})
        if any(not st.get(str(c["id"]), {}).get("done") for c in read_json(os.path.join(d, "items.json"), [])):
            try:
                apply_run(a, d)
            except Exception as e:
                log("retrying %s: %s" % (d, e))
    clean_runs(a)
    items = pending_items(a)[:MAX_ITEMS]
    if not items:
        return 0
    while len(items) > 1 and len(prompt_text(a, items).encode("utf-8")) > MAX_PROMPT:
        items = items[:-1]   # the rest waits for the next run
    ok, why = start_allowed(a)
    if not ok:
        log("no run: %s" % why)
        if a.say:
            print("pickup: no run: %s" % why)
            sys.stdout.flush()
        deny(a, items, why)
        return 0
    rundir = new_rundir(a)
    route = os.path.join(pdir(a), "route.json")   # S32: the loop's pick for a routed run (under a version 2 policy); small-start reads the run's copy
    if os.path.isfile(route):
        shutil.copyfile(route, os.path.join(rundir, "route.json"))
    write_json(os.path.join(rundir, "items.json"), items)
    prompt = os.path.join(rundir, "prompt.md")
    with open(prompt, "w", encoding="utf-8") as f:
        f.write(prompt_text(a, items))
    try:
        with open(os.path.join(rundir, "session.jsonl"), "w") as out, open(os.path.join(rundir, "session.stderr"), "w") as err:
            # its own process group, so a timeout takes the harness's children (the agent CLI) down with it
            proc = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "harness.py"), "small-start", rundir, prompt],
                                    stdin=subprocess.DEVNULL, stdout=out, stderr=err, cwd=rundir, start_new_session=True)
            try:
                rc = proc.wait(timeout=SESSION_TIMEOUT)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except OSError:
                    pass
                proc.wait()
                raise
        if rc:
            log("the run's session exited %d" % rc)
    except (OSError, subprocess.TimeoutExpired) as e:
        log("the run's session failed: %s" % e)
    rc, state = apply_run(a, rundir)
    cost = next((e.get("cost") for e in reversed(events_of(rundir)) if e.get("type") == "result" and
                 isinstance(e.get("cost"), (int, float))), None)
    print("pickup run %s: items [%s]; decisions [%s]; cost $%s" % (
        os.path.basename(rundir), " ".join(c["url"] for c in items),
        "; ".join(decision_line(c, state.get(str(c["id"]), {})) for c in items), "%.4f" % cost if cost is not None else "0"))
    sys.stdout.flush()
    return rc


# --- the decisions --------------------------------------------------------------------------------------------------

def events_of(rundir):
    try:
        return harness.events(rundir, write=False)
    except Exception as e:
        log("cannot read the events of %s: %s" % (rundir, e))
        return []


def decisions(rundir, items):
    """({str(item id): decision}, None) or (None, why every decision is refused)."""
    evs = events_of(rundir)
    if any(e.get("type") == "tool" for e in evs):
        return None, "the run used a tool"
    text = next((e.get("text") for e in reversed(evs) if e.get("type") == "result"), None)
    if not isinstance(text, str) or not text.strip():
        return None, "the run gave no output"
    text = text.strip()
    m = re.match(r"^```(?:json)?[ \t]*\n(.*)\n```$", text, re.S)
    try:
        lst = json.loads(m.group(1) if m else text)
    except ValueError:
        return None, "the output is not JSON"
    if not isinstance(lst, list) or not all(isinstance(d, dict) for d in lst):
        return None, "the output is not a list of decisions"
    byref = {}
    for c in items:
        byref[str(c["id"])] = byref[c["url"]] = str(c["id"])
    out = {}
    for d in lst:
        ref = d.get("item")
        key = byref.get(str(ref) if isinstance(ref, (int, str)) and not isinstance(ref, bool) else None)
        if key is None:
            return None, "a decision names an item that is not in the run"
        if key in out:
            return None, "two decisions for one item"
        out[key] = d
    if any(str(c["id"]) not in out for c in items):
        return None, "an item has no decision"
    return out, None


class Ctx:
    """What report.py's record_answer and comment need (the namespace its main() builds), built when first needed."""

    def __init__(self, args):
        self.a = a = argparse.Namespace(
            repo=args.repo, state=args.state, worktrees=args.worktrees, owner=args.owner, clone=args.clone,
            version=args.version, signature=args.signature, site="", answered=False, pickup=False, first_run=False,
            pulls=[], pulls_ok=True)

        class Errors(list):
            def append(self, e):
                log("report: %s" % e)
                super().append(e)

        a.errors = Errors()
        path = os.path.join(args.state, "report.json")
        self.rs = a.rs = read_json(path, {})

        def save():
            write_json(path, self.rs)

        a.save = save
        report.forge = forge
        a.forge = forge.open(args.repo)


def check(a, d, c):
    """None when the decision d is acceptable, else the reason it is refused."""
    act = d.get("action")
    if act not in ACTIONS:
        return "the action %r is not one of %s" % (act if isinstance(act, (str, int)) else "?", ", ".join(ACTIONS))
    if act == "answer":
        unit = d.get("unit")
        if isinstance(unit, str) and c["url"] in feedback.answer_urls(report.tdir(a.state, unit.strip())):
            return None   # already recorded (a replay)
        if not isinstance(unit, str) or unit.strip() not in report.waiting(a.state):
            return "%s has no open question" % (unit.strip() if isinstance(unit, str) and unit.strip() else "no unit")
        if not unit_ok(a, unit.strip()):
            return "%s is out of the work scope" % unit.strip()
    elif act == "feedback":
        pr = d.get("pr")
        if isinstance(pr, str) and pr.strip().isdigit():
            pr = int(pr)
        if not isinstance(pr, int) or isinstance(pr, bool) or pr not in bot_prs(a):
            return "PR %s is not an open bot PR" % (pr if isinstance(pr, (int, str)) else "?")
        if not unit_ok(a, pr_unit(bot_prs(a)[pr], pr)):
            return "PR #%d is out of the work scope" % pr
    elif act == "request":
        if not isinstance(d.get("title"), str) or not d["title"].strip():
            return "a request needs a title"
    return None


def found_issue(a, url):
    """The number of an issue whose body links the comment url (a request opened before a crash), or None."""
    try:
        for i in a.forge.issue_list(label="", state="all"):
            if re.search(re.escape(url) + r"(?!\d)", i.get("body") or ""):
                return i["number"]
    except Exception as e:
        log("cannot look for an earlier issue: %s" % e)
    return None


def perform(ctx, args, rundir, c, ent):
    """Carry out the accepted decision of ent (steps are recorded in ent, so a retry repeats none) and set ent["reply"]."""
    a, url = ctx.a, c["url"]
    act = ent["action"]
    if act == "answer":
        unit = ent["unit"]
        if not ent.get("recorded"):
            if url in feedback.answer_urls(report.tdir(a.state, unit)):   # recorded before (a crash, a replay): not again
                try:
                    what = None if unit.startswith("PR #") else report.start_clause(a, unit, answered=True)
                except Exception:
                    what = None
            elif unit not in report.waiting(a.state):
                raise Permanent("%s has no open question any more" % unit)
            else:
                what = report.record_answer(a, ctx.rs, unit, {"id": c["id"], "url": url, "created_at": c["created_at"]}, c["body"])
                try:
                    open(os.path.join(pdir(args), "answered"), "w").close()   # the loop ticks again at once
                except OSError:
                    pass
            ent["recorded"] = True
            ent["reply"] = "Recorded as %s's ANSWER.md from this comment (%s); %s." % (
                unit, url, what or "its session starts at its turn")
            yield
        if not ent.get("reacted"):
            a.forge.issue_react(comment=int(c["id"]))
            ent["reacted"] = True
    elif act == "feedback":
        if not ent.get("handed"):
            item = os.path.join(rundir, "item-%s.json" % c["id"])
            write_json(item, {"id": c["id"], "url": url, "author": c["author"]["login"], "time": c["created_at"],
                              "body": c["body"]})
            rc = feedback.add(args.state, os.path.join(args.state, "open-prs.tsv"), ent["pr"], item)
            if rc == 3:
                raise Busy("a session of %s runs" % ent["unit"])
            if rc != 0:
                raise Permanent("feedback.py add refused PR #%d" % ent["pr"])
            ent["handed"] = True
            try:
                clause = report.start_clause(a, ent["unit"], answered=True)
            except Exception:
                clause = "its session starts at its turn"
            ent["reply"] = "Handed to %s as feedback on PR #%d (%s); %s." % (ent["unit"], ent["pr"], url, clause)
    elif act == "request":
        if not ent.get("issue") and ent.get("issuing"):   # a crash between the create and its record: look before creating again
            ent["issue"] = found_issue(a, url)
            if ent["issue"]:
                ent["reply"] = ("Opened #%d for this request (%s). It has no label: it waits until you add the `noodlebot` "
                                "label to hand it to the bot." % (ent["issue"], url))
        if not ent.get("issue"):
            ent["issuing"] = True
            yield   # the mark is recorded before the create
            quote = "\n".join("> " + l for l in c["body"].strip()[:4000].splitlines())
            body = report.signed(a, "Written from the owner's comment %s:\n\n%s" % (url, quote))
            ent["issue"] = a.forge.issue_create(title=ent["title"], body=body)["number"]
            ent["reply"] = ("Opened #%d for this request (%s). It has no label: it waits until you add the `noodlebot` "
                            "label to hand it to the bot." % (ent["issue"], url))
    else:
        ent["reply"] = "Noted (%s); nothing was changed." % url


def refuse(a, c, ent, why):
    ent.update(ok=False, reply=c["reply"], why=why)
    log("refused %s: %s" % (c["url"], why))


def apply_run(a, rundir):
    """Carry out the run's decisions and post the replies; returns (exit code, state). Exit 1: a reply or step failed."""
    items = read_json(os.path.join(rundir, "items.json"), [])
    statep = os.path.join(rundir, "state.json")
    state = read_json(statep, {})
    todo = [c for c in items if not state.get(str(c["id"]), {}).get("done")]
    if not todo:
        return 0, state
    ctx = None
    plan, whole = None, None
    got = False
    rc = 0
    done = handled_ids(a)
    for c in todo:
        key = str(c["id"])
        if not state.get(key) and not item_ok(a, c):
            continue   # the scope changed since the run: not decided on, not replied to
        ent = state.setdefault(key, {})
        if key in done and not ent.get("action") and "reply" not in ent:   # handled before: a replay does nothing
            ent["done"] = True
            write_json(statep, state)
            continue
        try:
            ctx = ctx or Ctx(a)
            if "reply" not in ent and "action" not in ent:   # not decided yet
                if not got:
                    plan, whole = decisions(rundir, items)
                    got = True
                if plan is None:
                    refuse(a, c, ent, whole)
                else:
                    d = plan[key]
                    why = check(a, d, c)
                    if why:
                        refuse(a, c, ent, why)
                    else:
                        act = d["action"]
                        ent.update(ok=True, action=act)
                        if act == "answer":
                            ent.update(unit=d["unit"].strip(), detail=d["unit"].strip())
                        elif act == "feedback":
                            pr = int(d["pr"])
                            ent.update(pr=pr, unit=pr_unit(bot_prs(a)[pr], pr), detail="PR #%d" % pr)
                        elif act == "request":
                            t = d["title"].strip().splitlines()[0][:120]
                            ent.update(title=t, detail=t)
                write_json(statep, state)
            if ent.get("ok"):
                for _ in perform(ctx, a, rundir, c, ent):
                    write_json(statep, state)   # a step is recorded before the next
                write_json(statep, state)
        except Busy as e:
            log("%s waits: %s" % (c["url"], e))
            rc = 1
            write_json(statep, state)
            continue
        except Permanent as e:
            refuse(a, c, ent, str(e))
            write_json(statep, state)
        except Exception as e:
            log("%s: %s" % (c["url"], e))
            rc = 1
            write_json(statep, state)
            if not ent.get("reply"):
                continue
        if not ent.get("replied"):
            try:
                report.comment(ctx.a, c["issue"], ent["reply"])
                ent["replied"] = True
                write_json(statep, state)
            except Exception as e:
                log("the reply to %s was not posted: %s" % (c["url"], e))
                rc = 1
                continue
        if ent.get("ok") and ent["action"] == "answer" and not ent.get("reacted"):
            rc = 1
            continue
        if key not in done:
            with open(os.path.join(pdir(a), "handled"), "a", encoding="utf-8") as f:
                f.write(key + "\n")
        ent["done"] = True
        write_json(statep, state)
        try:
            os.remove(os.path.join(pdir(a), "pending", key + ".json"))
        except OSError:
            pass
    return rc, state


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True)
    ap.add_argument("--state", required=True)
    ap.add_argument("--owner", required=True)
    ap.add_argument("--clone", default="")
    ap.add_argument("--worktrees", default="")
    ap.add_argument("--version", default="")
    ap.add_argument("--signature", default="")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("items")
    sub.add_parser("run")
    sp = sub.add_parser("apply")
    sp.add_argument("--run", required=True)
    a = ap.parse_args()
    if a.cmd == "items":
        return cmd_items(a)
    if a.cmd == "run":
        return cmd_run(a)
    if not os.path.isfile(os.path.join(a.run, "items.json")):
        log("no run at %s" % a.run)
        return 2
    return apply_run(a, a.run)[0]


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:   # one line for the loop's log
        log(str(e))
        sys.exit(1)
