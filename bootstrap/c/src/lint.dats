staload "./lint.sats" staload _ = "./bats_instances/lint.dats"
staload BATS_SELF = "./lint.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "file/src/lib.dats" staload _ = "file/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* lint -- bats lint: its rules, the first the width of a line (bats#488; keyword: lint) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload F = "file/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "pins.sats" staload _ = "bats_instances/pins.dats"

(* ------------------------------------------------------------------ *)
(* The width rule: a line of more than 100 bytes is a finding (keyword: lint) *)

(* The end of the line at p (keyword: lint) *)
fun lint_line_end {l:agz}{n:pos}{p,nb:nat | p <= nb; nb <= n} .<nb - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, nb: int nb, n: int n)
  : [q:nat | p <= q; q <= nb] int q =
  if p >= nb then p
  else if byte2int0($A.read<byte>(bv, p)) = 10 then p
  else lint_line_end(bv, p + 1, nb, n)

(* A line of w columns of file pv[skip, pm - 1): to stdout, or to out (tests) (keyword: lint) *)
fn lint_finding {lp:agz}{np:pos}{mp:nat | mp <= np}
  (pv: !$A.borrow(byte, lp, np), skip: pos_t, pm: int mp, line: int, w: int,
   out: !$B.builder_v >> $B.builder_v, to_stdout: bool): void = let
  var f : $B.builder_v = $B.create()
  val () = copy_to_builder_v(pv, skip, pm - 1, pm, f)
  val () = put_char_v(f, 58)
  val () = put_int_v(f, line)
  val () = bput_v(f, ": ")
  val () = put_int_v(f, w)
  val () = bput_v(f, " columns, the width is 100")
  val () = put_newline_v(f)
  val @(fa, fl) = $B.into_arr(f)
  val @(fz, fv) = $A.freeze<byte>(fa)
  val () = (if to_stdout then print_borrow(fv, 0, fl, fl)
    else copy_to_builder_v(fv, 0, fl, fl, out))
  val () = $A.drop<byte>(fz, fv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in end

(* Each line of bv[p, nb) over the width a finding; 1 when one is, else found (keyword: lint) *)
fun lint_lines {l:agz}{n:pos}{lp:agz}{np:pos}{mp:nat | mp <= np}
  {p,nb:nat | p <= nb; nb <= n} .<nb - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, nb: int nb, n: int n,
   pv: !$A.borrow(byte, lp, np), skip: pos_t, pm: int mp, line: int, found: int,
   out: !$B.builder_v >> $B.builder_v, to_stdout: bool): int = let
  val e = lint_line_end(bv, p, nb, n)
  val found2 = (if e - p > 100 then let
      val () = lint_finding(pv, skip, pm, line, e - p, out, to_stdout)
    in 1 end
    else found): int
in
  if e >= nb then found2
  else lint_lines(bv, e + 1, nb, n, pv, skip, pm, line + 1, found2, out, to_stdout)
end

(* The file at the path pv[0, pm): 0 clean, 1 findings, 2 unreadable (keyword: lint) *)
fn lint_file {lp:agz}{np:pos}{mp:nat | mp <= np; mp <= 524288}
  (pv: !$A.borrow(byte, lp, np), skip: pos_t, pm: int mp,
   out: !$B.builder_v >> $B.builder_v, to_stdout: bool): int =
  case+ read_whole_m(pv, pm) of
  | ~whole_err(_) => let
      val () = prerr! ("error: bats lint: cannot read ")
      val () = prerr_seg(pv, skip, pm - 1, pm)
      val () = prerr_newline()
    in 2 end
  | ~whole_ok(ar, piece, m, nbytes) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val found = lint_lines(bv, 0, nbytes, m, pv, skip, pm, 1, 0, out, to_stdout)
      val () = $A.drop<byte>(fz, bv)
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in found end

(* ------------------------------------------------------------------ *)
(* The walk of src/: every .bats file at any depth, in the order of the names (keyword: lint) *)

(* The worst status of the .bats below pv[0, pm), fuel deep; ~1 if no directory (keyword: lint) *)
fun lint_dir {lp:agz}{np:pos}{mp:nat | mp <= np; mp <= 524288}{f:nat} .<f>.
  (pv: !$A.borrow(byte, lp, np), skip: pos_t, pm: int mp, fuel: int f,
   out: !$B.builder_v >> $B.builder_v, to_stdout: bool): int =
  case+ dir_read_m(pv, pm) of
  | ~$R.err(_) => ~1
  | ~$R.ok(d) => let
      fun scan {n,i:nat | i <= n} .<n - i>.
        (d: !$F.entries(n), i: int i, n: int n, pv: !$A.borrow(byte, lp, np), pm: int mp,
         worst: int,
         out: !$B.builder_v >> $B.builder_v): int =
        if i >= n then worst
        else let
          val ent = $A.alloc<byte>(1024)
          val elen = $F.entries_name(d, i, ent, 1024)
        in
          if is_dot_or_dotdot(ent, elen, 1024) then let
            val () = $A.free<byte>(ent)
          in scan(d, i + 1, n, pv, pm, worst, out) end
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
            val status = (if isbats then lint_file(bv_c, skip, clen, out, to_stdout)
              else if fuel > 0 then lint_dir(bv_c, skip, clen, fuel - 1, out, to_stdout)
              else ~1): int
            val () = $A.drop<byte>(fz_c, bv_c)
            val () = $A.free<byte>($A.thaw<byte>(fz_c))
            val () = $A.drop<byte>(fz_e, bv_e)
            val () = $A.free<byte>($A.thaw<byte>(fz_e))
          in scan(d, i + 1, n, pv, pm, (if status > worst then status else worst), out) end
        end
      val status = scan(d, 0, $F.entries_count(d), pv, pm, 0, out)
      val () = $F.entries_free(d)
    in status end

