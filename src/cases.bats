(* cases -- no wildcard matches a closed datatype, in a package that asks (keyword: closed-cases) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "helpers.sats"
staload "lexer.sats"
staload "overrides.sats"

(* ============================================================
   The text read: what is not code is blanked (closed-cases)
   ============================================================ *)

(* a[s, e) set to the byte b *)
fun fill_range {l:agz}{o:addr}{m:nat}{s,e:nat | e <= m} .<max(e - s, 0)>.
  (a: !$A.arrx(byte, l, m, o), s: int s, e: int e, b: int): void =
  if s >= e then ()
  else let
    val () = $A.set<byte>(a, s, int2byte0(b))
  in fill_range(a, s + 1, e, b) end

(* a[s, e) made one boundary: byte 1 at s, blanks after it *)
fn bound_range {l:agz}{o:addr}{m:nat}{s,e:nat | e <= m}
  (a: !$A.arrx(byte, l, m, o), s: int s, e: int e): void =
  if s >= e then ()
  else let
    val () = $A.set<byte>(a, s, int2byte0(1))
  in fill_range(a, s + 1, e, 32) end

(* The comments and strings of a #pub declaration's text a[p, e), blanked: mode 0 is code, k > 0 an
   ML comment k deep, -1 a line comment, -2 a C comment, -3 a string *)
fun scrub_text {l:agz}{o:addr}{m:nat}{p,e:nat | p <= e; e <= m} .<e - p>.
  (a: !$A.arrx(byte, l, m, o), p: int p, e: int e, mode: int): void =
  if p >= e then ()
  else let
    val c = byte2int0($A.get<byte>(a, p))
  in
    if p + 1 < e then let
      val d = byte2int0($A.get<byte>(a, p + 1))
    in
      if mode > 0 then
        (if c = 42 && d = 41 then let val () = fill_range(a, p, p + 2, 32) in scrub_text(a, p + 2, e, mode - 1) end
         else if c = 40 && d = 42 then let val () = fill_range(a, p, p + 2, 32) in scrub_text(a, p + 2, e, mode + 1) end
         else let val () = fill_range(a, p, p + 1, 32) in scrub_text(a, p + 1, e, mode) end)
      else if mode = ~1 then
        (if c = 10 then scrub_text(a, p + 1, e, 0)
         else let val () = fill_range(a, p, p + 1, 32) in scrub_text(a, p + 1, e, mode) end)
      else if mode = ~2 then
        (if c = 42 && d = 47 then let val () = fill_range(a, p, p + 2, 32) in scrub_text(a, p + 2, e, 0) end
         else let val () = fill_range(a, p, p + 1, 32) in scrub_text(a, p + 1, e, mode) end)
      else if mode = ~3 then
        (if c = 92 then let val () = fill_range(a, p, p + 2, 48) in scrub_text(a, p + 2, e, mode) end
         else if c = 34 then let val () = fill_range(a, p, p + 1, 48) in scrub_text(a, p + 1, e, 0) end
         else let val () = fill_range(a, p, p + 1, 48) in scrub_text(a, p + 1, e, mode) end)
      else if c = 40 && d = 42 then let val () = fill_range(a, p, p + 2, 32) in scrub_text(a, p + 2, e, 1) end
      else if c = 47 && d = 47 then let val () = fill_range(a, p, p + 2, 32) in scrub_text(a, p + 2, e, ~1) end
      else if c = 47 && d = 42 then let val () = fill_range(a, p, p + 2, 32) in scrub_text(a, p + 2, e, ~2) end
      else if c = 34 then let val () = fill_range(a, p, p + 1, 48) in scrub_text(a, p + 1, e, ~3) end
      else scrub_text(a, p + 1, e, mode)
    end
    else if mode <> 0 then fill_range(a, p, p + 1, 32)
    else ()
  end

(* What one span leaves of the text: code stays, a comment is blanked, a literal becomes digits, and
   what is no expression (a #pub's marker, a #use, a block's begin or end, an $UNSAFE block, C) is
   a boundary *)
fn scrub_span {l:agz}{o:addr}{m:nat} (a: !$A.arrx(byte, l, m, o), sp: !span(m)): void =
  case+ sp of
  | SPass(s, e, verbatim) =>
    if ~verbatim then ()
    else if s >= e then ()
    else let
      val c = byte2int0($A.get<byte>(a, s))
    in if c = 34 || c = 39 then fill_range(a, s, e, 48) else fill_range(a, s, e, 32) end
  | SUse(s, e, _, _, _, _, _) => bound_range(a, s, e)
  | SPub(s, e, restricted, c) =>
    if restricted then bound_range(a, s, e)
    else let
      val () = bound_range(a, s, c)
    in scrub_text(a, c, e, 0) end
  | SQual(_, _, _, _, _, _) => ()
  | SUnsafeBlock(s, e, _, _) => bound_range(a, s, e)
  | SConstruct(_, _) => ()
  | SExtcode(s, e, _, _, _) => bound_range(a, s, e)
  | STarget(s, e, _) => bound_range(a, s, e)
  | SStaload(s, e) => bound_range(a, s, e)
  | STargetBegin(s, e, _) => bound_range(a, s, e)
  | STargetEnd(s, e) => bound_range(a, s, e)
  | SUnittestBegin(s, e, _, _) => bound_range(a, s, e)
  | SUnittestEnd(s, e) => bound_range(a, s, e)
  | SDeprecated(s, e, _, _) => bound_range(a, s, e)
  | SShareBegin(s, e) => bound_range(a, s, e)
  | SShareEnd(s, e) => bound_range(a, s, e)
  | SLexError(_, _, _, _, _) => ()

(* The text of a file with its comments blanked and its strings and characters made digits, as
   closed-cases and wide literal read it *)
#pub fun scrub_spans {l:agz}{o:addr}{m:nat}{k:nat} (a: !$A.arrx(byte, l, m, o), xs: !spans(m, k)): void

implement scrub_spans (a, xs) = let
  fun loop {l:agz}{o:addr}{m:nat}{k:nat} .<k>. (a: !$A.arrx(byte, l, m, o), xs: !spans(m, k)): void =
    case+ xs of
    | spans_nil() => ()
    | spans_cons(sp, tl) => let
        val () = scrub_span(a, sp)
      in loop(a, tl) end
in loop(a, xs) end

(* ============================================================
   Tokens of the blanked text (closed-cases)
   ============================================================ *)

(* What a token is: a word, a $qualified name, ( , another opener ([ or {), a closer, |, an arrow
   (=> =>> =/=> =/=>>), a separator (, or ;), a boundary (or the end), or any other mark or number *)
datatype token = Word | Qualified | Open | OpenOther | Close | Bar | Arrow | Separator | Boundary | Other

fn rb {l:agz}{n:pos}{p:nat | p < n} (bv: !$A.borrow(byte, l, n), p: int p): int =
  byte2int0($A.read<byte>(bv, p))

fn is_word_start (c: int): bool =
  (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c = 95

fun skip_blank {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p <= q; q <= m] int q =
  if p >= m then p
  else let
    val c = rb(bv, p)
  in if c = 32 || c = 9 || c = 10 || c = 13 then skip_blank(bv, m, p + 1) else p end

fun word_stop {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p <= q; q <= m] int q =
  if p >= m then p
  else let
    val c = rb(bv, p)
  in if is_ident_byte(c) || c = 39 then word_stop(bv, m, p + 1) else p end

(* The end of a qualified name $A or $A.member whose $ is just before p *)
fn qualified_stop {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [q:nat | p <= q; q <= m] int q = let
  val q1 = word_stop(bv, m, p)
in
  if q1 + 1 < m then
    (if rb(bv, q1) = 46 then (if is_word_start(rb(bv, q1 + 1)) then word_stop(bv, m, q1 + 1) else q1) else q1)
  else q1
end

(* The token of an = at s: an arrow, or another mark *)
fn arrow_at {l:agz}{n:pos}{m:nat | m <= n}{s:nat | s < m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s): [e:nat | s < e; e <= m] @(token, int e) =
  if s + 1 < m then
    (if rb(bv, s + 1) = 62 then
       (if s + 2 < m then (if rb(bv, s + 2) = 62 then @(Arrow(), s + 3) else @(Arrow(), s + 2))
        else @(Arrow(), s + 2))
     else if s + 3 < m then
       (if rb(bv, s + 1) = 47 then
          (if rb(bv, s + 2) = 61 then
             (if rb(bv, s + 3) = 62 then
                (if s + 4 < m then (if rb(bv, s + 4) = 62 then @(Arrow(), s + 5) else @(Arrow(), s + 4))
                 else @(Arrow(), s + 4))
              else @(Other(), s + 1))
           else @(Other(), s + 1))
        else @(Other(), s + 1))
     else @(Other(), s + 1))
  else @(Other(), s + 1)

(* The token at or after p, below m: its kind, start and end (a boundary at m when only blanks are left) *)
fn next_token {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p < m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p)
  : [s,e:nat | p <= s; s <= e; p < e; e <= m] @(token, int s, int e) = let
  val s = skip_blank(bv, m, p)
in
  if s >= m then @(Boundary(), m, m)
  else let
    val c = rb(bv, s)
  in
    if is_word_start(c) then (let val e = word_stop(bv, m, s + 1) in @(Word(), s, e) end)
    else if c >= 48 && c <= 57 then (let val e = word_stop(bv, m, s + 1) in @(Other(), s, e) end)
    else if c = 36 then (let val e = qualified_stop(bv, m, s + 1) in @(Qualified(), s, e) end)
    else if c = 1 then @(Boundary(), s, s + 1)
    else if c = 40 then @(Open(), s, s + 1)
    else if c = 91 || c = 123 then @(OpenOther(), s, s + 1)
    else if c = 41 || c = 93 || c = 125 then @(Close(), s, s + 1)
    else if c = 44 || c = 59 then @(Separator(), s, s + 1)
    else if c = 124 then
      (if s + 1 < m then (if rb(bv, s + 1) = 124 then @(Other(), s, s + 2) else @(Bar(), s, s + 1))
       else @(Bar(), s, s + 1))
    else if c = 61 then let
      val @(t, e) = arrow_at(bv, m, s)
    in @(t, s, e) end
    else @(Other(), s, s + 1)
  end
end

(* What a word is to the reading: case, of, a datatype keyword, and, when, an opener that end closes
   (let, begin, local), end, if, then, else, a word that begins another declaration or ends an
   expression (val, fun, implement, in, where, ...), or none of these *)
datatype keyword = KeyCase | KeyOf | KeyData | KeyAnd | KeyWhen | KeyOpen | KeyEnd | KeyIf | KeyThen | KeyElse | KeyStop | KeyNone

(* src[s, e) is the word w[0, k) *)
fn spells {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}{k:pos | k <= 16}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e, w: &(@[char][k]), k: int k): bool =
  if e - s <> k then false else lit_at(bv, s, m, w, k)

fn keyword_short {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e): keyword = let
  var of_w = @[char][2]('o', 'f')
  var if_w = @[char][2]('i', 'f')
  var fn_w = @[char][2]('f', 'n')
  var in_w = @[char][2]('i', 'n')
  var and_w = @[char][3]('a', 'n', 'd')
  var end_w = @[char][3]('e', 'n', 'd')
  var let_w = @[char][3]('l', 'e', 't')
  var val_w = @[char][3]('v', 'a', 'l')
  var var_w = @[char][3]('v', 'a', 'r')
  var fun_w = @[char][3]('f', 'u', 'n')
  var fnx_w = @[char][3]('f', 'n', 'x')
  var case_w = @[char][4]('c', 'a', 's', 'e')
  var when_w = @[char][4]('w', 'h', 'e', 'n')
  var then_w = @[char][4]('t', 'h', 'e', 'n')
  var else_w = @[char][4]('e', 'l', 's', 'e')
  var prfn_w = @[char][4]('p', 'r', 'f', 'n')
in
  if spells(bv, m, s, e, of_w, 2) then KeyOf()
  else if spells(bv, m, s, e, if_w, 2) then KeyIf()
  else if spells(bv, m, s, e, fn_w, 2) then KeyStop()
  else if spells(bv, m, s, e, in_w, 2) then KeyStop()
  else if spells(bv, m, s, e, and_w, 3) then KeyAnd()
  else if spells(bv, m, s, e, end_w, 3) then KeyEnd()
  else if spells(bv, m, s, e, let_w, 3) then KeyOpen()
  else if spells(bv, m, s, e, val_w, 3) then KeyStop()
  else if spells(bv, m, s, e, var_w, 3) then KeyStop()
  else if spells(bv, m, s, e, fun_w, 3) then KeyStop()
  else if spells(bv, m, s, e, fnx_w, 3) then KeyStop()
  else if spells(bv, m, s, e, case_w, 4) then KeyCase()
  else if spells(bv, m, s, e, when_w, 4) then KeyWhen()
  else if spells(bv, m, s, e, then_w, 4) then KeyThen()
  else if spells(bv, m, s, e, else_w, 4) then KeyElse()
  else if spells(bv, m, s, e, prfn_w, 4) then KeyStop()
  else KeyNone()
end

fn keyword_middle {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e): keyword = let
  var begin_w = @[char][5]('b', 'e', 'g', 'i', 'n')
  var local_w = @[char][5]('l', 'o', 'c', 'a', 'l')
  var prfun_w = @[char][5]('p', 'r', 'f', 'u', 'n')
  var praxi_w = @[char][5]('p', 'r', 'a', 'x', 'i')
  var where_w = @[char][5]('w', 'h', 'e', 'r', 'e')
  var extern_w = @[char][6]('e', 'x', 't', 'e', 'r', 'n')
  var assume_w = @[char][6]('a', 's', 's', 'u', 'm', 'e')
  var macdef_w = @[char][6]('m', 'a', 'c', 'd', 'e', 'f')
  var stadef_w = @[char][6]('s', 't', 'a', 'd', 'e', 'f')
  var typedef_w = @[char][7]('t', 'y', 'p', 'e', 'd', 'e', 'f')
  var staload_w = @[char][7]('s', 't', 'a', 'l', 'o', 'a', 'd')
  var dynload_w = @[char][7]('d', 'y', 'n', 'l', 'o', 'a', 'd')
  var sortdef_w = @[char][7]('s', 'o', 'r', 't', 'd', 'e', 'f')
  var abstype_w = @[char][7]('a', 'b', 's', 't', 'y', 'p', 'e')
  var absview_w = @[char][7]('a', 'b', 's', 'v', 'i', 'e', 'w')
  var absprop_w = @[char][7]('a', 'b', 's', 'p', 'r', 'o', 'p')
  var implmnt_w = @[char][7]('i', 'm', 'p', 'l', 'm', 'n', 't')
  var propdef_w = @[char][7]('p', 'r', 'o', 'p', 'd', 'e', 'f')
  var viewdef_w = @[char][7]('v', 'i', 'e', 'w', 'd', 'e', 'f')
in
  if spells(bv, m, s, e, begin_w, 5) then KeyOpen()
  else if spells(bv, m, s, e, local_w, 5) then KeyOpen()
  else if spells(bv, m, s, e, prfun_w, 5) then KeyStop()
  else if spells(bv, m, s, e, praxi_w, 5) then KeyStop()
  else if spells(bv, m, s, e, where_w, 5) then KeyStop()
  else if spells(bv, m, s, e, extern_w, 6) then KeyStop()
  else if spells(bv, m, s, e, assume_w, 6) then KeyStop()
  else if spells(bv, m, s, e, macdef_w, 6) then KeyStop()
  else if spells(bv, m, s, e, stadef_w, 6) then KeyStop()
  else if spells(bv, m, s, e, typedef_w, 7) then KeyStop()
  else if spells(bv, m, s, e, staload_w, 7) then KeyStop()
  else if spells(bv, m, s, e, dynload_w, 7) then KeyStop()
  else if spells(bv, m, s, e, sortdef_w, 7) then KeyStop()
  else if spells(bv, m, s, e, abstype_w, 7) then KeyStop()
  else if spells(bv, m, s, e, absview_w, 7) then KeyStop()
  else if spells(bv, m, s, e, absprop_w, 7) then KeyStop()
  else if spells(bv, m, s, e, implmnt_w, 7) then KeyStop()
  else if spells(bv, m, s, e, propdef_w, 7) then KeyStop()
  else if spells(bv, m, s, e, viewdef_w, 7) then KeyStop()
  else KeyNone()
end

fn keyword_long {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e): keyword = let
  var datatype_w = @[char][8]('d', 'a', 't', 'a', 't', 'y', 'p', 'e')
  var vtypedef_w = @[char][8]('v', 't', 'y', 'p', 'e', 'd', 'e', 'f')
  var absvtype_w = @[char][8]('a', 'b', 's', 'v', 't', 'y', 'p', 'e')
  var dataprop_w = @[char][8]('d', 'a', 't', 'a', 'p', 'r', 'o', 'p')
  var dataview_w = @[char][8]('d', 'a', 't', 'a', 'v', 'i', 'e', 'w')
  var overload_w = @[char][8]('o', 'v', 'e', 'r', 'l', 'o', 'a', 'd')
  var datavtype_w = @[char][9]('d', 'a', 't', 'a', 'v', 't', 'y', 'p', 'e')
  var implement_w = @[char][9]('i', 'm', 'p', 'l', 'e', 'm', 'e', 'n', 't')
  var exception_w = @[char][9]('e', 'x', 'c', 'e', 'p', 't', 'i', 'o', 'n')
  var primplement_w = @[char][11]('p', 'r', 'i', 'm', 'p', 'l', 'e', 'm', 'e', 'n', 't')
  var viewtypedef_w = @[char][11]('v', 'i', 'e', 'w', 't', 'y', 'p', 'e', 'd', 'e', 'f')
  var dataviewtype_w = @[char][12]('d', 'a', 't', 'a', 'v', 'i', 'e', 'w', 't', 'y', 'p', 'e')
in
  if spells(bv, m, s, e, datatype_w, 8) then KeyData()
  else if spells(bv, m, s, e, datavtype_w, 9) then KeyData()
  else if spells(bv, m, s, e, dataviewtype_w, 12) then KeyData()
  else if spells(bv, m, s, e, vtypedef_w, 8) then KeyStop()
  else if spells(bv, m, s, e, absvtype_w, 8) then KeyStop()
  else if spells(bv, m, s, e, dataprop_w, 8) then KeyStop()
  else if spells(bv, m, s, e, dataview_w, 8) then KeyStop()
  else if spells(bv, m, s, e, overload_w, 8) then KeyStop()
  else if spells(bv, m, s, e, implement_w, 9) then KeyStop()
  else if spells(bv, m, s, e, exception_w, 9) then KeyStop()
  else if spells(bv, m, s, e, primplement_w, 11) then KeyStop()
  else if spells(bv, m, s, e, viewtypedef_w, 11) then KeyStop()
  else KeyNone()
end

fn keyword_of {l:agz}{n:pos}{m:nat | m <= n}{s,e:nat | s <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s, e: int e): keyword =
  if e - s <= 4 then keyword_short(bv, m, s, e)
  else if e - s <= 7 then keyword_middle(bv, m, s, e)
  else keyword_long(bv, m, s, e)

(* Whether the word src[s, e) is _ *)
fn is_underscore {l:agz}{n:pos}{s,e:nat | s <= e; e <= n}
  (bv: !$A.borrow(byte, l, n), s: int s, e: int e): bool =
  if e - s <> 1 then false
  else if s < e then rb(bv, s) = 95
  else false

(* The start of the closer of the group open at p (depth deep), or of the boundary that cuts it *)
fun close_of {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Open() => close_of(bv, m, b, depth + 1)
    | OpenOther() => close_of(bv, m, b, depth + 1)
    | Close() => if depth <= 0 then a else close_of(bv, m, b, depth - 1)
    | Boundary() => a
    | Word() => close_of(bv, m, b, depth)
    | Qualified() => close_of(bv, m, b, depth)
    | Bar() => close_of(bv, m, b, depth)
    | Arrow() => close_of(bv, m, b, depth)
    | Separator() => close_of(bv, m, b, depth)
    | Other() => close_of(bv, m, b, depth)
  end

(* Past the closer that starts at r (r itself at the end) *)
fn past {m:nat}{r:nat | r <= m} (m: int m, r: int r): [q:nat | r <= q; q <= m] int q =
  if r < m then r + 1 else r

(* The start of the separator (, ; or |) or closer that ends the element starting at p *)
fun elem_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Open() => elem_end(bv, m, b, depth + 1)
    | OpenOther() => elem_end(bv, m, b, depth + 1)
    | Close() => if depth <= 0 then a else elem_end(bv, m, b, depth - 1)
    | Separator() => if depth <= 0 then a else elem_end(bv, m, b, depth)
    | Bar() => if depth <= 0 then a else elem_end(bv, m, b, depth)
    | Boundary() => a
    | Word() => elem_end(bv, m, b, depth)
    | Qualified() => elem_end(bv, m, b, depth)
    | Arrow() => elem_end(bv, m, b, depth)
    | Other() => elem_end(bv, m, b, depth)
  end

(* Whether the elements of src[p, m) are split by a | (a proof part) *)
fun has_bar {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int): bool =
  if p >= m then false
  else let
    val @(t, _, b) = next_token(bv, m, p)
  in
    case+ t of
    | Open() => has_bar(bv, m, b, depth + 1)
    | OpenOther() => has_bar(bv, m, b, depth + 1)
    | Close() => has_bar(bv, m, b, depth - 1)
    | Bar() => if depth <= 0 then true else has_bar(bv, m, b, depth)
    | Boundary() => false
    | Word() => has_bar(bv, m, b, depth)
    | Qualified() => has_bar(bv, m, b, depth)
    | Arrow() => has_bar(bv, m, b, depth)
    | Separator() => has_bar(bv, m, b, depth)
    | Other() => has_bar(bv, m, b, depth)
  end

(* ============================================================
   Names (closed-cases)
   ============================================================ *)

fun bytes_same {la:agz}{z:pos}{l:agz}{n:pos}{a:nat | a + z <= n}{i:nat | i <= z} .<z - i>.
  (x: !$A.arr(byte, la, z), bv: !$A.borrow(byte, l, n), a: int a, z: int z, i: int i): bool =
  if i >= z then true
  else if byte2int0($A.get<byte>(x, i)) = rb(bv, a + i) then bytes_same(x, bv, a, z, i + 1)
  else false

(* Whether the name is the text src[a, b) *)
fn name_is {l:agz}{n:pos}{a,b:nat | a <= b; b <= n}
  (name: !name_bytes, bv: !$A.borrow(byte, l, n), a: int a, b: int b): bool = let
  val+ @NameBytes(x, z) = name
  val r = (if z = b - a then bytes_same(x, bv, a, z, 0) else false): bool
  prval () = fold@(name)
in r end

fun arrs_same {la,lb:agz}{z:pos}{i:nat | i <= z} .<z - i>.
  (x: !$A.arr(byte, la, z), y: !$A.arr(byte, lb, z), z: int z, i: int i): bool =
  if i >= z then true
  else if byte2int0($A.get<byte>(x, i)) = byte2int0($A.get<byte>(y, i)) then arrs_same(x, y, z, i + 1)
  else false

fn names_same (p: !name_bytes, q: !name_bytes): bool = let
  val+ @NameBytes(x, zx) = p
  val+ @NameBytes(y, zy) = q
  val r = (if zx = zy then arrs_same(x, y, zx, 0) else false): bool
  prval () = fold@(p)
  prval () = fold@(q)
in r end

fun arr_copy {la,lb:agz}{z:pos}{i:nat | i <= z} .<z - i>.
  (x: !$A.arr(byte, la, z), y: !$A.arr(byte, lb, z), z: int z, i: int i): void =
  if i >= z then ()
  else let
    val () = $A.set<byte>(y, i, $A.get<byte>(x, i))
  in arr_copy(x, y, z, i + 1) end

fn name_copy (p: !name_bytes): name_bytes = let
  val+ @NameBytes(x, z) = p
  val y = $A.alloc<byte>(z)
  val () = arr_copy(x, y, z, 0)
  val size = z
  prval () = fold@(p)
in NameBytes(y, size) end

(* The name src[a, b): absent when empty or past the allocation's bound *)
fn name_at {l:agz}{n:pos}{m:nat | m <= n}{a,b:nat | a <= b; b <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, a: int a, b: int b): maybe_name =
  if b - a <= 1048576 then name_of_range(bv, m, a, b, false) else NameAbsent()

fn maybe_free (x: maybe_name): void =
  case+ x of
  | ~NameAbsent() => ()
  | ~NameHere(nm) => name_bytes_free(nm)

(* ============================================================
   The constructors of the package's datatypes (closed-cases)
   ============================================================ *)

#pub datavtype heads(int) =
  | heads_nil(0) of ()
  | {k:nat} heads_cons(k + 1) of (maybe_name, heads(k))

(* each constructor of a datatype, datavtype or dataviewtype the package declares: its name, its
   datatype's name, and the head of each field's type *)
#pub datavtype ctors(int) =
  | ctors_nil(0) of ()
  | {k,h:nat} ctors_cons(k + 1) of (name_bytes, name_bytes, heads(h), ctors(k))

fun heads_free {k:nat} .<k>. (hs: heads(k)): void =
  case+ hs of
  | ~heads_nil() => ()
  | ~heads_cons(x, tl) => let val () = maybe_free(x) in heads_free(tl) end

#pub fun ctors_free {k:nat} (t: ctors(k)): void

implement ctors_free (t) = let
  fun loop {k:nat} .<k>. (t: ctors(k)): void =
    case+ t of
    | ~ctors_nil() => ()
    | ~ctors_cons(c, d, hs, tl) => let
        val () = name_bytes_free(c)
        val () = name_bytes_free(d)
        val () = heads_free(hs)
      in loop(tl) end
in loop(t) end

(* A copy of the head of field i *)
fun heads_nth {k:nat} .<k>. (hs: !heads(k), i: int): maybe_name =
  case+ hs of
  | heads_nil() => NameAbsent()
  | heads_cons(x, tl) =>
    if i > 0 then heads_nth(tl, i - 1)
    else (case+ x of
      | NameAbsent() => NameAbsent()
      | NameHere(nm) => NameHere(name_copy(nm)))

(* A copy of the datatype of the constructor src[a, b) *)
fun ctor_datatype {k:nat}{l:agz}{n:pos}{a,b:nat | a <= b; b <= n} .<k>.
  (t: !ctors(k), bv: !$A.borrow(byte, l, n), a: int a, b: int b): maybe_name =
  case+ t of
  | ctors_nil() => NameAbsent()
  | ctors_cons(c, d, _, tl) =>
    if name_is(c, bv, a, b) then NameHere(name_copy(d)) else ctor_datatype(tl, bv, a, b)

(* A copy of the head of field i of the constructor src[a, b) *)
fun ctor_field {k:nat}{l:agz}{n:pos}{a,b:nat | a <= b; b <= n} .<k>.
  (t: !ctors(k), bv: !$A.borrow(byte, l, n), a: int a, b: int b, i: int): maybe_name =
  case+ t of
  | ctors_nil() => NameAbsent()
  | ctors_cons(c, _, hs, tl) =>
    if name_is(c, bv, a, b) then heads_nth(hs, i) else ctor_field(tl, bv, a, b, i)

(* Whether the package declares a datatype of the name *)
fun is_datatype {k:nat} .<k>. (t: !ctors(k), name: !name_bytes): bool =
  case+ t of
  | ctors_nil() => false
  | ctors_cons(_, d, _, tl) => if names_same(d, name) then true else is_datatype(tl, name)

(* The head of the element src[p, e): its first word, absent for a qualified or other type *)
fun elem_head {l:agz}{n:pos}{m:nat | m <= n}{p,e:nat | p <= e; e <= m} .<e - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, e: int e): maybe_name =
  if p >= e then NameAbsent()
  else let
    val @(t, a, b) = next_token(bv, e, p)
  in
    case+ t of
    | Word() => name_at(bv, m, a, b)
    | Other() => elem_head(bv, m, b, e)
    | Qualified() => NameAbsent()
    | Open() => NameAbsent()
    | OpenOther() => NameAbsent()
    | Close() => NameAbsent()
    | Bar() => NameAbsent()
    | Arrow() => NameAbsent()
    | Separator() => NameAbsent()
    | Boundary() => NameAbsent()
  end

(* The heads of the fields src[p, e), split at the separators *)
fun field_heads {l:agz}{n:pos}{m:nat | m <= n}{p,e:nat | p <= e; e <= m} .<e - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, e: int e): [k:nat] heads(k) =
  if p >= e then heads_nil()
  else let
    val r = elem_end(bv, e, p, 0)
    val x = elem_head(bv, m, p, r)
  in
    if r >= e then heads_cons(x, heads_nil())
    else heads_cons(x, field_heads(bv, m, r + 1, e))
  end

(* The end of a single field's type that starts at p: the | , boundary or declaration that follows it *)
fun type_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Open() => type_end(bv, m, b, depth + 1)
    | OpenOther() => type_end(bv, m, b, depth + 1)
    | Close() => if depth <= 0 then a else type_end(bv, m, b, depth - 1)
    | Bar() => if depth <= 0 then a else type_end(bv, m, b, depth)
    | Boundary() => a
    | Word() =>
      if depth > 0 then type_end(bv, m, b, depth)
      else (case+ keyword_of(bv, m, a, b) of
        | KeyNone() => type_end(bv, m, b, depth)
        | KeyCase() => a | KeyOf() => a | KeyData() => a | KeyAnd() => a | KeyWhen() => a
        | KeyOpen() => a | KeyEnd() => a | KeyIf() => a | KeyThen() => a | KeyElse() => a | KeyStop() => a)
    | Qualified() => type_end(bv, m, b, depth)
    | Arrow() => type_end(bv, m, b, depth)
    | Separator() => type_end(bv, m, b, depth)
    | Other() => type_end(bv, m, b, depth)
  end

(* The position after the = of a datatype's head that starts at p, or false *)
fun after_equals {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [r:nat | p <= r; r <= m] @(bool, int r) =
  if p >= m then @(false, p)
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Open() => after_equals(bv, m, past(m, close_of(bv, m, b, 0)))
    | OpenOther() => after_equals(bv, m, past(m, close_of(bv, m, b, 0)))
    | Other() => if peek(bv, a, m) = 61 then @(true, b) else after_equals(bv, m, b)
    | Word() => after_equals(bv, m, b)
    | Qualified() => @(false, b)
    | Close() => @(false, b)
    | Bar() => @(false, b)
    | Arrow() => @(false, b)
    | Separator() => @(false, b)
    | Boundary() => @(false, b)
  end

(* The fields of a constructor whose name ends at p: their heads, and where the constructor ends *)
fn ctor_fields {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [k:nat][r:nat | p <= r; r <= m] @(heads(k), int r) =
  if p >= m then @(heads_nil(), p)
  else let
    val @(t, a, b) = next_token(bv, m, p)
    (* an index list after the name: con(i) of ... *)
    val q = (case+ t of
      | Open() => past(m, close_of(bv, m, b, 0))
      | Word() => p | Qualified() => p | OpenOther() => p | Close() => p | Bar() => p
      | Arrow() => p | Separator() => p | Boundary() => p | Other() => p): [q:nat | p <= q; q <= m] int q
  in
    if q >= m then @(heads_nil(), q)
    else let
      val @(t2, a2, b2) = next_token(bv, m, q)
      var of_w = @[char][2]('o', 'f')
      val is_of = (case+ t2 of
        | Word() => spells(bv, m, a2, b2, of_w, 2)
        | Qualified() => false | Open() => false | OpenOther() => false | Close() => false | Bar() => false
        | Arrow() => false | Separator() => false | Boundary() => false | Other() => false): bool
    in
      if ~is_of then @(heads_nil(), q)
      else if b2 >= m then @(heads_nil(), b2)
      else let
        val @(t3, a3, b3) = next_token(bv, m, b2)
      in
        case+ t3 of
        | Open() => let
            val c = close_of(bv, m, b3, 0)
            val hs = (if has_bar(bv, c, b3, 0) then heads_nil() else field_heads(bv, m, b3, c)): [k:nat] heads(k)
            val r = past(m, c)
          in @(hs, r) end
        | Word() => let
            val x = name_at(bv, m, a3, b3)
            val r = type_end(bv, m, b3, 0)
          in @(heads_cons(x, heads_nil()), r) end
        | Qualified() => let val r = type_end(bv, m, b3, 0) in @(heads_cons(NameAbsent(), heads_nil()), r) end
        | OpenOther() => let val r = type_end(bv, m, b2, 0) in @(heads_nil(), r) end
        | Close() => @(heads_nil(), b2) | Bar() => @(heads_nil(), b2) | Arrow() => @(heads_nil(), b2)
        | Separator() => @(heads_nil(), b2) | Boundary() => @(heads_nil(), b2)
        | Other() => let val r = type_end(bv, m, b2, 0) in @(heads_nil(), r) end
      end
    end
  end

(* The datatypes of the declaration whose keyword ends at p, onto acc: its name, then its
   constructors (read_ctors), and the datatype after an and *)
fun read_declaration {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k:nat} .<m - p, 1>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, acc: ctors(k)): [k2:nat] ctors(k2) =
  if p >= m then acc
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Word() => let
        val @(found, q) = after_equals(bv, m, b)
      in
        if ~found then acc
        else (case+ name_at(bv, m, a, b) of
          | ~NameAbsent() => acc
          | ~NameHere(d) => let
              val @(acc2, r) = read_ctors(bv, m, q, d, acc)
            in read_declaration_next(bv, m, r, acc2) end)
      end
    | Qualified() => acc | Open() => acc | OpenOther() => acc | Close() => acc | Bar() => acc
    | Arrow() => acc | Separator() => acc | Boundary() => acc | Other() => acc
  end

(* After the constructors that end at p: the datatype after an and, or nothing *)
and read_declaration_next {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k:nat} .<m - p, 1>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, acc: ctors(k)): [k2:nat] ctors(k2) =
  if p >= m then acc
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Word() => (case+ keyword_of(bv, m, a, b) of
        | KeyAnd() => read_declaration(bv, m, b, acc)
        | KeyNone() => acc | KeyCase() => acc | KeyOf() => acc | KeyData() => acc | KeyWhen() => acc
        | KeyOpen() => acc | KeyEnd() => acc | KeyIf() => acc | KeyThen() => acc | KeyElse() => acc | KeyStop() => acc)
    | Qualified() => acc | Open() => acc | OpenOther() => acc | Close() => acc | Bar() => acc
    | Arrow() => acc | Separator() => acc | Boundary() => acc | Other() => acc
  end

(* The constructors of the datatype d from p, onto acc; where they end *)
and read_ctors {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k:nat} .<m - p, 1>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, d: name_bytes, acc: ctors(k))
  : [k2:nat][r:nat | p <= r; r <= m] @(ctors(k2), int r) =
  if p >= m then let val () = name_bytes_free(d) in @(acc, p) end
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Bar() => read_ctors_from(bv, m, p, b, d, acc)
    | OpenOther() => read_ctors_from(bv, m, p, past(m, close_of(bv, m, b, 0)), d, acc)
    | Word() => (case+ keyword_of(bv, m, a, b) of
        | KeyNone() => let
            val @(hs, r) = ctor_fields(bv, m, b)
          in
            case+ name_at(bv, m, a, b) of
            | ~NameAbsent() => let val () = heads_free(hs) in read_ctors_from(bv, m, p, r, d, acc) end
            | ~NameHere(c) => read_ctors_from(bv, m, p, r, d, ctors_cons(c, name_copy(d), hs, acc))
          end
        | KeyCase() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyOf() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyData() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyAnd() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyWhen() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyOpen() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyEnd() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyIf() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyThen() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyElse() => let val () = name_bytes_free(d) in @(acc, a) end
        | KeyStop() => let val () = name_bytes_free(d) in @(acc, a) end)
    | Qualified() => let val () = name_bytes_free(d) in @(acc, a) end
    | Open() => let val () = name_bytes_free(d) in @(acc, a) end
    | Close() => let val () = name_bytes_free(d) in @(acc, a) end
    | Arrow() => let val () = name_bytes_free(d) in @(acc, a) end
    | Separator() => let val () = name_bytes_free(d) in @(acc, a) end
    | Boundary() => let val () = name_bytes_free(d) in @(acc, a) end
    | Other() => let val () = name_bytes_free(d) in @(acc, a) end
  end

(* read_ctors from q, which is past p *)
and read_ctors_from {l:agz}{n:pos}{m:nat | m <= n}{p,q:nat | p <= q; q <= m}{k:nat} .<m - p, 0>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, q: int q, d: name_bytes, acc: ctors(k))
  : [k2:nat][r:nat | p <= r; r <= m] @(ctors(k2), int r) =
  if q > p then read_ctors(bv, m, q, d, acc)
  else let val () = name_bytes_free(d) in @(acc, q) end

(* The datatypes declared in src[p, m), onto acc *)
fun scan_datatypes {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, acc: ctors(k)): [k2:nat] ctors(k2) =
  if p >= m then acc
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Word() => (case+ keyword_of(bv, m, a, b) of
        | KeyData() => scan_datatypes(bv, m, b, read_declaration(bv, m, b, acc))
        | KeyNone() => scan_datatypes(bv, m, b, acc) | KeyCase() => scan_datatypes(bv, m, b, acc)
        | KeyOf() => scan_datatypes(bv, m, b, acc) | KeyAnd() => scan_datatypes(bv, m, b, acc)
        | KeyWhen() => scan_datatypes(bv, m, b, acc) | KeyOpen() => scan_datatypes(bv, m, b, acc)
        | KeyEnd() => scan_datatypes(bv, m, b, acc) | KeyIf() => scan_datatypes(bv, m, b, acc)
        | KeyThen() => scan_datatypes(bv, m, b, acc) | KeyElse() => scan_datatypes(bv, m, b, acc)
        | KeyStop() => scan_datatypes(bv, m, b, acc))
    | Qualified() => scan_datatypes(bv, m, b, acc) | Open() => scan_datatypes(bv, m, b, acc)
    | OpenOther() => scan_datatypes(bv, m, b, acc) | Close() => scan_datatypes(bv, m, b, acc)
    | Bar() => scan_datatypes(bv, m, b, acc) | Arrow() => scan_datatypes(bv, m, b, acc)
    | Separator() => scan_datatypes(bv, m, b, acc) | Boundary() => scan_datatypes(bv, m, b, acc)
    | Other() => scan_datatypes(bv, m, b, acc)
  end

(* ============================================================
   The cases (closed-cases)
   ============================================================ *)

(* each wildcard found: where its _ is, and the closed datatype it matches *)
#pub datavtype findings(int) =
  | findings_nil(0) of ()
  | {k:nat} findings_cons(k + 1) of (pos_t, name_bytes, findings(k))

#pub fun findings_free {k:nat} (fs: findings(k)): void

implement findings_free (fs) = let
  fun loop {k:nat} .<k>. (fs: findings(k)): void =
    case+ fs of
    | ~findings_nil() => ()
    | ~findings_cons(_, nm, tl) => let val () = name_bytes_free(nm) in loop(tl) end
in loop(fs) end

fun findings_rev {k,j:nat} .<k>. (fs: findings(k), acc: findings(j)): findings(k + j) =
  case+ fs of
  | ~findings_nil() => acc
  | ~findings_cons(at, nm, tl) => findings_rev(tl, findings_cons(at, nm, acc))

(* The constructors an arm names, each with its place among the tuples of the pattern (0 the whole) *)
datavtype named(n:int, int) =
  | named_nil(n, 0) of ()
  | {k:nat}{a,b:nat | a <= b; b <= n} named_cons(n, k + 1) of (int, int a, int b, named(n, k))

(* The wildcards of the arms, each with its place *)
datavtype wilds(int) =
  | wilds_nil(0) of ()
  | {k:nat} wilds_cons(k + 1) of (int, pos_t, wilds(k))

fun named_free {n:int}{k:nat} .<k>. (xs: named(n, k)): void =
  case+ xs of
  | ~named_nil() => ()
  | ~named_cons(_, _, _, tl) => named_free(tl)

fun wilds_free {k:nat} .<k>. (xs: wilds(k)): void =
  case+ xs of
  | ~wilds_nil() => ()
  | ~wilds_cons(_, _, tl) => wilds_free(tl)

(* What a case's arms have shown so far *)
datavtype seen(n:int) =
  | {a,b,c:nat} Seen(n) of (named(n, a), wilds(b), findings(c))

(* The place of element i of the tuple at place path: none (~1) past six levels or fifteen elements *)
fn child (path: int, i: int): int =
  if path < 0 then ~1
  else if path >= 1048576 then ~1
  else if i >= 15 then ~1
  else path * 16 + i + 1

(* Where the _ that is the whole of src[p, e) is, or ~1 *)
fn lone_underscore {l:agz}{n:pos}{p,e:nat | p <= e; e <= n}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e): pos_t =
  if p >= e then ~1
  else let
    val @(t, a, b) = next_token(bv, e, p)
  in
    case+ t of
    | Word() => if is_underscore(bv, a, b) then (if skip_blank(bv, e, b) >= e then a else ~1) else ~1
    | Qualified() => ~1 | Open() => ~1 | OpenOther() => ~1 | Close() => ~1 | Bar() => ~1
    | Arrow() => ~1 | Separator() => ~1 | Boundary() => ~1 | Other() => ~1
  end

(* What the elements of a pattern's group are: a tuple at a place, the lone argument of a constructor
   (its name), or the arguments of another or of several *)
datavtype group(n:int) =
  | InTuple(n) of int
  | {a,b:nat | a <= b; b <= n} OfConstructor(n) of (int a, int b)
  | OfOther(n) of ()

(* seen, with the _ at u, field i of the constructor src[a, b), when the field is a closed datatype *)
fn field_wildcard {l:agz}{n:pos}{k:nat}{a,b:nat | a <= b; b <= n}
  (bv: !$A.borrow(byte, l, n), a: int a, b: int b, i: int, u: pos_t, table: !ctors(k), acc: seen(n)): seen(n) =
  case+ ctor_field(table, bv, a, b, i) of
  | ~NameAbsent() => acc
  | ~NameHere(h) =>
    if is_datatype(table, h) then let
      val+ ~Seen(xs, ws, fs) = acc
    in Seen(xs, ws, findings_cons(u, h, fs)) end
    else let val () = name_bytes_free(h) in acc end

(* Past the static arguments {...} that follow a constructor's name at p *)
fun skip_statics {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (bv: !$A.borrow(byte, l, n), e: int e, p: int p): [q:nat | p <= q; q <= e] int q =
  if p >= e then p
  else let
    val @(t, _, b) = next_token(bv, e, p)
  in
    case+ t of
    | OpenOther() => skip_statics(bv, e, past(e, close_of(bv, e, b, 0)))
    | Word() => p | Qualified() => p | Open() => p | Close() => p | Bar() => p
    | Arrow() => p | Separator() => p | Boundary() => p | Other() => p
  end

fn group_free {n:int} (g: group(n)): void =
  case+ g of
  | ~InTuple(_) => ()
  | ~OfConstructor(_, _) => ()
  | ~OfOther() => ()

(* The pattern src[s, e) at place path: the constructors it names and its wildcards *)
fun walk {l:agz}{n:pos}{k:nat}{s,e:nat | s <= e; e <= n} .<e - s, 0>.
  (bv: !$A.borrow(byte, l, n), s: int s, e: int e, path: int, table: !ctors(k), acc: seen(n)): seen(n) =
  if s >= e then acc
  else let
    val @(t, a, b) = next_token(bv, e, s)
  in
    case+ t of
    | Other() => let
        val c = peek(bv, a, e)
      in
        (* ~ (a freeing match), @ (a flat tuple) and ! go before the pattern itself *)
        if c = 126 || c = 64 || c = 33 then walk(bv, b, e, path, table, acc) else acc
      end
    | Word() =>
      if is_underscore(bv, a, b) then
        (if path < 0 then acc
         else if skip_blank(bv, e, b) < e then acc
         else let
           val+ ~Seen(xs, ws, fs) = acc
         in Seen(xs, wilds_cons(path, a, ws), fs) end)
      else let
        val acc2 = (if path >= 0 then let
            val+ ~Seen(xs, ws, fs) = acc
          in Seen(named_cons(path, a, b, xs), ws, fs) end
          else acc): seen(n)
        val q = skip_statics(bv, e, b)
      in
        if q >= e then acc2
        else let
          val @(t2, _, b2) = next_token(bv, e, q)
        in
          case+ t2 of
          | Open() => let
              val c = close_of(bv, e, b2, 0)
              (* only a lone field is the arm's whole match: Failed(_) matches every reason alike, while
                 Entry(_, text) only leaves a field unread *)
              val lone = (elem_end(bv, c, b2, 0) >= c): bool
              val g = (if ~lone then OfOther() else if has_bar(bv, c, b2, 0) then OfOther() else OfConstructor(a, b)): group(n)
              val acc3 = walk_elems(bv, b2, c, 0, g, table, acc2)
              val () = group_free(g)
            in acc3 end
          | Word() => acc2 | Qualified() => acc2 | OpenOther() => acc2 | Close() => acc2 | Bar() => acc2
          | Arrow() => acc2 | Separator() => acc2 | Boundary() => acc2 | Other() => acc2
        end
      end
    | Qualified() => let
        val q = skip_statics(bv, e, b)
      in
        if q >= e then acc
        else let
          val @(t2, _, b2) = next_token(bv, e, q)
        in
          case+ t2 of
          | Open() => let
              val c = close_of(bv, e, b2, 0)
              val g = OfOther(): group(n)
              val acc3 = walk_elems(bv, b2, c, 0, g, table, acc)
              val () = group_free(g)
            in acc3 end
          | Word() => acc | Qualified() => acc | OpenOther() => acc | Close() => acc | Bar() => acc
          | Arrow() => acc | Separator() => acc | Boundary() => acc | Other() => acc
        end
      end
    | Open() => let
        val c = close_of(bv, e, b, 0)
        val r = elem_end(bv, c, b, 0)
      in
        if r >= c then walk(bv, b, c, path, table, acc)
        else let
          val g = InTuple(path): group(n)
          val acc2 = walk_elems(bv, b, c, 0, g, table, acc)
          val () = group_free(g)
        in acc2 end
      end
    | OpenOther() => acc | Close() => acc | Bar() => acc | Arrow() => acc
    | Separator() => acc | Boundary() => acc
  end

(* The elements of src[x, y), the i-th first, of the group g *)
and walk_elems {l:agz}{n:pos}{k:nat}{x,y:nat | x <= y; y <= n} .<y - x, 1>.
  (bv: !$A.borrow(byte, l, n), x: int x, y: int y, i: int, g: !group(n), table: !ctors(k), acc: seen(n)): seen(n) =
  if x >= y then acc
  else let
    val r = elem_end(bv, y, x, 0)
    val acc2 = (case+ g of
      | InTuple(path) => walk(bv, x, r, child(path, i), table, acc)
      | OfConstructor(a, b) => let
          val u = lone_underscore(bv, x, r)
        in
          if u >= 0 then field_wildcard(bv, a, b, i, u, table, acc)
          else walk(bv, x, r, ~1, table, acc)
        end
      | OfOther() => walk(bv, x, r, ~1, table, acc)): seen(n)
  in
    if r >= y then acc2 else walk_elems(bv, r + 1, y, i + 1, g, table, acc2)
  end


(* A copy of the datatype of a constructor named at place path, by the first of names that the package
   declares *)
fun named_datatype {l:agz}{n:pos}{j,k:nat} .<j>.
  (bv: !$A.borrow(byte, l, n), xs: !named(n, j), path: int, table: !ctors(k)): maybe_name =
  case+ xs of
  | named_nil() => NameAbsent()
  | named_cons(pth, a, b, tl) =>
    if pth = path then
      (case+ ctor_datatype(table, bv, a, b) of
       | ~NameHere(d) => NameHere(d)
       | ~NameAbsent() => named_datatype(bv, tl, path, table))
    else named_datatype(bv, tl, path, table)

(* fs, with each wildcard whose place an arm names a constructor of the package at *)
fun wilds_found {l:agz}{n:pos}{i,j,k,f:nat} .<i>.
  (bv: !$A.borrow(byte, l, n), ws: !wilds(i), xs: !named(n, j), table: !ctors(k), fs: findings(f))
  : [f2:nat] findings(f2) =
  case+ ws of
  | wilds_nil() => fs
  | wilds_cons(path, at, tl) => (case+ named_datatype(bv, xs, path, table) of
      | ~NameHere(d) => wilds_found(bv, tl, xs, table, findings_cons(at, d, fs))
      | ~NameAbsent() => wilds_found(bv, tl, xs, table, fs))

(* The position after the of of a case whose keyword ends at p, or false: the scrutinee's own groups
   are passed, and a word that ends an expression stops the search *)
fun after_of {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int): [r:nat | r <= m] @(bool, int r) =
  if p >= m then @(false, p)
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Open() => after_of(bv, m, b, depth + 1)
    | OpenOther() => after_of(bv, m, b, depth + 1)
    | Close() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth - 1)
    | Separator() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth)
    | Bar() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth)
    | Arrow() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth)
    | Boundary() => @(false, a)
    | Qualified() => after_of(bv, m, b, depth)
    | Other() => after_of(bv, m, b, depth)
    | Word() => (case+ keyword_of(bv, m, a, b) of
        | KeyOf() => if depth <= 0 then @(true, b) else after_of(bv, m, b, depth)
        | KeyOpen() => after_of(bv, m, b, depth + 1)
        | KeyEnd() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth - 1)
        | KeyCase() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth)
        | KeyData() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth)
        | KeyAnd() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth)
        | KeyStop() => if depth <= 0 then @(false, a) else after_of(bv, m, b, depth)
        | KeyNone() => after_of(bv, m, b, depth)
        | KeyWhen() => after_of(bv, m, b, depth)
        | KeyIf() => after_of(bv, m, b, depth)
        | KeyThen() => after_of(bv, m, b, depth)
        | KeyElse() => after_of(bv, m, b, depth))
  end

