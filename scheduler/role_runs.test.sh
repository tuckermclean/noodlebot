#!/bin/sh
# C03 role-runs: `role_runs.py fill <worktree> <state-dir> --repo <owner/name>` on fixture worktrees (testdata/role-runs/)
# with the fake harness (SCHED_HARNESS=fake, a hand-written events.jsonl in the state dir) giving the dispatches. Covers
# C03-AC-1 to AC-5 and AC-8 (AC-6, run-session.sh, is run-session-c03.test.sh; AC-7, the skills' wording, is a later
# block of this file). A missing scheduler/role_runs.py is a FAIL line for every case, never a crash. Scratch under $tmp.
#
# Fixtures, each dir with the build's role-runs.jsonl (change 1's lines) and events.jsonl (the fake dispatches):
#   one  slice 1 passes at implementer attempt 2: tester red_ok, implementer 1 review_rejected (3 findings), reviewer 1
#        request_changes, implementer 2 green, reviewer 2 approve, slice line passed_at 2. Costs 0.25 + 0.5 + 0.125 +
#        0.75 + 0.125 = 1.75 (the slice's expected cost_usd); session sess-one.
#   ovr  four implementer attempts; attempts 1-3 ask haiku and ran claude-haiku-5-5, attempt 4 overrides with opus and ran
#        claude-opus-5-5; session sess-ovr.
#   unk  slice 1: one run, its dispatch with output_tokens and cost_usd null; slice 2: a tester with its dispatch (0.5)
#        and a reviewer with none; four dispatches no line names (implementer, reviewer, tester, general-purpose agents).
#   lim  a usage-limit exit: the first fill sees tester a1 (a line) and implementer a1 (a dispatch still running, no
#        line); the resume adds the `abandoned` line (resume-line.jsonl) and the dispatch is complete (0.375).
#   two  sess-old fills implementer a1 (0.5); sess-new, same worktree and state dir, has a dispatch of the same label
#        (cost 9) and the reviewer a1 (0.25) with a slice line: the slice's cost_usd is 0.5 + 0.25 = 0.75.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/role-runs
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
# env that leaks into direct runs (vars run-session.sh exports, the loop's, the harness fake's)
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION CLAUDE_CONFIG_DIR
SCHED_HARNESS=fake
export SCHED_HARNESS
ROLE_RUNS=${ROLE_RUNS:-$src/role_runs.py}
REPO=acme/widgets

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; tail -n 3 "$tmp/ck.out" | sed 's/^/    /'; fi; }

# mkcase <name> [key] [root]: $c case dir, $wt worktree with the fixture's role-runs file, $st state dir
# <root>/state/widgets/node/<key> (events.jsonl from the fixture), $led the repository's ledger
mkcase() {
	c=$tmp/$1; key=${2:-C03}; root=${3:-$c/root}
	wt=$c/wt; st=$root/state/widgets/node/$key; led=$root/state/widgets/role-runs.jsonl
	mkdir -p "$wt/out/node/C03" "$st" || exit 1
	cp "$fx/$1/role-runs.jsonl" "$wt/out/node/C03/role-runs.jsonl"
	cp "$fx/$1/${EV:-events.jsonl}" "$st/events.jsonl"
	printf 'fake\n' >"$st/harness"
	out=$wt/out/node/C03/role-runs.jsonl
}
fill() { python3 -I "$ROLE_RUNS" fill "$wt" "$st" --repo "$REPO" >"$c/fill.out" 2>&1; echo $? >"$c/fill.rc"; }
rc0() { [ "$(cat "$c/fill.rc")" = 0 ] || { cat "$c/fill.out"; return 1; }; }

# The checker: py <check> <out file> <ledger> <events file>; each check names one claim and exits non-zero if it fails.
cat >"$tmp/chk.py" <<'PY'
import json
import sys

COPY = ("model", "models", "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "cost_usd",
        "started", "wall_s")


def load(path):
    try:
        with open(path) as f:
            return [json.loads(l) for l in f if l.strip()]
    except OSError:
        return []


def near(a, b):
    return isinstance(a, (int, float)) and not isinstance(a, bool) and abs(a - b) < 1e-9


def runs(L):
    return [l for l in L if l.get("kind") == "run"]


