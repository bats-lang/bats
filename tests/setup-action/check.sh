#!/bin/sh
# The setup action's two awk env-line checks on good and bad lines (bats-lang/bats#511,
# keyword: env-line, .claude/rules/setup-action.md). `bats clone-repository` and
# `bats record-commit` print one NAME=VALUE line that the action appends to GITHUB_ENV, and an
# awk program in the action refuses anything else. The programs are the text of
# .github/actions/setup/action.yml between its `# env-line-repository begin|end` and
# `# env-line-commit begin|end` comment lines, read as text (no YAML), so what runs here is what
# the action runs; each marker must be there exactly once and the program between them must be
# one and have no single quote (it sits in the action's single quotes).
#  * repository: exactly one line, BATS_REPOSITORY= and a value of at least one character that
#    is neither = nor CR.
#  * commit: exactly one line, BATS_COMMIT= and 40 lowercase hex digits (length 52).
#  * Mutants of each program (a dropped NR == 1, a changed length, a dropped anchor, a widened
#    class) are run on the same cases, and each must fail at least one; the case is named.
#    Dropping NR == 1 from the pattern alone is not a mutant: the END block's NR == 1 refuses
#    the same lines, so it is dropped from both places and from the END alone.
# usage: tests/setup-action/check.sh <bats-binary> <repository-dir> (the arguments are not used)
# Non-bats code of ours (quire#646), as the ticket prescribes (bats#511): a check.sh that
# tests/run-fixtures.sh runs with the others. The programs are awk, which the action itself
# runs, and the mutants are text edits of them (tests/text.sh); the avenue exhausted is a bats
# program, which could only be a driver around the same awk and has none to run it (bats#284,
# open: the test driver that runs a built binary with files and an exit status).
set -eu
. "$(dirname "$0")/../keep-on-fail.sh"
. "$(dirname "$0")/../text.sh"
ACTION=$(cd "$(dirname "$0")/../.." && pwd)/.github/actions/setup/action.yml
fail() { echo "FAIL: $1"; exit 1; }

# extract <name> <out>: the lines between `# env-line-<name> begin` and `# env-line-<name> end`
extract() {
  name=$1 out=$2
  : > "$out"
  begins=0 ends=0 on=0
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed=${line#"${line%%[![:space:]]*}"}
    case $trimmed in
      "# env-line-$name begin") begins=$((begins + 1)); on=1; continue ;;
      "# env-line-$name end") ends=$((ends + 1)); on=0; continue ;;
    esac
    if [ "$on" -eq 1 ]; then printf '%s\n' "$line" >> "$out"; fi
  done < "$ACTION"
  [ "$begins" -eq 1 ] && [ "$ends" -eq 1 ] || fail "$ACTION has $begins begin and $ends end markers for env-line-$name, not one each"
  [ -s "$out" ] || fail "env-line-$name holds no program"
  case $(cat "$out") in *"'"*) fail "env-line-$name holds a single quote: it would end the action's quoting" ;; esac
}
extract repository "$TMP/repository.awk"
extract commit "$TMP/commit.awk"

