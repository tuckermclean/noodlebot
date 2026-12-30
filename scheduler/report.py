#!/usr/bin/env python3
"""Mirror one repository's scheduler state to a GitHub status issue, and take the owner's answers from it.

  report.py --repo OWNER/NAME --state DIR [--worktrees DIR] [--clone DIR] [--owner LOGIN] [--site URL] [--pickup]
  report.py --repo OWNER/NAME --state DIR --stale SECONDS    (loops.sh watch: one comment on the open log issue that the
                                                             loop's heartbeat is that old; nothing else, report.json untouched)

Run by loop.sh after each tick; exits 3 when it wrote an ANSWER.md; PyYAML is used when present (the graph is optional), all forge access through forge.py (the token script, or a GH_TOKEN in the environment).
Each run:
  1. finds today's log issue, "noodlebot log <local date>" labelled `noodlebot-status` (creating the label and
     issue, linking the previous day's, if there is none, e.g. after the owner closed it), and remembers it in
     DIR/report.json ("log"); when it is opened, its first comment is the morning overview (the previous day's
     summary, on a Monday the models and attempts of the last 7 days, what waits on the owner, the nodes ready next),
     posted once before any event;
     at the first run on a later date it posts one summary of the day (PRs merged and opened, units that wrote FAILED,
     the cost of the sessions that ended) on the old issue, closes it, opens the new one, links them both ways and
     tries to pin the new and unpin the old, each step recorded in report.json ("roll", "pins") and done once; an
     open `noodlebot-status` issue that is not a log issue (the old sticky one) is closed with one comment linking
     the log issue, and the owner's prefixed answers on it, or on an earlier log issue ("old_logs"), count while the
     question they name was posted there ("qissue") and is open;
  2. turns each new comment by the owner on that issue into ANSWER.md for the unit waiting on a
     question (the only one waiting, or the one named first: "B03: ..."), and replies; likewise each new
     owner comment on a unit's home issue, posted after the unit's question comment (no ID needed when one
     question is open there; it gets a +1 and the answer-received milestone, no reply). It replies only when no
     question is open there, or several are and the comment starts with none of their IDs. A question answered
     on one issue is not answered again from the other;
  3. posts new status.log events (starts, ends, releases, merges, FAILED, the disk hold's engaging and releasing,
     the housekeeping: lines) as one comment, one line each (an ended session's line with its total cost; no closing
     summary);
  4. posts each new unanswered QUESTION.md once (a node-PR update's, from a PR folder with a `node` file, only on
     its node's home issue, created like the node's own when it has none, as the milestone "PR #N asks"; the update
     has no issue of its own and its answer, taken like a unit's, needs the prefix `PR #N:` when the node or another
     update waits on the same issue): a short `## <ID> asks` pointer on the status issue (its
     Waiting on you item links the question's comment on the unit's issue), and
     the whole QUESTION.md as a milestone on the unit's home issue; a spec-PR feedback session's QUESTION.md (pr/<N>/ with
     a FEEDBACK.md) the same, its home being issue N for a PR on `spec/triage-<N>-*` and the PR itself otherwise (the
     branch from open-prs.tsv, or FEEDBACK.md's `Branch:` line), and the owner's comment there after it becomes
     pr/<N>/ANSWER.md; a spec-PR update session's QUESTION.md (no FEEDBACK.md, no `node` file) is not posted;
  5. posts milestones on each unit's home issue, each once, each starting with a `**Stage:**` line: a start
     or resume (with its start count, read from new status.log lines), the question, answer received, FAILED.
     The home issue of a triage of N is N; of a node, the first issue on the **Resolves:** line of its spec
     (nodes/<ID>-*.md on origin/main of --clone; default <data>/repos/<basename of --worktrees>) with the
     others linked in its first milestone, or, with no Resolves line, a new "Build <ID> <name>" issue labelled
     `noodlebot-unit`. It is recorded in the unit's state folder (node/<ID>/issue, issue/<N>/issue). The adoption units
     (state/adopt/<key>, task "adopt/<key>") share one "Adopt <name>" issue (<name> the repository's name), labelled
     `noodlebot-unit`, created for the first of them and recorded in each unit's `issue` file and in report.json
     ("adopt_issue"); it gets their starts, questions (an owner reply after the open unit's question is that unit's
     ANSWER.md), spec PRs and FAILED, and is closed with one comment naming the PR once the plan unit's PR
     (spec/adopt-plan, its WAITING-PR) is merged (a new question reopens it). What was
     posted per unit is in report.json, so a failed post is retried on the next run and nothing is posted twice;
     the first run after this was added posts nothing for events, questions or FAILED from before;
     An issue the owner labelled (issues.json, written by the loop each tick, also while the throttle holds) with no triage
     started or done (status.log) gets one "queued for triage" milestone (recorded in report.json "queued"), and a node whose
     WAITING-PR is in merged-prs.txt (no longer in "Waiting on you") one "spec PR #N merged; <clause>" milestone on its home
     issue. The clause says when the unit starts, from usage.json (the throttle's hold and reason) and disk.json (the
     disk hold and its reason), the repository's waiting.json and `turn.py place` (units ahead in the start queue; which
     triage or update a queued triage waits behind);
     when turn.py place fails it is "it starts at its turn", with one line on stderr per run;
  6. posts PR milestones on a node's home issue, each once: the PR opened, the CI result per head commit (once all
     its check runs completed), each `Fresh review (<verdict>)` PR comment's verdict, merged or closed without
     merging (from the loop's merged-prs.tsv / closed-prs.tsv), a triage ended done (with its spec PR);
     it also keeps, for each open node PR (branch node/<ID>-*), a merge record in report.json ("merge", by PR number: "head",
     "review_head" and "verdict" of its last `Fresh review (<verdict>) at <sha>` comment, the sha of its first line, null when
     none, and "id", that comment's id (an older comment read again after an edit does not replace it), and "ci", passed / failed / pending / none, on the head), kept while no new review is read, the CI result taken
     again for a new head and while it is not passed; a PR with no record has its comments read in full, one whose
     comments could not be read this run is not ready (that run only);
     then closes the home issue, the Build issue and the Resolves issues of merged nodes (one comment naming the PR)
     once every node resolving the issue is merged and none of its units holds it (open or unreleased question,
     follow-up); a new QUESTION.md of a unit whose home issue is closed reopens that issue. Issues of triages are
     never closed. Merged nodes and PRs from before this bookkeeping are only recorded, never commented on or closed
     (recorded at the first run whose merged-prs.tsv / closed-prs.tsv are readable; until then none of it is posted);
  7. rewrites the issue body: usage and throttle, the Disk line when disk.json exists (M06: the free space, the size, the
     path, the disk hold and its reason; from housekeeping.json the last complete housekeeping run and the last run that
     removed something when it is newer), what waits on the owner (each item linking the unit's issue),
     a node's open PR with no session in node/<ID> or pr/<N>, no FAILED and no QUESTION.md in node/<ID> is "ready to merge" when pr/<N>
     has no FAILED and no QUESTION.md, `mergeable` in open-prs.tsv is not CONFLICTING, the head is the one the last review names, it approves
     and CI on the head passed (the forge "has not said whether it merges cleanly" when mergeable is not MERGEABLE/CONFLICTING),
     else "still being worked on" with each reason (its run failed, question, conflict, head without a final review, verdict, CI);
     each open PR's review state from the local review records only (state/review/<N>/<head>/record.json and the S17
     candidate snapshot state/review/<N>/candidate or state/review/candidate.<N> at the PR's current head: `reviewed at
     <sha>: approved` or `changes requested` (the recorded verdict for a COMMENT), or `waiting for a review[ of its new
     head]` with the reason settling, CI running, session live, queued, draft PR, outside author or bot login unknown;
     queued only for in-scope heads, as is `state/review.log`'s applicable notice or `Reviewer: paused` for review.stop, and
     the reviewer's items under "Waiting on you": a frozen-line or owner-decision COMMENT or no-verdict note at the current
     head, or G13's feedback/<N>.held rounds cap at it, whatever the notice; report.json "review" holds each open PR's state, with no new forge calls);
     every running session and its latest narration, the deployed commit (HEAD of the live checkout, or of
     $NOODLEBOT_LIVE). Body edits do not notify; comments do. ($NOODLEBOT_NOW, an ISO local datetime, replaces
     the clock; for tests.)
With --site (the status site's https address) the texts it writes itself link to the site: a node mention (the ID of a
node of the repository's graph, a whole word outside a code span, a link or a URL) becomes a link to the node's view, the
log issue's body has a status-site line, and the units' home issues link their node's (or the triage's) view. Text copied
from a session (a QUESTION.md, its narration) is posted as it is. Without --site every text is as it was.
With --pickup (the pickup step is on, S09) the owner comments it cannot place are not answered "Not recorded as an answer": on a
home issue one with no question waiting there, or several waiting and no matching prefix; on the log issue an unprefixed one
with no node or several waiting. Each is written to DIR/pickup/pending/<comment id>.json (id, url, issue, where "home" | "log",
created_at, author, body, and the unsigned reply it would have posted) for pickup.py, which decides what it is and replies.
Every other reply is as without the flag, and without it no pickup folder is written.
With a work scope (S20: DIR/scope, written by the loop; "scope <n> ..." or "hold") the Usage section names it, a unit it holds
(scope.py's mapping) has "waits for the work scope" as its start clause, and an answered one is not under "Waiting on you".
On the first run it does not replay old comments or events. Any failure (a failed milestone post included,
after the other work is done) exits non-zero; the loop logs it and carries on, and the next run picks up
where this one stopped.
"""
import argparse, hashlib, json, math, os, re, stat, subprocess, sys, time
from datetime import datetime, timedelta, timezone

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import harness   # the one interface to the agent harness (S08)
forge = None   # the one interface to the code forge (G04): imported by main() once it needs the forge (--clause does not)

LABEL = "noodlebot-status"
EVENT = re.compile(r"started |ended |done |released |merged |wrote FAILED|stopped session |found ~/STOP|throttle |usage limit|"
                   r"disk hold (?:engaged|released)|^housekeeping: ")
NODE = re.compile(r"^[A-Z][0-9][0-9]$")
UNIT_LABEL = "noodlebot-unit"
MAX_COMMENT = 60000


def now():
    """The local time now; $NOODLEBOT_NOW (an ISO local datetime) replaces the clock, for tests."""
    v = os.environ.get("NOODLEBOT_NOW")
    if v:
        try:
            return datetime.fromisoformat(v).astimezone()
        except ValueError:
            pass
    return datetime.now().astimezone()


def local(ts=None):
    d = datetime.fromtimestamp(ts).astimezone() if ts is not None else now()
    return d.strftime("%Y-%m-%d %H:%M %Z")


def local_date(stamp):
    """'2026-03-09T22:00:00Z' (a status.log stamp) -> the local date '2026-03-09', or None."""
    try:
        return datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).astimezone().strftime("%Y-%m-%d")
    except ValueError:
        return None


def tail_lines(path, nbytes):
    try:
        with open(path, "rb") as f:
            f.seek(0, 2)
            size = f.tell()
            f.seek(max(0, size - nbytes))
            data = f.read().decode("utf-8", "replace")
    except OSError:
        return []
    lines = data.splitlines()
    return lines[1:] if size > nbytes else lines


def site_base(a):
    return (getattr(a, "site", "") or "").rstrip("/")


def node_link(a, node):
    return "%s/#/repo/%s?node=%s" % (site_base(a), a.repo, node)


def activity_link(a):
    return "%s/#/activity?repo=%s" % (site_base(a), a.repo)


_LINK_PATS = {}  # state dir -> the compiled mention pattern (graph.yaml is read once per run)


def link_nodes(a, text):
    """text with each node mention linked to the node's view (with --site; else text as it is). A mention is the ID of a node
    of the graph as a whole word, not inside a code span, a Markdown link, a URL, a path or a branch name."""
    if not site_base(a):
        return text
    if a.state not in _LINK_PATS:
        ids = sorted({n["id"] for n in graph_nodes(a.state)}, key=lambda i: (-len(i), i))
        _LINK_PATS[a.state] = re.compile(
            r"`[^`\n]*`|\[[^\]]*\]\([^)]*\)|https?://\S+|(?<![A-Za-z0-9_/])(?<![A-Za-z0-9_]-)(%s)(?![A-Za-z0-9_/-])" %
            "|".join(re.escape(i) for i in ids)) if ids else None
    pat = _LINK_PATS[a.state]
    if not pat:
        return text
    return pat.sub(lambda m: "[%s](%s)" % (m.group(1), node_link(a, m.group(1))) if m.group(1) else m.group(0), text)


def site_line(a, node):
    """'On the status site: [ID name](link)' for a node unit; the activity view for a triage."""
    if node.startswith("#"):
        return "On the status site: [triage issues of %s](%s)" % (a.repo, activity_link(a))
    name = spec_info(a, node)[0]
    return "On the status site: [%s](%s)" % (node + (" " + name if name else ""), node_link(a, node))


def event_text(line):
    """'2026-11-08T19:04:42Z open=[..] merged-prs=[..]; session B03 ended' -> ('19:04Z', 'session B03 ended')."""
    stamp, _, rest = line.partition(" ")
    if rest.startswith("housekeeping: "):  # the loop writes it with no prefix, and its own "; " (M06)
        return stamp, rest
    what = rest.split("; ", 1)[1] if "; " in rest else rest
    return stamp, what


