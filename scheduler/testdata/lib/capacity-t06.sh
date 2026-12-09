# T06 S4 fixture (sourced by report-t06.test.sh and status-t06.test.sh): a capacities.json made by scheduler/capacity.py's own
# commands, then the fields no command sets (a window's reading and its observation, the running count, a soft hold's
# reason) put into it, as capacity.py's record has them.
#   t06_ledger <src> <data root> <scratch> <T>   <src> is the scheduler folder, <T> the epoch the readings are relative to
# Profiles (no prompt text is pinned, only the facts below):
#   alpha  not metered, MAX_SESSIONS=2, 1 running; 5-hour 62% and 7-day 40%, observed 2 hours before <T>; eligible
#   paid   METERED=1, admission budget 5.00 (SPEND_LIMIT_USD), SPEND_RESERVE_USD=0.40, SPEND_UNKNOWN_USD=0.25,
#          MAX_SESSIONS=3, 0 running; settled 0.60, unknown 0.25, reserved 0.40, exposure 1.25; the provider's own cap
#          is 3.00 (below the budget, so the profile is ineligible); no readings
#   cooly  not metered; a cooldown until <T> + 900; 5-hour 15% and 7-day 25%, observed 50 minutes before <T>
#   delta  not metered; 5-hour 95% and 7-day 30%, observed 10 minutes before <T>; a soft hold, "projected 95%"
t06_ledger() {
	_src=$1 _root=$2 _w=$3 _T=$4
	_home=$_w/home
	mkdir -p "$_home/.config/noodlebot/profiles" "$_root/state" || return 1
	printf 'k\n' >"$_w/key"
	_base="AUTH=api-key
TOKEN_FILE=$_w/key"
	printf '%s\nMAX_SESSIONS=2\n' "$_base" >"$_home/.config/noodlebot/profiles/alpha"
	printf '%s\nMETERED=1\nSPEND_LIMIT_USD=5.00\nSPEND_RESERVE_USD=0.40\nSPEND_UNKNOWN_USD=0.25\nMAX_SESSIONS=3\n' "$_base" >"$_home/.config/noodlebot/profiles/paid"
	printf '%s\n' "$_base" >"$_home/.config/noodlebot/profiles/cooly"
	printf '%s\n' "$_base" >"$_home/.config/noodlebot/profiles/delta"
	_cap() { NOODLEBOT_DATA=$_root HOME=$_home SCHED_START_GAP=60 python3 -I "$_src/capacity.py" --now "$_T" "$@" >/dev/null 2>&1; }
	_cap refresh --profile alpha || return 1
	_cap refresh --profile delta || return 1
	_cap select --profiles paid --claim "$_w/u/k1" || return 1   # reserved 0.40
	_cap select --profiles paid --claim "$_w/u/k2" || return 1
	_cap settle --profile paid --claim "$_w/u/k2" --basis reported --cost 0.60 || return 1   # settled 0.60
	_cap select --profiles paid --claim "$_w/u/k3" || return 1
	_cap settle --profile paid --claim "$_w/u/k3" --basis unknown || return 1   # unknown 0.25
	_cap provider --profile paid --cap 3.00 || return 1
	_cap hold --profile cooly --kind cooldown --until $((_T + 900)) || return 1
	python3 -I - "$_root/state/capacities.json" "$_T" <<'PY' || return 1
import json, sys
p, T = sys.argv[1], int(sys.argv[2])
d = json.load(open(p))
def win(five, seven, obs):
    return {"five_hour": {"utilization": five, "resetsAt": T + 4 * 3600, "status": "allowed", "observed": T - obs},
            "seven_day": {"utilization": seven, "resetsAt": T + 3 * 86400, "status": "allowed", "observed": T - obs}}
P = d["profiles"]
P["alpha"].update(windows=win(0.62, 0.40, 7200), running=1)
P["delta"].update(windows=win(0.95, 0.30, 600), soft=["5-hour window projected 95% at the reset"])
P["cooly"].update(windows=win(0.15, 0.25, 3000))
P["paid"].update(running=0)
json.dump(d, open(p, "w"), indent=1, sort_keys=True)
PY
}
# the facts of the fixture's profiles, as the checks ask for them (ERE, matched case-insensitively on the profile's line)
# a reading age of 2 hours, of 10 minutes, of 50 minutes: in hours, minutes or seconds, with a unit
t06_age_2h='(^|[^0-9.])(2(\.[0-9])? ?(h|hr|hours?)|12[01] ?(m|min|minutes?)|72[0-9][0-9] ?(s|sec|seconds?))([^a-z]|$)'
t06_age_10m='(^|[^0-9.])(10(\.[0-9])? ?(m|min|minutes?)|6[0-9][0-9] ?(s|sec|seconds?))([^a-z]|$)'
t06_age_50m='(^|[^0-9.])(50(\.[0-9])? ?(m|min|minutes?)|30[0-9][0-9] ?(s|sec|seconds?))([^a-z]|$)'