H39=0123456789abcdef0123456789abcdef0123456
H40=${H39}7
H41=${H40}8
# case <program> <label> <accept|refuse> <printf format of the file>: the program's answer on the file
verdict() { # <program file> <printf format>: prints accept, refuse or the awk's own failure
  printf "$2" > "$TMP/line.env"
  status=0
  awk -f "$1" "$TMP/line.env" || status=$?
  case $status in 0) echo accept ;; 1) echo refuse ;; *) echo "awk-failed-$status" ;; esac
}
# cases for a program: "program|label|expected|format" lines in $TMP/cases.<name>
cat > "$TMP/cases.repository" <<CASES
the good line|accept|BATS_REPOSITORY=/home/runner/repository\n
the good line with no final newline|accept|BATS_REPOSITORY=/home/runner/repository
no line|refuse|
a blank line|refuse|\n
two good lines|refuse|BATS_REPOSITORY=/a\nBATS_REPOSITORY=/b\n
a good line and another|refuse|BATS_REPOSITORY=/a\nsomething else\n
another line and a good one|refuse|something else\nBATS_REPOSITORY=/a\n
a blank line and a good one|refuse|\nBATS_REPOSITORY=/a\n
an empty value|refuse|BATS_REPOSITORY=\n
a second =|refuse|BATS_REPOSITORY=/a=b\n
a trailing =|refuse|BATS_REPOSITORY=/a=\n
a CR at the end|refuse|BATS_REPOSITORY=/a\r\n
a CR in the value|refuse|BATS_REPOSITORY=/a\rb\n
text before the name|refuse|xBATS_REPOSITORY=/a\n
the name of a commit|refuse|BATS_COMMIT=/a\n
CASES
cat > "$TMP/cases.commit" <<CASES
the good line|accept|BATS_COMMIT=$H40\n
the good line with no final newline|accept|BATS_COMMIT=$H40
no line|refuse|
a blank line|refuse|\n
two good lines|refuse|BATS_COMMIT=$H40\nBATS_COMMIT=$H40\n
a good line and another|refuse|BATS_COMMIT=$H40\nsomething else\n
another line and a good one|refuse|something else\nBATS_COMMIT=$H40\n
a blank line and a good one|refuse|\nBATS_COMMIT=$H40\n
an empty value|refuse|BATS_COMMIT=\n
a commit of 39 digits|refuse|BATS_COMMIT=$H39\n
a commit of 41 digits|refuse|BATS_COMMIT=$H41\n
40 characters that are not hex|refuse|BATS_COMMIT=gggggggggggggggggggggggggggggggggggggggg\n
39 digits and a g (length 52)|refuse|BATS_COMMIT=${H39}g\n
an upper-case digit (length 52)|refuse|BATS_COMMIT=${H39}A\n
all upper-case digits|refuse|BATS_COMMIT=0123456789ABCDEF0123456789ABCDEF01234567\n
a second = (length 52)|refuse|BATS_COMMIT=$H39=\n
a CR at the end (length 53)|refuse|BATS_COMMIT=$H40\r\n
a CR for the last digit (length 52)|refuse|BATS_COMMIT=$H39\r\n
a trailing space (length 53)|refuse|BATS_COMMIT=$H40 \n
a trailing space after 39 digits (length 52)|refuse|BATS_COMMIT=$H39 \n
text before the name (length 52)|refuse|xBATS_COMMIT=$H39\n
the name of a repository|refuse|BATS_REPOSITORY=$H40\n
CASES

# run_cases <name> <program file> <label>: 0 when every case has its expected verdict; the first
# case that does not is in $TMP/first-failure
run_cases() {
  name=$1 prog=$2 label=$3
  : > "$TMP/first-failure"
  wrong=0
  while IFS='|' read -r case_label expected format; do
    got=$(verdict "$prog" "$format")
    if [ "$got" != "$expected" ]; then
      wrong=$((wrong + 1))
      if [ ! -s "$TMP/first-failure" ]; then echo "$case_label (expected $expected, got $got)" > "$TMP/first-failure"; fi
      echo "  $label: '$case_label': expected $expected, got $got"
    fi
  done < "$TMP/cases.$name"
  [ "$wrong" -eq 0 ]
}

# mutant <name> <label> <old> <new> [all]: the program with the first <old> of a line (every one
# with all) made <new> must fail a case
mutant() {
  name=$1 label=$2 old=$3 new=$4
  m="$TMP/mutant-$name-$label.awk"
  if [ "${5:-}" = all ]; then text_replace_all "$old" "$new" < "$TMP/$name.awk" > "$m"; else text_replace "$old" "$new" < "$TMP/$name.awk" > "$m"; fi
  if cmp -s "$TMP/$name.awk" "$m"; then fail "mutant $name/$label changed nothing: '$old' is not in the program"; fi
  if run_cases "$name" "$m" "$name/$label" > "$TMP/mutant.log"; then
    cat "$TMP/mutant.log"
    fail "mutant $name/$label passed every case: the test cannot see it"
  fi
  case $(cat "$TMP/first-failure") in *awk-failed*) fail "mutant $name/$label is not a program: $(cat "$TMP/first-failure")" ;; esac
  echo "ok   mutant $name/$label is caught by '$(cat "$TMP/first-failure")'"
}

for name in repository commit; do
  run_cases "$name" "$TMP/$name.awk" "$name" || fail "the $name program gives a wrong verdict"
  n=$(wc -l < "$TMP/cases.$name")
  echo "ok   the $name program: $n cases"
done

mutant repository no-NR-anywhere 'NR == 1' '1' all
mutant repository no-NR-in-END 'ok && NR == 1' 'ok'
mutant repository empty-value '[^=\r]+$' '[^=\r]*$'
mutant repository no-end-anchor '+$/' '+/'
mutant repository no-start-anchor '/^BATS_REPOSITORY' '/BATS_REPOSITORY'
mutant repository CR-allowed '[^=\r]' '[^=]'
mutant repository second-equals-allowed '[^=\r]+' '[^\r]+'
mutant commit no-NR-anywhere 'NR == 1' '1' all
mutant commit no-NR-in-END 'ok && NR == 1' 'ok'
mutant commit length-51 '== 52' '== 51'
mutant commit length-53 '== 52' '== 53'
mutant commit no-length ' && length($0) == 52' ''
mutant commit upper-case-allowed '[0-9a-f]' '[0-9a-fA-F]'
mutant commit any-letter-allowed '[0-9a-f]' '[0-9a-z]'
mutant commit no-end-anchor '+$/' '+/'
mutant commit no-start-anchor '/^BATS_COMMIT' '/BATS_COMMIT'

