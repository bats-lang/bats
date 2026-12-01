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
---

# Lexer checks and linearity

`castfn`, `praxi`, `extern` and `assume` at the start of a `#pub` declaration are rejected as unsafe constructs; the Rust bats let a `#pub` declaration through unchecked (`tests/restricted-keywords`).

The `end` that closes `$UNSAFE begin` is found in code only; the word `end` in the C of a `%{ ... %}` block (a comment, say) does not close it. The Rust bats closed the block there, which broke the build (`tests/unsafe-extcode-end`).

Every recursion needs a termination metric outside `$UNSAFE`, as a `fun` does: `fnx`, the `and` members of a `fun` or `fnx` group, and `fix` lambdas are rejected without `.< metric >.`, and `val rec` (which cannot carry one) is rejected. The Rust bats checked only the `fun` keyword, so these recursed with no termination proof (`tests/recursion-metrics`).

A `$UNITTEST` block is lexed as code, like a `#target` block (a begin span, its contents' spans, an end span), so an unsafe construct in it is rejected as anywhere else; the Rust bats copied a block's text verbatim, unchecked. A block closes at its own `end`, not at the first `end` inside it (a `let`'s), where the Rust bats closed it. A `#target` block inside a `#target` block keeps its code; it was dropped (`tests/unittest-blocks`).

A string literal whose last byte is an escaping backslash is an unterminated string, reported as the Rust bats reports any other ("unterminated string literal"); the Rust bats's lexer stepped past the end of the file there and panicked (`tests/unterminated`).

What allocates must be linear outside `$UNSAFE`, since wasm has no garbage collector and a non-linear boxed value is never freed. The Rust bats let them all through (`tests/linear-heap`).

`lit_at` makes no array for the literal: the lexer calls it for every keyword test, so a cost per call is a cost per source byte.

**closed-cases (bats#662, replaces quire's `tests/static/notice.py`).** A package whose `bats.toml` has `closed-cases = true` under `[package]` matches each datatype it declares by name: a wildcard `_` that matches one is refused before patsopt runs, with "a wildcard matches the closed datatype '<name>'" at the `_` (`src/cases.bats`, called last in `validate_collect`). Opt-in, not the default, because published packages match their own datatypes with `_` today and their `bats check` would fail (the overlap rule): on repository-prototype 997004e, the newest archives of pwa (`public_values.bats`, `static_pages.bats`, `test_run.bats`), bridge (`google_authorize.bats`, `platform.bats`), dom (`lib.bats`, `UrlStopped`), widget (`lib.bats`) and css (`book.bats`, `book_steps`) hold such wildcards: 7, 13, 5, 30 and 1 findings with the flag set, and quire's main (545357a9) 121, all `| _ =>` after a constructor of the package's own datatype or a constructor's lone `_`. What it reads, with no types (the scan is syntactic, so what it cannot see it does not refuse): the package's own files (`./src`, every listed `.bats`), with comments blanked, literals made digits and every span that is no expression (a `#pub`'s marker, `#use`, `staload`, a block's begin or end, `$UNSAFE` blocks, C) a boundary; the datatypes are those of `datatype`, `datavtype` and `dataviewtype` declarations in any of those files (a constructor's fields are kept by the head word of each field's type; a field list with a proof part `|` keeps none). A `_` is refused when it is an arm of a `case` (`case`, `case+`, `case-`) whose other arm names a constructor of such a datatype at the same place (the whole pattern, or an element of a tuple pattern, up to six levels and fifteen elements), when it is the lone field of such a constructor and that field's type's head is such a datatype (`ArchiveFailed(_)`, notice.py's case: the `_` is the whole match of every value of the field; a `_` among several fields only leaves that field unread, and refusing it gave 154 more findings on quire, none a hidden case), or when it is guarded (`_ when ...`). Not refused: a variable pattern (`| other =>`, `Failed(cause)`), a case whose arms name no constructor of the package (a case over an int, a string, or another package's datatype: `$F.NotADirectory()`, whose declaration is not read), a `_` in a `val` pattern or a function's argument, and code inside `$UNSAFE`. A constructor name declared by two datatypes of the package is taken as the first one read. Cost: only an opted-in package pays, two lexes of each own file per check (one for the declarations, one for the cases), not memoized; files that hold a finding are read a third time for the message. `tests/closed-cases`: refusals of an arm, a field, a tuple element, a guarded arm and a datatype of another module (the error at the `_`'s line); acceptance of a case over an int, a field of type int, a `_` among two fields, every constructor named (with `| _ =>` in a comment and a string), and the same wildcard with `closed-cases` absent or false.
