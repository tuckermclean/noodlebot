#!/bin/bash
# S23 model policy (slice 2, fix round): models.py never prints the text of a profile line. SPEC principle 4: credentials are
# never printed or logged. A profile file is where the owner keeps what reaches the endpoint, and a line of it that is no
# KEY=value line may be a key pasted by mistake. `models.py check FILE --profile NAME` reads that file, exits 2 when it cannot
# (a line that is no KEY=value line is one), and prints a message on stderr; the loop copies the first line of that message
# into its status log (change 2: "a status-log line naming the file and its first problem"), and site.py publishes the
# status log. So the message names the profile and the number of the line (as an editor counts it: blank and comment lines
# count) and carries no part of the line's text. Covers S23-AC-2 (a profile that cannot be read exits 2 and is named) and
# S23-AC-3 (the status-log line). The fake secret is the fixture's own.
#   Part 1: models.py check <valid file> --profile <a profile with a BASE_URL and one line that is no KEY=value line>, for
#     several shapes of that line (a bare token, an indented one, "NAME token", "NAME: token", the first line of the file):
#     exit 2 (as before), nothing on stdout, a message on stderr that names the profile and the line's number, and no part
#     of the secret on stdout or stderr. The control: the profile without such a line accepts the file.
#   Part 2: one real loop under SCHED_PROFILE=pasted (the fake gh and claude of testdata/lib/loop-s23.sh): while the profile is
#     intact and the policy file valid the loop starts node A01 and says nothing of the policy; once the owner's profile has
#     the pasted line the loop's status line (it holds new starts: models.py cannot check the file under that profile) names
#     the policy file, the profile and the line's number, and no part of the secret is in the status log or in what the loop
#     prints.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"

secret=sk-S23-LEAK-31337
pieces=("$secret" sk-S23 S23-LEAK LEAK 31337)   # the whole secret and parts of it (S23 alone is in every scratch path)
uh=$S23/uhome
upd=$uh/.config/noodlebot/profiles
mkdir -p "$upd" || exit 1
url=https://ds.example/anthropic

# mp <models.py arguments...>: models.py as the loop runs it, under HOME=$uh. Standard output in $tmp/out, standard error in
# $tmp/err, the status in $rc; 127 when scheduler/models.py does not exist (so no case passes without the subject).
mp() {
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/models.py" ]; then rc=127; echo "no $src/models.py" >"$tmp/err"; return 0; fi
	env HOME="$uh" python3 -I "$src/models.py" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
# why: the last run's status and output on one line, the scratch folder shown as $tmp
why() {
	local o e
	o=$(tr '\n' '|' <"$tmp/out"); e=$(tr '\n' '|' <"$tmp/err")
	printf 'exit %s; stdout: %s; stderr: %s' "$rc" "${o//"$tmp"/\$tmp}" "${e//"$tmp"/\$tmp}" | cut -c1-260
}
notrace() { ! grep -q Traceback "$tmp/err"; }
# holds_none <file> <text>...: none of the texts is in the file (a missing file holds none: the callers check the status too)
holds_none() {
	local f=$1 p; shift
	for p in "$@"; do ! grep -qF -- "$p" "$f" 2>/dev/null || return 1; done
}
# names_number <file> <n> <path>...: the file's text, with each of the paths and the scratch folder cut out of it (a scratch
# path may hold digits), has the number n as a number of its own (not a part of a longer one)
names_number() {
	local m n=$2 p; m=$(cat "$1" 2>/dev/null); shift 2
	for p in "$@" "$tmp"; do m=${m//"$p"/}; done
	printf '%s\n' "$m" | grep -Eq "(^|[^0-9])$n([^0-9]|\$)"
}

# mkprofile <name> <bad line> <number>: a profile of the owner's, with a BASE_URL and every tier keyed, and the bad line at
# line <number> (1: it is the first line; 5: after a comment, a blank line, AUTH and BASE_URL)
mkprofile() {
	{
		if [ "$3" = 1 ]; then
			printf '%s\n' "$2" AUTH=api-key "BASE_URL=$url"
		else
			printf '%s\n' '# the owner pasted the key by mistake' '' AUTH=api-key "BASE_URL=$url" "$2"
		fi
		printf '%s\n' MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus
	} >"$upd/$1"
}

echo "== S23-AC-2: a profile line that is no KEY=value line is named by its number and never printed"
printf '%s\n' AUTH=api-key "BASE_URL=$url" MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus >"$upd/intact"
mp check "$mfx/valid.json" --profile intact
if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = OK ] && [ ! -s "$tmp/err" ]; then
	pass "S23-AC-2: setup: the intact profile (a BASE_URL, every tier keyed) accepts valid.json: exit 0, the single line OK"
else
	fail "S23-AC-2: setup: the intact profile (a BASE_URL, every tier keyed) accepts valid.json: exit 0, the single line OK ($(why))"
fi
# <profile name>|<the bad line>|<its number>|<what it is>
shapes=(
	"pasted-bare|$secret|5|a bare token on line 5 (after a comment, a blank line, AUTH and BASE_URL)"
	"pasted-indent|   $secret   |5|an indented token with blanks after it on line 5"
	"pasted-space|TOKEN $secret|5|a NAME token line without the = on line 5"
	"pasted-colon|TOKEN: $secret|5|a NAME: token line on line 5"
	"pasted-first|$secret|1|a bare token as the first line of the file"
)
for s in "${shapes[@]}"; do
	IFS='|' read -r name bl num what <<<"$s"
	mkprofile "$name" "$bl" "$num"
	label="S23-AC-2: a profile with $what"
	[ "$(grep -n -F -x -- "$bl" "$upd/$name" | head -n 1 | cut -d: -f1)" = "$num" ] || fail "$label: setup: the fixture's bad line is line $num"
	mp check "$mfx/valid.json" --profile "$name"
	if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ] && grep -qF -- "$name" "$tmp/err" && notrace; then
		pass "$label: exit 2, a message on stderr that names the profile, nothing on stdout"
	else
		fail "$label: exit 2, a message on stderr that names the profile, nothing on stdout ($(why))"
	fi
	if [ "$rc" -eq 2 ] && names_number "$tmp/err" "$num" "$upd/$name" "$upd" "$uh" "$mfx/valid.json" "$mfx"; then
		pass "$label: the message names the number of the line ($num)"
	else
		fail "$label: the message names the number of the line ($num) ($(why))"
	fi
	if [ "$rc" -eq 2 ] && holds_none "$tmp/err" "${pieces[@]}"; then
		pass "$label: no part of the secret is on stderr"
	else
		fail "$label: no part of the secret is on stderr ($(why))"
	fi
	if [ "$rc" -eq 2 ] && holds_none "$tmp/out" "${pieces[@]}"; then
		pass "$label: no part of the secret is on stdout"
	else
		fail "$label: no part of the secret is on stdout ($(why))"
	fi
