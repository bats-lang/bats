---
paths:
  - tests/run-fixtures/**
  - .github/workflows/check.yml
---

# Fixture times (bats-lang/bats#595, keyword: fixture-times)

The `Fixture tests` step of `check.yml` runs `tests/run-fixtures.sh dist/debug/bats ~/repository`, which runs each `tests/*/check.sh` in turn (extra arguments name the scripts instead, as the test does). The step was 56 to 106 minutes with no time for any fixture in its log, and a job still running cannot be downloaded, so where the time went could not be read.

