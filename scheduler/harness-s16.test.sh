#!/bin/sh
# S16 reviewer (slice D): the read-only start of harness.py (S16-AC-3, harness half). A read-only start of the Claude Code
# backend, as a fake `claude` records its argv and environment, denies the edit tools, the ref-changing git commands, gh,
# curl, anything under ~/.config/noodlebot/ and the forge scripts, holds no forge credential in its environment or argv,
# and refuses a backend without a read-only start and a profile whose credential is not OAuth. Everything is under $tmp
# (scratch HOME with a fake oauth-token); no real claude, gh or credential is touched. Every missing piece is a FAIL line
# of its own; the file runs to its end whatever is missing.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\|FAKE_CLAUDE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_SUBAGENT_MODEL \
	ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_MODEL

S=$tmp/S16
home=$S/home
mkdir -p "$home/.config/noodlebot/profiles" "$S/bin" "$S/wt"
wt=$S/wt
plugin=$(cd "$src/../plugin" && pwd -P)
tok=tok-S16-oauth-4711
key=key-S16-deepseek-90210
printf '%s\n' "$tok" >"$home/.config/noodlebot/oauth-token"
printf '%s\n' "$key" >"$home/.config/noodlebot/deepseek-key"
printf '%s\n' AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$home/.config/noodlebot/deepseek-key" \
	>"$home/.config/noodlebot/profiles/deepseek"
echo "the system prompt" >"$S/unattended.md"

# The fake claude: one record per call, its arguments one per line and its whole environment.
cat >"$S/bin/claude" <<'SH'
#!/bin/sh
rec=${FAKE_CLAUDE_REC:?FAKE_CLAUDE_REC}
mkdir -p "$rec"
{ echo "--- call"; for a in "$@"; do printf '%s\n' "$a"; done; } >>"$rec/argv"
{ echo "--- call"; env | sort; } >>"$rec/env"
exit 0
SH
chmod +x "$S/bin/claude"

# The calling environment seeds markers a read-only start must not pass on.
m_gh=marker-S16-gh-1001
m_fs=/nonexistent/marker-S16-forge-token-script-1002
m_rs=/nonexistent/marker-S16-forge-reviewer-script-1003
m_tok=marker-S16-foo-token-1004
m_sec=marker-S16-bar-secret-1005
m_pw=marker-S16-baz-password-1006
m_gc=marker-S16-git-config-1007
markers="$m_gh $m_fs $m_rs $m_tok $m_sec $m_pw $m_gc"

