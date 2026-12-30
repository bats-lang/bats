#!/bin/bash
# bats mutate <module> (bats-lang/bats#663, keyword: mutate): each false variant of a lemma's statement must be
# rejected by the compiler. A vacuous lemma (vacuous_five: its quantifier has no value) has its variants
# accepted, which fails the command; the --known file that explains them passes it; the module is written back
# as it was and the log removed; --list runs no compiler; a usage error is 2. Detail: .claude/rules/cli.md.
# usage: tests/mutate/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=$(cd "$2" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $*" >&2; echo "--- stdout" >&2; cat "$TMP/out" >&2; echo "--- stderr" >&2; cat "$TMP/err" >&2; exit 1; }
# Run in a copy, so nothing the commands write lands in the checkout
mkdir -p "$TMP/package"
cp -R "$HERE/bats.toml" "$HERE/src" "$HERE/known.txt" "$TMP/package/"
cd "$TMP/package"
"$BATS" check --repository "$REPO" > "$TMP/out" 2> "$TMP/err" || fail "the fixture does not check"

# --list: the control and the variants of each lemma, no compiler
"$BATS" mutate --list src/lib.bats > "$TMP/out" 2> "$TMP/err" || fail "--list exited $?"
grep -qxF 'control src/lib.bats successor_above control: [n < n + 1] void' "$TMP/out" || fail "--list has no control of successor_above"
grep -qxF 'mutant  src/lib.bats vacuous_five guard==: [n == (5) + 1 ] void' "$TMP/out" || fail "--list has no guard== of vacuous_five"
grep -qxF 'mutant  src/lib.bats below_double bound<=: [n <= 1 * n] void' "$TMP/out" || fail "--list has no bound<= of below_double"

# the vacuous lemma's accepted mutants fail the command
"$BATS" mutate --repository "$REPO" src/lib.bats > "$TMP/out" 2> "$TMP/err"
rc=$?
[ "$rc" = 1 ] || fail "a lemma with an accepted mutant exited $rc, not 1"
grep -qxF 'ACCEPTED  src/lib.bats vacuous_five probe 1==2: [1 == 2] void' "$TMP/out" || fail "the probe of vacuous_five is not ACCEPTED"
grep -qxF 'ACCEPTED  src/lib.bats vacuous_five guard==: [n == (5) + 1 ] void' "$TMP/out" || fail "guard== of vacuous_five is not ACCEPTED"
grep -q '^REJECTED  src/lib.bats successor_above probe 1==2: unsolved constraint' "$TMP/out" || fail "the probe of successor_above is not REJECTED"
grep -q '^REJECTED  src/lib.bats twice_at_least bound+1: unsolved constraint' "$TMP/out" || fail "bound+1 of the public twice_at_least is not REJECTED"
grep -qxF "SKIPPED  src/lib.bats below_double: recursive (--inplace checks the module's dependents again for each of its mutants)" "$TMP/out" || fail "the recursive below_double is not SKIPPED"
grep -qxF '4 mutant(s) rejected, 2 accepted, 0 broken, 0 controls failed' "$TMP/out" || fail "the summary is not 4 rejected and 2 accepted"
grep -qxF 'check src/lib.bats: started' "$TMP/err" || fail "no line says that a check began (keyword: check bound)"
grep -qxF 'check src/lib.bats: exit 1' "$TMP/err" || fail "no line says how a check ended (keyword: check bound)"
cmp -s src/lib.bats "$HERE/src/lib.bats" || fail "the module was not written back as it was"
[ ! -e .bats-mutate.log ] || fail "the log .bats-mutate.log was left"

# the known file explains them; --inplace changes the recursive lemma where it stands
"$BATS" mutate --repository "$REPO" --known known.txt --inplace src/lib.bats > "$TMP/out" 2> "$TMP/err" || fail "the explained mutants exited $?, not 0"
grep -qxF 'KNOWN     src/lib.bats vacuous_five guard==: [n == (5) + 1 ] void  (its quantifier has no value: the fixture of a vacuous lemma)' "$TMP/out" || fail "guard== of vacuous_five is not KNOWN"
grep -q '^REJECTED  src/lib.bats below_double bound+1 (in place): unsolved constraint' "$TMP/out" || fail "bound+1 of below_double is not REJECTED in place"
grep -qxF 'KNOWN     src/lib.bats below_double bound<=: [n <= 1 * n] void  (n <= 1 * n is true: an equivalent mutant)' "$TMP/out" || fail "bound<= of below_double is not KNOWN"
grep -qxF '6 mutant(s) rejected, 0 accepted, 0 broken, 0 controls failed' "$TMP/out" || fail "the summary is not 6 rejected"
cmp -s src/lib.bats "$HERE/src/lib.bats" || fail "the module was not written back as it was after --inplace"

# --only: that lemma alone
"$BATS" mutate --repository "$REPO" --only successor_above src/lib.bats > "$TMP/out" 2> "$TMP/err" || fail "--only successor_above exited $?"
grep -qxF '2 mutant(s) rejected, 0 accepted, 0 broken, 0 controls failed' "$TMP/out" || fail "--only did not run successor_above alone"

# usage errors
"$BATS" mutate > "$TMP/out" 2> "$TMP/err"
[ $? = 2 ] || fail "mutate with no module did not exit 2"
"$BATS" mutate --unknown src/lib.bats > "$TMP/out" 2> "$TMP/err"
[ $? = 2 ] || fail "an unknown option did not exit 2"
echo "mutate: ok"
