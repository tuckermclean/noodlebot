#!/bin/bash
# S17 review-loop (slice 2): S17-AC-5's logging and credential cases (slice 3 appends the attempt/restart cases here).
# Fixture: testdata/lib/loop-s17.sh. Worlds (each a loop on its own fake forge):
#   notok   no ~/.config/noodlebot/reviewer-token; a labelled issue #90 (other units still start)
#   badtok  reviewer-token that exits 1 (the loop must probe it: no reviewer.py call, no session, nothing posted)
#   nologin no ~/.config/noodlebot/reviewer-login
#   elogin  an empty reviewer-login
#   nobot   no ~/.config/noodlebot/login: owner PR 65 reviewed, bot PR 66 not
#   ebot    an empty login: owner PR 67 reviewed, bot PR 68 not
# Each logs its one line in state/<name>/review.log once per loop start (the loops run several ticks), starts no
# review session for the reviewed-out PR and posts nothing; the token/login worlds write no review line to status.log.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
unset TMPDIR USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s17.sh"

log_count() { local n; n=$(grep -cE -- "$2" "$(s17log "$1")" 2>/dev/null || true); echo "${n:-0}"; }
rline() { local n; n=$(grep -cF -- "$2" "$(s17state "$1")/review.log" 2>/dev/null || true); echo "${n:-0}"; }
reviewed_ok() { s17review_one "$1" "$2" "$3" "$S17_REV" APPROVED; }
no_review_dir() { [ ! -e "$(s17state "$1")/review/$2" ] && [ "$(s17review_n "$1" "$2")" = 0 ]; }
cand_never() { [ "$(s17rev_n "$1" candidates)" = 0 ]; }
no_status_review() { [ "$(log_count "$1" 'review')" = 0 ]; }
triage_started() { [ "$(log_count notok 'started triage of #90')" -ge 1 ]; }
notok_other_units() {
	[ "$(log_count notok 'started triage of #90')" -ge 1 ]
}
fail_setup_ok() { triage_started && reviewed_ok nobot 65 "$C65" && reviewed_ok ebot 67 "$C67"; }
nobot_ok() { # tag owner-pr owner-sha bot-pr: owner reviewed once, bot not; one prepare and one session in all
	local t=$1
	[ "$(s17calls "$t")" = 1 ] && [ "$(s17rev_n "$t" prepare)" = 1 ] && no_review_dir "$t" "$4" &&
		reviewed_ok "$t" "$2" "$3"
}

for w in notok badtok nologin elogin nobot ebot; do s17new "$w" || { echo "FAIL: setup: $w run"; exit 1; }; done
C61=$(s17branch notok feat/p61 p61.txt 'p61' 'add p61')
C62=$(s17branch badtok feat/p62 p62.txt 'p62' 'add p62')
C63=$(s17branch nologin feat/p63 p63.txt 'p63' 'add p63')
C64=$(s17branch elogin feat/p64 p64.txt 'p64' 'add p64')
C65=$(s17branch nobot feat/p65 p65.txt 'p65' 'add p65')
C66=$(s17branch nobot feat/p66 p66.txt 'p66' 'add p66')
C67=$(s17branch ebot feat/p67 p67.txt 'p67' 'add p67')
C68=$(s17branch ebot feat/p68 p68.txt 'p68' 'add p68')
[ -n "$C61" ] && [ -n "$C62" ] && [ -n "$C63" ] && [ -n "$C64" ] && [ -n "$C65" ] && [ -n "$C66" ] && [ -n "$C67" ] &&
	[ -n "$C68" ] || { echo "FAIL: setup: branch commits"; exit 1; }

s17pr notok 61 feat/p61 "$C61" "$S17_BOT" 1
s17ci notok 8061 feat/p61 "$C61"
s17pr badtok 62 feat/p62 "$C62" "$S17_BOT" 1
s17ci badtok 8062 feat/p62 "$C62"
s17pr nologin 63 feat/p63 "$C63" "$S17_BOT" 1
s17ci nologin 8063 feat/p63 "$C63"
s17pr elogin 64 feat/p64 "$C64" "$S17_BOT" 1
s17ci elogin 8064 feat/p64 "$C64"
s17pr nobot 65 feat/p65 "$C65" 'o' 0
s17ci nobot 8065 feat/p65 "$C65"
s17pr nobot 66 feat/p66 "$C66" "$S17_BOT" 1
s17ci nobot 8066 feat/p66 "$C66"
s17pr ebot 67 feat/p67 "$C67" 'o' 0
s17ci ebot 8067 feat/p67 "$C67"
s17pr ebot 68 feat/p68 "$C68" "$S17_BOT" 1
s17ci ebot 8068 feat/p68 "$C68"

