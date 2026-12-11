#!/bin/sh
# bats dynamic <dir> (bats-lang/bats#546, keyword: dynamic; src/dynamic.bats): each directory of <dir>
# with a bats.toml is a dynamic test package, built against the project as uploaded to a scratch
# repository and run, as the library packages' tests/dynamic/run.sh (arith, array) did.
# Why this is a shell script: as tests/fixtures/package.sh (a bats test cannot plant a project and run the
# built bats in it; bats#284 is the open ticket for a driver in bats).
#
#  * a package with an `expected` file and one without are run, one `ok` line each, status 0;
#  * a wrong `expected` fails, and the failure shows the diff;
#  * a binary that hangs fails at --limit seconds, a binary that exits 3 fails with its status;
#  * a `ulimit-v` file puts the run under that address space (a tight one fails the run that passes without it);
#  * --only runs the named packages alone, and a name that is none is status 2, so is no repository, an
#    unknown option, a second directory, no directory, a --limit that is no number, and a directory with no package;
#  * --work keeps the work directory, a run without it leaves none;
#  * the project's files are as they were.
#
# usage: tests/dynamic/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=${2:-}
. "$(dirname "$0")/../keep-on-fail.sh"
unset BATS_COMMIT BATS_COLD BATS_MEMO_DIR XDG_CACHE_HOME BATS_REPOSITORY
export BATS_CACHE_DIR=
fail() { echo "FAIL: $*" >&2; exit 1; }
[ -n "$REPO" ] && [ -d "$REPO" ] || fail "usage: check.sh <bats> <repository-dir>"
REPO=$(cd "$REPO" && pwd)
P=$TMP/proj
mkdir -p "$P/src" "$TMP/tmp"
export TMPDIR=$TMP/tmp
printf '[package]\nname = "dynpkg"\nkind = "lib"\nversion = "1.0.0"\n' > "$P/bats.toml"
printf '#include "share/atspre_staload.hats"\n\n#pub fn one (): int(1)\n\nimplement one () = 1\n\n(* end *)\n' > "$P/src/lib.bats"
DX=$P/dx
# pkg <name> <the bin's text>
pkg() {
  mkdir -p "$DX/$1/src/bin"
  printf '[package]\nname = "%s"\nkind = "bin"\n\n[dependencies]\n"dynpkg" = ""\n' "$1" > "$DX/$1/bats.toml"
  printf '%s\n' "$2" > "$DX/$1/src/bin/$1.bats"
}
SAYS='#include "share/atspre_staload.hats"
#use dynpkg as D

implement main0 () = println! ("one is ", $D.one())'
pkg with-expected "$SAYS"
printf 'one is 1\n' > "$DX/with-expected/expected"
pkg without-expected "$SAYS"
pkg wrong-expected "$SAYS"
printf 'one is 2\n' > "$DX/wrong-expected/expected"
pkg exits-three '#include "share/atspre_staload.hats"
#use dynpkg as D

implement main0 () = let val () = println! ("leaving") in exit_void(3) end'
pkg hangs '#include "share/atspre_staload.hats"
#use dynpkg as D

fun inner {n:nat} .<n>. (n: int n, acc: int): int =
  if n > 0 then inner(n - 1, acc + 1) else acc

fun outer {n:nat} .<n>. (n: int n, acc: int): int =
  if n > 0 then outer(n - 1, inner(2147483647, acc)) else acc

implement main0 () = println! (outer(2147483647, 0))'
pkg tight "$SAYS"
printf '1\n' > "$DX/tight/ulimit-v"
# a directory with no bats.toml is not a package
mkdir -p "$DX/not-a-package"
printf 'x\n' > "$DX/not-a-package/notes"

run() { # <log> args...: bats dynamic in the project, its status in $rc
  l=$1; shift
  (cd "$P" && "$BATS" dynamic "$@") > "$l" 2>&1; rc=$?
}
okline() { grep -q "^ok   $2\$" "$1" || { cat "$1"; fail "$3: no ok line for $2"; }; }
failed() { grep -q "^FAIL $2" "$1" || { cat "$1"; fail "$3: no FAIL line for $2"; }; }
usage_status() { # <what> <log>: status 2 and a message on its stderr
  [ $rc = 2 ] || { cat "$2"; fail "$1: status $rc, not 2"; }
  grep -q 'bats dynamic' "$2" || { cat "$2"; fail "$1: no message"; }
}

