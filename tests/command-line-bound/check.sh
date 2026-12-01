#!/bin/sh
# A command line of 4096 bytes or longer is more than bats reads: it is an error that names
# the bound and exits non-zero, never the usage line with status 0 (bats-lang/bats#670; the
# reproduction is quire's 106 `--only <member>` pairs). A short line is read as before.
# usage: tests/command-line-bound/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
cd "$TMP"
set --; i=0; while [ $i -lt 110 ]; do set -- "$@" --only accept/aloud-placement-matched; i=$((i+1)); done
[ $(printf "%s " "$@" | wc -c) -gt 4096 ] || { echo "FAIL: the long line is not over 4096 bytes"; exit 1; }
rc=0; "$BATS" check "$@" > out.log 2> err.log || rc=$?
[ $rc -ne 0 ] || { echo "FAIL: a line over 4096 bytes exited 0"; exit 1; }
grep -q "4096 bytes or longer" err.log || { echo "FAIL: stderr does not name the bound: $(cat err.log)"; exit 1; }
! grep -q "usage:" out.log err.log || { echo "FAIL: a line over 4096 bytes printed usage"; exit 1; }
rc=0; "$BATS" --help > out.log 2> err.log || rc=$?
[ $rc -eq 0 ] || { echo "FAIL: --help exited $rc"; exit 1; }
echo "command-line-bound: ok"
