# S45 quota fixture

The JSON reconstructs the named Codex quota snapshot and its 300- and
10,080-minute windows described in spec PR #418 and the S45 brief. All usage
values and reset timestamps are synthetic. The response shape was observed
before the resumed run. The brief records `codex-cli 0.177.4` as the **installed
version on resume**. It does not establish the version that produced the
original observation. The fake app server does not access a login.
