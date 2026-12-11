#!/bin/sh
# bats name-cache (bats-lang/bats#382, keyword: name-cache): the name and the key of an app's compiler cache,
# prefix=<project>-<name>@ and key=<project>-<name>@<commit>, appended to --output (GITHUB_OUTPUT's format) or printed.
#  * the two lines for a good call, on stdout with no --output and appended with it (an earlier line kept)
#  * the "@" ends the name: static's prefix is no prefix of the key of static-memo-accepts
#  * each refusal is status 2, names the argument, writes nothing; a sha that is not 40 lowercase hex digits
#  * an --output that cannot be written is an error with the file and the system's reason
# usage: tests/name-cache/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $1"; exit 1; }
ok() { echo "ok   $1"; }
unset BATS_COMMIT BATS_SLOTS BATS_LOCK_DIR BATS_SLOT_HELD
sha=0123456789abcdef0123456789abcdef01234567

"$BATS" name-cache --project quire --name static --sha "$sha" > "$TMP/out" 2> "$TMP/err" || { cat "$TMP/err"; fail "a good call was refused"; }
printf 'prefix=quire-static@\nkey=quire-static@%s\n' "$sha" > "$TMP/want"
cmp -s "$TMP/out" "$TMP/want" || { cat "$TMP/out"; fail "stdout is not the two lines"; }
[ ! -s "$TMP/err" ] || fail "a good call said something on stderr"
ok "no --output: the two lines on stdout"

printf 'earlier=1\n' > "$TMP/github-output"
"$BATS" name-cache --project quire --name static --sha "$sha" --output "$TMP/github-output" > "$TMP/out" 2> "$TMP/err" || { cat "$TMP/err"; fail "--output was refused"; }
[ ! -s "$TMP/out" ] || fail "--output also printed on stdout"
{ printf 'earlier=1\n'; cat "$TMP/want"; } > "$TMP/want-file"
cmp -s "$TMP/github-output" "$TMP/want-file" || { cat "$TMP/github-output"; fail "the output file was not appended to"; }
"$BATS" name-cache --output "$TMP/github-output" --sha "$sha" --name static-memo-accepts --project quire > /dev/null 2> "$TMP/err" || { cat "$TMP/err"; fail "the options in another order were refused"; }
[ "$(wc -l < "$TMP/github-output")" = 5 ] || fail "a second call did not append two more lines"
ok "--output: the two lines appended, an earlier line kept, the options in any order"

# the name ends at the @: no prefix of one name is the prefix of the key of another
"$BATS" name-cache --project quire --name static --sha "$sha" > "$TMP/a" 2>&1
"$BATS" name-cache --project quire --name static-memo-accepts --sha "$sha" > "$TMP/b" 2>&1
prefix_a=$(sed -n 's/^prefix=//p' "$TMP/a")
key_b=$(sed -n 's/^key=//p' "$TMP/b")
case "$key_b" in "$prefix_a"*) fail "static@ is a prefix of the key of static-memo-accepts" ;; esac
[ "$prefix_a" = "quire-static@" ] || fail "the prefix is '$prefix_a'"
ok "static@ is no prefix of the key of static-memo-accepts"

refused() { # <expected word in the message> <args...>: status 2, stdout empty, the word named
  word=$1; shift
  "$BATS" name-cache "$@" > "$TMP/out" 2> "$TMP/err" && fail "accepted: $*"
  status=0
  "$BATS" name-cache "$@" > /dev/null 2>&1 || status=$?
  [ "$status" = 2 ] || fail "status $status, not 2, for: $*"
  [ ! -s "$TMP/out" ] || fail "printed for: $*"
  grep -q -- "$word" "$TMP/err" || { cat "$TMP/err"; fail "the message does not name $word for: $*"; }
  ! grep -q '^prefix=' "$TMP/err" || fail "an error line looks like an output line"
}
refused "--project is needed" --name static --sha "$sha"
refused "--name is needed" --project quire --sha "$sha"
refused "--sha is needed" --project quire --name static
refused "--project is empty" --project "" --name static --sha "$sha"
refused "--name is empty" --project quire --name "" --sha "$sha"
refused "--project is not a name" --project Quire --name static --sha "$sha"
refused "--name is not a name" --project quire --name "Static" --sha "$sha"
refused "--name is not a name" --project quire --name "a b" --sha "$sha"
refused "--name is not a name" --project quire --name "a@b" --sha "$sha"
refused "--name is not a name" --project quire --name "static-" --sha "$sha"
refused "--name is not a name" --project quire --name "a--b" --sha "$sha"
refused "--name is not a name" --project quire --name "1static" --sha "$sha"
refused "--name is not a name" --project quire --name "$(printf 'static\nkey=x')" --sha "$sha"
refused "--name is not a name" --project quire --name --sha --sha "$sha"
refused "--name is 101 bytes" --project quire --name "$(printf 'a%.0s' $(seq 1 101))" --sha "$sha"
ok "a missing, empty, or malformed project or name is refused with status 2 naming the argument"

