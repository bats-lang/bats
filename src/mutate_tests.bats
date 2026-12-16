(* mutate_tests -- bats mutate's --diff, --shard and --memo (bats#787; keyword: mutate tests) *)

#include "share/atspre_staload.hats"

staload "mutate.sats"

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

end
