#!/bin/bash
# usage: check.sh <bats> <repository>: a review in the gate's form (keyword: review-template)
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $*" >&2; echo "--- stdout" >&2; cat "$TMP/out" >&2; echo "--- stderr" >&2; cat "$TMP/err" >&2; exit 1; }

# the stand-in for gh: writes its arguments to gh.args, answers GH_ANSWER and exits GH_STATUS
mkdir -p "$TMP/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" > "$GH_ARGS"\nprintf "%%s" "$GH_ANSWER"\nexit "$GH_STATUS"\n' > "$TMP/bin/gh"
chmod +x "$TMP/bin/gh"
export GH_ARGS="$TMP/gh.args"
template() { # <repo> <pr> <answer> [status]
  GH_ANSWER=$3 GH_STATUS=${4:-0} PATH="$TMP/bin:$PATH" "$BATS" review-template "$1" "$2" > "$TMP/out" 2> "$TMP/err"
  status=$?
}
check() { # <file>
  "$BATS" review-template --check "$1" > "$TMP/out" 2> "$TMP/err"
  status=$?
}

# the lines the gate counts as a field: the word after non-word bytes, or the word and a colon
field_lines() { LC_ALL=C grep -Ei "^[^A-Za-z0-9_]*$1|$1[[:space:]]*:" "$2"; }

