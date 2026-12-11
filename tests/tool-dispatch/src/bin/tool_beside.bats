(* tool-dispatch -- the stand-in bats-<word> put beside the bats under test (keyword: tool dispatch) *)
#target native
#include "share/atspre_staload.hats"

staload "stub.sats"

implement main0 () = stub_report("beside")