(* After a guard's when at p: the position after the arrow, or false *)
fun after_arrow {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int)
  : [ok:bool][r:nat | p <= r; r <= m; ~ok || p < r] @(bool ok, int r) =
  if p >= m then @(false, p)
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Arrow() => if depth <= 0 then @(true, b) else after_arrow(bv, m, b, depth)
    | Open() => after_arrow(bv, m, b, depth + 1)
    | OpenOther() => after_arrow(bv, m, b, depth + 1)
    | Close() => if depth <= 0 then @(false, p) else after_arrow(bv, m, b, depth - 1)
    | Boundary() => @(false, p)
    | Word() => after_arrow(bv, m, b, depth)
    | Qualified() => after_arrow(bv, m, b, depth)
    | Bar() => if depth <= 0 then @(false, p) else after_arrow(bv, m, b, depth)
    | Separator() => after_arrow(bv, m, b, depth)
    | Other() => after_arrow(bv, m, b, depth)
  end

(* The pattern of the arm that starts at p: where it ends (its arrow or its when) and where the arm's
   body starts, or false *)
fun pattern_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int)
  : [ok:bool][pe,bs:nat | p <= pe; pe <= m; p <= bs; bs <= m; ~ok || p < bs] @(bool ok, int pe, int bs) =
  if p >= m then @(false, p, p)
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Arrow() => if depth <= 0 then @(true, a, b) else pattern_end(bv, m, b, depth)
    | Open() => pattern_end(bv, m, b, depth + 1)
    | OpenOther() => pattern_end(bv, m, b, depth + 1)
    | Close() => if depth <= 0 then @(false, p, p) else pattern_end(bv, m, b, depth - 1)
    | Bar() => if depth <= 0 then @(false, p, p) else pattern_end(bv, m, b, depth)
    | Separator() => pattern_end(bv, m, b, depth)
    | Boundary() => @(false, p, p)
    | Qualified() => pattern_end(bv, m, b, depth)
    | Other() => pattern_end(bv, m, b, depth)
    | Word() =>
      if depth > 0 then pattern_end(bv, m, b, depth)
      else (case+ keyword_of(bv, m, a, b) of
        | KeyWhen() => let
            val @(ok, r) = after_arrow(bv, m, b, 0)
          in if ok then @(true, a, r) else @(false, p, p) end
        | KeyNone() => pattern_end(bv, m, b, depth)
        | KeyCase() => @(false, p, p) | KeyOf() => @(false, p, p) | KeyData() => @(false, p, p)
        | KeyAnd() => @(false, p, p) | KeyOpen() => @(false, p, p) | KeyEnd() => @(false, p, p)
        | KeyIf() => @(false, p, p) | KeyThen() => @(false, p, p) | KeyElse() => @(false, p, p)
        | KeyStop() => @(false, p, p))
  end