# The apt step (bats#651, bats#733, keyword: apt-retry): the text between `# apt-retry begin` and
# `# apt-retry end` of the action runs here with stand-ins for sudo, sleep and apt-get, the
# apt-get one failing as a runner that cannot resolve the Ubuntu mirrors does (FAIL_PACKAGE,
# which may be `update`), or as one whose package lists lack a package until an
# `apt-get update` has run (STALE_PACKAGE: "Unable to locate package").
{
  inside=0
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed=${line#"${line%%[![:space:]]*}"}
    case $trimmed in
      "# apt-retry begin") inside=1; continue ;;
      "# apt-retry end") inside=0; continue ;;
    esac
    if [ "$inside" -eq 1 ]; then printf '%s\n' "${line#        }"; fi
  done < "$ACTION"
} > "$TMP/apt.sh"
[ -s "$TMP/apt.sh" ] || fail "the action holds no apt-retry program"
mkdir -p "$TMP/stand-in"
printf '#!/bin/sh\nexec "$@"\n' > "$TMP/stand-in/sudo"
printf '#!/bin/sh\necho "$1" >> "$APT_TMP/sleeps"\n' > "$TMP/stand-in/sleep"
cat > "$TMP/stand-in/apt-get" <<'APT'
#!/bin/sh
# apt-get update -q, or apt-get install -y -q <package>: the call is `update` or the package; it
# fails FAIL_COUNT times for FAIL_PACKAGE, as a DNS outage does, and an install of STALE_PACKAGE
# fails until an update has succeeded, as stale package lists do
if [ "$1" = update ]; then package=update; else for package; do :; done; fi
echo "$package" >> "$APT_TMP/calls"
n=$(grep -c -x "$package" "$APT_TMP/calls")
if [ "$package" = "$FAIL_PACKAGE" ] && [ "$n" -le "$FAIL_COUNT" ]; then
  echo "W: Temporary failure resolving 'azure.archive.ubuntu.com'" >&2
  exit 100
fi
if [ "$package" = update ]; then : > "$APT_TMP/updated"; exit 0; fi
if [ "$package" = "$STALE_PACKAGE" ] && [ ! -f "$APT_TMP/updated" ]; then
  echo "E: Unable to locate package $package" >&2
  exit 100
fi
APT
chmod +x "$TMP/stand-in/sudo" "$TMP/stand-in/sleep" "$TMP/stand-in/apt-get"

