"""S50: a third target adapter for scheduler/harness-s50.test.sh, registered with harness.register_adapter(name, path).

The module contract the fixture assumes: an adapter module exports a function per operation it supports, named as in
harness.TARGET_OPERATIONS; an operation whose function is absent is unavailable. This one has no resume and no header
support.

    validate(target, provider) -> {"status": ..., "reasons": [...]}
    capabilities(target, provider) -> {"kinds": [...], "roles": [...], "headers": {"native": [...], "mapped": bool}}
    start(request, launch) -> int        launch is the dict the registry wrote to <state_dir>/launch.json
    events(state_dir) -> list

It names no adapter, so it works under any registered name.
"""
import json
import os


def validate(target, provider):
    if provider.headers:
        return {"status": "unavailable", "reasons": ["headers are not supported"]}
    return {"status": "ok", "reasons": []}


def capabilities(target, provider):
    return {"kinds": ["issue"], "roles": [], "headers": {"native": [], "mapped": False}}


def start(request, launch):
    with open(os.path.join(request["state_dir"], "synth.json"), "w", encoding="utf-8") as f:
        json.dump({"model": request["target"].model, "effort": request["target"].effort,
                   "conversation_id": launch["conversation_id"]}, f)
    return 0


def events(state_dir):
    return [{"t": None, "type": "start", "session": "synth-1"}]
