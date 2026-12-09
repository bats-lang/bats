#!/bin/sh
# bats merge-group-run <owner/repo> <ref> <workflow-file> <artifact-prefix> (bats-lang/bats#706; keyword: merge-group-run):
# the run and the artifact of the pull request a merge group's ref names, asked of gh with a stand-in `gh` on PATH. The stand-in
# answers each call with the JSON gh would, through the real jq program the command passes, so the three jq programs run too.
#  * a merge group's ref (with and without refs/heads/, a base with a slash) prints BUILD_RUN_ID and BUILD_ARTIFACT, and gh was
#    asked for the pull request, then the runs on its head, then the artifacts of that run, by those paths
#  * exit 2: a ref that is not a merge group's, arguments that are not names, a command line of 4096 bytes or more (gh not called)
#  * exit 1, nothing on stdout: a pull request gh does not find, a head that is not a sha, a run id that is not a number, gh
#    failing on the runs question, gh failing on the artifacts question
#  * exit 0, BUILD_RUN_ID= and BUILD_ARTIFACT= empty, a reason of its own on stderr: no successful run, no unexpired artifact,
#    a pull request from another repository (a fork, or a fork that is gone)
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
# The stand-in: logs the path, builds the JSON gh answers with, and applies the --jq program of the call to it
echo "$2" >> "$GH_LOG"
case $2 in
  repos/o/r/pulls/7|repos/o/r/pulls/10|repos/o/r/pulls/11|repos/o/r/pulls/14|repos/o/r/pulls/15)
    json="{\"head\":{\"sha\":\"$GH_HEAD\",\"repo\":{\"full_name\":\"O/R\"}}}" ;;
  repos/o/r/pulls/8) exit 1 ;;
  repos/o/r/pulls/9) json='{"head":{"sha":"not-a-sha","repo":{"full_name":"o/r"}}}' ;;
  repos/o/r/pulls/12) json="{\"head\":{\"sha\":\"$GH_HEAD\",\"repo\":{\"full_name\":\"evil/r\"}}}" ;;
  repos/o/r/pulls/13) json="{\"head\":{\"sha\":\"$GH_HEAD\",\"repo\":null}}" ;;
  repos/o/r/actions/workflows/check.yml/runs*)
    case $GH_CASE in
      runsfail) exit 1 ;;
      none) json='{"workflow_runs":[]}' ;;
      badid) json='{"workflow_runs":[{"id":"12ab"}]}' ;;
      *) json='{"workflow_runs":[{"id":4242}]}' ;;
    esac ;;
  repos/o/r/actions/runs/4242/artifacts*)
    case $GH_CASE in
      artifactfail) exit 1 ;;
      noartifact) json='{"artifacts":[]}' ;;
      expired) json="{\"artifacts\":[{\"name\":\"build-$GH_HEAD\",\"expired\":true}]}" ;;
      *) json="{\"artifacts\":[{\"name\":\"build-$GH_HEAD\",\"expired\":true},{\"name\":\"build-$GH_HEAD\",\"expired\":false}]}" ;;
    esac ;;
  *) exit 1 ;;
