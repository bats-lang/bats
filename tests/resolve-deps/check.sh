#!/bin/sh
# check, build, run and test with no bats.lock first make sure every
# package the project reaches is in bats_modules: the #use packages of
# src/, of a path dependency and of each held package (bats#728; the Rust
# bats's build::resolve_deps read only src/). Without --repository a
# missing one is an error; with it, the packages are resolved as bats lock
# resolves them (the newest versions that meet the constraints, their own
# dependencies too) and no bats.lock is written. A path dependency is
# never fetched.
# usage: tests/resolve-deps/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
mkdir -p "$TMP/repo"
publish() { # <name> <commit date> [<#use line>]
  rm -rf "$TMP/p"; mkdir -p "$TMP/p/src"
  printf '[package]\nname = "%s"\nkind = "lib"\n' "$1" > "$TMP/p/bats.toml"
  printf '%s\n#pub fun f (): int\n\nimplement f () = 1\n' "${3:-}" > "$TMP/p/src/lib.bats"
  printf 'build/\ndist/\ndocs/\nbats_modules/\nbats.lock\n' > "$TMP/p/.gitignore"
  (cd "$TMP/p" && git init -q -b main . && git add -A &&
   GIT_COMMITTER_DATE="$2" git -c user.name=t -c user.email=t@t commit -q -m "$2" &&
   "$BATS" upload --repository "$TMP/repo" > "$TMP/up.log" 2>&1) || { echo "FAIL: upload $1"; cat "$TMP/up.log"; exit 1; }
}
publish ra "2026-01-01T00:00:01Z"
publish ra "2026-01-02T00:00:02Z"
publish rb "2026-01-03T00:00:03Z"
publish rc "2026-01-04T00:00:04Z" "#use ra as A"
app() { # <[dependencies] lines>
  rm -rf "$TMP/app"; mkdir -p "$TMP/app/src"
  printf '[package]\nname = "rapp"\nkind = "lib"\n%s' "$1" > "$TMP/app/bats.toml"
  printf '#use ra as A\n#use rb as B\n\n#pub fun g (): int\n\nimplement g () = 2\n' > "$TMP/app/src/lib.bats"
}
app ""
rc=0; (cd "$TMP/app" && "$BATS" check) > /dev/null 2> "$TMP/err" || rc=$?
[ "$rc" != 0 ] && grep -qx "error: missing dependencies: ra, rb. Use --repository <dir> to fetch them." "$TMP/err" ||
  { echo "FAIL: no --repository"; cat "$TMP/err"; exit 1; }
(cd "$TMP/app" && "$BATS" check --repository "$TMP/repo") > /dev/null 2> "$TMP/err" || { echo "FAIL: fetch"; cat "$TMP/err"; exit 1; }
head -2 "$TMP/err" | tr '\n' '|' | grep -qx "fetched rb v2026.1.3.3|fetched ra v2026.1.2.2|" || { echo "FAIL: fetch messages"; cat "$TMP/err"; exit 1; }
app '[dependencies]
"ra" = "!= 2026.1.2.2"
'
(cd "$TMP/app" && "$BATS" check --repository "$TMP/repo") > /dev/null 2> "$TMP/err" || { echo "FAIL: constraint"; cat "$TMP/err"; exit 1; }
grep -qx "fetched ra v2026.1.1.1" "$TMP/err" || { echo "FAIL: constraint not honored"; cat "$TMP/err"; exit 1; }
# A dependency's own #use packages are fetched too, and no lock is written (bats#728)
rm -rf "$TMP/app"; mkdir -p "$TMP/app/src"
printf '[package]\nname = "rapp"\nkind = "lib"\n' > "$TMP/app/bats.toml"
printf '#use rc as C\n\n#pub fun g (): int\n\nimplement g () = 2\n' > "$TMP/app/src/lib.bats"
(cd "$TMP/app" && "$BATS" check --repository "$TMP/repo") > /dev/null 2> "$TMP/err" || { echo "FAIL: transitive: check"; cat "$TMP/err"; exit 1; }
head -2 "$TMP/err" | tr '\n' '|' | grep -qx "fetched rc v2026.1.4.4|fetched ra v2026.1.2.2|" || { echo "FAIL: transitive: fetch messages"; cat "$TMP/err"; exit 1; }
[ ! -e "$TMP/app/bats.lock" ] || { echo "FAIL: transitive: wrote bats.lock"; exit 1; }
# Without --repository, a package that a held one uses is reported missing
rm -rf "$TMP/app/bats_modules/ra"
rc=0; (cd "$TMP/app" && "$BATS" check) > /dev/null 2> "$TMP/err" || rc=$?
[ "$rc" != 0 ] && grep -qx "error: missing dependencies: ra. Use --repository <dir> to fetch them." "$TMP/err" ||
  { echo "FAIL: transitive: no --repository"; cat "$TMP/err"; exit 1; }
# A path dependency's #use packages are fetched too
rm -rf "$TMP/pd" "$TMP/bapp"; mkdir -p "$TMP/pd/src" "$TMP/bapp/src/bin"
printf '[package]\nname = "rpd"\nkind = "lib"\n' > "$TMP/pd/bats.toml"
printf '#use ra as A\n\n#pub fun h (): int\n\nimplement h () = 3\n' > "$TMP/pd/src/lib.bats"
printf '[package]\nname = "rbapp"\nkind = "bin"\n\n[dependencies]\n"rpd" = { path = "../pd" }\n' > "$TMP/bapp/bats.toml"
printf '#include "share/atspre_staload.hats"\n#use rpd as P\n\nimplement main0 () = ()\n' > "$TMP/bapp/src/bin/rbapp.bats"
(cd "$TMP/bapp" && "$BATS" check --repository "$TMP/repo") > /dev/null 2> "$TMP/err" || { echo "FAIL: path dependency: check"; cat "$TMP/err"; exit 1; }
grep -qx "fetched ra v2026.1.2.2" "$TMP/err" || { echo "FAIL: path dependency: ra not fetched"; cat "$TMP/err"; exit 1; }
echo "resolve-deps: ok"
