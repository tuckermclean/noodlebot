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

# --- Slice 3 (added): S17-AC-4 attempts/retry/no-verdict and S17-AC-6 restarted loop taking a running review over ---
# Worlds: retry (PR 71; attempt 1 writes an invalid draft, attempt 2 held then succeeds), twofail (PR 72; attempts 1-2
# fail, then a new head H1 whose first attempt fails and second held then succeeds), restart (PR 73; the loop is stopped
# and started again while its review session is held). revfail/revbad/revhold in a world name the call numbers of the
# fake claude that write no draft, write an invalid draft (draft exits 1, no review.json) and wait while hold exists.
s17attempts() { local f; f="$(s17state "$1")/review/$2/$3/attempts"; [ -f "$f" ] && tr -d '[:space:]' <"$f"; }
s17alive_pid() { local p; p=$(cat "$1" 2>/dev/null); [ -n "$p" ] && [[ $p =~ ^[0-9]+$ ]] && kill -0 "$p" 2>/dev/null; }
rev_noverdict_n() { local n; n=$(grep -cF -- '"--no-verdict"' "$S17/$1/reviewer.calls" 2>/dev/null || true); echo "${n:-0}"; }
for w in retry twofail restart; do s17new "$w" || { echo "FAIL: setup: $w run"; exit 1; }; done
C71=$(s17branch retry feat/p71 f71.txt 'p71' 'add p71')
C72=$(s17branch twofail feat/p72 f72.txt 'p72' 'add p72')
C72B=$(s17commit twofail feat/p72 f72b.txt 'p72b' 'add p72b')
git -C "$S17/twofail/forge/repo.git" update-ref refs/heads/feat/p72 "$C72" ||
	{ echo "FAIL: setup: twofail head ref"; exit 1; }
C73=$(s17branch restart feat/p73 f73.txt 'p73' 'add p73')
[ -n "$C71" ] && [ -n "$C72" ] && [ -n "$C72B" ] && [ -n "$C73" ] ||
	{ echo "FAIL: setup: slice 3 branch commits"; exit 1; }
s17pr retry 71 feat/p71 "$C71" "$S17_BOT" 1
s17ci retry 8171 feat/p71 "$C71"
s17pr twofail 72 feat/p72 "$C72" "$S17_BOT" 1
s17ci twofail 8172 feat/p72 "$C72"
s17ci twofail 8173 feat/p72 "$C72B"
s17pr restart 73 feat/p73 "$C73" "$S17_BOT" 1
s17ci restart 8174 feat/p73 "$C73"
printf '1\n' >"$S17/retry/revbad"
printf '2\n' >"$S17/retry/revhold"
: >"$S17/retry/hold"
printf '1\n3\n' >"$S17/twofail/revfail"
printf '2\n' >"$S17/twofail/revbad"
printf '4\n' >"$S17/twofail/revhold"
: >"$S17/twofail/hold"
: >"$S17/restart/hold"
s17loop retry SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1
s17loop twofail SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1
s17loop restart SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1 S17_HOLD="$S17/restart/hold"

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

# --- Slice 3 checks (added) ---
retry_held_ok() {
	[ -f "$S17/retry/rec/2/pid" ] && [ "$(s17attempts retry 71 "$C71")" = 1 ] &&
		[ "$(s17review_n retry 71 "$C71")" = 0 ] && [ -f "$(s17state retry)/review/71/session.pid" ]
}
retry_posted_ok() {
	[ "$(s17review_n retry 71 "$C71")" = 1 ] && [ "$(s17review_n retry 71)" = 1 ] &&
		s17review_one retry 71 "$C71" "$S17_REV" APPROVED &&
		[ "$(s17record_outcome "$(s17state retry)/review/71/$C71")" = posted ] &&
		[ "$(s17calls retry)" = 2 ] && [ "$(cat "$S17/retry/rec/2/draft.rc" 2>/dev/null)" = 0 ]
}
twofail_h0_ok() {
	[ "$(s17calls twofail)" = 2 ] && [ "$(s17attempts twofail 72 "$C72")" = 2 ] &&
		[ "$(s17record_outcome "$(s17state twofail)/review/72/$C72")" = 'no verdict' ] &&
		[ "$(s17review_n twofail 72 "$C72")" = 1 ] &&
		s17review_one twofail 72 "$C72" "$S17_REV" COMMENTED &&
		[ "$(rev_noverdict_n twofail)" = 1 ] && [ "$(s17rev_n twofail post)" = 1 ] &&
		grep -qF 'No verdict at' "$S17/twofail/forge/reviews.json"
}
twofail_h0_stays_ok() {
	[ "$(s17calls twofail)" = 2 ] && [ "$(s17review_n twofail 72 "$C72")" = 1 ] &&
		[ "$(s17record_outcome "$(s17state twofail)/review/72/$C72")" = 'no verdict' ] &&
		[ "$(s17rev_n twofail post)" = 1 ]
}
twofail_h1_held_ok() {
	[ -f "$S17/twofail/rec/4/pid" ] && [ "$(s17attempts twofail 72 "$C72B")" = 1 ] &&
		[ "$(s17review_n twofail 72 "$C72B")" = 0 ] && [ "$(s17review_n twofail 72 "$C72")" = 1 ] &&
		[ "$(rev_noverdict_n twofail)" = 1 ] && [ ! -f "$(s17state twofail)/review/72/$C72B/record.json" ]
}
twofail_done_ok() {
	[ "$(s17calls twofail)" = 4 ] &&
		[ "$(s17record_outcome "$(s17state twofail)/review/72/$C72B")" = posted ] &&
		s17review_one twofail 72 "$C72B" "$S17_REV" APPROVED &&
		[ "$(s17review_n twofail 72 "$C72")" = 1 ] && [ "$(s17review_n twofail 72)" = 2 ] &&
		[ "$(rev_noverdict_n twofail)" = 1 ] && [ "$(s17rev_n twofail post)" = 2 ]
}
restart_started_ok() {
	[ -f "$S17/restart/rec/1/pid" ] && s17alive_pid "$(s17state restart)/review/73/session.pid" &&
		[ "$(s17calls restart)" = 1 ] && [ "$(s17review_n restart 73)" = 0 ]
}
restart_session_alive() { [ -n "${R73P:-}" ] && kill -0 "$R73P" 2>/dev/null; }
restart_no_second_ok() {
	local sd; sd=$(s17state restart)
	[ -n "${R73P:-}" ] && kill -0 "$R73P" 2>/dev/null &&
		[ "$(cat "$sd/review/73/session.pid" 2>/dev/null)" = "$R73P" ] &&
		[ "$(s17calls restart)" = 1 ] && [ "$(s17rev_n restart prepare)" = 1 ] &&
		[ "$(s17review_n restart 73)" = 0 ] &&
		[ "$(grep -c 'started review/73' "$(s17log restart)" 2>/dev/null || true)" = 1 ]
}
restart_posted_ok() {
	local sd; sd=$(s17state restart)
	! kill -0 "$R73P" 2>/dev/null &&
		s17review_one restart 73 "$C73" "$S17_REV" APPROVED &&
		[ "$(s17review_n restart 73)" = 1 ] &&
		[ "$(s17record_outcome "$sd/review/73/$C73")" = posted ] &&
		[ "$(s17calls restart)" = 1 ] && [ "$(s17rev_n restart prepare)" = 1 ] &&
		[ "$(s17rev_n restart post)" = 1 ] && [ ! -e "$sd/review/73/session.pid" ]
}
restart_stays_ok() {
	[ "$(s17review_n restart 73)" = 1 ] && [ "$(s17calls restart)" = 1 ] && [ "$(s17rev_n restart post)" = 1 ]
}