esac
printf '%s' "$json" | jq -r "$4"
GH
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" GH_LOG="$TMP/log" GH_HEAD="$head" GH_CASE=ok
status=0
run() {
  : > "$GH_LOG"
  if "$BATS" merge-group-run "$@" > "$TMP/out" 2> "$TMP/err"; then status=0; else status=$?; fi
}
# expect <what> <status>: the status of the last run
expect() { [ "$status" = "$2" ] || fail "$1: exit $status, wanted $2 ($(cat "$TMP/err"))"; }
empty_values() { [ "$(cat "$TMP/out")" = "BUILD_RUN_ID=
BUILD_ARTIFACT=" ] || fail "$1 printed '$(cat "$TMP/out")'"; }
nothing_on_stdout() { [ ! -s "$TMP/out" ] || fail "$1 printed '$(cat "$TMP/out")'"; }
sha=1111111111111111111111111111111111111111

for ref in "gh-readonly-queue/main/pr-7-$sha" "refs/heads/gh-readonly-queue/main/pr-7-$sha" "gh-readonly-queue/release/1.0/pr-7-$sha"; do
  run o/r "$ref" check.yml build-
  expect "$ref" 0
  [ "$(cat "$TMP/out")" = "BUILD_RUN_ID=4242
BUILD_ARTIFACT=build-$head" ] || fail "$ref printed '$(cat "$TMP/out")'"
  [ "$(cat "$GH_LOG")" = "repos/o/r/pulls/7
repos/o/r/actions/workflows/check.yml/runs?event=pull_request&status=success&per_page=1&head_sha=$head
repos/o/r/actions/runs/4242/artifacts?name=build-$head" ] || fail "$ref asked gh '$(cat "$GH_LOG")'"
done
ok "a merge group's ref gives the run and the artifact of its pull request (the repository compared without case, an expired artifact skipped)"

for ref in main refs/heads/main "gh-readonly-queue/main/pr--$sha" "gh-readonly-queue/main/pr-7" "gh-readonly-queue/main/pr-7-${sha}0" "gh-readonly-queue/main/pr-7-$(echo $sha | tr 1 G)" "gh-readonly-queue/main/pr-12345678-$sha" "queue/main/pr-7-$sha" "gh-readonly-queue/main/x-7-$sha"; do
  run o/r "$ref" check.yml build-
  expect "'$ref'" 2
  nothing_on_stdout "'$ref'"
  [ ! -s "$GH_LOG" ] || fail "'$ref' called gh"
  grep -q "is not a merge group's ref" "$TMP/err" || fail "'$ref': the error does not say it is not a merge group's ref"
done
ok "a ref that is not a merge group's is exit 2, before gh is called"

usage_refused() {
  run "$@"
  expect "'$*'" 2
  nothing_on_stdout "'$*'"
  grep -q "usage: bats merge-group-run" "$TMP/err" || fail "'$*': no usage"
  [ ! -s "$GH_LOG" ] || fail "'$*' called gh"
}
usage_refused o/r
usage_refused o/r ref
usage_refused o/r ref check.yml
usage_refused o r
usage_refused o/r/x ref check.yml build-
usage_refused o/r ref 'check.yml?x' build-
usage_refused o/r ref check.yml 'build-&x'
usage_refused o/r "gh-readonly-queue/main/pr-7-$sha" check.yml build- extra
ok "arguments that are not four names are exit 2 and a usage line"

long=$(printf 'a%.0s' $(seq 1 4100))
run o/r "gh-readonly-queue/main/pr-7-$sha" check.yml "$long"
expect "a command line of 4096 bytes or more" 2
nothing_on_stdout "a long command line"
grep -q "longer than 4095 bytes" "$TMP/err" || fail "a long command line: '$(cat "$TMP/err")'"
[ ! -s "$GH_LOG" ] || fail "a long command line called gh"
ok "a command line of 4096 bytes or more is exit 2 and says the bound"

run o/r "gh-readonly-queue/main/pr-8-$sha" check.yml build-
expect "a pull request gh does not find" 1
nothing_on_stdout "a pull request gh does not find"
grep -q "could not read pull request 8 (status 1)" "$TMP/err" || fail "missing pull request: '$(cat "$TMP/err")'"
run o/r "gh-readonly-queue/main/pr-9-$sha" check.yml build-
expect "a head that is not a sha" 1
nothing_on_stdout "a head that is not a sha"
grep -q "did not answer a head of 40 lowercase hex digits for pull request 9" "$TMP/err" || fail "bad head: '$(cat "$TMP/err")'"
GH_CASE=badid; export GH_CASE
run o/r "gh-readonly-queue/main/pr-10-$sha" check.yml build-
expect "a run id that is not a number" 1
nothing_on_stdout "a run id that is not a number"
grep -q "run id that is not a number" "$TMP/err" || fail "bad run id: '$(cat "$TMP/err")'"
GH_CASE=runsfail; export GH_CASE
run o/r "gh-readonly-queue/main/pr-10-$sha" check.yml build-
expect "gh failing on the runs question" 1
nothing_on_stdout "gh failing on the runs question"
grep -q "could not list the runs of the workflow (status 1)" "$TMP/err" || fail "runs failing: '$(cat "$TMP/err")'"
GH_CASE=artifactfail; export GH_CASE
run o/r "gh-readonly-queue/main/pr-10-$sha" check.yml build-
expect "gh failing on the artifacts question" 1
nothing_on_stdout "gh failing on the artifacts question"
grep -q "could not list the artifacts of run 4242 (status 1)" "$TMP/err" || fail "artifacts failing: '$(cat "$TMP/err")'"
GH_CASE=ok; export GH_CASE
ok "a question gh fails or answers wrongly is exit 1 and an error of its own, with nothing on stdout"

# No build to restore: exit 0, both values empty, the reason on stderr (a caller gates its download on BUILD_RUN_ID)
GH_CASE=none; export GH_CASE
run o/r "gh-readonly-queue/main/pr-14-$sha" check.yml build-
expect "a pull request with no run" 0
empty_values "no run"
grep -q "no build to restore: pull request 14 has no successful pull_request run of check.yml on its head $head" "$TMP/err" || fail "no run: '$(cat "$TMP/err")'"
GH_CASE=noartifact; export GH_CASE
run o/r "gh-readonly-queue/main/pr-11-$sha" check.yml build-
expect "a run with no artifact" 0
empty_values "no artifact"
grep -q "no build to restore: run 4242 of pull request 11 kept no artifact build-$head that has not expired" "$TMP/err" || fail "no artifact: '$(cat "$TMP/err")'"
GH_CASE=expired; export GH_CASE
run o/r "gh-readonly-queue/main/pr-15-$sha" check.yml build-
expect "a run whose artifact expired" 0
empty_values "an expired artifact"
grep -q "no build to restore: run 4242 of pull request 15 kept no artifact" "$TMP/err" || fail "expired: '$(cat "$TMP/err")'"
GH_CASE=ok; export GH_CASE
for number in 12 13; do
  run o/r "gh-readonly-queue/main/pr-$number-$sha" check.yml build-
  expect "pull request $number from another repository" 0
  empty_values "pull request $number from another repository"
  grep -q "no build to restore: pull request $number is from another repository" "$TMP/err" || fail "fork $number: '$(cat "$TMP/err")'"
  [ "$(cat "$GH_LOG")" = "repos/o/r/pulls/$number" ] || fail "fork $number asked gh for more than the pull request: '$(cat "$GH_LOG")'"
done
ok "no run, no unexpired artifact and a pull request from another repository are exit 0 with empty values and each its own reason"

"$BATS" rXn-group-merge o/r "gh-readonly-queue/main/pr-7-$sha" check.yml build- 2>&1 | grep -q BUILD_RUN_ID && fail "a near miss ran merge-group-run"
ok "the command word must match"
echo "all passed"
