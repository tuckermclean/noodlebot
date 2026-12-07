#!/bin/sh
# G12-AC-4: README.md's section "## The reviewer App" (a level-2 heading, like "## Setting it up";
# it ends at the next level-2 heading) and the principle-1 line of "## Reviewing and merging PRs"
# against SPEC.md section 1, read at run time.
# The section is cut into statements: one list item, table row or paragraph is a unit, a unit is split
# into sentences at ". ". Each case needs ONE statement matching all its patterns, so a clause removed
# or reversed in that statement fails the case.
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p "$tmp/G12" || exit 1
w=$tmp/G12
fails=0
README=$root/README.md
SPEC=$root/SPEC.md

# section text
awk '/^## /{ on = ($0 == "## The reviewer App"); next } on' "$README" >"$w/sec.txt" 2>/dev/null
# statements, one per line
awk '
function flush(  n, i, a) {
  if (unit != "") {
    gsub(/[ \t]+/, " ", unit); sub(/^ /, "", unit); sub(/ $/, "", unit)
    n = split(unit, a, /[.!?] +/)
    for (i = 1; i <= n; i++) if (a[i] != "") print a[i]
  }
  unit = ""
}
/^[ \t]*$/ { flush(); next }
/^[ \t]*([-*]|[0-9]+\.|\|)/ { flush() }
{ unit = unit " " $0 }
END { flush() }
' "$w/sec.txt" >"$w/stmts.txt"

ok()  { printf 'PASS %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

# st ID DESC PATTERN...: some one statement satisfies every pattern.
# =text fixed, +re  ERE, ~re ERE case-insensitive, -re statement must not match (ERE), -~re same, case-insensitive
st() {
  id=$1 desc=$2; shift 2
  cp "$w/stmts.txt" "$w/cur"
  for p in "$@"; do
    kind=$(printf %s "$p" | cut -c1); rest=${p#?}
    case $kind in
      =) grep -F -e "$rest" "$w/cur" >"$w/nxt" ;;
      +) grep -E -e "$rest" "$w/cur" >"$w/nxt" ;;
      '~') grep -iE -e "$rest" "$w/cur" >"$w/nxt" ;;
      -) case $rest in
           '~'*) grep -ivE -e "${rest#?}" "$w/cur" >"$w/nxt" ;;
           *) grep -vE -e "$rest" "$w/cur" >"$w/nxt" ;;
         esac ;;
    esac
    mv "$w/nxt" "$w/cur"
  done
  if [ -s "$w/cur" ]; then ok "$id $desc"; else bad "$id $desc"; fi
}
# none ID DESC ERE: no statement matches; fails when the section is missing
none() {
  if [ ! -s "$w/stmts.txt" ]; then bad "$1 $2 (no section to check)"; return; fi
  if grep -qE -e "$3" "$w/stmts.txt"; then bad "$1 $2"; else ok "$1 $2"; fi
}

if [ -s "$w/stmts.txt" ]; then ok "G12-AC-4 section '## The reviewer App' exists"; else bad "G12-AC-4 section '## The reviewer App' exists and has text"; fi

OTHERS='Contents|Checks|Commit statuses|Actions|Issues|Metadata'
st G12-AC-4 "permissions: Pull requests read and write, in a statement of its own" \
  =Pull\ requests '~read (and|&|/) write' "-$OTHERS"
for p in Contents Checks 'Commit statuses' Actions Issues Metadata; do
  st G12-AC-4 "permissions: $p read, never write" "=$p" '~\<read\>' '-~write'
done
none G12-AC-4 "permissions: no write named for any permission but Pull requests" \
  '([Cc]ontents|[Cc]hecks|[Cc]ommit statuses|[Aa]ctions|[Ii]ssues|[Mm]etadata)[^.]*([Ww]rite|[Rr]ead and write)'
st G12-AC-4 "permissions: nothing else" '~no other permission|nothing else[^.]*(permission|granted)'
none G12-AC-4 "permissions: no other permission named with read, write or access" \
  '(Administration|Workflows?|Packages|Secrets|Deployments|Environments|Discussions|Security events|Dependabot alerts|Code scanning|Variables|Codespaces|Merge queues|Repository security advisories|Single file|Git SSH|Email addresses|Followers|GPG|Gists|Starring|Watching|Organization|Members)[^.]*([Rr]ead|[Ww]rite|[Aa]ccess)'
