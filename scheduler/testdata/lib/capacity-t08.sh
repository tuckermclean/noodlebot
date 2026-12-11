# T08 slice 2 fixture (sourced by report-t08.test.sh and status-t08.test.sh): a capacities.json made by scheduler/capacity.py's own
# commands (select, settle at --now), so the tests pin no field of the ledger. Sourced after capacity-t06.sh's conventions: one
# function, no output.
#   t08_ledger <src> <data root> <scratch> <kind> <T> [<T0>]   <src> is the scheduler folder; the profiles' files are in
#   <scratch>/home/.config/noodlebot/profiles; <T> an epoch, <T0> an epoch in an earlier UTC month. Profiles: mon1 (METERED=1,
#   reserve 1.00, unknown 0.50) and mon2 (METERED=1, reserve 2.00, unknown 0.75), both far under their own SPEND_LIMIT_USD, and
#   subs (not metered). <kind>:
#     dec   at <T0>: mon1 settles 7.77 (the earlier month's charge). At <T>: mon1 settles 1.25 reported plus one earlier unknown
#           attempt (0.50), mon2 settles 0.50 reported plus one earlier unknown attempt (0.75), mon1 and mon2 each hold one
#           pending claim (reserved 1.00 and 2.00). The month of <T>: settled 1.75, unknown 1.25, reserved 3.00, spend 6.00.
#     old   at <T>: mon1 settles 1.75 reported; no claim is pending. Seen from a later month: settled, unknown, reserved 0.00.
#     subs  at <T>: subs (a subscription) settles 9.00 reported and holds one pending claim; no metered profile has a record.
t08_ledger() {
	_src=$1 _root=$2 _w=$3 _kind=$4 _T=$5 _T0=${6:-}
	_home=$_w/home
	mkdir -p "$_home/.config/noodlebot/profiles" "$_root/state" || return 1
	printf 'k\n' >"$_w/key"
	_base="AUTH=api-key
TOKEN_FILE=$_w/key"
	printf '%s\nMETERED=1\nSPEND_LIMIT_USD=100\nSPEND_RESERVE_USD=1.00\nSPEND_UNKNOWN_USD=0.50\nMAX_SESSIONS=9\n' "$_base" >"$_home/.config/noodlebot/profiles/mon1"
	printf '%s\nMETERED=1\nSPEND_LIMIT_USD=100\nSPEND_RESERVE_USD=2.00\nSPEND_UNKNOWN_USD=0.75\nMAX_SESSIONS=9\n' "$_base" >"$_home/.config/noodlebot/profiles/mon2"
	printf '%s\nMAX_SESSIONS=9\n' "$_base" >"$_home/.config/noodlebot/profiles/subs"
	_cap() { _n=$1; shift; NOODLEBOT_DATA=$_root HOME=$_home SCHED_START_GAP=60 python3 -I "$_src/capacity.py" --now "$_n" "$@" >/dev/null 2>&1; }
	# _res <epoch> <profile> <claim> <cost> [<earlier unknown attempts>]: select the profile under the claim, then settle its cost
	_res() {
		_cap "$1" select --profiles "$2" --claim "$_w/u/$3" || return 1
		_cap "$1" settle --profile "$2" --claim "$_w/u/$3" --basis reported --cost "$4" ${5:+--earlier-unknown "$5"}
	}
	case $_kind in
	dec)
		_res "$_T0" mon1 k0 7.77 || return 1
		_cap "$_T" select --profiles mon1 --claim "$_w/u/k1" || return 1
		_res "$_T" mon1 k2 1.25 1 || return 1
		_res "$_T" mon2 k3 0.50 1 || return 1
		_cap "$_T" select --profiles mon2 --claim "$_w/u/k4" || return 1 ;;
	old) _res "$_T" mon1 k1 1.75 || return 1 ;;
	subs)
		_res "$_T" subs s1 9.00 || return 1
		_cap "$_T" select --profiles subs --claim "$_w/u/s2" || return 1 ;;
	esac
}