(* The end of an arm's body that starts at p: true and the next arm's start after a |, or false where
   the case ends (a closer, a separator, a word that ends the expression, or a case at the same depth,
   which takes the arms after it); ifs counts the ifs at depth 0 still waiting for their else *)
fun body_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, depth: int, ifs: int)
  : [r:nat | p <= r; r <= m] @(bool, int r) =
  if p >= m then @(false, p)
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Open() => body_end(bv, m, b, depth + 1, ifs)
    | OpenOther() => body_end(bv, m, b, depth + 1, ifs)
    | Close() => if depth <= 0 then @(false, a) else body_end(bv, m, b, depth - 1, ifs)
    | Separator() => if depth <= 0 then @(false, a) else body_end(bv, m, b, depth, ifs)
    | Bar() => if depth <= 0 then @(true, b) else body_end(bv, m, b, depth, ifs)
    | Boundary() => @(false, a)
    | Arrow() => body_end(bv, m, b, depth, ifs)
    | Qualified() => body_end(bv, m, b, depth, ifs)
    | Other() => body_end(bv, m, b, depth, ifs)
    | Word() =>
      if depth > 0 then
        (case+ keyword_of(bv, m, a, b) of
         | KeyOpen() => body_end(bv, m, b, depth + 1, ifs)
         | KeyEnd() => body_end(bv, m, b, depth - 1, ifs)
         | KeyNone() => body_end(bv, m, b, depth, ifs) | KeyCase() => body_end(bv, m, b, depth, ifs)
         | KeyOf() => body_end(bv, m, b, depth, ifs) | KeyData() => body_end(bv, m, b, depth, ifs)
         | KeyAnd() => body_end(bv, m, b, depth, ifs) | KeyWhen() => body_end(bv, m, b, depth, ifs)
         | KeyIf() => body_end(bv, m, b, depth, ifs) | KeyThen() => body_end(bv, m, b, depth, ifs)
         | KeyElse() => body_end(bv, m, b, depth, ifs) | KeyStop() => body_end(bv, m, b, depth, ifs))
      else (case+ keyword_of(bv, m, a, b) of
        | KeyOpen() => body_end(bv, m, b, depth + 1, ifs)
        | KeyIf() => body_end(bv, m, b, depth, ifs + 1)
        | KeyThen() => if ifs > 0 then body_end(bv, m, b, depth, ifs) else @(false, a)
        | KeyElse() => if ifs > 0 then body_end(bv, m, b, depth, ifs - 1) else @(false, a)
        | KeyNone() => body_end(bv, m, b, depth, ifs)
        | KeyWhen() => body_end(bv, m, b, depth, ifs)
        | KeyEnd() => @(false, a) | KeyCase() => @(false, a) | KeyOf() => @(false, a)
        | KeyData() => @(false, a) | KeyAnd() => @(false, a) | KeyStop() => @(false, a))
  end

