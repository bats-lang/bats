#!/bin/sh
# A module shares one implement of another package's template for its own type with the modules that
# staload it (bats-lang/bats#660, keyword: share-instance, .claude/rules/overrides.md): patsopt finds an
# implement only in the file it compiles or in a .dats that file staloads itself, so a module that called
# $P.ret<settled> for a type of another module needed its own implement $P.dispose<settled>, which the
# orphan rule's "an instance is implemented in one module only" refuses (bats#565, bats#568).
# `#pub implement` puts the implement in build/.../bats_instances/<module>.dats, which the module and
# every module that staloads its .sats staload. Each case is a project of its own with the real promise
# package, locked from the repository:
#  * shared: module a declares settled and shares $P.dispose<settled>; it and the binary call
#    $P.ret<settled>; the binary builds and runs, and both disposes print;
#  * unshared: the same with a plain implement in a: the binary's instance has no implementation (the
#    control: what the feature changes);
#  * twice: a shares it and the binary implements it again: refused under BATS_ORPHAN_ERROR=1 before
#    patsopt runs, as an instance implemented more than once by the package;
#  * private: a shared implement that names a function a does not export is an error at its .bats line;
#  * unsafe: a $extfcall in a shared implement is refused as anywhere else.
# Why this is a shell script: as tests/foreign-implement/check.sh says (the built compiler run on
# planted projects; bats#284 is the driver in bats that would replace it).
# usage: tests/shared-instance/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=$(cd "$2" && pwd)
. "$(dirname "$0")/../keep-on-fail.sh"
unset BATS_CACHE_DIR BATS_COLD BATS_ORPHAN_ERROR
NO_COLOR=1
export NO_COLOR
FAILED=0

# project <case> <a's line 10>: a project in $TMP/<case>, its module a and its binary m
project() {
  d=$TMP/$1
  mkdir -p "$d/src/bin"
  printf '[package]\nname = "shared"\nkind = "bin"\n\n[dependencies]\npromise = ""\n' > "$d/bats.toml"
  cat > "$d/src/a.bats" <<X
#include "share/atspre_staload.hats"
#use promise as P

#pub datatype settled = Undone | Final

#pub fn settled_name (s: settled): string

implement settled_name (s) = case+ s of Undone() => "undone" | Final() => "final"

$2

#pub fn finish (): void

implement finish () = \$P.discard<settled>(\$P.ret<settled>(Final()))
X
  cat > "$d/src/bin/m.bats" <<'X'
#include "share/atspre_staload.hats"
#use promise as P
staload "a.sats"

implement main0 () = let
  val () = $P.discard<settled>($P.ret<settled>(Undone()))
in finish () end
X
  (cd "$d" && "$BATS" lock --repository "$REPO") > "$d/lock.log" 2>&1 ||
    { echo "FAIL $1: lock"; cat "$d/lock.log"; FAILED=$((FAILED + 1)); }
}
fail() { echo "FAIL $1: $2"; FAILED=$((FAILED + 1)); }
# has <case> <text>: whether the case's stderr holds the text
has() { grep -qF -- "$2" "$TMP/$1/err"; }

project shared '#pub implement $P.dispose<settled> (s) = println! ("disposed ", settled_name(s))'
if (cd "$TMP/shared" && "$BATS" build --only debug --only native --repository "$REPO") > "$TMP/shared/out" 2> "$TMP/shared/err"; then
  run=$("$TMP/shared/dist/debug/m")
  if [ "$run" = "disposed undone
disposed final" ]; then echo "ok shared"
  else fail shared "the binary printed: $run"; fi
  [ -f "$TMP/shared/build/src/bats_instances/a.dats" ] || fail shared "no bats_instances/a.dats"
else fail shared "the build failed"; cat "$TMP/shared/err"; fi

project unshared 'implement $P.dispose<settled> (s) = println! ("disposed ", settled_name(s))'
if (cd "$TMP/unshared" && "$BATS" build --only debug --only native --repository "$REPO") > "$TMP/unshared/out" 2> "$TMP/unshared/err"; then
  fail unshared "an instance with no implementation in the binary built"
elif has unshared "error: template 'dispose' has no implementation for the instance dispose<"; then echo "ok unshared"
else fail unshared "another error"; cat "$TMP/unshared/err"; fi

project twice '#pub implement $P.dispose<settled> (s) = println! ("disposed ", settled_name(s))'
printf '\nimplement $P.dispose<settled> (_) = ()\n' >> "$TMP/twice/src/bin/m.bats"
if (cd "$TMP/twice" && BATS_ORPHAN_ERROR=1 "$BATS" check --repository "$REPO") > "$TMP/twice/out" 2> "$TMP/twice/err"; then
  fail twice "a second implement of the instance passed"
elif has twice "is implemented more than once by this package" && [ ! -d "$TMP/twice/build/src" ]; then echo "ok twice"
else fail twice "another error, or patsopt ran"; cat "$TMP/twice/err"; fi

project private 'fn private_name (s: settled): string = "p"
#pub implement $P.dispose<settled> (s) = println! ("disposed ", private_name(s))'
if (cd "$TMP/private" && "$BATS" check --repository "$REPO") > "$TMP/private/out" 2> "$TMP/private/err"; then
  fail private "a shared implement that names a private function passed"
elif has private "src/a.bats: " && has private "(line=11, " && has private "[private_name] is unrecognized"; then echo "ok private"
else fail private "the error does not point to a.bats line 11"; cat "$TMP/private/err"; fi

project unsafe '#pub implement $P.dispose<settled> (s) = $extfcall(void, "puts", "x")'
if (cd "$TMP/unsafe" && "$BATS" check --repository "$REPO") > "$TMP/unsafe/out" 2> "$TMP/unsafe/err"; then
  fail unsafe "a \$extfcall in a shared implement passed"
elif has unsafe "'\$extfcall' is not allowed outside of \$UNSAFE begin...end block"; then echo "ok unsafe"
else fail unsafe "another error"; cat "$TMP/unsafe/err"; fi

if [ "$FAILED" -gt 0 ]; then echo "shared-instance: $FAILED failed"; exit 1; fi
echo "shared-instance: ok"