# apt_run <program> <fail package> <fail count> [<stale package>]: the exit status; stdout in
# $TMP/apt.out, calls in $TMP/apt/calls
apt_run() {
  rm -rf "$TMP/apt"; mkdir -p "$TMP/apt"
  status=0
  APT_TMP="$TMP/apt" FAIL_PACKAGE=$2 FAIL_COUNT=$3 STALE_PACKAGE=${4:-none} ATTEMPTS=5 PATH="$TMP/stand-in:$PATH" \
    sh "$1" > "$TMP/apt.out" 2> "$TMP/apt.err" || status=$?
  [ -f "$TMP/apt/calls" ] || : > "$TMP/apt/calls"
}
apt_calls() { tr '\n' ' ' < "$TMP/apt/calls"; }
apt_cases() { # <program> <label>: 0 when every case has its verdict; the first wrong one is named
  apt_run "$1" none 0
  [ "$status" -eq 0 ] && [ "$(apt_calls)" = "libgmp-dev lld " ] || { echo "$2: a clean run"; return 1; }
  apt_run "$1" none 0 lld
  [ "$status" -eq 0 ] && [ "$(apt_calls)" = "libgmp-dev lld update lld " ] \
    && grep -qx "setup-bats: the install of lld failed on attempt 1 of 5" "$TMP/apt.out" || { echo "$2: lld is not in the package lists until an update"; return 1; }
  apt_run "$1" update 1 lld
  [ "$status" -eq 0 ] && [ "$(apt_calls)" = "libgmp-dev lld update lld update lld " ] \
    && grep -qx "setup-bats: the update of the package lists failed before attempt 2 of 5" "$TMP/apt.out" || { echo "$2: lld is not in the package lists and the first update fails"; return 1; }
  apt_run "$1" libgmp-dev 1
  [ "$status" -eq 0 ] && [ "$(apt_calls)" = "libgmp-dev update libgmp-dev lld " ] \
    && grep -qx "setup-bats: the install of libgmp-dev failed on attempt 1 of 5" "$TMP/apt.out" || { echo "$2: libgmp-dev fails on the first attempt"; return 1; }
  apt_run "$1" lld 4
  [ "$status" -eq 0 ] && [ "$(apt_calls)" = "libgmp-dev lld update lld update lld update lld update lld " ] || { echo "$2: lld fails four times"; return 1; }
  apt_run "$1" lld 99
  [ "$status" -eq 1 ] && [ "$(apt_calls)" = "libgmp-dev lld update lld update lld update lld update lld " ] \
    && grep -qx "setup-bats: the install of lld failed on attempt 5 of 5" "$TMP/apt.out" \
    && grep -qx "::error::setup-bats: the install of lld failed on every one of 5 attempts" "$TMP/apt.out" || { echo "$2: lld fails every attempt"; return 1; }
  apt_run "$1" libgmp-dev 99
  [ "$status" -eq 1 ] && [ "$(apt_calls)" = "libgmp-dev update libgmp-dev update libgmp-dev update libgmp-dev update libgmp-dev " ] \
    && grep -qx "setup-bats: the install of libgmp-dev failed on attempt 3 of 5" "$TMP/apt.out" || { echo "$2: libgmp-dev fails every attempt"; return 1; }
}
apt_cases "$TMP/apt.sh" apt-retry || fail "the apt program gives a wrong answer"
echo "ok   the apt program: lists that lack lld until an update, a failed update, a mirror that fails the first attempt, four attempts, every attempt"
apt_mutant() { # <label> <old> <new>
  text_replace "$2" "$3" < "$TMP/apt.sh" > "$TMP/apt-mutant.sh"
  if cmp -s "$TMP/apt.sh" "$TMP/apt-mutant.sh"; then fail "apt mutant $1 changed nothing"; fi
  if apt_cases "$TMP/apt-mutant.sh" "$1" > "$TMP/apt-mutant.log"; then fail "apt mutant $1 passed every case"; fi
  echo "ok   apt mutant $1 is caught by '$(cat "$TMP/apt-mutant.log")'"
}
apt_mutant no-retry '"$attempt" -ge "$ATTEMPTS"' '"$attempt" -ge 1'
apt_mutant one-more-attempt '"$attempt" -ge "$ATTEMPTS"' '"$attempt" -gt "$ATTEMPTS"'
apt_mutant only-first-package 'libgmp-dev lld; do' 'libgmp-dev; do'
apt_mutant no-package-name 'the install of $package failed on attempt' 'the install failed on attempt'
apt_mutant no-attempt-number 'on attempt $attempt of' 'on attempt of'
apt_mutant no-update 'if ! sudo apt-get update -q; then' 'if false; then'
apt_mutant failed-update-stops 'if ! sudo apt-get update -q; then' 'sudo apt-get update -q; if false; then'

# The fetch of the pinned bats commit (bats#708, keyword: fetch-retry): the text between `# fetch-retry begin` and
# `# fetch-retry end` of the action runs here with stand-ins for sleep and git, the git one refusing as a runner
# that github.com answers 403 does. The loop is attempts.sh of the action's directory, which the clone and the fetch-commit program below run too.
{
  inside=0
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed=${line#"${line%%[![:space:]]*}"}
    case $trimmed in
      "# fetch-retry begin") inside=1; continue ;;
      "# fetch-retry end") inside=0; continue ;;
    esac
    if [ "$inside" -eq 1 ]; then printf '%s\n' "${line#        }"; fi
  done < "$ACTION"
} > "$TMP/fetch.sh"
[ -s "$TMP/fetch.sh" ] || fail "the action holds no fetch-retry program"
cat > "$TMP/stand-in/git" <<'GIT'
#!/bin/sh
# git -C <dir> fetch ...: refused FAIL_COUNT times, as a 403 of github.com is
echo fetch >> "$FETCH_TMP/calls"
n=$(grep -c -x fetch "$FETCH_TMP/calls")
if [ "$n" -le "$FAIL_COUNT" ]; then
  echo "fatal: unable to access 'https://github.com/bats-lang/bats.git/': The requested URL returned error: 403" >&2
  exit 128
fi
GIT
chmod +x "$TMP/stand-in/git"

