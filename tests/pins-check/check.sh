#!/bin/bash
# bats pins-check <base> <head> (bats-lang/bats#427): OK only for a diff that touches pin files alone, whose pins
# are 40 hex digits that exist in their repository's checkout, ahead of the old ones, whose new lock lines move
# forward with the sha256 of the sidecar, and (with --require-contains) whose pins contain a given fix.
# Detail: .claude/rules/pins-check.md. The fixtures plant git repositories with git, as tests/merge-proof does:
# a compiler checkout (c1 < c2 < c3, and a side commit), a package repository (r1 < r2, whose r2 has a second
# version of the package), and an app whose pull request branches are made from its main.
# usage: tests/pins-check/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $*" >&2; echo "--- stdout" >&2; cat "$TMP/out" >&2; echo "--- stderr" >&2; cat "$TMP/err" >&2; exit 1; }

git_in() { local d=$1; shift; git -C "$TMP/$d" -c user.name=t -c user.email=t@example.com "$@"; }
commit_in() { git_in "$1" add -A; git_in "$1" commit -q -m "$2"; git_in "$1" rev-parse HEAD; }

sum() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }

# the compiler checkout: c1 < c2 < c3 on main, and a side commit off c1
mkdir -p "$TMP/compiler"
git -C "$TMP/compiler" init -q -b main
echo 1 > "$TMP/compiler/f"; c1=$(commit_in compiler c1)
echo 2 > "$TMP/compiler/f"; c2=$(commit_in compiler c2)
echo 3 > "$TMP/compiler/f"; c3=$(commit_in compiler c3)
git_in compiler checkout -q -b side "$c1"; echo side > "$TMP/compiler/g"; side=$(commit_in compiler side)
git_in compiler checkout -q main

# the package repository: r1 has pkg 1.0, r2 has pkg 1.0 and 2.0, and the namespaced package
mkdir -p "$TMP/repo/pkg" "$TMP/repo/wasm.bats-packages.dev/bridge"
git -C "$TMP/repo" init -q -b main
sha10=$(sum one); sha20=$(sum two); shab=$(sum bridge)
echo "$sha10  pkg_1.0.bats" > "$TMP/repo/pkg/pkg_1.0.bats.sha256"; r1=$(commit_in repo r1)
echo "$sha20  pkg_2.0.bats" > "$TMP/repo/pkg/pkg_2.0.bats.sha256"
echo "$shab  wasm.bats-packages.dev_bridge_2026.10.1.1.bats" > "$TMP/repo/wasm.bats-packages.dev/bridge/wasm.bats-packages.dev_bridge_2026.10.1.1.bats.sha256"
r2=$(commit_in repo r2)
nothing=0000000000000000000000000000000000000001

# the app: main has the pins at c1 and r1, a lock at pkg 1.0, a relock workflow at r1 and a source file
base_c=$c1; base_r=$r1; base_lock="pkg 1.0 $sha10"
start() {
  rm -rf "$TMP/app"; mkdir -p "$TMP/app/.github/workflows" "$TMP/app/src"
  git -C "$TMP/app" init -q -b main
  echo "$base_c" > "$TMP/app/.github/bats-version"
  echo "$base_r" > "$TMP/app/.github/repository-version"
  echo "$base_lock" > "$TMP/app/bats.lock"
  printf 'jobs:\n  relock:\n    uses: bats-lang/repository-prototype/.github/workflows/relock-pins.yml@%s # repository-prototype main %s\n' "$r1" "${r1:0:7}" > "$TMP/app/.github/workflows/relock.yml"
  echo code > "$TMP/app/src/a.txt"
  commit_in app base > /dev/null
  git_in app checkout -q -b pr
}
set_pins() { echo "$1" > "$TMP/app/.github/bats-version"; echo "$2" > "$TMP/app/.github/repository-version"; }
set_lock() { printf '%s\n' "$@" > "$TMP/app/bats.lock"; }
set_workflow() { # <commit>
  printf 'jobs:\n  relock:\n    uses: bats-lang/repository-prototype/.github/workflows/relock-pins.yml@%s # repository-prototype main %s\n' "$1" "${1:0:7}" > "$TMP/app/.github/workflows/relock.yml"
}
prove() { # [arguments]
  commit_in app change > /dev/null
  (cd "$TMP/app" && "$BATS" pins-check main pr --compiler "$TMP/compiler" --repository "$TMP/repo" "$@") > "$TMP/out" 2> "$TMP/err"
  status=$?
}
expect() { # <name> <status> <text the stdout holds>
  [ "$status" -eq "$2" ] || fail "$1: status $status, wanted $2"
  grep -qF -- "$3" "$TMP/out" || fail "$1: stdout lacks '$3'"
  echo "ok   $1"
}
expect_error() { # <name> <text stderr holds>
  [ "$status" -eq 2 ] || fail "$1: status $status, wanted 2"
  grep -qF -- "$2" "$TMP/err" || fail "$1: stderr lacks '$2'"
  ! grep -q '^OK\|^NOT OK' "$TMP/out" || fail "$1: a verdict was printed"
  echo "ok   $1"
}

# 1. a clean move of every kind of pin
start; set_pins "$c2" "$r2"; set_lock "pkg 2.0 $sha20"; set_workflow "$r2"
prove
expect clean-pin-move 0 "OK: main...pr changes only pins"
for f in .github/bats-version .github/repository-version bats.lock .github/workflows/relock.yml; do
  grep -qx "ok   $f" "$TMP/out" || fail "clean-pin-move: no ok line for $f"
done
[ ! -s "$TMP/err" ] || fail "clean-pin-move: wrote to stderr"

# a move of the lock alone, of the compiler pin alone
start; set_lock "pkg 2.0 $sha20"; echo "$r2" > "$TMP/app/.github/repository-version"
prove; expect lock-only 0 "OK: main...pr"
start; echo "$c3" > "$TMP/app/.github/bats-version"
prove; expect compiler-pin-only 0 "OK: main...pr"

# a namespaced package: its sidecar has the name with the slash as an underscore
start; echo "$r2" > "$TMP/app/.github/repository-version"
set_lock "pkg 1.0 $sha10" "wasm.bats-packages.dev/bridge 2026.10.1.1 $shab"
prove; expect namespaced-package 0 "OK: main...pr"

