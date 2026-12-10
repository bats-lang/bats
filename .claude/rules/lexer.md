---
paths:
  - src/lexer.bats
  - tests/restricted-keywords/**
  - tests/unsafe-extcode-end/**
  - tests/unittest-blocks/**
  - tests/unterminated/**
  - tests/linear-heap/**
  - tests/recursion-metrics/**
  - tests/prelude-builders/**
  - tests/deprecated/**
---

# Lexer checks and linearity

`castfn`, `praxi`, `extern` and `assume` at the start of a `#pub` declaration are rejected as unsafe constructs; the Rust bats let a `#pub` declaration through unchecked (`tests/restricted-keywords`).

The `end` that closes `$UNSAFE begin` is found in code only; the word `end` in the C of a `%{ ... %}` block (a comment, say) does not close it. The Rust bats closed the block there, which broke the build (`tests/unsafe-extcode-end`).

Every recursion needs a termination metric outside `$UNSAFE`, as a `fun` does: `fnx`, the `and` members of a `fun` or `fnx` group, and `fix` lambdas are rejected without `.< metric >.`, and `val rec` (which cannot carry one) is rejected. The Rust bats checked only the `fun` keyword, so these recursed with no termination proof (`tests/recursion-metrics`).

A `$UNITTEST` block is lexed as code, like a `#target` block (a begin span, its contents' spans, an end span), so an unsafe construct in it is rejected as anywhere else; the Rust bats copied a block's text verbatim, unchecked. A block closes at its own `end`, not at the first `end` inside it (a `let`'s), where the Rust bats closed it. A `#target` block inside a `#target` block keeps its code; it was dropped (`tests/unittest-blocks`).

A string literal whose last byte is an escaping backslash is an unterminated string, reported as the Rust bats reports any other ("unterminated string literal"); the Rust bats's lexer stepped past the end of the file there and panicked (`tests/unterminated`).

What allocates must be linear outside `$UNSAFE`, since wasm has no garbage collector and a non-linear boxed value is never freed. The Rust bats let them all through (`tests/linear-heap`).

`lit_at` makes no array for the literal: the lexer calls it for every keyword test, so a cost per call is a cost per source byte.

`#deprecated` (keyword: deprecated, bats#558) marks the `#pub fun` or `#pub fn` right after it, with only spaces, tabs and newlines between (`#deprecated #pub fun old ...` on one line is the same). It is a keyword of the lexer: its span is blanked in the .sats and the .dats, so the declaration compiles as before, and the marker stays in the package's source, which is what a package publishes. Anything else after it (another declaration, text on its line, a second `#deprecated`, the end of the file) is a lex error, `#deprecated must come right before a '#pub fun' or '#pub fn' declaration`. A `#pub` declaration's lines end before a `#deprecated` line, and the passthrough scan stops at one, as for `#pub`.

`bats check --deny-deprecated` (cli.md) fails on each use, in the package's own files, of a function they mark: a word of code equal to the marked name, not in a comment or a string, not after `.` or `$` (a field, another package's member) and not the name an `implement` implements (after its `{...}` groups). Each is an error at the use that names the function and the package (its `[package] name`). Without the flag nothing changes: the marked function compiles and `bats check` passes (`tests/deprecated`). Limits: the scan has no types, so a local binding with the marked name counts as a use; the code of a `$UNSAFE` block and of a `#pub` declaration is not read; a dependency's markers are not read for its dependents' checks, which later tickets decide (#558, "Not here"). The findings are not written to the validated records (validated.md), whose key does not hold the flag.