def nodes(state):
    """The tasks with a state directory: nodes ("B03", node/B03) and triaged issues ("#46", issue/46), spec-PR updates ("PR #12", pr/12)
    and adoption units ("adopt/wrap", adopt/wrap)."""
    out = []
    for kind, pat, fmt in (("node", NODE, "%s"), ("issue", re.compile(r"^\d+$"), "#%s"),
                         ("pr", re.compile(r"^\d+$"), "PR #%s"), ("adopt", re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$"), "adopt/%s")):
        d = os.path.join(state, kind)
        if os.path.isdir(d):
            out += [fmt % n for n in sorted(os.listdir(d)) if pat.match(n) and os.path.isdir(os.path.join(d, n))]
    return out


def pr_feedback(state, task):
    """A spec-PR feedback unit: "PR #N" whose state folder holds a FEEDBACK.md (an update's has none)."""
    return task.startswith("PR #") and has(state, task, "FEEDBACK.md")


def pr_home(state, task):
    """The home issue number of a spec-PR feedback unit: issue N for a PR on spec/triage-<N>-*, else the PR itself."""
    m = re.match(r"spec/triage-(\d+)-", pr_branch(state, task))
    return int(m.group(1) if m else task[4:])


def pr_branch(state, task):
    """The branch of a "PR #N" unit: open-prs.tsv column 2, else FEEDBACK.md's `Branch:` line, else empty."""
    branch = ""
    for f in (l.split() for l in read_lines(os.path.join(state, "open-prs.tsv"))):
        if len(f) > 1 and f[0] == task[4:]:
            branch = f[1]
    if not branch:
        for l in read_lines(os.path.join(tdir(state, task), "FEEDBACK.md")):
            if l.startswith("Branch:"):
                branch = l.split(":", 1)[1].strip()
                break
    return branch


def pr_node(state, task):
    """The node ID of a node-PR update ("PR #N" whose folder holds a `node` file), else None (a spec-PR update)."""
    if not task.startswith("PR #"):
        return None
    try:
        v = open(os.path.join(tdir(state, task), "node")).read().split()[0]
    except (OSError, IndexError):
        return None
    return v if NODE.match(v) else None


def tdir(state, task):
    if task.startswith("adopt/"):
        return os.path.join(state, task)
    if task.startswith("PR #"):
        return os.path.join(state, "pr", task[4:])
    return os.path.join(state, "issue", task[1:]) if task.startswith("#") else os.path.join(state, "node", task)


def has(state, task, name):
    return os.path.exists(os.path.join(tdir(state, task), name))


def read_lines(path):
    try:
        with open(path, errors="replace") as f:
            return [l.strip() for l in f if l.strip()]
    except OSError:
        return []


def merged_ids(state, graph=()):
    """Node IDs whose PR is merged: from merged-prs.tsv's branches, and the squash subjects in subjects.txt."""
    out = set()
    for l in read_lines(os.path.join(state, "merged-prs.tsv")):
        m = re.match(r"\S+ node/([A-Z][0-9][0-9])-", l)
        if m:
            out.add(m.group(1))
    subjects = read_lines(os.path.join(state, "subjects.txt"))
    for n in graph:
        if any(s.startswith("%s %s:" % (n["id"], n["name"])) for s in subjects):
            out.add(n["id"])
    return out


def is_merged(state, n):
    try:
        return n in merged_ids(state, graph_nodes(state))
    except Exception:
        return False


def done_ids(state, graph=()):
    """Node IDs done for the start clause: PR merged (merged_ids), or declared imported or pinned in the graph's status."""
    return merged_ids(state, graph) | {n["id"] for n in graph if n.get("status") in ("imported", "pinned")}


def graph_nodes(state):
    try:
        import yaml
        with open(os.path.join(state, "graph.yaml"), encoding="utf-8") as fh:
            ns = yaml.safe_load(fh)["nodes"]
        return [n for n in ns if isinstance(n, dict) and isinstance(n.get("id"), str) and isinstance(n.get("name"), str)]
    except Exception:
        return []


def start_info(state, node):
    """What the scheduler will do with an answered node: ("ready", merged) when ready.py, run on the state
    folder's latest inputs, names it; ("wait", why) when it does not; None when that cannot be told."""
    try:
        import yaml
        graph = yaml.safe_load(open(os.path.join(state, "graph.yaml"), encoding="utf-8"))["nodes"]
        cmd = [sys.executable, "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)), "ready.py"),
               "--graph", os.path.join(state, "graph.yaml"), "--markers", os.path.join(state, "node"), "--all",
               "--merged-prs", os.path.join(state, "merged-prs.txt")]
        if os.path.exists(os.path.join(state, "subjects.txt")):
            cmd += ["--subjects", os.path.join(state, "subjects.txt")]
        for i in sorted(merged_ids(state)):
            cmd += ["--merged", i]
        merged = done_ids(state, graph)
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        if r.returncode != 0:
            return None
        for l in r.stdout.splitlines():
            w = l.split()
            if w and w[0] == node:
                return "ready", len(w) > 2 and w[2] == "followup"
        entry = next((n for n in graph if n["id"] == node), None)
        if entry is None:
            return "wait", "%s is not in the graph" % node
        d = tdir(state, node)
        if has(state, node, "FAILED"):
            return "wait", "it is held by FAILED: %s" % (next(iter(read_lines(os.path.join(d, "FAILED"))), "no reason given"))
        if has(state, node, "WAITING-PR"):
            pr = open(os.path.join(d, "WAITING-PR")).read().strip()
            if pr not in read_lines(os.path.join(state, "merged-prs.txt")):
                return "wait", "it waits for you to merge spec PR #%s" % pr
        deps = [x for x in entry.get("deps") or [] if x not in merged]
        if node not in merged and deps:
            return "wait", "it waits for unmerged deps: %s" % ", ".join(deps)
        return "wait", "the scheduler does not start it yet"
    except Exception as e:
        if os.path.exists(os.path.join(state, "graph.yaml")):
            print("report.py: cannot tell when %s starts: %s" % (node, e), file=sys.stderr)
        return None


def throttle(state):
    """(holding, reason) from usage.py's file in the parent of the state folder; (False, "") when it cannot be read."""
    try:
        u = json.load(open(os.path.join(os.path.dirname(state), "usage.json")))
        return bool(u.get("hold")), str(u.get("reason") or "no reason given")
    except (OSError, ValueError, AttributeError):
        return False, ""


def disk_hold(state):
    """(holding, reason) from disk.py's disk.json beside usage.json (M06); (False, "") when it cannot be read."""
    try:
        d = json.load(open(os.path.join(os.path.dirname(state), "disk.json")))
        return bool(d.get("hold")), str(d.get("reason") or "no reason given")
    except (OSError, ValueError, AttributeError):
        return False, ""


def place(a, key, kind=None):
    """The number of units ahead of key in the start queue (turn.py place; with kind, as if key joined the queue as a unit
    of that kind), or None for "not waiting"; raises ValueError when turn.py cannot tell (logged once per run, one line)."""
    if getattr(a, "place_logged", False):  # it failed once in this run: not asked again
        raise ValueError("turn.py place failed earlier in this run")
    root = os.path.dirname(os.path.dirname(os.path.abspath(a.state)))
    cmd = [sys.executable, "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)), "turn.py"), "place", key,
           "--root", root, "--repo", os.path.basename(os.path.abspath(a.state))]
    if kind:
        cmd += ["--kind", kind]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = r.stdout.strip()
        if r.returncode != 0:
            raise ValueError("exit %d: %s" % (r.returncode, (r.stderr.strip() or out)[:200]))
        if out == "not waiting":
            return None
        m = re.match(r"(\d+) ahead, waited ", out)
        if not m:
            raise ValueError("unparseable output: %s" % out[:100])
        return int(m.group(1))
    except (OSError, subprocess.TimeoutExpired, ValueError) as e:
        a.place_logged = True
        print("report.py: turn.py place %s failed, no timing is promised: %s" % (key, e), file=sys.stderr)
        raise ValueError(str(e))


def behind(a, key=None, running=True, listed=True):
    """What a triage that is not in the start queue waits behind: the triage or update of the repository that runs (other
    than key; running), else the first that waits in waiting.json (listed), as its text, or None."""
    run = [t for t, _, _ in sessions(a.state) if t != key and (t.startswith("#") or (t.startswith("PR #") and not pr_node(a.state, t)))]
    wait = []
    try:
        for u in json.load(open(os.path.join(a.state, "waiting.json"))).get("units") or []:
            k = u.get("key") if isinstance(u, dict) else None
            if isinstance(k, str) and re.match(r"^(#\d+|PR#\d+)$", k) and k != key:
                wait.append(k.replace("PR#", "PR #"))
    except (OSError, ValueError, AttributeError):
        pass
    for t in (run if running else []) + (wait if listed else []):
        return "the %s of %s" % ("triage" if t.startswith("#") else "update", t)
    return None


def recorded_scope(state):
    """The work scope the loop recorded in DIR/scope (S20): None with no file, else the listed issues ([] holds every start)."""
    try:
        with open(os.path.join(state, "scope"), errors="replace") as f:
            words = f.readline().split()
    except FileNotFoundError:
        return None
    except OSError as e:
        print("report.py: cannot read the work scope, every start is held: %s" % e, file=sys.stderr)
        return []
    return [int(w) for w in words[1:] if re.fullmatch(r"[0-9]+", w)] if words[:1] == ["scope"] else []


def clone_of(a):
    """--clone, else <root>/repos/<name> beside the state folder <root>/state/<name>."""
    st = os.path.abspath(a.state)
    return getattr(a, "clone", "") or os.path.join(os.path.dirname(os.path.dirname(st)), "repos", os.path.basename(st))


def in_scope(a, task, issues):
    """Whether the unit task is in the work scope of these issues (scope.py's mapping); one that cannot be told is not."""
    if not issues:
        return False
    try:
        import scope   # only with a scope
        kw = {}
        if task.startswith("#"):
            kind, kw = "triage", {"issue": int(task[1:])}
        elif task.startswith("adopt/"):
            kind = "adopt"
        elif task.startswith("PR #") and pr_node(a.state, task):
            kind, kw = "node-pr", {"node": pr_node(a.state, task)}
        elif task.startswith("PR #"):
            kind, kw = "feedback" if pr_feedback(a.state, task) else "spec-pr", {"branch": pr_branch(a.state, task), "pr": int(task[4:])}
        else:
            kind, kw = "node", {"node": task}
        return scope.decide(issues, kind, clone_of(a), a.state, **kw)
    except Exception as e:
        print("report.py: cannot tell whether %s is in the work scope, it is held: %s" % (task, e), file=sys.stderr)
        return False


def scope_held(a, task):
    issues = recorded_scope(a.state)
    return issues is not None and not in_scope(a, task, issues)


def auth_hold(state, n):
    """Whether the loop holds profile n for an auth error (S19-AC-14, Change 4): its record <root>/state/auth-hold/<n> stands. The loop
    writes the record with the credential file's mtime and ends it once that changes (auth_held, which report() runs for each profile of
    the order before report.py reads the holds). So the record's existence is the hold; the credential path is neither read nor printed."""
    return re.match(r"[A-Za-z0-9][A-Za-z0-9._-]*$", n) is not None and os.path.exists(os.path.join(os.path.dirname(state), "auth-hold", n))


def no_profile(state):
    """The refusal reasons of the profiles the loop selects from, as "a: auth hold; b: balance hold; ...", when every one of them refuses
    a start now (S19-AC-6); else None. Those profiles are the loop's order, state/profile-order (one line, the comma list, written by
    the loop at its start and removed with no order): no file, or no profile in it, is None, and so is a listed profile that neither the
    record refuses nor an auth hold holds. The reasons are the record's (profile_list), never a reading by capacity.py; an auth hold
    (auth_hold) is one more reason."""
    try:
        with open(os.path.join(state, "profile-order"), errors="replace") as f:
            order = [n for n in f.readline().strip().split(",") if n]
    except FileNotFoundError:
        return None
    except OSError as e:
        print("report.py: cannot read the profile order, no inference profile clause: %s" % e, file=sys.stderr)
        return None
    reasons = {n: why for n, _, why in profile_list(state, now().timestamp())}
    refused = {n: list(reasons.get(n) or []) + (["auth hold"] if auth_hold(state, n) else []) for n in order}
    if not order or any(not refused[n] for n in order):
        return None
    return "; ".join("%s: %s" % (n, "; ".join(refused[n])) for n in order)


def start_clause(a, key, node=None, queued=False, answered=False):
    """When the unit starts, from usage.json (the throttle) and disk.json (the disk hold), the repository's waiting.json
    and turn.py place: what it waits for, never a promise it cannot keep. node: an ID whose start ready.py must name;
    queued: a triage waiting for its start; answered: the unit's answer was just recorded (a node, or a triage #N). A unit
    the work scope holds waits for that; a unit that every profile the loop selects from refuses waits for an inference
    profile (S19), checked before the answered return."""
    if scope_held(a, key):
        return "waits for the work scope"
    waits = no_profile(a.state)  # S19-AC-6: every profile of the loop's order refuses a start: the unit waits for an inference profile
    if waits:
        return "waits for an inference profile: " + waits
    if key.startswith("adopt/"):  # an adoption unit resumes at its turn in the loop
        return "it resumes at its turn"
    hold, reason = throttle(a.state)
    parts = ["the throttle holds new sessions (%s)" % reason] if hold else []
    dhold, dreason = disk_hold(a.state)
    if dhold:
        parts.append("the disk hold holds new sessions (%s)" % dreason)
    hold = hold or dhold  # the disk hold stops every start as the throttle does (M06)
    on = os.path.exists(os.path.join(a.state, "waiting.json"))
    kind = None  # joins the queue as this kind when it is not listed yet
    if answered and key.startswith("#"):
        b = behind(a, key, listed=False)  # a triage or update of the repository runs: it waits behind it
        if b:
            return ", ".join(parts + ["it waits behind " + b])
        kind = "triage"
    elif answered:
        info = start_info(a.state, key)
        if info is None:
            return "the answer is recorded"
        if info[0] != "ready":
            return "answered, but " + info[1]
        kind = "followup" if info[1] else "resumed"
    elif node:
        kind = "resumed"
    ahead, known = None, True
    if on:
        try:
            ahead = place(a, key)
            if ahead is None and key.startswith("#") and answered:
                b = behind(a, key, running=False)  # not in the queue: another triage or update waits ahead of it
                if b:
                    return ", ".join(parts + ["it waits behind " + b])
            if ahead is None and kind:
                ahead = place(a, key, kind)
        except ValueError:
            known = False
    if not known or (answered and on and ahead is None):
        return ", ".join(parts + ["it starts at its turn"])
    if ahead:
        parts.append("%d unit%s ahead in the start queue" % (ahead, "" if ahead == 1 else "s"))
    if answered:
        if not hold and not ahead:
            return "a follow-up starts within seconds" if kind == "followup" else "resumes within seconds"
    elif queued:
        if not on or ahead is None:  # not in the queue: it may wait behind another triage or update
            b = behind(a)
            if b:
                parts.append("it waits behind " + b)
            elif not hold:
                parts.append("it starts at its turn")
        elif ahead == 0 and not hold:
            parts.append("first in the start queue")
    elif node and not hold and not ahead:
        if on and ahead is None:
            return "it starts at its turn"   # not in the queue (yet): no timing promise
        info = start_info(a.state, node)
        if info is None:
            return "it starts at its turn"
        if info[0] == "ready":
            return "a follow-up starts within seconds" if info[1] else "resumes within seconds"
        return info[1]
    return ", ".join(parts)


def spec_merged(state, n):
    """The spec PR number of node n's WAITING-PR when merged-prs.txt lists it, else None."""
    try:
        pr = open(os.path.join(tdir(state, n), "WAITING-PR")).read().strip()
    except OSError:
        return None
    return pr if pr and pr in read_lines(os.path.join(state, "merged-prs.txt")) else None


def adopt_pr(state, n):
    """An adoption unit's spec PR number: its WAITING-PR, else (the loop released it once the PR was merged and its step
    taken) the newest answered/<ts>-SPEC-PR, never a -SPEC-PR-CLOSED; "" when there is none."""
    d = tdir(state, n)
    cands = [os.path.join(d, "WAITING-PR")]
    try:
        cands += sorted((os.path.join(d, "answered", f) for f in os.listdir(os.path.join(d, "answered")) if f.endswith("-SPEC-PR")), reverse=True)
    except OSError:
        pass
    for f in cands:
        lines = read_lines(f)
        if lines:
            return lines[0].strip()
        if os.path.exists(f) and f.endswith("WAITING-PR"):
            return ""
    return ""


def waiting(state):
    """Tasks whose QUESTION.md has no ANSWER.md yet."""
    return [n for n in nodes(state) if has(state, n, "QUESTION.md") and not has(state, n, "ANSWER.md")]


def sessions(state):
    """[(task, pid, started)] of the live sessions."""
    out = []
    for n in nodes(state):
        f = os.path.join(tdir(state, n), "session.pid")
        try:
            pid = open(f).read().strip()
            cmd = open("/proc/%s/cmdline" % pid, "rb").read().replace(b"\0", b" ").decode()
        except OSError:
            continue
        k = n.rsplit("#", 1)[-1]
        # a node's feedback prompt ends in the PR number: its state folder tells the node
        if harness.matches(cmd, k) or re.search(r"run-session\.sh [^ ]+ [^ ]*/node/%s /noodlebot:node --feedback [0-9]+( |$)"
                                                % re.escape(k), cmd):
            out.append((n, pid, os.path.getmtime(f)))
    return out


def narration(d, evs=None):
    """The orchestrator's latest plain-text lines, and the subagent it is waiting on (if any), from the events of the
    session in state directory d (evs: its events, when the caller has them)."""
    texts, agents, done = [], {}, set()
    for e in (harness.events(d, write=False) if evs is None else evs):
        t = e.get("type")
        if e.get("subagent"):
            continue
        if t == "text":
            texts.append(e.get("text") or "")
        elif t == "tool" and e.get("name") in ("Agent", "Task"):
            agents[e.get("id")] = e.get("desc") or "a subagent"
        elif t == "tool_result":
            done.add(e.get("id"))
    running = [desc for i, desc in agents.items() if i not in done]
    return texts[-8:], (running[-1] if running else None)


def last_result(d, evs=None):
    """The text of the session's last result (its closing message), or None."""
    last = None
    for e in (harness.events(d, write=False) if evs is None else evs):
        if e.get("type") == "result":
            last = e.get("text")
    return last


def num(v):
    if not isinstance(v, (int, float)) or isinstance(v, bool):
        return False
    try:
        return math.isfinite(v)
    except OverflowError:  # an int too large for a float
        return False


def whole(v):
    """A turn count: a non-negative int that fits a float (not a float, so a sum of them cannot overflow)."""
    return isinstance(v, int) and num(v) and v >= 0


def cost_turns(d, evs=None):
    """(latest cost, turns summed over results) of the well-formed results in the events of the session in state
    directory d, or None."""
    cost, turns, found = 0.0, 0, False
    for e in (harness.events(d, write=False) if evs is None else evs):
        if e.get("type") == "result" and num(e.get("cost")) and whole(e.get("turns")):
            cost, turns, found = e["cost"], turns + e["turns"], True
    return (cost, turns) if found else None


def turns_of(d, evs=None):
    """The turns summed over the results of the session in state directory d that give a whole count, or None when none does
    (C06-AC-3: a target session's line gives its turns, whatever its cost)."""
    turns, found = 0, False
    for e in (harness.events(d, write=False) if evs is None else evs):
        if e.get("type") == "result" and whole(e.get("turns")):
            turns, found = turns + e["turns"], True
    return turns if found else None


def billing_docs(state_dir):
    """The records of a target session's billing.jsonl, in file order: [] without the file. A line that is no object is
    skipped (capacity.py settle-target writes the file whole, one record per settled attempt)."""
    out = []
    try:
        with open(os.path.join(state_dir, "billing.jsonl"), encoding="utf-8") as f:
            for line in f:
                try:
                    d = json.loads(line)
                except (ValueError, RecursionError):
                    continue
                if isinstance(d, dict):
                    out.append(d)
    except (OSError, ValueError):
        pass
    return out


def priced_record(r):
    """Whether a billing record is target-priced: its basis, and the usd amount (a decimal string) it gives."""
    return isinstance(r, dict) and r.get("basis") == "target-priced" and isinstance(r.get("usd"), str)


def pool_observation(state_dir, pool, t):
    """capacity.observation of the pool in the capacity ledger of <state-dir>/../../../ at t: the windows not yet reset,
    [] when there are none or the ledger cannot be read. capacity.py is imported here, for a subscription target only."""
    if not isinstance(pool, str) or not pool:
        return []
    try:
        import capacity
        led, _ = capacity.load(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(state_dir)))))
        return capacity.observation(led, pool, t)
    except Exception:
        return []


def windows_text(state_dir, launch, t):
    """"shared pool windows: <window> <pct>% (observed <age> ago), ..." for a subscription target session at t (C06-AC-3):
    the windows of the newest billing.jsonl record that has any (observed when that attempt settled), else the capacity
    ledger's observation of the session's pool. A window with no observed time reads "(observation age unknown)"; with no
    window left that has not reset, "shared pool windows unavailable"."""
    windows = None
    for d in reversed(billing_docs(state_dir)):
        w = d.get("windows")
        if isinstance(w, dict) and w:
            windows = [dict(v, window=n) for n, v in w.items() if isinstance(v, dict)]
            break
    if windows is None:
        windows = pool_observation(state_dir, launch.get("pool"), t)
    parts = []
    for w in windows:
        u, r, o = w.get("utilization"), w.get("resetsAt"), w.get("observed")
        if not (num(u) and num(r) and r > t):
            continue
        age = read_ago(w, t)[len(", read "):] if num(o) else None   # read_ago's age: "2h ago"
        parts.append("%s %.0f%% (%s)" % (w.get("window"), u * 100,
                                          "observed %s" % age if age else "observation age unknown"))
    return "shared pool windows: " + ", ".join(parts) if parts else "shared pool windows unavailable"


def billing_text(state_dir, t=None):
    """The one line of a target session's billing (C06-AC-3), or None for a historical folder (its launch.json has no
    billing key, and its report stays as it was). Metered: "target <name>: $<usd> target-priced", the sum of its priced
    attempts, with ", <k> attempt(s) unknown (<reason>)" when some are not priced; with none priced, "target <name>: spend
    unknown (<reason>)". Subscription: "target <name>: subscription; <the shared pool windows>; per-run allowance change
    unavailable". t is the epoch (the report's clock when None). The billing records come from harness.target_billing;
    a failure is a spend unknown."""
    launch = harness.target_launch(state_dir)
    if launch is None:
        return None
    t = now().timestamp() if t is None else t
    name = harness.target_label(launch)
    if launch["billing"] == "subscription":
        return "target %s: subscription; %s; per-run allowance change unavailable" % (
            name, windows_text(state_dir, launch, t))
    try:
        recs = harness.target_billing(state_dir)
    except Exception:
        recs = None
    if not recs:
        return "target %s: spend unknown (%s)" % (name, "the attempts cannot be read" if recs is None
                                                  else "no attempt is recorded")
    priced = [r for r in recs if priced_record(r)]
    unknown = [r for r in recs if not priced_record(r)]
    reasons = []
    for r in unknown:
        why = r.get("reason") or "no reason given"
        if why not in reasons:
            reasons.append(why)
    why = "; ".join(reasons)
    if not priced:
        return "target %s: spend unknown (%s)" % (name, why)
    from decimal import Decimal, ROUND_HALF_UP   # lazy: only a target session's line sums amounts
    try:
        total = sum((Decimal(r["usd"]) for r in priced), Decimal(0))
        places = min(4, max(2, -total.normalize().as_tuple().exponent))   # the record's own decimals, two to four
        usd = format(total.quantize(Decimal(1).scaleb(-places), rounding=ROUND_HALF_UP), "f")
    except (ArithmeticError, TypeError, ValueError):
        return "target %s: spend unknown (the priced amounts cannot be read)" % name
    text = "target %s: $%s target-priced" % (name, usd)
    if unknown:
        text += ", %d attempt(s) unknown (%s)" % (len(unknown), why)
    return text


def cost_text(d, evs=None):
    bt = billing_text(d)   # C06-AC-3: a target session's billing line, then its turns when they are known
    if bt is not None:
        ts = turns_of(d, evs)
        return bt + ("" if ts is None else ", %d turns" % ts)
    ct = cost_turns(d, evs)
    return "no cost yet" if ct is None else "$%.2f, %d turns" % ct


def git_lines(wt, *args):
    try:
        r = subprocess.run(["git", "-C", wt] + list(args), capture_output=True, text=True, timeout=30)
        return r.stdout.splitlines() if r.returncode == 0 else []
    except (OSError, subprocess.TimeoutExpired):
        return []


def bar(u, width=20):
    n = max(0, min(width, int(round(u * width))))
    return "`" + "█" * n + "░" * (width - n) + "`"


