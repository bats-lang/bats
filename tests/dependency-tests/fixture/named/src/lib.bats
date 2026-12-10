(* utnamed -- a namespaced library whose test uses file, a native-only package (keyword: dependency tests, bats#726) *)
#include "share/atspre_staload.hats"

#use array as A

#pub fn one (): int

implement one () = 1

$UNITTEST.run(native) begin
#use file as F
fn test_current_directory_exists (): bool = let
  val path = $A.alloc<byte>(2)
  val () = $A.set<byte>(path, 0, int2byte0(46))
  val @(frozen, borrowed) = $A.freeze<byte>(path)
  val found = $F.file_exists(borrowed, 2)
  val () = $A.drop<byte>(frozen, borrowed)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in found end
end
