#!/bin/sh
# bats merge-group-run <owner/repo> <ref> <workflow-file> <artifact-prefix> (bats-lang/bats#706; keyword: merge-group-run):
# the run and the artifact of the pull request a merge group's ref names, asked of gh with a stand-in `gh` on PATH.
#  * a merge group's ref (with and without refs/heads/, a base with a slash) prints BUILD_RUN_ID and BUILD_ARTIFACT, and gh was asked
#    for the pull request, then the runs on its head, then the artifacts of that run, by those paths
#  * a ref that is not a merge group's, and arguments that are not names, are refused (exit 2) before gh is called
#  * a pull request with no successful run and a run with no unexpired artifact: exit 0, BUILD_RUN_ID= and BUILD_ARTIFACT= empty,
#    each its own reason on stderr; a pull request gh does not find and a head or run id that is not what gh promised: exit 1
# usage: tests/merge-group-run/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $1"; exit 1; }
ok() { echo "ok   $1"; }
head=0123456789abcdef0123456789abcdef01234567
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'GH'
#!/bin/sh
# The stand-in: logs the path, answers by it and by the pull request number
echo "$2" >> "$GH_LOG"
case $2 in
  repos/o/r/pulls/7) echo "$GH_HEAD" ;;
  repos/o/r/pulls/8) exit 1 ;;
  repos/o/r/pulls/9) echo "not-a-sha" ;;
  repos/o/r/pulls/10) echo "$GH_HEAD" ;;
  repos/o/r/pulls/11) echo "$GH_HEAD" ;;
  repos/o/r/actions/workflows/check.yml/runs*)
    case $GH_CASE in
      none) ;;
      badid) echo "12ab" ;;
      *) echo 4242 ;;
    esac ;;
  repos/o/r/actions/runs/4242/artifacts*)
    case $GH_CASE in
      noartifact) ;;
      *) echo "build-$GH_HEAD" ;;
    esac ;;
esac
GH
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" GH_LOG="$TMP/log" GH_HEAD="$head" GH_CASE=ok
run() { : > "$GH_LOG"; "$BATS" merge-group-run "$@" > "$TMP/out" 2> "$TMP/err"; }
sha=1111111111111111111111111111111111111111

for ref in "gh-readonly-queue/main/pr-7-$sha" "refs/heads/gh-readonly-queue/main/pr-7-$sha" "gh-readonly-queue/release/1.0/pr-7-$sha"; do
  run o/r "$ref" check.yml build- || { cat "$TMP/err"; fail "$ref was refused"; }
  [ "$(cat "$TMP/out")" = "BUILD_RUN_ID=4242
BUILD_ARTIFACT=build-$head" ] || fail "$ref printed '$(cat "$TMP/out")'"
  [ "$(cat "$GH_LOG")" = "repos/o/r/pulls/7
repos/o/r/actions/workflows/check.yml/runs?event=pull_request&status=success&per_page=1&head_sha=$head
repos/o/r/actions/runs/4242/artifacts?name=build-$head" ] || fail "$ref asked gh '$(cat "$GH_LOG")'"
done
ok "a merge group's ref gives the run and the artifact of its pull request"

for ref in main refs/heads/main "gh-readonly-queue/main/pr--$sha" "gh-readonly-queue/main/pr-7" "gh-readonly-queue/main/pr-7-${sha}0" "gh-readonly-queue/main/pr-7-$(echo $sha | tr 1 G)" "gh-readonly-queue/main/pr-12345678-$sha" "queue/main/pr-7-$sha" "gh-readonly-queue/main/x-7-$sha"; do
  if run o/r "$ref" check.yml build-; then fail "'$ref' was accepted"; fi
  [ ! -s "$TMP/out" ] || fail "'$ref' printed"
  [ ! -s "$GH_LOG" ] || fail "'$ref' called gh"
  grep -q "is not a merge group's ref" "$TMP/err" || fail "'$ref': the error does not say it is not a merge group's ref"
done
ok "a ref that is not a merge group's is refused before gh is called"

usage_refused() {
  if "$BATS" merge-group-run "$@" > "$TMP/out" 2> "$TMP/err"; then fail "'$*' was accepted"; fi
  grep -q "usage: bats merge-group-run" "$TMP/err" || fail "'$*': no usage"
}
usage_refused o/r
usage_refused o/r ref
usage_refused o/r ref check.yml
usage_refused o r
usage_refused o/r/x ref check.yml build-
usage_refused o/r ref 'check.yml?x' build-
usage_refused o/r ref check.yml 'build-&x'
if "$BATS" merge-group-run o/r "gh-readonly-queue/main/pr-7-$sha" check.yml build- extra > "$TMP/out" 2> "$TMP/err"; then fail "an extra argument was accepted"; fi
grep -q "usage: bats merge-group-run" "$TMP/err" || fail "an extra argument: no usage"
ok "arguments that are not four names are a usage error"

run o/r "gh-readonly-queue/main/pr-8-$sha" check.yml build- && fail "a pull request gh does not find was accepted"
grep -q "could not read pull request 8 (status 1)" "$TMP/err" || fail "missing pull request: '$(cat "$TMP/err")'"
run o/r "gh-readonly-queue/main/pr-9-$sha" check.yml build- && fail "a head that is not a sha was accepted"
grep -q "did not answer a head of 40 lowercase hex digits for pull request 9" "$TMP/err" || fail "bad head: '$(cat "$TMP/err")'"
GH_CASE=badid; export GH_CASE; run o/r "gh-readonly-queue/main/pr-10-$sha" check.yml build- && fail "a run id that is not a number was accepted"
grep -q "run id that is not a number" "$TMP/err" || fail "bad run id: '$(cat "$TMP/err")'"
[ ! -s "$TMP/out" ] || fail "a failed run printed on stdout"
ok "a question gh fails or answers wrongly is an error of its own (exit 1), with nothing on stdout"

# No build to restore: exit 0, both values empty, the reason on stderr (a caller gates its download on BUILD_RUN_ID)
GH_CASE=none; export GH_CASE; run o/r "gh-readonly-queue/main/pr-10-$sha" check.yml build- || fail "a pull request with no run failed the command"
[ "$(cat "$TMP/out")" = "BUILD_RUN_ID=
BUILD_ARTIFACT=" ] || fail "no run printed '$(cat "$TMP/out")'"
grep -q "no build to restore: pull request 10 has no successful pull_request run of check.yml on its head $head" "$TMP/err" || fail "no run: '$(cat "$TMP/err")'"
GH_CASE=noartifact; export GH_CASE; run o/r "gh-readonly-queue/main/pr-11-$sha" check.yml build- || fail "a run with no artifact failed the command"
[ "$(cat "$TMP/out")" = "BUILD_RUN_ID=
BUILD_ARTIFACT=" ] || fail "no artifact printed '$(cat "$TMP/out")'"
grep -q "no build to restore: run 4242 of pull request 11 kept no artifact build-$head that has not expired" "$TMP/err" || fail "no artifact: '$(cat "$TMP/err")'"
GH_CASE=ok; export GH_CASE
ok "no run and no artifact exit 0 with empty values and each its own reason on stderr"

"$BATS" rXn-group-merge o/r "gh-readonly-queue/main/pr-7-$sha" check.yml build- 2>&1 | grep -q BUILD_RUN_ID && fail "a near miss ran merge-group-run"
ok "the command word must match"
echo "all passed"