# fetch_run <program> <fail count> [<action directory>]: the exit status; stdout in $TMP/fetch.out, the calls in $TMP/fetch/calls
fetch_run() {
  rm -rf "$TMP/fetch"; mkdir -p "$TMP/fetch"
  status=0
  FETCH_TMP="$TMP/fetch" APT_TMP="$TMP/fetch" FAIL_COUNT=$2 ATTEMPTS=5 BATS_COMMIT_BUILT=0123456789abcdef0123456789abcdef01234567 src="$TMP/src" \
    GITHUB_ACTION_PATH=${3:-$(dirname "$ACTION")} \
    PATH="$TMP/stand-in:$PATH" sh -eu "$1" > "$TMP/fetch.out" 2> "$TMP/fetch.err" || status=$?
  [ -f "$TMP/fetch/calls" ] || : > "$TMP/fetch/calls"
}
fetch_calls() { wc -l < "$TMP/fetch/calls" | tr -d ' '; }
fetch_sleeps() { [ -f "$TMP/fetch/sleeps" ] && tr '\n' ' ' < "$TMP/fetch/sleeps" || true; }
fetch_cases() { # <program> <label> [<action directory>]: 0 when every case has its verdict; the first wrong one is named
  fetch_run "$1" 0 "${3:-}"
  [ "$status" -eq 0 ] && [ "$(fetch_calls)" = 1 ] && [ -z "$(fetch_sleeps)" ] || { echo "$2: a clean run"; return 1; }
  fetch_run "$1" 1 "${3:-}"
  [ "$status" -eq 0 ] && [ "$(fetch_calls)" = 2 ] && [ "$(fetch_sleeps)" = "15 " ] \
    && grep -qx "setup-bats: the fetch of bats 0123456789abcdef0123456789abcdef01234567 failed on attempt 1 of 5" "$TMP/fetch.out" || { echo "$2: the first attempt is refused"; return 1; }
  fetch_run "$1" 4 "${3:-}"
  [ "$status" -eq 0 ] && [ "$(fetch_calls)" = 5 ] && [ "$(fetch_sleeps)" = "15 30 45 60 " ] || { echo "$2: four attempts are refused"; return 1; }
  fetch_run "$1" 99 "${3:-}"
  [ "$status" -eq 1 ] && [ "$(fetch_calls)" = 5 ] && [ "$(fetch_sleeps)" = "15 30 45 60 " ] \
    && grep -qx "setup-bats: the fetch of bats 0123456789abcdef0123456789abcdef01234567 failed on attempt 5 of 5" "$TMP/fetch.out" \
    && grep -qx "::error::setup-bats: the fetch of bats 0123456789abcdef0123456789abcdef01234567 failed on every one of 5 attempts" "$TMP/fetch.out" || { echo "$2: every attempt is refused"; return 1; }
}
fetch_cases "$TMP/fetch.sh" fetch-retry || fail "the fetch program gives a wrong answer"
echo "ok   the fetch program: a first attempt refused, four attempts, every attempt"
fetch_mutant() { # <label> <old> <new>: an edit of the action's own text
  text_replace "$2" "$3" < "$TMP/fetch.sh" > "$TMP/fetch-mutant.sh"
  if cmp -s "$TMP/fetch.sh" "$TMP/fetch-mutant.sh"; then fail "fetch mutant $1 changed nothing"; fi
  if fetch_cases "$TMP/fetch-mutant.sh" "$1" > "$TMP/fetch-mutant.log"; then fail "fetch mutant $1 passed every case"; fi
  echo "ok   fetch mutant $1 is caught by '$(cat "$TMP/fetch-mutant.log")'"
}
fetch_mutant no-commit-name 'the fetch of bats $BATS_COMMIT_BUILT' 'the fetch'

# The clone of the package repository (bats#810, keyword: clone-retry): the whole `run` text of the action's step runs
# here with stand-ins for sleep and bats, the bats one failing as a runner that cannot reach github.com does. A failed
# attempt also prints a line, so the environment file is shown to hold the last attempt's output and nothing else.
{
  inside=0
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      "    - name: Clone the package repository at its pinned commit") inside=1; continue ;;
      "      run: |") if [ "$inside" -eq 1 ]; then inside=2; fi; continue ;;
      "        "*|'') if [ "$inside" -eq 2 ]; then printf '%s\n' "${line#        }"; fi ;;
      *) if [ "$inside" -eq 2 ]; then inside=0; fi ;;
    esac
  done < "$ACTION"
} > "$TMP/clone.sh"
[ -s "$TMP/clone.sh" ] || fail "the action holds no step that clones the package repository"
cat > "$TMP/stand-in/bats" <<'BATS'
#!/bin/sh
# bats clone-repository <commit> --repository <dir>: fails FAIL_COUNT times, as a host that cannot be reached does
echo "$*" >> "$CLONE_TMP/calls"
if [ "$(wc -l < "$CLONE_TMP/calls")" -le "$FAIL_COUNT" ]; then
  echo "a line of a failed attempt"
  echo "fatal: unable to access 'https://github.com/bats-lang/repository-prototype.git/': Failed to connect to github.com port 443" >&2
  exit 1
