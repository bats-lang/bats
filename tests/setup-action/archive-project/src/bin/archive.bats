(* record-commit false (bats#752): the project a directory that is not a git
   checkout holds. It staloads no _bats_facts.sats, which needs a commit, as
   a composite action's program does not. *)
#include "share/atspre_staload.hats"

implement main0 () = println! ("archive")
