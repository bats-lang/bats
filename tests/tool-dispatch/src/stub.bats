(* tool-dispatch -- a stand-in bats-<word> prints who it is, each argument after argv[0] on a line and TOOL_DISPATCH_MARK, then exits 3 (keyword: tool dispatch) *)
#target native
#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use result as R

(* The end of the word that starts at p: its NUL, else k *)
fun word_end {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else word_end(buf, k, p + 1)

(* buf[p, e) on stdout *)
fun print_span {l:agz}{e:nat | e <= 4096}{p:nat | p <= e} .<e - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e): void =
  if p >= e then ()
  else let
    val () = print_char(int2char0(byte2int0($A.get<byte>(buf, p))))
  in print_span(buf, p + 1, e) end

(* Each word from p on, a line each *)
fun print_words {l:agz}{k:nat | k <= 4096}{p:nat} .<max(k - p, 0)>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): void =
  if p >= k then ()
  else let
    val e = word_end(buf, k, p)
    val () = print_span(buf, p, e)
    val () = print_newline()
  in if e >= k then () else print_words(buf, k, e + 1) end

#pub fn stub_report (who: string): void

implement stub_report (who) = let
  val () = println! (who)
  val given = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(given, 4096) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val first = word_end(given, k, 0)
  val () = print_words(given, k, first + 1)
  val () = $A.free<byte>(given)
  val name = $A.alloc<byte>(19)
  val () = $A.write_text(name, 0, $A.text_lit("TOOL_DISPATCH_MARK"), 18)
  val value = $A.alloc<byte>(4096)
  val got = $E.get_cstr(name, 19, value, 4096)
  val () = $A.free<byte>(name)
  val () = print! ("TOOL_DISPATCH_MARK=")
  val n = (case+ got of
    | ~$R.some(n) => n
    | ~$R.none() => 0): [n:nat | n <= 4096] int n
  val () = print_span(value, 0, n)
  val () = print_newline()
  val () = $A.free<byte>(value)
  val () = fileref_flush(stdout_ref)
in exit_void(3) end
