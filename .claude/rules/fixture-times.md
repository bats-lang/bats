---
paths:
  - tests/run-fixtures/**
  - .github/workflows/check.yml
---

# Fixture times (bats-lang/bats#595, keyword: fixture-times)

The `Fixture tests` step of `check.yml` runs `bats fixture-shards run`, which runs `tests/run-fixtures/dist/debug/run_fixtures dist/debug/bats ~/repository` on the groups of a shard, each `tests/*/check.sh` in turn. The step was 56 to 106 minutes with no time for any fixture in its log, and a job still running cannot be downloaded, so where the time went could not be read.

* The clock is `monotonic_now` of process (a duration, never a file's time).
* `tests/run-fixtures` is a bats program (bats#775) that reads the clock of process (`monotonic_now`), built by the `Build the fixture runner` step; it replaced `tests/run-fixtures.sh`, the shell stopgap of quire#646.
