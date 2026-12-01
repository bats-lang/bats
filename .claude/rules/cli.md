---
paths:
  - src/bin/bats.bats
  - src/commands.bats
  - src/lint.bats
  - tests/lint/**
---

# Command line and repository

bats uses `--only <value>` (repeatable) instead of the old Rust bats' `--release` flag and `--only native|wasm`. The entry point rename (`implement main0` → `implement __BATS_main0`) applies to code only. The Rust bats renamed the first occurrence anywhere in the emitted text, including inside a string literal or a comment, which broke the build (`tests/main0-string`).

`BATS_REPOSITORY` names the package repository when `--repository` is not given; the flag wins (`tests/repository-env`). The Rust bats had only the flag.

## bats lint (bats#488, keyword: lint)

`bats lint` checks the package in the current directory, as `bats check` does, and takes no argument and no option (an argument is usage, status 2). More rules will be added, each its own ticket; nothing configures a rule, so every bats package reads the same (owner, 2026-10-23). It is a subcommand written in bats (`src/lint.bats`, run before bats's own arguments are read, as `check-pins` is).

The width rule: a line of more than 100 columns (rustfmt's `max_width` default) is a finding, `file:line: N columns, the width is 100` on stdout with the file as `src/...` from the package root, and the status is 1 after every file is read; no finding prints nothing and has status 0. A column is a byte of the line's text (the newline is not part of it): the rule reads no structure, so a line holding a URL is not an exception, and a last line with no newline is a line. Why: a reviewer cannot read a line the search tool omits for its length (the review of PR 486).

Which files: every `.bats` file below `src/`, to 16 directories deep (a package's modules sit in `src/` and `src/bin/`), in the order of the names (the file package sorts a listing), so the output is the same on every machine. A name that is no `.bats` file is tried as a directory and skipped when it cannot be listed (`src/fixture_shards.txt`). A `src/` that cannot be listed, and a `.bats` file that cannot be read, are status 2.

Tests: `tests/lint/check.sh` (100 columns pass, 101 fail with the exact line, a last line with no newline, several long lines in several files and a subdirectory in order with a `.txt` file not read, a clean package, no `src/`, an argument).