st G12-AC-4 "settings: no webhook" '~no webhook|webhook[^.]* (off|inactive|unchecked|disabled)|(uncheck|untick|deactivate|disable)[^.]*webhook' '-~(with|add|set|use) an? webhook'
st G12-AC-4 "settings: the App's name is the owner's choice" '~\<name\>' '~(your|owner.s) (own )?choice|choice of the owner|chosen by the owner'
st G12-AC-4 "install: on the repositories in ~/.config/noodlebot/repos" '~install' =\~/.config/noodlebot/repos '-~all repositories|every repository'

st G12-AC-4 "token script: ~/.config/noodlebot/reviewer-token with mode 700" =\~/.config/noodlebot/reviewer-token '+(^|[^0-9])700([^0-9]|$)' \
  '-(^|[^0-9])(70[1-7]|7[1-7][0-7]|[0-6][0-7][0-7])([^0-9]|$)'
st G12-AC-4 "token script: prints the installation token for <owner/name> as the existing token script does" '+`token`' \
  '~prints? the installation token' '=<owner/name>' '~as the (existing )?[^.]*script does'
st G12-AC-4 "login file: ~/.config/noodlebot/reviewer-login holds the App's <slug>[bot] login" =\~/.config/noodlebot/reviewer-login '=<slug>[bot]' '~login'

st G12-AC-4 "until the script works: logs 'no reviewer App token; nothing reviewed'" '~until' '~script' '=no reviewer App token; nothing reviewed' '-~login file'
st G12-AC-4 "until the login file exists: logs 'no reviewer App login; nothing reviewed'" '~until' '~login file' '=no reviewer App login; nothing reviewed' '-~script'
st G12-AC-4 "nothing else is held up" '~nothing else is held up|nothing else is held back|nothing else waits'

st G12-AC-4 "n00dl3b0t's own login file ~/.config/noodlebot/login next to token, holding n00dl3b0t[bot]" =\~/.config/noodlebot/login '+`token`' =n00dl3b0t[bot] '-reviewer-login'
st G12-AC-4 "the reviewer reviews only the owner's PRs and the PRs of that exact login" '~reviews only' "~owner.s PRs" '~exact login' '-~(every|any|all) (other )?bot'
st G12-AC-4 "until n00dl3b0t's login file exists it reviews only the owner's PRs" '~until' '~exists' "~only the owner.s PRs" '-~reviewer-login'
st G12-AC-4 "no other bot's PR (dependabot's, another App's) is reviewed; the owner reviews those" '~(never|no other bot)' '~dependabot' '~other apps?|another app' '~the owner reviews' '-~(every|any|all) (other )?bot.s'
none G12-AC-4 "no statement says the reviewer reviews every, any or all bots' PRs" '[Rr]eviews? (every|any|all) (other )?bot'

# principle 1: SPEC.md section 1 item 1 against the README line, markdown markers dropped
norm() { sed -e 's/\*//g' -e 's/`//g' | tr '\n' ' ' | tr -s ' \t' ' ' | sed -e 's/^ //' -e 's/ $//'; }
awk '/^1\. /{ on = 1; sub(/^1\. /, "") } /^2\. /{ on = 0 } on' "$SPEC" | norm >"$w/p_spec" 2>/dev/null
awk '/^## /{ on = ($0 == "## Reviewing and merging PRs"); next }
     on && /^- /{ if (got) on = 0; else { got = 1; sub(/^- /, "") } }
     on && got && /^[ \t]*$/ { on = 0 }
     on && got' "$README" | norm >"$w/p_readme" 2>/dev/null
if [ -s "$w/p_spec" ]; then ok "G12-AC-4 SPEC.md section 1 has principle 1"; else bad "G12-AC-4 SPEC.md section 1 has principle 1"; fi
if [ -s "$w/p_readme" ] && cmp -s "$w/p_spec" "$w/p_readme"; then
  ok "G12-AC-4 'Reviewing and merging PRs' first line carries principle 1 as SPEC.md section 1 has it"
else
  bad "G12-AC-4 'Reviewing and merging PRs' first line carries principle 1 as SPEC.md section 1 has it"
fi

[ "$fails" -eq 0 ] || { echo "$fails failure(s)"; exit 1; }
echo "all passed"
