#!/usr/bin/env python3
# D10: read a workflow (default .github/workflows/test.yml) and report every way a failing `make test`
# could still end in a successful run. Prints one line per problem, then `PROBLEMS <n>`; exit 1 if n > 0.
#   python3 -I scheduler/check-ci-workflow.py [<workflow>]
# The expected env values are D08-AC-1's, with the budgets D15 set from the CI record in D15's PR.
# Change them here (and in test.yml) when the CI budgets change.
# D26: a job whose env sets TEST_SHARD must take it from a matrix that lists shards 1/n..n/n once each (check_shard).
# D42: the env of a pull_request step must set TEST_TOTAL_ADVISORY to 1 (its total warns, not fails, there); push is not judged.
import fnmatch
import os
import re
import sys

EVENTS = ("pull_request", "push")
EXPECT = {"TEST_FILE_BUDGET": "105", "TEST_BUDGET": "630", "SITE_TESTS": "required"}
_EQ = r"github\.event_name\s*==\s*(?:'([^']*)'|\"([^\"]*)\")"
IF_RE = re.compile(r"^(?:\$\{\{\s*" + _EQ + r"\s*\}\}|" + _EQ + r")$")


def glob_main(pats):
    """True when main matches any GitHub branch glob in pats (a ! pattern excludes)."""
    hit = False
    for p in pats:
        p = str(p)
        neg = p.startswith("!")
        g = p[1:] if neg else p
        if fnmatch.fnmatchcase("main", g.replace("**", "*")):
            hit = not neg
    return hit


def is_make_test(run):
    if not isinstance(run, str):
        return False
    for seg in re.split(r"[;&|\n()]", run):
        toks = seg.split()
        if any(os.path.basename(t) == "runtests.sh" for t in toks):
            return True
        for i, t in enumerate(toks):
            if os.path.basename(t) in ("make", "gmake") and "test" in toks[i + 1:]:
                return True
    return False


def step_events(step):
    """The events a step runs on, or None when its if: cannot be read."""
    if "if" not in step:
        return set(EVENTS)
    cond = step["if"]
    m = IF_RE.match(cond.strip()) if isinstance(cond, str) else None
    if not m:
        return None
    ev = next(g for g in m.groups() if g is not None)
    return {ev} & set(EVENTS)


def triggers(wf):
    on = wf.get("on", wf.get(True))
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list):
        return {str(x): None for x in on}
    if isinstance(on, dict):
        return {str(k): v for k, v in on.items()}
    return {}


SHARD_RE = re.compile(r"^\$\{\{\s*matrix\.([A-Za-z0-9_-]+)\s*\}\}/([0-9]+)$")


def check_shard(job, value):
    """D26: None when the job's strategy.matrix gives shards 1..n once each, else the rest of the problem line."""
    m = SHARD_RE.match(value)
    if not m:
        return "cannot be read"
    key, n = m.group(1), int(m.group(2))
    strat = job.get("strategy")
    matrix = strat.get("matrix") if isinstance(strat, dict) else None
    vals = matrix.get(key) if isinstance(matrix, dict) else None
    if isinstance(vals, list) and isinstance(matrix.get("exclude"), list):
        gone = [e[key] for e in matrix["exclude"] if isinstance(e, dict) and key in e]
        vals = [v for v in vals if v not in gone]
    ok = (
        n >= 1
        and isinstance(vals, list)
        and all(isinstance(v, int) and not isinstance(v, bool) for v in vals)
        and sorted(vals) == list(range(1, n + 1))
    )
    return None if ok else "does not cover shards 1..%d" % n