# 2. a pin that does not exist
start; set_pins "$nothing" "$r1"
prove
expect pin-does-not-exist 1 "NOT OK: .github/bats-version: the pin $nothing is not a commit of $TMP/compiler"
start; set_pins "$c1" "$nothing"
prove; expect repository-pin-does-not-exist 1 "NOT OK: .github/repository-version: the pin $nothing is not a commit of $TMP/repo"
start; set_workflow "$nothing"
prove; expect workflow-pin-does-not-exist 1 "NOT OK: .github/workflows/relock.yml: the pin $nothing is not a commit of $TMP/repo"

# 3. a pin behind
base_c=$c2; start; base_c=$c1
echo "$c1" > "$TMP/app/.github/bats-version"
prove
expect pin-behind 1 "NOT OK: .github/bats-version: the new pin $c1 is behind the old pin $c2"
# a pin on another branch than the old one is not ahead either
base_c=$c2; start; base_c=$c1
echo "$side" > "$TMP/app/.github/bats-version"
prove; expect pin-diverged-from-the-old 0 "note: .github/bats-version: the old pin $c2 is not an ancestor of the new pin $side (the two have diverged)"
grep -qx "OK: main...pr changes only pins" "$TMP/out" || fail "pin-diverged-from-the-old: no OK line"

# 4. a lock line backwards
base_lock="pkg 2.0 $sha20"; start; base_lock="pkg 1.0 $sha10"
set_lock "pkg 1.0 $sha10"
prove
expect lock-line-backwards 1 "NOT OK: bats.lock: pkg 1.0: the version moves backwards"

# 5. a sha256 that differs from the sidecar
start; echo "$r2" > "$TMP/app/.github/repository-version"; set_lock "pkg 2.0 $sha10"
prove; expect sha256-differs-from-sidecar 1 "NOT OK: bats.lock: pkg 2.0: has another sha256 than the sidecar"
start; echo "$r2" > "$TMP/app/.github/repository-version"; set_lock "pkg 3.0 $sha20"
prove; expect version-not-in-repository 1 "NOT OK: bats.lock: pkg 3.0: is not in the package repository"
start; set_lock "pkg 1.0 $sha20"
prove; expect same-version-other-sha256 1 "the version stayed and its sha256 changed"

# 6. an extra file in the diff
start; set_pins "$c2" "$r2"; echo more >> "$TMP/app/src/a.txt"
prove; expect extra-file 1 "NOT OK: the diff: src/a.txt is not a pin file"
start; echo new > "$TMP/app/bats.toml"
prove; expect new-file 1 "NOT OK: the diff: bats.toml is not a pin file"
# the relock's npm and Gradle moves (repository-prototype#826): their files, at the root or in a directory, are pin files; a file of another name is not
start; set_pins "$c2" "$r2"; mkdir -p "$TMP/app/gradle/wrapper" "$TMP/app/web/gradle/wrapper"
for f in package.json pnpm-lock.yaml gradlew gradlew.bat gradle/wrapper/gradle-wrapper.properties gradle/wrapper/gradle-wrapper.jar web/package.json web/gradle/wrapper/gradle-wrapper.properties; do echo moved > "$TMP/app/$f"; done
prove; expect dependency-files 0 "OK: main...pr changes only pins"
start; set_pins "$c2" "$r2"; mkdir -p "$TMP/app/gradle/wrapper"; echo moved > "$TMP/app/gradle/wrapper/other.properties"
prove; expect gradle-other-file 1 "NOT OK: the diff: gradle/wrapper/other.properties is not a pin file"
start; set_pins "$c2" "$r2"; echo moved > "$TMP/app/my-package.json"
prove; expect package-json-suffix 1 "NOT OK: the diff: my-package.json is not a pin file"
start; set_pins "$c2" "$r2"; mkdir -p "$TMP/app/sub"; echo moved > "$TMP/app/sub/gradlew.sh"
prove; expect gradlew-other-name 1 "NOT OK: the diff: sub/gradlew.sh is not a pin file"
# bootstrap/c (bats#703): the C a moved bats.lock regenerates is in the diff with it; without a lock move it is no pin file
start; echo "$r2" > "$TMP/app/.github/repository-version"; set_lock "pkg 2.0 $sha20"; mkdir -p "$TMP/app/bootstrap/c/src"; echo regenerated > "$TMP/app/bootstrap/c/src/a_dats.c"; echo regenerated > "$TMP/app/bootstrap/c/Makefile"
prove; expect bootstrap-with-lock 0 "ok   bootstrap/c: 2 files, the C regenerated from the moved bats.lock; checked by CI's step \"Verify bootstrap/c matches sources\", not here"
grep -qF "OK: main...pr changes only pins" "$TMP/out" || fail "bootstrap-with-lock: no OK line"
start; set_pins "$c2" "$r2"; mkdir -p "$TMP/app/bootstrap/c/src"; echo regenerated > "$TMP/app/bootstrap/c/src/a_dats.c"
prove; expect bootstrap-without-lock 1 "NOT OK: the diff: bootstrap/c/src/a_dats.c is not a pin file"
start; echo "# a comment about the pin" >> "$TMP/app/.github/workflows/relock.yml"
prove; expect workflow-comment-line 0 "OK: main...pr changes only pins"
start; echo "$c2" > "$TMP/app/.github/bats-version"; echo extra >> "$TMP/app/.github/workflows/relock.yml"
prove; expect workflow-line-not-a-pin 1 "NOT OK: .github/workflows/relock.yml: a changed line holds no pin of 40 hex digits: +extra"