# 1. ten pull requests: each template passes the gate's rules, read here without bats, and --check
n=0
for spec in bats-lang/bridge:175 bats-lang/pwa:140 bats-lang/pwa:111 bats-lang/capacitor-plugins:11 \
    bats-lang/repository-prototype:346 bats-lang/bats:428 bats-lang/quire:1 bats-lang/dom:93 bats-lang/x.y_z-1:999999999 \
    bats-lang/bridge:7; do
  n=$((n + 1))
  repo=${spec%:*}; pr=${spec#*:}
  head=$(printf 'head %s' "$n" | git hash-object --stdin)
  name="template-$n ($repo#$pr)"
  template "$repo" "$pr" "$head
"
  [ "$status" -eq 0 ] || fail "$name: status $status"
  [ ! -s "$TMP/err" ] || fail "$name: wrote to stderr"
  [ "$(cat "$GH_ARGS")" = "api repos/$repo/pulls/$pr --jq .head.sha" ] || fail "$name: gh was called as $(cat "$GH_ARGS")"
  cp "$TMP/out" "$TMP/review-$n.md"
  f="$TMP/review-$n.md"
  [ "$(head -n 1 "$f")" = "## Adversarial review" ] || fail "$name: the first line is not the header"
  [ "$(field_lines verdict "$f" | wc -l)" -eq 1 ] || fail "$name: not one Verdict line"
  [ "$(field_lines verdict "$f")" = "Verdict: approved" ] || fail "$name: the Verdict line is not exact"
  [ "$(field_lines reviewed "$f" | wc -l)" -eq 1 ] || fail "$name: not one Reviewed line"
  [ "$(field_lines reviewed "$f")" = "Reviewed: $head" ] || fail "$name: the Reviewed line does not name the head"
  ! grep -qF -e '```' -e '~~~' "$f" || fail "$name: a code fence"
  ! grep -q '[<>]' "$f" || fail "$name: an angle bracket"
  ! grep -qE '^ {0,3}\[[^]]*\]:' "$f" || fail "$name: a link definition"
  ! LC_ALL=C grep -q '[^ -~]' "$f" || fail "$name: a byte that is not printable ASCII"
  check "$f"
  [ "$status" -eq 0 ] || fail "$name: --check refused the template"
  [ "$(cat "$TMP/out")" = "ok: the review is in the gate's form" ] || fail "$name: --check said otherwise"
  echo "ok   $name"
done

# a gh that answers a head without its newline
template bats-lang/bats 428 "0123456789abcdef0123456789abcdef01234567"
[ "$status" -eq 0 ] || fail "head-without-newline: status $status"
grep -qx "Reviewed: 0123456789abcdef0123456789abcdef01234567" "$TMP/out" || fail "head-without-newline: no Reviewed line"
echo "ok   head-without-newline"

# 2. --check: a review the gate refuses, with the rule it breaks
filled() { # the first template with its findings written, in plain text and inline code
  sed 's/^(the findings.*$/The diff changes `src\/x.bats` only; `bats check` passes./' "$TMP/review-1.md"
}
refused() { # <name> <rule text> (the review on stdin)
  cat > "$TMP/review.md"
  check "$TMP/review.md"
  [ "$status" -eq 1 ] || fail "$1: status $status, wanted 1"
  grep -qF -- "refused: $2" "$TMP/out" || fail "$1: the rule is not named: $2"
  echo "ok   $1"
}
filled > "$TMP/review.md"; check "$TMP/review.md"
[ "$status" -eq 0 ] || fail "filled-in: status $status"
echo "ok   filled-in"

TAG="no HTML comment or tag: no angle bracket"
FENCE="no code fence (three backticks or three tildes, anywhere): use inline code"
filled | sed 's/^Reviewer: .*/Reviewer: <the reviewer>/' | refused angle-bracket-placeholder "$TAG"
{ filled; echo '<!-- a note -->'; } | refused html-comment "$TAG"
{ filled; echo 'The test asserts a > b.'; } | refused greater-than "$TAG"
{ filled; echo '<b>bold</b>'; } | refused html-tag "$TAG"
{ filled; printf '```\nbats check\n```\n'; } | refused backtick-fence "$FENCE"
{ filled; printf '~~~\nbats check\n~~~\n'; } | refused tilde-fence "$FENCE"
{ filled; echo '[1]: https://example.com'; } | refused link-definition "no link or footnote definition"
{ filled; echo '   [^note]: a footnote'; } | refused footnote-definition "no link or footnote definition"
filled | sed '1s/.*/# Adversarial review/' | refused header-level "its first line is exactly ## Adversarial review"
{ echo; filled; } | refused header-not-first "its first line is exactly ## Adversarial review"
{ filled; echo 'Verdict: changes needed'; } | refused two-verdicts "it has exactly one line with Verdict: in it"
filled | sed 's/^Verdict: approved$/**Verdict: approved**/' | refused bold-verdict "it has exactly one line with Verdict: in it"
filled | sed 's/^Verdict: approved$/Verdict: approved./' | refused verdict-period "it has exactly one line with Verdict: in it"
{ filled; echo 'The verdict : stands.'; } | refused verdict-in-prose "it has exactly one line with Verdict: in it"
filled | grep -v '^Verdict:' | refused no-verdict "it has exactly one line with Verdict: in it"
filled | sed 's/^Reviewed: \(.......\).*/Reviewed: \1/' | refused short-sha "it has exactly one line with Reviewed: in it"
filled | awk '/^Reviewed: /{print "Reviewed: " toupper(substr($0, 11)); next} {print}' | refused upper-case-sha "it has exactly one line with Reviewed: in it"
{ filled; echo 'Reviewed: also the tests'; } | refused two-reviewed "it has exactly one line with Reviewed: in it"
filled | sed "s/^The diff/The diff$(printf '\303\251')/" | refused non-ascii "its letters are ASCII"
filled | sed "s/^The diff/The$(printf '\342\200\213') diff/" | refused zero-width "its letters are ASCII"
filled | awk '{printf "%s\r\n", $0}' | refused carriage-return "no carriage return"

# a review that breaks several rules is refused once for each, in the order of the rules
printf '# Adversarial review\n<b>x</b>\n```\n' > "$TMP/review.md"; check "$TMP/review.md"
[ "$status" -eq 1 ] || fail "every-rule: status $status"
[ "$(grep -c '^refused: ' "$TMP/out")" -eq 5 ] || fail "every-rule: not five rules"
echo "ok   every-rule"

# a file that cannot be read
check "$TMP/no-such-review.md"
[ "$status" -eq 2 ] || fail "unreadable: status $status, wanted 2"
[ ! -s "$TMP/out" ] || fail "unreadable: stdout"
echo "ok   unreadable (status 2)"

# 3. gh answers no head
gh_error() { # <name> <answer> <status>
  template bats-lang/bats 428 "$2" "$3"
  [ "$status" -eq 2 ] || fail "$1: status $status, wanted 2"
  [ ! -s "$TMP/out" ] || fail "$1: printed a template"
  grep -q '^error: bats review-template: gh api did not answer' "$TMP/err" || fail "$1: no error"
  echo "ok   $1 (status 2)"
}
gh_error gh-failed "" 1
gh_error gh-failed-with-head "0123456789abcdef0123456789abcdef01234567" 1
gh_error head-short "0123456789abcdef0123456789abcdef0123456" 0
gh_error head-long "0123456789abcdef0123456789abcdef012345678" 0
gh_error head-upper "0123456789ABCDEF0123456789abcdef01234567" 0
gh_error head-and-more "0123456789abcdef0123456789abcdef01234567
null
" 0

# 4. the arguments
usage() { # <name> <arguments...>
  local name=$1; shift
  GH_ANSWER=x GH_STATUS=0 PATH="$TMP/bin:$PATH" "$BATS" review-template "$@" > "$TMP/out" 2> "$TMP/err"; status=$?
  [ "$status" -eq 2 ] || fail "$name: status $status, wanted 2"
  [ ! -s "$TMP/out" ] || fail "$name: printed something"
  grep -q '^usage: bats review-template' "$TMP/err" || fail "$name: no usage"
  echo "ok   $name (usage, status 2)"
}
usage no-arguments
usage one-argument bats-lang/bats
usage three-arguments bats-lang/bats 428 extra
usage no-slash bats 428
usage two-slashes bats-lang/bats/x 428
usage leading-slash /bats 428
usage trailing-slash bats-lang/ 428
usage space-in-repo "bats lang/bats" 428
usage number-not-digits bats-lang/bats 42a
usage number-too-long bats-lang/bats 1234567890
usage empty-number bats-lang/bats ""
usage check-without-file --check
usage check-two-files --check a b
echo "all review-template tests passed"
