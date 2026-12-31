#!/bin/sh
# S51. One offline target for the selector, role transitions, claim lifecycle and usage report.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_STATE NOODLEBOT_ROLES NOODLEBOT_MODELS SCHED_HARNESS SCHED_PROFILE SCHED_PROFILES
export HOME="$tmp/home" CODEX_HOME="$tmp/codex" NOODLEBOT_DATA="$tmp/data" PATH="$tmp/bin:$PATH"
export SCHED_START_GAP=60 SCHED_THROTTLE=1 USAGE_5H_LIMIT=0.90 TZ=UTC
conf=$HOME/.config/noodlebot
mkdir -p "$conf" "$tmp/bin" "$NOODLEBOT_DATA" "$tmp/profiles" || exit 1
for cmd in gh claude codex token curl; do
	printf '%s\n' '#!/bin/sh' 'echo "$0" >>"$HOME/external"' 'exit 1' >"$tmp/bin/$cmd"
	chmod +x "$tmp/bin/$cmd"
done
cp "$tmp/bin/token" "$conf/token" || exit 1
printf 'org/demo\norg/other\n' >"$conf/repos"
rc=0
python3 -IB "$src/testdata/S51/routing.py" || rc=1

# The old catalog has its own mix. Conversion keeps the decision with the owner.
fx=$src/testdata/targets/convert
printf 'AUTH=oauth\nTOKEN_FILE=%s/key\n' "$tmp" >"$tmp/profiles/work"
for name in local meter; do
	printf 'AUTH=none\nBASE_URL=https://example.test\nMETERED=1\n' >"$tmp/profiles/$name"
done
if python3 -IB "$src/targets.py" convert --profiles "$tmp/profiles" --policy "$fx/v2-policy.json" \
	--catalog "$fx/v2-catalog.json" --out "$tmp/candidate" >"$tmp/notes" &&
	grep -i token_mix "$tmp/notes" | grep -Eiq 'by hand|manual|add|set|insert' &&
	! grep -q token_mix "$tmp/candidate"; then
	pass "S51-AC-1 convert advises adding token_mix to the candidate by hand and leaves it out"
else
	fail "S51-AC-1 convert advises adding token_mix to the candidate by hand and leaves it out"
	cat "$tmp/notes"
fi

python3 -IB - "$src" <<'PY' || rc=1
import json, os, subprocess, sys
from pathlib import Path

src = Path(sys.argv[1])
config = Path.home() / ".config/noodlebot/inference.json"
state = Path(os.environ["NOODLEBOT_DATA"]) / "state"
day = 1735819200  # 2025-01-02 at noon UTC

def run(folder, fixture, when=day):
    folder = state / folder
    folder.mkdir(parents=True)
    log = folder / "session.jsonl"
    text = (src / "testdata/token-mix" / (fixture + ".jsonl")).read_text()
    if fixture == "session":
        text = text.replace('"one"', json.dumps(folder.name)).replace('"a"', json.dumps("result-" + folder.name))
    log.write_text(text)
    (folder / "harness").write_text("codex\n" if fixture == "codex" else "claude-code\n")
    (folder / "profiles").write_text(f"{when} example\n")
    (folder / "profiles.pos").write_text("0\n")
    os.utime(log, (when, when))

run("demo/node/N1", "session")  # replayed message and duplicate final result
run("demo/node/N1/roles/1", "role")
run("demo/issue/23", "partial")
run("demo/pr/19", "missing")
run("demo/pickup/1", "codex")  # no cache-write count from this harness
run("demo/node/early", "session", day - 5 * 86400)
run("demo/node/late", "session", day + 5 * 86400)
run("other/node/N2", "session")

def contents():
    return {p: (p.stat().st_mtime_ns, p.read_bytes() if p.is_file() else None)
            for root in (Path.home(), state) for p in root.rglob("*")}

def report(*args, plain=False):
    cmd = [sys.executable, "-IB", str(src / "token_mix.py"), *args]
    if not plain:
        cmd.append("--json")
    result = subprocess.run(cmd, capture_output=True, text=True, timeout=5)
    assert result.returncode == 0, result.stderr.strip()[:160]
    return result.stdout if plain else json.loads(result.stdout)

failed = False
for mix in (None, {"input": 5, "output": 2}):
    label = "S51-AC-4 final totals, filters, no writes and " + ("configured mix" if mix else "default mix")
    try:
        owner = json.loads((src / "testdata/targets/valid.json").read_text())
        if mix:
            owner["token_mix"] = mix
        config.write_text(json.dumps(owner))
        before = contents()
        dates = ["--since", "2025-01-01", "--until", "2025-01-03"]
        data = report("--repo", "org/demo", *dates)
        assert [data[k] for k in ("uncached_input", "cache_writes", "cache_reads", "output")] == [14, 6, 30, 10], data
        assert (data["complete"], data["incomplete"]) == (2, 3), data
        assert data["cache_read_share"] == .6 and data["observed"] == {"input": 20, "output": 10}, data
        assert data["configured"] == (mix or {"input": 3, "output": 1}) and data["default"] is (mix is None), data
        assert report(*dates)["complete"] == 3
        assert report("--repo", "org/demo")["complete"] == 4
        if not mix:
            text = report("--repo", "org/demo", *dates, plain=True)
            assert "default" in text.lower() and all(str(n) in text for n in (14, 6, 30, 10))
        assert contents() == before, "the report changed the owner files or runtime"
        print("PASS:", label)
    except Exception as e:
        failed = True
        print(f"FAIL: {label} ({type(e).__name__} {str(e)[:200]})")
sys.exit(failed)
PY
readme=$src/../README.md
if grep -q 'token_mix\.py' "$readme" && grep -q '`token_mix`' "$readme" &&
	! grep -q 'inference.json.*has no field for it' "$readme"; then
	pass "S51-AC-4 README names token_mix.py and the inference setting"
else
	fail "S51-AC-4 README names token_mix.py and the inference setting"
fi
if [ -e "$HOME/external" ]; then fail "S51-AC-4 offline work called an external service"; fi
[ "$fails" -eq 0 ] && [ "$rc" -eq 0 ]