def by_label(L):
    return {l["label"]: l for l in runs(L)}


def filled(l, e, repo, session):
    assert l.get("repo") == repo, "%s: repo %r" % (l["label"], l.get("repo"))
    assert l.get("session") == session, "%s: session %r" % (l["label"], l.get("session"))
    assert l.get("dispatch") == e["id"], "%s: dispatch %r, want %r" % (l["label"], l.get("dispatch"), e["id"])
    assert l.get("matched") is not False, "%s: matched false" % l["label"]
    for k in COPY:
        assert l.get(k) == e[k], "%s: %s %r, want %r" % (l["label"], k, l.get(k), e[k])


def dsp(path):
    return {e["id"]: e for e in load(path) if e.get("type") == "dispatch"}


def slice_line(L, n):
    s = [l for l in L if l.get("kind") == "slice" and l.get("slice") == n]
    assert len(s) == 1, "%d slice lines for slice %d" % (len(s), n)
    return s[0]


def once(L):
    assert L, "the ledger is empty"
    keys = [(l.get("session"), l.get("label")) if l.get("kind") == "run" else
            (l.get("session"), l.get("kind"), l.get("node"), l.get("slice")) for l in L]
    dup = [k for k in keys if keys.count(k) > 1]
    assert not dup, "twice in the ledger: %r" % dup


ONE = {"C03 s1 tester a1": "tu_1", "C03 s1 implementer a1": "tu_2", "C03 s1 reviewer a1": "tu_3",
       "C03 s1 implementer a2": "tu_4", "C03 s1 reviewer a2": "tu_5"}


