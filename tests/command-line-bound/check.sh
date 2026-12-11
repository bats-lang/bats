#!/bin/sh
# A command line of 4096 bytes or longer is more than bats reads: it is an error that names
# the bound and exits non-zero, never the usage line with status 0 (bats-lang/bats#670, keyword:
# command-line-bound). The line here is a first word of 4200 bytes: the cut line (4095 bytes) is
# an unknown command, which the old bats answered with the usage line and status 0. A short line
# is read as before.
# Non-bats code of ours: it runs a built binary on a command line of a given length, which a bats
# test cannot do until the test driver of bats#284 exists (the avenue exhausted is a bats test).
# usage: tests/command-line-bound/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
cd "$TMP"
word=$(head -c 4200 /dev/zero | tr '\0' x)
rc=0; "$BATS" "$word" > out.log 2> err.log || rc=$?
[ $rc -ne 0 ] || { echo "FAIL: a line over 4096 bytes exited 0: $(cut -c1-100 out.log err.log)"; exit 1; }
grep -q "4096 bytes or longer" err.log || { echo "FAIL: stderr does not name the bound: $(cut -c1-100 err.log)"; exit 1; }
! grep -q "usage:" out.log err.log || { echo "FAIL: a line over 4096 bytes printed usage"; exit 1; }
rc=0; "$BATS" --help > out.log 2> err.log || rc=$?
[ $rc -eq 0 ] || { echo "FAIL: --help exited $rc"; exit 1; }
echo "command-line-bound: ok"
