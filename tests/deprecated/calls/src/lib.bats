#include "share/atspre_staload.hats"

(* The old form: kept for one version, marked so that a use of it is found *)
#deprecated
#pub fun old_double (x: int): int

implement old_double (x) = x + x

#deprecated #pub fn{} old_triple (x: int): int

implement{} old_triple (x) = x + x + x

#pub fun new_double (x: int): int

implement new_double (x) = x * 2

(* old_double in a comment, and in a string, is no use *)
#pub fun quadruple (x: int): int

implement quadruple (x) = let
  val s = "old_double"
in old_double(new_double(x)) end

#pub fun sextuple (x: int): int

implement sextuple (x) = new_double(old_triple(x))
