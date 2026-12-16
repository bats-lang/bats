---
paths:
  - src/bin/bats.bats
  - src/commands.bats
---

# Command line and repository

bats uses `--only <value>` (repeatable) instead of the old Rust bats' `--release` flag and `--only native|wasm`. The entry point rename (`implement main0` → `implement __BATS_main0`) applies to code only. The Rust bats renamed the first occurrence anywhere in the emitted text, including inside a string literal or a comment, which broke the build (`tests/main0-string`).

`BATS_REPOSITORY` names the package repository when `--repository` is not given; the flag wins (`tests/repository-env`). The Rust bats had only the flag.

`--deny-deprecated` (bats#558, keyword: deprecated) makes each use of a function the package marks `#deprecated` an error (lexer.md); without it nothing changes. The name is Rust's `-D deprecated`, a lint denied. Like `--cold` it is read wherever the project is validated, so `bats build`, `bats run` and `bats test` honor it too; the Rust bats had no deprecation marker.

`bats mutate [--list] [--inplace] [--known <file>] [--only <lemma>]... [--repository <dir>] <module.bats>...` (keyword: mutate, bats#663, `src/mutate.bats`) is quire's `tests/static/mutation_check.py` (quire#594) in bats: each lemma's statement gets its false variants (the operators `probe 1==2`, `guard==`, `bound+1`, `bound>=`/`bound<=`, `arg<i>+1`, `arg<i>:bcons`, `arg<i>:fresh`, `part<i>`), each copied after the lemma as a private `_mutant_<n>_<name>` beside a control copy of the true statement, and `bats check` (this binary, in the current directory) must reject each variant and accept each control. Its lines and exit status are the script's: an ACCEPTED mutant the `--known` file (`file | lemma | operator | reason`, `*` for every operator) does not explain, a BROKEN one or a failed control (HARNESS) exit 1, a usage error 2; `--inplace` changes a recursive `#pub` lemma where it stands, one check per mutant. The check's output goes to `.bats-mutate.log` in the current directory, not `build/` (a check can remove and remake `build/` while it runs), removed with `rm -f` when the module is done (the file package has no unlink), and the module is written back as it was. Not ported: `--diff`, `--shard`, `--member`, `--report`, `--ats-home` and the memo (the solver build is the `~/.bats/ats2` the check uses). `--list` was compared with the script on 171 modules of quire and the library packages (identical), and a run on gestures' `src/classify.bats` and `src/pointer.bats` with its known file printed the script's lines. `tests/mutate`: the vacuous lemma's accepted mutants exit 1, its known file exits 0, the module comes back byte for byte.