(* The worst status of the source directory pv[0, pm); 2 when it cannot be listed (keyword: lint) *)
fn lint_root {lp:agz}{np:pos}{mp:nat | mp <= np; mp <= 524288}
  (pv: !$A.borrow(byte, lp, np), skip: pos_t, pm: int mp,
   out: !$B.builder_v >> $B.builder_v, to_stdout: bool)
  : int = let
  val status = lint_dir(pv, skip, pm, 16, out, to_stdout)
in
  if status >= 0 then status
  else let
    val () = prerr! ("error: bats lint: cannot read ")
    val () = prerr_seg(pv, skip, pm - 1, pm)
    val () = prerr! (" (run it in a package)")
    val () = prerr_newline()
  in 2 end
end

(* The status of bats lint in the current directory, its findings on stdout (keyword: lint) *)
fn lint_package (): int = let
  val @(sa, slen) = str_into_arr("src")
  val @(fz, bv) = $A.freeze<byte>(sa)
  var none : $B.builder_v = $B.create()
  val status = lint_root(bv, 0, slen, none, true)
  val () = $B.builder_free(none)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in status end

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
              val () = prerr! ("usage: bats lint (it takes no argument: ")
              val () = prerr! ("it lints the package in the current directory)")
              val () = prerr_newline()
            in set_exit_code(2) end
            else set_exit_code(lint_package()))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end

(* ------------------------------------------------------------------ *)
(* For lint_tests.bats, a module that does not staload helpers.sats (keyword: test dispatch) *)

(* bats lint's status in the package dir, or 9 when its findings differ (keyword: lint tests) *)


fun same_as {l:agz}{n:pos}{m:nat | m <= n}{e:nat}{i:nat | i <= e} .<e - i>.
  (bv: !$A.borrow(byte, l, n), m: int m, expected: string e, e: int e, i: int i): bool =
  if i >= e then true
  else if peek(bv, i, m) = char2int0(string_get_at(expected, i))
    then same_as(bv, m, expected, e, i + 1)
  else false

implement lint_fixture (dir, expected) = let
  var root : $B.builder_v = $B.create()
  val () = bput_v(root, dir)
  val () = bput_v(root, "/src")
  val () = put_char_v(root, 0)
  val @(ra, rl) = $B.into_arr(root)
  val @(fz_r, bv_r) = $A.freeze<byte>(ra)
  var out : $B.builder_v = $B.create()
  val status = lint_root(bv_r, g1u2i(string1_length(dir)) + 1, rl, out, false)
  val () = $A.drop<byte>(fz_r, bv_r)
  val () = $A.free<byte>($A.thaw<byte>(fz_r))
  val @(oa, ol) = $B.into_arr(out)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val el = g1u2i(string1_length(expected))
  val same = (ol = el && same_as(bv_o, ol, expected, el, 0)): bool
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
in if same then status else 9 end

(* dir/name: a line of x per width in widths; last_newline ends the last (keyword: lint tests) *)



fun plant_xs {k:nat} .<k>. (out: !$B.builder_v >> $B.builder_v, k: int k): void =
  if k <= 0 then ()
  else let
    val () = put_char_v(out, 120)
  in plant_xs(out, k - 1) end

(* a byte's digit value, or -1 when it is no digit (keyword: lint tests) *)
fn digit_of {c:int} (c: int c): [d:int | d >= ~1; d <= 9] int d =
  if c < 48 then ~1 else if c > 57 then ~1 else c - 48

fun plant_lines {sn:nat}{i:nat | i <= sn}{wv:nat | wv < 1000000} .<sn - i>.
  (s: string sn, sn: int sn, i: int i, w: int wv, digits: bool, last_newline: bool,
   out: !$B.builder_v >> $B.builder_v): void =
  if i >= sn then
    (if digits then let
       val () = plant_xs(out, w)
     in (if last_newline then put_newline_v(out) else ()) end
     else ())
  else let
    val d = digit_of(char2int1(string_get_at(s, i)))
  in
    if d >= 0 then
      plant_lines(s, sn, i + 1,
        (if w < 100000 then w * 10 + d else w): [v:nat | v < 1000000] int v, true, last_newline,
        out)
    else let
      val () = (if digits then let
          val () = plant_xs(out, w)
        in put_newline_v(out) end
        else ())
    in plant_lines(s, sn, i + 1, 0, false, last_newline, out) end
  end

fn plant_text {w:nat} (widths: string w, last_newline: bool): $B.builder_v = let
  var text : $B.builder_v = $B.create()
  val () = plant_lines(widths, g1u2i(string1_length(widths)), 0, 0, false, last_newline, text)
in text end

implement lint_plant (dir, name, widths, last_newline) = let
  var dir_b : $B.builder_v = $B.create()
  val () = bput_v(dir_b, dir)
  val made = run_mkdir(dir_b)
  var path : $B.builder_v = $B.create()
  val () = bput_v(path, dir)
  val () = put_char_v(path, 47)
  val () = bput_v(path, name)
  val () = put_char_v(path, 0)
  val @(pa, pl) = $B.into_arr(path)
  val @(fz, bv) = $A.freeze<byte>(pa)
  val text = plant_text(widths, last_newline)
  val written = (if made <> 0 then let
      val () = $B.builder_free(text)
    in false end
    else (case+ write_file_from_builder_m(bv, pl, text) of
      | ~Wrote() => true
      | ~NotWritten(_) => false
      | ~WriteTooLarge() => false)): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in written end
