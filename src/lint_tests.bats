(* lint_tests -- the tests of bats lint (bats-lang/bats#488; keyword: lint tests) *)

#include "share/atspre_staload.hats"

staload "lint.sats"

(* ------------------------------------------------------------------ *)
(* Each plants a package in build/lint-tests, checks status and findings (keyword: lint tests) *)

$UNITTEST.run begin

(* A line of exactly the width passes: status 0, nothing printed *)
fn test_lint_hundred_columns (): bool =
  lint_plant("build/lint-tests/hundred/src", "lib.bats", "5 100 5", true)
  && lint_fixture("build/lint-tests/hundred", "") = 0

(* A line of one column more fails: status 1, the file and the line named *)
fn test_lint_hundred_and_one_columns (): bool =
  lint_plant("build/lint-tests/over/src", "lib.bats", "5 5 101 5", true)
  && lint_fixture("build/lint-tests/over", "src/lib.bats:3: 101 columns, the width is 100\n") = 1

(* A last line with no newline is a line *)
fn test_lint_last_line_without_newline (): bool =
  lint_plant("build/lint-tests/last/src", "lib.bats", "5 130", false)
  && lint_fixture("build/lint-tests/last", "src/lib.bats:2: 130 columns, the width is 100\n") = 1

(* Long lines of several files and src/bin, by file then by line; .txt is not read *)
fn test_lint_several_files (): bool =
  lint_plant("build/lint-tests/several/src", "lib.bats", "101 5 250 100 102", true)
  && lint_plant("build/lint-tests/several/src", "a.bats", "5 999", true)
  && lint_plant("build/lint-tests/several/src/bin", "main.bats", "5 5 5 101", true)
  && lint_plant("build/lint-tests/several/src", "notes.txt", "500", true)
  && lint_fixture("build/lint-tests/several", "src/a.bats:2: 999 columns, the width is 100\n\
src/bin/main.bats:4: 101 columns, the width is 100\n\
src/lib.bats:1: 101 columns, the width is 100\n\
src/lib.bats:3: 250 columns, the width is 100\n\
src/lib.bats:5: 102 columns, the width is 100\n") = 1

(* A package of several files and no long line: status 0, nothing printed *)
fn test_lint_clean_package (): bool =
  lint_plant("build/lint-tests/clean/src", "lib.bats", "5", true)
  && lint_plant("build/lint-tests/clean/src/bin", "main.bats", "100", true)
  && lint_fixture("build/lint-tests/clean", "") = 0

(* No src/ is not a package: status 2 *)
fn test_lint_no_src (): bool = lint_fixture("build/lint-tests/none", "") = 2

end
