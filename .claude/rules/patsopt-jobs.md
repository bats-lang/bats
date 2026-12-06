---
paths:
  - src/helpers.bats
  - src/cache.bats
  - src/build.bats
  - tests/build-jobs/**
---

# Parallel patsopt: `--jobs` for the module runs (bats#563; keyword: patsopt jobs)

A cold build of a large project (quire's, about 16 minutes at the pin) ran patsopt on one module at a time while the
clang step already ran `--jobs` at once (build-jobs.md). With `--jobs` J above 1, `run_patsopt` (cache.bats) starts
patsopt for a module whose C is not kept and puts a job in a pool of at most J; with J of 1 the code is the serial one
(`patsopt_only` = `patsopt_start` then `patsopt_end`), so nothing changes for it. No second option is added: the count
is `jobs_effective ()`, `--jobs` divided by `BATS_SLOTS`.

* **Same count as the clang step.** The cap is not lower. The measure (the research comment on bats#563): a patsopt run of bats's
  own modules peaks at 380 to 623 MB (2275 MB for the largest, mutate.dats), four at once ran with no slowdown on 4 cores, and `BATS_PATSOPT_MEM_MB` (patsopt-caps.md) still caps
  each run's address space, so J runs take at most J times the cap.
* **Order.** Everything that is not patsopt itself (the key, the shared cache's lookup, `names_digest`, the memo's list)
  runs in the parent, in module order, when the job is started. The rest of the run (`patsopt_after`: the verbose line,
  the error report and its mapping to the `.bats` line (emitter.md), `relative_c`, the flaw check, the cache store, the
  memo's key) runs when the job ends, in the parent, oldest job first (`patsopt_make_room`, `patsopt_drain_list`), so
  messages and files come in the order of the serial build. A job that ends after a failure was said is waited for and
  prints nothing (`patsopt_drop`), as the serial build runs no module after a failure; the first failure in module
  order is the one said.
* **Files.** patsopt's stdout is `build/.patsopt_stdout<slot>`; the slot is the count of runs begun mod J, and a slot's
  job ends before the next job of that slot starts, so no two runs share a file.
* **Barrier.** `patsopt_pool_drain` (build.bats) ends every job before the C is read: before step 7 (clang) and after
  the library check's extra modules. Concurrency is the process package's (`spawn_child_with`, pipes, `$P.child_wait_outcome`),
  no C and no `$UNSAFE`.
* **Tests.** `tests/build-jobs`, case `jobs-patsopt-failure`: five modules, three fail in patsopt, `--jobs 1` and `--jobs 4`
  say and write the same, and the first failing module is named. `tests/patsopt-cap` and the other fixtures run as before.
