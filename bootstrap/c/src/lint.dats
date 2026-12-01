staload "./lint.sats"
staload BATS_SELF = "./lint.sats"
staload "array/src/lib.dats"
staload "builder/src/lib.dats"
staload "env/src/lib.dats"
staload "file/src/lib.dats"
staload "result/src/lib.dats"
(* lint -- bats lint: the rules of the lint, the first the width of a line (bats-lang/bats#488; keyword: lint) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload F = "file/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats"
staload "pins.sats"

(* ------------------------------------------------------------------ *)
(* The width rule: a line of more than 100 bytes is a finding (keyword: lint) *)

(* The end of the line at p (keyword: lint) *)
fun lint_line_end {l:agz}{n:pos}{p,nb:nat | p <= nb; nb <= n} .<nb - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, nb: int nb, n: int n)
  : [q:nat | p <= q; q <= nb] int q =
  if p >= nb then p
  else if byte2int0($A.read<byte>(bv, p)) = 10 then p
  else lint_line_end(bv, p + 1, nb, n)

(* Prints a finding for each line of bv[p, nb) over the width, named by the NUL-ended path pv[0, pm)
   (keyword: lint); 1 when the file has one, else found *)
fun lint_lines {l:agz}{n:pos}{lp:agz}{np:pos}{mp:nat | mp <= np}{p,nb:nat | p <= nb; nb <= n} .<nb - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, nb: int nb, n: int n,
   pv: !$A.borrow(byte, lp, np), pm: int mp, line: int, found: int): int = let
  val e = lint_line_end(bv, p, nb, n)
  val found2 = (if e - p > 100 then let
      val () = print_borrow(pv, 0, pm - 1, pm)
      val () = print! (":", line, ": ", e - p, " columns, the width is 100")
      val () = print_newline()
    in 1 end
    else found): int
in
  if e >= nb then found2
  else lint_lines(bv, e + 1, nb, n, pv, pm, line + 1, found2)
end

(* The status of the file at the NUL-ended path pv[0, pm): 0 clean, 1 findings, 2 unreadable *)
fn lint_file {lp:agz}{np:pos}{mp:nat | mp <= np; mp <= 524288}
  (pv: !$A.borrow(byte, lp, np), pm: int mp): int =
  case+ read_whole_m(pv, pm) of
  | ~whole_err(_) => let
      val () = prerr! ("error: bats lint: cannot read ")
      val () = prerr_seg(pv, 0, pm - 1, pm)
      val () = prerr_newline()
    in 2 end
  | ~whole_ok(ar, piece, m, nbytes) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val found = lint_lines(bv, 0, nbytes, m, pv, pm, 1, 0)
      val () = $A.drop<byte>(fz, bv)
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in found end

(* ------------------------------------------------------------------ *)
(* The walk of src/: every .bats file at any depth, directories in the order of their names
   (keyword: lint) *)

(* The status of the .bats files below the directory at the NUL-ended path pv[0, pm), looking
   fuel directories deep: the worst of its files' statuses (0 clean, 1 findings, 2 unreadable), or
   ~1 when the path is no directory that can be listed *)
fun lint_dir {lp:agz}{np:pos}{mp:nat | mp <= np; mp <= 524288}{f:nat} .<f>.
  (pv: !$A.borrow(byte, lp, np), pm: int mp, fuel: int f): int =
  case+ dir_read_m(pv, pm) of
  | ~$R.err(_) => ~1
  | ~$R.ok(d) => let
      fun scan {n,i:nat | i <= n} .<n - i>.
        (d: !$F.entries(n), i: int i, n: int n, pv: !$A.borrow(byte, lp, np), pm: int mp, worst: int): int =
        if i >= n then worst
        else let
          val ent = $A.alloc<byte>(1024)
          val elen = $F.entries_name(d, i, ent, 1024)
        in
          if is_dot_or_dotdot(ent, elen, 1024) then let
            val () = $A.free<byte>(ent)
          in scan(d, i + 1, n, pv, pm, worst) end
          else let
            val isbats = has_bats_ext(ent, elen, 1024)
            val @(fz_e, bv_e) = $A.freeze<byte>(ent)
            var child : $B.builder_v = $B.create()
            val () = copy_to_builder_v(pv, 0, pm - 1, pm, child)
            val () = put_char_v(child, 47)
            val () = copy_to_builder_v(bv_e, 0, elen, 1024, child)
            val () = put_char_v(child, 0)
            val @(ca, clen) = $B.into_arr(child)
            val @(fz_c, bv_c) = $A.freeze<byte>(ca)
            val status = (if isbats then lint_file(bv_c, clen)
              else if fuel > 0 then lint_dir(bv_c, clen, fuel - 1)
              else ~1): int
            val () = $A.drop<byte>(fz_c, bv_c)
            val () = $A.free<byte>($A.thaw<byte>(fz_c))
            val () = $A.drop<byte>(fz_e, bv_e)
            val () = $A.free<byte>($A.thaw<byte>(fz_e))
          in scan(d, i + 1, n, pv, pm, (if status > worst then status else worst)) end
        end
      val status = scan(d, 0, $F.entries_count(d), pv, pm, 0)
      val () = $F.entries_free(d)
    in status end

(* The status of bats lint: the lint of the package in the current directory *)
fn lint_package (): int = let
  val @(sa, slen) = str_into_arr("src")
  val @(fz, bv) = $A.freeze<byte>(sa)
  val status = lint_dir(bv, slen, 16)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if status < 0 then let
    val () = prerr! ("error: bats lint: cannot read src (run it in a package)")
    val () = prerr_newline()
  in 2 end
  else status
end

(* ------------------------------------------------------------------ *)
(* The command line (keyword: lint) *)

(* Where the arguments after lint start, or ~1 when argv[1] is not lint *)
fn lint_arguments_at {l:agz} (cmd: !$A.borrow(byte, l, 4096), total: int): int = let
  val a = find_nul(cmd, 0) + 1
in
  if a + 5 > 4096 then ~1
  else if a + 4 >= total then ~1
  else if byte2int0($A.read<byte>(cmd, a)) = 108 && byte2int0($A.read<byte>(cmd, a + 1)) = 105
    && byte2int0($A.read<byte>(cmd, a + 2)) = 110 && byte2int0($A.read<byte>(cmd, a + 3)) = 116
    && byte2int0($A.read<byte>(cmd, a + 4)) = 0 then a + 5
  else ~1
end

(* Runs bats lint when that is the command given and answers true; false for any other command *)


implement lint_main () = let
  val buf = $A.alloc<byte>(4096)
  val read = $E.args_read(buf, 4096)
  val @(fz, cmd) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(total) => let
        val first = lint_arguments_at(cmd, total)
      in
        if first < 0 then false
        else let
          val () = (if total >= 4096 then let
              val () = prerr! ("error: bats lint: the command line is longer than 4095 bytes")
              val () = prerr_newline()
            in set_exit_code(2) end
            else if total > first then let
              val () = prerr! ("usage: bats lint (it takes no argument: it lints the package in the current directory)")
              val () = prerr_newline()
            in set_exit_code(2) end
            else set_exit_code(lint_package()))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
