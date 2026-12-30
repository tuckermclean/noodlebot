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


# --- C03-AC-7: the wording of the node skill's role-run record (change 1) and the triage skill's line (change 2).
# Plain greps over text extracted from the skills; the record is found by its own anchor (the first heading naming
# role-run, or the paragraph holding the first line that names role-runs or the label form, to the next heading), so
# that existing text cannot satisfy a check. A skill without the record gives an empty extraction: every check FAILs.
# NODE_SKILL / TRIAGE_SKILL point the checks at another copy of the skills (the prototype of the wording).
NODE_SKILL=${NODE_SKILL:-$src/../plugin/skills/node/SKILL.md}
TRIAGE_SKILL=${TRIAGE_SKILL:-$src/../plugin/skills/triage/SKILL.md}
c7=$tmp/C03-skills
mkdir -p "$c7"
# c7flat <out>: whitespace collapsed to single spaces on one line, so that a clause can wrap
c7flat() { tr -s '[:space:]' ' ' <"$1" >"$1.flat" 2>/dev/null; mv "$1.flat" "$1"; }
# c7rec <skill> <out>: the record's text
c7rec() {
	awk '
		function lvl(s,   m) { m = s; sub(/[^#].*/, "", m); return length(m) }
		st == 0 && /^#+ .*role-run/ { st = 1; l = lvl($0); print; next }
		st == 0 && (/role-runs/ || index($0, "<ID> s<slice>")) { st = 2; printf "%s", para; print; next }
		st == 0 { if ($0 ~ /^[ \t]*$/ || $0 ~ /^#/) para = ""; else para = para $0 "\n"; next }
		st == 1 { if (/^#+ / && lvl($0) <= l) { st = 3; next } print; next }
		st == 2 { if (/^#+ /) { st = 3; next } print; next }
	' "$1" >"$2" 2>/dev/null
	c7flat "$2"
}
# c7step <skill> <out> <heading ERE without backslashes>: from the heading to the next heading of its level or a higher one
c7step() {
	awk -v re="$3" '
		function lvl(s,   m) { m = s; sub(/[^#].*/, "", m); return length(m) }
		st == 0 && $0 ~ re { st = 1; l = lvl($0); print; next }
		st == 1 { if (/^#+ / && lvl($0) <= l) { st = 3; next } print; next }
	' "$1" >"$2" 2>/dev/null
	c7flat "$2"
}
# c7para <skill> <out> <paragraph's first words>: that paragraph, up to the next blank line or heading
c7para() {
	awk -v s="$3" '
		st == 0 && index($0, s) == 1 { st = 1; print; next }
		st == 1 { if (/^[ \t]*$/ || /^#/) { st = 3; next } print; next }
	' "$1" >"$2" 2>/dev/null
	c7flat "$2"
}
c7has() { LC_ALL=C grep -qiE -- "$2" "$1"; }
c7hasf() { LC_ALL=C grep -qiF -- "$2" "$1"; }
# c7span <file> <ERE opening a JSON line> <out>: from the opening to the closing brace
c7span() { LC_ALL=C grep -oiE -- "$2[^}]*" "$1" | head -n 1 >"$3"; }
# c7key <file> <key>: the run line names the key, quoted
c7key() { c7span "$1" '"kind"[": ]*"run"' "$c7/runline"; c7has "$c7/runline" "[\"\`]$2[\"\`]"; }

# c7in <file> <ERE opening a JSON line> <ERE>: the JSON line (opening to closing brace) matches the ERE
c7in() { c7span "$1" "$2" "$c7/line"; c7has "$c7/line" "$3"; }
# c7aft <file> <ERE opening a JSON line> <ERE>: the ERE follows the line's closing brace, before the next brace opens
c7aft() { LC_ALL=C grep -qiE -- "$2[^}]*[}][^{]{0,160}($3)" "$1"; }

R=$c7/node.rec
c7rec "$NODE_SKILL" "$R"
ck "C03-AC-7 the node skill has a record section (text naming role-runs.jsonl or the label form)" test -s "$R"
ck "C03-AC-7 the record appends to the file out/node/<ID>/role-runs.jsonl" c7has "$R" 'append[a-z]*.{0,80}out/node/<ID>/role-runs[.]jsonl'
ck "C03-AC-7 the orchestrator appends one JSON line" c7has "$R" 'append[a-z]* (one|a) (json )?line'
ck "C03-AC-7 the line is appended once the orchestrator has judged the run" c7has "$R" 'once[^.]{0,60}judged'
ck "C03-AC-7 the label form <ID> s<slice> <role> a<attempt>" c7hasf "$R" '<ID> s<slice> <role> a<attempt>'
ck "C03-AC-7 a fresh review's label <ID> fresh review <n>" c7hasf "$R" '<ID> fresh review <n>'
ck "C03-AC-7 a resolution review's label <ID> resolution review <n>" c7hasf "$R" '<ID> resolution review <n>'
ck "C03-AC-7 a label is unique in the session" c7has "$R" 'unique.{0,40}session|session.{0,40}unique'
ck "C03-AC-7 the label is the description the dispatch gives" c7has "$R" 'description.{0,60}dispatch|dispatch.{0,60}description'
for k in kind node slice role attempt review label model_asked effort_asked outcome findings; do
	ck "C03-AC-7 the run line (kind run) names the key $k" c7key "$R" "$k"
done
ck "C03-AC-7 a tester's outcome red_ok" c7has "$R" 'tester.{0,200}["`]red_ok["`]'
ck "C03-AC-7 a tester's outcome red_invalid" c7has "$R" 'tester.{0,240}["`]red_invalid["`]'
ck "C03-AC-7 implementer green: its handoff passed (the GREEN checks)" c7has "$R" '["`]green["`].{0,160}passed'
ck "C03-AC-7 implementer green: and the slice review approved" c7has "$R" '["`]green["`].{0,160}approv'
ck "C03-AC-7 implementer gate_failed: a GREEN check failed" c7has "$R" '["`]gate_failed["`].{0,120}check'
ck "C03-AC-7 implementer review_rejected: the slice review's request_changes" c7has "$R" '["`]review_rejected["`].{0,160}request_changes'
ck "C03-AC-7 implementer review_rejected: its finding count in findings" c7has "$R" '["`]review_rejected["`].{0,200}(finding count|findings count|number of findings|count of (its |the )?findings)'
ck "C03-AC-7 implementer abandoned: its handoff was blocked" c7has "$R" '["`]abandoned["`].{0,200}blocked'
ck "C03-AC-7 implementer abandoned: a resumed session finds a dispatch without an outcome" c7has "$R" '["`]abandoned["`].{0,260}resum'
ck "C03-AC-7 reviewer outcome approve" c7has "$R" 'reviewer.{0,200}["`]approve["`]'
ck "C03-AC-7 reviewer outcome request_changes (with findings)" c7has "$R" 'reviewer.{0,200}["`]request_changes["`]'
ck "C03-AC-7 reviewer outcome test_spec_conflict" c7has "$R" '["`]test_spec_conflict["`]'
ck "C03-AC-7 the review kind slice" c7has "$R" 'review[a-z]*[^.]{0,80}["`]slice["`]'
ck "C03-AC-7 the review kind fresh" c7has "$R" 'review[a-z]*[^.]{0,80}["`]fresh["`]'
ck "C03-AC-7 the review kind resolution" c7has "$R" 'review[a-z]*[^.]{0,80}["`]resolution["`]'
ck "C03-AC-7 a reviewer's attempt is the implementer attempt it reviewed" c7has "$R" "reviewer.s [\`]?attempt[\`]?[^.]{0,100}implementer[^.]{0,40}attempt"
ck "C03-AC-7 attempts count from 1" c7has "$R" '(count|counted|numbered|numbering)[^.]{0,30}from 1'
ck "C03-AC-7 attempts count per slice and role" c7has "$R" 'per slice and (per )?role'
ck "C03-AC-7 attempt 4 is the strongest-model attempt" c7has "$R" 'attempt 4[^.]{0,60}strongest|strongest[^.]{0,60}attempt 4'
ck "C03-AC-7 model_asked is the agent definition's model" c7has "$R" 'model_asked[^.]{0,50}definition'
ck "C03-AC-7 model_asked is the override the orchestrator set" c7has "$R" 'model_asked[^.]{0,70}override'
ck "C03-AC-7 effort_asked is null" c7has "$R" 'effort_asked[^.]{0,120}null'
ck "C03-AC-7 effort_asked is null with neither definition nor override" c7has "$R" 'null[^.]{0,80}neither|neither[^.]{0,80}null'
ck "C03-AC-7 the slice line (kind slice) has passed_at" c7in "$R" '"kind"[": ]*"slice"' 'passed_at'
ck "C03-AC-7 the slice line's outcome passed" c7in "$R" '"kind"[": ]*"slice"' '"passed"'
ck "C03-AC-7 the slice line's other outcome stopped" c7aft "$R" '"kind"[": ]*"slice"' 'stopped'
ck "C03-AC-7 the node line (kind node) has the outcome pr_opened" c7in "$R" '"kind"[": ]*"node"' 'pr_opened'
ck "C03-AC-7 the node line has the key pr" c7in "$R" '"kind"[": ]*"node"' '"pr"'
ck "C03-AC-7 the node line's other outcome stopped" c7aft "$R" '"kind"[": ]*"node"' 'stopped'
ck "C03-AC-7 feedback dispatches are recorded the same way" c7has "$R" 'feedback.{0,100}same way'
ck "C03-AC-7 feedback dispatches go in the same file" c7has "$R" 'same file'
ck "C03-AC-7 feedback continues the slice and attempt numbers" c7has "$R" 'continu[a-z]* [^.]{0,80}(slice|attempt)'
ck "C03-AC-7 a file that is not there starts at 1" c7has "$R" '(not there|absent|missing|not exist)[^.]{0,80}start[^.]{0,20}1'
ck "C03-AC-7 an update run (--update) is named" c7has "$R" '[-][-]update'
ck "C03-AC-7 an update run works in worktrees/<name>/pr-<N>" c7hasf "$R" 'worktrees/<name>/pr-<N>'
ck "C03-AC-7 an update run records its resolution reviews" c7has "$R" '[-][-]update.{0,500}resolution reviews?'
ck "C03-AC-7 they go in a new role-runs.jsonl of the update's own worktree" c7has "$R" 'new[^.]{0,60}role-runs[.]jsonl[^.]{0,80}worktree'
ck "C03-AC-7 an update run's lines have slice and attempt null" c7has "$R" '[-][-]update.{0,700}slice[^.]{0,40}attempt[^.]{0,40}null'

# the steps point to the record
S=$c7/step
c7step "$NODE_SKILL" "$S" '^## 2[.] RED';       ck "C03-AC-7 step 2 (RED) points to the record" c7has "$S" 'role-runs|role-run record'
c7step "$NODE_SKILL" "$S" '^## 3[.] GREEN';     ck "C03-AC-7 step 3 (GREEN) points to the record" c7has "$S" 'role-runs|role-run record'
c7step "$NODE_SKILL" "$S" '^## 4[.] Review';    ck "C03-AC-7 step 4 (Review) points to the record" c7has "$S" 'role-runs|role-run record'
c7para "$NODE_SKILL" "$S" '**Fresh review on the PR.**'; ck "C03-AC-7 step 6's fresh review paragraph points to the record" c7has "$S" 'role-runs|role-run record'
c7step "$NODE_SKILL" "$S" '^### Resolution review'; ck "C03-AC-7 the resolution review points to the record" c7has "$S" 'role-runs|role-run record'
c7step "$NODE_SKILL" "$S" '^## 8[.] Feedback';  ck "C03-AC-7 step 8 (Feedback) points to the record" c7has "$S" 'role-runs|role-run record'

# the triage skill's section 4
T=$c7/triage.s4
c7step "$TRIAGE_SKILL" "$T" '^## 4[.] Update a spec PR'
ck "C03-AC-7 triage section 4 names out/triage/pr-<N>/role-runs.jsonl" c7hasf "$T" 'out/triage/pr-<N>/role-runs.jsonl'
ck "C03-AC-7 triage section 4: the resolution review appends the reviewer line to it" c7has "$T" 'resolution review.{0,200}append[a-z]*.{0,120}role-runs|append[a-z]*.{0,120}role-runs.{0,200}resolution review'
ck "C03-AC-7 triage section 4: the line has node null" c7has "$T" 'role-runs.{0,200}node[^.]{0,30}null'
ck "C03-AC-7 triage section 4: the line has pr the PR's number" c7has "$T" 'role-runs.{0,200}["`]pr["`][^.]{0,60}(number|<N>)'

# second round (slice review): the stopped lines pinned on the JSON text, the reviewer's findings, the null slice of a
# fresh and a resolution review, the triage label and who appends it.
# c7stopped <file> <ERE opening a JSON line>: the text has `"outcome": "stopped"` on that line's form: right after the line's
# closing brace (within 160 characters, before the next brace), or inside a JSON line of that kind that does not say passed
c7stopped() {
	c7aft "$1" "$2" '"outcome"[": ]*"stopped"' && return 0
	LC_ALL=C grep -oiE -- "$2[^}]*" "$1" | LC_ALL=C grep -iE '"outcome"[": ]*"stopped"' | LC_ALL=C grep -qivE 'passed'
}
ck "C03-AC-7 the slice line's stopped form is the JSON text \"outcome\": \"stopped\" tied to the slice line" c7stopped "$R" '"kind"[": ]*"slice"'
ck "C03-AC-7 the node line's stopped form is the JSON text \"outcome\": \"stopped\" tied to the node line" c7stopped "$R" '"kind"[": ]*"node"'
ck "C03-AC-7 a reviewer's request_changes has its finding count in findings" c7has "$R" 'reviewer.s outcome[^.]{0,200}["`]request_changes["`][^.]{0,200}["`]findings["`]'
ck "C03-AC-7 a fresh review has slice and attempt null" c7has "$R" 'fresh review[^.]{0,100}["`]?slice["`]?[^.]{0,40}["`]?attempt["`]?[^.]{0,40}null'
ck "C03-AC-7 a resolution review has slice and attempt null" c7has "$R" 'resolution review[^.]{0,100}["`]?slice["`]?[^.]{0,40}["`]?attempt["`]?[^.]{0,40}null'
ck "C03-AC-7 triage section 4: the line's label is pr-<N> resolution review <n>" c7hasf "$T" 'pr-<N> resolution review <n>'
ck "C03-AC-7 triage section 4: the session appends the line (not the reviewer)" c7has "$T" 'session.{0,100}append'


# --- C06-AC-3: the target-priced counterparts. The state folder's launch.json has a `billing` key: each filled line takes
# the target's cost and a "billing" object; a subscription's line also the shared pool's observed windows from the ledger of
# <state-dir>/../../../capacities.json. Historical lines (the cases above) gain no key.
cat >"$tmp/chk6.py" <<'PY'
import json
import sys
import time

RATES = {"input_usd_per_mtok": 3, "output_usd_per_mtok": 15, "cache_read_usd_per_mtok": 0.3,
         "cache_write_usd_per_mtok": 3.75}


def load(path):
    with open(path) as f:
        return [json.loads(l) for l in f if l.strip()]


def near(a, b):
    return isinstance(a, (int, float)) and not isinstance(a, bool) and abs(a - b) < 1e-9


def setup(st, billing, pool):
    billing = RATES if billing == "rates" else billing
    doc = {"harness": "claude-code", "provider": {"name": "anthropic"}, "model": "claude-sonnet-5-5", "effort": "high",
           "pool": pool, "subscription": "sub", "conversation_id": "c1", "billing": billing, "target_name": "t1",
           "unknown_usd": 1.0}
    with open(st + "/launch.json", "w") as f:
        json.dump(doc, f)
    with open(st + "/target.attempts", "w") as f:
        f.write(json.dumps({"attempt": "c1:1", "offset": 0, "billing": billing, "target_name": "t1", "pool": pool,
                            "subscription": "sub", "unknown_usd": 1.0}) + "\n")


def ledger(path):
    now = int(time.time())
    with open(path, "w") as f:
        json.dump({"profiles": {"p1": {"windows": {
            "five_hour": {"utilization": 0.62, "resetsAt": now + 3600, "observed": now - 7200},
            "seven_day": {"utilization": 0.4, "resetsAt": now + 86400},
            "old": {"utilization": 0.9, "resetsAt": now - 60, "observed": now - 9000}}}}}, f)


def main(check, out, led):
    L = {l["label"]: l for l in load(out) if l.get("kind") == "run"}
    S = [l for l in load(out) if l.get("kind") == "slice"][0]
    t, i = L["C03 s1 tester a1"], L["C03 s1 implementer a1"]
    if check == "metered":
        assert near(t["cost_usd"], 0.0021), "cost_usd %r, want the target's 0.0021" % t["cost_usd"]
        b = t["billing"]
        assert (b["target"], b["basis"], b["rates"]) == ("t1", "target-priced", RATES), b
        assert near(float(b["provider_usd"]), 0.25), b
        assert "windows" not in t, t
        assert i["cost_usd"] is None and i["billing"]["basis"] == "unknown" and i["billing"]["reason"], i
        assert S["cost_usd"] is None and S["runs_unknown"] == 4, S
        x = [l for l in load(led) if l.get("label") == t["label"]]
        assert len(x) == 1 and x[0]["billing"] == b, x
    elif check in ("windows", "unavailable"):
        for l in L.values():
            assert l["cost_usd"] is None and l["billing"]["basis"] == "subscription", l
        if check == "unavailable":
            assert t["windows"] == [], t["windows"]
            return
        W = {w["window"]: w for w in t["windows"]}
        assert sorted(W) == ["five_hour", "seven_day"], t["windows"]
        for w in W.values():
            assert (w["scope"], w["allowance_delta"]) == ("shared pool", "unavailable"), w
        a = W["five_hour"]
        assert near(a["utilization"], 0.62) and 7190 <= a["age_s"] <= 7500, a
        assert W["seven_day"]["age_s"] is None, W["seven_day"]
    else:
        raise SystemExit("unknown check " + check)


if sys.argv[1] == "setup":
    setup(*sys.argv[2:5])
elif sys.argv[1] == "ledger":
    ledger(sys.argv[2])
else:
    main(*sys.argv[1:4])
PY
# tcase <name> <billing> <pool>: case `one` as a target session under <name>, the ledger beside its state folders, filled
tcase() {
	mkcase one C03 "$tmp/$1/root"
	python3 -I -B "$tmp/chk6.py" setup "$st" "$2" "$3"
	python3 -I -B "$tmp/chk6.py" ledger "$tmp/$1/root/state/capacities.json"
	fill
}
py6() { python3 -I -B "$tmp/chk6.py" "$1" "$out" "$led"; }
tcase tm rates p1
ck "C06-AC-3 role runs, metered target: the fill exits 0" rc0
ck "C06-AC-3 role runs, metered target: target-priced cost and basis on the line and in the ledger; another model unknown" py6 metered
tcase ts subscription p1
ck "C06-AC-3 role runs, subscription target: no cost; unexpired shared pool windows with their age, per-run change unavailable" py6 windows
tcase tu subscription p9
ck "C06-AC-3 role runs, subscription target whose pool has no observation: windows [] (unavailable)" py6 unavailable
[ "$fails" -eq 0 ]