def priority_line(a):
    """`- **Priority:** #N (units running or waiting), ...; K started today while the throttle held` from priority.json, or None.
    A no-throttle entry (T07) reads `#N (no-throttle, units ...)`; K counts today's "priority start despite" and
    "no-throttle start despite" lines."""
    try:
        entries = json.load(open(os.path.join(a.state, "priority.json")))["issues"]
        issues = [int(x["number"]) for x in entries]
        nothrottle = {int(x["number"]) for x in entries if x.get("level") == "no-throttle"}
    except FileNotFoundError:
        return None
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
        print("report.py: cannot read the priority list: %s" % e, file=sys.stderr)
        return None
    try:
        if not issues:
            return None
        spec = lambda t: t.startswith("PR #") and pr_node(a.state, t) is None  # a spec PR's feedback or update
        homes = {k: [t for t in v if not spec(t)] for k, v in home_units(a).items()}  # spec PRs: mapped below, as spec_home
        live = {t for t, _, _ in sessions(a.state)} | set(waiting(a.state))
        try:  # an adoption step's home is the scaffold's issue, a triage's its own (as home_issue decides, without writing)
            ad = int(open(os.path.join(a.state, "adopt", "scaffold", "issue")).read().split()[0])
        except (OSError, ValueError, IndexError):
            ad = None
        for t in nodes(a.state):
            if any(t in v for v in homes.values()):
                continue
            if t.startswith("adopt/") and ad is not None:
                homes.setdefault(ad, []).append(t)
            elif re.match(r"#\d+$", t):
                homes.setdefault(int(t[1:]), []).append(t)
            elif spec(t):  # a spec PR's feedback or update, as loop.sh's spec_home maps it
                br = pr_branch(a.state, t)
                m = re.match(r"spec/triage-(\d+)-", br)
                if m:
                    homes.setdefault(int(m.group(1)), []).append(t)
                elif (br == "spec/adopt" or br.startswith("spec/adopt-")) and ad is not None:
                    homes.setdefault(ad, []).append(t)
        today = now().strftime("%Y-%m-%d")
        k = sum(1 for l in read_lines(os.path.join(a.state, "status.log"))
                if ("priority start despite" in l or "no-throttle start despite" in l)
                and local_date(l.split(";", 1)[0].strip()) == today)
        parts = []
        for n in issues:
            us = [u for u in homes.get(n, []) if u in live]
            what = ", ".join(us) if us else "no unit running or waiting"
            parts.append("#%d (%s%s)" % (n, "no-throttle, " if n in nothrottle else "", what))
        return "- **Priority:** %s; %d started today while the throttle held" % (", ".join(parts), k)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as e:
        print("report.py: cannot read the priority list: %s" % e, file=sys.stderr)
        return None


def gb_text(b):
    """Bytes as disk.py writes them: GB of 10^9 bytes, two decimals ("12.50 GB")."""
    return "%.2f GB" % (b / 1e9)


def run_words(r, complete):
    """A housekeeping run's local time and the space it freed; of a complete run, too, the folders it could not remove and
    the images built here it kept, with their size (housekeeping.json, M06)."""
    words = []
    if num(r.get("free_before")) and num(r.get("free_after")):
        words.append("freed %s" % gb_text(r["free_after"] - r["free_before"]))
    if complete:
        failed = r.get("failed") or []
        if failed:
            words.append("%d folder%s could not be removed" % (len(failed), "" if len(failed) == 1 else "s"))
        kept = r.get("kept") or []
        if kept:
            words.append("kept %d image%s built here, %s" % (len(kept), "" if len(kept) == 1 else "s",
                                                           gb_text(sum(k["size"] for k in kept if num(k.get("size"))))))
    return local(r["start"]) + (": " + ", ".join(words) if words else "")


def housekeeping_words(state):
    """The housekeeping part of the Disk line (M06): the last complete run of housekeeping.json, and the last run that removed
    something when it started after that one; "" when there is neither (or the file cannot be read)."""
    try:
        h = json.load(open(os.path.join(os.path.dirname(state), "housekeeping.json")))
    except FileNotFoundError:
        return ""
    except (OSError, ValueError) as e:
        print("report.py: cannot read the housekeeping record: %s" % e, file=sys.stderr)
        return ""
    try:
        complete, removed = h.get("complete"), h.get("removed")
        out = []
        if isinstance(complete, dict):
            out.append("last complete housekeeping run " + run_words(complete, True))
        if isinstance(removed, dict) and (not isinstance(complete, dict) or removed["start"] > complete["start"]):
            out.append("last run that removed something " + run_words(removed, False))
        return "; ".join(out)
    except (AttributeError, KeyError, TypeError, ValueError, OverflowError) as e:
        print("report.py: cannot read the housekeeping record: %s" % e, file=sys.stderr)
        return ""


def disk_line(state):
    """The Disk line of the status table (M06), or None with no disk.json: from disk.json beside usage.json the free space,
    the size, the path, and the hold with its reason or that it is open; then housekeeping_words."""
    try:
        d = json.load(open(os.path.join(os.path.dirname(state), "disk.json")))
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as e:
        print("report.py: cannot read the disk record: %s" % e, file=sys.stderr)
        return None
    if not isinstance(d, dict):
        print("report.py: cannot read the disk record: not an object", file=sys.stderr)
        return None
    free, size, path = d.get("free"), d.get("size"), d.get("path")
    if num(free):
        where = "%s free" % gb_text(free) + (" of %s" % gb_text(size) if num(size) else "")
    else:
        where = "free space unknown"
    line = "- **Disk:** %s on `%s`; " % (where, path if isinstance(path, str) else "unknown")
    if d.get("hold"):
        line += "**holding new sessions**: " + str(d.get("reason") or "no reason given")
    else:
        line += "open (new sessions start)"
    hk = housekeeping_words(state)
    return line + ("; " + hk if hk else "")


def read_ago(x, t):
    """', read 2h ago' for a window whose observation usage.py kept (T06-AC-2), else nothing."""
    o = x.get("observed")
    if not isinstance(o, (int, float)) or isinstance(o, bool):
        return ""
    s = max(0, int(t - o))
    return ", read %s ago" % ("%dh" % (s // 3600) if s >= 3600 else "%dm" % (s // 60))


def window_unavailable(w, t):
    """Whether a window record is unavailable at t (S57-AC-3): absent, or its resetsAt is not after t."""
    if not isinstance(w, dict):
        return True
    r = w.get("resetsAt")
    return not isinstance(r, (int, float)) or isinstance(r, bool) or r <= t


def no_reading_text(w, t, when):
    """'no current reading' for a missing or past window of a Claude pool (S57-AC-3), plus the recorded past window's
    history ' (last window reset <when>, read 2h ago)'; `when` formats a reset epoch as the view does."""
    text = "no current reading"
    if isinstance(w, dict) and "resetsAt" in w:
        try:
            at = when(w["resetsAt"])
        except (TypeError, ValueError, OverflowError):
            at = None
        if at is not None:
            text += " (last window reset %s%s)" % (at, read_ago(w, t))
    return text


def is_claude_pool(name, r=None):
    """Whether profile NAME is a Claude pool (S57-AC-3): the built-in anthropic always; otherwise not a Codex profile (its
    capacity record has no quota_applies, and it is not capacity.codex_harness: the built-in codex or a file whose HARNESS
    is codex) and whose profile file sets no BASE_URL (capacity.profile_keys, read through harness as capacity reads it),
    an empty BASE_URL counting as unset, as the backend reads it."""
    if name == "anthropic":
        return True
    if not isinstance(r, dict) or r.get("quota_applies"):
        return False
    if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", name):
        return False
    try:
        keys = harness._profile_settings(name) if harness is not None else {}
    except Exception:
        keys = {}
    return name != "codex" and keys.get("HARNESS") != "codex" and not keys.get("BASE_URL")


def profile_record(state, name):
    """Profile NAME's entry of the capacity record beside usage.json, or {} when there is none."""
    try:
        r = json.load(open(os.path.join(os.path.dirname(state), "capacities.json")))["profiles"].get(name)
        return r if isinstance(r, dict) else {}
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return {}


def selected_profile():
    """The profile whose view the top-level usage.json is: $SCHED_PROFILE, unset meaning anthropic (S18)."""
    try:
        import usage
        return usage.selected()
    except Exception:
        return os.environ.get("SCHED_PROFILE") or "anthropic"


def selected_claude(state):
    """Whether the selected profile's top-level usage view is a Claude pool's (S57-AC-3)."""
    name = selected_profile()
    return is_claude_pool(name, profile_record(state, name))


def status_usage_window(label, w, t, claude):
    """One window's text in status.sh's usage: line: as before ('5-hour 62% (resets Wed 16:00, read 2h ago)', '5-hour ?'),
    or '<label> no current reading' with its history for a Claude pool's missing or past window (S57-AC-3)."""
    when = lambda ts: time.strftime("%a %H:%M", time.localtime(ts))
    if claude and window_unavailable(w, t):
        return "%s %s" % (label, no_reading_text(w, t, when))
    if not isinstance(w, dict):
        return "%s ?" % label
    return "%s %.0f%% (resets %s%s)" % (label, w["utilization"] * 100, when(w["resetsAt"]), read_ago(w, t))


def quota_status(r, t):
    """The display-time freshness of a retained Codex quota observation (T12), and the reason it holds a start, if any:
    (status, age in seconds, reason), or None for a profile that is not Codex. The status is that of the window the
    reading is taken from (capacity.py's quota_facts). The reason is the five-hour reserve only, while that window's reset
    is ahead, whatever the read's age (capacity.py's reserve_held); a missing, stale or expired reading gives no reason."""
    if not r.get("quota_applies"):
        return None
    facts = r.get("quota_reading")
    numeric = lambda x: isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
    if not isinstance(facts, dict) or not all(numeric(facts.get(k)) for k in ("observed", "resetsAt", "utilization")):
        return "missing", None, None
    observed, reset, used = facts["observed"], facts["resetsAt"], facts["utilization"]
    age = t - observed
    if age < 0 or age > 120 or reset <= t:
        status = "expired"
    elif age > 60:
        status = "stale"
    else:
        status = "current"
    limit = r.get("quota_limit", 0.90)
    if not numeric(limit):
        limit = 0.90
    reason = None
    # A record written before T12 kept only a five-hour reading, so its missing "window" is five_hour.
    if facts.get("window", "five_hour") == "five_hour" and reset > t and used >= limit:
        reason = "Codex five-hour quota %.0f%% used reaches reserve %.0f%%" % (used * 100, limit * 100)
    return status, max(0, int(age)), reason


def profile_reasons(r, t):
    """Why profile r of the capacity record cannot start a session at t: its reasons, [] when it is eligible (T06-AC-8).
    capacity.py writes into the record "refuse", the reasons a plain selection is refused for (the admission check and the
    session cap among them), and those are what the report shows, so that it never says eligible where select refuses. The
    cooldown is read at t, and the record's soft hold counts as a reason too. A record without "refuse" (written before
    it) gives the reasons its fields give."""
    cool = r.get("cooldown_until")
    in_cool = cool is not None and cool > t
    soft = r.get("soft") or []
    if not isinstance(soft, list):
        raise TypeError("soft")
    refuse = r.get("refuse")
    quota = quota_status(r, t)
    if isinstance(refuse, list):
        why = ["cooldown until %s" % local(cool)] if in_cool else []
        retained = [x for x in refuse if isinstance(x, str) and not x.startswith("cooldown until ")
                    and not x.startswith("Codex quota reading ")
                    and not x.startswith("Codex five-hour quota ")]
        if r.get("quota_applies"):
            retained = [x for x in retained if not x.startswith("5-hour window projected to reach ")
                        and not x.startswith("7-day window ")]
        for x in retained + soft:
            # S27 holds are shared across logins. Older ledgers have only
            # the whole-second deadline in the reason.
            match = re.fullmatch(r"usage limit until ([0-9]+)", x)
            if match:
                until = r.get("usage_limit_until")
                if not num(until) or str(int(until)) != match[1]:
                    until = float(match[1])
                if until <= t:
                    continue
            if x not in why:
                why.append(x)
        if r.get("quota_gate") and quota is not None and quota[2] and quota[2] not in why:
            why.append(quota[2])
        return why
    why = []
    if in_cool:
        why.append("cooldown until %s" % local(cool))
    elif not r.get("available"):
        why.append("balance hold" if r.get("balance_hold") else "a hard hold, or an unreadable credential or profile")
    why += soft
    if r.get("quota_gate") and quota is not None and quota[2]:
        why.append(quota[2])
    lim, running = r.get("max_sessions"), r.get("running") or 0
    if lim is not None and running >= lim:
        why.append("MAX_SESSIONS %d reached" % lim)
    limit = r.get("admission_limit_usd")
    if r.get("metered") and limit is None:
        why.append("no finite SPEND_LIMIT_USD")
    for key, lab in (("provider_cap_usd", "provider cap"), ("balance_usd", "provider balance")):
        if r.get("metered") and limit is not None and r.get(key) is not None and r[key] < limit:
            why.append("%s %.2f below the admission budget %.2f" % (lab, r[key], limit))
    return why


def profile_text(r, t, name=None):
    """One profile's facts from its capacity record r at time t (T06-AC-8, T06-AC-13): its windows with each reading's age;
    eligible, or ineligible with its reasons (profile_reasons); running/max; and, when metered, its spend against the
    admission budget and the provider's own cap or balance, labelled apart. A Claude pool's missing or past window says
    "no current reading" with its history instead (S57-AC-3). A Codex window with no retained reading says
    "not reported" beside the windows that have one (T12-AC-1); a retained one that the newest read omits shows its
    percentage and age; a Codex window past its reset says "expired", with no
    percentage presented as current headroom (T12-AC-2)."""
    parts = []
    wins = r.get("windows") or {}
    claude = name is not None and is_claude_pool(name, r)
    codex = bool(r.get("quota_applies"))
    for k, lab in (("five_hour", "5-hour"), ("seven_day", "7-day")):
        w = wins.get(k)
        if claude and window_unavailable(w, t):
            parts.append("%s %s" % (lab, no_reading_text(w, t, local)))
        elif codex and w is None and wins:
            parts.append("%s not reported" % lab)
        elif codex and w and window_unavailable(w, t):
            parts.append("%s expired (reset passed%s)" % (lab, read_ago(w, t)))
        elif w:
            how = "" if w.get("status") in (None, "allowed") else "%s; " % w["status"]
            parts.append("%s %.0f%% (%sresets %s%s)" % (lab, w["utilization"] * 100, how, local(w["resetsAt"]), read_ago(w, t)))
    if not parts:
        parts.append("no readings")
    quota = quota_status(r, t)
    if quota is not None:
        status, age, _ = quota
        parts.append("Codex quota %s%s" % (status, ", read %ds ago" % age if age is not None else ""))
    why = profile_reasons(r, t)
    parts.append("ineligible (%s)" % "; ".join(why) if why else "eligible")
    lim, running = r.get("max_sessions"), r.get("running") or 0
    parts.append("running %d%s" % (running, "/%d" % lim if lim is not None else ""))
    limit = r.get("admission_limit_usd")
    if r.get("metered"):
        parts.append("settled %.2f, unknown %.2f, reserved %.2f, exposure %.2f" % (
            r["settled_usd"], r["unknown_usd"], r["reserved_usd"], r["exposure_usd"]))
        parts.append("admission budget %s" % ("%.2f" % limit if limit is not None else "unset"))
        for key, lab in (("provider_cap_usd", "provider cap"), ("balance_usd", "provider balance")):
            if r.get(key) is not None:
                parts.append("%s %.2f" % (lab, r[key]))
    return "; ".join(parts)


def profile_context(r, context):
    """A Codex profile row as retained for this reporting loop's login context."""
    if not r.get("quota_applies") or context is None or r.get("quota_context") == context:
        return r
    row = dict(r)
    contexts = r.get("quota_contexts")
    history = contexts.get(context) if isinstance(contexts, dict) else None
    if not isinstance(history, dict):
        history = {}
    # Keep the live pool's refusals (caps, provider holds, credentials and spending).
    # profile_reasons replaces the writer's quota and projection reasons at display time.
    row.update(windows={}, samples5h=[], quota_reading={}, soft=[], quota_context=context)
    for key in ("windows", "samples5h", "quota_reading", "soft", "quota_gate", "quota_limit"):
        if key in history:
            row[key] = history[key]
    return row


def report_quota_policy(state):
    """The target loop's Codex login and effective policy, with an environment fallback for older state."""
    try:
        with open(os.path.join(state, "codex-quota-policy"), encoding="utf-8") as stream:
            context, gate, limit, margin, pace = stream.read().split()
        if re.fullmatch(r"[0-9a-f]{64}", context):
            limit, margin = float(limit), float(margin)
            if math.isfinite(limit) and math.isfinite(margin):
                return context, (gate == "1", limit, margin, pace == "1")
    except (OSError, ValueError):
        pass
    try:
        import usage
        return usage.codex_quota_context(), None
    except Exception:
        return None, None


_AUTO_QUOTA_CONTEXT = object()


def profile_list(state, t, context=_AUTO_QUOTA_CONTEXT):
    """(name, text, reasons) for each profile of the capacity record beside usage.json, in name order: profile_text's text
    and profile_reasons' reasons (none: eligible). Nothing when the record is missing, unreadable or names no profile: the
    Usage section is then as it was (T06-AC-8). An entry that cannot be read is ineligible."""
    try:
        items = sorted(json.load(open(os.path.join(os.path.dirname(state), "capacities.json")))["profiles"].items())
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return []
    out = []
    policy = None
    if context is _AUTO_QUOTA_CONTEXT:
        context, policy = report_quota_policy(state)
    for n, r in items:
        try:
            r = profile_context(r, context)
            if policy is not None and r.get("quota_applies"):
                gate, limit, margin, pace = policy
                r = dict(r, quota_gate=gate, quota_limit=limit)
                try:
                    import usage
                except ImportError:
                    pass
                else:
                    _, r["soft"], _, _, _ = usage.holds(
                        r.get("windows") or {}, r.get("samples5h") or [], t, limit, margin, pace)
                    if not gate:
                        r["soft"] = []
            out.append((n, profile_text(r, t, n), profile_reasons(r, t)))
        except (KeyError, TypeError, ValueError, AttributeError, OverflowError, OSError):
            out.append((n, "unreadable record", ["unreadable record"]))
    return out


def profile_states(state, t=None):
    """(name, text) for each profile of the capacity record beside usage.json, in name order (T06-AC-8; see profile_list)."""
    context = _AUTO_QUOTA_CONTEXT if t is None else None
    t = now().timestamp() if t is None else t
    return [(n, text) for n, text, _ in profile_list(state, t, context)]


def usd(x):
    """x in USD to two decimals, with no minus sign on a zero (T08-AC-4)."""
    return "%.2f" % (round(x, 2) + 0.0)


def budget_text(state, t=None):
    """The monthly budget's line (T08-AC-4), shared by the Usage section and status.sh: the UTC month of t, that month's
    metered spend over every profile of the capacity record beside usage.json (settled, unknown and reserved, as
    capacity.py counts it), the budget and what remains. None without the budget file, $HOME/.config/noodlebot/budget
    (T06 as it is): that file is looked for here, before capacity.py is imported, so a run with no budget file imports
    nothing and prints nothing. capacity.py is imported only once the file exists; when it cannot be imported the line is
    logged on stderr and left out. A budget file that cannot be used is said on the line with no number; a capacity record
    that cannot be read gives the budget, not the spend. Never raises: a failure is logged and the line is left out (the
    scheduler never depends on the status issue)."""
    path = os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "budget")   # capacity.budget_file()'s path
    if not os.path.lexists(path):
        return None
    try:
        import capacity   # the month's spend and the budget's reading (T08-AC-4); report.py's own folder is on sys.path
    except Exception as e:
        print("report.py: the monthly budget line is left out: %s" % e, file=sys.stderr)
        return None
    try:
        t = now().timestamp() if t is None else t
        bud, err = capacity.read_budget(path)   # MONTHLY_USD, or why the file cannot be used
        if err is not None:
            return "the monthly budget file is not usable; no metered profile starts until it is fixed"
        if bud is None:
            return None
        led, status = capacity.load(os.path.dirname(state))
        month = capacity.month_of(t)
        if status in ("bad", "lost"):
            return "%s metered spend not known, the capacity record cannot be read; budget %s" % (month, usd(bud))
        _, settled, unknown, reserved, spend = capacity.monthly(led, t)
        return "%s metered spend: settled %s, unknown %s, reserved %s; budget %s, remaining %s" % (
            month, usd(settled), usd(unknown), usd(reserved), usd(bud), usd(bud - spend))
    except Exception as e:
        print("report.py: the monthly budget line is left out: %s" % e, file=sys.stderr)
        return None


def local_state():
    """The local profile's state (S21-AC-7) from $HOME/.config/noodlebot/profiles/local: "qualified" when one of its lines is
    exactly QUALIFIED=1 (surrounding whitespace stripped), else "unqualified"; None when there is no such file. A file that
    cannot be read, or is not a regular file (open() on a FIFO waits for a writer), is unqualified. None of the file's text is
    returned: its endpoint, token path and model stay in the owner's file (SPEC principle 4)."""
    path = os.path.join(os.path.expanduser("~"), ".config", "noodlebot", "profiles", "local")
    try:
        st = os.stat(path)
    except (FileNotFoundError, NotADirectoryError):
        return None
    except OSError:
        return "unqualified"
    if not stat.S_ISREG(st.st_mode):
        return "unqualified"
    try:
        with open(path, "rb") as f:
            lines = [raw.strip() for raw in f]
    except OSError:
        return "unqualified"
    return "qualified" if b"QUALIFIED=1" in lines else "unqualified"


def local_lines():
    """The Local inference line of the Usage section (S21-AC-7) for local_state's state, or nothing without the local
    profile's file. Each state says what it supports: unqualified is infrastructure support, not the independence baseline."""
    s = local_state()
    if s is None:
        return []
    what = ("a recorded real workload the owner accepted: the independence baseline" if s == "qualified"
            else "infrastructure support, not the independence baseline")
    return ["- **Local inference:** local: %s (%s)" % (s, what)]


def usage_lines(state, a=None):
    """The plan's usage from usage.py's file (shared by every repository's loop), or nothing; then each profile's line of
    the capacity record (T06-AC-8) and the local profile's line (S21-AC-7). With a capacity record the Throttle line is the
    profiles': open while one is eligible, else holding with each profile's reasons. The Disk line (disk_line, M06) is in it
    too, also when there is no usage.json."""
    scoped, issues = [], recorded_scope(state)
    if issues is not None:
        scoped = ["- **Work scope:** `SCHED_SCOPE_ISSUES` " + (
            "allows only %s; other units wait" % ", ".join("#%d" % n for n in issues) if issues
            else "names no issue: every start is held")]
    t = now().timestamp()
    listed = profile_list(state, t)
    profiles = ["- **Profile %s:** %s" % (n, text) for n, text, _ in listed]
    bud = budget_text(state, t)   # the monthly budget's line, above the profiles; none without the budget file (T08-AC-4)
    mline = ["- **Monthly budget:** " + bud] if bud is not None else []
    loc = local_lines()
    claude = selected_claude(state)
    names = {"five_hour": "5-hour", "seven_day": "7-day"}
    try:
        u = json.load(open(os.path.join(os.path.dirname(state), "usage.json")))
    except (OSError, ValueError):
        dl = disk_line(state)
        extra = scoped + mline + profiles + loc + ([dl] if dl else [])
        if not claude:
            return ["## Usage", ""] + extra + [""] if extra else []
        windows = ["- **%s** %s" % (names[k], no_reading_text(None, t, local)) for k in ("five_hour", "seven_day")]
        return ["## Usage", ""] + windows + extra + [""]
    w = u.get("windows") or {}
    out = ["## Usage", ""]
    for k in ("five_hour", "seven_day"):
        if k not in w:
            if claude:
                out.append("- **%s** %s" % (names[k], no_reading_text(None, t, local)))
            continue
        x = w[k]
        if claude and window_unavailable(x, t):
            out.append("- **%s** %s" % (names[k], no_reading_text(x, t, local)))
            continue
        line = "- **%s** %s %.0f%%, resets %s" % (names[k], bar(x["utilization"]), x["utilization"] * 100, local(x["resetsAt"]))
        line += read_ago(x, t)
        if k == "five_hour" and u.get("projected5h") is not None:
            line += " (projected %.0f%% at the reset)" % (min(u["projected5h"], 9.99) * 100)
        if k == "seven_day" and u.get("weekElapsed") is not None:
            line += " (%.0f%% of the week gone)" % (u["weekElapsed"] * 100)
        out.append(line)
    if listed:   # the profiles' eligibility is the throttle (T06-AC-8); usage.json's hold is one profile's, not the plan's
        if any(not why for _, _, why in listed):
            thr = "open (new sessions start)"
        else:
            thr = "**holding new sessions**: no profile can start: " + "; ".join(
                "%s (%s)" % (n, "; ".join(why)) for n, _, why in listed)
    else:
        thr = "**holding new sessions**: " + u["reason"] if u.get("hold") else "open (new sessions start)"
    out.append("- **Throttle:** " + thr)
    dl = disk_line(state)
    if dl:
        out.append(dl)
    pl = priority_line(a) if a is not None else None
    if pl:
        out.append(pl)
    out += scoped
    lim = u.get("limits") or {}
    if "seven_day_pace" in lim:
        if lim["seven_day_pace"]:
            out.append("- **Weekly pace hold:** on (holds new sessions while the 7-day window is more than %.0f%% ahead of pace)"
                       % (lim.get("seven_day_margin", 0.10) * 100))
        else:
            out.append("- **Weekly pace hold:** off (`USAGE_7D_PACE=0`)")
    return out + mline + profiles + loc + [""]


def mtime_key_of(a, task):
    try:
        return mtime_key(os.path.join(tdir(a.state, task), "QUESTION.md"))
    except OSError:
        return None


def question_link(a, rs, task):
    """Where to read and answer a task's open question: its comment on the unit's issue, once that is posted."""
    qc = rs.get("units", {}).get(task, {}).get("qc") or {}
    try:
        current = qc.get("key") == "question:" + mtime_key(os.path.join(tdir(a.state, task), "QUESTION.md"))
    except OSError:
        current = False
    if current and qc.get("url"):
        return "read and answer it on the unit's issue: %s" % qc["url"]
    if (rs.get("questions") or {}).get(task) == mtime_key_of(a, task) and not qc:
        return "answer it on this issue, starting the reply with `%s:`" % task  # posted here by the old version
    return "its comment on the unit's issue is not posted yet"


def unit_ref(a, n):
    """' Unit issue: #N.' for a unit whose home issue is recorded, else ''."""
    try:
        return " Unit issue: #%d." % int(open(os.path.join(tdir(a.state, pr_node(a.state, n) or n), "issue")).read().split()[0])
    except (OSError, ValueError, IndexError):
        return ""


def merge_state(a, rs, pr, node=None):
    """The clause of a node's open PR in "Waiting on you" (no session runs on it, its node has no question): ready to merge, or
    still being worked on and why (never ready while FAILED is in pr/<N> or node/<ID>). From the PR's merge record
    (report.json "merge"), `mergeable` in open-prs.tsv and pr/<N>."""
    task = "PR #%s" % pr
    rec = (rs.get("merge") or {}).get(str(pr)) or {}
    cur = next((p.get("head_sha") for p in a.pulls if str(p.get("number")) == str(pr)), None) or rec.get("head") or ""
    mg = next((f[4] for f in tsv(a, "open-prs.tsv") if len(f) > 4 and f[0] == str(pr)), "")
    rh, verdict = rec.get("review_head"), rec.get("verdict")
    ci = rec.get("ci") if rec.get("head") == cur else None
    same = bool(rh) and bool(cur) and cur.lower().startswith(rh.lower())
    unread = str(pr) in getattr(a, "unread", ()) or bool(rec.get("unread"))  # this run's, or the previous run's kept record
    failed = has(a.state, task, "FAILED") or bool(node) and has(a.state, node, "FAILED")
    if (not failed and not unread and not has(a.state, task, "QUESTION.md") and same and verdict == "approve" and ci == "passed" and mg != "CONFLICTING"):
        fz, ap = rec.get("frozen"), rec.get("approved")
        num = fz == "unreadable" or isinstance(fz, int) and not isinstance(fz, bool)
        ok = isinstance(ap, str) and bool(ap) and cur.lower().startswith(ap.lower())
        return "%s (%sreviewed at %s, CI passed)%s" % (
            "changes frozen test lines: needs your approval" if num and not ok else "is ready to merge", "frozen test line changes approved; " if num and ok else "",
            rh[:7], "" if mg in ("MERGEABLE", "CONFLICTING") else "; the forge has not said whether it merges cleanly")
    why = []
    if failed:
        why.append("its run failed")
    if unread:
        why.append("its comments could not be read this run")
    if has(a.state, task, "QUESTION.md"):
        why.append("its answer waits for a session" if has(a.state, task, "ANSWER.md") else "it has an open question")
    if mg == "CONFLICTING":
        why.append("it conflicts with its base")
    if not same:
        why.append("its head %s has no final review" % cur[:7] if not verdict else
                   "its head %s is not the reviewed head %s" % (cur[:7], rh[:7]) if rh else
                   "its head %s is unreviewed (the last review names no head)" % cur[:7])
    if verdict and verdict != "approve":
        why.append("the last review's verdict is %s" % verdict)
    elif not verdict and same:
        why.append("the last review has no verdict")
    if ci != "passed":
        why.append({"pending": "CI pending", "failed": "CI failed"}.get(ci, "no CI result") + " on its head")
    return "is still being worked on: " + "; ".join(why)


def stranded_clause(state, n):
    """The clause of a node's open PR whose session ended on the usage limit or a provider error and has no Fresh review at its head (S19,
    Change 6; the loop's stranded marker, with its end in the stopped file): it waits for an inference profile, naming each profile's reasons
    (no_profile, as the start clause does), or starts again at its turn. The loop's records only; no capacity.py call."""
    try:
        with open(os.path.join(tdir(state, n), "stopped"), errors="replace") as fh:
            why = (fh.readline().strip().split(" ", 1) + [""])[1]
    except OSError:
        why = ""
    waits = no_profile(state)
    return "has no Fresh review at its head: its session ended (%s); %s" % (
        why or "stopped", "it waits for an inference profile: " + waits if waits else "it starts again at its turn")


# --- U08: the review step's local records (S17, S16, G13), read here without any forge call.

REVIEW_NOTICES = ("no reviewer App token; nothing reviewed", "no reviewer App login; nothing reviewed",
                  "no bot login; only the owner's PRs are reviewed")
REVIEW_OFF = ("no reviewer App token; nothing reviewed", "no reviewer App login; nothing reviewed")
REVIEWER_LINES = {
    "no reviewer App token; nothing reviewed": "Reviewer: no reviewer App token; nothing reviewed",
    "no reviewer App login; nothing reviewed": "Reviewer: no reviewer App login; nothing reviewed",
    "no bot login; only the owner's PRs are reviewed":
        "Reviewer: no bot login (~/.config/noodlebot/login); only the owner's PRs are reviewed",
}
_RV_TEXTS = None


def read_json_file(path):
    """The JSON document at path, or None when it cannot be read or does not parse."""
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError, RecursionError):
        return None


