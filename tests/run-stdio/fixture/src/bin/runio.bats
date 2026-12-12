#include "share/atspre_staload.hats"
#use array as A
#use env as E
#use result as R
#use str as S

(* Prints a line; exits 7 when BATS_RUN_PROBE is in the environment, 8
   when it is not. *)
implement main0 () = let
  val () = println! ("hello from the program")
  var n = @[char][14]('B', 'A', 'T', 'S', '_', 'R', 'U', 'N', '_', 'P', 'R', 'O', 'B', 'E')
  val name = $S.from_char_array(n, 14)
  val buf = $A.alloc<byte>(16)
  val found = (case+ $E.get_cstr(name, 14, buf, 16) of | ~$R.some(_) => true | ~$R.none() => false): bool
  val () = $A.free<byte>(buf)
  val () = $A.free<byte>(name)
in exit_void (if found then 7 else 8) end