fi
echo "BATS_REPOSITORY=$4"
BATS
chmod +x "$TMP/stand-in/bats"
CLONE_COMMIT=89abcdef0123456789abcdef0123456789abcdef
CLONE_CALL="clone-repository $CLONE_COMMIT --repository $TMP/clone/with space"

# clone_run <program> <fail count> [<action directory>]: the exit status; stdout in $TMP/clone.out, the calls in
# $TMP/clone/calls, what reached the environment in $TMP/clone/github.env
clone_run() {
  rm -rf "$TMP/clone"; mkdir -p "$TMP/clone"; : > "$TMP/clone/github.env"
  status=0
  CLONE_TMP="$TMP/clone" APT_TMP="$TMP/clone" FAIL_COUNT=$2 ATTEMPTS=5 REPOSITORY_COMMIT=$CLONE_COMMIT REPOSITORY_DIR="$TMP/clone/with space" \
    RUNNER_TEMP="$TMP/clone" GITHUB_ENV="$TMP/clone/github.env" GITHUB_ACTION_PATH=${3:-$(dirname "$ACTION")} \
    PATH="$TMP/stand-in:$PATH" sh -eu "$1" > "$TMP/clone.out" 2> "$TMP/clone.err" || status=$?
}
clone_sleeps() { [ -f "$TMP/clone/sleeps" ] && tr '\n' ' ' < "$TMP/clone/sleeps" || true; }
clone_calls() { # <n>: bats was called n times, each time with the commit and the directory
  [ "$(wc -l < "$TMP/clone/calls")" -eq "$1" ] && [ "$(grep -c -x -F -e "$CLONE_CALL" "$TMP/clone/calls")" -eq "$1" ]
}
clone_named() { [ "$(cat "$TMP/clone/github.env")" = "BATS_REPOSITORY=$TMP/clone/with space" ]; }
clone_cases() { # <program> <label> [<action directory>]: 0 when every case has its verdict; the first wrong one is named
  clone_run "$1" 0 "${3:-}"
  [ "$status" -eq 0 ] && clone_calls 1 && [ -z "$(clone_sleeps)" ] && clone_named || { echo "$2: a clean run"; return 1; }
  clone_run "$1" 1 "${3:-}"
  [ "$status" -eq 0 ] && clone_calls 2 && [ "$(clone_sleeps)" = "15 " ] && clone_named \
    && grep -qx "setup-bats: the clone of the package repository at $CLONE_COMMIT failed on attempt 1 of 5" "$TMP/clone.out" || { echo "$2: the first attempt fails (exit $status, $(wc -l < "$TMP/clone/calls" | tr -d ' ') attempts)"; return 1; }
  clone_run "$1" 4 "${3:-}"
  [ "$status" -eq 0 ] && clone_calls 5 && [ "$(clone_sleeps)" = "15 30 45 60 " ] && clone_named || { echo "$2: four attempts fail"; return 1; }
  clone_run "$1" 99 "${3:-}"
  [ "$status" -eq 1 ] && clone_calls 5 && [ "$(clone_sleeps)" = "15 30 45 60 " ] && [ ! -s "$TMP/clone/github.env" ] \
    && [ "$(grep -c '^::error::' "$TMP/clone.out")" -eq 1 ] \
    && grep -qx "::error::setup-bats: the clone of the package repository at $CLONE_COMMIT failed on every one of 5 attempts" "$TMP/clone.out" || { echo "$2: every attempt fails"; return 1; }
}
clone_cases "$TMP/clone.sh" clone-retry || fail "the clone step gives a wrong answer"
echo "ok   the clone step: a first attempt that fails and the step goes on, four attempts, every attempt"
clone_mutant() { # <label> <old> <new>: an edit of the action's own text
  text_replace "$2" "$3" < "$TMP/clone.sh" > "$TMP/clone-mutant.sh"
  if cmp -s "$TMP/clone.sh" "$TMP/clone-mutant.sh"; then fail "clone mutant $1 changed nothing"; fi
  if clone_cases "$TMP/clone-mutant.sh" "$1" > "$TMP/clone-mutant.log"; then fail "clone mutant $1 passed every case"; fi
  echo "ok   clone mutant $1 is caught by '$(cat "$TMP/clone-mutant.log")'"
}
clone_mutant no-commit-name 'the clone of the package repository at $REPOSITORY_COMMIT' 'the clone'
clone_mutant loop-messages-in-the-file '> "$RUNNER_TEMP/clone.env"'"'" "' > \"\$RUNNER_TEMP/clone.env\""
clone_mutant appended-to-the-file '> "$RUNNER_TEMP/clone.env"'"'" '>> "$RUNNER_TEMP/clone.env"'"'"

