#!/bin/sh
# `bats check` must exit non-zero when type-checking fails, so CI and
# scripts can rely on the exit status.
# check-compiles-nothing (bats#812, keyword: check compiles nothing), a test written in bats on the test driver
# (bats#760), is built here with this bats and the repository and run.
# usage: tests/check-fails/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=$(cd "$2" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
. "$(dirname "$0")/../keep-on-fail.sh"
# Run in a copy, so nothing the commands write lands in the checkout
cp -R "$HERE/bats.toml" "$HERE/src" "$TMP/"
cd "$TMP"
rm -rf build dist
if "$BATS" check >/dev/null 2>&1; then
  echo "FAIL: bats check exited 0 on an ill-typed package"
  exit 1
fi
rm -rf build dist
echo "check-fails: ok"

# check-compiles-nothing: tests/check-compiles-nothing, a test written in bats on the test driver (bats#760), built here and run
NOTHING_TEST=$HERE/../check-compiles-nothing
if ! (cd "$NOTHING_TEST" && "$BATS" build --only debug --only native --repository "$REPO") > "$TMP/nothing-build.log" 2>&1; then
  cat "$TMP/nothing-build.log"
  echo "FAIL: the check-compiles-nothing test did not build"
  exit 1
fi
if ! (cd "$NOTHING_TEST" && ./dist/debug/check_compiles_nothing "$BATS"); then
  echo "FAIL: a case of the check-compiles-nothing test failed"
  exit 1
fi
echo "check-compiles-nothing: ok"