def review_notice(state):
    """The applicable notice of state/review.log: the last one at or after the newest `loop started for` line of state/status.log, or None."""
    cutoff = ""
    for l in read_lines(os.path.join(state, "status.log")):
        m = re.match(r"^(\S+) loop started for\b", l)
        if m and m.group(1) > cutoff:
            cutoff = m.group(1)
    notice = None
    for l in read_lines(os.path.join(state, "review.log")):
        m = re.match(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ) (.*)$", l)
        if not m or (cutoff and m.group(1) < cutoff):
            continue
        text = m.group(2).strip()
        if text in REVIEW_NOTICES:
            notice = text
    return notice


def reviewer_line(a):
    """The status issue's Reviewer line: paused with state/review.stop beside the state folder, else the applicable notice, else None."""
    if os.path.exists(os.path.join(os.path.dirname(os.path.abspath(a.state)), "review.stop")):
        return "Reviewer: paused"
    notice = review_notice(a.state)
    return REVIEWER_LINES.get(notice) if notice else None


def review_available(a):
    """Whether the status issue shows open PRs' review states: state/review or state/review.log exists and the reviewer is not
    off for want of its App token or App login."""
    if not (os.path.isdir(os.path.join(a.state, "review")) or os.path.exists(os.path.join(a.state, "review.log"))):
        return False
    return review_notice(a.state) not in REVIEW_OFF


def reviewer_texts():
    """reviewer.py's first-line texts (NO_VERDICT, READY, CODE_UNREADABLE, REVIEW_UNREADABLE, FRESH_UNREADABLE), or () when it
    cannot be imported. Importing reviewer sets NOODLEBOT_FORGE_PROFILE=reviewer, so the environment is restored here."""
    global _RV_TEXTS
    if _RV_TEXTS is None:
        env = os.environ.get("NOODLEBOT_FORGE_PROFILE")
        try:
            import reviewer
            _RV_TEXTS = (reviewer.NO_VERDICT, reviewer.READY, reviewer.CODE_UNREADABLE,
                         reviewer.REVIEW_UNREADABLE, reviewer.FRESH_UNREADABLE)
        except Exception:
            _RV_TEXTS = ()
        finally:
            if env is None:
                os.environ.pop("NOODLEBOT_FORGE_PROFILE", None)
            else:
                os.environ["NOODLEBOT_FORGE_PROFILE"] = env
    return _RV_TEXTS


def first_line_is(template, text):
    """Whether text is template % <a sha>: template's fixed parts around `%s` start and end it (the sha itself is not compared)."""
    pre, sep, post = template.partition("%s")
    return isinstance(text, str) and bool(sep) and len(text) >= len(pre) + len(post) and \
        text.startswith(pre) and text.endswith(post)


def review_record(state, n, head):
    """The effective record at head (outcome posted or no verdict) of PR n, or None (none, unreadable or posted nothing)."""
    if not head:
        return None
    rec = read_json_file(os.path.join(state, "review", str(n), head, "record.json"))
    if not isinstance(rec, dict) or rec.get("outcome") not in ("posted", "no verdict"):
        return None
    return rec


def reviewed_other_head(state, n, head):
    """Whether PR n has an effective review record at a head other than head."""
    root = os.path.join(state, "review", str(n))
    try:
        names = os.listdir(root)
    except OSError:
        return False
    for d in names:
        if d.lower() == (head or "").lower():
            continue
        rec = read_json_file(os.path.join(root, d, "record.json"))
        if isinstance(rec, dict) and rec.get("outcome") in ("posted", "no verdict"):
            return True
    return False


def review_candidate(state, n, head):
    """The S17 candidate state word when its sha is head, else ''. The flat review/candidate.<N> (a PR the review step will
    not take) is read before review/<N>/candidate."""
    for path in (("candidate.%s" % n,), (str(n), "candidate")):
        try:
            with open(os.path.join(state, "review", *path), encoding="utf-8") as f:
                line = f.readline().strip()
        except (OSError, ValueError):
            continue
        parts = line.split(None, 1)
        if len(parts) == 2 and parts[0].lower() == (head or "").lower():
            return parts[1].strip()
    return ""


def review_in_scope(a, n, branch):
    """Whether PR n is in the work scope for the review step (scope.py's review mapping, as loop.sh decides it); no scope file
    is every PR, and one that cannot be told is not."""
    issues = recorded_scope(a.state)
    if issues is None:
        return True
    try:
        import scope
        return bool(scope.decide(issues, "review", clone_of(a), a.state, branch=branch or "", pr=n))
    except Exception as e:
        print("report.py: cannot tell whether PR #%s is in the work scope for review, it is held: %s" % (n, e), file=sys.stderr)
        return False


def review_state_of(a, pr, head):
    """The review state text of open PR pr at head: reviewed at <short>: <verdict>, or what a review of the head waits for."""
    n, s7 = pr.get("number"), (head or "")[:7]
    rec = review_record(a.state, n, head)
    if rec is not None:
        if rec.get("outcome") == "no verdict":
            return "no verdict at %s" % s7
        ev = rec.get("event")
        if ev == "APPROVE":
            return "reviewed at %s: approved" % s7
        if ev == "REQUEST_CHANGES":
            return "reviewed at %s: changes requested" % s7
        v = rec.get("verdict")
        return "reviewed at %s: %s" % (s7, "approved" if v == "approve" else
                                       "changes requested" if v == "request_changes" else "comment")
    why = "waiting for a review of its new head" if (head and reviewed_other_head(a.state, n, head)) \
        else "waiting for a review"
    cand = review_candidate(a.state, n, head)
    if cand and cand != "eligible":
        reason = cand
    elif review_in_scope(a, n, pr.get("head")):
        reason = "queued"
    else:
        reason = "held by the work scope"  # queued is only for in-scope heads
    return "%s: %s" % (why, reason)


def review_records(a):
    """report.json "review": each open PR's review state keyed by PR number (a string), or {} with nothing to show."""
    if not review_available(a):
        return {}
    out = {}
    for pr in a.pulls:
        n = pr.get("number")
        if n is not None:
            out[str(n)] = {"state": review_state_of(a, pr, pr.get("head_sha") or "")}
    return out


def review_lines(a):
    """The status issue's lines with each open PR's review state (none when there are no review records to show)."""
    if not review_available(a):
        return []
    out = []
    for pr in sorted(a.pulls, key=lambda p: p.get("number") or 0):
        n = pr.get("number")
        if n is not None:
            out.append("- PR #%s: %s" % (n, review_state_of(a, pr, pr.get("head_sha") or "")))
    return out


def review_held(state, n):
    """(head, rounds) of state/feedback/<N>.held, or None when absent or unreadable."""
    head, rounds = "", ""
    for l in read_lines(os.path.join(state, "feedback", "%s.held" % n)):
        w = l.split()
        if len(w) == 2 and w[0] == "head":
            head = w[1]
        elif len(w) == 2 and w[0] == "rounds" and w[1].isdigit():
            rounds = w[1]
    return (head, int(rounds)) if head and rounds else None


def review_waiting(a):
    """The reviewer's items under "Waiting on you": a frozen-line or owner-decision COMMENT or a no-verdict note at the PR's
    current head, and G13's rework-rounds hold at it. A token or login notice does not hide them: they wait on the owner."""
    state = a.state
    no_verdict, ready, code_unread, review_unread, fresh_unread = (reviewer_texts() + ("",) * 5)[:5]
    out = []
    for pr in sorted(a.pulls, key=lambda p: p.get("number") or 0):
        n, head = pr.get("number"), pr.get("head_sha") or ""
        if n is None or not head:
            continue
        s7 = head[:7]
        held = review_held(state, n)
        if held and held[0].lower() == head.lower():
            out.append("- PR #%s: changes requested at %s after %d rework rounds; your comment or review starts the next"
                       % (n, s7, held[1]))
            continue
        rec = review_record(state, n, head)
        if rec is None:
            continue
        first = rec.get("first_line") if isinstance(rec.get("first_line"), str) else ""
        if rec.get("outcome") == "no verdict" or (no_verdict and first_line_is(no_verdict, first)):
            out.append("- PR #%s: the reviewer gave no verdict at %s" % (n, s7))
            continue
        if rec.get("event") != "COMMENT":
            continue
        if (ready and first_line_is(ready, first)) or first.startswith("Ready at %s apart from " % head):
            out.append("- PR #%s: reviewed at %s, ready apart from your approval of its frozen test lines" % (n, s7))
        elif any(first_line_is(t, first) for t in (code_unread, review_unread, fresh_unread) if t) or \
                (first.startswith("Not approved at ") and "frozen-line count" in first):
            out.append("- PR #%s: reviewed at %s, its frozen-line count could not be made; your approval of its frozen test lines is needed"
                       % (n, s7))
        else:
            prefix = "Needs the owner's decision at %s: " % head
            if first.startswith(prefix):
                reasons = first[len(prefix):].rstrip().rstrip(".")
            else:
                m = re.match(r"Needs the owner's decision at \S+: (.*)$", first)
                if not m:
                    continue
                reasons = m.group(1).rstrip().rstrip(".")
            out.append("- PR #%s: reviewed at %s, needs your decision: %s" % (n, s7, reasons))
    return out


