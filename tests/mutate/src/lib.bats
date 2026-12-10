(* The fixture of tests/mutate (bats-lang/bats#663): lemmas whose false variants bats mutate makes *)

(* proved: each false variant of its statement is rejected *)
prfn successor_above {n:nat} (): [n < n + 1] void = ()

(* vacuous: its quantifier has no value, so any statement is proved and its variants are accepted *)
prfn vacuous_five {n:int | n < 0; n > 0} (): [n == 5] void = ()

(* public, proved, with its primplement *)
#pub prfn twice_at_least {n:nat} (): [n <= n + n] void

primplement twice_at_least {n} () = ()

(* public and recursive: its body names it, so it is changed where it stands (--inplace) *)
#pub prfun below_double {n:nat} (): [n <= 2 * n] void

primplement below_double {n} () = sif n > 0 then below_double{n - 1}() else ()
