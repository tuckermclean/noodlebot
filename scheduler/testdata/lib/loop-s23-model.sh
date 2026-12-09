# Shared by scheduler/loop-s23-copy.test.sh and loop-s23-deepseek.test.sh (bash; source it after loop-s23.sh): the checks of
# the model options and variables of one recorded call (<tag> <n>) of the S23 fixture.
#   s23nflag <tag> <n> <flag>      how many arguments of call n are exactly <flag>
#   s23flagval <tag> <n> <flag>    the argument after the first <flag>
#   s23flag_is <tag> <n> <flag> <value>   there is exactly one <flag> and its value is <value>
#   s23nomodelflags <tag> <n>      no --model and no --effort
#   s23events <tag>                the node A01's events.jsonl of the run, with something in it
#   s23state_copy <tag>            where the node A01's copy of the policy file belongs: <state>/node/A01/models.json
#   s23model_vars <tag> <n>        the call's model variables, NAME=value lines (any name with MODEL in it but NOODLEBOT_MODELS)
#   s23vars_in_profile <tag> <n> <profile file>   there is at least one model variable and each ANTHROPIC_*MODEL value is one of
#                                  the profile's MODEL* values
s23nflag() {
	local i c n=0
	c=$(cat "$S23/$1/rec/$2/argc" 2>/dev/null) || { echo 0; return 1; }
	for ((i = 1; i <= c; i++)); do [ "$(s23arg "$1" "$2" "$i")" = "$3" ] && n=$((n + 1)); done
	echo "$n"
}
s23flagval() {
	local i c
	c=$(cat "$S23/$1/rec/$2/argc" 2>/dev/null) || return 1
	for ((i = 1; i <= c; i++)); do [ "$(s23arg "$1" "$2" "$i")" = "$3" ] && { s23arg "$1" "$2" $((i + 1)); return 0; }; done
	return 1
}
s23flag_is() { [ "$(s23nflag "$1" "$2" "$3")" = 1 ] && [ "$(s23flagval "$1" "$2" "$3")" = "$4" ]; }
s23nomodelflags() { [ "$(s23nflag "$1" "$2" --model)" = 0 ] && [ "$(s23nflag "$1" "$2" --effort)" = 0 ]; }
s23events() { [ -s "$(s23state "$1")/node/A01/events.jsonl" ]; }
s23state_copy() { echo "$(s23state "$1")/node/A01/models.json"; }
s23model_vars() { grep -E '^[A-Z_]*MODEL[A-Z_]*=' "$S23/$1/rec/$2/env" 2>/dev/null | grep -v '^NOODLEBOT_MODELS='; }
s23vars_in_profile() {
	local line v ok=0 vals
	vals=$(sed -n 's/^MODEL[A-Z_]*=//p' "$3")
	while IFS= read -r line; do
		case $line in ANTHROPIC_*MODEL=*) ;; *) continue ;; esac
		v=${line#*=}
		printf '%s\n' "$vals" | grep -qxF -- "$v" || return 1
		ok=1
	done <<EOT
$(s23model_vars "$1" "$2")
EOT
	[ "$ok" = 1 ]
}
