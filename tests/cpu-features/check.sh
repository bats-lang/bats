#!/bin/sh
# A package names the CPU features its C is compiled for, per target (bats-lang/bats#551, keyword:
# cpu-features, .claude/rules/stamp.md): [cpu] of bats.toml has a key for each architecture
# (x86_64, aarch64), whose value is the feature names, and the native C of that package is compiled
# with -m<feature> (x86_64) or -march=armv8-a+<feature> (aarch64). The choice is made at build time
# from the target clang reports, never by asking the CPU at run time, and the baseline (no feature) is
# what a target with no key gets. The text of the choice is in the `flags` line of build/.bats_stamp,
# so a different one drops build/ ("flags differs").
#  * The fixture's C uses an instruction of the extension (x86_64: sha256msg1, which clang refuses
#    without -msha; aarch64: the macro __ARM_FEATURE_SHA2 that +crypto defines) and prints which
#    form was compiled, so a build with the features and one without are told apart by the program.
#  * Cases: the features (the program runs the SHA instruction and checks it against scalar C), the
#    baseline of the same source with no [cpu], the key of the other architecture only (baseline,
#    and no cpu text in the stamp), other features (build/ dropped), a dependency's [cpu] applied to
#    the dependency's C only, and the same build twice (build/ kept).
# usage: tests/cpu-features/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=$2
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $1"; exit 1; }
unset BATS_REPOSITORY BATS_SLOTS BATS_LOCK_DIR BATS_SLOT_HELD BATS_CACHE_DIR BATS_COMMIT

case "$(uname -m)" in
  x86_64|amd64) HOST=x86_64; OTHER=aarch64; FEATURES='sha sse4.1';;
  arm64|aarch64) HOST=aarch64; OTHER=x86_64; FEATURES='crypto';;
  *) echo "SKIP: no CPU features are named for $(uname -m)"; exit 0;;
esac

# the C of a package: probe () is 1 when the extension was compiled in and works, else 0
cat > "$TMP/probe.bats" <<'B'
$UNSAFE begin
%{
#if defined(__x86_64__) && defined(__SHA__)
#include <immintrin.h>
static unsigned _ror (unsigned x, int n) { return (x >> n) | (x << (32 - n)); }
static unsigned _sigma0 (unsigned x) { return _ror(x, 7) ^ _ror(x, 18) ^ (x >> 3); }
static int NAME_probe (void) {
  unsigned a[4] = {1, 2, 3, 0x80000000u}, b[4] = {5, 6, 7, 8}, r[4];
  __m128i x = _mm_loadu_si128((const __m128i *)a), y = _mm_loadu_si128((const __m128i *)b);
  _mm_storeu_si128((__m128i *)r, _mm_sha256msg1_epu32(x, y));
  return r[0] == a[0] + _sigma0(a[1]) && r[1] == a[1] + _sigma0(a[2])
    && r[2] == a[2] + _sigma0(a[3]) && r[3] == a[3] + _sigma0(b[0]);
}
#elif defined(__ARM_FEATURE_SHA2)
static int NAME_probe (void) { return 1; }
#else
static int NAME_probe (void) { return 0; }
#endif
%}
end
B

mkproject() { # <dir> <name> <cpu table text or empty>
  mkdir -p "$1/src/bin"
  { printf '[package]\nname = "%s"\nkind = "bin"\nunsafe = true\n' "$2"; [ -z "$3" ] || printf '\n[cpu]\n%s\n' "$3"
  } > "$1/bats.toml"
  sed "s/NAME/$2/g" "$TMP/probe.bats" > "$1/src/bin/$2.bats"
  printf 'implement main0 () = println! ("probe ", $UNSAFE begin $extfcall(int, "%s_probe") end)\n' "$2" >> "$1/src/bin/$2.bats"
}
build() { # <dir> <log>
  (cd "$1" && "$BATS" -v build --only debug --only native --repository "$REPO") > "$2" 2>&1 || { cat "$2"; fail "build in $1"; }
}
P=$TMP/cpufix
mkproject "$P" cpufix "$HOST = \"$FEATURES\""
build "$P" "$TMP/with.log"
[ "$("$P/dist/debug/cpufix")" = "probe 1" ] || fail "the program built with the features does not run the extension"
grep -q "^flags .*; cpu $HOST: \.=$FEATURES; \$" "$P/build/.bats_stamp" || { cat "$P/build/.bats_stamp"; fail "the stamp does not hold the features"; }
cp "$P/build/.bats_stamp" "$TMP/with.stamp"

