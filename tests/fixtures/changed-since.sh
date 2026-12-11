#!/bin/sh
# bats fixtures <dir> --changed-since <rev> (bats-lang/bats#582): prints what --list-affected
# prints for the paths `git diff --name-only <rev>` lists and the untracked ones, run in the
# project's directory.
# Why this is a shell script: as tests/fixtures/list.sh (a bats test cannot plant a project and a
# git repository, run the built `bats` in it and read its output; bats#284 is the open ticket).
#
#  * a changed tracked module lists the fixture put into it, as --list-affected of its path does;
#  * a deleted path (a reject's expect, which its memo key does not hold) lists its fixture;
#  * an untracked path (the same expect, never added) lists its fixture;
#  * a deleted tracked module, and an untracked module (one the last commit no longer holds while
#    it stays in the working tree), list the fixtures that read it;
#  * a staged rename lists the fixtures of the old path and of the new one (--no-renames);
#  * a project in a subdirectory of the repository is read by its own paths, and a change outside
#    it lists nothing (--relative);
#  * no change lists nothing;
#  * a listing of more than 524288 bytes, whether the untracked paths alone or the changed and
#    the untracked together, is a failure (status 1) with the message and no member listed;
#  * an unknown revision, and a project in no repository, are a failure (status 1) with git's
#    reason and no member listed, never an empty list;
#  * --bless, --prune and --list-affected are usage errors with it (status 2), so are a revision
#    that starts with - or is missing, and a word after it.
#
# usage: tests/fixtures/changed-since.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
unset BATS_CACHE_DIR BATS_COMMIT BATS_COLD BATS_MEMO_DIR XDG_CACHE_HOME GIT_DIR GIT_WORK_TREE
fail() { echo "FAIL: $*" >&2; exit 1; }
P=$TMP/proj
mkdir -p "$P/src" "$TMP/tmp"
printf '[package]\nname = "fx"\nkind = "lib"\n' > "$P/bats.toml"
printf '#include "share/atspre_staload.hats"\n\n#pub stadef limit = 1\n\n#pub fn f (x: int): int\n\nimplement f (x) = x + 1\n\n(* end *)\n' > "$P/src/lib.bats"
printf '#include "share/atspre_staload.hats"\nstaload "lib.sats"\n\n#pub fn one (): int(limit)\n\nimplement one () = 1\n\n(* end *)\n' > "$P/src/other.bats"
printf '#include "share/atspre_staload.hats"\n\n#pub fn three (): int\n\nimplement three () = 3\n\n(* end *)\n' > "$P/src/third.bats"
printf 'build/\nbats_modules/\n' > "$P/.gitignore"
export TMPDIR=$TMP/tmp
MEMO=$TMP/memo
FX=$P/fx
# fixture <accept|reject> <name> <module> <snippet text> [<expect text>]
fixture() {
  d=$FX/$1/$2; mkdir -p "$d"
  printf '%s\n' "$3" > "$d/file"
  printf '(* end *)\n' > "$d/before"
  printf '%s\n' "$4" > "$d/snippet.bats"
  [ $# -lt 5 ] || printf '%s\n' "$5" > "$d/expect"
}
fixture accept reads-lib src/other.bats 'fn g (x: int): int = x'
fixture accept alone src/third.bats 'fn g (x: int): int = x'
fixture reject bad src/third.bats 'fn h (x: int): int = case+ x of 0 => 1' 'function h
line 1
stale'
# the project is a repository whose one commit holds everything but reject/bad's expect
g() { git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" > /dev/null 2>&1 || fail "git $*"; }
g init -q
g add -A
g rm -q --cached fx/reject/bad/expect
g commit -q -m base
run() { # <log> args...: bats fixtures in the project, its status in $rc
  l=$1; shift
  (cd "$P" && "$BATS" fixtures fx --memo "$MEMO" --work "$TMP/work" "$@") > "$l" 2>&1; rc=$?
}
# listed <name> <expected members, one text with line feeds> args...
listed() {
  n=$1; want=$2; shift 2
  run "$TMP/$n.log" "$@"
  [ $rc = 0 ] || { cat "$TMP/$n.log"; fail "$n: status $rc"; }
  printf '%s' "$want" > "$TMP/$n.want"
  cmp -s "$TMP/$n.want" "$TMP/$n.log" || { echo "--- wanted"; cat "$TMP/$n.want"; echo "--- got"; cat "$TMP/$n.log"; fail "$n: wrong list"; }
}
# same <name> <paths...>: --changed-since HEAD printed what --list-affected <paths> prints
same() {
  n=$1; shift
  run "$TMP/$n.affected.log" --list-affected "$@"
  [ $rc = 0 ] || { cat "$TMP/$n.affected.log"; fail "$n: --list-affected status $rc"; }
  cmp -s "$TMP/$n.affected.log" "$TMP/$n.log" || { echo "--- --list-affected"; cat "$TMP/$n.affected.log"; echo "--- --changed-since"; cat "$TMP/$n.log"; fail "$n: not what --list-affected prints"; }
}
# failed <name> <text git says> args...: status 1, git's reason said, no member listed
failed() {
  n=$1; why=$2; shift 2
  run "$TMP/$n.log" "$@"
  [ $rc = 1 ] || { cat "$TMP/$n.log"; fail "$n: status $rc, not 1"; }
  grep -q -- "$why" "$TMP/$n.log" || { cat "$TMP/$n.log"; fail "$n: git's reason ($why) is not said"; }
  grep -q 'the changed paths are not known' "$TMP/$n.log" || { cat "$TMP/$n.log"; fail "$n: bats does not say the paths are not known"; }
  ! grep -q '^accept/\|^reject/' "$TMP/$n.log" || { cat "$TMP/$n.log"; fail "$n: a member is listed"; }
}
# usage <name> <text> args...: status 2, the text said
usage() {
  n=$1; text=$2; shift 2
  run "$TMP/$n.log" "$@"
  [ $rc = 2 ] || { cat "$TMP/$n.log"; fail "$n: status $rc, not 2"; }
  grep -q -- "$text" "$TMP/$n.log" || { cat "$TMP/$n.log"; fail "$n: does not say $text"; }
}

# the memo is filled by a run of the fixtures (the reject's expect is wrong on purpose: its entry is kept all the same)
run "$TMP/fill.log"
grep -aq '^ok   accept/reads-lib' "$TMP/fill.log" || { cat "$TMP/fill.log"; fail "fill: accept/reads-lib did not pass"; }

# an untracked path: reject/bad's expect, never added
listed untracked 'reject/bad
' --changed-since HEAD
same untracked fx/reject/bad/expect
listed untracked-control '' --list-affected
# no change: the expect committed, nothing is listed
g add fx/reject/bad/expect
g commit -q -m expect
listed none '' --changed-since HEAD
# a deleted path: the expect removed from the working tree
rm "$FX/reject/bad/expect"
listed deleted 'reject/bad
' --changed-since HEAD
same deleted fx/reject/bad/expect
g checkout -- fx/reject/bad/expect
# a changed tracked module
printf '(* changed *)\n' >> "$P/src/other.bats"
listed module 'accept/reads-lib
' --changed-since HEAD
same module src/other.bats
# a revision before the change: the same, from the base commit
listed module-base 'accept/reads-lib
reject/bad
' --changed-since HEAD~1
same module-base src/other.bats fx/reject/bad/expect
g checkout -- src/other.bats
# a deleted tracked module: the fixtures that read src/third.bats
rm "$P/src/third.bats"
listed module-deleted 'accept/alone
reject/bad
' --changed-since HEAD
same module-deleted src/third.bats
g checkout -- src/third.bats
# an untracked module: src/third.bats taken out of the last commit, kept in the working tree
g rm -q --cached src/third.bats
g commit -q -m untrack
listed module-untracked 'accept/alone
reject/bad
' --changed-since HEAD
same module-untracked src/third.bats
g add src/third.bats
g commit -q -m track
listed module-tracked-again '' --changed-since HEAD

# a staged rename: an expect in an accept fixture's directory (the key of a fixture does not hold
# it, so only the change list names that fixture) moved into another accept fixture's directory:
# both paths are changed, the old one's fixture and the new one's (--no-renames; with git's rename
# detection only the new path is listed and accept/alone is missed)
printf 'stray\n' > "$FX/accept/alone/expect"
g add fx/accept/alone/expect
g commit -q -m stray
listed stray '' --changed-since HEAD
g mv fx/accept/alone/expect fx/accept/reads-lib/expect
listed rename 'accept/alone
accept/reads-lib
' --changed-since HEAD
same rename fx/accept/alone/expect fx/accept/reads-lib/expect
g mv fx/accept/reads-lib/expect fx/accept/alone/expect
listed rename-undone '' --changed-since HEAD

# the project in a subdirectory of the repository: paths as the project names them (--relative),
# a change outside the project is not a change of it (src/other.bats of the repository is not the
# project's src/other.bats, a path the project's fixtures read)
rm -rf "$TMP/sub"
mkdir -p "$TMP/sub/app"
cp -R "$P/." "$TMP/sub/app"
rm -rf "$TMP/sub/app/.git"
mkdir -p "$TMP/sub/src"
printf 'one\n' > "$TMP/sub/src/other.bats"
gs() { git -C "$TMP/sub" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" > /dev/null 2>&1 || fail "git $*"; }
gs init -q
gs add -A
gs commit -q -m base
printf 'two\n' > "$TMP/sub/src/other.bats"
P=$TMP/sub/app
listed sub-outside '' --changed-since HEAD
printf '(* changed *)\n' >> "$P/src/other.bats"
listed sub 'accept/reads-lib
' --changed-since HEAD
same sub src/other.bats
P=$TMP/proj

# more than 524288 bytes of paths: status 1, the message, no member listed. The untracked paths alone
# (git's listing is cut at the limit), then the changed and the untracked paths, each under the limit
rm -rf "$TMP/big"
mkdir -p "$TMP/big"
cp -R "$P/." "$TMP/big"
P=$TMP/big
mkdir -p "$P/many"
i=0
while [ $i -lt 3200 ]; do
  i=$((i + 1)); : > "$P/many/$(printf 'u%0200d' $i)"
done
too_long() { # <name> <text bats says>
  n=$1; text=$2
  run "$TMP/$n.log" --changed-since HEAD
  [ $rc = 1 ] || { cat "$TMP/$n.log"; fail "$n: status $rc, not 1"; }
  grep -q -- "$text" "$TMP/$n.log" || { cat "$TMP/$n.log"; fail "$n: does not say $text"; }
  ! grep -q '^accept/\|^reject/' "$TMP/$n.log" || { cat "$TMP/$n.log"; fail "$n: a member is listed"; }
}
too_long untracked-too-long 'listed more than 524288 bytes'
rm -rf "$P/many"
mkdir -p "$P/many"
i=0
while [ $i -lt 1500 ]; do
  i=$((i + 1)); : > "$P/many/$(printf 't%0200d' $i)"
done
g add many
g commit -q -m many
for f in "$P"/many/t*; do printf 'x\n' >> "$f"; done
i=0
while [ $i -lt 1500 ]; do
  i=$((i + 1)); : > "$P/many/$(printf 'u%0200d' $i)"
done
too_long both-too-long 'changed and untracked paths are more than 524288 bytes'
P=$TMP/proj

# git fails: never an empty list
failed unknown-revision 'Needed a single revision' --changed-since no-such-revision
rm -rf "$TMP/norepo"
mkdir -p "$TMP/norepo"
cp -R "$P/." "$TMP/norepo"
rm -rf "$TMP/norepo/.git"
(cd "$TMP/norepo" && GIT_CEILING_DIRECTORIES=$TMP "$BATS" fixtures fx --memo "$MEMO" --work "$TMP/work-norepo" --changed-since HEAD) > "$TMP/norepo.log" 2>&1; rc=$?
[ $rc = 1 ] || { cat "$TMP/norepo.log"; fail "norepo: status $rc, not 1"; }
grep -q 'not a git repository' "$TMP/norepo.log" || { cat "$TMP/norepo.log"; fail "norepo: git's reason is not said"; }
! grep -q '^accept/\|^reject/' "$TMP/norepo.log" || { cat "$TMP/norepo.log"; fail "norepo: a member is listed"; }
! grep -q 'usage: git diff' "$TMP/norepo.log" || { cat "$TMP/norepo.log"; fail "norepo: git diff ran outside a repository"; }

# usage errors
usage bless '--bless writes expects and --changed-since' --bless --changed-since HEAD
usage bless-after '--bless writes expects and --changed-since' --changed-since HEAD --bless
usage prune '--changed-since runs no fixture' --changed-since HEAD --prune
usage list '--changed-since and --list-affected' --changed-since HEAD --list-affected src/lib.bats
usage list-before '--changed-since and --list-affected' --list-affected src/lib.bats --changed-since HEAD
usage dash 'not empty and not starting with -' --changed-since --cold
usage no-value 'no value after' --changed-since
usage extra 'a second directory' --changed-since HEAD src/lib.bats
echo "changed-since: ok"
