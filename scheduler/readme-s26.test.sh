#!/bin/sh
# S26 the codex profile (slice 5): README.md's "Inference profiles" section names SCHED_PROFILE=codex, the ChatGPT
# login (`codex login`) that Codex reads from its own login folder and that is never copied, the codex profile's
# tier keys, the HARNESS key (section key table and Tuning table) and that role-dispatching sessions do not run on
# Codex yet; AGENTS.md says sessions never read Codex's login folder. Covers S26-AC-5. Every missing piece is a FAIL
# line of its own, and the file runs to its end.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/S26
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
AGENTS=$root/AGENTS.md
# The section: a level-2 "Inference profiles" heading up to the next level-2 heading.
awk '/^## /{ on = ($0 ~ /^## +Inference profiles *$/); next } on' "$README" >"$w/sec.txt" 2>/dev/null
# Its blank-line separated paragraphs, one per line (newlines folded to spaces), lower-cased copies for wording.
awk 'BEGIN { RS = ""; ORS = "\n" } { gsub(/\n/, " "); print }' "$w/sec.txt" >"$w/paras.txt" 2>/dev/null
SEP=$(printf '\001')
s() { grep -qF -- "$1" "$w/sec.txt" 2>/dev/null; }
sr() { grep -qE -- "$1" "$w/sec.txt" 2>/dev/null; }
sri() { grep -qiE -- "$1" "$w/sec.txt" 2>/dev/null; }
# skey <KEY>: the section names that key as a word of its own (MODEL is not MODEL_HAIKU).
skey() { sr "(^|[^A-Za-z0-9_])$1([^A-Za-z0-9_]|$)"; }
# para <regex>...: one paragraph of the section matches every regex (case-insensitive).
para() {
	_p=$1
	shift
	for _a in "$@"; do _p=$_p$SEP$_a; done
	awk -v pats="$_p" 'BEGIN { n = split(pats, p, "\001") }
		{ l = tolower($0); ok = 1; for (i = 1; i <= n; i++) if (l !~ tolower(p[i])) ok = 0; if (ok) found = 1 }
		END { exit !found }' "$w/paras.txt" 2>/dev/null
}

if [ -s "$w/sec.txt" ]; then pass "S26-AC-5: the README has an \"Inference profiles\" section with text"; else fail "S26-AC-5: the README has no \"Inference profiles\" section"; fi

# 1: SCHED_PROFILE=codex.
if s 'SCHED_PROFILE=codex'; then pass "S26-AC-5: the section names SCHED_PROFILE=codex"; else fail "S26-AC-5: the section does not name SCHED_PROFILE=codex"; fi

# 2: the credential is the owner's ChatGPT login, read from Codex's usual place, never copied.
if sri 'chatgpt' && s 'codex login'; then
	pass "S26-AC-5: the section names the owner's ChatGPT login (codex login) as the credential"
else
	fail "S26-AC-5: the section does not name the owner's ChatGPT login (codex login) as the credential"
fi
if sr 'CODEX_HOME|~/\.codex'; then
	pass "S26-AC-5: the section names Codex's own login folder (~/.codex, CODEX_HOME)"
else
	fail "S26-AC-5: the section does not name Codex's own login folder (~/.codex, CODEX_HOME)"
fi
if para 'codex' 'never cop(ied|y)|not cop(ied|y)' 'repositor'; then
	pass "S26-AC-5: the section says the Codex login is never copied (into a repository, ...)"
else
	fail "S26-AC-5: the section does not say the Codex login is never copied into a repository"
fi
if para 'codex' 'never cop(ied|y)|not cop(ied|y)' 'state' 'log' 'prompt'; then
	pass "S26-AC-5: the never-copied sentence also names the state folder, log and prompt"
else
	fail "S26-AC-5: the never-copied sentence does not also name the state folder, log and prompt"
fi

