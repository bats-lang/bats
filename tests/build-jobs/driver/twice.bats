(* build-jobs -- the driver of the case jobs-twice (bats#567; keyword: build-jobs): built at run time with a copy of
   bats's src/helpers.bats, it submits two compiles to its pool with --jobs 2, of one object (argument "same") or of
   two objects (argument "apart"), then ends them; the stand-in clang logs when each runs *)
#target native
#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use result as R

staload "helpers.sats"

(* The compile of the C file c to the wasm object o, queued in the pool *)
fn submit {sc,so:nat} (c: string sc, o: string so): void = let
  val @(ca, cn) = str_into_arr(c)
  val @(oa, on) = str_into_arr(o)
  val @(fz_c, bv_c) = $A.freeze<byte>(ca)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val _ = run_wasm_cc(bv_c, cn, bv_o, on)
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
  val () = $A.drop<byte>(fz_c, bv_c)
in $A.free<byte>($A.thaw<byte>(fz_c)) end

(* The first byte of the second word of the arguments in buf[0, k), 0 when there is none *)
fun second_word {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): int =
  if p >= k then 0
  else if byte2int0($A.get<byte>(buf, p)) = 0 then (if p + 1 < k then byte2int0($A.get<byte>(buf, p + 1)) else 0)
  else second_word(buf, k, p + 1)

implement main0 () = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val which = second_word(buf, k, 0)
  val () = $A.free<byte>(buf)
  val jobs = $A.alloc<byte>(4096)
  val () = $A.set<byte>(jobs, 0, $A.int2byte(50))
  val _ = jobs_option(jobs, 1)
  val () = $A.free<byte>(jobs)
  val () = submit("one_dats.c", "one_dats.wasm.o")
  (* "same": s, the object of the first again; "apart": another object *)
  val () = (if which = 115 then submit("one_dats.c", "one_dats.wasm.o") else submit("two_dats.c", "two_dats.wasm.o"))
in cc_pool_drain() end
