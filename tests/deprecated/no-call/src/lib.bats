#include "share/atspre_staload.hats"

(* The old form: kept for one version; nothing here calls old_double *)
#deprecated
#pub fun old_double (x: int): int

implement old_double (x) = x + x

#pub fun new_double (x: int): int

implement new_double (x) = x * 2

#pub fun quadruple (x: int): int

implement quadruple (x) = new_double(new_double(x))