done

echo "== S23-AC-3: the loop's status line for such a profile carries no part of the secret"
s23new sec
h=$S23/sec/home/.config/noodlebot
printf '%s\n' sk-S23-sec-KEY-24680 >"$h/ds-key"
s23profile sec pasted AUTH=api-key "BASE_URL=$url" "TOKEN_FILE=$h/ds-key" MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus
s23policy sec "$mfx/valid.json"
s23loop sec SCHED_PROFILE=pasted
pid_sec=$s23pid
s23okw sec "S23-AC-3: setup: with the intact profile and a valid policy file the loop starts node A01 (its fake claude is called)" 20 s23called sec 1
s23ok sec "S23-AC-3: setup: the intact profile and the valid file leave no policy line in the status log" test "$(s23polls sec)" = 0
# the owner pastes the key into the profile (written beside it and renamed into place: the loop never reads half a file); the
# pasted line is line 5
{ printf '%s\n' '# the owner pasted the key by mistake' '' AUTH=api-key "BASE_URL=$url" "$secret" "TOKEN_FILE=$h/ds-key"
  printf '%s\n' MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus; } >"$h/profiles/pasted.tmp" &&
	mv -fT "$h/profiles/pasted.tmp" "$h/profiles/pasted"
s23okw sec "S23-AC-3: the loop holds new starts with a status-log line that names the policy file (models.py cannot check it under that profile)" 20 s23said sec
s23ticks 2 sec || fail "S23-AC-3: setup: the loop went through two more ticks"
line=$(s23fileline sec 1)
printf '%s\n' "${line#* }" >"$tmp/line"   # the line without its timestamp
s23ok sec "S23-AC-3: that status line names the profile" s23has "$line" pasted
s23ok sec "S23-AC-3: that status line names the number of the pasted line (5)" names_number "$tmp/line" 5 "$h" "$S23/sec" "$mfx"
s23ok sec "S23-AC-3: the status log has no part of the secret" holds_none "$(s23log sec)" "${pieces[@]}"
s23ok sec "S23-AC-3: what the loop prints has no part of the secret" holds_none "$S23/sec/loop.out" "${pieces[@]}"
s23release sec
s23stop "$pid_sec"
loop_end