# 3: the codex profile's tier keys, in a paragraph about HARNESS=codex and GPT.
if para 'harness=codex' 'gpt' '(^|[^a-z0-9_])model_haiku([^a-z0-9_]|$)' '(^|[^a-z0-9_])model_sonnet([^a-z0-9_]|$)' '(^|[^a-z0-9_])model_opus([^a-z0-9_]|$)'; then
	pass "S26-AC-5: a paragraph names HARNESS=codex, GPT and the tier keys MODEL_HAIKU, MODEL_SONNET and MODEL_OPUS"
else
	fail "S26-AC-5: no paragraph names HARNESS=codex, GPT and the tier keys MODEL_HAIKU, MODEL_SONNET and MODEL_OPUS"
fi

# 4: the HARNESS key, in the section's key table and in the Tuning table.
if skey HARNESS && s 'HARNESS=codex'; then
	pass "S26-AC-5: the section names the HARNESS key, HARNESS=codex shown"
else
	fail "S26-AC-5: the section does not name the HARNESS key with HARNESS=codex shown"
fi
if grep -qE '^\| *`?HARNESS`? *\|' "$w/sec.txt" 2>/dev/null; then
	pass "S26-AC-5: the section's profile key table has a HARNESS row"
else
	fail "S26-AC-5: the section's profile key table has no HARNESS row"
fi
awk '/^## /{ on = ($0 ~ /^## +Inference profiles *$/); next } !on' "$README" >"$w/rest.txt" 2>/dev/null
if grep -qE '^\| *`HARNESS` *\|' "$w/rest.txt" 2>/dev/null; then
	pass "S26-AC-5: the Tuning table has a HARNESS row"
else
	fail "S26-AC-5: the Tuning table has no HARNESS row"
fi

# 5: role-dispatching sessions do not run on Codex yet (in the section, not the Tuning table).
if para 'role-dispatching' 'do(es)? not run|not run|cannot run|not yet' 'codex'; then
	pass "S26-AC-5: the section says role-dispatching sessions do not run on Codex yet"
else
	fail "S26-AC-5: the section does not say role-dispatching sessions do not run on Codex yet"
fi

# 6: AGENTS.md: sessions never read Codex's login folder.
awk '/^- Sessions work only in their worktree/ { on = 1; print; next } on && (/^- / || /^$/ || /^#/) { on = 0 } on' "$AGENTS" |
	tr '\n' ' ' >"$w/bullet.txt" 2>/dev/null
if [ -s "$w/bullet.txt" ]; then pass "S26-AC-5: AGENTS.md has the 'Sessions work only in their worktree' rule"; else fail "S26-AC-5: AGENTS.md has no 'Sessions work only in their worktree' rule"; fi
if grep -qF 'CODEX_HOME' "$w/bullet.txt" 2>/dev/null; then
	pass "S26-AC-5: the sessions rule names CODEX_HOME"
else
	fail "S26-AC-5: the sessions rule does not name CODEX_HOME"
fi
if grep -qE '~/\.codex' "$w/bullet.txt" 2>/dev/null; then
	pass "S26-AC-5: the sessions rule names ~/.codex"
else
	fail "S26-AC-5: the sessions rule does not name ~/.codex"
fi
if grep -qE 'never reads?.*(CODEX_HOME|~/\.codex)' "$w/bullet.txt" 2>/dev/null; then
	pass "S26-AC-5: the sessions rule says they never read Codex's login folder"
else
	fail "S26-AC-5: the sessions rule does not say they never read Codex's login folder"
fi

# 7: no regression: the Tuning table's SCHED_PROFILE row.
if grep -qE '^\| *`?SCHED_PROFILE`? *\|' "$w/rest.txt" 2>/dev/null; then
	pass "S26-AC-5: the Tuning table still has its SCHED_PROFILE row"
else
	fail "S26-AC-5: the Tuning table has lost its SCHED_PROFILE row"
fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S26 README checks"
