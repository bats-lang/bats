#!/bin/sh
# bats merge-group-run (bats-lang/bats#706; keyword: merge-group-run): the test is the bats program src/bin/merge_group_run_test.bats,
# built here and run on the compiler under test. This runner is only what a bats program cannot do: it copies the package so the
# checkout stays as it is, builds it, and puts the program under the name gh in a directory of its own (the file package has no
# symbolic link), because the command under test asks `gh` for the pull request and the program answers as gh.
# usage: tests/merge-group-run/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=$(cd "$2" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../keep-on-fail.sh"
mkdir -p "$TMP/package" "$TMP/standin" "$TMP/run"
cp -R "$HERE/bats.toml" "$HERE/src" "$TMP/package/"
(cd "$TMP/package" && "$BATS" build --only debug --repository "$REPO")
ln -s "$TMP/package/dist/debug/merge_group_run_test" "$TMP/standin/gh"
cd "$TMP/run"
"$TMP/package/dist/debug/merge_group_run_test" "$BATS" "$TMP/standin"
