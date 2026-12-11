(* wide -- an integer literal of 2 to the 29 or more in a static position, and a #define of one used
   there (keyword: wide literal) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "helpers.sats"
staload "lexer.sats"
staload "cases.sats"

(* ============================================================
   Findings (wide literal)
   ============================================================ *)

(* Where a finding is and where it ends, and whether it is a use of a #define (else a literal) *)
#pub datavtype wide_findings(int) =
  | wide_nil(0) of ()
  | {k:nat} wide_cons(k + 1) of (pos_t, pos_t, bool, wide_findings(k))

#pub fun wide_free {k:nat} (fs: wide_findings(k)): void

implement wide_free (fs) = let
  fun loop {k:nat} .<k>. (fs: wide_findings(k)): void =
    case+ fs of
    | ~wide_nil() => ()
    | ~wide_cons(_, _, _, tl) => loop(tl)
in loop(fs) end

fun wide_rev {k,j:nat} .<k>. (fs: wide_findings(k), acc: wide_findings(j)): wide_findings(k + j) =
  case+ fs of
  | ~wide_nil() => acc
  | ~wide_cons(at, to, named, tl) => wide_rev(tl, wide_cons(at, to, named, acc))

(* ============================================================
   Reading the blanked text (wide literal)
   ============================================================ *)

(* A blank, a tab, a newline, a return, or the boundary byte of the blanked text *)
fn is_blank (c: int): bool = c = 32 || c = 9 || c = 10 || c = 13 || c = 1

fun skip_blank {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p <= q; q <= m] int q =
  if p >= m then p
  else if is_blank(peek(bv, p, m)) then skip_blank(bv, m, p + 1)
  else p

(* Past the blanks and tabs of the line at p, not past its newline *)
fun skip_inline {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p <= q; q <= m] int q =
  if p >= m then p
  else let val c = peek(bv, p, m) in
    if c = 32 || c = 9 || c = 1 then skip_inline(bv, m, p + 1) else p
  end

fun word_stop {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p <= q; q <= m] int q =
  if p >= m then p
  else if is_ident_byte(peek(bv, p, m)) then word_stop(bv, m, p + 1)
  else p

(* The newline at or after p, or m *)
fun line_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p <= q; q <= m] int q =
  if p >= m then p
  else if peek(bv, p, m) = 10 then p
  else line_end(bv, m, p + 1)

(* Past the block that starts at p: the start of the next line that begins in column 0 with something
   other than a blank or a bar (a declaration's own lines are indented, as is the bar of a constructor) *)
fun block_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p < m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p < q; q <= m] int q = let
  val nl = line_end(bv, m, p)
in
  if nl >= m then m
  else if nl + 1 >= m then m
  else let
    val c = peek(bv, nl + 1, m)
  in
    if c = 32 || c = 9 || c = 10 || c = 13 || c = 124 then block_end(bv, m, nl + 1) else nl + 1
  end
end

(* ============================================================
   Numbers: whether a literal is 2 to the 29 or more, with no sum that overflows an int
   ============================================================ *)

fn digit_of (c: int): int =
  if c >= 48 && c <= 57 then c - 48
  else if c >= 97 && c <= 102 then c - 87
  else if c >= 65 && c <= 70 then c - 55
  else ~1

(* Whether the decimal digits of bv[i, e), after the value v, make 536870912 or more; a suffix ends them *)
fun decimal_wide {l:agz}{n:pos}{m:nat | m <= n}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (bv: !$A.borrow(byte, l, n), m: int m, i: int i, e: int e, v: int): bool =
  if i >= e then v >= 536870912
  else let
    val d = digit_of(peek(bv, i, m))
  in
    if d < 0 || d > 9 then v >= 536870912
    else if v >= 53687092 then true
    else decimal_wide(bv, m, i + 1, e, v * 10 + d)
  end

(* The same for the hexadecimal digits after 0x *)
fun hex_wide {l:agz}{n:pos}{m:nat | m <= n}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (bv: !$A.borrow(byte, l, n), m: int m, i: int i, e: int e, v: int): bool =
  if i >= e then v >= 536870912
  else let
    val d = digit_of(peek(bv, i, m))
  in
    if d < 0 then v >= 536870912
    else if v >= 33554432 then true
    else hex_wide(bv, m, i + 1, e, v * 16 + d)
  end

(* Whether the number written at bv[s, e) is 536870912 (2 to the 29) or more *)
fn number_wide {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e): bool =
  if e - s >= 3 then
    (if peek(bv, s, m) = 48 && (peek(bv, s + 1, m) = 120 || peek(bv, s + 1, m) = 88)
     then hex_wide(bv, m, s + 2, e, 0) else decimal_wide(bv, m, s, e, 0))
  else decimal_wide(bv, m, s, e, 0)

(* Whether a number that ends at e is the whole part of a float (a . and a digit follow) *)
fn float_part {l:agz}{n:pos}{m:nat | m <= n}{e:nat | e <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, e: int e): bool =
  if peek(bv, e, m) = 46 then (let val d = peek(bv, e + 1, m) in d >= 48 && d <= 57 end) else false

(* ============================================================
   The names of #define constants of 2 to the 29 or more
   ============================================================ *)

(* Whether src[s, e) is the word w[0, k) *)
fn spells {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}{k:pos | k <= 16}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e, w: &(@[char][k]), k: int k): bool =
  if e - s <> k then false else lit_at(bv, s, m, w, k)

(* The name of a #define at the line starting at p whose value is one number of 2 to the 29 or more,
   appended with a NUL after it *)
fn define_name {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, out: !$B.builder_v >> $B.builder_v): void = let
  val s = skip_inline(bv, m, p)
in
  if s >= m then ()
  else if peek(bv, s, m) <> 35 then ()
  else let
    var define_w = @[char][6]('d', 'e', 'f', 'i', 'n', 'e')
    val w = word_stop(bv, m, s + 1)
  in
    if ~spells(bv, m, s + 1, w, define_w, 6) then ()
    else let
      val a = skip_inline(bv, m, w)
      val b = word_stop(bv, m, a)
      val v = skip_inline(bv, m, b)
      val z = word_stop(bv, m, v)
      val c = peek(bv, v, m)
    in
      if b <= a then ()
      else if c < 48 || c > 57 then ()
      else if ~number_wide(bv, m, v, z) then ()
      else let
        val () = copy_to_builder_v(bv, a, b, m, out)
      in put_char_v(out, 0) end
    end
  end
end

fun names_in {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, out: !$B.builder_v >> $B.builder_v): void =
  if p >= m then ()
  else let
    val () = define_name(bv, m, p, out)
    val nl = line_end(bv, m, p)
  in
    if nl >= m then () else names_in(bv, m, nl + 1, out)
  end

(* The same bytes: k bytes of bv from a and of nb from i *)
fun same_bytes {l,ln:agz}{n,nn:pos}{m:nat | m <= n}{nm:nat | nm <= nn}{a,i:int}{k:nat} .<k>.
  (bv: !$A.borrow(byte, l, n), m: int m, a: int a, nb: !$A.borrow(byte, ln, nn), nm: int nm, i: int i, k: int k): bool =
  if k <= 0 then true
  else if peek(bv, a, m) = peek(nb, i, nm) then same_bytes(bv, m, a + 1, nb, nm, i + 1, k - 1)
  else false

(* Whether bv[a, b) is one of the NUL-separated names nb[i, nm) *)
fun listed {l,ln:agz}{n,nn:pos}{m:nat | m <= n}{nm:nat | nm <= nn}{i:nat | i <= nm}{a,b:int} .<nm - i>.
  (bv: !$A.borrow(byte, l, n), m: int m, a: int a, b: int b,
   nb: !$A.borrow(byte, ln, nn), nm: int nm, i: int i): bool =
  if i >= nm then false
  else let
    val e = nul_in(nb, i, nm)
  in
    if e - i = b - a && same_bytes(bv, m, a, nb, nm, i, e - i) then true
    else if e >= nm then false
    else listed(bv, m, a, b, nb, nm, e + 1)
  end

(* ============================================================
   Static positions
   ============================================================ *)

(* Whether the first word of the declaration at s opens a declaration that is static from its keyword:
   a proof, a proposition, a sort, a static constant or a type, whose every index the solver reads
   (bv[s, e) is the word) *)
fn static_word {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e): bool = let
  var prfn_w = @[char][4]('p', 'r', 'f', 'n')
  var prfun_w = @[char][5]('p', 'r', 'f', 'u', 'n')
  var praxi_w = @[char][5]('p', 'r', 'a', 'x', 'i')
  var prval_w = @[char][5]('p', 'r', 'v', 'a', 'l')
  var stadef_w = @[char][6]('s', 't', 'a', 'd', 'e', 'f')
  var sortdef_w = @[char][7]('s', 'o', 'r', 't', 'd', 'e', 'f')
  var propdef_w = @[char][7]('p', 'r', 'o', 'p', 'd', 'e', 'f')
  var absprop_w = @[char][7]('a', 'b', 's', 'p', 'r', 'o', 'p')
  var absview_w = @[char][7]('a', 'b', 's', 'v', 'i', 'e', 'w')
  var viewdef_w = @[char][7]('v', 'i', 'e', 'w', 'd', 'e', 'f')
  var dataprop_w = @[char][8]('d', 'a', 't', 'a', 'p', 'r', 'o', 'p')
  var dataview_w = @[char][8]('d', 'a', 't', 'a', 'v', 'i', 'e', 'w')
  var primplement_w = @[char][11]('p', 'r', 'i', 'm', 'p', 'l', 'e', 'm', 'e', 'n', 't')
  var typedef_w = @[char][7]('t', 'y', 'p', 'e', 'd', 'e', 'f')
  var abstype_w = @[char][7]('a', 'b', 's', 't', 'y', 'p', 'e')
  var datatype_w = @[char][8]('d', 'a', 't', 'a', 't', 'y', 'p', 'e')
  var vtypedef_w = @[char][8]('v', 't', 'y', 'p', 'e', 'd', 'e', 'f')
  var absvtype_w = @[char][8]('a', 'b', 's', 'v', 't', 'y', 'p', 'e')
  var datavtype_w = @[char][9]('d', 'a', 't', 'a', 'v', 't', 'y', 'p', 'e')
  var viewtypedef_w = @[char][11]('v', 'i', 'e', 'w', 't', 'y', 'p', 'e', 'd', 'e', 'f')
  var absviewtype_w = @[char][11]('a', 'b', 's', 'v', 'i', 'e', 'w', 't', 'y', 'p', 'e')
  var dataviewtype_w = @[char][12]('d', 'a', 't', 'a', 'v', 'i', 'e', 'w', 't', 'y', 'p', 'e')
in
  if spells(bv, m, s, e, prfn_w, 4) then true
  else if spells(bv, m, s, e, prfun_w, 5) then true
  else if spells(bv, m, s, e, praxi_w, 5) then true
  else if spells(bv, m, s, e, prval_w, 5) then true
  else if spells(bv, m, s, e, stadef_w, 6) then true
  else if spells(bv, m, s, e, sortdef_w, 7) then true
  else if spells(bv, m, s, e, propdef_w, 7) then true
  else if spells(bv, m, s, e, absprop_w, 7) then true
  else if spells(bv, m, s, e, absview_w, 7) then true
  else if spells(bv, m, s, e, viewdef_w, 7) then true
  else if spells(bv, m, s, e, dataprop_w, 8) then true
  else if spells(bv, m, s, e, dataview_w, 8) then true
  else if spells(bv, m, s, e, primplement_w, 11) then true
  else if spells(bv, m, s, e, typedef_w, 7) then true
  else if spells(bv, m, s, e, abstype_w, 7) then true
  else if spells(bv, m, s, e, datatype_w, 8) then true
  else if spells(bv, m, s, e, vtypedef_w, 8) then true
  else if spells(bv, m, s, e, absvtype_w, 8) then true
  else if spells(bv, m, s, e, datavtype_w, 9) then true
  else if spells(bv, m, s, e, viewtypedef_w, 11) then true
  else if spells(bv, m, s, e, absviewtype_w, 11) then true
  else spells(bv, m, s, e, dataviewtype_w, 12)
end

(* Whether the declaration at p is static from its first word *)
fn static_block {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): bool = let
  val s = skip_blank(bv, m, p)
  val w = word_stop(bv, m, s)
in static_word(bv, m, s, w) end

(* Whether the [ whose contents start at p is a quantifier: a colon (not a double one) or a bar (not a
   double one) before its ], outside any group inside it ([a:int | a < 3], not a list or a subscript) *)
fun quantifier {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int): bool =
  if p >= m then false
  else let
    val c = peek(bv, p, m)
  in
    if c = 40 || c = 91 || c = 123 then quantifier(bv, m, p + 1, depth + 1)
    else if c = 41 || c = 93 || c = 125 then
      (if depth <= 0 then false else quantifier(bv, m, p + 1, depth - 1))
    else if depth > 0 then quantifier(bv, m, p + 1, depth)
    else if c = 58 then
      (if peek(bv, p - 1, m) = 58 || peek(bv, p + 1, m) = 58 then quantifier(bv, m, p + 1, depth) else true)
    else if c = 124 then
      (if peek(bv, p - 1, m) = 124 || peek(bv, p + 1, m) = 124 then quantifier(bv, m, p + 1, depth) else true)
    else quantifier(bv, m, p + 1, depth)
  end

(* ============================================================
   The scan: a group is static when it is a { (not a record, @{ or '{) or a [ that is a quantifier or
   follows @ or ], and what is in it is static; a ( is as its surroundings are (wide literal)
   ============================================================ *)

(* The findings of bv[p, e), onto acc, where st says the text is static and inner that the first closer
   ends the scan; the position after the closer, or e *)
fun scan {l,ln:agz}{n,nn:pos}{m:nat | m <= n}{nm:nat | nm <= nn}{e:nat | e <= m}{p:nat | p <= m}{k:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, nb: !$A.borrow(byte, ln, nn), nm: int nm,
   p: int p, e: int e, st: bool, inner: bool, acc: wide_findings(k))
  : [q:nat | p <= q; q <= m][j:nat] @(int q, wide_findings(j)) =
  if p >= e then @(p, acc)
  else let
    val c = peek(bv, p, m)
  in
    if is_blank(c) then scan(bv, m, nb, nm, p + 1, e, st, inner, acc)
    else if c = 41 || c = 93 || c = 125 then
      (if inner then @(p + 1, acc) else scan(bv, m, nb, nm, p + 1, e, st, inner, acc))
    else if c = 40 then let
      val @(q, a1) = scan(bv, m, nb, nm, p + 1, e, st, true, acc)
    in scan(bv, m, nb, nm, q, e, st, inner, a1) end
    else if c = 123 then let
      val before = peek(bv, p - 1, m)
      val record = (before = 64 || before = 39): bool
      val @(q, a1) = scan(bv, m, nb, nm, p + 1, e, (if record then st else true), true, acc)
    in scan(bv, m, nb, nm, q, e, st, inner, a1) end
    else if c = 91 then let
      val before = peek(bv, p - 1, m)
      val here = (before = 64 || before = 93 || quantifier(bv, m, p + 1, 0)): bool
      val @(q, a1) = scan(bv, m, nb, nm, p + 1, e, (if here then true else st), true, acc)
    in scan(bv, m, nb, nm, q, e, st, inner, a1) end
    else if c >= 48 && c <= 57 then let
      val w = word_stop(bv, m, p + 1)
      val hit = (if st then (if number_wide(bv, m, p, w) then ~float_part(bv, m, w) else false) else false): bool
      val a1 = (if hit then wide_cons(p, w, false, acc) else acc): [j:nat] wide_findings(j)
    in scan(bv, m, nb, nm, w, e, st, inner, a1) end
    else if c = 36 then scan(bv, m, nb, nm, word_stop(bv, m, p + 1), e, st, inner, acc)
    else if is_ident_byte(c) then let
      val w = word_stop(bv, m, p + 1)
      val hit = (if st then (if peek(bv, p - 1, m) = 46 then false else listed(bv, m, p, w, nb, nm, 0)) else false): bool
      val a1 = (if hit then wide_cons(p, w, true, acc) else acc): [j:nat] wide_findings(j)
    in scan(bv, m, nb, nm, w, e, st, inner, a1) end
    else scan(bv, m, nb, nm, p + 1, e, st, inner, acc)
  end

(* The findings of the declarations of bv[p, m), onto acc *)
fun blocks {l,ln:agz}{n,nn:pos}{m:nat | m <= n}{nm:nat | nm <= nn}{p:nat | p <= m}{k:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, nb: !$A.borrow(byte, ln, nn), nm: int nm,
   p: int p, acc: wide_findings(k)): [j:nat] wide_findings(j) =
  if p >= m then acc
  else let
    val e = block_end(bv, m, p)
    val st = static_block(bv, m, p)
    val @(_, a1) = scan(bv, m, nb, nm, p, e, st, false, acc)
  in blocks(bv, m, nb, nm, e, a1) end

(* ============================================================
   A file (wide literal)
   ============================================================ *)

(* The names of the #define constants of 2 to the 29 or more in the file at the NUL-terminated path p,
   each followed by a NUL, onto names (none when it cannot be read) *)
#pub fn wide_names_of_file {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}
  (p: !$A.borrow(byte, lp, np), pm: int pm, names: !$B.builder_v >> $B.builder_v): void

implement wide_names_of_file (p, pm, names) =
  case+ read_whole_m(p, pm) of
  | ~whole_err(_) => ()
  | ~whole_ok(ar, piece, sm, n) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val xs = lex_spans(bv, n, sm)
      val () = $A.drop<byte>(fz, bv)
      val text = $A.thaw<byte>(fz)
      val () = scrub_spans(text, xs)
      val () = spans_free(xs)
      val @(fz2, bv2) = $A.freeze<byte>(text)
      val () = names_in(bv2, n, 0, names)
      val () = $A.drop<byte>(fz2, bv2)
    in whole_free(ar, $A.thaw<byte>(fz2)) end

(* The literals of 2 to the 29 or more in static positions of the file at the NUL-terminated path p, and
   the uses there of the names nb[0, nm), in the file's order (none when it cannot be read) *)
#pub fn wide_uses_of_file {lp,ln:agz}{np,nn:pos}{pm:nat | pm <= np; pm <= 524288}{nm:nat | nm <= nn}
  (p: !$A.borrow(byte, lp, np), pm: int pm, nb: !$A.borrow(byte, ln, nn), nm: int nm): [k:nat] wide_findings(k)

implement wide_uses_of_file (p, pm, nb, nm) =
  case+ read_whole_m(p, pm) of
  | ~whole_err(_) => wide_nil()
  | ~whole_ok(ar, piece, sm, n) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val xs = lex_spans(bv, n, sm)
      val () = $A.drop<byte>(fz, bv)
      val text = $A.thaw<byte>(fz)
      val () = scrub_spans(text, xs)
      val () = spans_free(xs)
      val @(fz2, bv2) = $A.freeze<byte>(text)
      val fs = blocks(bv2, n, nb, nm, 0, wide_nil())
      val () = $A.drop<byte>(fz2, bv2)
      val () = whole_free(ar, $A.thaw<byte>(fz2))
    in wide_rev(fs, wide_nil()) end