refused "--sha is not a full commit" --project quire --name static --sha main
refused "--sha is not a full commit" --project quire --name static --sha v1.2.3
refused "--sha is not a full commit" --project quire --name static --sha "$(echo "$sha" | cut -c1-7)"
refused "--sha is not a full commit" --project quire --name static --sha "${sha}0"
refused "--sha is not a full commit" --project quire --name static --sha "$(echo "$sha" | tr a-f A-F)"
refused "--sha is not a full commit" --project quire --name static --sha "$(printf '%s\nx' "$(echo "$sha" | cut -c1-38)")"
refused "--sha is not a full commit" --project quire --name static --sha ""
ok "a sha that is not 40 lowercase hex digits (a branch, a tag, a short sha, upper case, a newline) is refused"

refused "--project is given twice" --project quire --project quire --name static --sha "$sha"
refused "--sha needs a value" --project quire --name static --sha
refused "'--shaa' is not one of" --project quire --name static --sha "$sha" --shaa x
refused "'extra' is not one of" --project quire --name static --sha "$sha" extra
refused "'--release' is not one of" --project quire --name static --sha "$sha" --release
"$BATS" name-cache --project quire --name static --sha "$sha" -- extra > /dev/null 2>&1 && fail "words after -- were accepted"
"$BATS" name-cacXe --project quire --name static --sha "$sha" 2>&1 | grep -q '^prefix=' && fail "a near miss of the command word ran name-cache"
refused "--output is empty" --project quire --name static --sha "$sha" --output ""
ok "an option given twice, without a value, unknown, or an extra argument is refused"

# nothing is written by a refusal
: > "$TMP/untouched"
"$BATS" name-cache --project quire --name BAD --sha "$sha" --output "$TMP/untouched" > /dev/null 2>&1 && fail "a bad name was accepted with --output"
[ ! -s "$TMP/untouched" ] || fail "a refusal wrote to the output file"
ok "a refusal writes nothing to the output file"

# an output that cannot be written: the file and the system's reason, status 1
"$BATS" name-cache --project quire --name static --sha "$sha" --output "$TMP/no-such-directory/out" > "$TMP/out" 2> "$TMP/err" && fail "an output in a directory that is not there was accepted"
status=0; "$BATS" name-cache --project quire --name static --sha "$sha" --output "$TMP/no-such-directory/out" > /dev/null 2>&1 || status=$?
[ "$status" = 1 ] || fail "an output that cannot be written is status $status, not 1"
grep -q "cannot write '$TMP/no-such-directory/out': " "$TMP/err" || { cat "$TMP/err"; fail "the message does not say the file and the reason"; }
[ ! -e "$TMP/no-such-directory" ] || fail "a directory was made for the output"
mkdir "$TMP/a-directory"
"$BATS" name-cache --project quire --name static --sha "$sha" --output "$TMP/a-directory" > /dev/null 2> "$TMP/err" && fail "a directory as the output was accepted"
grep -q "cannot write '$TMP/a-directory': " "$TMP/err" || { cat "$TMP/err"; fail "a directory as the output: the message does not say the file"; }
if [ -e /dev/full ]; then
  "$BATS" name-cache --project quire --name static --sha "$sha" --output /dev/full > /dev/null 2> "$TMP/err" && fail "a full disk was accepted"
  grep -q "cannot write '/dev/full': " "$TMP/err" || { cat "$TMP/err"; fail "/dev/full: the message does not say the file"; }
fi
ok "an --output that cannot be written is an error with the file and the system's reason"
echo "all passed"