# the same build again keeps build/
sleep 1
build "$P" "$TMP/again.log"
grep -q '^bats: dropping build/' "$TMP/again.log" && fail "an unchanged build dropped build/"
cmp "$P/build/.bats_stamp" "$TMP/with.stamp" || fail "the stamp changed"

# other features: build/ is dropped, the flags line is the one that differs
sleep 1
OTHERF=$(case $HOST in x86_64) echo sha;; *) echo 'crypto sha2';; esac)
printf '[package]\nname = "cpufix"\nkind = "bin"\nunsafe = true\n\n[cpu]\n%s = "%s"\n' "$HOST" "$OTHERF" > "$P/bats.toml"
build "$P" "$TMP/other.log"
grep -q '^bats: dropping build/ (made by another bats: flags differs)$' "$TMP/other.log" || { cat "$TMP/other.log"; fail "other features did not drop build/ for flags"; }
[ "$("$P/dist/debug/cpufix")" = "probe 1" ] || fail "the program built with other features"

# the baseline: no [cpu] at all, the very same source
sleep 1
printf '[package]\nname = "cpufix"\nkind = "bin"\nunsafe = true\n' > "$P/bats.toml"
build "$P" "$TMP/base.log"
grep -q '^bats: dropping build/ (made by another bats: flags differs)$' "$TMP/base.log" || { cat "$TMP/base.log"; fail "removing [cpu] did not drop build/ for flags"; }
[ "$("$P/dist/debug/cpufix")" = "probe 0" ] || fail "the baseline build is not the baseline"
grep -q '; cpu ' "$P/build/.bats_stamp" && fail "the baseline stamp holds a cpu text"

# only the other architecture's key: this target has none, so it is the baseline, stamp as before
sleep 1
printf '[package]\nname = "cpufix"\nkind = "bin"\nunsafe = true\n\n[cpu]\n%s = "sha"\n' "$OTHER" > "$P/bats.toml"
build "$P" "$TMP/otherarch.log"
grep -q '^bats: dropping build/' "$TMP/otherarch.log" && fail "a key of another architecture dropped build/"
[ "$("$P/dist/debug/cpufix")" = "probe 0" ] || fail "the key of another architecture was applied"

# a dependency's [cpu] is applied to the dependency's C, the project's has none
D=$TMP/cpudep
mkproject "$D" cpudep "$HOST = \"$FEATURES\""
rm -rf "$D/src/bin"; mkdir -p "$D/src"
sed -e 's/kind = "bin"/kind = "lib"/' "$D/bats.toml" > "$D/bats.toml.new" && mv "$D/bats.toml.new" "$D/bats.toml"
sed "s/NAME/cpudep/g" "$TMP/probe.bats" > "$D/src/lib.bats"
printf '#pub fun cpudep_probe (): int\n\nimplement cpudep_probe () = $UNSAFE begin $extfcall(int, "cpudep_probe") end\n' >> "$D/src/lib.bats"
R=$TMP/cpuroot
mkdir -p "$R/src/bin"
printf '[package]\nname = "cpuroot"\nkind = "bin"\n\n[dependencies]\n"cpudep" = { path = "../cpudep" }\n' > "$R/bats.toml"
printf '#use cpudep as D\n\nimplement main0 () = println! ("probe ", $D.cpudep_probe ())\n' > "$R/src/bin/cpuroot.bats"
build "$R" "$TMP/dep.log"
[ "$("$R/dist/debug/cpuroot")" = "probe 1" ] || fail "a dependency's features were not applied to its C"
grep -q "^flags .*; cpu $HOST: cpudep=$FEATURES; \$" "$R/build/.bats_stamp" || { cat "$R/build/.bats_stamp"; fail "the stamp does not name the dependency"; }
echo "ok"
