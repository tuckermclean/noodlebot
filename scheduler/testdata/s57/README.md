# S57 fixtures: Claude's current usage event

One `rate_limit_event` line a file, for `scheduler/usage-s57.test.sh`. `current.jsonl` is a real event of 2026-12-27 with
its ids removed: both windows in `unifiedWindows`, its time in the top-level `written_at`, no `timestamp`. The others are
that event with only these values changed:

| File | Changed |
|---|---|
| `high-five.jsonl` | the 5-hour window at 85 % |
| `high-seven.jsonl` | the 7-day window at 97 % |
| `high-both-earlier.jsonl` | both of those, written 30 minutes earlier |
| `five-only-later.jsonl` | no 7-day window, the 5-hour one at 30 %, written 10 minutes later |
| `seven-only-later.jsonl` | no 5-hour window, the 7-day one at 16 %, written 10 minutes later |