# The commit the version names (bats#702, keyword: fetch-commit): the text between `# fetch-commit begin` and
# `# fetch-commit end` of the action runs here in a depth-1 clone of a merge whose second parent is
# the commit, as a pull request's checkout is, with a local repository as origin.
{
  inside=0
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed=${line#"${line%%[![:space:]]*}"}
    case $trimmed in
      "# fetch-commit begin") inside=1; continue ;;
      "# fetch-commit end") inside=0; continue ;;
    esac
    if [ "$inside" -eq 1 ]; then printf '%s\n' "${line#        }"; fi
  done < "$ACTION"
} > "$TMP/fetch-commit.sh"
[ -s "$TMP/fetch-commit.sh" ] || fail "the action holds no fetch-commit program"
gitq() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main "$@"; }
SRC="$TMP/commit-origin"
gitq init -q "$SRC"
gitq -C "$SRC" config uploadpack.allowAnySHA1InWant true
gitq -C "$SRC" commit -q --allow-empty -m base
gitq -C "$SRC" checkout -q -b head
gitq -C "$SRC" commit -q --allow-empty -m head
PR_HEAD=$(git -C "$SRC" rev-parse HEAD)
gitq -C "$SRC" checkout -q main
gitq -C "$SRC" commit -q --allow-empty -m moved
gitq -C "$SRC" merge -q --no-ff -m merge head
# a git that refuses its first FAIL_COUNT fetches, as a 403 of github.com does, and is the real one otherwise;
# a sleep that records its argument
mkdir -p "$TMP/commit-stand-in"
REAL_GIT=$(command -v git)
cat > "$TMP/commit-stand-in/git" <<GIT
#!/bin/sh
if [ "\$1" = fetch ]; then
  echo fetch >> "\$COMMIT_RUN/calls"
  if [ "\$(grep -c -x fetch "\$COMMIT_RUN/calls")" -le "\$FAIL_COUNT" ]; then
    echo "fatal: unable to access 'https://github.com/': The requested URL returned error: 403" >&2
    exit 128
  fi
