# tally_sum: read "<name> <amount>" lines on standard input, print "<name> <total>" per name, sorted by name.
# A line that is not a name and a whole number is written to standard error and the function returns 1.
tally_sum() {
	awk '
		NF != 2 || $2 !~ /^-?[0-9]+$/ { print "unreadable line: " $0 > "/dev/stderr"; bad = 1; next }
		{ t[$1] += $2 }
		END { for (n in t) print n, t[n] | "LC_ALL=C sort"; close("LC_ALL=C sort"); exit bad }'
}