(* The arms from p of a case, read into seen *)
fun read_arms {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, table: !ctors(k), acc: seen(n)): seen(n) =
  if p >= m then acc
  else let
    val @(ok, pe, bs) = pattern_end(bv, m, p, 0)
  in
    if ~ok then acc
    else let
      val acc2 = walk(bv, p, pe, 0, table, acc)
      val @(more, r) = body_end(bv, m, bs, 0, 0)
    in
      if more then read_arms(bv, m, r, table, acc2) else acc2
    end
  end

(* fs, with the wildcards of the case whose keyword ends at p *)
fn read_case {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k,f:nat}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, table: !ctors(k), fs: findings(f)): [f2:nat] findings(f2) = let
  val @(found, q) = after_of(bv, m, p, 0)
in
  if ~found then fs
  else let
    (* the first arm's | may be left out *)
    val q2 = (if q >= m then q
              else let
                val @(t, _, b) = next_token(bv, m, q)
              in
                case+ t of
                | Bar() => b
                | Word() => q | Qualified() => q | Open() => q | OpenOther() => q | Close() => q
                | Arrow() => q | Separator() => q | Boundary() => q | Other() => q
              end): [q2:nat | q2 <= m] int q2
    val+ ~Seen(xs, ws, fs2) = read_arms(bv, m, q2, table, Seen(named_nil(), wilds_nil(), fs))
    val fs3 = wilds_found(bv, ws, xs, table, fs2)
    val () = named_free(xs)
    val () = wilds_free(ws)
  in fs3 end
end

(* The wildcards of every case of src[p, m), onto fs *)
fun scan_cases {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k,f:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, table: !ctors(k), fs: findings(f)): [f2:nat] findings(f2) =
  if p >= m then fs
  else let
    val @(t, a, b) = next_token(bv, m, p)
  in
    case+ t of
    | Word() => (case+ keyword_of(bv, m, a, b) of
        | KeyCase() => scan_cases(bv, m, b, table, read_case(bv, m, b, table, fs))
        | KeyNone() => scan_cases(bv, m, b, table, fs) | KeyOf() => scan_cases(bv, m, b, table, fs)
        | KeyData() => scan_cases(bv, m, b, table, fs) | KeyAnd() => scan_cases(bv, m, b, table, fs)
        | KeyWhen() => scan_cases(bv, m, b, table, fs) | KeyOpen() => scan_cases(bv, m, b, table, fs)
        | KeyEnd() => scan_cases(bv, m, b, table, fs) | KeyIf() => scan_cases(bv, m, b, table, fs)
        | KeyThen() => scan_cases(bv, m, b, table, fs) | KeyElse() => scan_cases(bv, m, b, table, fs)
        | KeyStop() => scan_cases(bv, m, b, table, fs))
    | Qualified() => scan_cases(bv, m, b, table, fs) | Open() => scan_cases(bv, m, b, table, fs)
    | OpenOther() => scan_cases(bv, m, b, table, fs) | Close() => scan_cases(bv, m, b, table, fs)
    | Bar() => scan_cases(bv, m, b, table, fs) | Arrow() => scan_cases(bv, m, b, table, fs)
    | Separator() => scan_cases(bv, m, b, table, fs) | Boundary() => scan_cases(bv, m, b, table, fs)
    | Other() => scan_cases(bv, m, b, table, fs)
  end

(* ============================================================
   A file (closed-cases)
   ============================================================ *)

(* The datatypes the file at the NUL-terminated path p declares, onto acc (none when it cannot be read) *)
#pub fn closed_types_of_file {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}{k:nat}
  (p: !$A.borrow(byte, lp, np), pm: int pm, acc: ctors(k)): [k2:nat] ctors(k2)

implement closed_types_of_file (p, pm, acc) =
  case+ read_whole_m(p, pm) of
  | ~whole_err(_) => acc
  | ~whole_ok(ar, piece, sm, n) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val xs = lex_spans(bv, n, sm)
      val () = $A.drop<byte>(fz, bv)
      val text = $A.thaw<byte>(fz)
      val () = scrub_spans(text, xs)
      val () = spans_free(xs)
      val @(fz2, bv2) = $A.freeze<byte>(text)
      val acc2 = scan_datatypes(bv2, n, 0, acc)
      val () = $A.drop<byte>(fz2, bv2)
      val () = whole_free(ar, $A.thaw<byte>(fz2))
    in acc2 end

(* The wildcards of the file at the NUL-terminated path p that match a closed datatype of table, in
   the file's order (none when it cannot be read) *)
#pub fn wildcards_of_file {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}{k:nat}
  (p: !$A.borrow(byte, lp, np), pm: int pm, table: !ctors(k)): [f:nat] findings(f)

implement wildcards_of_file (p, pm, table) =
  case+ read_whole_m(p, pm) of
  | ~whole_err(_) => findings_nil()
  | ~whole_ok(ar, piece, sm, n) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val xs = lex_spans(bv, n, sm)
      val () = $A.drop<byte>(fz, bv)
      val text = $A.thaw<byte>(fz)
      val () = scrub_spans(text, xs)
      val () = spans_free(xs)
      val @(fz2, bv2) = $A.freeze<byte>(text)
      val fs = scan_cases(bv2, n, 0, table, findings_nil())
      val () = $A.drop<byte>(fz2, bv2)
      val () = whole_free(ar, $A.thaw<byte>(fz2))
    in findings_rev(fs, findings_nil()) end
