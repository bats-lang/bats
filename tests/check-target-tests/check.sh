#!/bin/sh
# A test in a #target block runs only on the targets the block keeps
# (bats-lang/bats#699, keyword: native-only tests): bats check builds for
# native and wasm, and the wasm pass blanks a #target native block, so its
# dispatch must not call the tests that block holds; bats test runs them
# natively and leaves them out of the wasm run. Three placements: a
# $UNITTEST.run block (native by default) in a #target native block, a
# $UNITTEST.run(native, wasm) block in one, and a #target native block in a
# $UNITTEST.run(native, wasm) block beside a test of both targets.
# usage: tests/check-target-tests/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
d=$TMP/p; mkdir -p "$d/src"
printf '[package]\nname = "tt"\nkind = "lib"\n' > "$d/bats.toml"
cat > "$d/src/lib.bats" <<'B'
#include "share/atspre_staload.hats"

#pub fn double (x: int): int

implement double (x) = x + x

#target native begin
$UNITTEST.run begin
fn test_run_in_native_block (): bool = double(2) = 4
end
end

#target native begin
$UNITTEST.run(native, wasm) begin
fn test_both_in_native_block (): bool = double(3) = 6
end
end

$UNITTEST.run(native, wasm) begin
#target native begin
fn test_native_block_in_run (): bool = double(1) = 2
end
fn test_everywhere (): bool = double(0) = 0
end
B
expect() { # <file> <text>
  grep -qF -- "$2" "$1" || { echo "FAIL: no \"$2\" in:"; cat "$1"; exit 1; }
}
(cd "$d" && "$BATS" check) > "$d/out" 2>&1 || { echo "FAIL: bats check"; cat "$d/out"; exit 1; }
echo "ok check"
(cd "$d" && "$BATS" test) > "$d/out" 2>&1 || { echo "FAIL: bats test"; cat "$d/out"; exit 1; }
expect "$d/out" "running 4 native test(s)"
expect "$d/out" "  PASS test_run_in_native_block"
expect "$d/out" "  PASS test_both_in_native_block"
expect "$d/out" "  PASS test_native_block_in_run"
expect "$d/out" "running 1 wasm test(s)"
expect "$d/out" "all tests passed"
(cd "$d" && "$BATS" test --only wasm) > "$d/out" 2>&1 || { echo "FAIL: bats test --only wasm"; cat "$d/out"; exit 1; }
expect "$d/out" "running 1 wasm test(s)"
expect "$d/out" "  PASS test_everywhere"
if grep -q "native_block" "$d/out"; then echo "FAIL: the wasm run called a test of a #target native block"; cat "$d/out"; exit 1; fi
echo "ok test"
echo "check-target-tests: ok"