# check.yml (bats#604): a library's caller of package-check.yml, whose pin every relock moves, is a workflow file
set_check() { # <commit> [extra line]
  printf 'jobs:\n  check:\n    uses: bats-lang/repository-prototype/.github/workflows/package-check.yml@%s # repository-prototype main %s\n' "$1" "${1:0:7}" > "$TMP/app/.github/workflows/check.yml"
}
start; set_check "$r1"; commit_in app check > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr
set_check "$r2"
prove; expect check-yml-pin-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/check.yml" "$TMP/out" || fail "check-yml-pin-move: no ok line for check.yml"
start; set_check "$r1"; commit_in app check > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr
set_check "$nothing"
prove; expect check-yml-pin-does-not-exist 1 "NOT OK: .github/workflows/check.yml: the pin $nothing is not a commit of $TMP/repo"
start; set_check "$r1"; commit_in app check > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr
echo "    extra: line" >> "$TMP/app/.github/workflows/check.yml"
prove; expect check-yml-line-not-a-pin 1 "NOT OK: .github/workflows/check.yml: a changed line holds no pin of 40 hex digits: +    extra: line"

# deploy.yml and mutation.yml (bats#615): the setup action's pin of a workflow is the only kind of line they may change
for wf in deploy mutation; do
  set_wf() { # <commit> [comment]
    printf 'jobs:\n  build:\n    steps:\n      - name: Set up bats\n        uses: bats-lang/bats/.github/actions/setup@%s # %s\n' "$1" "${2-bats main ${1:0:7}}" > "$TMP/app/.github/workflows/$wf.yml"
  }
  wf_start() { start; set_wf "$c1"; commit_in app "$wf" > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
  wf_start; set_wf "$c2"
  prove; expect "$wf-yml-pin-move" 0 "OK: main...pr changes only pins"
  grep -qx "ok   .github/workflows/$wf.yml" "$TMP/out" || fail "$wf-yml-pin-move: no ok line for $wf.yml"
  # the step form, `- uses:` of a third-party action (quire's deploy.yml line 23, mutation.yml lines 24 and 39), as check.yml accepts it
  set_step() { printf 'jobs:\n  build:\n    steps:\n      - uses: actions/checkout@%s # v7.0.1\n' "$1" > "$TMP/app/.github/workflows/$wf.yml"; }
  start; set_step "$c1"; commit_in app "$wf" > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; set_step "$c2"
  prove; expect "$wf-yml-step-pin-move" 0 "OK: main...pr changes only pins"
  grep -qx "ok   .github/workflows/$wf.yml" "$TMP/out" || fail "$wf-yml-step-pin-move: no ok line for $wf.yml"
  wf_start; set_wf "$nothing"
  prove; expect "$wf-yml-pin-does-not-exist" 1 "NOT OK: .github/workflows/$wf.yml: the pin $nothing is not a commit of $TMP/compiler"
  wf_start; set_wf "$c2"; echo "    extra: line" >> "$TMP/app/.github/workflows/$wf.yml"
  prove; expect "$wf-yml-line-not-a-pin" 1 "NOT OK: .github/workflows/$wf.yml: a changed line holds no pin of 40 hex digits: +    extra: line"
  # the nearest input: a line that holds a pin and is not a uses line (check.yml and relock.yml accept it, these two do not)
  wf_start; set_wf "$c2"; echo "      ref: $c2" >> "$TMP/app/.github/workflows/$wf.yml"
  prove; expect "$wf-yml-other-line-with-a-pin" 1 "a changed line is not a \`uses: <owner>/<repo>/<path>@<40 hex> # <comment>\` line: +      ref: $c2"
  wf_start; printf 'jobs:\n  build:\n    steps:\n      - name: Set up bats\n        uses: bats-lang/bats/.github/actions/setup@%s\n' "$c2" > "$TMP/app/.github/workflows/$wf.yml"
  prove; expect "$wf-yml-uses-without-comment" 1 "a changed line is not a \`uses: <owner>/<repo>/<path>@<40 hex> # <comment>\` line: +        uses:"
  wf_start; printf 'jobs:\n  build:\n    steps:\n      - name: Set up bats\n        uses: bats-lang/bats/.github/actions/setup@%s # bats main\n        run: %s\n' "$c2" "$c2" > "$TMP/app/.github/workflows/$wf.yml"
  prove; expect "$wf-yml-run-with-a-pin" 1 "a changed line is not a \`uses: <owner>/<repo>/<path>@<40 hex> # <comment>\` line: +        run: $c2"
done

# text-lint.yml (bats#614): the pin of text-lint-check.yml and its tools-ref copy, one commit, are the only lines it may change
set_text_lint() { # <uses commit> <tools-ref commit> [comment]
  printf 'name: text-lint\njobs:\n  text-lint:\n    uses: bats-lang/repository-prototype/.github/workflows/text-lint-check.yml@%s # %s\n    with:\n      tools-ref: %s\n' "$1" "${3-repository-prototype main ${1:0:7}}" "$2" > "$TMP/app/.github/workflows/text-lint.yml"
}
text_lint_start() { start; set_text_lint "${1-$r1}" "${2-$r1}"; commit_in app text-lint > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
text_lint_start; set_text_lint "$r2" "$r2"
prove; expect text-lint-pin-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/text-lint.yml" "$TMP/out" || fail "text-lint-pin-move: no ok line for text-lint.yml"
text_lint_start; set_text_lint "$r2" "$r2" "a comment of another spelling"
prove; expect text-lint-pin-move-other-comment 0 "OK: main...pr changes only pins"
text_lint_start "$r1" "$r2"; set_text_lint "$r2" "$r1"
prove; expect text-lint-tools-ref-differs 1 "NOT OK: .github/workflows/text-lint.yml: the tools-ref is not the commit of the text-lint-check.yml pin"
text_lint_start; set_text_lint "$r1" "$r2"
prove; expect text-lint-only-tools-ref-moved 1 "NOT OK: .github/workflows/text-lint.yml: a pin move adds exactly one uses line"
text_lint_start; set_text_lint "$nothing" "$nothing"
prove; expect text-lint-pin-does-not-exist 1 "NOT OK: .github/workflows/text-lint.yml: the pin $nothing is not a commit of $TMP/repo"
text_lint_start; set_text_lint "$r2" "$r2"; echo "    extra: line" >> "$TMP/app/.github/workflows/text-lint.yml"
prove; expect text-lint-extra-line 1 "NOT OK: .github/workflows/text-lint.yml: a changed line is neither the text-lint-check.yml pin nor its tools-ref: +    extra: line"
# the nearest inputs: lines spelled like the two, and the lines relock.yml and check.yml may carry
text_lint_start; set_text_lint "$r2" "$r2"; echo "# a comment about the pin" >> "$TMP/app/.github/workflows/text-lint.yml"
prove; expect text-lint-comment-line 1 "a changed line is neither the text-lint-check.yml pin nor its tools-ref: +# a comment about the pin"
text_lint_start; set_text_lint "$r2" "$r2"
printf '    uses: bats-lang/repository-prototype/.github/workflows/package-check.yml@%s # repository-prototype main %s\n' "$r2" "${r2:0:7}" >> "$TMP/app/.github/workflows/text-lint.yml"
prove; expect text-lint-other-workflow-pin 1 "a changed line is neither the text-lint-check.yml pin nor its tools-ref: +    uses: bats-lang/repository-prototype/.github/workflows/package-check.yml@"
text_lint_start; set_text_lint "$r2" "$r2"
echo "      other-ref: $r2" >> "$TMP/app/.github/workflows/text-lint.yml"
prove; expect text-lint-other-input-with-a-pin 1 "a changed line is neither the text-lint-check.yml pin nor its tools-ref: +      other-ref: $r2"
text_lint_start; printf 'name: text-lint\njobs:\n  text-lint:\n    uses: bats-lang/repository-prototype/.github/workflows/text-lint-check.yml@%s\n    with:\n      tools-ref: %s\n' "$r2" "$r2" > "$TMP/app/.github/workflows/text-lint.yml"
prove; expect text-lint-uses-without-comment 1 "a changed line is neither the text-lint-check.yml pin nor its tools-ref: +    uses:"
text_lint_start; printf 'name: text-lint\njobs:\n  text-lint:\n    uses: bats-lang/repository-prototype/.github/workflows/text-lint-check.yml@%s # repository-prototype main %s\n    with:\n      tools-ref: %s # same\n' "$r2" "${r2:0:7}" "$r2" > "$TMP/app/.github/workflows/text-lint.yml"
prove; expect text-lint-tools-ref-with-comment 1 "a changed line is neither the text-lint-check.yml pin nor its tools-ref: +      tools-ref: $r2 # same"
text_lint_start; git_in app rm -q .github/workflows/text-lint.yml
prove; expect text-lint-deleted 1 "NOT OK: .github/workflows/text-lint.yml: a pin move adds exactly one uses line"

# canonical-files.yml (bats#649): the same caller form as text-lint.yml, with the pin of canonical-files-check.yml
set_canonical() { # <uses commit> <tools-ref commit>
  printf 'name: canonical-files\njobs:\n  canonical-files:\n    uses: bats-lang/repository-prototype/.github/workflows/canonical-files-check.yml@%s # repository-prototype main %s\n    with:\n      tools-ref: %s\n' "$1" "${1:0:7}" "$2" > "$TMP/app/.github/workflows/canonical-files.yml"
}
canonical_start() { start; set_canonical "$r1" "$r1"; commit_in app canonical-files > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
canonical_start; set_canonical "$r2" "$r2"
prove; expect canonical-files-pin-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/canonical-files.yml" "$TMP/out" || fail "canonical-files-pin-move: no ok line for canonical-files.yml"
canonical_start; set_canonical "$r2" "$r2"; echo "      extra: step" >> "$TMP/app/.github/workflows/canonical-files.yml"
prove; expect canonical-files-extra-line 1 "NOT OK: .github/workflows/canonical-files.yml: a changed line is neither the canonical-files-check.yml pin nor its tools-ref: +      extra: step"
canonical_start; set_canonical "$r1" "$r2"
prove; expect canonical-files-only-tools-ref-moved 1 "NOT OK: .github/workflows/canonical-files.yml: a pin move adds exactly one uses line of canonical-files-check.yml"
canonical_start; set_canonical "$r2" "$r2"; sed -i 's/^name: canonical-files/name: canonical-files-x/' "$TMP/app/.github/workflows/canonical-files.yml"
prove; expect canonical-files-name-changed 1 "a changed line is neither the canonical-files-check.yml pin nor its tools-ref: +name: canonical-files-x"
canonical_start; set_canonical "$r2" "$r2"
printf '    uses: bats-lang/repository-prototype/.github/workflows/text-lint-check.yml@%s # repository-prototype main %s\n' "$r2" "${r2:0:7}" >> "$TMP/app/.github/workflows/canonical-files.yml"
prove; expect canonical-files-other-workflow-pin 1 "a changed line is neither the canonical-files-check.yml pin nor its tools-ref: +    uses: bats-lang/repository-prototype/.github/workflows/text-lint-check.yml@"

# any other caller workflow (bats#743): a tools-ref line that moves to the commit of the uses pin it follows is a pin move, in every workflow file, named in no list
for caller in canonical-files-recheck made-up-caller; do
  set_caller() { # <uses commit> <tools-ref commit>
    printf 'name: %s\njobs:\n  caller:\n    uses: bats-lang/repository-prototype/.github/workflows/%s-check.yml@%s # repository-prototype main %s\n    with:\n      tools-ref: %s\n' "$caller" "$caller" "$1" "${1:0:7}" "$2" > "$TMP/app/.github/workflows/$caller.yml"
  }
  caller_start() { start; set_caller "$r1" "$r1"; commit_in app "$caller" > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
  caller_start; set_caller "$r2" "$r2"
  prove; expect "$caller-pin-move" 0 "OK: main...pr changes only pins"
  grep -qx "ok   .github/workflows/$caller.yml" "$TMP/out" || fail "$caller-pin-move: no ok line for $caller.yml"
  caller_start; set_caller "$r2" "$nothing"
  prove; expect "$caller-tools-ref-differs" 1 "NOT OK: .github/workflows/*.yml: the tools-ref is not the commit of the pin of the uses line before it: +      tools-ref: $nothing"
  caller_start; set_caller "$r1" "$r2"
  prove; expect "$caller-only-tools-ref-moved" 1 "NOT OK: .github/workflows/*.yml: the tools-ref is not the commit of the pin of the uses line before it: +      tools-ref: $r2"
  # the nearest refusals: the tools-ref line deleted outright, and one tools-ref line become two (the lines added and removed are counted as text-lint.yml's are)
  caller_start; set_caller "$r2" "$r2"; sed -i '/tools-ref:/d' "$TMP/app/.github/workflows/$caller.yml"
  prove; expect "$caller-tools-ref-deleted" 1 "NOT OK: .github/workflows/*.yml: a tools-ref line is added or removed without its pair: 0 added, 1 removed"
  caller_start; set_caller "$r2" "$r2"; echo "      tools-ref: $r2" >> "$TMP/app/.github/workflows/$caller.yml"
  prove; expect "$caller-two-tools-ref" 1 "NOT OK: .github/workflows/*.yml: a tools-ref line is added or removed without its pair: 2 added, 1 removed"
done

# the same count in a workflow with a rule of its own (relock.yml, the caller of workflow_file): a tools-ref moves with its pin, is not deleted, is not repeated
set_relock_tools() { # <uses commit> <tools-ref commit> [extra line]
  printf 'jobs:\n  relock:\n    uses: bats-lang/repository-prototype/.github/workflows/relock-pins.yml@%s # repository-prototype main %s\n    with:\n      tools-ref: %s\n%s' "$1" "${1:0:7}" "$2" "${3-}" > "$TMP/app/.github/workflows/relock.yml"
}
relock_tools_start() { start; set_relock_tools "$r1" "$r1"; commit_in app relock-tools > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
relock_tools_start; set_relock_tools "$r2" "$r2"
prove; expect relock-yml-tools-ref-pair-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/relock.yml" "$TMP/out" || fail "relock-yml-tools-ref-pair-move: no ok line for relock.yml"
relock_tools_start; set_relock_tools "$r2" "$r2"; sed -i '/tools-ref:/d' "$TMP/app/.github/workflows/relock.yml"
prove; expect relock-yml-tools-ref-deleted 1 "NOT OK: .github/workflows/relock.yml: a tools-ref line is added or removed without its pair: 0 added, 1 removed"
relock_tools_start; set_relock_tools "$r2" "$r2" "      tools-ref: $r2
"
prove; expect relock-yml-two-tools-ref 1 "NOT OK: .github/workflows/relock.yml: a tools-ref line is added or removed without its pair: 2 added, 1 removed"

# a pin file that is not a pin, or holds more than one line, or is deleted
start; echo "main" > "$TMP/app/.github/bats-version"
prove; expect pin-not-hex 1 "NOT OK: .github/bats-version: the new line is not a pin of 40 hex digits"
start; echo "${c2:0:39}" > "$TMP/app/.github/bats-version"
prove; expect pin-39-digits 1 "the new line is not a pin of 40 hex digits"
start; echo "$c2" | tr a-f A-F > "$TMP/app/.github/bats-version"
prove; expect pin-uppercase 1 "NOT OK: .github/bats-version:"
start; printf '%s\n%s\n' "$c2" "$c3" > "$TMP/app/.github/bats-version"
prove; expect pin-two-lines 1 "the file does not end up holding exactly one line"
start; rm "$TMP/app/.github/bats-version"
prove; expect pin-deleted 1 "the file does not end up holding exactly one line"
start; rm "$TMP/app/.github/repository-version"
prove; expect repository-pin-deleted 1 "NOT OK: .github/repository-version:"

# nothing changed
start
git_in app commit -q --allow-empty -m empty
(cd "$TMP/app" && "$BATS" pins-check main pr --compiler "$TMP/compiler" --repository "$TMP/repo") > "$TMP/out" 2> "$TMP/err"; status=$?
expect no-change 1 "NOT OK: the diff: no file changed"

# 7. --require-contains: a pin that lacks a fix fails only when the fix is named
start; echo "$c2" > "$TMP/app/.github/bats-version"
prove --require-contains "$c3"
expect pin-lacks-required-fix 1 "NOT OK: .github/bats-version: the pin $c2 does not contain the required commit $c3"
start; echo "$c3" > "$TMP/app/.github/bats-version"
prove --require-contains "$c3"; expect pin-has-required-fix 0 "OK: main...pr"
start; echo "$c2" > "$TMP/app/.github/bats-version"
prove --require-contains "$c2"; expect pin-is-the-required-fix 0 "OK: main...pr"
start; echo "$c2" > "$TMP/app/.github/bats-version"
prove; expect pin-without-the-fix-named 0 "OK: main...pr"
start; echo "$r2" > "$TMP/app/.github/repository-version"
prove --require-contains "$c3"
expect required-fix-in-no-moved-pin 1 "NOT OK: --require-contains: no moved pin is in a checkout that has the required commit"
start; set_workflow "$r2"
prove --require-contains "$r2"; expect workflow-pin-has-required-fix 0 "OK: main...pr"
start; set_workflow "$r1"; echo "$r2" > "$TMP/app/.github/repository-version"
prove --require-contains "$r2"; expect repository-pin-has-required-fix 0 "OK: main...pr"

# bats#711: a pin file that equals a pin-audit template with its holes filled passes, whatever lines changed, by the audit of the
# --repository checkout (tools/pin-audit/dist/debug/pin_audit --check, run on the head's file); the fixture's audit is a stand-in that
# says "1 passed by a template" for a file whose trigger is `pull_request:` and which holds no line EXTRA
mkdir -p "$TMP/repo/tools/pin-audit/dist/debug"
cat > "$TMP/repo/tools/pin-audit/dist/debug/pin_audit" <<'STANDIN'
#!/bin/sh
[ "$1" = --check ] || exit 2
f="$3/$(head -n 1 "$4")"
if grep -q '^  pull_request:$' "$f" && ! grep -q EXTRA "$f"; then
  echo "== canonical-files $2: 1 changed workflow or issue-template files: 0 passed by an allowlisted hash, 1 passed by a template, 0 not canonical, 0 over the bound, 0 unreadable"
  exit 0
fi
echo "::error title=pin audit::$2: not canonical"
exit 1
STANDIN
chmod +x "$TMP/repo/tools/pin-audit/dist/debug/pin_audit"
set_text_lint_form() { # <trigger> <comment lines> (the pins stay at r1)
  printf '%bname: text-lint\n\non:\n  %s:\n    types: [opened]\n\njobs:\n  text-lint:\n    uses: bats-lang/repository-prototype/.github/workflows/text-lint-check.yml@%s # repository-prototype main %s\n    with:\n      tools-ref: %s\n' "$2" "$1" "$r1" "${r1:0:7}" "$r1" > "$TMP/app/.github/workflows/text-lint.yml"
}
pins_check_template_start() { start; set_text_lint_form pull_request_target ""; commit_in app text-lint > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
pins_check_template_start; set_text_lint_form pull_request "# It runs on pull_request.\n"
prove; expect pins-check-template-text-lint-rewritten 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/text-lint.yml" "$TMP/out" || fail "pins-check-template-text-lint-rewritten: no ok line for text-lint.yml"
pins_check_template_start; set_text_lint_form pull_request "# It runs on pull_request.\n# EXTRA\n"
prove; expect pins-check-template-extra-edited-line 1 "NOT OK: .github/workflows/text-lint.yml: a changed line is neither the text-lint-check.yml pin nor its tools-ref: +# EXTRA"
pins_check_template_start; set_text_lint_form pull_request_target "# It still runs on pull_request_target.\n"
prove; expect pins-check-template-not-a-template 1 "NOT OK: .github/workflows/text-lint.yml: a changed line is neither the text-lint-check.yml pin nor its tools-ref: +# It still runs on pull_request_target."
# bats#743, the shapes of rp's relock of 2026-12-09 (xml-tree#82 and the other eleven libraries, quire#1378, repository-prototype#983): the relock writes a
# file from the template of the commit it pins and then moves the pins, so a file that is that template (with the head's holes) passes in every
# workflow file, whatever its changed lines, and a line that is not the template's is still refused
# (1) text-lint.yml: the header comment of the template moved and the two pins with it
pins_check_template_start; set_text_lint_form pull_request "# A fork's pull request has a read-only token there.\n"
sed -i "s/$r1/$r2/g" "$TMP/app/.github/workflows/text-lint.yml"; echo "$r2" > "$TMP/app/.github/repository-version"
prove; expect relock-text-lint-comment-and-pins-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/text-lint.yml" "$TMP/out" || fail "relock-text-lint-comment-and-pins-move: no ok line for text-lint.yml"
# (2) a caller no list names (quire's canonical-files-recheck.yml, a file with a tools-ref): the template's text, the name of the workflow changed
set_recheck_form() { # <name> <trigger> <pin> [extra line]
  printf 'name: %s\n\non:\n  %s:\n\njobs:\n  recheck:\n    uses: bats-lang/repository-prototype/.github/workflows/canonical-files-recheck.yml@%s # repository-prototype main %s\n    with:\n      tools-ref: %s\n%s' "$1" "$2" "$3" "${3:0:7}" "$3" "${4-}" > "$TMP/app/.github/workflows/canonical-files-recheck.yml"
}
recheck_start() { start; set_recheck_form recheck pull_request_target "$r1"; commit_in app recheck > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
recheck_start; set_recheck_form canonical-files-recheck pull_request "$r2"; echo "$r2" > "$TMP/app/.github/repository-version"
prove; expect relock-recheck-template 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/canonical-files-recheck.yml" "$TMP/out" || fail "relock-recheck-template: no ok line for canonical-files-recheck.yml"
# the control: the same file with a line the template has not
recheck_start; set_recheck_form canonical-files-recheck pull_request "$r2" "    extra: EXTRA
"
prove; expect relock-recheck-template-extra-line 1 "NOT OK: .github/workflows/*.yml: a changed line holds no pin of 40 hex digits: +    extra: EXTRA"
# the control: a template whose pin is not a commit of the package repository is refused whatever else is right
recheck_start; set_recheck_form canonical-files-recheck pull_request "$nothing"
prove; expect relock-recheck-template-pin-does-not-exist 1 "the pin $nothing is not a commit of $TMP/repo"
# a file that is the relock's template is the relock's output whatever its tools-ref lines: the count is not asked of it, and is asked of a file that is not one
recheck_start; set_recheck_form canonical-files-recheck pull_request "$r2"; sed -i '/tools-ref:/d' "$TMP/app/.github/workflows/canonical-files-recheck.yml"
prove; expect relock-recheck-template-without-tools-ref 0 "OK: main...pr changes only pins"
recheck_start; set_recheck_form recheck pull_request_target "$r2"; sed -i '/tools-ref:/d' "$TMP/app/.github/workflows/canonical-files-recheck.yml"
prove; expect relock-recheck-not-a-template-without-tools-ref 1 "NOT OK: .github/workflows/*.yml: a tools-ref line is added or removed without its pair: 0 added, 1 removed"
# (3) the audit's checkout is not at the commit of the head's repository-version: a refusal says so (a file the relock wrote from that commit's
# template is judged by another text, which refuses the twelve libraries of bats#745 when the checkout is at an older commit than the pin): the checkout
# is a commit after the pin (r2) that has a template the pin has not
mkdir -p "$TMP/repo/tools/pin-audit/templates"; echo template > "$TMP/repo/tools/pin-audit/templates/t.yml"
git -C "$TMP/repo" -c user.name=t -c user.email=t@example.com add tools/pin-audit/templates/t.yml
git -C "$TMP/repo" -c user.name=t -c user.email=t@example.com commit -q -m templates
pins_check_template_start; set_text_lint_form pull_request_target "# It still runs on pull_request_target.\n"; echo "$r2" > "$TMP/app/.github/repository-version"
prove; expect pins-check-template-of-another-commit 1 "NOT OK: .github/workflows/text-lint.yml: a changed line is neither the text-lint-check.yml pin nor its tools-ref: +# It still runs on pull_request_target."
grep -qF "note: .github/workflows/text-lint.yml: the templates of the package repository checkout (tools/pin-audit/templates) are not those of the commit of .github/repository-version" "$TMP/out" || fail "pins-check-template-of-another-commit: no note that the templates are of another commit"
recheck_start; set_recheck_form canonical-files-recheck pull_request "$r2" "    extra: EXTRA
"; echo "$r2" > "$TMP/app/.github/repository-version"
prove; expect pins-check-template-of-another-commit-directory 1 "NOT OK: .github/workflows/*.yml: a changed line holds no pin of 40 hex digits: +    extra: EXTRA"
grep -qF "note: .github/workflows/canonical-files-recheck.yml: the templates of the package repository checkout" "$TMP/out" || fail "pins-check-template-of-another-commit-directory: no note that the templates are of another commit"
# a pin that is no commit of the checkout cannot be compared with its templates: the refusal says the templates are not shown to be the pin's (no guess that they are)
recheck_start; set_recheck_form canonical-files-recheck pull_request "$r2" "    extra: EXTRA
"; echo "$nothing" > "$TMP/app/.github/repository-version"
prove; expect pins-check-template-of-an-unknown-commit 1 "NOT OK: .github/workflows/*.yml: a changed line holds no pin of 40 hex digits: +    extra: EXTRA"
grep -qF "note: .github/workflows/canonical-files-recheck.yml: the templates of the package repository checkout (tools/pin-audit/templates) are not those of the commit of .github/repository-version" "$TMP/out" || fail "pins-check-template-of-an-unknown-commit: no note that the templates are not shown to be the pin's"
pins_check_template_start; set_text_lint_form pull_request "# It runs on pull_request.\n"
rm "$TMP/repo/tools/pin-audit/dist/debug/pin_audit"
prove; expect pins-check-template-audit-not-built 1 "a changed line is neither the text-lint-check.yml pin nor its tools-ref: +# It runs on pull_request."
grep -qF "note: .github/workflows/text-lint.yml: the audit is not built in the package repository (tools/pin-audit/dist/debug/pin_audit)" "$TMP/out" || fail "pins-check-template-audit-not-built: no note that the audit is not built"

# the arguments
# a pin is in any workflow that holds a pin line, not in a fixed list of ten (bats#710): quire's sync-identity.yml (its setup pin), and rp#725's
# relock-pins.yml (one line, a third-party action: the commit and the tag move, the rest of the line stays)
generic_start() { # <file> <writer function>: the file at its old form on main, the head to be written by the caller
  start; "$2" "$c1"; commit_in app "$1" > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr
}
set_sync_identity() { printf 'name: sync-identity\njobs:\n  sync:\n    steps:\n      - name: Set up bats\n        uses: bats-lang/bats/.github/actions/setup@%s # bats main %s\n      - run: echo sync\n' "$1" "${1:0:7}" > "$TMP/app/.github/workflows/sync-identity.yml"; }
generic_start sync-identity set_sync_identity; set_sync_identity "$c2"
prove; expect sync-identity-setup-pin-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/sync-identity.yml" "$TMP/out" || fail "sync-identity-setup-pin-move: no ok line for sync-identity.yml"
generic_start sync-identity set_sync_identity; set_sync_identity "$c2"; echo "      - run: echo more" >> "$TMP/app/.github/workflows/sync-identity.yml"
prove; expect sync-identity-extra-line 1 "a changed line holds no pin of 40 hex digits: +      - run: echo more"
generic_start sync-identity set_sync_identity; set_sync_identity "$nothing"
prove; expect sync-identity-pin-does-not-exist 1 "the pin $nothing is not a commit of $TMP/compiler"
set_relock_pins() { printf 'jobs:\n  repin:\n    steps:\n      - name: Set up Java for the Gradle wrapper\n        if: hashFiles(inputs.gradle-java-version-file) != '"''"'\n        uses: actions/setup-java@%s # %s\n        with:\n          distribution: temurin\n' "$1" "${2-v6.2.0}" > "$TMP/app/.github/workflows/relock-pins.yml"; }
generic_start relock-pins set_relock_pins; set_relock_pins "$c2" v6.3.0
prove; expect third-party-action-pin-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/relock-pins.yml" "$TMP/out" || fail "third-party-action-pin-move: no ok line for relock-pins.yml"
generic_start relock-pins set_relock_pins; set_relock_pins "$c2" v6.3.0; echo "          java-version: 99" >> "$TMP/app/.github/workflows/relock-pins.yml"
prove; expect third-party-action-pin-move-extra-line 1 "a changed line holds no pin of 40 hex digits: +          java-version: 99"
generic_start relock-pins set_relock_pins; printf 'jobs:\n  repin:\n    steps:\n      - name: Set up Java for the Gradle wrapper\n        if: hashFiles(inputs.gradle-java-version-file) != '"''"'\n        uses: evil/setup-java@%s # v6.3.0\n        with:\n          distribution: temurin\n' "$c2" > "$TMP/app/.github/workflows/relock-pins.yml"
prove; expect third-party-action-swapped 1 "the line is not the removed line with another commit and tag: +        uses: evil/setup-java@$c2 # v6.3.0"

# a `run:` line that installs a tool from a git commit (bats#795, quire#1447's plan-gate.yml in the comment-stripped form of quire#728, which is no
# template): the commit moves and nothing else of the line, and the removed and the added line pair. Each change of the rest of the line is refused.
set_plan_gate() { # <commit> [owner] [job]
  printf 'name: plan-gate\njobs:\n  check-ready:\n    steps:\n      - name: Recheck\n        run: pipx run --spec "git+https://github.com/%s/pitboss@%s" pitboss recheck-ready bats-lang/quire "$PULL" --job %s\n' "${2-dev-skill-up}" "$1" "${3-check-ready}" > "$TMP/app/.github/workflows/plan-gate.yml"
}
generic_start plan-gate set_plan_gate; set_plan_gate "$c2"
prove; expect run-line-git-pin-move 0 "OK: main...pr changes only pins"
grep -qx "ok   .github/workflows/plan-gate.yml" "$TMP/out" || fail "run-line-git-pin-move: no ok line for plan-gate.yml"
generic_start plan-gate set_plan_gate; set_plan_gate "$c2" dev-skill-up other-job
prove; expect run-line-git-pin-move-and-job 1 "a changed line is not the removed line with another commit: +        run: pipx run --spec \"git+https://github.com/dev-skill-up/pitboss@$c2\" pitboss recheck-ready bats-lang/quire \"\$PULL\" --job other-job"
generic_start plan-gate set_plan_gate; set_plan_gate "$c2" evil
prove; expect run-line-git-pin-move-and-owner 1 "a changed line is not the removed line with another commit: +        run: pipx run --spec \"git+https://github.com/evil/pitboss@$c2\""
generic_start plan-gate set_plan_gate; set_plan_gate "$c2"; echo "        run: pipx run --spec \"git+https://github.com/dev-skill-up/pitboss@$c2\" pitboss more" >> "$TMP/app/.github/workflows/plan-gate.yml"
prove; expect run-line-git-pin-added 1 "a changed line is not the removed line with another commit: +        run: pipx run --spec \"git+https://github.com/dev-skill-up/pitboss@$c2\" pitboss more"
generic_start plan-gate set_plan_gate; printf 'name: plan-gate\n' > "$TMP/app/.github/workflows/plan-gate.yml"
prove; expect run-line-git-pin-removed 1 "a changed line is not the added line with another commit: -        run: pipx run --spec \"git+https://github.com/dev-skill-up/pitboss@$c1\""

# tools/android-sdk-pins/ (bats#710, pwa#338): the pin file of the android SDK and the package.xml it names, whose revision is the only part that moves
android_sum() { printf '%s' "$1" | sha256sum | cut -c1-40; }
set_android() { # <revision number> [extra line of pins.txt]
  mkdir -p "$TMP/app/tools/android-sdk-pins"
  printf '# the android SDK pins\n# Moving a pin: .claude/rules/android-smoke.md\nplatform-tools https://dl.google.com/android/repository/platform-tools_r37.0.%s-linux.zip %s . platform-tools\nplatforms-android-34 https://dl.google.com/android/repository/platform-34-ext7_r03.zip %s platforms platforms/android-34\nemulator https://dl.google.com/android/repository/emulator-linux_x64-%s.zip %s . emulator\n%s' \
    "$1" "$(android_sum "pt$1")" "$(android_sum fixed)" "$1" "$(android_sum "em$1")" "${2-}" > "$TMP/app/tools/android-sdk-pins/pins.txt"
  for pkg in emulator platform-tools; do
    printf 'This is the license\n\n\nJanuary 16, 2019</license><localPackage path="%s" obsolete="false"><type-details/><revision><major>37</major><minor>0</minor><micro>%s</micro></revision><display-name>%s</display-name></localPackage></ns2:repository>' "$pkg" "$1" "$pkg" > "$TMP/app/tools/android-sdk-pins/$pkg.xml"
  done
}
android_start() { start; set_android 1; commit_in app android > /dev/null; git_in app checkout -q -B main; git_in app checkout -q -B pr; }
android_start; set_android 3
prove; expect android-sdk-pins-move 0 "OK: main...pr changes only pins"
for f in pins.txt emulator.xml platform-tools.xml; do grep -qx "ok   tools/android-sdk-pins/$f" "$TMP/out" || fail "android-sdk-pins-move: no ok line for $f"; done
android_start; set_android 3 "platform-tools2 https://dl.google.com/android/repository/x.zip $(android_sum x) . x
"
prove; expect android-sdk-pins-new-name 1 "a changed line is not the removed line with another url and sha1: +platform-tools2"
android_start; set_android 3; sed -i 's#https://dl.google.com/android/repository/emulator#https://example.com/android/repository/emulator#' "$TMP/app/tools/android-sdk-pins/pins.txt"
prove; expect android-sdk-pins-other-host 1 "a changed line is not the removed line with another url and sha1: +emulator https://example.com"
android_start; set_android 3; sed -i 's#^This is the license#This is another license#' "$TMP/app/tools/android-sdk-pins/emulator.xml"
prove; expect android-sdk-pins-xml-license-edited 1 "tools/android-sdk-pins/emulator.xml: a changed line is not the removed line with another revision: +This is another license"
android_start; set_android 3; sed -i 's#<major>37</major>#<major>abc</major>#' "$TMP/app/tools/android-sdk-pins/emulator.xml"
prove; expect android-sdk-pins-xml-text-in-revision 1 "tools/android-sdk-pins/emulator.xml: a changed line is not the removed line with another revision: +January 16, 2019</license>"
android_start; set_android 3; echo extra > "$TMP/app/tools/android-sdk-pins/other.txt"
prove; expect android-sdk-pins-other-file 1 "NOT OK: the diff: tools/android-sdk-pins/other.txt is not a pin file"

start; set_pins "$c2" "$r2"
commit_in app change > /dev/null
run() { (cd "$TMP/app" && "$BATS" pins-check "$@") > "$TMP/out" 2> "$TMP/err"; status=$?; }
run main pr --repository "$TMP/repo"
expect_error missing-compiler "--compiler <dir>"
run main pr --compiler "$TMP/compiler"
expect_error missing-repository "--repository <dir>"
run main
expect_error one-revision "usage: bats pins-check"
run main pr --require-contains abc --compiler "$TMP/compiler" --repository "$TMP/repo"
expect_error require-not-40-hex "usage: bats pins-check"
run main pr --compiler "$TMP/compiler" --compiler "$TMP/compiler" --repository "$TMP/repo"
expect_error flag-twice "usage: bats pins-check"
run main pr --nonsense x
expect_error unknown-flag "usage: bats pins-check"
run -x pr
expect_error revision-starts-with-dash "usage: bats pins-check"
run main nosuchbranch --compiler "$TMP/compiler" --repository "$TMP/repo"
expect_error unknown-revision "git did not answer"
(cd "$TMP/app" && env -u BATS_REPOSITORY "$BATS" pins-check main pr --compiler "$TMP/compiler") > "$TMP/out" 2> "$TMP/err"; status=$?
expect_error no-repository-in-environment "--repository <dir>"
(cd "$TMP/app" && BATS_REPOSITORY="$TMP/repo" "$BATS" pins-check main pr --compiler "$TMP/compiler") > "$TMP/out" 2> "$TMP/err"; status=$?
expect repository-from-environment 0 "OK: main...pr"

echo "pins-check: ok"
