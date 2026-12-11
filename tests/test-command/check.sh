#!/bin/sh
# bats test runs the tests of the $UNITTEST.run blocks of src/: each
# "fn <name> (): bool" is run, with Rust's PASS/FAIL lines, and a failure
# fails the command. --filter selects by substring; with no test
# selected it says "no tests found". The Rust bats's runner called the
# tests from an entry that could not see them (they were not in the
# .sats), so it never ran one.
# usage: tests/test-command/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
d=$TMP/p; mkdir -p "$d/src/bin"
printf '[package]\nname = "tc"\nkind = "lib"\n' > "$d/bats.toml"
cat > "$d/src/lib.bats" <<'B'
#include "share/atspre_staload.hats"

#pub fn double (x: int): int

implement double (x) = x + x

$UNITTEST.run begin
fn test_double (): bool = double(2) = 4
(* a test may use a let, and helpers that are not tests *)
fn helper (x: int): int = x * 3
fn test_helper (): bool = let
  val y = helper(double(1))
in y = 6 end
end
B
cat > "$d/src/extra.bats" <<'B'
#include "share/atspre_staload.hats"

$UNITTEST.run begin
fn test_wrong (): bool = 1 + 1 = 3
end
B
expect() { # <file> <text>
  grep -qF -- "$2" "$1" || { echo "FAIL: no \"$2\" in:"; cat "$1"; exit 1; }
}
# one failing test fails the run
if (cd "$d" && "$BATS" test) > "$d/out" 2>&1; then echo "FAIL: a failing test passed"; exit 1; fi
expect "$d/out" "running 3 native test(s)"
expect "$d/out" "  PASS test_double"
expect "$d/out" "  PASS test_helper"
expect "$d/out" "  FAIL test_wrong"
expect "$d/out" "error: native test failed"
# --filter
(cd "$d" && "$BATS" test --filter double) > "$d/out" 2>&1 || { echo "FAIL: --filter double"; cat "$d/out"; exit 1; }
expect "$d/out" "running 1 native test(s)"
expect "$d/out" "all tests passed"
if grep -q "test_wrong" "$d/out"; then echo "FAIL: --filter ran test_wrong"; exit 1; fi
(cd "$d" && "$BATS" test --filter nothing) > "$d/out" 2>&1
expect "$d/out" "no tests found"
# tests in a binary cannot be linked into the runner: an error, not a skip
printf '#include "share/atspre_staload.hats"\n$UNITTEST.run begin\nfn test_b (): bool = true\nend\nimplement main0 () = ()\n' > "$d/src/bin/b.bats"
if (cd "$d" && "$BATS" test --filter double) > "$d/out" 2>&1; then echo "FAIL: tests in src/bin passed"; exit 1; fi
expect "$d/out" "cannot run: move them to a module of src/"
# A module of 1000 tests compiles (one nested else for each test went past
# clang's bracket depth of 256, bats#749) and index k runs test k: each test
# prints its name, and the runner's PASS line follows the test it named
w=$TMP/many; mkdir -p "$w/src"
printf '[package]\nname = "many"\nkind = "lib"\n' > "$w/bats.toml"
{ printf '#include "share/atspre_staload.hats"\n\n#pub fn one (): int\n\nimplement one () = 1\n\n$UNITTEST.run begin\n'
  k=0; while [ $k -lt 1000 ]; do
    printf 'fn test_%d (): bool = let val () = println! ("ran test_%d") in true end\n' $k $k
    printf 'ran test_%d\n  PASS test_%d\n' $k $k >> "$w/expected"
    k=$((k + 1)); done
  printf 'end\n'; } > "$w/src/lib.bats"
(cd "$w" && "$BATS" test) > "$w/out" 2>&1 || { echo "FAIL: 1000 tests"; tail -20 "$w/out"; exit 1; }
grep -E '^(ran|  PASS|  FAIL) test_' "$w/out" > "$w/ran" || true
cmp -s "$w/expected" "$w/ran" || { echo "FAIL: 1000 tests ran other than test k at index k:"; diff "$w/expected" "$w/ran" | head -20; exit 1; }
expect "$w/out" "running 1000 native test(s)"
echo "test-command: ok"
