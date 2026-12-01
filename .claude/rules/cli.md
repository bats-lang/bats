---
paths:
  - src/bin/bats.bats
  - src/commands.bats
---

# Command line and repository

bats uses `--only <value>` (repeatable) instead of the old Rust bats' `--release` flag and `--only native|wasm`. The entry point rename (`implement main0` → `implement __BATS_main0`) applies to code only. The Rust bats renamed the first occurrence anywhere in the emitted text, including inside a string literal or a comment, which broke the build (`tests/main0-string`).

`BATS_REPOSITORY` names the package repository when `--repository` is not given; the flag wins (`tests/repository-env`). The Rust bats had only the flag.

**The command line is read up to 4095 bytes; a line of 4096 or more is refused (bats-lang/bats#670; keyword: command-line-bound, `bats_main`, `tests/command-line-bound`).** `args_read` fills the buffer when the line is not shorter, so a full buffer may be a cut line. `bats_main` read it, parsed the cut line, and for a command it did not know (quire's 106 `--only <member>` pairs to `bats fixtures`, before #659) printed the usage line and exited 0, so a caller read it as success. It now says "the command line is 4096 bytes or longer, the most bats reads" and exits 2 (as `bats affected`'s reader does). The bound is not raised; `bats fixtures` reads 65536 (`fixtures-line-limit`). The test runs 110 pairs (4180 bytes, the 106 of the ticket plus the words of its `fixtures` line) through `bats check` and needs a non-zero status and the bound named.