# ---- the two good packages pass, and a directory with no bats.toml is not run
run "$TMP/g.log" dx --repository "$REPO" --only with-expected --only without-expected --work "$TMP/work"
[ $rc = 0 ] || { cat "$TMP/g.log"; fail "good: status $rc"; }
okline "$TMP/g.log" with-expected "good"
okline "$TMP/g.log" without-expected "good"
grep -qx 'dynamic: 2 ok, 0 failed' "$TMP/g.log" || { cat "$TMP/g.log"; fail "good: not 2 ok"; }
[ -d "$TMP/work/repo" ] || fail "--work: the work directory is not kept"

# ---- a wrong expected fails and shows the diff
run "$TMP/w.log" dx --repository "$REPO" --only wrong-expected
[ $rc = 1 ] || { cat "$TMP/w.log"; fail "wrong expected: status $rc, not 1"; }
failed "$TMP/w.log" "wrong-expected: its output is not its expected" "wrong expected"
grep -q '^-one is 2$' "$TMP/w.log" && grep -q '^+one is 1$' "$TMP/w.log" || { cat "$TMP/w.log"; fail "wrong expected: no diff"; }

# ---- a binary that exits with a status fails with it, its output shown
run "$TMP/e.log" dx --repository "$REPO" --only exits-three
[ $rc = 1 ] || { cat "$TMP/e.log"; fail "exit 3: status $rc, not 1"; }
failed "$TMP/e.log" "exits-three: it exited with status 3" "exit 3"
grep -qx 'leaving' "$TMP/e.log" || { cat "$TMP/e.log"; fail "exit 3: its output is not shown"; }

# ---- a hanging binary fails at the limit, not later
start=$(date +%s)
run "$TMP/h.log" dx --repository "$REPO" --only hangs --limit 3
took=$(($(date +%s) - start))
[ $rc = 1 ] || { cat "$TMP/h.log"; fail "hang: status $rc, not 1"; }
failed "$TMP/h.log" "hangs: it did not end in 3 seconds" "hang"
[ "$took" -lt 120 ] || fail "hang: the run took $took s, the limit is 3"

# ---- a ulimit-v puts the run in a tight address space
run "$TMP/u.log" dx --repository "$REPO" --only tight
[ $rc = 1 ] || { cat "$TMP/u.log"; fail "ulimit-v: status $rc, not 1"; }
failed "$TMP/u.log" "tight: " "ulimit-v"
rm "$DX/tight/ulimit-v"
run "$TMP/v.log" dx --repository "$REPO" --only tight
[ $rc = 0 ] || { cat "$TMP/v.log"; fail "without ulimit-v: status $rc"; }

# ---- the usage errors
run "$TMP/n.log" dx --only with-expected
usage_status "no repository" "$TMP/n.log"
grep -q 'needs the package repository' "$TMP/n.log" || { cat "$TMP/n.log"; fail "no repository: not said"; }
run "$TMP/o.log" dx --repository "$REPO" --nope
usage_status "unknown option" "$TMP/o.log"
run "$TMP/d.log" dx dx --repository "$REPO"
usage_status "second directory" "$TMP/d.log"
run "$TMP/z.log" --repository "$REPO"
usage_status "no directory" "$TMP/z.log"
run "$TMP/l.log" dx --repository "$REPO" --limit soon
usage_status "limit not a number" "$TMP/l.log"
run "$TMP/m.log" dx --repository "$REPO" --only no-such-package
usage_status "unknown package" "$TMP/m.log"
run "$TMP/v2.log" dx --repository
usage_status "no value" "$TMP/v2.log"
mkdir -p "$TMP/empty/nothing"
run "$TMP/y.log" "$TMP/empty" --repository "$REPO"
usage_status "no package" "$TMP/y.log"

# ---- the upload wrote nothing into the project
[ ! -e "$P/build" ] && [ ! -e "$P/docs" ] && [ ! -e "$P/.git" ] || fail "the run wrote into the project"
# ---- a run without --work leaves no temporary directory
ls "$TMP/tmp" > "$TMP/tmp.list"
[ ! -s "$TMP/tmp.list" ] || { cat "$TMP/tmp.list"; fail "a run left a temporary directory"; }
echo "ok"
