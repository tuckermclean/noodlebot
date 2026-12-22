"""Offline stdio app-server fixture. Record only method names, never request bodies."""

import json
import os
from pathlib import Path
import select
import sys
import time


def trace(value):
    log = os.environ.get("S45_REQUESTS")
    if log:
        with open(log, "a", encoding="utf-8") as stream:
            print(value, file=stream)


def send(request, **response):
    print(json.dumps(dict(id=request["id"], **response)), flush=True)


def configured_reply():
    path = os.environ.get("S45_RESPONSE")
    if path:
        return Path(path).read_text(encoding="utf-8")
    shape = json.loads(Path(__file__).with_name("rate-limits.json").read_text(encoding="utf-8"))
    clock = os.environ.get("S45_CLOCK")
    now = int(Path(clock).read_text()) if clock else int(time.time())
    used_file = os.environ.get("S45_PERCENT_FILE")
    used = float(Path(used_file).read_text()) if used_file else float(os.environ.get("S45_PERCENT", "0"))
    for snapshot in (shape["rateLimits"], shape["rateLimitsByLimitId"]["codex"]):
        # S27 checks release just over an hour ahead of the fixture clock.
        snapshot["primary"].update(usedPercent=used, resetsAt=now + int(os.environ.get("S45_RESET_IN", "7200")))
        snapshot["secondary"].update(usedPercent=0, resetsAt=now + 3 * 86400)
    return json.dumps(shape)


expected = os.environ.get("S45_EXPECT_CODEX_HOME")
presence_log = os.environ.get("S45_CREDENTIAL_FLAGS")
if presence_log:
    names = ("CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN",
             "OPENAI_API_KEY", "CODEX_API_KEY", "GH_TOKEN", "GITHUB_TOKEN")
    Path(presence_log).write_text(json.dumps({name: name in os.environ for name in names}))

if expected and (os.environ.get("CODEX_HOME") != expected or "OPENAI_API_KEY" in os.environ):
    trace("wrong-subscription-context")
    sys.exit(2)

initialized = False
for line in sys.stdin:
    request = json.loads(line)
    method = request.get("method")
    trace(method)
    if method == "initialize":
        send(request, result={"userAgent": "offline-s45-fixture"})
        initialized = True
    elif method == "initialized" and initialized:
        continue
    elif method == "account/rateLimits/read" and initialized:
        reply = configured_reply()
        gate = os.environ.get("S45_REPLY_GATE")
        if gate:
            deadline = time.monotonic() + 8
            while not Path(gate).exists() and time.monotonic() < deadline:
                if select.select([sys.stdin], [], [], 0.05)[0]:
                    sys.exit(0)
        if reply == "timeout":
            # Deliberately withhold the reply past the test deadline, even on input EOF.
            time.sleep(8)
            break
        if reply == "malformed":
            print("{invalid S45-SYNTHETIC-CREDENTIAL", flush=True)
            break
        if reply == "error":
            print("S45-SYNTHETIC-ACCOUNT", file=sys.stderr, flush=True)
            send(request, error={"code": -32000, "message": "S45-SYNTHETIC-CREDENTIAL"})
            break
        # Answer only this request. Remain on stdio to detect any extra requests.
        print('{"id":' + json.dumps(request["id"]) + ',"result":' + reply + "}", flush=True)
    else:
        sys.exit(2)
