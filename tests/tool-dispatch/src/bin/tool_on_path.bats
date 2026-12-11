(* tool-dispatch -- the stand-in bats-<word> put in a directory of PATH (keyword: tool dispatch) *)
#target native
#include "share/atspre_staload.hats"

staload "stub.sats"

implement main0 () = stub_report("on path")