# credentials: the token script missing, failing, the reviewer login missing/empty, the bot login missing/empty
rm -f "$S17/notok/home/.config/noodlebot/reviewer-token"
printf '#!/bin/sh\nexit 1\n' >"$S17/badtok/home/.config/noodlebot/reviewer-token"
chmod +x "$S17/badtok/home/.config/noodlebot/reviewer-token"
rm -f "$S17/nologin/home/.config/noodlebot/reviewer-login"
: >"$S17/elogin/home/.config/noodlebot/reviewer-login"
rm -f "$S17/nobot/home/.config/noodlebot/login"
: >"$S17/ebot/home/.config/noodlebot/login"
# notok: another unit present (a labelled issue 90)
s17issue notok 90 || { echo "FAIL: setup: notok issue"; exit 1; }

for w in notok badtok nologin elogin nobot ebot; do
	s17loop "$w" SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1
done

echo "== S17-AC-5: other units run as before with no reviewer token"
s17okw notok "S17-AC-5 setup: the triage unit starts with no reviewer token, and with no bot login the owner's PR 65 (and with an empty login PR 67) is reviewed" 15 fail_setup_ok
s17ticks 3 notok badtok nologin elogin nobot ebot || fail "S17-AC-5 setup: the loops ran 3 more ticks"

echo "== S17-AC-5: no reviewer App token (missing script)"
s17ok notok "S17-AC-5: with no reviewer-token nothing is reviewed or posted (no review session, no prepare, no review)" no_review_dir notok 61
s17ok notok "S17-AC-5: with no reviewer-token the review step does nothing else (no reviewer.py candidates call)" cand_never notok
s17ok notok "S17-AC-5: review.log says 'no reviewer App token; nothing reviewed' once per loop start" test "$(rline notok 'no reviewer App token; nothing reviewed')" = 1
s17ok notok "S17-AC-5: with no reviewer-token status.log gets no line from the review step" no_status_review notok
s17ok notok "S17-AC-5: the triage unit still starts with no reviewer-token (other units run as before)" notok_other_units

echo "== S17-AC-5: a failing reviewer token script"
s17ok badtok "S17-AC-5: with a failing reviewer-token script nothing is reviewed or posted (no review session, no prepare, no review)" no_review_dir badtok 62
s17ok badtok "S17-AC-5: a failing token script is probed by the loop itself: no reviewer.py candidates call" cand_never badtok
s17ok badtok "S17-AC-5: with a failing token script review.log says 'no reviewer App token; nothing reviewed' once per loop start" test "$(rline badtok 'no reviewer App token; nothing reviewed')" = 1
s17ok badtok "S17-AC-5: with a failing token script status.log gets no line from the review step" no_status_review badtok

echo "== S17-AC-5: the reviewer login file missing or empty"
s17ok nologin "S17-AC-5: with no reviewer-login nothing is reviewed or posted (no review session, no prepare, no review)" no_review_dir nologin 63
s17ok nologin "S17-AC-5: with no reviewer-login the review step does nothing else (no reviewer.py candidates call)" cand_never nologin
s17ok nologin "S17-AC-5: with no reviewer-login review.log says 'no reviewer App login; nothing reviewed' once per loop start" test "$(rline nologin 'no reviewer App login; nothing reviewed')" = 1
s17ok nologin "S17-AC-5: with no reviewer-login status.log gets no line from the review step" no_status_review nologin
s17ok elogin "S17-AC-5: with an empty reviewer-login nothing is reviewed or posted (no review session, no prepare, no review)" no_review_dir elogin 64
s17ok elogin "S17-AC-5: with an empty reviewer-login the review step does nothing else (no reviewer.py candidates call)" cand_never elogin
s17ok elogin "S17-AC-5: with an empty reviewer-login review.log says 'no reviewer App login; nothing reviewed' once per loop start" test "$(rline elogin 'no reviewer App login; nothing reviewed')" = 1
s17ok elogin "S17-AC-5: with an empty reviewer-login status.log gets no line from the review step" no_status_review elogin

echo "== S17-AC-5: no bot login (missing or empty ~/.config/noodlebot/login)"
s17ok nobot "S17-AC-5: with no bot login the owner's PR 65 is reviewed once and n00dl3b0t's PR 66 gets no review session and nothing posted" nobot_ok nobot 65 "$C65" 66 "$C65"
s17ok nobot "S17-AC-5: with no bot login review.log says 'no bot login; only the owner's PRs are reviewed' once per loop start" test "$(rline nobot "no bot login; only the owner's PRs are reviewed")" = 1
s17ok ebot "S17-AC-5: with an empty bot login the owner's PR 67 is reviewed once and n00dl3b0t's PR 68 gets no review session and nothing posted" nobot_ok ebot 67 "$C67" 68 "$C67"
s17ok ebot "S17-AC-5: with an empty bot login review.log says 'no bot login; only the owner's PRs are reviewed' once per loop start" test "$(rline ebot "no bot login; only the owner's PRs are reviewed")" = 1

for w in notok badtok nologin elogin nobot ebot; do s17stop "$w"; done
loop_end
