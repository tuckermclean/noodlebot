#!/bin/sh
# Tests scheduler/api.py's priority control (node T05, change 7): T05-AC-10, the API part.
#   sh scheduler/api-t05.test.sh   (make test)
# THE CONTRACT THIS FILE FIXES (the record format is not in the spec; the loop-t05-api and priority-api tests use it too):
#   GET    /v1/repos/<o>/<n>/priority         200, {"version": 1, "issues": [{"number": N, ...}, ...]}: the issues of state/<n>/priority.json
#   POST   /v1/repos/<o>/<n>/priority/<N>     202: writes the request record state/<n>/priority-requests/<N>, one line "mark <UTC ISO-8601 time>"
#   DELETE /v1/repos/<o>/<n>/priority/<N>     202: writes the same file as "unmark <UTC ISO-8601 time>"
#   404 for an unknown repository, and for an unknown issue: one with no folder state/<n>/issue/<N> (as the FAILED controls
#   of issues know it); 409 when marking an issue that priority.json lists or that has a pending "mark" record, and when
#   unmarking one that is neither listed nor has a pending "mark" record. A refused request changes no file.
#   The 202 body is a JSON object with "version": 1, "control" and "target" strings and "wrote" (the record's path among them).
# Scratch: $tmp (T05 below it).
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
. "$src/testdata/lib/api-common.sh"
mkdir -p "$tmp/bin" "$tmp/T05"
printf '#!/bin/sh\necho "$0 $*" >>"%s/gh.log"\nexit 1\n' "$tmp" >"$tmp/bin/gh"
chmod +x "$tmp/bin/gh"
export NOODLEBOT_API_HEAD_CHECK=2 NOODLEBOT_API_KEEPALIVE=1
PATH=$tmp/bin:$PATH; export PATH
r5=$tmp/T05/r5; r5data=$r5/data; r5home=$r5/home; r5co=$r5/co; r5sock=$r5data/api.sock; r5a=$r5data/state/alpha
mkdir -p "$r5data" "$r5home" "$r5co/scheduler"
cp -R "$fix/data/." "$r5data/"; cp -R "$fix/home/." "$r5home/"
for f in "$src"/*; do case $f in "$src/testdata") ;; *) cp -R "$f" "$r5co/scheduler/" ;; esac; done
git -C "$r5co" init -q 2>/dev/null; git -C "$r5co" add -A >/dev/null 2>&1
git -C "$r5co" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m fixture >/dev/null 2>&1
# priority.json of alpha: issue 8 (the fixture's issue folder with a FAILED) is marked by its label
printf '{"version": 1, "issues": [{"number": 8, "marked_at": "2026-11-30T09:00:00Z", "by": "label"}]}\n' >"$r5a/priority.json"
cat >"$tmp/c5.py" <<'EOP'
import http.client, socket, sys
class C(http.client.HTTPConnection):
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX); self.sock.settimeout(10); self.sock.connect(sys.argv[1])
try:
    c = C("localhost")
    c.request(sys.argv[2], sys.argv[3])
    r = c.getresponse(); b = r.read()
    open(sys.argv[4], "wb").write(b); print(r.status)
except Exception:
    open(sys.argv[4], "wb").write(b""); print("000")
EOP
req5() { code=$(python3 -I "$tmp/c5.py" "$r5sock" "$1" "$2" "$tmp/resp" 2>/dev/null); [ -n "$code" ] || code=000; }
snap5() {
	find "$r5data" "$r5home" ! -type s ! -name api.sock ! -name api.lock ! -name loop.lock \
		-exec sh -c 'for f; do if [ -d "$f" ]; then echo "d $f"; else echo "f $f $(stat -c "%s %Y" "$f") $(cksum <"$f")"; fi; done' sh {} + | sort
}
NOODLEBOT_DATA=$r5data HOME=$r5home python3 "$r5co/scheduler/api.py" >"$tmp/r5.out" 2>&1 &
r5pid=$!; pids="$pids $r5pid"
i=0; up=0
while [ $i -lt 100 ] && kill -0 "$r5pid" 2>/dev/null; do
	[ -S "$r5sock" ] && { req5 GET /v1/repos; [ "$code" = 200 ] && { up=1; break; }; }
	sleep 0.1; i=$((i + 1))
done
if [ $up = 1 ]; then pass "T05-AC-10 setup: api.py serves"; else fail "T05-AC-10 setup: api.py did not serve: $(head -c 200 "$tmp/r5.out")"; fi
R=/v1/repos/acme/alpha
rec=$r5a/priority-requests

# refused: that status, a JSON error body, and no file changed
refused() { # refused <what> <METHOD> <path> <status>
	snap5 >"$tmp/s5.before"; req5 "$2" "$3"; snap5 >"$tmp/s5.after"
	if [ "$code" = "$4" ] && [ "$(jx "d['version'] == 1 and isinstance(d['error'], str)")" = True ]; then pass "T05-AC-10: $1 is answered $4 with a JSON error body"; else fail "T05-AC-10: $1 answered $code, not $4: $(head -c 150 "$tmp/resp")"; fi
	if cmp -s "$tmp/s5.before" "$tmp/s5.after"; then pass "T05-AC-10: $1 changes no file"; else fail "T05-AC-10: $1 changed: $(diff "$tmp/s5.before" "$tmp/s5.after" | head -n 4 | tr '\n' ' ')"; fi
}
# recok <issue> <mark|unmark>: the request record is one line, the word and a UTC time
recok() { [ -f "$rec/$1" ] && [ "$(wc -l <"$rec/$1")" -le 1 ] && grep -qE "^$2 [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\$" "$rec/$1"; }

req5 GET $R/priority
if [ "$code" = 200 ]; then pass "T05-AC-10: GET .../priority is answered 200"; else fail "T05-AC-10: GET .../priority answered $code: $(head -c 150 "$tmp/resp")"; fi
if [ "$(jx "d['version'] == 1 and [x['number'] for x in d['issues']] == [8]")" = True ]; then pass "T05-AC-10: GET .../priority lists the priority issues of priority.json (issue 8)"; else fail "T05-AC-10: GET .../priority body: $(head -c 200 "$tmp/resp")"; fi
refused "GET .../priority of an unknown repository" GET /v1/repos/acme/ghost/priority 404
refused "POST .../priority/9 of an unknown repository" POST /v1/repos/acme/ghost/priority/9 404
refused "DELETE .../priority/9 of an unknown repository" DELETE /v1/repos/acme/ghost/priority/9 404
refused "POST of an unknown issue (99: no folder state/alpha/issue/99)" POST $R/priority/99 404
refused "DELETE of an unknown issue (99)" DELETE $R/priority/99 404
refused "POST of an issue priority.json lists (8)" POST $R/priority/8 409
refused "DELETE of an unmarked issue (9)" DELETE $R/priority/9 409

# the valid request: POST, then (nothing synced yet) a second POST is refused, DELETE ends it, a second DELETE is refused
snap5 >"$tmp/s5.before"; req5 POST $R/priority/9; snap5 >"$tmp/s5.after"
if [ "$code" = 202 ]; then pass "T05-AC-10: POST .../priority/9 is answered 202"; else fail "T05-AC-10: POST .../priority/9 answered $code: $(head -c 150 "$tmp/resp")"; fi
if [ "$(jx "d['version'] == 1 and isinstance(d['control'], str) and isinstance(d['target'], str) and '$rec/9' in d['wrote']")" = True ]; then pass "T05-AC-10: the 202 of POST names the request record it wrote"; else fail "T05-AC-10: the 202 of POST: $(head -c 250 "$tmp/resp")"; fi
if recok 9 mark; then pass "T05-AC-10: POST writes state/alpha/priority-requests/9: 'mark <UTC time>'"; else fail "T05-AC-10: POST wrote no one-line 'mark <time>' record at $rec/9: [$(cat "$rec/9" 2>/dev/null)]"; fi
got=$(diff "$tmp/s5.before" "$tmp/s5.after" | grep '^[<>] f ' | awk '{print $3}' | sort -u | tr '\n' ' ')
if [ "$got" = "$rec/9 " ]; then pass "T05-AC-10: POST changes only its request record"; else fail "T05-AC-10: POST changed [$got], not [$rec/9 ]"; fi
refused "POST of an issue with a pending mark (9)" POST $R/priority/9 409
snap5 >"$tmp/s5.before"; req5 DELETE $R/priority/9; snap5 >"$tmp/s5.after"
if [ "$code" = 202 ]; then pass "T05-AC-10: DELETE .../priority/9 is answered 202"; else fail "T05-AC-10: DELETE .../priority/9 answered $code: $(head -c 150 "$tmp/resp")"; fi
if recok 9 unmark; then pass "T05-AC-10: DELETE writes state/alpha/priority-requests/9: 'unmark <UTC time>'"; else fail "T05-AC-10: DELETE wrote no one-line 'unmark <time>' record at $rec/9: [$(cat "$rec/9" 2>/dev/null)]"; fi
refused "DELETE of an issue whose mark was just ended (9)" DELETE $R/priority/9 409
req5 POST $R/priority/9
if [ "$code" = 202 ] && recok 9 mark; then pass "T05-AC-10: after the unmark, POST .../priority/9 marks again (202, 'mark <time>')"; else fail "T05-AC-10: POST after the unmark answered $code, record [$(cat "$rec/9" 2>/dev/null)]"; fi

# change 7, the issues the control knows: one with no folder state/alpha/issue/<N> is known too when a node spec on main names it on its
# **Resolves:** line (the clone $data/repos/alpha, origin/main:nodes/*.md, as loop.sh and site.py read the specs), or when priority.json lists it
# (this contract fixes the clone's place; issue 99 stays unknown above: no folder, no spec names it, priority.json does not list it)
r5clone=$r5data/repos/alpha
mkdir -p "$r5clone/nodes"
printf '# N12 resolves-one\n\n**Resolves:** #77\n' >"$r5clone/nodes/N12-resolves-one.md"
git -C "$r5clone" init -q 2>/dev/null; git -C "$r5clone" add -A >/dev/null 2>&1
git -C "$r5clone" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m specs >/dev/null 2>&1
git -C "$r5clone" update-ref refs/remotes/origin/main HEAD 2>/dev/null
[ ! -d "$r5a/issue/77" ] && [ ! -d "$r5a/issue/55" ] || fail "T05-AC-10 setup: issues 77 and 55 must have no folder"
req5 POST $R/priority/77
if [ "$code" = 202 ]; then pass "T05-AC-10: POST of an issue with no folder that a node spec on main names on its Resolves line (77) is answered 202"; else fail "T05-AC-10: POST .../priority/77 (named by a spec's Resolves line) answered $code: $(head -c 150 "$tmp/resp")"; fi
if recok 77 mark; then pass "T05-AC-10: POST of 77 writes state/alpha/priority-requests/77: 'mark <UTC time>'"; else fail "T05-AC-10: POST of 77 wrote no one-line 'mark <time>' record at $rec/77: [$(cat "$rec/77" 2>/dev/null)]"; fi
refused "POST of 77 with a pending mark" POST $R/priority/77 409
printf '{"version": 1, "issues": [{"number": 8, "marked_at": "2026-11-30T09:00:00Z", "by": "label"}, {"number": 55, "marked_at": "2026-11-30T10:00:00Z", "by": "label"}]}\n' >"$r5a/priority.json"
req5 DELETE $R/priority/55
if [ "$code" = 202 ]; then pass "T05-AC-10: DELETE of an issue with no folder that priority.json lists (55) is answered 202"; else fail "T05-AC-10: DELETE .../priority/55 (listed by priority.json) answered $code: $(head -c 150 "$tmp/resp")"; fi
if recok 55 unmark; then pass "T05-AC-10: DELETE of 55 writes state/alpha/priority-requests/55: 'unmark <UTC time>'"; else fail "T05-AC-10: DELETE of 55 wrote no one-line 'unmark <time>' record at $rec/55: [$(cat "$rec/55" 2>/dev/null)]"; fi
req5 POST $R/priority/55
if [ "$code" = 202 ] && recok 55 mark; then pass "T05-AC-10: after that DELETE, POST of 55 (no folder, listed by priority.json) is answered 202 and marks again"; else fail "T05-AC-10: POST .../priority/55 after its unmark answered $code, record [$(cat "$rec/55" 2>/dev/null)]"; fi
if [ ! -s "$tmp/gh.log" ]; then pass "T05-AC-10: the requests called no gh"; else fail "T05-AC-10: gh was called by a request"; fi
kill -9 "$r5pid" 2>/dev/null; wait "$r5pid" 2>/dev/null
[ $fails = 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