def waiting_items(a, sts, prs, rs):
    """The Markdown items for what waits on the owner (none when nothing does), each linking the unit's issue."""
    state = a.state
    items = []
    for n in nodes(state):
        if has(state, n, "FAILED"):
            path = os.path.join(tdir(state, n), "FAILED")
            with open(path, errors="replace") as fh:
                why = fh.readline().strip() or "no reason given"
            items.append("- **%s FAILED**: %s. To retry, delete `%s`.%s" % (n, why, path, unit_ref(a, n)))
        elif has(state, n, "QUESTION.md") and has(state, n, "ANSWER.md"):
            if scope_held(a, n):
                continue   # it waits for the work scope, not on the owner's answer
            items.append("- %s: %s.%s" % (n, start_clause(a, n, answered=True) if not n.startswith("PR #") else "answered",
                                         unit_ref(a, n)))
        elif has(state, n, "QUESTION.md") and not n.startswith("#") and is_merged(state, n):
            items.append("- **%s's PR is merged; its question is still open, and an answer starts a follow-up** "
                         "(%s).%s" % (n, question_link(a, rs, n), unit_ref(a, n)))
        elif has(state, n, "QUESTION.md"):
            items.append("- **%s asks a question** (%s).%s" % (n, question_link(a, rs, n), unit_ref(a, n)))
        elif has(state, n, "WAITING-PR") and not spec_merged(state, n):
            pr = open(os.path.join(tdir(state, n), "WAITING-PR")).read().strip()
            after = "the adoption ends, the graph is complete, after" if n == "adopt/plan" else "the adoption's next step starts within a minute after" if n.startswith("adopt/") else "it resumes within a minute after"
            items.append("- **%s** waits for you to merge spec PR #%s; %s.%s" % (n, pr, after, unit_ref(a, n)))
    live = [t[0] for t in sts]
    for n, pr in sorted(prs.items()):
        if not has(state, n, "QUESTION.md") and not has(state, n, "WAITING-PR") and n not in live and "PR #%s" % pr not in live:
            clause = stranded_clause(state, n) if has(state, n, "stranded") else merge_state(a, rs, pr, n)   # S19-AC-5
            items.append("- %s's PR #%s %s.%s" % (n, pr, clause, unit_ref(a, n)))
    items += review_waiting(a)
    return [link_nodes(a, i) for i in items]


def live_checkout():
    return os.environ.get("NOODLEBOT_LIVE") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def deployed_commit():
    """'abc1234 subject' of HEAD of the live checkout, or 'unknown'."""
    out = git_lines(live_checkout(), "log", "-1", "--abbrev=7", "--format=%h %s")
    return out[0] if out else "unknown"