# T06 review fix: profiles capacity.py would refuse although no record field shows the reason on its own.
#   t06_extra <src> <data root> <scratch> <T> <profile>...   the named profiles of tight, roomy, busy, in one record made by
#   capacity.py's commands at --now <T> (SCHED_START_GAP=60), no window readings:
#   tight  METERED=1, SPEND_LIMIT_USD=2.00, SPEND_RESERVE_USD=0.50, no provider cap; settled 1.60: exposure 1.60 is under the
#          budget but exposure + reserve (2.10) is over it, so capacity.py refuses it
#   roomy  METERED=1, SPEND_LIMIT_USD=5.00, SPEND_RESERVE_USD=0.40; settled 0.60: eligible
#   busy   not metered, MAX_SESSIONS=1, a pending claim made at <T> (no session yet): capacity.py refuses it at <T> + 59 s or less
t06_extra() {
	_src=$1 _root=$2 _w=$3 _T=$4
	shift 4
	_home=$_w/home
	mkdir -p "$_home/.config/noodlebot/profiles" "$_root/state" || return 1
	printf 'k\n' >"$_w/key"
	_base="AUTH=api-key
TOKEN_FILE=$_w/key"
	printf '%s\nMETERED=1\nSPEND_LIMIT_USD=2.00\nSPEND_RESERVE_USD=0.50\n' "$_base" >"$_home/.config/noodlebot/profiles/tight"
	printf '%s\nMETERED=1\nSPEND_LIMIT_USD=5.00\nSPEND_RESERVE_USD=0.40\n' "$_base" >"$_home/.config/noodlebot/profiles/roomy"
	printf '%s\nMAX_SESSIONS=1\n' "$_base" >"$_home/.config/noodlebot/profiles/busy"
	_cap() { NOODLEBOT_DATA=$_root HOME=$_home SCHED_START_GAP=60 python3 -I "$_src/capacity.py" --now "$_T" "$@" >/dev/null 2>&1; }
	for _p in "$@"; do
		case $_p in
		tight)
			_cap select --profiles tight --claim "$_w/u/t1" || return 1
			_cap settle --profile tight --claim "$_w/u/t1" --basis reported --cost 1.60 || return 1 ;;
		roomy)
			_cap select --profiles roomy --claim "$_w/u/r1" || return 1
			_cap settle --profile roomy --claim "$_w/u/r1" --basis reported --cost 0.60 || return 1 ;;
		busy) _cap select --profiles busy --claim "$_w/u/b1" || return 1 ;;
		esac
	done
}

# T06 review fix 2: a cooldown that has elapsed by the time the report is made.
#   t06_lapsed <src> <data root> <scratch> <T0>   one profile, lapsed (not metered, no readings), whose cooldown capacity.py set at
#   --now <T0> until <T0> + 900: the record was last written at <T0>, before the cooldown's end. A report made after <T0> + 900
#   (the caller passes <T0> at least an hour before now) reads the cooldown as over; no field of the record says so.
t06_lapsed() {
	_src=$1 _root=$2 _w=$3 _T0=$4
	_home=$_w/home
	mkdir -p "$_home/.config/noodlebot/profiles" "$_root/state" || return 1
	printf 'k\n' >"$_w/key"
	printf 'AUTH=api-key\nTOKEN_FILE=%s/key\n' "$_w" >"$_home/.config/noodlebot/profiles/lapsed"
	NOODLEBOT_DATA=$_root HOME=$_home SCHED_START_GAP=60 python3 -I "$_src/capacity.py" --now "$_T0" hold --profile lapsed --kind cooldown --until $((_T0 + 900)) >/dev/null 2>&1
}