ck() { n=$1; shift; if "$@" >"$S/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 4 "$S/ck.out" | sed 's/^/    /'; fi; }
# run <record folder> <args of harness.py...>: one harness.py run over the marker environment and the fake claude.
run() {
	rec=$1; shift
	env -i HOME="$home" PATH="$S/bin:$PATH" FAKE_CLAUDE_REC="$rec" GH_TOKEN="$m_gh" NOODLEBOT_FORGE_TOKEN_SCRIPT="$m_fs" \
		NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT="$m_rs" FOO_TOKEN="$m_tok" BAR_SECRET="$m_sec" BAZ_PASSWORD="$m_pw" \
		GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$m_gc" \
		timeout -k 1 10 python3 -I "$src/harness.py" "$@" >"$rec.out" 2>"$rec.err" </dev/null
	RUN_RC=$?
}
args="$wt $S/state /node-B03 $S/unattended.md $plugin"   # no word of it holds a space
mkdir -p "$S/state"

# call <record folder>: the argument list of the first call of the fake claude, one per line.
argv() { awk '/^--- call/ { i++; next } i == 1' "$1/argv" 2>/dev/null; }
# deny <record folder>: the deny argument: every line after --disallowedTools / --disallowed-tools up to the next option.
deny() { argv "$1" | awk '/^--(disallowedTools|disallowed-tools)$/ { p = 1; n++; next } /^--/ { p = 0 } p { print }'; }
# denyflags <record folder>: how many times the deny flag is given.
denyflags() { argv "$1" | grep -cxE -e '--(disallowedTools|disallowed-tools)'; }
# stripped <record folder>: the argument list without the deny flag and its value.
stripped() { argv "$1" | awk '/^--(disallowedTools|disallowed-tools)$/ { p = 1; next } /^--/ { p = 0 } !p { print }'; }
# items <record folder>: the deny argument, one pattern per line (a value may be one comma separated argument).
items() { deny "$1" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -v '^$'; }
# named <record folder> <ERE>: some pattern of the deny argument matches the expression.
named() { items "$1" | grep -qE -e "$2"; }
# envnames <record folder>: the variable names of the first call.
envnames() { awk -F= '/^--- call/ { i++; next } i == 1 && /^[A-Za-z_][A-Za-z0-9_]*=/ { print $1 }' "$1/env" 2>/dev/null; }
# envval <record folder> <name>
envval() { awk -v k="$2" '/^--- call/ { i++; next } i == 1 && index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$1/env" 2>/dev/null; }
# nomarker <file>: none of the markers is in the file (a missing file holds none, but the call must have happened).
nomarker() {
	[ -s "$1" ] || return 1
	for m in $markers; do ! grep -qF -- "$m" "$1" || { echo "marker $m in $1"; return 1; }; done
}
# clean <label> <record folder>: the environment holds no credential but the OAuth one.
clean() {
	l=$1 r=$2
	ck "S16-AC-3: $l: no GH_TOKEN" test -s "$r/env" -a -z "$(envnames "$r" | grep -x GH_TOKEN)"
	ck "S16-AC-3: $l: no NOODLEBOT_FORGE variable" test -s "$r/env" -a -z "$(envnames "$r" | grep '^NOODLEBOT_FORGE')"
	ck "S16-AC-3: $l: no variable named TOKEN, SECRET or PASSWORD but the OAuth one" \
		test -s "$r/env" -a -z "$(envnames "$r" | grep -E 'TOKEN|SECRET|PASSWORD' | grep -vx CLAUDE_CODE_OAUTH_TOKEN)"
	ck "S16-AC-3: $l: no GIT_CONFIG variable" test -s "$r/env" -a -z "$(envnames "$r" | grep '^GIT_CONFIG')"
	ck "S16-AC-3: $l: CLAUDE_CODE_OAUTH_TOKEN is the oauth-token file's content" test "$(envval "$r" CLAUDE_CODE_OAUTH_TOKEN)" = "$tok"
	ck "S16-AC-3: $l: no marker token in the argv" nomarker "$r/argv"
	ck "S16-AC-3: $l: no marker token in the environment" nomarker "$r/env"
}

# A normal start and a read-only start, in process, and the read-only exec form.
run "$S/r-normal" start $args
run "$S/r-ro" start --read-only $args
ro_rc=$RUN_RC
run "$S/r-exec" exec-start "$S/exec.pid" --read-only $args
ex_rc=$RUN_RC
ck "S16-AC-3: a read-only start runs the claude command" test "$ro_rc" = 0 -a -s "$S/r-ro/argv"
ck "S16-AC-3: a read-only exec-start runs the claude command" test "$ex_rc" = 0 -a -s "$S/r-exec/argv"
ck "S16-AC-3: the normal start's argv has no deny argument" sh -c "[ -s '$S/r-normal/argv' ] && [ \"\$(awk '/^--(disallowedTools|disallowed-tools)\$/' '$S/r-normal/argv' | wc -l)\" = 0 ]"
ck "S16-AC-3: the read-only argv has the deny flag once" test "$(denyflags "$S/r-ro")" = 1
ck "S16-AC-3: the read-only argv is the normal argv plus the deny flag and its value" \
	test -n "$(argv "$S/r-normal")" -a "$(stripped "$S/r-ro")" = "$(argv "$S/r-normal")"
ck "S16-AC-3: the read-only exec-start argv is the normal argv plus the deny flag and its value" \
	test -n "$(argv "$S/r-normal")" -a "$(stripped "$S/r-exec")" = "$(argv "$S/r-normal")"
ck "S16-AC-3: exec-start and start deny the same patterns" \
	test -n "$(items "$S/r-ro")" -a "$(items "$S/r-ro" | sort)" = "$(items "$S/r-exec" | sort)"

# The deny argument names each edit tool, git command, gh, curl, the credential folder and the forge scripts.
for t in Edit Write NotebookEdit MultiEdit; do
	ck "S16-AC-3: the read-only start denies the $t tool" named "$S/r-ro" "^$t([^A-Za-z]|\$)"
done
for c in commit push merge rebase reset checkout switch branch tag update-ref fetch; do
	ck "S16-AC-3: the read-only start denies git $c" named "$S/r-ro" "^Bash\\(([^)]*[^A-Za-z])?git[^)]*[^A-Za-z]$c([^A-Za-z-]|\$)"
done
ck "S16-AC-3: the read-only start denies gh" named "$S/r-ro" '^Bash\(([^)]*[^A-Za-z])?gh([^A-Za-z]|$)'
ck "S16-AC-3: the read-only start denies curl" named "$S/r-ro" '^Bash\(([^)]*[^A-Za-z])?curl([^A-Za-z]|$)'
ck "S16-AC-3: the read-only start denies reading under .config/noodlebot" named "$S/r-ro" '^Read\(.*\.config/noodlebot'
ck "S16-AC-3: the read-only start denies running anything under .config/noodlebot" named "$S/r-ro" '^Bash\(.*\.config/noodlebot'
ck "S16-AC-3: the read-only start denies reading forge-cli.sh" named "$S/r-ro" '^Read\(.*forge-cli\.sh'
ck "S16-AC-3: the read-only start denies running forge-cli.sh" named "$S/r-ro" '^Bash\(.*forge-cli\.sh'
ck "S16-AC-3: the read-only start denies reading forge.py" named "$S/r-ro" '^Read\(.*forge\.py'
ck "S16-AC-3: the read-only start denies running forge.py" named "$S/r-ro" '^Bash\(.*forge\.py'

# The environment as the fake claude saw it, and the argv.
clean "read-only start" "$S/r-ro"
clean "read-only exec-start" "$S/r-exec"

# A backend with no read-only start: the fake harness. A normal fake start logs, so the log would show a start.
env -i HOME="$home" PATH="$PATH" SCHED_HARNESS=fake FAKE_HARNESS_LOG="$S/fake.log" timeout -k 1 10 python3 -I "$src/harness.py" \
	start $args >/dev/null 2>&1 </dev/null
ck "S16-AC-3: a normal start through the fake harness logs a start" grep -q '^start ' "$S/fake.log"
rm -f "$S/fake.log"
env -i HOME="$home" PATH="$PATH" SCHED_HARNESS=fake FAKE_HARNESS_LOG="$S/fake.log" timeout -k 1 10 python3 -I "$src/harness.py" \
	start --read-only $args >"$S/fake.out" 2>"$S/fake.err" </dev/null
fk_rc=$?
ck "S16-AC-3: a read-only start through the fake harness exits 2" test "$fk_rc" = 2
ck "S16-AC-3: that refusal is one stderr line naming the backend" sh -c "[ \"\$(wc -l <'$S/fake.err')\" = 1 ] && grep -q fake '$S/fake.err'"
ck "S16-AC-3: that refusal started nothing" test ! -s "$S/fake.log"

# A profile whose credential is not OAuth: the normal start runs claude, the read-only start is refused.
env -i HOME="$home" PATH="$S/bin:$PATH" SCHED_PROFILE=deepseek FAKE_CLAUDE_REC="$S/p-ds" timeout -k 1 10 python3 -I "$src/harness.py" \
	start $args >/dev/null 2>&1 </dev/null
ck "S16-AC-3: the api-key profile's normal start runs claude" test -s "$S/p-ds/argv"
env -i HOME="$home" PATH="$S/bin:$PATH" SCHED_PROFILE=deepseek FAKE_CLAUDE_REC="$S/p-dsro" timeout -k 1 10 python3 -I "$src/harness.py" \
	start --read-only $args >"$S/p.out" 2>"$S/p.err" </dev/null
pr_rc=$?
ck "S16-AC-3: a read-only start of an api-key profile exits 2" test "$pr_rc" = 2
ck "S16-AC-3: that refusal is one stderr line saying why" sh -c "[ \"\$(wc -l <'$S/p.err')\" = 1 ] && grep -qiE 'read-only|oauth|deepseek|api-key' '$S/p.err'"
ck "S16-AC-3: that refusal did not call claude" test ! -e "$S/p-dsro/argv"

# Round two (slice D): the deny rules are prefix rules and folder-wide rules. Claude Code's permission syntax: Bash(git commit)
# matches only that exact command, Bash(git commit:*) and Bash(git commit *) every command that starts with it; Read(~/x/**)
# is the folder under the home directory; a Bash rule with a wildcard at each end matches any command that mentions the folder.
for c in "git commit" "git push" "git merge" "git rebase" "git reset" "git checkout" "git switch" "git branch" "git tag" \
	"git update-ref" "git fetch" gh curl; do
	ck "S16-AC-3: the read-only start denies $c as a prefix rule, Bash($c:*) or Bash($c *)" \
		named "$S/r-ro" "^Bash\\($c( \\*|:\\*)\\)\$"
done
ck "S16-AC-3: the read-only start denies reading the whole .config/noodlebot folder, not one file" \
	named "$S/r-ro" '^Read\((~|//\*\*)/\.config/noodlebot/\*\*\)$'
ck "S16-AC-3: the read-only start denies any command that mentions .config/noodlebot, not one file" \
	named "$S/r-ro" '^Bash\(\*[^)]*\.config/noodlebot[^)]*\*\)$'

# A backend that has command() but no read-only start (codex): the exec form is refused, one stderr line, nothing started.
env -i HOME="$home" PATH="$S/bin:$PATH" SCHED_HARNESS=codex timeout -k 1 10 python3 -I "$src/harness.py" \
	exec-start "$S/codex.pid" --read-only $args >"$S/codex.out" 2>"$S/codex.err" </dev/null
cx_rc=$?
ck "S16-AC-3: a read-only exec-start through the codex harness exits 2" test "$cx_rc" = 2
ck "S16-AC-3: that codex refusal is one stderr line naming the backend" sh -c "[ \"\$(wc -l <'$S/codex.err')\" = 1 ] && grep -qi codex '$S/codex.err'"
ck "S16-AC-3: that codex refusal started nothing, no pidfile" test ! -e "$S/codex.pid" -a ! -s "$S/codex.out"

# Round two (slice D): reading the forge scripts is denied for a checkout anywhere, not only under the cwd. A Read rule with
# no root is relative to the cwd; `//` roots a rule at the filesystem and `~/` at the home directory.
ck "S16-AC-3: the read-only start denies reading forge-cli.sh of a checkout outside the cwd, a //- or ~/-rooted Read rule" \
	named "$S/r-ro" '^Read\((//|~/)[^)]*scheduler/forge-cli\.sh\)$'
ck "S16-AC-3: the read-only start denies reading forge.py of a checkout outside the cwd, a //- or ~/-rooted Read rule" \
	named "$S/r-ro" '^Read\((//|~/)[^)]*scheduler/forge\.py\)$'

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1
