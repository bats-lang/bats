staload "./mutate_tests.sats"
staload BATS_SELF = "./mutate_tests.sats"
(* mutate_tests -- bats mutate's --diff, --shard and --memo (bats#787; keyword: mutate tests) *)

#include "share/atspre_staload.hats"

staload "mutate.sats"

(* A module in memory, a diff and a shard; two checks through a memo (keyword: mutate tests) *)






