def check(wf):
    out = []
    trig = triggers(wf)
    if "pull_request" not in trig:
        out.append("workflow: not triggered by pull_request")
    if "push" not in trig:
        out.append("workflow: not triggered by push to main")
    else:
        v = trig["push"]
        br = v.get("branches") if isinstance(v, dict) else None
        if br is not None and not glob_main(br if isinstance(br, list) else [br]):
            out.append("workflow: push is not triggered for branch main")
        if isinstance(v, dict) and "branches-ignore" in v:
            ign = v["branches-ignore"]
            if glob_main(ign if isinstance(ign, list) else [ign]):
                out.append("workflow: push ignores branch main")
        if isinstance(v, dict):
            if ("tags" in v or "tags-ignore" in v) and "branches" not in v and "branches-ignore" not in v:
                out.append("workflow: push has tags but no branches, it does not run on a push to main")
            if "paths" in v or "paths-ignore" in v:
                out.append("workflow: push has paths, it may not run on a push to main")

    wf_env = wf.get("env")
    if wf_env is not None and not isinstance(wf_env, dict):
        out.append("workflow: env is not a mapping")
    jobs = wf.get("jobs")
    if not isinstance(jobs, dict):
        jobs = {}
        out.append("workflow: jobs is not a mapping")
    runs = {e: [] for e in EVENTS}
    for jid, job in jobs.items():
        jid = str(jid)
        if not isinstance(job, dict):
            out.append("%s: job is not a mapping" % jid)
            continue
        steps = job.get("steps")
        if not isinstance(steps, list):
            continue
        found = []
        for i, step in enumerate(steps):
            if isinstance(step, dict) and is_make_test(step.get("run")):
                found.append((i, step))
        if not found:
            continue
        if "if" in job:
            out.append("%s: job has an if:, it may skip make test" % jid)
        if job.get("continue-on-error", False) is not False:
            out.append("%s: continue-on-error is %s on the job, must be false" % (jid, job["continue-on-error"]))
        job_env = job.get("env")
        if job_env is not None and not isinstance(job_env, dict):
            out.append("%s: env is not a mapping" % jid)
        for i, step in found:
            pre = "%s / %s" % (jid, step.get("name") or "step %d" % (i + 1))
            if step.get("continue-on-error", False) is not False:
                out.append("%s: continue-on-error is %s, must be false" % (pre, step["continue-on-error"]))
            run = step["run"]
            if run.strip() != "make test":
                out.append("%s: run is %r, must be exactly make test" % (pre, run.strip()))
            step_env = step.get("env")
            if step_env is not None and not isinstance(step_env, dict):
                out.append("%s: env is not a mapping" % pre)
            evs = step_events(step)
            if evs is None:
                out.append("%s: if: %r cannot be read, must be absent or github.event_name == '<event>'" % (pre, step["if"]))
                continue
            env = {}
            for lvl in (wf_env, job_env, step_env):
                if isinstance(lvl, dict):
                    env.update({str(k): v for k, v in lvl.items()})
            shard = env.get("TEST_SHARD")
            if shard is not None and str(shard).strip() != "":
                problem = check_shard(job, str(shard).strip())
                if problem:
                    out.append("%s: TEST_SHARD %s %s" % (pre, shard, problem))
            expr_seen = set()
            for e in sorted(evs):
                runs[e].append(jid)
                want = dict(EXPECT)
                if e == "pull_request":
                    want["TEST_BUDGET_ENFORCE"] = "1"
                    want["TEST_TOTAL_ADVISORY"] = "1"
                for k in sorted(set(want) | {"TEST_BUDGET_ENFORCE"}):
                    val = env.get(k)
                    sv = None if val is None else str(val)
                    if sv is not None and "${{" in sv:
                        if k not in expr_seen:
                            out.append("%s: %s is an expression (%s), cannot be read" % (pre, k, sv))
                        expr_seen.add(k)
                    elif k in want:
                        if sv != want[k]:
                            out.append("%s: %s is %s on %s, must be %s" % (pre, k, sv, e, want[k]))
                    elif sv == "1":
                        out.append("%s: TEST_BUDGET_ENFORCE is 1 on push, must not be" % pre)
    for e in EVENTS:
        if len(runs[e]) != 1:
            who = ",".join(sorted(set(runs[e])))
            out.append("%smake test steps on %s: %d, must be exactly one" % (who + ": " if who else "", e, len(runs[e])))
    return out


def main(argv):
    if len(argv) > 2:
        print("usage: check-ci-workflow.py [<workflow>]", file=sys.stderr)
        return 2
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    path = argv[1] if len(argv) == 2 else os.path.join(root, ".github", "workflows", "test.yml")
    try:
        import yaml
        with open(path, encoding="utf-8") as f:
            wf = yaml.safe_load(f)
        if not isinstance(wf, dict):
            raise ValueError("not a mapping at top level")
        problems = check(wf)
    except Exception as exc:  # unreadable or unparseable: one problem
        problems = ["%s: cannot be read: %s" % (path, str(exc).splitlines()[0] if str(exc) else type(exc).__name__)]
    for p in problems:
        print(p)
    print("PROBLEMS %d" % len(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