fi
exec $REAL_GIT "\$@"
GIT
printf '#!/bin/sh\necho "$1" >> "$COMMIT_RUN/sleeps"\n' > "$TMP/commit-stand-in/sleep"
chmod +x "$TMP/commit-stand-in/git" "$TMP/commit-stand-in/sleep"
# fetch_commit_run <program> <commit> <fail count> [<action directory>]: the exit status; stdout in $TMP/fetch-commit.out, in a new depth-1 clone
fetch_commit_run() {
  rm -rf "$TMP/commit-clone" "$TMP/commit-run"; mkdir -p "$TMP/commit-run"
  git clone -q --depth 1 "file://$SRC" "$TMP/commit-clone"
  status=0
  (cd "$TMP/commit-clone" && COMMIT=$2 ATTEMPTS=5 FAIL_COUNT=$3 COMMIT_RUN="$TMP/commit-run" GITHUB_ACTION_PATH=${4:-$(dirname "$ACTION")} PATH="$TMP/commit-stand-in:$PATH" sh -eu "$1") > "$TMP/fetch-commit.out" 2> "$TMP/fetch-commit.err" || status=$?
}
commit_sleeps() { [ -f "$TMP/commit-run/sleeps" ] && tr '\n' ' ' < "$TMP/commit-run/sleeps" || true; }
fetch_commit_cases() { # <program> <label> [<action directory>]: 0 when every case has its verdict; the first wrong one is named
  fetch_commit_run "$1" "$PR_HEAD" 0 "${3:-}"
  [ "$status" -eq 0 ] && git -C "$TMP/commit-clone" cat-file -e "$PR_HEAD^{commit}" && [ -z "$(commit_sleeps)" ] \
    && grep -qx "setup-bats: fetched commit $PR_HEAD from origin, the checkout did not have it" "$TMP/fetch-commit.out" || { echo "$2: a head the depth-1 checkout lacks"; return 1; }
  fetch_commit_run "$1" "$(git -C "$SRC" rev-parse main)" 0 "${3:-}"
  [ "$status" -eq 0 ] && [ ! -s "$TMP/fetch-commit.out" ] || { echo "$2: a commit the checkout has is fetched"; return 1; }
  fetch_commit_run "$1" "$PR_HEAD" 1 "${3:-}"
  [ "$status" -eq 0 ] && [ "$(commit_sleeps)" = "15 " ] && git -C "$TMP/commit-clone" cat-file -e "$PR_HEAD^{commit}" \
    && grep -qx "setup-bats: the fetch of commit $PR_HEAD failed on attempt 1 of 5" "$TMP/fetch-commit.out" || { echo "$2: the first fetch is refused"; return 1; }
  fetch_commit_run "$1" "$PR_HEAD" 4 "${3:-}"
  [ "$status" -eq 0 ] && [ "$(commit_sleeps)" = "15 30 45 60 " ] || { echo "$2: four fetches are refused"; return 1; }
  fetch_commit_run "$1" "$PR_HEAD" 99 "${3:-}"
  [ "$status" -eq 1 ] && [ "$(commit_sleeps)" = "15 30 45 60 " ] \
    && grep -qx "::error::setup-bats: the fetch of commit $PR_HEAD failed on every one of 5 attempts" "$TMP/fetch-commit.out" || { echo "$2: every fetch is refused"; return 1; }
  fetch_commit_run "$1" 0000000000000000000000000000000000000001 0 "${3:-}"
  [ "$status" -eq 1 ] \
    && grep -qx "::error::setup-bats: the fetch of commit 0000000000000000000000000000000000000001 failed on every one of 5 attempts" "$TMP/fetch-commit.out" || { echo "$2: a commit origin does not have"; return 1; }
}
fetch_commit_cases "$TMP/fetch-commit.sh" fetch-commit || fail "the fetch-commit program gives a wrong answer"
echo "ok   the fetch-commit program: a head a depth-1 checkout lacks, a commit it has, a first fetch refused, four, every fetch, a commit origin lacks"
fetch_commit_mutant() { # <label> <old> <new>
  text_replace "$2" "$3" < "$TMP/fetch-commit.sh" > "$TMP/fetch-commit-mutant.sh"
  if cmp -s "$TMP/fetch-commit.sh" "$TMP/fetch-commit-mutant.sh"; then fail "fetch-commit mutant $1 changed nothing"; fi
  if fetch_commit_cases "$TMP/fetch-commit-mutant.sh" "$1" > "$TMP/fetch-commit-mutant.log"; then fail "fetch-commit mutant $1 passed every case"; fi
  echo "ok   fetch-commit mutant $1 is caught by '$(cat "$TMP/fetch-commit-mutant.log")'"
}
fetch_commit_mutant no-fetch 'git fetch -q --depth 1 origin "$COMMIT"' 'false'
fetch_commit_mutant always-fetch 'if ! git cat-file -e' 'if git cat-file -e'
fetch_commit_mutant failed-fetch-ignored 'origin "$COMMIT"' 'origin "$COMMIT" || :'
fetch_commit_mutant no-commit-name 'the fetch of commit $COMMIT' 'the fetch'

# An edit of the loop is caught by the fetch, the clone and the fetch-commit program, so the three run the one loop of attempts.sh
loop_mutant() { # <label> <old> <new>
  mkdir -p "$TMP/loop-mutant"
  text_replace "$2" "$3" < "$(dirname "$ACTION")/attempts.sh" > "$TMP/loop-mutant/attempts.sh"
  if cmp -s "$(dirname "$ACTION")/attempts.sh" "$TMP/loop-mutant/attempts.sh"; then fail "loop mutant $1 changed nothing"; fi
  if fetch_cases "$TMP/fetch.sh" "$1" "$TMP/loop-mutant" > "$TMP/loop-fetch.log"; then fail "loop mutant $1 passed every case of the fetch"; fi
  if clone_cases "$TMP/clone.sh" "$1" "$TMP/loop-mutant" > "$TMP/loop-clone.log"; then fail "loop mutant $1 passed every case of the clone"; fi
  if fetch_commit_cases "$TMP/fetch-commit.sh" "$1" "$TMP/loop-mutant" > "$TMP/loop-commit.log"; then fail "loop mutant $1 passed every case of the fetch-commit program"; fi
  echo "ok   loop mutant $1 is caught by the fetch, '$(cat "$TMP/loop-fetch.log")', by the clone, '$(cat "$TMP/loop-clone.log")', and by the fetch-commit program, '$(cat "$TMP/loop-commit.log")'"
}
loop_mutant no-retry '"$attempt" -ge "$ATTEMPTS"' '"$attempt" -ge 1'
loop_mutant one-more-attempt '"$attempt" -ge "$ATTEMPTS"' '"$attempt" -gt "$ATTEMPTS"'
loop_mutant no-sleep 'sleep $((attempt * 15))' ':'
loop_mutant flat-wait 'sleep $((attempt * 15))' 'sleep 15'
loop_mutant no-attempt-number 'on attempt $attempt of' 'on attempt of'
loop_mutant failure-ignored 'exit 1' 'exit 0'

echo "setup-action: ok"
