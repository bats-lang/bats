(* mutate_tests -- bats mutate's --diff, --shard and --memo (bats#787; keyword: mutate tests) *)

#include "share/atspre_staload.hats"

staload "mutate.sats"
staload "check_bound.sats"

(* A module in memory, a diff and a shard; two checks through a memo (keyword: mutate tests) *)

$UNITTEST.run begin

val calls = "prfn base_above {n:nat} (): [n < n + 1] void = ()\n\nprfn uses_base {n:nat} (): [n < n + 2] void = base_above{n}()\n\nprfn apart {n:nat} (): [n <= n + n] void = ()\n"

val four = "prfn successor_above {n:nat} (): [n < n + 1] void = ()\n\nprfn vacuous_five {n:int | n < 0; n > 0} (): [n == 5] void = ()\n\n#pub prfn twice_at_least {n:nat} (): [n <= n + n] void\n\nprimplement twice_at_least {n} () = ()\n\n#pub prfun below_double {n:nat} (): [n <= 2 * n] void\n\nprimplement below_double {n} () = sif n > 0 then below_double{n - 1}() else ()\n"

(* A diff that touches one lemma selects it and the lemma that uses it (keyword: mutate tests) *)
fn test_diff_one_lemma_and_its_user (): bool =
  mutate_selection_fixture(calls, "diff --git a/src/x.bats b/src/x.bats\n--- a/src/x.bats\n+++ b/src/x.bats\n@@ -1 +1 @@\n-prfn base_above {n:nat} (): [n < n] void = ()\n+prfn base_above {n:nat} (): [n < n + 1] void = ()\n", false, 1, 1, "base_above\nuses_base\n")

(* A diff that touches a lemma no other uses selects it alone (keyword: mutate tests) *)
fn test_diff_lemma_alone (): bool =
  mutate_selection_fixture(calls, "diff --git a/src/x.bats b/src/x.bats\n--- a/src/x.bats\n+++ b/src/x.bats\n@@ -5 +5 @@\n-prfn apart {n:nat} (): [n <= n] void = ()\n+prfn apart {n:nat} (): [n <= n + n] void = ()\n", false, 1, 1, "apart\n")

(* With no diff and no shard, every lemma (keyword: mutate tests) *)
fn test_every_lemma (): bool =
  mutate_selection_fixture(four, "", false, 1, 1, "successor_above\nvacuous_five\ntwice_at_least\nbelow_double\n")

(* The two shards hold every lemma once, the heaviest in the first (keyword: mutate tests) *)
fn test_shard_first (): bool =
  mutate_selection_fixture(four, "", true, 1, 2, "vacuous_five\nbelow_double\n")

fn test_shard_second (): bool =
  mutate_selection_fixture(four, "", true, 2, 2, "successor_above\ntwice_at_least\n")

(* A second run with the same memo runs no check (keyword: mutate tests) *)
fn test_memo_second_run_no_check (): bool = mutate_memo_fixture("build/mutate-tests-memo") = 0

(* A check that sleeps past its time is the time constructor, and is gone when it is answered: its last command
   never runs (keyword: check bound) *)
fn test_check_bound_past_time (): bool = let
  val ended = check_bound_fixture("rm -f build/.check-bound-end; sleep 8; echo > build/.check-bound-end", 1, 4096)
  val timed = (case+ ended of
    | ~CheckPastTime(seconds) => seconds = 1
    | ~CheckEnded(_) => false
    | ~CheckPastOutput(_) => false
    | ~CheckNotStarted() => false
    | ~CheckLost() => false): bool
in timed && check_bound_status("test ! -e build/.check-bound-end") = 0 end

(* A check that goes on writing is the output constructor long before its time, and is gone when it is answered
   (keyword: check bound) *)
fn test_check_bound_past_output (): bool = let
  val ended = check_bound_fixture("rm -f build/.check-bound-end; for i in 1 2 3 4 5 6 7 8; do echo 0123456789; sleep 1; done; echo > build/.check-bound-end", 60, 25)
  val flooded = (case+ ended of
    | ~CheckPastOutput(output_bytes) => output_bytes = 25
    | ~CheckEnded(_) => false
    | ~CheckPastTime(_) => false
    | ~CheckNotStarted() => false
    | ~CheckLost() => false): bool
in flooded && check_bound_status("test ! -e build/.check-bound-end") = 0 end

(* One that ended before a look, over the output bound, is past it too (keyword: check bound) *)
fn test_check_bound_output_at_the_end (): bool =
  case+ check_bound_fixture("echo 0123456789", 60, 10) of
  | ~CheckPastOutput(output_bytes) => output_bytes = 10
  | ~CheckEnded(_) => false
  | ~CheckPastTime(_) => false
  | ~CheckNotStarted() => false
  | ~CheckLost() => false

(* One within both bounds, the last byte allowed included, is the check that ended, with its status or its
   signal's (keyword: check bound) *)
fn test_check_bound_within_both (): bool =
  check_bound_status("echo 012345678; exit 7") = 7 && check_bound_status("kill -9 $$") = 137

(* A stopped check leaves no memo entry, and its module is checked no further and written back
   (keyword: check bound) *)
fn stopped_once (run: bound_run): bool = run.stopped = 1 && ~run.kept && run.back

fn test_check_bound_no_memo_past_time (): bool = stopped_once(mutate_bound_fixture("sleep 8", 1, 4096))

fn test_check_bound_no_memo_past_output (): bool = stopped_once(mutate_bound_fixture("echo 0123456789", 60, 10))

(* The control: a check within both bounds is kept (keyword: check bound) *)
fn test_check_bound_memo_within_both (): bool = let
  val run = mutate_bound_fixture("exit 1", 60, 4096)
in run.stopped = 0 && run.kept && run.back end

(* The controls pass, the first mutant written in place is stopped, and no other check runs
   (keyword: check bound) *)
fn test_check_bound_in_place (): bool = let
  val run = mutate_bound_fixture("if [ -e build/mutate-bound/first ]; then echo 0123456789; else echo > build/mutate-bound/first; fi", 60, 10)
in run.stopped = 1 && run.kept && run.back end

(* The verdicts: the module, the bound and the last line of the output (keyword: check bound) *)
fn test_check_bound_timeout_line (): bool =
  mutate_verdict_fixture(false, 1800, "one\ntwo\n\n", "TIMEOUT   src/x.bats: a check ran past 1800 s; its last line: two\n")

fn test_check_bound_flood_line (): bool =
  mutate_verdict_fixture(true, 16777216, "", "FLOOD     src/x.bats: a check wrote more than 16777216 bytes; its last line: no output\n")

end
