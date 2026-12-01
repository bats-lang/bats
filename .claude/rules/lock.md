---
paths:
  - src/lock.bats
  - bats.lock
  - tests/lock-*/**
  - tests/locked-deps/**
  - tests/source-modules/**
---

# The lock and locked packages

With a `bats.lock`, `check`, `build`, `run` and `test` use exactly the versions it locks, transitive ones too (`locked_deps` in `src/lock.bats`). The Rust bats's `resolve_deps`, and this one until now, never read the lock: they fetched the newest version of each package `src/` uses directly, so a committed lock pinned nothing and a missing locked version went unnoticed. **A held copy is the locked archive, not only the locked version** (#321): What is recorded is the archive's sha256, not the unpacked files': a copy edited in place after the fetch is not noticed (Cargo checks a crate's checksum against Cargo.lock when it downloads it and Go's go.sum at the download, not each unpacked file at each build; npm's integrity is checked at install), because hashing every installed file at every run is not cheap; a changed archive or lock is.

## A test package names modules of another package's src/ (#668, keyword: source-modules)

A test package of a bin package (quire's `tests/codec`, `tests/css-size`, `tests/cfi`) runs chosen modules of that package's `src/`, which a `{ path = ... }` dependency cannot name (it is a whole package with a `src/lib.bats`, and a bin has none). So `bats.toml` lists the modules, one key for each, its value the directory of the package that holds `src/<module>.bats`:

```toml
[modules]
"cfi" = "../.."

[native-modules]
"crc" = "../.."
```

Before `build`, `check`, `run`, `test` and `lock` (`stage_sources`, called by `resolve_deps` and `do_lock` in `src/lock.bats`), each named module is written to the test package's own `src/<module>.bats`, so the build, the lock's `#use` scan and a test binary's `staload "<module>.sats"` see it as one of its own shared modules. `[modules]` copies it as it is. `[native-modules]` reads each `#target wasm begin` in it as `#target native begin`, so a module written for wasm is built for native (what `tests/codec/run.sh` did with a Python rewrite that also dropped the closing `end`: the block form needs no such drop, `#target native begin ... end` is the same block for the other target). A module the other package does not have, or whose text is over the builder's 524287 bytes, is `error: source module '<name>': ...` with exit 1. The written files are generated: the test package's `.gitignore` names them, as it names `build/`. A module is named once, in one of the two sections; a name that is also a file the package holds itself is replaced by the copy. `tests/source-modules` is the fixture: a bin package with a plain and a wasm module, a package that names both and prints their sum, and the error of a missing module.
