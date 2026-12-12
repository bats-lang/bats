#!/bin/sh
# A package names modules of another package's src/ in bats.toml: [modules] copies
# them into its own src/ as they are, [native-modules] with their
# "#target wasm begin" blocks read as native, so a test package builds a bin
# package's modules for native (bats#668, keyword: source-modules); a module
# the other package does not have is an error naming it.
# usage: tests/source-modules/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
mkdir -p "$TMP/other/src/bin" "$TMP/app/src/bin"
printf '[package]\nname = "other"\nkind = "bin"\n' > "$TMP/other/bats.toml"
printf '#target wasm\n\n#include "share/atspre_staload.hats"\n\nimplement main0 () = ()\n' > "$TMP/other/src/bin/other.bats"
printf '#include "share/atspre_staload.hats"\n\n#pub fun plain (): int\n\nimplement plain () = 20\n' > "$TMP/other/src/plain.bats"
printf '#target wasm begin\n\n#include "share/atspre_staload.hats"\n\n#pub fun wasmmod (): int\n\nimplement wasmmod () = 22\n\nend\n' > "$TMP/other/src/wasmmod.bats"
printf '[package]\nname = "app"\nkind = "bin"\n\n[modules]\n"plain" = "../other"\n\n[native-modules]\n"wasmmod" = "../other"\n' > "$TMP/app/bats.toml"
printf '#include "share/atspre_staload.hats"\n\nstaload "plain.sats"\nstaload "wasmmod.sats"\n\nimplement main0 () = println! (plain () + wasmmod ())\n' > "$TMP/app/src/bin/app.bats"
cd "$TMP/app"
"$BATS" build --only debug --only native > build.log 2>&1 || { echo "FAIL: build"; cat build.log; exit 1; }
[ "$(./dist/debug/app)" = "42" ] || { echo "FAIL: the program"; exit 1; }
cmp -s "$TMP/other/src/plain.bats" src/plain.bats || { echo "FAIL: plain differs"; exit 1; }
grep -q '^#target native begin$' src/wasmmod.bats || { echo "FAIL: wasmmod not native"; exit 1; }
if grep -q '#target wasm' src/wasmmod.bats; then echo "FAIL: wasm left in wasmmod"; exit 1; fi
rm src/plain.bats src/wasmmod.bats
"$BATS" lock --repository "$2" > /dev/null 2>&1 || { echo "FAIL: lock"; exit 1; }
[ -f src/plain.bats ] && [ -f src/wasmmod.bats ] && [ -f bats.lock ] || { echo "FAIL: lock staged nothing"; exit 1; }
rm "$TMP/other/src/plain.bats"
rc=0; "$BATS" check > /dev/null 2> err || rc=$?
[ "$rc" = 1 ] && [ "$(cat err)" = "error: source module 'plain': cannot read '../other/src/plain.bats'" ] || { echo "FAIL: missing module"; cat err; exit 1; }
echo "source-modules: ok"
