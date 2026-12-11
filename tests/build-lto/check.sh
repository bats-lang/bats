#!/bin/sh
# A release build links its modules with link-time optimization (bats-lang/bats#265, keyword: lto):
# a function of one module called from another is inlined into the caller, so the linked binary
# holds no call to it; a debug build keeps each module's own -O0 and its call. The check reads
# the binary's calls (objdump -d), so it does not depend on the machine's speed.
# Non-bats code of ours (quire#646): the avenue exhausted is a bats test, and none can run a built
# binary's disassembly in a scratch project until the driver of bats#284 exists; objdump is a
# third-party tool used as it is.
# usage: tests/build-lto/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
export BATS_CACHE_DIR=
mkdir -p "$TMP/p/src/bin"
printf '[package]\nname = "lto"\nkind = "bin"\n' > "$TMP/p/bats.toml"
printf '#include "share/atspre_staload.hats"\n\n#pub fn bump (x: int): int\n\nimplement bump (x) = x + 1\n' > "$TMP/p/src/m.bats"
printf '#include "share/atspre_staload.hats"\nstaload "m.sats"\nimplement main0 () = println! (bump (41))\n' > "$TMP/p/src/bin/lto.bats"
cd "$TMP/p"
"$BATS" build --only debug --only native --only release > out 2> err || { echo "FAIL: build"; cat out err; exit 1; }
calls() { objdump -d "$1" | grep -E '(call|jmp) .*__bump>' | wc -l; }
[ "$(calls dist/debug/lto)" -ge 1 ] || { echo "FAIL: the debug binary has no call to bump (per-module -O0 is kept)"; exit 1; }
[ "$(calls dist/release/lto)" -eq 0 ] || { echo "FAIL: the release binary calls bump, which link-time optimization inlines"; objdump -d dist/release/lto | grep -E '(call|jmp) .*__bump>'; exit 1; }
[ "$(dist/release/lto)" = 42 ] || { echo "FAIL: the release binary does not print 42"; exit 1; }
echo "build-lto: ok"
