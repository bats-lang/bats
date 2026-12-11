(* utapp -- a wasm binary that depends on utdep and on the namespaced utnamed (keyword: dependency tests, bats#726) *)
#target wasm binary
#include "share/atspre_staload.hats"
#use utdep as D
#use ns.example/utnamed as N

implement main0 () = ignoret($D.one() + $N.one())