def main(check, out, led, evp):
    O, L, E = load(out), load(led), dsp(evp)
    if check == "one-order":
        got = [(l["kind"], l.get("role"), l.get("attempt"), l.get("outcome")) for l in O]
        want = [("run", "tester", 1, "red_ok"), ("run", "implementer", 1, "review_rejected"),
                ("run", "reviewer", 1, "request_changes"), ("run", "implementer", 2, "green"),
                ("run", "reviewer", 2, "approve"), ("slice", None, None, "passed")]
        assert got == want, "%r != %r" % (got, want)
        assert all(l.get("session") for l in runs(O)), "the run lines are not filled"
        assert O[1]["findings"] == 3, "findings %r" % O[1]["findings"]
    elif check == "one-repo-session":
        for l in runs(O):
            assert l.get("repo") == "acme/widgets" and l.get("session") == "sess-one", "%r" % l
        assert len(runs(O)) == 5
    elif check == "one-dispatches":
        B = by_label(O)
        for lab, i in ONE.items():
            filled(B[lab], E[i], "acme/widgets", "sess-one")
    elif check == "one-literal":
        l = by_label(O)["C03 s1 implementer a2"]
        assert l["model"] == "claude-haiku-5-5" and l["wall_s"] == 130 and near(l["cost_usd"], 0.75), "%r" % l
        assert (l["input_tokens"], l["output_tokens"], l["cache_read_tokens"], l["cache_write_tokens"]) == (210, 410, 3100, 310)
        r = by_label(O)["C03 s1 reviewer a1"]
        assert r["model"] == "claude-opus-5-5" and near(r["cost_usd"], 0.125) and r["wall_s"] == 30, "%r" % r
    elif check == "one-slice":
        s = slice_line(O, 1)
        assert s["outcome"] == "passed" and s["passed_at"] == 2, "%r" % s
        assert "cost_usd" in s, "the slice line is not filled"
    elif check == "one-sum":
        s = slice_line(O, 1)
        assert near(s.get("cost_usd"), 1.75), "slice cost_usd %r, want 1.75" % s.get("cost_usd")
    elif check == "one-ledger":
        assert len(L) == 6, "%d ledger lines, want 6" % len(L)
        assert sorted(l["label"] for l in runs(L)) == sorted(ONE), "labels %r" % [l.get("label") for l in L]
        assert len([l for l in L if l.get("kind") == "slice"]) == 1
        for l in runs(L):
            assert l.get("session") == "sess-one" and l.get("repo") == "acme/widgets" and l.get("dispatch") == ONE[l["label"]]
        assert near(slice_line(L, 1).get("cost_usd"), 1.75)
    elif check == "ovr-asked":
        B = by_label(O)
        a4, a1 = B["C03 s1 implementer a4"], B["C03 s1 implementer a1"]
        assert a4["model_asked"] == "opus", "a4 model_asked %r" % a4["model_asked"]
        assert a4["model"] == "claude-opus-5-5", "a4 model %r" % a4["model"]
        assert a4["model"] != "claude-haiku-5-5"
        assert a4["dispatch"] == "ov_4" and near(a4["cost_usd"], 1.5) and a4["wall_s"] == 40, "%r" % a4
        for n in (1, 2, 3):
            l = B["C03 s1 implementer a%d" % n]
            assert l["model_asked"] == "haiku", "a%d model_asked %r" % (n, l["model_asked"])
            assert l["model"] == "claude-haiku-5-5", "a%d model %r" % (n, l["model"])
            assert l["dispatch"] == "ov_%d" % n and l["session"] == "sess-ovr", "a%d %r" % (n, l)
    elif check == "unk-count":
        l = by_label(O)["C03 s1 implementer a1"]
        assert l.get("matched") is not False and l["dispatch"] == "uk_1", "%r" % l
        assert l["input_tokens"] == 50 and l["cache_read_tokens"] == 500 and l["cache_write_tokens"] == 5, "%r" % l
        assert l["output_tokens"] is None, "output_tokens %r" % l["output_tokens"]
        assert l["cost_usd"] is None, "cost_usd %r (null, never 0)" % l["cost_usd"]
    elif check == "unk-slice":
        s = slice_line(O, 1)
        assert "cost_usd" in s and s["cost_usd"] is None, "slice cost_usd %r" % s.get("cost_usd")
        assert s.get("runs_unknown") == 1, "runs_unknown %r" % s.get("runs_unknown")
    elif check == "unk-unmatched":
        l = by_label(O)["C03 s2 reviewer a1"]
        assert l.get("matched") is False, "matched %r" % l.get("matched")
        for k in ("model", "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "cost_usd"):
            assert k in l and l[k] is None, "%s %r, want null" % (k, l.get(k))
        t = by_label(O)["C03 s2 tester a1"]
        filled(t, E["uk_2"], "acme/widgets", "sess-unk")
        assert "cost_usd" in slice_line(O, 2) and slice_line(O, 2)["cost_usd"] is None
    elif check == "unk-unrecorded":
        U = {l.get("dispatch"): l for l in L if l.get("outcome") == "unrecorded"}
        want = {"uk_3": "implementer", "uk_4": "reviewer", "uk_5": "tester", "uk_6": None}
        assert sorted(U) == sorted(want), "unrecorded dispatches %r, want %r" % (sorted(U), sorted(want))
        for i, role in want.items():
            l = U[i]
            assert "role" in l and l["role"] == role, "%s: role %r, want %r" % (i, l.get("role"), role)
            assert l.get("session") == "sess-unk" and l.get("label") == E[i]["label"], "%s: %r" % (i, l)
        n = [l for l in L if l.get("dispatch") in ("uk_1", "uk_2") and l.get("outcome") == "unrecorded"]
        assert not n, "a named dispatch is unrecorded: %r" % n
    elif check == "two-earlier-unchanged":
        old = json.loads(sys.argv[5])
        B = by_label(O)
        assert B["C03 s1 implementer a1"] == old, "%r != %r" % (B["C03 s1 implementer a1"], old)
        assert old["session"] == "sess-old" and old["dispatch"] == "od_1" and near(old["cost_usd"], 0.5)
    elif check == "two-new-line":
        l = by_label(O)["C03 s1 reviewer a1"]
        assert l["session"] == "sess-new" and l["dispatch"] == "nw_2" and near(l["cost_usd"], 0.25), "%r" % l
    elif check == "two-sum":
        s = slice_line(O, 1)
        assert near(s.get("cost_usd"), 0.75), "slice cost_usd %r, want 0.5 + 0.25" % s.get("cost_usd")
    elif check == "two-ledger-old":
        o = [l for l in runs(L) if l.get("session") == "sess-old" and l.get("label") == "C03 s1 implementer a1"]
        assert len(o) == 1 and o[0]["dispatch"] == "od_1" and near(o[0]["cost_usd"], 0.5), "%r" % o
        n = [l for l in runs(L) if l.get("session") == "sess-new" and l.get("label") == "C03 s1 reviewer a1"]
        assert len(n) == 1 and n[0]["dispatch"] == "nw_2", "%r" % n
    elif check == "once":
        once(L)
    elif check == "sessions":
        ss = {l.get("session") for l in L}
        assert {"sess-one", "sess-ovr"} <= ss, "sessions in the ledger: %r" % sorted(map(str, ss))
        once(L)
        assert len([l for l in runs(L) if l.get("session") == "sess-one"]) == 5
        assert len([l for l in runs(L) if l.get("session") == "sess-ovr"]) == 4
    elif check == "lim-first":
        assert [l.get("label") for l in L] == ["C03 s1 tester a1", "C03 s1 implementer a1"], "%r" % [l.get("label") for l in L]
        u = L[1]
        assert u["outcome"] == "unrecorded" and u["dispatch"] == "lm_2" and u["session"] == "sess-lim", "%r" % u
        assert L[0]["outcome"] == "red_ok" and L[0]["dispatch"] == "lm_1", "%r" % L[0]
    elif check == "lim-out-line":
        l = by_label(O)["C03 s1 implementer a1"]
        assert l["outcome"] == "abandoned" and l.get("matched") is not False, "%r" % l
        filled(l, E["lm_2"], "acme/widgets", "sess-lim")
        assert l["model"] == "claude-haiku-5-5" and near(l["cost_usd"], 0.375) and l["output_tokens"] == 440, "%r" % l
    elif check == "lim-ledger":
        assert len(L) == 2, "%d ledger lines, want 2: %r" % (len(L), L)
        d = [l for l in L if l.get("dispatch") == "lm_2"]
        assert len(d) == 1, "dispatch lm_2 in %d ledger lines" % len(d)
        assert not [l for l in L if l.get("outcome") == "unrecorded"], "an unrecorded line is left"
        assert L[1] == d[0] and d[0]["outcome"] == "abandoned", "not where the unrecorded line stood: %r" % L
        assert d[0].get("matched") is not False and near(d[0]["cost_usd"], 0.375) and d[0]["model"] == "claude-haiku-5-5"
        assert d[0]["label"] == "C03 s1 implementer a1" and d[0]["session"] == "sess-lim"
        assert L[0]["dispatch"] == "lm_1" and L[0]["outcome"] == "red_ok"
    elif check == "three-stamped":
        for l in O:
            if l.get("kind") in ("slice", "node"):
                assert l.get("session") == "sess-a" and l.get("repo") == "acme/widgets", "%s line not stamped: %r" % (l["kind"], l)
        assert len([l for l in O if l.get("kind") in ("slice", "node")]) == 2
    elif check == "three-kept":
        old = [json.loads(x) for x in sys.argv[5].splitlines()]
        got = [l for l in O if l.get("kind") in ("slice", "node")]
        assert got == old, "the slice and node lines changed: %r != %r" % (got, old)
        assert all(l.get("session") == "sess-a" for l in got), "not under the first session: %r" % got
    elif check == "three-new-run":
        B = by_label(O)
        assert B["C03 s1 tester a1"]["session"] == "sess-a" and B["C03 s1 tester a1"]["dispatch"] == "ta_1"
        l = B["C03 s2 tester a1"]
        filled(l, dsp(evp)["tb_1"], "acme/widgets", "sess-b")
        assert near(l["cost_usd"], 0.5), "%r" % l
    elif check == "three-ledger":
        s1 = [l for l in L if l.get("kind") == "slice" and l.get("slice") == 1]
        nd = [l for l in L if l.get("kind") == "node"]
        assert len(s1) == 1, "%d slice-1 lines in the ledger: %r" % (len(s1), s1)
        assert len(nd) == 1, "%d node lines in the ledger: %r" % (len(nd), nd)
        assert s1[0].get("session") == "sess-a" and nd[0].get("session") == "sess-a", "%r %r" % (s1, nd)
        assert nd[0].get("pr") == 7 and nd[0].get("outcome") == "pr_opened", "%r" % nd
        assert len(L) == 4, "%d ledger lines, want 4 (two runs, slice, node): %r" % (len(L), L)
        n = [l for l in runs(L) if l.get("session") == "sess-b" and l.get("label") == "C03 s2 tester a1"]
        assert len(n) == 1 and n[0]["dispatch"] == "tb_1", "%r" % n
        o = [l for l in runs(L) if l.get("session") == "sess-a"]
        assert len(o) == 1 and o[0]["dispatch"] == "ta_1", "%r" % o
    elif check == "four-roles":
        U = {l.get("dispatch"): l for l in L if l.get("outcome") == "unrecorded"}
        want = {"fr_2": "tester", "fr_3": "reviewer", "fr_4": "implementer", "fr_5": None}
        assert sorted(U) == sorted(want), "unrecorded dispatches %r, want %r" % (sorted(U), sorted(want))
        for i, role in want.items():
            assert "role" in U[i] and U[i]["role"] == role, "%s: role %r, want %r" % (i, U[i].get("role"), role)
    elif check == "five-order":
        R = runs(O)
        assert len(R) == 3, "%d run lines" % len(R)
        filled(R[0], dsp(evp)["fv_2"], "acme/widgets", "sess-five")
        filled(R[1], dsp(evp)["fv_1"], "acme/widgets", "sess-five")
        assert near(R[0]["cost_usd"], 0.25) and near(R[1]["cost_usd"], 0.75), "%r %r" % (R[0], R[1])
    elif check == "five-third":
        l = runs(O)[2]
        assert l.get("matched") is False and l.get("dispatch") is None, "%r" % l
        for k in ("model", "input_tokens", "output_tokens", "cost_usd"):
            assert k in l and l[k] is None, "%s %r, want null" % (k, l.get(k))
    else:
        raise SystemExit("unknown check " + check)


main(*sys.argv[1:5])
PY
py() { python3 -I "$tmp/chk.py" "$1" "$out" "$led" "$st/events.jsonl" "$2"; }

# --- case one: C03-AC-1 (a slice passing at implementer attempt 2), C03-AC-4's slice cost, the ledger of AC-1
mkcase one; fill
ck "C03-AC-1 fill of the attempt-2 slice exits 0" rc0
ck "C03-AC-1 lines kept in order: tester, implementer review_rejected (3 findings), reviewer, implementer green, reviewer, slice" py one-order
ck "C03-AC-1 each run line has the repository and the session id of the start event" py one-repo-session
ck "C03-AC-1 each run line has its dispatch's id, model, models, tokens, cost, start and wall time" py one-dispatches
ck "C03-AC-1 oracle values: implementer 2 (haiku, 210/410/3100/310, 0.75, 130 s), reviewer 1 (opus, 0.125, 30 s)" py one-literal
ck "C03-AC-1 slice line: outcome passed, passed_at 2" py one-slice
ck "C03-AC-1 the ledger holds the five run lines and the slice line, with repo, session and dispatch" py one-ledger
ck "C03-AC-4 slice cost_usd is the sum of its five lines' costs, 1.75" py one-sum

# --- C03-AC-5: a second fill of the same session leaves the out file and the ledger as they were
cp "$out" "$c/out.1"; cp "$led" "$c/led.1" 2>/dev/null
fill
ck "C03-AC-5 the second fill of the same session exits 0" rc0
same_out() { py one-repo-session && cmp -s "$out" "$c/out.1"; }
ck "C03-AC-5 the out file is filled and identical to the first fill's" same_out
ck "C03-AC-5 the ledger is identical to the first fill's, each line once" sh -c 'cmp -s "$1" "$2"' x "$led" "$c/led.1"
ck "C03-AC-5 each (session, label) and slice line is in the ledger once" py once

# --- case ovr: C03-AC-2; filled into the same repository's ledger as a second session (C03-AC-5)
mkcase ovr C04 "$tmp/one/root"; fill
ck "C03-AC-2 fill of the attempt-4 override exits 0" rc0
ck "C03-AC-2 attempt 4: model_asked the override (opus), model the ID that ran, not the definition's; attempts 1-3: haiku, ran haiku" py ovr-asked
ck "C03-AC-5 two sessions of one repository both land in its ledger under the state folder, each line once" py sessions

# --- case unk: C03-AC-3
mkcase unk; fill
ck "C03-AC-3 fill with an unknown count, an unmatched line and unnamed dispatches exits 0" rc0
ck "C03-AC-3 unknown output count: filled null, cost_usd null and never 0, the known counts kept" py unk-count
ck "C03-AC-3 the slice with that run: cost_usd null, runs_unknown 1" py unk-slice
ck "C03-AC-3 a line with no dispatch: matched false, model, tokens and cost null (its slice's cost null)" py unk-unmatched
ck "C03-AC-3 each dispatch no line names is an unrecorded ledger line with its role (tester, implementer, reviewer, else null)" py unk-unrecorded

# --- case two: C03-AC-4's later session
EV=events.1.jsonl mkcase two; fill
ck "C03-AC-4 fill of the earlier session exits 0" rc0
old=$(sed -n 1p "$out")
cat "$fx/two/append.jsonl" >>"$out"
cp "$fx/two/events.2.jsonl" "$st/events.jsonl"
fill
ck "C03-AC-4 fill of the later session exits 0" rc0
ck "C03-AC-4 the line filled by the earlier session is unchanged, though a later dispatch has its label" py two-earlier-unchanged "$old"
ck "C03-AC-4 the new line takes its own dispatch of the later session" py two-new-line
ck "C03-AC-4 slice cost_usd sums the earlier session's line and the later one's: 0.5 + 0.25 = 0.75" py two-sum
ck "C03-AC-4 the ledger keeps the earlier session's line as it was beside the later session's" py two-ledger-old

# --- case lim: C03-AC-8, a usage-limit exit and its resume (two fills of one session, a run line added between them)
EV=events.1.jsonl mkcase lim; fill
ck "C03-AC-8 fill while a dispatch has no run line exits 0" rc0
ck "C03-AC-8 the ledger has the tester line and an unrecorded line for the running dispatch" py lim-first
cat "$fx/lim/resume-line.jsonl" >>"$out"
cp "$fx/lim/events.2.jsonl" "$st/events.jsonl"
fill
ck "C03-AC-8 fill after the resume exits 0" rc0
ck "C03-AC-8 the abandoned line is filled from the dispatch: not matched false, its model, tokens, cost" py lim-out-line
ck "C03-AC-8 the ledger holds the run line where the unrecorded line stood, the dispatch once, no unrecorded line" py lim-ledger

# --- case three: C03-AC-5, a later session of the worktree leaves the slice and node lines the first session filled
EV=events.1.jsonl mkcase three "" "$tmp/three/root"; fill
ck "C03-AC-5 fill of the first session (run, slice and node lines) exits 0" rc0
ck "C03-AC-5 the slice and node lines are stamped with the repository and the session that filled them" py three-stamped
old=$(sed -n '2,$p' "$out")
cat "$fx/three/append.jsonl" >>"$out"
cp "$fx/three/events.2.jsonl" "$st/events.jsonl"
fill
ck "C03-AC-5 fill of the later session exits 0" rc0
ck "C03-AC-5 the slice and node lines of the first session are unchanged in the out file by the later fill" py three-kept "$old"
ck "C03-AC-5 the new run line lands under the later session, the earlier one keeps its own" py three-new-run
ck "C03-AC-5 the ledger holds the slice line once and the node line once, under the first session, not again under the later" py three-ledger

# --- case four: C03-AC-3, a role from the agent's name: the part after the last : or -, if tester, implementer or reviewer
mkcase four; fill
ck "C03-AC-3 fill with repository-local agent names exits 0" rc0
ck "C03-AC-3 unrecorded roles: widgets-tester tester, widgets-reviewer reviewer, noodlebot:implementer implementer, widgets-helper null" py four-roles

# --- case five: C03-AC-1 (the label's first dispatch not yet taken, in order), C03-AC-3 (no dispatch left: matched false)
mkcase five; fill
ck "C03-AC-1 fill of three lines with one label and two dispatches exits 0" rc0
ck "C03-AC-1 same label: line 1 takes the first dispatch in order, line 2 the second (ids and costs differ)" py five-order
ck "C03-AC-3 a third line with that label has no dispatch left: matched false, null figures" py five-third

[ "$fails" -eq 0 ]
