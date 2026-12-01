---
paths:
  - src/bin/bats.bats
  - src/commands.bats
---

# Command line and repository

bats uses `--only <value>` (repeatable) instead of the old Rust bats' `--release` flag and `--only native|wasm`. The entry point rename (`implement main0` → `implement __BATS_main0`) applies to code only. The Rust bats renamed the first occurrence anywhere in the emitted text, including inside a string literal or a comment, which broke the build (`tests/main0-string`).

`BATS_REPOSITORY` names the package repository when `--repository` is not given; the flag wins (`tests/repository-env`). The Rust bats had only the flag.

`--deny-deprecated` (bats#558, keyword: deprecated) makes each use of a function the package marks `#deprecated` an error (lexer.md); without it nothing changes. The name is Rust's `-D deprecated`, a lint denied. Like `--cold` it is read wherever the project is validated, so `bats build`, `bats run` and `bats test` honor it too; the Rust bats had no deprecation marker.