echo "== S17-AC-6: a loop stopped and started again while a review session runs takes it over"
s17okw restart "S17-AC-6: the review session of PR 73 starts and holds before the loop is stopped" 12 restart_started_ok
R73P=$(cat "$(s17state restart)/review/73/session.pid" 2>/dev/null)
s17stop restart
s17ok restart "S17-AC-6: stopping the loop leaves the review session running (its pid is still alive)" restart_session_alive
s17ok restart "S17-AC-6: while the session runs the stopped loop has posted nothing" test "$(s17review_n restart 73)" = 0
s17loop restart SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1 S17_HOLD="$S17/restart/hold"
s17ticks 1 restart twofail || fail "S17-AC-6: the restarted loop ran 1 more tick with the held session"
s17ok restart "S17-AC-6: the restarted loop takes the running session over: no second session or prepare at that head while it runs" restart_no_second_ok
rm -f "$S17/restart/hold"
s17okw restart "S17-AC-6: once the taken-over session ends its review is posted exactly once (reviewer login, APPROVED, one post, one session)" 12 restart_posted_ok

echo "== S17-AC-4: a review session with no valid review.json is retried; 2 failed attempts post one no-verdict note; a new head starts the count again"
s17okw retry "S17-AC-4: after a session that gave no valid review.json the attempt count is 1 and the next pass starts a retry session" 4 retry_held_ok
rm -f "$S17/retry/hold"
s17okw twofail "S17-AC-4: after 2 failed attempts at one head exactly one no-verdict note is posted at that head (record 'no verdict')" 8 twofail_h0_ok
s17ok twofail "S17-AC-4: the no-verdict note is S16's post --no-verdict, posted with the reviewer login" test "$(rev_noverdict_n twofail)" = 1
s17ticks 1 twofail || fail "S17-AC-4: the loop ran 1 more tick after the no-verdict note"
s17ok twofail "S17-AC-4: no third review session starts at that head after the no-verdict note (2 session calls in all)" test "$(s17calls twofail)" = 2
s17ok twofail "S17-AC-4: the no-verdict note stays the only review at that head (one review, one post call)" twofail_h0_stays_ok
s17okw retry "S17-AC-4: the retry session writes a valid review and the head gets its one review posted" 8 retry_posted_ok
git -C "$S17/twofail/forge/repo.git" update-ref refs/heads/feat/p72 "$C72B"
s17head twofail 72 "$C72B"
s17okw twofail "S17-AC-4: a new head starts the count again: after one failed attempt at the new head the count is 1 and a retry session starts" 12 twofail_h1_held_ok
s17ok twofail "S17-AC-4: the new head's first failed attempt posts no no-verdict note" test "$(rev_noverdict_n twofail)" = 1
rm -f "$S17/twofail/hold"
s17okw twofail "S17-AC-4: the new head's retry session succeeds and the new head gets its one normal review" 10 twofail_done_ok
s17ticks 1 twofail restart || fail "S17-AC-4/AC-6: the loops ran 1 more tick after the reviews posted"
s17ok twofail "S17-AC-4: no further session starts at the new head after its review is posted (4 session calls in all)" test "$(s17calls twofail)" = 4
s17ok restart "S17-AC-6: after the restarted loop ends the session its review stays posted once (one review, one session, one post)" restart_stays_ok
for w in retry twofail restart; do s17stop "$w"; done
loop_end