def body_for(a, sts, prs, rs=None):
    state = a.state
    rs = rs or {}
    log = rs.get("log") or {}
    out = ["# noodlebot log %s: %s%s" % (log.get("date") or now().strftime("%Y-%m-%d"), a.repo,
                                       " (noodlebot %s)" % a.version if a.version else ""), "",
           "_Updated %s by the scheduler loop (within a minute of a change; when nothing changes, every 15 minutes). If this is more than ~20 minutes old, "
           "the loop is not running._" % local(), "",
           "**Deployed:** `%s`" % deployed_commit()]
    rline = reviewer_line(a)
    if rline:
        out += ["", rline]
    if site_base(a):
        out[1:1] = ["", "**Status site:** [%s](%s/#/repo/%s) · [throttle](%s/#/throttle) · [activity](%s)" %
                    (a.repo, site_base(a), a.repo, site_base(a), activity_link(a))]
    if log.get("prev"):
        out.append("")
        out.append("Previous day's log: #%s" % log["prev"])
    out += [""] + usage_lines(state, a)
    rev = review_lines(a)
    if rev:
        out += ["## Open PRs", ""] + rev + [""]
    out += ["## Waiting on you"]
    items = waiting_items(a, sts, prs, rs)
    out += items or ["- nothing"]

    out += ["", "## Sessions (%d running)" % len(sts),
            "", "_Costs are the CLI's list-price estimate, not the bill._"]
    many = len(sts) > 1
    for n, pid, started in sts:
        label = "triage of %s" % n if n.startswith("#") else link_nodes(a, n)
        mins = max(0, int((now().timestamp() - started) // 60))
        starts = (open(os.path.join(tdir(state, n), "starts")).read().strip()
                  if has(state, n, "starts") else "?")
        line = "### %s, running for %dh%02dm (start %s of 2, pid %s)" % (label, mins // 60, mins % 60, starts, pid)
        if n in prs:
            line += ", PR #%s" % prs[n]
        evs = harness.events(tdir(state, n), write=False)   # once for the cost and the narration
        line += ", " + cost_text(tdir(state, n), evs)
        out += ["", line]
        texts, agent = narration(tdir(state, n), evs)
        if agent:
            out += ["", "Now running subagent: **%s**" % agent]
        out += [""] + (["> %s" % t for t in texts[-4 if many else -8:]] or ["> (nothing yet)"])
        commits = [] if "#" in n else git_lines(os.path.join(a.worktrees, n), "log", "--oneline",
                                                         "-3" if many else "-8", "origin/main..HEAD")
        if commits:
            out += ["", "Latest commits:", ""] + ["- `%s`" % c for c in commits]
    if not sts:
        out.append("No session running.")

    out += ["", "---", "Answer a question on the unit's issue (the link is in its item above) in plain words (e.g. "
            "\"Q1 approve, Q2 as recommended\"). Only %s's replies count; if more than one unit on that issue is "
            "waiting, start with its ID or issue number. A reply here still works if it starts with the ID "
            "prefix, e.g. `B03: ...` or `#46: ...`. Hand an issue to the bot by adding the `noodlebot` label "
            "(only labels you add count). Closing this issue is fine: the loop opens a new one." % a.owner]
    return "\n".join(out) + "\n"


LOG_TITLE = re.compile(r"^noodlebot log (\d{4}-\d\d-\d\d)$")


def log_issues(a, state):
    """[(date, number)] of the issues labelled `noodlebot-status` whose title is a day's log title, newest date first."""
    found = a.forge.issue_list(label=LABEL, state=state)
    out = [(LOG_TITLE.match(i["title"]).group(1), i["number"]) for i in found
           if not i["is_pr"] and LOG_TITLE.match(i["title"])]
    return sorted(out, reverse=True)


def find_issue(a, rs):
    """(number, new) of today's log issue: the recorded one while open, else the open one with today's title, else a
    new one (label created if needed) linking the previous day's. Recorded in rs["log"] and rs["issue"]."""
    today = a.today
    log = rs.get("log") or {}
    n = rs.get("issue")
    if n and log.get("date") == today and log.get("issue") == n:
        try:
            st = a.forge.issue_view(number=n)["state"]
            if st == "open":
                return n, False
            if st == "closed" and (rs.get("roll") or {}).get("old") != n:  # the owner closed today's issue: a new one, linked from it
                park_link(rs)
                rs["roll"] = {"old": n, "date": today, "summary": True, "closed": True}
                a.save()
        except forge.ForgeError:
            pass
    roll = rs.get("roll") or {}
    prev = roll.get("old") or next((num for d, num in log_issues(a, "all") if d < today), None)
    for i in a.forge.issue_list(label=LABEL, state="open"):
        if not i["is_pr"] and i["title"] == "noodlebot log " + today:
            if log.get("date") == today and log.get("issue") == i["number"]:
                rs["issue"] = i["number"]  # the one we recorded (its read failed): keep its overview state
                a.save()
                return i["number"], False
            rs["log"], rs["issue"] = {"date": today, "issue": i["number"], "prev": prev, "overview": True}, i["number"]
            adopt(a, rs, i["number"], False)
            a.save()  # found, not opened by us: no overview
            return i["number"], True
    try:
        a.forge.label_ensure(name=LABEL, color="5319e7", description="Kept up to date by the noodlebot scheduler")
    except forge.ForgeError as e:
        if e.status != 422:  # an existing label (422) is no failure
            raise
    issue = a.forge.issue_create(title="noodlebot log " + today, labels=[LABEL],
                                 body="Starting up..." + ("\n\nPrevious day's log: #%s" % prev if prev else ""))
    rs["log"], rs["issue"] = {"date": today, "issue": issue["number"], "prev": prev, "overview": False}, issue["number"]
    adopt(a, rs, issue["number"], True)
    a.save()
    return issue["number"], True


def adopt(a, rs, number, pin):
    """A new log issue is today's: queue its pin (when opened by us) and the unpin of the one it replaces, and note it in
    the rollover's record. Saved by the caller, with rs["log"]."""
    roll = rs.get("roll")
    pins = rs.setdefault("pins", [])
    if roll and not roll.get("new"):
        roll["new"] = number
        pins.append({"op": "unpin", "number": roll["old"]})  # before the pin: GitHub allows three
    if pin:
        pins.append({"op": "pin", "number": number})


def run_pins(a, rs):
    """Try each queued pin and unpin once. A refusal (the pin cap, no permission) is logged and dropped; a server error
    or timeout is tried again on the next run (twice at most). Nothing else depends on it."""
    left = []
    for p in rs.get("pins") or []:
        if not a.forge.has("pin"):  # the forge cannot pin: nothing to try, nothing to log per issue
            continue
        try:
            (a.forge.issue_pin if p["op"] == "pin" else a.forge.issue_unpin)(number=p["number"])
        except Exception as e:
            print("report.py: %s of #%s failed: %s" % (p["op"], p["number"], e), file=sys.stderr)
            if re.search(r"HTTP 5\d\d|timed out|Timeout", str(e)) and p.get("tries", 0) < 2:
                p["tries"] = p.get("tries", 0) + 1
                left.append(p)
    rs["pins"] = left
    a.save()


def rollover(a, rs):
    """The first run on a date after the open log issue's: one summary of that day on it, then close it. Each step is
    recorded in the roll (rs["roll"]; rs["parked"] for a roll still unfinished at the next midnight) so that a failed run
    finishes the rest on the next, repeating none (the new issue, its link on the old one and the pins follow in
    find_issue, finish_roll and run_pins)."""
    log = rs.get("log") or {}
    roll = rs.get("roll")
    if roll and roll.get("new") and log.get("issue") == roll["new"] and log.get("date", a.today) < a.today:
        park_link(rs)  # still unfinished at the next midnight: keep it apart, start the pending day's rollover
        roll = None
    if roll is None:
        if log.get("issue") and log.get("date") and log["date"] < a.today:
            roll = rs["roll"] = {"old": log["issue"], "date": log["date"]}
            a.save()
    for r in list(rs.get("parked") or []) + ([roll] if roll else []):
        try:
            roll_steps(a, rs, r)
        except Exception as e:  # another roll's steps do not depend on this one's
            a.errors.append(str(e))


def roll_steps(a, rs, roll):
    """The summary of the roll's own day on its old issue, then the close, each once."""
    if not roll.get("summary"):
        try:
            comment(a, roll["old"], "\n".join(["## End-of-day summary, %s" % roll["date"], ""] +
                                              summary_lines(a, rs, roll["date"], "The day") + [""]))
        except forge.ForgeError as e:
            if not gone(e):
                raise
            print("report.py: issue #%s is gone; no summary on it" % roll["old"], file=sys.stderr)
        roll["summary"] = True
        a.save()
    if not roll.get("closed"):
        try:
            a.forge.issue_close(number=roll["old"])
        except forge.ForgeError as e:
            if not gone(e):
                raise
            print("report.py: issue #%s is gone; not closed" % roll["old"], file=sys.stderr)
        roll["closed"] = True
        a.save()


def gone(e):
    return bool(re.search(r"HTTP (404|410)", str(e)))


def park_link(rs):
    """Move a rollover that has a new issue but is not finished (summary, close, link) to rs["parked"], where rollover and
    finish_roll complete it, whatever the roll of a later day."""
    roll = rs.get("roll")
    if roll and roll.get("new") and not (roll.get("summary") and roll.get("closed") and roll.get("linked")):
        rs.setdefault("parked", []).append(roll)
        rs.pop("roll", None)


def put_link(a, old, new):
    try:
        comment(a, old, "Next log issue: #%s" % new)
    except forge.ForgeError as e:
        if not gone(e):
            raise
        print("report.py: issue #%s is gone; no link on it" % old, file=sys.stderr)


def finish_roll(a, rs):
    """Put the link to the new issue on the old one, once, when the roll's summary and close are done; then that
    rollover is done."""
    for roll in list(rs.get("parked") or []) + ([rs["roll"]] if rs.get("roll") else []):
        if not roll.get("new") or not (roll.get("summary") and roll.get("closed")):
            continue
        try:
            if not roll.get("linked"):
                put_link(a, roll["old"], roll["new"])
                roll["linked"] = True
                a.save()
            if roll is rs.get("roll"):
                rs.pop("roll", None)
            else:
                rs["parked"].remove(roll)
            a.save()
        except Exception as e:
            a.errors.append(str(e))
    if not rs.get("parked"):
        rs.pop("parked", None)


def close_old_status(a, rs, log_issue):
    """Close each open `noodlebot-status` issue that is not a log issue (the old sticky one), once, with one comment linking
    today's log issue; the owner's answers on it are taken while its question is open (take_old_answers)."""
    old = rs.setdefault("old_status", {})
    for i in a.forge.issue_list(label=LABEL, state="open"):
        n = i["number"]
        if i["is_pr"] or LOG_TITLE.match(i["title"]) or n == log_issue:
            continue
        try:
            st = old.setdefault(str(n), {})
            if not st.get("commented"):
                c = comment(a, n, "This status issue is replaced by the daily log, #%s. Closing it. A reply that starts with a "
                            "unit's ID still works here while that unit's question was asked here and is open; "
                            "otherwise answer on the unit's issue or on the log issue." % log_issue)
                st.update({"commented": True, "cursor": c.get("id") or 0, "since": c.get("created_at") or ""})
                a.save()
            if not st.get("closed"):
                a.forge.issue_close(number=n)
                st["closed"] = True
                rs.setdefault("pins", []).append({"op": "unpin", "number": n})
                a.save()
                run_pins(a, rs)
        except Exception as e:
            a.errors.append(str(e))


def take_old_answers(a, rs):
    """The owner's new prefixed comments on a closed old status issue (rs["old_status"]) or an earlier log issue
    (rs["old_logs"]): recorded as an answer only when the question the prefix names was posted on that issue
    (rs["qissue"]) and is still open; refused, with a reply, otherwise. An earlier log issue is kept only while an open
    question was posted on it; an issue that is gone (404/410) is dropped."""
    held = {(rs.get("qissue") or {}).get(n) for n in waiting(a.state) if n in (rs.get("questions") or {})
            and rs["questions"][n] == mtime_key(os.path.join(tdir(a.state, n), "QUESTION.md"))}
    logs = rs.get("old_logs") or {}
    for num in [n for n in logs if int(n) not in held]:
        logs.pop(num)
        a.save()
    for key in ("old_status", "old_logs"):
        for num, st in sorted((rs.get(key) or {}).items()):
            if st.get("cursor") is None:
                continue
            try:
                take_old_comments(a, rs, num, st)
            except Exception as e:
                if gone(e):
                    print("report.py: issue #%s is gone; its answers are no longer read" % num, file=sys.stderr)
                    rs[key].pop(num, None)
                    a.save()
                else:
                    a.errors.append(str(e))


def from_owner(a, c):
    """True for a comment by the owner (not a bot), as the forge says who is the owner."""
    return not c["author"]["is_bot"] and c["author"]["login"] == a.owner and c["author"]["is_owner"]


def take_old_comments(a, rs, num, st):
    comments = a.forge.issue_comments(number=int(num), **({"since": st["since"]} if st.get("since") else {}))
    for c in sorted(comments, key=lambda c: c["id"]):
        if c["id"] <= st["cursor"]:
            continue
        text = c["body"]
        if from_owner(a, c):
            m = ID_PREFIX.match(text)
            node = m.group(1) if m else None
            q = os.path.join(tdir(a.state, node), "QUESTION.md") if node and node in nodes(a.state) else None
            live = bool(q) and node in waiting(a.state) and (rs.get("qissue") or {}).get(node) == int(num) \
                and (rs.get("questions") or {}).get(node) == mtime_key(q)
            if live:
                what = record_answer(a, rs, node, c, text)
                comment(a, num, "Recorded as %s's ANSWER.md%s." % (node, "" if what is None else "; " + what))
            else:
                comment(a, num, "Not recorded as an answer: this issue is closed, and %s. Answer on the unit's issue "
                        "or on the log issue (#%s)." % ("no reply starting with a unit's ID" if not node else
                        "%s has no question asked here that is still open" % node, rs.get("issue")))
        st["cursor"], st["since"] = c["id"], c["created_at"] or ""
        a.save()


def day_summary(a, date):
    """(tasks whose session ended on the local date, their summed total cost) from status.log; the cost is each task's
    latest total, so a task that ended twice counts once."""
    ended = set()
    for l in read_lines(os.path.join(a.state, "status.log")):
        stamp, what = event_text(l)
        m = re.search(r"session ([A-Z][0-9][0-9]) ended|triage of (#\d+) (?:ended|done)|update of (PR #\d+) ended", what)
        if m and local_date(stamp) == date:
            ended.add(m.group(1) or m.group(2) or m.group(3))
    cost = 0.0
    for t in ended:
        if harness.target_launch(tdir(a.state, t)) is not None:   # C06-AC-3: a target session is not in the list-price total
            continue
        ct = cost_turns(tdir(a.state, t))
        cost += ct[0] if ct else 0.0
    return sorted(ended), cost


def target_day(a, tasks):
    """C06-AC-3: the target sessions among tasks, as {"usd": their target-priced total (a Decimal), "subscription": how
    many are subscription sessions, "unknown": how many metered ones have an attempt that is not priced, or no attempt};
    None when none of the tasks is a target session."""
    from decimal import Decimal   # lazy: only a day with a target session sums amounts
    out = None
    for t in tasks:
        d = tdir(a.state, t)
        launch = harness.target_launch(d)
        if launch is None:
            continue
        if out is None:
            out = {"usd": Decimal(0), "subscription": 0, "unknown": 0}
        if launch["billing"] == "subscription":
            out["subscription"] += 1
            continue
        try:
            recs = harness.target_billing(d)
        except Exception:
            recs = []
        if not recs or not all(priced_record(r) for r in recs):
            out["unknown"] += 1
        out["usd"] += sum((Decimal(r["usd"]) for r in recs if priced_record(r)), Decimal(0))
    return out


def merged_on(a, date):
    """PR numbers merged on the local date: the loop's closed-prs.tsv ("<n> <branch> <closedAt> <merged>")."""
    return sorted(int(w[0]) for w in tsv(a, "closed-prs.tsv")
                  if len(w) > 3 and w[0].isdigit() and w[3] == "true" and local_date(w[2]) == date)


def failed_on(a, date):
    """Units whose session ended on the local date with the loop writing FAILED (status.log)."""
    out = set()
    for l in read_lines(os.path.join(a.state, "status.log")):
        stamp, what = event_text(l)
        m = re.search(r"session ([A-Z][0-9][0-9]) ended|triage of (#\d+) (?:ended|done)|update of (PR #\d+) ended", what)
        if m and ("wrote FAILED" in what or "held by FAILED" in what) and local_date(stamp) == date:
            out.add(m.group(1) or m.group(2) or m.group(3))
    return sorted(out)


def summary_lines(a, rs, date, label):
    """One day's summary, for the closing summary and for the morning overview: the sessions that ended and their summed
    cost, the PRs merged and opened that day, the units that wrote FAILED. PRs opened are those seen open (rs["pr_opened"],
    recorded each run from the open PR list with GitHub's created_at)."""
    tasks, cost = day_summary(a, date)
    merged = merged_on(a, date)
    opened = sorted(int(n) for n, d in (rs.get("pr_opened") or {}).items() if d == date)
    failed = failed_on(a, date)
    nums = lambda ns: ", ".join("#%d" % n for n in ns) or "none"
    head = "**%s (%s):** " % (label, date) + \
        ("%d session%s ended (%s), $%.2f total cost (list-price estimate)." %
         (len(tasks), "" if len(tasks) == 1 else "s", ", ".join(tasks), cost) if tasks else "no session ended.")
    tgt = target_day(a, tasks)   # C06-AC-3: the target sessions, apart from the list-price total; absent with none
    if tgt is not None:
        head += " Target-priced (metered): $%.2f; subscription sessions: %d; unknown: %d." % (
            float(tgt["usd"]), tgt["subscription"], tgt["unknown"])
    return [link_nodes(a, l) for l in [head, "", "- PRs merged: " + nums(merged), "- PRs opened: " + nums(opened),
                                       "- Units that wrote FAILED: " + (", ".join(failed) or "none")]]


def ready_next(a, prs):
    """['ID name', ...]: the nodes ready.py would start next (all of them, in graph order), [] when it cannot tell."""
    graph = os.path.join(a.state, "graph.yaml")
    if not os.path.exists(graph):
        return []
    try:
        cmd = [sys.executable, "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)), "ready.py"),
               "--graph", graph, "--markers", os.path.join(a.state, "node"), "--all",
               "--merged-prs", os.path.join(a.state, "merged-prs.txt")]
        if os.path.exists(os.path.join(a.state, "subjects.txt")):
            cmd += ["--subjects", os.path.join(a.state, "subjects.txt")]
        for i in sorted(merged_ids(a.state, graph_nodes(a.state))):
            cmd += ["--merged", i]
        for i in sorted(prs):
            cmd += ["--open", i]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        if r.returncode != 0:
            print("report.py: ready.py failed: %s" % r.stderr.strip()[:200], file=sys.stderr)
            return []
        return [l.strip() for l in r.stdout.splitlines() if l.strip()]
    except (OSError, subprocess.TimeoutExpired) as e:
        print("report.py: ready.py failed: %s" % e, file=sys.stderr)
        return []


def pct_text(n, d):
    """The share n/d with at most one decimal ('50%', '33.3%'); 'n/a' when d is 0 (no figure, not 0)."""
    if not d:
        return "n/a"
    s = "%.1f" % (100.0 * n / d)
    return (s[:-2] if s.endswith(".0") else s) + "%"


def share_text(n, d):
    """'<pct> (<n>/<d>)': a share with its counts."""
    return "%s (%d/%d)" % (pct_text(n, d), n, d)


def model_line(g):
    """One implementer model's line of the weekly figures (C04-AC-6), from its attempt_stats.py group."""
    first, s, c = g["first_attempt_pass_rate"], g["slices"], g["cost"]
    fails = " / ".join("%s %s" % (r, share_text(g["fail"][r]["count"], g["fail"][r]["total"]))
                       for r in ("gate_failed", "review_rejected", "abandoned"))
    mean = "n/a" if c["mean_usd"] is None else "$%.2f" % c["mean_usd"]
    line = ("- %s: first attempt %s, fail %s, reached attempt 4 %s, stopped %s, "
            "%s per completed slice (%d slices, %d unknown cost), %d slices")
    return line % (g["model"], share_text(first["green"], first["total"]), fails,
                   share_text(s["reached_4"]["count"], s["count"]), share_text(s["stopped"]["count"], s["count"]),
                   mean, c["known"], c["unknown"], s["count"])


def weekly_lines(a, date):
    """The 'Models & attempts' block of a Monday's overview (C04-AC-6), as lines after the summary: the heading for the 7
    days before the date, one line per implementer model of this repository's own ledger (in the state folder), or 'no
    role runs recorded'. Nothing when the figures cannot be had: stderr gets one line and the overview goes without them."""
    day = datetime.strptime(date, "%Y-%m-%d")
    since, until = [(day - timedelta(days=k)).strftime("%Y-%m-%d") for k in (7, 1)]
    try:
        import attempt_stats   # imported here: the loop fixtures copy report.py without it, and only a Monday needs it
        repo = attempt_stats.canonical_repo(a.repo)
        configured = attempt_stats.repo_list(os.path.expanduser("~"))
        if repo not in configured:
            configured.append(repo)
        root = os.path.abspath(os.environ.get("NOODLEBOT_DATA")
                               or os.path.join(os.path.expanduser("~"), ".local/share/noodlebot"))
        obj = attempt_stats.stats(root, [repo], since, until, state_dirs={repo: a.state},
                                  ownership_repos=configured)
    except Exception as e:
        print("report.py: models & attempts left out: %s" % " ".join(str(e).split())[:200], file=sys.stderr)
        return []
    if repo in obj["skipped"]["ledgers"]:
        print("report.py: models & attempts left out: the ledger of %s cannot be read" % repo, file=sys.stderr)
        return []
    rows = sorted((g for g in obj["groups"] if g["repo"] == repo and g["role"] == "implementer" and g["model"] != "all"),
                  key=lambda g: g["model"])
    return ["", "**Models & attempts, %s to %s:**" % (since, until), ""] + ([model_line(g) for g in rows] or
                                                                             ["no role runs recorded"])


def post_overview(a, rs, issue, prs):
    """The log issue's first comment, once: the previous day's summary, on a Monday the models and attempts of the last 7
    days (C04-AC-6), what waits on the owner, the nodes ready next."""
    log = rs["log"]
    prev_date = (datetime.strptime(log["date"], "%Y-%m-%d") - timedelta(days=1)).strftime("%Y-%m-%d")
    out = ["## Morning overview, %s" % log["date"], ""] + summary_lines(a, rs, prev_date, "Yesterday")
    if datetime.strptime(log["date"], "%Y-%m-%d").weekday() == 0:
        out += weekly_lines(a, log["date"])
    if log.get("prev"):
        out += ["", "Previous day's log: #%s" % log["prev"]]
    try:
        items = waiting_items(a, sessions(a.state), prs, rs) or ["- nothing"]
    except Exception as e:  # the body shows the failure too; the overview is still posted
        items = ["- (cannot be listed: %s)" % str(e)[:200]]
    out += ["", "**Waiting on you:**", ""] + items
    ready = ready_next(a, prs)
    out += ["", "**Ready to start next:**", ""] + (["- " + link_nodes(a, r) for r in ready] or ["- nothing"])
    comment(a, issue, "\n".join(out) + "\n")
    log["overview"] = True
    a.save()


def signed(a, text):
    return text.rstrip("\n") + "\n\n" + a.signature + "\n" if a.signature else text


def leave_to_pickup(a, issue, c, where, reply):
    """With --pickup: the owner comment c that report.py cannot place is written to DIR/pickup/pending/<id>.json with the reply
    it would have posted (pickup.py replies once); returns True. Without --pickup: False, and the caller replies as always."""
    if not getattr(a, "pickup", False):
        return False
    d = os.path.join(a.state, "pickup", "pending")
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, "%d.json" % c["id"])
    if not os.path.exists(path):
        with open(path + ".tmp", "w") as f:
            json.dump({"id": c["id"], "url": c["url"], "issue": int(issue), "where": where, "created_at": c["created_at"],
                       "author": c["author"], "body": c["body"], "reply": reply}, f, indent=1)
        os.replace(path + ".tmp", path)
    return True


def comment(a, issue, text):
    room = MAX_COMMENT - (len(a.signature) + 4 if a.signature else 0)
    if len(text) > room:
        text = text[:room] + "\n\n(cut here: too long for one comment)"
    text = signed(a, text)
    return a.forge.issue_comment(number=int(issue), body=text)


def spec_info(a, node):
    """(name or None, [Resolves issue numbers]) of node's spec on origin/main of the clone; (None, []) when unreadable."""
    names = [l for l in git_lines(a.clone, "ls-tree", "--name-only", "origin/main", "nodes/")
             if re.match(r"nodes/%s-.*\.md$" % re.escape(node), l)]
    name, issues = None, []
    if names:
        f = sorted(names)[0]
        name = f[len("nodes/%s-" % node):-len(".md")]
        for l in git_lines(a.clone, "show", "origin/main:" + f):
            if l.startswith("**Resolves:**"):
                issues = [int(x) for x in re.findall(r"#(\d+)", l)]
                break
    if name is None:
        name = next((n["name"] for n in graph_nodes(a.state) if n["id"] == node), None)
    return name, issues


def adopt_issue(a, rs):
    """The number of the "Adopt <name>" issue: the recorded one, else an open one of that title, else a new one."""
    if isinstance(rs.get("adopt_issue"), int):
        return rs["adopt_issue"]
    for t in nodes(a.state):  # recorded by an earlier unit (report.json lost)
        if t.startswith("adopt/"):
            try:
                n = int(open(os.path.join(tdir(a.state, t), "issue")).read().split()[0])
                break
            except (OSError, ValueError, IndexError):
                pass
    else:
        n = None
    if n is None:
        title = "Adopt %s" % a.repo.split("/")[-1]
        try:
            a.forge.label_ensure(name=UNIT_LABEL, color="0e8a16", description="A unit of noodlebot work, while it is built")
        except forge.ForgeError:
            pass  # exists already, or labels.py ensures it
        for i in a.forge.issue_list(label=UNIT_LABEL, state="open"):
            if i["title"] == title and UNIT_LABEL in i["labels"] and not i["is_pr"]:
                n = i["number"]
                break
        if n is None:
            n = a.forge.issue_create(
                title=title, labels=[UNIT_LABEL],
                body=signed(a, "Home of the adoption of this repository: the scheduler loop posts the milestones and questions "
                               "of its adoption units (the first spec PR, the areas, the plan) here. The loop closes this issue "
                               "once the plan PR is merged."))["number"]
    rs["adopt_issue"] = n
    a.save()
    return n


def home_issue(a, rs, task):
    """The unit's home issue number: the recorded one, else decided (and for a Build issue created) and recorded."""
    if pr_node(a.state, task):  # a node-PR update has no issue of its own: its node's
        return home_issue(a, rs, pr_node(a.state, task))
    if task.startswith("PR #"):  # a spec-PR feedback unit: decided from its branch, never recorded
        return pr_home(a.state, task)
    f = os.path.join(tdir(a.state, task), "issue")
    try:
        return int(open(f).read().split()[0])
    except (OSError, ValueError, IndexError):
        pass
    if task.startswith("adopt/"):  # every adoption unit has the one "Adopt <name>" issue
        n = adopt_issue(a, rs)
    elif task.startswith("#"):
        n = int(task[1:])
    else:
        name, issues = spec_info(a, task)
        if issues:
            n = issues[0]
        else:
            title = "Build %s%s" % (task, " " + name if name else "")
            if not getattr(a, "unit_label", False):
                a.unit_label = True
                try:
                    a.forge.label_ensure(name=UNIT_LABEL, color="0e8a16", description="A unit of noodlebot work, while it is built")
                except forge.ForgeError:
                    pass  # exists already, or labels.py ensures it
            spec = "`nodes/%s-%s.md`" % (task, name) if name else "its spec"
            n = None  # a POST that failed after GitHub created the issue must not lead to a second one
            for i in a.forge.issue_list(label=UNIT_LABEL, state="open"):
                if i["title"] == title and UNIT_LABEL in i["labels"] and not i["is_pr"]:
                    n = i["number"]
                    break
            if n is None:
                n = a.forge.issue_create(
                    title=title, labels=[UNIT_LABEL],
                    body=signed(a, "Home of node %s: the scheduler loop posts its milestones here (start, questions, PR, CI, "
                                   "result). Its spec is %s on the main branch. The loop closes this issue once "
                                   "the node is merged." % (task, spec) +
                                ("\n\n" + site_line(a, task) if site_base(a) else "")))["number"]
    os.makedirs(os.path.dirname(f), exist_ok=True)
    with open(f + ".tmp", "w") as fh:
        fh.write("%d\n" % n)
    os.replace(f + ".tmp", f)
    return n


def milestone(a, rs, task, key, stage, body=""):
    """Post one milestone comment on the unit's home issue, once per key (recorded in report.json after the post)."""
    if task.startswith("PR #") and not pr_feedback(a.state, task) and \
            not (pr_node(a.state, task) and key.split(":")[0] in ("question", "answer")):
        return  # a spec-PR update is not a unit: no issue; a node-PR update posts only its question and answer, on its node's
    u = rs.setdefault("units", {}).setdefault(task, {})
    done = u.setdefault("done", [])
    if key in done:
        return
    issue = home_issue(a, rs, task)
    text = "**Stage:** " + link_nodes(a, stage)
    if not u.get("intro") and site_base(a) and task.startswith("#"):
        text += "\n\n" + site_line(a, task)
    if not u.get("intro") and not task.startswith("#") and not task.startswith("PR #") and not task.startswith("adopt/"):
        resolves = spec_info(a, task)[1]
        if resolves and site_base(a):
            text += "\n\n" + site_line(a, task)
        others = [i for i in resolves if i != issue]
        if others:
            text += "\n\nAlso on this node's Resolves line: " + ", ".join("#%d" % i for i in others) + "."
    if body:  # a question's body is copied from the session's QUESTION.md: its caller links its own lines
        text += "\n\n" + (body if key.startswith("question:") else link_nodes(a, body))
    c = comment(a, issue, text)
    u["intro"] = True
    if c.get("created_at") and not u.get("first_at"):
        u["first_at"] = c["created_at"]
    if key.startswith("question:"):  # where the owner's answer on the unit's issue is taken from
        u["qc"] = {"key": key, "id": c.get("id"), "url": c.get("url"), "at": c.get("created_at")}
    done.append(key)
    a.save()


def flush(a, rs):
    """Post the queued milestones; one that fails stays queued and is logged at the end of the run."""
    left = []
    tried = a.__dict__.setdefault("failed_keys", set())
    for m in rs.get("pending", []):
        if not os.path.isdir(tdir(a.state, m["task"])):
            continue  # its unit is gone
        if (m["task"], m["key"]) in tried:  # failed earlier in this run: the next run retries it
            left.append(m)
            continue
        try:
            milestone(a, rs, m["task"], m["key"], m["stage"], m.get("body", ""))
        except Exception as e:
            a.errors.append(str(e))
            tried.add((m["task"], m["key"]))
            left.append(m)
    rs["pending"] = left
    a.save()


def queue(a, rs, task, key, stage, body=""):
    rs.setdefault("pending", []).append({"task": task, "key": key, "stage": stage, "body": body})
    a.save()


def mtime_key(path):
    return str(int(os.path.getmtime(path)))


def migrate(a, rs):
    """A report.json from before milestones: what is there now was seen; post no milestone for it."""
    units = rs.setdefault("units", {})
    for n in nodes(a.state):
        keys = []
        if has(a.state, n, "FAILED"):
            keys.append("failed:" + mtime_key(os.path.join(tdir(a.state, n), "FAILED")))
        if has(a.state, n, "QUESTION.md"):
            key = mtime_key(os.path.join(tdir(a.state, n), "QUESTION.md"))
            if rs.get("questions", {}).get(n) == key:  # only a question the old version posted
                keys.append("question:" + key)
        if keys:
            units.setdefault(n, {}).setdefault("done", []).extend(keys)
    if rs.get("m_offset") is None:
        rs["m_offset"] = rs.get("log_offset", 0)


START = re.compile(r"started (?:([A-Z][0-9][0-9]) \(|triage of (#\d+) |(adopt/[A-Za-z0-9][A-Za-z0-9._-]*) in )")
TRIAGE_DONE = re.compile(r"triage of (#\d+) done")


def collect_starts(a, rs):
    """Queue a milestone for each new `started` line of status.log (only whole lines after the last one read)."""
    log = os.path.join(a.state, "status.log")
    size = os.path.getsize(log) if os.path.exists(log) else 0
    off = rs.get("m_offset")
    if off is None:
        rs["m_offset"] = size  # first run: do not replay
        return
    if off > size:
        off = 0
    with open(log, "rb") as f:
        f.seek(off)
        data = f.read()
    end = data.rfind(b"\n") + 1
    pos = off
    for raw in data[:end].splitlines(keepends=True):
        line_off, pos = pos, pos + len(raw)
        what = event_text(raw.decode("utf-8", "replace").strip())[1]
        d = TRIAGE_DONE.match(what)
        if d:
            if not getattr(a, "pulls_ok", True):  # its spec PR cannot be told: read this line again next run
                end = line_off - off
                break
            pr = next((p for p in getattr(a, "pulls", []) if re.match(r"spec/triage-%s-" % d.group(1)[1:],
                                                                      p.get("head") or "")), None)
            queue(a, rs, d.group(1), "done:%d" % line_off, "triage done",
                  "The triage ended done." + (" Its spec PR: %s" % pr_link(pr) if pr else ""))
            continue
        m = START.match(what)
        if not m:
            continue
        task = m.group(1) or m.group(2) or m.group(3)
        k = re.search(r"\bstart (\d+) of (\d+)", what)
        count = "start %s of %s" % (k.group(1), k.group(2)) if k else "start count unknown"
        resumed = os.path.isdir(os.path.join(tdir(a.state, task), "answered"))
        if task.startswith("#") and resumed:
            stage = "triage resumed after your answer (%s)" % count
        elif task.startswith("#"):
            stage = "triage started (%s)" % count
        elif task.startswith("adopt/"):
            stage = "%s %s (%s)" % (task, "resumed after your answer" if resumed else "session started", count)
        elif resumed:
            stage = "resumed after your answer (%s)" % count
        else:
            stage = "session started (%s)" % count
        queue(a, rs, task, "start:%d" % line_off, stage)
    rs["m_offset"] = off + end
    a.save()


def post_failed(a, rs):
    for n in nodes(a.state):
        if n.startswith("PR #") or not has(a.state, n, "FAILED"):  # a spec-PR update is not a unit: no issue
            continue
        path = os.path.join(tdir(a.state, n), "FAILED")
        key = "failed:" + mtime_key(path)
        done = rs.setdefault("units", {}).setdefault(n, {}).setdefault("done", [])
        if key in done:
            continue
        if a.first_run:  # FAILED files from before the first run were seen, not new
            done.append(key)
            continue
        with open(path, errors="replace") as fh:
            why = fh.readline().strip() or "no reason given"
        try:
            milestone(a, rs, n, key, "FAILED, held until you delete its FAILED file", "Reason: %s" % why)
        except Exception as e:
            a.errors.append(str(e))


def post_oom(a, rs):
    """One milestone on the unit's home issue for each end of its session killed out of memory in its unit (the loop's stopped file
    says "out of memory in its unit (MemoryMax <ceiling>, rc N)"), once per stopped file."""
    for n in nodes(a.state):
        if n.startswith("PR #") or not has(a.state, n, "stopped"):
            continue
        path = os.path.join(tdir(a.state, n), "stopped")
        try:
            with open(path, errors="replace") as fh:
                why = fh.readline().strip()
        except OSError:
            continue
        m = re.search(r"out of memory in its unit \(MemoryMax (\S+), rc", why)
        if not m:
            continue
        key = "oom:" + mtime_key(path)
        done = rs.setdefault("units", {}).setdefault(n, {}).setdefault("done", [])
        if key in done:
            continue
        if a.first_run:  # ends from before the first run were seen, not new
            done.append(key)
            continue
        try:
            milestone(a, rs, n, key, "session killed out of memory (the unit's memory ceiling, MemoryMax %s, was reached)" % m.group(1),
                      "The kernel's out-of-memory killer ended its session in the unit's scope: MemoryMax %s. Stopped: %s" % (m.group(1), why))
        except Exception as e:
            a.errors.append(str(e))


def post_queued(a, rs):
    """One "queued for triage" milestone on each issue the owner labelled that has no triage started or done (issues.json,
    status.log) and none posted yet (rs["queued"]); the issue has no state folder yet, so it is posted directly."""
    try:
        listed = json.load(open(os.path.join(a.state, "issues.json"))).get("issues") or []
    except (OSError, ValueError, AttributeError):
        return
    log = "\n".join(read_lines(os.path.join(a.state, "status.log")))
    done = rs.setdefault("queued", [])
    for i in listed:
        n = i.get("number") if isinstance(i, dict) else None
        if not isinstance(n, int) or i.get("labelled") is not True or n in done:
            continue
        if re.search(r"started triage of #%d |triage of #%d done" % (n, n), log):
            continue
        try:
            what = start_clause(a, "#%d" % n, queued=True)
            # one already on the issue (report.json lost, or a post whose record failed): recorded, not posted again
            if any(c["body"].startswith("**Stage:** queued for triage") for c in
                   a.forge.issue_comments(number=n)):
                done.append(n)
                a.save()
                continue
            comment(a, n, "**Stage:** queued for triage\n\nThe triage is queued: %s." % what)
            done.append(n)
            a.save()
        except Exception as e:
            a.errors.append(str(e))


def post_spec_merged(a, rs):
    """One "spec PR #N merged; <start clause>" milestone on the home issue of each node whose WAITING-PR is merged."""
    for n in nodes(a.state):
        pr = None if not NODE.match(n) else spec_merged(a.state, n)
        key = "specpr:%s" % pr
        if not pr or key in rs.setdefault("units", {}).get(n, {}).get("done", []):
            continue
        try:
            milestone(a, rs, n, key, "spec PR #%s merged; %s" % (pr, start_clause(a, n, node=n)))
        except Exception as e:
            a.errors.append(str(e))


def record_answer(a, rs, node, c, text):
    """Write the node's ANSWER.md from the owner's comment and queue the answer-received milestone; returns the
    clause saying what the answer waits for (None for a triage)."""
    d = tdir(a.state, node)
    with open(os.path.join(d, "ANSWER.md.tmp"), "w") as f:
        f.write("# Answer to %s's QUESTION.md\n\nThe owner's answer, posted by %s on GitHub at %s: %s\n\n%s\n" %
                (node, a.owner, c["created_at"], c["url"], text))
    os.replace(os.path.join(d, "ANSWER.md.tmp"), os.path.join(d, "ANSWER.md"))
    a.answered = True
    what = None if node.startswith("PR #") else start_clause(a, node, answered=True)
    queue(a, rs, node, "answer:%s" % c["id"], "answer received" + (", " + what if what else ""),
          "The owner's answer was recorded: %s" % c["url"])
    flush(a, rs)
    return what


def home_units(a):
    """{issue number: [tasks]} for the units whose home issue is recorded."""
    out = {}
    for n in nodes(a.state):
        if pr_feedback(a.state, n):  # listed only while its question waits for an answer
            if n in waiting(a.state):
                out.setdefault(pr_home(a.state, n), []).append(n)
            continue
        if n.startswith("PR #") and not pr_node(a.state, n):
            continue
        try:
            d = tdir(a.state, pr_node(a.state, n) or n)
            out.setdefault(int(open(os.path.join(d, "issue")).read().split()[0]), []).append(n)
        except (OSError, ValueError, IndexError):
            pass
    return out


def finished(a, n):
    """A unit nothing more is expected from: no question, no session and, for a node, merged without a follow-up
    in progress; a triage once it ended done. A new QUESTION.md makes it unfinished again."""
    if held(a, n) or has(a.state, n, "session.pid") or has(a.state, n, "FAILED"):
        return False
    if n.startswith("PR #") or n.startswith("adopt/"):  # a node-PR update, an adoption unit: nothing more once it asks nothing
        return True
    if n.startswith("#"):  # done: its done line was seen (queued or posted)
        rs = getattr(a, "rs", None) or {}
        return any(k.startswith("done:") for k in rs.get("units", {}).get(n, {}).get("done", [])) or \
            any(m["task"] == n and m["key"].startswith("done:") for m in rs.get("pending", []))
    return is_merged(a.state, n)


def held(a, n):
    """A unit with an open or answered-but-unreleased question, or a follow-up in progress: its issue stays open."""
    return has(a.state, n, "QUESTION.md") or has(a.state, n, "FOLLOWUP")


ID_PREFIX = re.compile(r"\s*\**(PR #\d+|#\d+|[A-Z][0-9][0-9]|adopt/[A-Za-z0-9][A-Za-z0-9._-]*)\**\s*[:\-]")


def pr_homes(a):
    """The PR numbers that are the home of their own feedback unit: the owner's comments there are feedback."""
    return {pr_home(a.state, n) for n in nodes(a.state) if pr_feedback(a.state, n) and pr_home(a.state, n) == int(n[4:])}


def take_home_answers(a, rs, status_issue):
    """The owner's new comments on the units' home issues: the answer to the one open question there, with a +1;
    a reply only when none is open, or several are and the comment does not start with one's ID."""
    seen = rs.setdefault("home", {})
    on_pr = pr_homes(a)
    for issue, tasks in sorted(home_units(a).items()):
        st = seen.get(str(issue))
        for rid in list((st or {}).get("react", [])):  # a failed +1 is retried even when the unit is finished
            try:
                a.forge.issue_react(comment=int(rid))
                st["react"].remove(rid)
                a.save()
            except forge.ForgeError as e:
                a.errors.append(str(e))
        tasks = [t for t in tasks if not finished(a, t)]
        if issue == status_issue or not tasks:
            continue
        units = rs.get("units", {})
        floor = min([units[t]["first_at"] for t in tasks if units.get(t, {}).get("first_at")] or [""])
        try:
            since = (st or {}).get("since") or floor
            comments = a.forge.issue_comments(number=int(issue), **({"since": since} if since else {}))
            if st is None:
                st = seen[str(issue)] = {"id": 0}
                if not floor:  # nothing of ours was posted there yet: do not replay
                    st["id"] = max([c["id"] for c in comments] or [0])
                    a.save()
                    continue
            for c in sorted(comments, key=lambda c: c["id"]):
                if c["id"] <= st["id"]:
                    continue
                text = c["body"]
                if from_owner(a, c) and (c["created_at"] or "") > floor:
                    pending = [t for t in tasks if t in waiting(a.state)]
                    opened = [t for t in pending if (units.get(t, {}).get("qc") or {}).get("key") ==
                              "question:" + mtime_key(os.path.join(tdir(a.state, t), "QUESTION.md"))]
                    def after(t):  # posted after the unit's question: by comment id when known, else by time
                        qc = units[t]["qc"]
                        return c["id"] > qc["id"] if isinstance(qc.get("id"), int) else (qc.get("at") or "") < c["created_at"]
                    cands = [t for t in opened if after(t)]
                    m = ID_PREFIX.match(text)
                    if issue in on_pr and not cands:
                        pass  # a comment on a bot PR is feedback, not a stray answer
                    elif not pending:
                        txt = "Not recorded as an answer: no question is waiting on this issue."
                        leave_to_pickup(a, issue, c, "home", txt) or comment(a, issue, txt)
                    elif len(cands) > 1 and not (m and m.group(1) in cands):
                        txt = ("Not recorded as an answer: more than one unit is waiting on this issue (%s). "
                               "Start the reply with the ID of the one you answer, e.g. `%s: ...`." %
                               (", ".join(cands), cands[0]))
                        leave_to_pickup(a, issue, c, "home", txt) or comment(a, issue, txt)
                    elif cands and m and m.group(1) in nodes(a.state) and m.group(1) not in cands:
                        comment(a, issue, "Not recorded as an answer: %s has no question waiting on this issue (waiting here: %s)." %
                                (m.group(1), ", ".join(cands)))
                    elif cands:
                        node = m.group(1) if m and m.group(1) in cands else cands[0]
                        record_answer(a, rs, node, c, text)
                        try:
                            a.forge.issue_react(comment=c["id"])
                        except forge.ForgeError as e:
                            a.errors.append(str(e))
                            st.setdefault("react", []).append(c["id"])  # retried on the next run
                st["id"], st["since"] = c["id"], c["created_at"] or ""
                a.save()
        except Exception as e:  # retried on the next run, from this comment on
            a.errors.append(str(e))


def take_answers(a, rs, issue):
    seen = rs.get("comment_id", 0)
    comments = a.forge.issue_comments(number=int(issue), **({"since": rs["comment_since"]} if rs.get("comment_since") else {}))
    for c in sorted(comments, key=lambda c: c["id"]):
        if c["id"] <= seen:
            continue
        rs["comment_id"], rs["comment_since"] = c["id"], c["created_at"]
        if not from_owner(a, c):
            continue
        text = c["body"]
        open_q = waiting(a.state)
        m = ID_PREFIX.match(text)
        node = (m.group(1) if m.group(1) in open_q else None) if m else (open_q[0] if len(open_q) == 1 else None)
        if node is None and m and open_q:
            comment(a, issue, "Not recorded as an answer: %s is not waiting on a question (waiting: %s)." %
                    (m.group(1), ", ".join(open_q)))
            continue
        if node is None:
            txt = ("Not recorded as an answer: %s. Start the reply with the node's ID, e.g. `%s: ...`." %
                   ("no node is waiting on a question" if not open_q else
                    "more than one node is waiting (%s)" % ", ".join(open_q), open_q[0] if open_q else "B03"))
            (not m and leave_to_pickup(a, issue, c, "log", txt)) or comment(a, issue, txt)   # only an unprefixed one is pickup's
            continue
        what = record_answer(a, rs, node, c, text)
        if what is None:
            comment(a, issue, "Recorded as %s's ANSWER.md." % node)
        else:
            comment(a, issue, "Recorded as %s's ANSWER.md; %s." % (node, (node + " " + what) if what == "resumes within seconds" else what))


def post_events(a, rs, issue):
    log = os.path.join(a.state, "status.log")
    size = os.path.getsize(log) if os.path.exists(log) else 0
    off = rs.get("log_offset")
    if off is None or off > size:
        rs["log_offset"] = size if off is None else 0
        if off is None:
            return
        off = 0
    with open(log, "rb") as f:
        f.seek(off)
        data = f.read()
    end = data.rfind(b"\n") + 1  # only whole lines
    lines = [l for l in data[:end].decode("utf-8", "replace").splitlines() if EVENT.search(event_text(l)[1])]
    if lines:
        out = []
        for l in lines:  # a session's end: its total cost on its own line
            stamp, what = event_text(l)
            m = re.search(r"session ([A-Z][0-9][0-9]) ended|triage of (#\d+) (?:ended|done)|update of (PR #\d+) ended", what)
            task = m and (m.group(1) or m.group(2) or m.group(3))
            d = tdir(a.state, task) if task else None
            if d is not None and harness.target_launch(d) is not None:   # C06-AC-3: the target's billing, and its turns
                tail = " (%s)" % cost_text(d)
            else:
                ct = d is not None and cost_turns(d)
                tail = " (total $%.2f, %d turns)" % ct if ct else ""
            out.append("- `%s` %s" % (stamp, link_nodes(a, what)) + tail)
        text = "\n".join(out)
        comment(a, issue, text)
    rs["log_offset"] = off + end


def post_questions(a, rs, issue):
    posted = rs.setdefault("questions", {})
    for n in waiting(a.state):
        if n.startswith("PR #") and not pr_feedback(a.state, n) and not pr_node(a.state, n):  # a spec-PR update's question is not posted
            continue
        q = os.path.join(tdir(a.state, n), "QUESTION.md")
        key = mtime_key(q)
        if posted.get(n) == key and ("question:" + key) in rs.get("units", {}).get(n, {}).get("done", []):
            continue
        try:
            home = home_issue(a, rs, n)
            if ("question:" + key) not in rs.get("units", {}).get(n, {}).get("done", []):
                reopen(a, rs, home)
            if posted.get(n) != key and pr_node(a.state, n):
                posted[n] = key  # a node-PR update's question is only on its node's issue
            elif posted.get(n) != key:
                comment(a, issue, link_nodes(a, "## %s asks\n\nThe question is on #%d, the unit's issue; answer it there, or here "
                        "starting the reply with `%s:`.\n" % (n, home, n)))
                posted[n] = key
                rs.setdefault("qissue", {})[n] = issue  # where it was posted: an answer on a closed old issue counts only there
            milestone(a, rs, n, "question:" + key, "%s asks a question, waiting for your answer" % n,
                      "%s\n\n%s\n\n---\nTo answer, reply to this issue in plain words. Only %s's replies count.\n" %
                      (link_nodes(a, "## %s asks" % n), open(q).read().strip(), a.owner))
        except Exception as e:
            a.errors.append(str(e))


def pr_link(pr):
    return pr.get("url") or "#%s" % pr.get("number")


def tsv(a, name):
    return [l.split() for l in read_lines(os.path.join(a.state, name))]


def merged_numbers(a):
    """{node: [merged PR numbers]} from merged-prs.tsv."""
    out = {}
    for w in tsv(a, "merged-prs.tsv"):
        m = len(w) > 1 and w[0].isdigit() and re.match(r"node/([A-Z][0-9][0-9])-", w[1])
        if m:
            out.setdefault(m.group(1), []).append(int(w[0]))
    return out


def subject_numbers(a):
    """{node: PR number or None} for the nodes whose squash subject is in subjects.txt (the number from a trailing "(#N)")."""
    subjects = read_lines(os.path.join(a.state, "subjects.txt"))
    out = {}
    for n in graph_nodes(a.state):
        for s in subjects:
            if s.startswith("%s %s:" % (n["id"], n["name"])):
                m = re.search(r"\(#(\d+)\)\s*$", s)
                out[n["id"]] = int(m.group(1)) if m else out.get(n["id"])
                if m:
                    break
    return out


def merges_unknown(a):
    """True when merged-prs.tsv is empty although merges are known: from the subjects, or from a merged PR in closed-prs.tsv
    (a list made after it in the same tick, so left from an earlier one): the loop's gh pr list failed this tick."""
    if tsv(a, "merged-prs.tsv"):
        return False
    return any(len(w) > 3 and w[3] == "true" for w in tsv(a, "closed-prs.tsv")) or \
        bool(merged_ids(a.state, graph_nodes(a.state)))


def closed_unknown(a):
    """True when closed-prs.tsv is empty although merges are known (it lists the merged PRs too): its gh pr list failed."""
    return not tsv(a, "closed-prs.tsv") and bool(merged_ids(a.state, graph_nodes(a.state)))


def pr_events(a, rs=None):
    """[(node, key, kind, PR number or None)] for the merged and closed-without-merging PRs the loop recorded."""
    out, seen = [], set()
    unknown = merges_unknown(a)
    if not unknown:
        for node, nums in sorted(merged_numbers(a).items()):
            seen.add(node)
            out += [(node, "merged:%d" % n, "merged", n) for n in sorted(nums)]
        subj = subject_numbers(a)
        for node in sorted(merged_ids(a.state, graph_nodes(a.state)) - seen):  # merged by squash subject only
            done = ((rs or {}).get("units", {}).get(node, {}) or {}).get("done", [])
            n = subj.get(node)
            if n:
                if "merged" in done:
                    continue
                out.append((node, "merged:%d" % n, "merged", n))
            elif not any(k == "merged" or k.startswith("merged:") for k in done):
                out.append((node, "merged", "merged", None))
    for w in tsv(a, "closed-prs.tsv"):
        m = len(w) > 3 and w[0].isdigit() and w[3] == "false" and re.match(r"node/([A-Z][0-9][0-9])-", w[1])
        if m:
            out.append((m.group(1), "closed:%s" % w[0], "closed", int(w[0])))
    return out


def resolves_map(a):
    """{node: [issue numbers on its Resolves line]} for every node spec on origin/main of the clone."""
    out = {}
    for l in git_lines(a.clone, "grep", "--no-color", "-e", r"^\*\*Resolves:\*\*", "origin/main", "--", "nodes/"):
        m = re.match(r"origin/main:nodes/([A-Z][0-9][0-9])-[^:]*\.md:(.*)$", l)
        if m and m.group(1) not in out:
            out[m.group(1)] = [int(x) for x in re.findall(r"#(\d+)", m.group(2))]
    return out


def closing_candidates(a, rs):
    """({issue: [merged nodes it is a candidate of]}, resolves map): the home issue and Resolves issues of the merged nodes."""
    merged = merged_ids(a.state, graph_nodes(a.state))
    mine = [n for n in nodes(a.state) if NODE.match(n) and n in merged]
    if not mine:
        return {}, {}
    res = resolves_map(a)
    homes = {n: i for i, ts in home_units(a).items() for n in ts}
    out = {}
    for n in mine:
        for i in set(res.get(n, [])) | ({homes[n]} if n in homes else set()):
            out.setdefault(i, []).append(n)
    return out, res


def reopen(a, rs, issue):
    """Make a unit's home issue open for its new question (closed by the loop, or by someone else)."""
    cur = a.forge.issue_view(number=int(issue))
    if cur["is_pr"]:  # never reopen a PR: a closed PR home is skipped
        return
    if cur["state"] == "closed":
        a.forge.issue_reopen(number=int(issue))
    if (rs.get("closed") or {}).pop(str(issue), None) is not None:  # also the Adopt issue's record
        a.save()


def closable(a, issue, res, merged, homed):
    """True when every node resolving the issue is merged and no unit of it (a resolver or one homed there) holds it."""
    units = homed.get(issue, [])
    resolvers = {k for k, iss in res.items() if issue in iss} | {t for t in units if NODE.match(t)}
    return resolvers <= merged and not any(held(a, t) for t in resolvers | set(units))


def close_issues(a, rs):
    """Close the home issue and Resolves issues of the merged nodes, each with one comment naming the PR(s), once every node
    resolving the issue is merged and no unit holds it open; the first run after that holds."""
    if not rs.get("close_seed") or merges_unknown(a) or not git_lines(a.clone, "rev-parse", "--verify", "-q", "origin/main"):
        return  # not yet seeded, or the specs cannot be read (a Resolves issue could be closed too early)
    cands, res = closing_candidates(a, rs)
    if not cands:
        return
    merged = merged_ids(a.state, graph_nodes(a.state))
    nums, subj = merged_numbers(a), subject_numbers(a)
    closed = rs.setdefault("closed", {})
    homed = home_units(a)
    for issue in sorted(cands):
        c = closed.get(str(issue)) or {}
        if c.get("closed"):
            continue
        if not closable(a, issue, res, merged, homed):
            continue
        resolvers = {k for k, iss in res.items() if issue in iss} | {t for t in homed.get(issue, []) if NODE.match(t)}
        try:
            if not c.get("commented") and a.forge.issue_view(number=int(issue))["state"] == "closed":
                closed[str(issue)] = {"closed": True, "by_other": True}  # closed by someone already: left as they closed it
                a.save()
                continue
            if not c.get("commented"):
                prs = sorted({n for k in resolvers for n in nums.get(k) or ([subj[k]] if subj.get(k) else [])})
                what = ", ".join("PR #%d" % n for n in prs) if prs else "the node's PR"
                comment(a, issue, "**Stage:** merged, closing this issue\n\nMerged: %s. Closing this issue." % what)
                c = closed[str(issue)] = {"commented": True}
                a.save()
            a.forge.issue_close(number=int(issue))
            c["closed"] = True
            a.save()
        except Exception as e:
            a.errors.append(str(e))


def post_adopt_prs(a, rs):
    """Each adoption unit's spec PR (its WAITING-PR): a milestone once it waits for the owner, one once it is merged."""
    for n in nodes(a.state):
        if not n.startswith("adopt/"):
            continue
        pr = adopt_pr(a.state, n)
        if not pr.isdigit():
            continue
        done = rs.setdefault("units", {}).setdefault(n, {}).setdefault("done", [])
        merged = pr in read_lines(os.path.join(a.state, "merged-prs.txt"))
        try:
            for key, stage in (("waitpr:" + pr, "%s ended: spec PR #%s waits for you to merge" % (n, pr)),
                               ("specpr:" + pr, "spec PR #%s merged" % pr)):
                if key in done or (key.startswith("specpr") and not merged):
                    continue
                if key.startswith("waitpr") and merged:  # merged when first seen: only the merge is news
                    done.append(key)
                    continue
                if a.first_run:  # from before the first run: seen, not new
                    done.append(key)
                    continue
                milestone(a, rs, n, key, stage)
        except Exception as e:
            a.errors.append(str(e))


def close_adopt(a, rs):
    """Close the "Adopt <name>" issue with one comment naming the plan PR once the plan unit's PR (spec/adopt-plan) is merged."""
    if merges_unknown(a):
        return
    pr = adopt_pr(a.state, "adopt/plan")
    if not pr or pr not in read_lines(os.path.join(a.state, "merged-prs.txt")):
        return
    try:
        issue = int(open(os.path.join(tdir(a.state, "adopt/plan"), "issue")).read().split()[0])
    except (OSError, ValueError, IndexError):
        issue = rs.get("adopt_issue")
    if not pr or not isinstance(issue, int):
        return
    c = rs.setdefault("closed", {}).get(str(issue)) or {}
    if c.get("closed") or has(a.state, "adopt/plan", "QUESTION.md"):
        return
    try:
        if not c.get("commented") and a.forge.issue_view(number=issue)["state"] == "closed":
            rs["closed"][str(issue)] = {"closed": True, "by_other": True}  # closed by someone already
            a.save()
            return
        if not c.get("commented"):
            comment(a, issue, "**Stage:** merged, closing this issue\n\nMerged: PR #%s, the adoption plan. Closing this issue." % pr)
            c = rs["closed"][str(issue)] = {"commented": True}
            a.save()
        a.forge.issue_close(number=issue)
        c["closed"] = True
        a.save()
    except Exception as e:
        a.errors.append(str(e))


def seed_closing(a, rs):
    """Record the issues closable now whose merged nodes were all merged at the merge seed (before this bookkeeping) as
    closed, so the loop leaves them alone; only once origin/main of the clone is readable, else a Resolves issue would be
    missed. An issue of a node merged since is left to the rule."""
    if rs.get("close_seed") or rs.get("merge_seed") is None or merges_unknown(a):
        return
    if not git_lines(a.clone, "rev-parse", "--verify", "-q", "origin/main"):
        return
    try:
        closed = rs.setdefault("closed", {})
        cands, res = closing_candidates(a, rs)
        merged, homed = merged_ids(a.state, graph_nodes(a.state)), home_units(a)
        before = set(rs["merge_seed"])
        for i in cands:
            if set(cands[i]) <= before and closable(a, i, res, merged, homed):
                closed.setdefault(str(i), {"seed": True, "closed": True})
        rs["close_seed"] = True
    except Exception as e:
        a.errors.append(str(e))


def seed_events(a, rs, done_of):
    """Record the merged and the closed-without-merging PRs already there as seen, each list once it is known (a failed
    gh pr list leaves its file empty: seeding then would replay all of it later). A PR recorded open since the PR seed
    ("pr:N") was merged or closed after it: it is not seeded, and its milestone is posted."""
    if rs.get("merge_seed") is None and not merges_unknown(a):
        new = set()
        for t, key, kind, n in pr_events(a):
            if kind != "merged":
                continue
            if n and "pr:%d" % n in done_of(t):
                new.add(t)
            elif key not in done_of(t):
                done_of(t).append(key)
        rs["merge_seed"] = sorted(merged_ids(a.state, graph_nodes(a.state)) - new)
        a.save()
    if not rs.get("closedpr_seed") and not closed_unknown(a):
        for t, key, kind, n in pr_events(a):
            if kind == "closed" and "pr:%d" % n not in done_of(t) and key not in done_of(t):
                done_of(t).append(key)
        rs["closedpr_seed"] = True
        a.save()


def post_prs(a, rs, pulls):
    """Milestones from the PRs: opened, the CI result per head commit, each fresh review's verdict (open node PRs), and
    merged / closed without merging (from the loop's state files). The first run with this bookkeeping only records
    what is already there (the merged and the closed PRs each at the first run their list is readable)."""
    tasks = set(nodes(a.state))
    units = rs.setdefault("units", {})

    def done_of(t):
        return units.setdefault(t, {}).setdefault("done", [])

    def node_prs():
        for pr in pulls:
            m = re.match(r"node/([A-Z][0-9][0-9])-", pr.get("head") or "")
            if m and pr.get("number"):
                yield m.group(1), pr

    def comments_of(pr, every=False):
        """The PR's comments since the cursor (every page on the seed run), in order."""
        since = (rs.get("pr_since") or {}).get(str(pr["number"])) if str(pr["number"]) in (rs.get("merge") or {}) else None  # a PR with no merge record: every comment
        out = a.forge.issue_comments(number=pr["number"], **({"since": since} if since else {}))  # every page
        return sorted(out, key=lambda c: c["id"])

    def verdict(c):  # a quoted line ("> Fresh review (...)") is not a verdict
        m = re.match(r"[^\w>]*Fresh review \((\w+)\)", c["body"])
        return m and m.group(1)

    a.unread = set()  # PR numbers whose comments could not be read (all of them) this run; the merge record keeps "unread"
    read = set()  # PR numbers whose comments the main loop read to the end this run
    reviews = {}  # PR number -> (head, verdict, comment id, frozen) of the last Fresh review among the comments read this run
    approvals = {}  # PR number -> the sha of the owner's last `Frozen lines approved at <sha>` comment among those read this run
    runs_of, logged = {}, set()

    def note(pr, cs):
        for c in cs:
            v = verdict(c)
            if v:
                m = re.match(r"[^\w>]*Fresh review \(\w+\) at ([0-9a-fA-F]{7,40})\b", (c["body"].splitlines() or [""])[0])
                vals = set()  # the value of each line holding the text, "unreadable" for a line U05's reading does not parse
                for ln in re.findall(r"^.*Frozen test lines changed:.*$", c["body"] or "", re.M | re.I):
                    f = re.fullmatch(r"[^\w>\n]*Frozen test lines changed:[*_` \t]*(none|[1-9][0-9]*)[*_` \t\r]*", ln)
                    vals.add(("none" if f.group(1) == "none" else int(f.group(1))) if f else "unreadable")
                fz = None if not vals else vals.pop() if len(vals) == 1 else "unreadable"
                reviews[str(pr["number"])] = (m and m.group(1), v, c["id"], fz)
            m = re.fullmatch(r"Frozen lines approved at ([0-9a-fA-F]{7,40})", ((c["body"] or "").strip().splitlines() or [""])[0].strip())  # as feedback.py approval()
            if m and from_owner(a, c):
                approvals[str(pr["number"])] = m.group(1)

    def checks(sha):  # one read per head and run, for the CI milestone and the merge record
        if sha not in runs_of:
            try:
                runs_of[sha] = (a.forge.commit_checks(sha=sha), None)
            except Exception as e:
                runs_of[sha] = (None, e)
        if runs_of[sha][1]:
            raise runs_of[sha][1]
        return runs_of[sha][0]

    def ci_error(sha, e):
        if sha in logged:
            return
        logged.add(sha)
        if re.search(r"\(HTTP (403|404)\)", str(e)) and "rate limit" not in str(e).lower():  # check runs not readable for this commit: log once, stop asking
            rs.setdefault("ci_off", []).append(sha)
            print("report.py: no CI result for %s: %s" % (sha[:7], e), file=sys.stderr)
        else:
            a.errors.append(str(e))

    def merge_records():
        """report.json "merge": per open node PR its head, the head and verdict of its last Fresh review and the CI result on
        the head, the id of that review's comment ("id"), the review's frozen-line count ("frozen": "none", a number or "unreadable") and the head the owner approved
        the frozen lines at ("approved"), each left out when null; kept while no new review is read (only a review with an id not lower than the kept one
        replaces the record's review; an older comment read again, edited, does not), the CI result taken again for a new head and while not passed."""
        old, new = rs.get("merge") or {}, {}
        for t, pr in node_prs():
            k, sha = str(pr["number"]), pr.get("head_sha")
            r = dict(old.get(k) or {})
            if k not in read and k not in a.unread:  # a PR the loop did not read this run (no node folder, or seeding)
                try:
                    note(pr, comments_of(pr))
                except Exception as e:
                    a.errors.append(str(e))
                    a.unread.add(k)
            if k in a.unread and k not in old:
                continue  # no record yet and its comments unread: read them in full next run
            rh, v, rid, fz = r.get("review_head"), r.get("verdict"), r.get("id"), r.get("frozen")
            nr = reviews.get(k)
            if nr and (not isinstance(rid, int) or nr[2] >= rid):  # an older comment read again (edited) keeps the record's
                rh, v, rid, fz = nr
            ci = r.get("ci") if r.get("head") == sha and r.get("ci") == "passed" else None
            if ci is None:
                ci = "none"
                if sha and sha not in rs.get("ci_off", []):
                    try:
                        runs = checks(sha)
                        if runs and all(x.get("status") == "completed" for x in runs):
                            ci = "passed" if all(x.get("conclusion") in ("success", "neutral", "skipped") for x in runs) else "failed"
                        elif runs:
                            ci = "pending"
                    except Exception as e:
                        ci_error(sha, e)
            new[k] = {"head": sha, "review_head": rh, "verdict": v, "ci": ci}
            for fk, fv in (("frozen", fz), ("approved", approvals.get(k) or r.get("approved"))):
                if fv is not None:
                    new[k][fk] = fv
            if rid is not None:
                new[k]["id"] = rid
            if k in a.unread:
                new[k]["unread"] = True  # site.py reads report.json only: not ready until the comments are read
        rs["merge"] = new

    if not rs.get("pr_seed"):  # the open PRs already there
        try:
            for t, pr in node_prs():
                keys = ["pr:%s" % pr["number"]] + (["ci:%s" % pr["head_sha"]] if pr.get("head_sha") else [])
                cs = comments_of(pr, True)
                read.add(str(pr["number"]))
                note(pr, cs)
                keys += ["review:%s" % c["id"] for c in cs if verdict(c)]
                if cs:
                    rs.setdefault("pr_since", {})[str(pr["number"])] = max(c["created_at"] or "" for c in cs)
                done_of(t).extend(k for k in keys if k not in done_of(t))
            rs["pr_seed"] = True
        except Exception as e:
            a.errors.append(str(e))
        else:
            seed_events(a, rs, done_of)
            seed_closing(a, rs)
            merge_records()
        a.save()
        return
    seed_events(a, rs, done_of)
    seed_closing(a, rs)

    def post(t, key, stage, body=""):
        try:
            milestone(a, rs, t, key, stage, body)
        except Exception as e:
            a.errors.append(str(e))

    for t, pr in node_prs():
        if t not in tasks:
            continue
        n = pr["number"]
        post(t, "pr:%s" % n, "PR #%s open, final review running" % n, "The pull request: %s" % pr_link(pr))
        sha = pr.get("head_sha")
        if sha and "ci:" + sha not in done_of(t) and sha not in rs.get("ci_off", []):
            try:
                runs = checks(sha)
                if runs and all(r.get("status") == "completed" for r in runs):
                    bad = [r.get("name") or "?" for r in runs if r.get("conclusion") not in ("success", "neutral", "skipped")]
                    if bad:
                        post(t, "ci:" + sha, "PR #%s: CI failed" % n,
                             "Failing checks on %s: %s." % (sha[:7], ", ".join(bad)))
                    else:
                        post(t, "ci:" + sha, "PR #%s: CI passed" % n, "All %d checks on %s passed." % (len(runs), sha[:7]))
            except Exception as e:
                ci_error(sha, e)
        try:
            for c in comments_of(pr):
                v = verdict(c)
                note(pr, [c])
                if v:
                    post(t, "review:%s" % c["id"], "PR #%s: fresh review (%s)" % (n, v),
                         "Verdict: %s%s" % (v, " (%s)" % c["url"] if c.get("url") else ""))
                    if "review:%s" % c["id"] not in done_of(t):
                        a.unread.add(str(n))  # its post failed: the later comments are unread; read from this one again next run
                        break
                rs.setdefault("pr_since", {})[str(n)] = c["created_at"] or ""
            else:
                read.add(str(n))
        except Exception as e:
            a.errors.append(str(e))
            a.unread.add(str(n))
    merge_records()
    for t, key, kind, n in pr_events(a, rs):
        if t not in tasks or (rs.get("merge_seed") is None if kind == "merged" else not rs.get("closedpr_seed")):
            continue  # its list is not seeded yet: what is in it may be from before
        pr = "PR #%d" % n if n else "the node's PR"
        if kind == "merged":
            post(t, key, "%s merged" % pr, "%s was merged into the main branch." % pr)
        else:
            post(t, key, "%s closed without merging" % pr, "%s was closed without merging." % pr)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--repo", required=True)
    p.add_argument("--state", required=True)
    p.add_argument("--worktrees", default="")
    p.add_argument("--owner", default="")
    p.add_argument("--clone", default="")
    p.add_argument("--version", default="")
    p.add_argument("--signature", default="")
    p.add_argument("--site", default="")
    p.add_argument("--pickup", action="store_true", help="leave the owner comments it cannot place to pickup.py (S09)")
    p.add_argument("--stale", type=int, metavar="SECONDS", help="comment on the open log issue that this repository's loop's heartbeat is that old (loops.sh watch) and exit")
    p.add_argument("--clause", metavar="KEY", help="print the clause for the answered unit KEY (read-only; status.sh) and exit")
    a = p.parse_args()
    if a.clause:
        print(start_clause(a, a.clause, answered=True))
        return
    a.answered = False
    a.owner = a.owner or a.repo.split("/")[0]
    a.worktrees = a.worktrees or os.path.join(
        os.environ.get("NOODLEBOT_DATA") or os.path.join(os.path.expanduser("~"), ".local", "share", "noodlebot"),
        "worktrees", a.repo.split("/")[1])
    a.worktrees = os.path.abspath(a.worktrees)
    a.clone = a.clone or os.path.join(os.path.dirname(os.path.dirname(a.worktrees)), "repos", os.path.basename(a.worktrees))
    class Errors(list):
        def append(self, e):  # logged as it happens, so a later crash cannot lose it
            print("report.py: %s" % e, file=sys.stderr)
            super().append(e)

    a.errors = Errors()
    path = os.path.join(a.state, "report.json")
    try:
        rs = json.load(open(path))
    except (OSError, ValueError):
        rs = {}

    def save():
        with open(path + ".tmp", "w") as f:
            json.dump(rs, f, indent=1)
        os.replace(path + ".tmp", path)

    a.save = save
    a.first_run = not rs  # no (readable) report.json: what is on disk now was seen, not new
    a.today = now().strftime("%Y-%m-%d")
    if rs and "units" not in rs:
        migrate(a, rs)
    rs.setdefault("units", {})
    if "qissue" not in rs:  # questions posted before this was recorded were posted on the issue then in use
        rs["qissue"] = {n: rs["issue"] for n in rs.get("questions") or {}} if rs.get("issue") else {}
    a.rs = rs
    a.pulls, pulls_err, a.pulls_ok = [], None, True
    global forge
    import forge
    a.forge = forge.open(a.repo)
    if a.stale is not None:
        logs = log_issues(a, "open")
        if not logs:
            raise RuntimeError("no open log issue for the stale loop")
        comment(a, logs[0][1], "The loop of `%s` looks hung (heartbeat %d s old). The watch has not signalled it." % (os.path.basename(os.path.normpath(a.state)), a.stale))
        return
    try:
        a.pulls = a.forge.pr_list(state="open")
    except Exception as e:  # raised after the work below, as before
        pulls_err, a.pulls_ok = e, False
    keep = (now() - timedelta(days=4)).strftime("%Y-%m-%d")
    opened = {k: d for k, d in (rs.get("pr_opened") or {}).items() if d >= keep}
    for pr in a.pulls:
        d = local_date(pr.get("created_at") or "")
        if d and pr.get("number"):
            opened[str(pr["number"])] = d
    if opened != rs.get("pr_opened", {}):
        rs["pr_opened"] = opened
        save()
    try:
        rollover(a, rs)
    except Exception as e:  # the rest of the run does not depend on it; its record makes the next run finish it
        a.errors.append(str(e))
    was = rs.get("issue") if rs.get("issue") == (rs.get("log") or {}).get("issue") else None
    issue, new = find_issue(a, rs)
    if was and was != issue:  # an earlier log issue: its answers still count while their question is open there
        rs.setdefault("old_logs", {})[str(was)] = {"cursor": rs.get("comment_id", 0), "since": rs.get("comment_since", "")}
    if new or rs.get("issue") != issue:
        rs["issue"] = issue
        rs.pop("body_hash", None)
        if "comment_id" not in rs:  # first run ever: do not replay old comments
            old = a.forge.issue_comments(number=int(issue))
            rs["comment_id"] = max([c["id"] for c in old] or [0])
        save()
    for step in (finish_roll, run_pins):
        try:
            step(a, rs)
        except Exception as e:
            a.errors.append(str(e))
    try:
        close_old_status(a, rs, issue)
    except Exception as e:
        a.errors.append(str(e))
    prs = {}
    for pr in a.pulls:
        m = re.match(r"node/([A-Z][0-9][0-9])-", pr["head"] or "")
        if m:
            prs[m.group(1)] = pr["number"]
    if a.pulls_ok:
        try:
            rs["review"] = review_records(a)
        except Exception as e:  # a bad local record never fails the run
            print("report.py: review state: %s" % e, file=sys.stderr)
    try:
        if not rs["log"].get("overview"):  # before any other comment on the issue; a failure ends the run, the next retries
            post_overview(a, rs, issue, prs)
        take_answers(a, rs, issue)
        take_home_answers(a, rs, issue)
        take_old_answers(a, rs)
        post_events(a, rs, issue)
        collect_starts(a, rs)
        flush(a, rs)
        post_failed(a, rs)
        post_oom(a, rs)
        post_queued(a, rs)
        post_spec_merged(a, rs)
        if merges_unknown(a):  # logged once per spell; the run still succeeds
            if not rs.get("merges_unknown"):
                print("report.py: merged-prs.tsv is empty although merges are known (its gh pr list failed?): no merged "
                      "milestone, seeding or closing until it is filled", file=sys.stderr)
                rs["merges_unknown"] = True
        else:
            rs.pop("merges_unknown", None)
        if pulls_err is None:
            post_prs(a, rs, a.pulls)
        post_adopt_prs(a, rs)
        post_questions(a, rs, issue)
        close_issues(a, rs)
        close_adopt(a, rs)
    finally:
        save()
    if pulls_err is not None:
        raise pulls_err
    try:
        body = body_for(a, sessions(a.state), prs, rs)
    except Exception as e:  # show the failure on the issue rather than leave it silently stale
        body = ("# noodlebot log %s: %s\n\n_Updated %s. The scheduler loop is running, but building this "
                "status failed: `%s`. See report.log._\n" % (a.today, a.repo, local(), str(e)[:300]))
        if a.version:
            body = body.replace("log %s: %s\n" % (a.today, a.repo), "log %s: %s (noodlebot %s)\n" % (a.today, a.repo, a.version), 1)
        print("report.py: status body failed: %s" % e, file=sys.stderr)
    body = signed(a, body)
    h = hashlib.sha256(re.sub(r"_Updated .*?_", "", body).encode()).hexdigest()
    if h != rs.get("body_hash") or time.time() - rs.get("body_time", 0) >= 900:
        a.forge.issue_edit(number=int(issue), body=body)
        rs["body_hash"], rs["body_time"] = h, time.time()
        save()
    return 3 if a.answered else (1 if a.errors else 0)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:  # one line for the loop's log; the next run retries
        print("report.py: %s" % e, file=sys.stderr)
        sys.exit(1)
