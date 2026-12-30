staload "./mutate.sats" staload _ = "./bats_instances/mutate.dats"
staload BATS_SELF = "./mutate.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "file/src/lib.dats" staload _ = "file/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
staload "sha256/src/lib.dats" staload _ = "sha256/src/bats_instances/lib.dats"
(* mutate -- bats mutate: the false variants of each lemma of a module must be rejected by the compiler
   (bats-lang/bats#663, from quire's tests/static/mutation_check.py, quire#594; keyword: mutate).

   bats mutate [--list] [--inplace] [--known <file>] [--only <lemma>]... [--diff <base>] [--shard <i>/<n>]
     [--memo <dir>] [--repository <dir>] <module.bats>...

   Each lemma of a module (a prfun or prfn with a body, or a #pub prfun or prfn with its primplement)
   is copied after itself as a private `_mutant_<n>_<name>` with its statement (the control, which must
   check) and with each false variant of its statement (each a mutant, which must be rejected). The
   module, a path from the current directory, is written with the copies and `bats check` runs there;
   the module's own text is written back at the end. An accepted mutant that the --known file does not
   explain, a broken one and a failed control make the exit status 1; a usage error is 2. *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload F = "file/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"
staload SHA = "sha256/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "docs.sats" staload _ = "bats_instances/docs.dats"
staload "check_bound.sats" staload _ = "bats_instances/check_bound.dats"

(* A position in a text of k bytes (keyword: mutate) *)
typedef ps(k:int) = [p:nat | p <= k] int p

(* ============================================================
   Reading a text: bv[0, k), a byte past the end is 0
   ============================================================ *)

(* The byte at p, 0 at the end (keyword: mutate) *)
fn ch {l:agz}{c:pos}{k:nat | k <= c} (bv: !$A.borrow(byte, l, c), k: int k, p: ps(k)): int =
  if p < k then byte2int0($A.read<byte>(bv, p)) else 0

(* Whitespace as Python's str.strip takes it (ASCII) *)
fn is_ws (c: int): bool = c = 32 || (c >= 9 && c <= 13) || (c >= 28 && c <= 31)

(* A byte of Python's \w (ASCII) *)
fn is_word (c: int): bool = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* A byte that starts an identifier: [A-Za-z_] *)
fn is_ident_start (c: int): bool = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* A byte of an identifier after its first: a word byte or a quote *)
fn is_ident_char (c: int): bool = is_word(c) || c = 39

fn is_digit (c: int): bool = c >= 48 && c <= 57

(* The first position of [p, b) that is not whitespace, else b *)
fun skip_ws {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p
  else if is_ws(ch(bv, k, p)) then skip_ws(bv, k, p + 1, b)
  else p

(* b less the whitespace that ends [a, b) *)
fun trim_back {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): [r:nat | a <= r; r <= b] int r =
  if b <= a then b
  else if is_ws(ch(bv, k, b - 1)) then trim_back(bv, k, a, b - 1)
  else b

(* The end of the identifier that starts at p *)
fun ident_end {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p
  else if is_ident_char(ch(bv, k, p)) then ident_end(bv, k, p + 1, b)
  else p

(* Whether [p, p + |s|) of [0, b) holds s *)
fun has_from {l:agz}{c:pos}{k:nat | k <= c}{sl:nat}{i:nat | i <= sl}{b:nat | b <= k} .<sl - i>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: ps(k), b: int b, s: string sl, sl: int sl, i: int i): bool =
  if i >= sl then true
  else if p + i >= b then false
  else if ch(bv, k, p + i) = char2int0(string_get_at(s, i)) then has_from(bv, k, p, b, s, sl, i + 1)
  else false

(* Whether the text s is at p, ending at or before b *)
fn has {l:agz}{c:pos}{k:nat | k <= c}{sl:nat}{b:nat | b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: ps(k), b: int b, s: string sl): bool =
  has_from(bv, k, p, b, s, g1u2i(string1_length(s)), 0)

(* Whether [a, b) contains the byte v *)
fun has_byte {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, v: int): bool =
  if a >= b then false
  else if ch(bv, k, a) = v then true
  else has_byte(bv, k, a + 1, b, v)

(* The first position of [a, b) holding v, else b *)
fun find_byte {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, v: int): [r:nat | a <= r; r <= b] int r =
  if a >= b then a
  else if ch(bv, k, a) = v then a
  else find_byte(bv, k, a + 1, b, v)

(* Whether [a, b) and the identifier-free comparison of [x, y) of another text are the same bytes *)
fun same_from {l1,l2:agz}{c1,c2:pos}{k1:nat | k1 <= c1}{k2:nat | k2 <= c2}{n,i:nat | i <= n} .<n - i>.
  (x: !$A.borrow(byte, l1, c1), k1: int k1, a: ps(k1), y: !$A.borrow(byte, l2, c2), k2: int k2, b: ps(k2),
   n: int n, i: int i): bool =
  if i >= n then true
  else if a + i >= k1 then false
  else if b + i >= k2 then false
  else if ch(x, k1, a + i) = ch(y, k2, b + i) then same_from(x, k1, a, y, k2, b, n, i + 1)
  else false

(* Whether x[a, ae) and y[b, be) are the same bytes *)
fn same_span {l1,l2:agz}{c1,c2:pos}{k1:nat | k1 <= c1}{k2:nat | k2 <= c2}{a,ae:nat | a <= ae; ae <= k1}{b,be:nat | b <= be; be <= k2}
  (x: !$A.borrow(byte, l1, c1), k1: int k1, a: int a, ae: int ae, y: !$A.borrow(byte, l2, c2), k2: int k2, b: int b, be: int be): bool =
  if ae - a <> be - b then false
  else same_from(x, k1, a, y, k2, b, ae - a, 0)

(* Whether x[a, ae) is the text s *)
fn span_is {l:agz}{c:pos}{k:nat | k <= c}{a,ae:nat | a <= ae; ae <= k}{sl:nat}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, ae: int ae, s: string sl): bool =
  ae - a = g1u2i(string1_length(s)) && has(bv, k, a, ae, s)

(* bv[a, b) appended to out *)
fun put_span {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, out: !$B.builder_v >> $B.builder_v): void =
  if a >= b then ()
  else let
    val () = put_char_v(out, ch(bv, k, a))
  in put_span(bv, k, a + 1, b, out) end

(* bv[a, b) appended to out without its whitespace at both ends *)
fn put_stripped {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, out: !$B.builder_v >> $B.builder_v): void = let
  val s = skip_ws(bv, k, a, b)
in put_span(bv, k, s, trim_back(bv, k, s, b), out) end

(* bv[a, b) printed *)
fun print_span {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): void =
  if a >= b then ()
  else let
    val () = print_char(int2char0(ch(bv, k, a)))
  in print_span(bv, k, a + 1, b) end

(* The first n bytes of the builder printed, and the builder freed *)
fn print_builder (b: $B.builder_v): void = let
  val @(a, n) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = print_span(bv, n, 0, n)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* ============================================================
   The brackets of a text (Python's balanced, depth0_equals, split_top)
   ============================================================ *)

(* The position after the group that opens at p (one kind of bracket, counted), else b *)
fun balanced_from {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, opening: int, closing: int, depth: int): [r:nat | r <= b] int r =
  if p >= b then b
  else let
    val x = ch(bv, k, p)
  in
    if x = opening then balanced_from(bv, k, p + 1, b, opening, closing, depth + 1)
    else if x = closing then
      (if depth - 1 = 0 then p + 1 else balanced_from(bv, k, p + 1, b, opening, closing, depth - 1))
    else balanced_from(bv, k, p + 1, b, opening, closing, depth)
  end

(* The position after the group that opens at p < b, else b (Python's balanced) *)
fn balanced {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p < b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, opening: int, closing: int): [r:nat | p < r; r <= b] int r = let
  val r = balanced_from(bv, k, p, b, opening, closing, 0)
in if r > p then r else b end

(* The end of a group's inside: before its closing bracket (Python's group[1:-1]) *)
fn inner_stop {i,j:nat | i < j} (i: int i, j: int j): [x:nat | i + 1 <= x; x <= j] int x =
  if j - 1 >= i + 1 then j - 1 else i + 1

fn is_open (x: int): bool = x = 40 || x = 91 || x = 123
fn is_close (x: int): bool = x = 41 || x = 93 || x = 125

(* The first `=` at depth 0 of [p, b) that is a definition's (not part of ==, <=, =>, ...), else ~1 *)
fun depth0_equals {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, from: int, p: int p, b: int b, depth: int): [r:int | r == ~1 || (p <= r && r < b)] int r =
  if p >= b then ~1
  else let
    val x = ch(bv, k, p)
  in
    if is_open(x) then depth0_equals(bv, k, from, p + 1, b, depth + 1)
    else if is_close(x) then depth0_equals(bv, k, from, p + 1, b, depth - 1)
    else if x = 61 && depth = 0 then let
      val before = (if p > 0 then (if p > from then ch(bv, k, p - 1) else 32) else 32): int
      val after = (if p + 1 < b then ch(bv, k, p + 1) else 32): int
    in
      if before = 61 || before = 60 || before = 62 || before = 33 || before = 47 then depth0_equals(bv, k, from, p + 1, b, depth)
      else if after = 61 || after = 62 || after = 47 then depth0_equals(bv, k, from, p + 1, b, depth)
      else p
    end
    else depth0_equals(bv, k, from, p + 1, b, depth)
  end

(* The end of the part of [p, b) that starts at p: the separator at depth 0, else b (split_top) *)
fun part_end {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, sep: int, depth: int): [r:nat | p <= r; r <= b] int r =
  if p >= b then b
  else let
    val x = ch(bv, k, p)
  in
    if is_open(x) then part_end(bv, k, p + 1, b, sep, depth + 1)
    else if is_close(x) then part_end(bv, k, p + 1, b, sep, depth - 1)
    else if x = sep && depth = 0 then p
    else part_end(bv, k, p + 1, b, sep, depth)
  end

(* The number of parts of [p, b) split at depth 0 by sep *)
fun parts_count {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, sep: int): [n:pos] int n = let
  val e = part_end(bv, k, p, b, sep, 0)
in
  if e >= b then 1 else 1 + parts_count(bv, k, e + 1, b, sep)
end

(* The stripped span of [p, e) *)
fn part_span {l:agz}{c:pos}{k:nat | k <= c}{p,e:nat | p <= e; e <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, e: int e): [x,y:nat | p <= x; x <= y; y <= e] @(int x, int y) = let
  val s = skip_ws(bv, k, p, e)
  val t = trim_back(bv, k, s, e)
in @(s, t) end

(* The stripped span of the i-th part (from 0) of [p, b), split at depth 0 by sep *)
fun part_at {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, sep: int, i: int)
  : [x,y:nat | x <= y; y <= b] @(int x, int y) = let
  val e = part_end(bv, k, p, b, sep, 0)
in
  if e < b then
    (if i > 0 then part_at(bv, k, e + 1, b, sep, i - 1) else part_span(bv, k, p, e))
  else part_span(bv, k, p, e)
end

(* ============================================================
   Comments and strings blanked (proofs_audit's strip, length kept)
   ============================================================ *)

(* s[p, n) written from t[p, n), comments (nested) and strings as spaces, line feeds kept (keyword: mutate) *)
fnx strip_from {lt,ls:agz}{ct,cs:pos}{n:nat | n <= ct; n <= cs}{p:nat | p <= n} .<n - p, 2>.
  (t: !$A.borrow(byte, lt, ct), s: !$A.arr(byte, ls, cs), n: int n, p: int p, depth: int): void =
  if p >= n then ()
  else let
    val x = ch(t, n, p)
  in
    if p + 1 < n then let
      val y = ch(t, n, p + 1)
      val z = (if p + 2 < n then ch(t, n, p + 2) else 0): int
    in
      if x = 40 && y = 42 && z <> 41 then let
        val () = $A.set<byte>(s, p, int2byte0(32))
        val () = $A.set<byte>(s, p + 1, int2byte0(32))
      in strip_from(t, s, n, p + 2, depth + 1) end
      else if x = 42 && y = 41 && depth > 0 then let
        val () = $A.set<byte>(s, p, int2byte0(32))
        val () = $A.set<byte>(s, p + 1, int2byte0(32))
      in strip_from(t, s, n, p + 2, depth - 1) end
      else strip_one(t, s, n, p, x, depth)
    end
    else strip_one(t, s, n, p, x, depth)
  end

(* The byte x at p, outside a comment opening or closing *)
and strip_one {lt,ls:agz}{ct,cs:pos}{n:nat | n <= ct; n <= cs}{p:nat | p < n} .<n - p, 1>.
  (t: !$A.borrow(byte, lt, ct), s: !$A.arr(byte, ls, cs), n: int n, p: int p, x: int, depth: int): void =
  if depth > 0 then let
    val () = $A.set<byte>(s, p, int2byte0(if x = 10 then 10 else 32))
  in strip_from(t, s, n, p + 1, depth) end
  else if x = 34 then let
    val () = $A.set<byte>(s, p, int2byte0(32))
  in strip_string(t, s, n, p + 1, depth) end
  else let
    val () = $A.set<byte>(s, p, int2byte0(x))
  in strip_from(t, s, n, p + 1, depth) end

(* Inside a string from p: blanked to its closing quote (a backslash takes the byte after it) *)
and strip_string {lt,ls:agz}{ct,cs:pos}{n:nat | n <= ct; n <= cs}{p:nat | p <= n} .<n - p, 0>.
  (t: !$A.borrow(byte, lt, ct), s: !$A.arr(byte, ls, cs), n: int n, p: int p, depth: int): void =
  if p >= n then ()
  else let
    val x = ch(t, n, p)
  in
    if x = 34 then let
      val () = $A.set<byte>(s, p, int2byte0(32))
    in strip_from(t, s, n, p + 1, depth) end
    else if x = 92 then
      (if p + 1 < n then let
        val () = $A.set<byte>(s, p, int2byte0(32))
        val () = $A.set<byte>(s, p + 1, int2byte0(if ch(t, n, p + 1) = 10 then 10 else 32))
      in strip_string(t, s, n, p + 2, depth) end
      else $A.set<byte>(s, p, int2byte0(32)))
    else let
      val () = $A.set<byte>(s, p, int2byte0(if x = 10 then 10 else 32))
    in strip_string(t, s, n, p + 1, depth) end
  end

(* ============================================================
   Lines
   ============================================================ *)

(* The end of the line that starts at p: its '\n', else k *)
fun line_stop {l:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k} .<k - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if ch(bv, k, p) = 10 then p
  else line_stop(bv, k, p + 1)

(* The number of line feeds in [a, b) *)
fun feeds {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, acc: int): int =
  if a >= b then acc
  else feeds(bv, k, a + 1, b, if ch(bv, k, a) = 10 then acc + 1 else acc)

(* ============================================================
   A declaration of a chunk: [#pub] prfun|prfn|primplement NAME {..}.. .<..>. (ARGS) : RESULT = BODY
   ============================================================ *)

(* The kind of a declaration's keyword *)
datatype keyword = KwPrfun | KwPrfn | KwPrimplement

(* A span [a, b) of a text of k bytes *)
typedef span(k:int) = [a,b:nat | a <= b; b <= k] @(int a, int b)

(* What a chunk declares, as spans of the stripped text (the same offsets in the original) *)
typedef decl(k:int) = @{
  ok= bool, kw= keyword, name= span(k),
  head= span(k),        (* after the name: the quantifier groups, the metric and the arguments *)
  quant_end= ps(k),     (* after the last quantifier group: where one more can be written *)
  has_metric= bool, metric= span(k),
  args= span(k),        (* inside the parentheses *)
  has_result= bool, result= span(k),
  has_body= bool, body= span(k),   (* after the definition's `=`, its line feeds at both ends left out *)
  chunk= span(k), first= int, last= int  (* the chunk, its first line (from 0) and the line after its last *)
}

fn no_decl {k:nat} (): decl(k) = @{ok= false, kw= KwPrfun(), name= @(0, 0), head= @(0, 0), quant_end= 0,
  has_metric= false, metric= @(0, 0), args= @(0, 0), has_result= false, result= @(0, 0),
  has_body= false, body= @(0, 0), chunk= @(0, 0), first= 0, last= 0}

(* Whether the byte at q of [0, b) ends a word: the end, or a byte that is no word byte *)
fn word_ok {l:agz}{c:pos}{k:nat | k <= c}{q,b:nat | b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, q: int q, b: int b): bool =
  if q >= b then true else ~is_word(ch(bv, k, q))

(* The keyword at p, as a whole word: the position after it, else ~1 *)
fn keyword_at {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): @([r:int | r == ~1 || (p <= r && r <= b)] int r, keyword) =
  if p + 4 > b then @(~1, KwPrfun())
  else if has(bv, k, p, b, "prfn") && word_ok(bv, k, p + 4, b) then @(p + 4, KwPrfn())
  else if p + 5 > b then @(~1, KwPrfun())
  else if has(bv, k, p, b, "prfun") && word_ok(bv, k, p + 5, b) then @(p + 5, KwPrfun())
  else if p + 11 > b then @(~1, KwPrfun())
  else if has(bv, k, p, b, "primplement") && word_ok(bv, k, p + 11, b) then @(p + 11, KwPrimplement())
  else @(~1, KwPrfun())

(* The position after `#pub` and its whitespace at p, else p *)
fn after_pub {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p + 4 >= b then p
  else if has(bv, k, p, b, "#pub") then
    (if is_ws(ch(bv, k, p + 4)) then skip_ws(bv, k, p + 4, b) else p)
  else p

(* Whether the line [p, b) starts a declaration (\s*(#pub\s+)?(prfun|prfn|primplement)\b) *)
fn starts_decl {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): bool = let
  val q = after_pub(bv, k, skip_ws(bv, k, p, b), b)
  val @(e, _) = keyword_at(bv, k, q, b)
in e >= 0 end

(* The position after the `>.` that ends a metric, from p, else ~1 *)
fun metric_end {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:int | r == ~1 || (p < r && r <= b)] int r =
  if p + 1 >= b then ~1
  else if ch(bv, k, p) = 62 && ch(bv, k, p + 1) = 46 then p + 2
  else metric_end(bv, k, p + 1, b)

(* The quantifier groups, the metric and the arguments after the name, from p (Decl's loop): where they end *)
fun head_parts {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, d: decl(k)): @(decl(k), [r:nat | p <= r; r <= b] int r) = let
  val i = skip_ws(bv, k, p, b)
in
  if i >= b then @(d, i)
  else let
    val x = ch(bv, k, i)
  in
    if x = 123 then let
      val j = balanced(bv, k, i, b, 123, 125)
      var d2 : decl(k) = d
      val () = d2.quant_end := j
    in head_parts(bv, k, j, b, d2) end
    else if x = 46 then
      (if i + 1 >= b then @(d, i)
       else if ch(bv, k, i + 1) <> 60 then @(d, i)
       else let
         val j = metric_end(bv, k, i + 2, b)
       in
         if j < 0 then @(d, i)
         else let
           var d2 : decl(k) = d
           val () = d2.has_metric := true
           val () = d2.metric := @(i, j)
         in head_parts(bv, k, j, b, d2) end
       end)
    else if x = 40 then
      (if d.ok then @(d, i)
       else let
         val j = balanced(bv, k, i, b, 40, 41)
         val ib = inner_stop(i, j)
         var d2 : decl(k) = d
         val () = d2.ok := true
         val () = d2.args := @(i + 1, ib)
       in head_parts(bv, k, j, b, d2) end)
    else @(d, i)
  end
end

(* The span [p, b) without the line feeds at both ends (Python's strip of a newline) *)
fun feeds_front {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p else if ch(bv, k, p) = 10 then feeds_front(bv, k, p + 1, b) else p

fun feeds_back {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): [r:nat | a <= r; r <= b] int r =
  if b <= a then b else if ch(bv, k, b - 1) = 10 then feeds_back(bv, k, a, b - 1) else b

(* After the head, from i: the result after `:` and the body after the definition's `=` *)
fn decl_tail {l:agz}{c:pos}{k:nat | k <= c}{a,i,b:nat | a <= i; i <= b; b <= k}
  (s: !$A.borrow(byte, l, c), k: int k, a: int a, i: int i, b: int b, d: decl(k)): decl(k) = let
  val eq = depth0_equals(s, k, a, i, b, 0)
  val he = (if eq >= 0 then eq else b): [r:nat | i <= r; r <= b] int r
  val hs = skip_ws(s, k, i, he)
  val is_result = (if hs < he then ch(s, k, hs) = 58 else false): bool
  val rs = (if hs < he then (if ch(s, k, hs) = 58 then part_span(s, k, hs + 1, he) else @(he, he)) else @(he, he)): span(k)
  val ba = (if eq >= 0 then feeds_front(s, k, eq + 1, b) else b): [r:nat | r <= b] int r
  val bb = feeds_back(s, k, ba, b)
  var d2 : decl(k) = d
  val () = d2.has_result := is_result
  val () = d2.result := rs
  val () = d2.has_body := eq >= 0
  val () = d2.body := @(ba, bb)
in d2 end

(* The declaration of the chunk s[a, b), its lines first to last *)
fn decl_parse {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (s: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, first: int, last: int): decl(k) = let
  val q = after_pub(s, k, skip_ws(s, k, a, b), b)
  val @(e, kw) = keyword_at(s, k, q, b)
in
  if e < 0 then no_decl{k}()
  else if e >= b then no_decl{k}()
  else if ~is_ws(ch(s, k, e)) then no_decl{k}()
  else let
    val na = skip_ws(s, k, e, b)
  in
    if na >= b then no_decl{k}()
    else if ~is_ident_start(ch(s, k, na)) then no_decl{k}()
    else let
      val nb = ident_end(s, k, na + 1, b)
      val d0 = @{ok= false, kw= kw, name= @(na, nb), head= @(nb, nb), quant_end= nb,
        has_metric= false, metric= @(nb, nb), args= @(nb, nb), has_result= false, result= @(nb, nb),
        has_body= false, body= @(b, b), chunk= @(a, b), first= first, last= last}: decl(k)
      val @(d1, i) = head_parts(s, k, nb, b, d0)
      var d2 : decl(k) = d1
      val () = d2.head := @(nb, i)
    in decl_tail(s, k, a, i, b, d2) end
  end
end

(* ============================================================
   The sorts of the quantified variables: a table of "name\0sort\0" entries
   ============================================================ *)

(* Each NUL-ended name of pbv[p, pn) with the sort bv[sa, sb), stripped, appended to out *)
fn sorts_assign {lp,l:agz}{cp,c:pos}{pn:nat | pn <= cp}{k:nat | k <= c}{p:nat | p <= pn}{sa,sb:nat | sa <= sb; sb <= k}
  (pbv: !$A.borrow(byte, lp, cp), pn: int pn, p: int p, bv: !$A.borrow(byte, l, c), k: int k, sa: int sa, sb: int sb,
   out: !$B.builder_v >> $B.builder_v): void = let
  fun go {q:nat | q <= pn} .<pn - q>. (pbv: !$A.borrow(byte, lp, cp), q: int q, bv: !$A.borrow(byte, l, c),
    out: !$B.builder_v >> $B.builder_v): void =
    if q >= pn then ()
    else let
      val e = find_byte(pbv, pn, q, pn, 0)
      val () = put_span(pbv, pn, q, e, out)
      val () = put_char_v(out, 0)
      val () = put_stripped(bv, k, sa, sb, out)
      val () = put_char_v(out, 0)
    in if e >= pn then () else go(pbv, e + 1, bv, out) end
in go(pbv, p, bv, out) end

(* When the part has a sort (colon < t), every pending name gets it and the names pending start again *)
fn sorts_flush {l:agz}{c:pos}{k:nat | k <= c}{colon,t:nat | colon <= t; t <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, colon: int colon, t: int t, pending: $B.builder_v,
   out: !$B.builder_v >> $B.builder_v): $B.builder_v =
  if colon < t then let
    val @(pa, pn) = $B.into_arr(pending)
    val @(fz, pbv) = $A.freeze<byte>(pa)
    val () = sorts_assign(pbv, pn, 0, bv, k, colon + 1, t, out)
    val () = $A.drop<byte>(fz, pbv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in $B.create() end
  else pending

(* The binders of one part `a`, `a: sort` of [p, b): each pending name gets the sort (binder_sorts) *)
fun sorts_parts {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b,
   pending: $B.builder_v, out: !$B.builder_v >> $B.builder_v): void = let
  val e = part_end(bv, k, p, b, 44, 0)
  val s = skip_ws(bv, k, p, e)
  val t = trim_back(bv, k, s, e)
  val colon = find_byte(bv, k, s, t, 58)
  var held : $B.builder_v = pending
  val () = put_stripped(bv, k, s, colon, held)
  val () = put_char_v(held, 0)
  val next = sorts_flush(bv, k, colon, t, held, out)
in
  if e >= b then $B.builder_free(next) else sorts_parts(bv, k, e + 1, b, next, out)
end

(* The binders of the inside of a group, [a, b) (up to its first '|'), appended to the table *)
fn binder_sorts {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, out: !$B.builder_v >> $B.builder_v): void = let
  val bar = find_byte(bv, k, a, b, 124)
in sorts_parts(bv, k, a, bar, $B.create(), out) end

(* The name [s, t) and a NUL, unless it is empty *)
fn put_name_nul {l:agz}{c:pos}{k:nat | k <= c}{s,t:nat | s <= t; t <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, s: int s, t: int t, out: !$B.builder_v >> $B.builder_v): void =
  if t > s then let
    val () = put_span(bv, k, s, t, out)
  in put_char_v(out, 0) end
  else ()

(* The comma-separated names of [p, b), each stripped, the empty ones left out *)
fn names_of {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, out: !$B.builder_v >> $B.builder_v): void = let
  fun go {q:nat | q <= b} .<b - q>. (bv: !$A.borrow(byte, l, c), q: int q, out: !$B.builder_v >> $B.builder_v): void = let
    val e = find_byte(bv, k, q, b, 44)
    val s = skip_ws(bv, k, q, e)
    val t = trim_back(bv, k, s, e)
    val () = put_name_nul(bv, k, s, t, out)
  in if e >= b then () else go(bv, e + 1, out) end
in go(bv, p, out) end

(* What a quantifier group gives: 0 its text, 1 the sorts of its binders, 2 the names it binds *)
fn group_give {l:agz}{c:pos}{k:nat | k <= c}{i,j:nat | i < j; j <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, i: int i, j: int j, mode: int, out: !$B.builder_v >> $B.builder_v): void = let
  val ib = inner_stop(i, j)
in
  if mode = 0 then put_span(bv, k, i, j, out)
  else if mode = 1 then binder_sorts(bv, k, i + 1, ib, out)
  else let
    val bar = find_byte(bv, k, i + 1, ib, 124)
    val colon = find_byte(bv, k, i + 1, bar, 58)
  in names_of(bv, k, i + 1, colon, out) end
end

(* The quantifier groups of a head [p, b), its metric and arguments passed over (Decl.quantifiers, sorts, binders) *)
fun head_groups {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, mode: int, out: !$B.builder_v >> $B.builder_v): void = let
  val i = skip_ws(bv, k, p, b)
in
  if i >= b then ()
  else let
    val x = ch(bv, k, i)
  in
    if x = 123 then let
      val j = balanced(bv, k, i, b, 123, 125)
      val () = group_give(bv, k, i, j, mode, out)
    in head_groups(bv, k, j, b, mode, out) end
    else if x = 40 then head_groups(bv, k, balanced(bv, k, i, b, 40, 41), b, mode, out)
    else if x = 46 then
      (if i + 1 >= b then ()
       else if ch(bv, k, i + 1) <> 60 then ()
       else let
         val j = metric_end(bv, k, i + 2, b)
       in if j < 0 then () else head_groups(bv, k, j, b, mode, out) end)
    else ()
  end
end

(* A span of the table, or none: (~1, ~1) *)
typedef found(n:int) = [x,y:int | (x == ~1 && y == ~1) || (0 <= x && x <= y && y <= n)] @(int x, int y)

(* The sort of the name bv[a, b) in the table, the last entry that names it (keyword: mutate) *)
fun sort_of {lt,l:agz}{ct,c:pos}{tn:nat | tn <= ct}{k:nat | k <= c}{q:nat | q <= tn}{a,b:nat | a <= b; b <= k} .<tn - q>.
  (tbv: !$A.borrow(byte, lt, ct), tn: int tn, q: int q, bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b,
   found: found(tn)): found(tn) =
  if q >= tn then found
  else let
    val ne = find_byte(tbv, tn, q, tn, 0)
  in
    if ne >= tn then found
    else let
      val se = find_byte(tbv, tn, ne + 1, tn, 0)
      val here = (if same_span(tbv, tn, q, ne, bv, k, a, b) then @(ne + 1, se) else found): found(tn)
    in
      if se >= tn then here else sort_of(tbv, tn, se + 1, bv, k, a, b, here)
    end
  end

(* ============================================================
   The mutants of a statement (Python's mutate, guard_variants, prop_variants)
   ============================================================ *)


(* A text owned as the array of a builder: its bytes and their number *)
vtypedef owned = [l:agz][c:pos][n:nat | n <= c] @($A.arr(byte, l, c), int n)

fn own (b: $B.builder_v): owned = let
  val @(a, n) = $B.into_arr(b)
in @(a, n) end

(* Whether two arrays hold the same first bytes *)
fun arr_same_from {l1,l2:agz}{c1,c2:pos}{n:nat | n <= c1; n <= c2}{i:nat | i <= n} .<n - i>.
  (x: !$A.arr(byte, l1, c1), y: !$A.arr(byte, l2, c2), n: int n, i: int i): bool =
  if i >= n then true
  else if byte2int0($A.get<byte>(x, i)) = byte2int0($A.get<byte>(y, i)) then arr_same_from(x, y, n, i + 1)
  else false

fn arr_same {l1,l2:agz}{c1,c2:pos}{n1:nat | n1 <= c1}{n2:nat | n2 <= c2}
  (x: !$A.arr(byte, l1, c1), n1: int n1, y: !$A.arr(byte, l2, c2), n2: int n2): bool =
  if n1 <> n2 then false else arr_same_from(x, y, n1, 0)

(* x[0, n) appended to out *)
fun put_arr {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (x: !$A.arr(byte, l, c), n: int n, i: int i, out: !$B.builder_v >> $B.builder_v): void =
  if i >= n then ()
  else let
    val () = put_char_v(out, byte2int0($A.get<byte>(x, i)))
  in put_arr(x, n, i + 1, out) end

(* x[0, n) printed *)
fun print_arr_text {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (x: !$A.arr(byte, l, c), n: int n, i: int i, most: int): void =
  if i >= n then ()
  else if i >= most then ()
  else let
    val () = print_char(int2char0(byte2int0($A.get<byte>(x, i))))
  in print_arr_text(x, n, i + 1, most) end

(* The mutants of one statement: operator, statement, the quantifier it adds (keyword: mutate) *)
datavtype variant_list(int) =
  | variant_nil(0) of ()
  | {m:nat}{lo,ls,le:agz}{co,cs,ce:pos}{no:nat | no <= co}{ns:nat | ns <= cs}{ne:nat | ne <= ce}
    variant_cons(m + 1) of ($A.arr(byte, lo, co), int no, $A.arr(byte, ls, cs), int ns, $A.arr(byte, le, ce), int ne, variant_list(m))

vtypedef variants = [m:nat] variant_list(m)

fun variant_list_free {m:nat} .<m>. (vs: variant_list(m)): void =
  case+ vs of
  | ~variant_nil() => ()
  | ~variant_cons(o, _, s, _, e, _, rest) => let
      val () = $A.free<byte>(o)
      val () = $A.free<byte>(s)
      val () = $A.free<byte>(e)
    in variant_list_free(rest) end

fun variants_reverse {m,j:nat} .<m>. (vs: variant_list(m), acc: variant_list(j)): variant_list(m + j) =
  case+ vs of
  | ~variant_nil() => acc
  | ~variant_cons(o, on, s, sn, e, en, rest) => variants_reverse(rest, variant_cons(o, on, s, sn, e, en, acc))

(* Whether the list has a variant of this statement and quantifier (dedupe) *)
fun variant_seen {m:nat}{ls,le:agz}{cs,ce:pos}{ns:nat | ns <= cs}{ne:nat | ne <= ce} .<m>.
  (vs: !variant_list(m), s: !$A.arr(byte, ls, cs), sn: int ns, e: !$A.arr(byte, le, ce), en: int ne): bool =
  case+ vs of
  | variant_nil() => false
  | @variant_cons(o, on, s2, sn2, e2, en2, rest) => let
      val here = (if arr_same(s2, sn2, s, sn) then arr_same(e2, en2, e, en) else false): bool
      val r = (if here then true else variant_seen(rest, s, sn, e, en)): bool
      prval () = fold@(vs)
    in r end

(* The variant put at the head of the list, unless the list has it (variants are kept newest first) *)
fn variant_add (vs: variants, po: $B.builder_v, st: $B.builder_v, ex: $B.builder_v): variants = let
  val @(oa, on) = own(po)
  val @(sa, sn) = own(st)
  val @(ea, en) = own(ex)
in
  if variant_seen(vs, sa, sn, ea, en) then let
    val () = $A.free<byte>(oa)
    val () = $A.free<byte>(sa)
    val () = $A.free<byte>(ea)
  in vs end
  else variant_cons(oa, on, sa, sn, ea, en, vs)
end

fn builder_of {sn:nat} (s: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, s)
in b end

(* ---- the guard operators (guard_variants) ---- *)

(* The statement of a guard's variant: the lead, rbv[g, x), the new text, rbv[y, ie), ']', and the rest *)
fn guard_statement {l,lp:agz}{c,cp:pos}{k:nat | k <= c}{pn:nat | pn <= cp}{g,x,y,ie,r:nat | g <= x; x <= y; y <= ie; ie <= k; r <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, lead: !$A.arr(byte, lp, cp), pn: int pn, g: int g, x: int x, piece: $B.builder_v,
   y: int y, ie: int ie, r: int r): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = put_arr(lead, pn, 0, out)
  val () = put_span(rbv, k, g, x, out)
  val () = append_builder(out, piece)
  val () = put_span(rbv, k, y, ie, out)
  val () = put_char_v(out, 93)
  val () = (if r < k then let
      val () = put_char_v(out, 32)
    in put_span(rbv, k, r, k, out) end else ())
in out end

(* The end of an `==`'s right side from p: a closing bracket at depth 0, or `&&`, `||`, `|`, `;` at depth 0 *)
fun rhs_end {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (rbv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, depth: int): [r:nat | p <= r; r <= b] int r =
  if p >= b then b
  else let
    val x = ch(rbv, k, p)
  in
    if is_open(x) then rhs_end(rbv, k, p + 1, b, depth + 1)
    else if is_close(x) then (if depth = 0 then p else rhs_end(rbv, k, p + 1, b, depth - 1))
    else if depth = 0 && x = 38 && p + 1 < b && ch(rbv, k, p + 1) = 38 then p
    else if depth = 0 && (x = 124 || x = 59) then p
    else rhs_end(rbv, k, p + 1, b, depth)
  end

fn is_cmp (x: int): bool = x = 61 || x = 60 || x = 62

(* The variants of `a == b` (guard==): the right side plus one *)
fun eq_variants {l,lp:agz}{c,cp:pos}{k:nat | k <= c}{pn:nat | pn <= cp}{g,ga,i,gb,ie,r:nat | g <= ga; ga <= i; i <= gb; gb <= ie; ie <= k; r <= k} .<gb - i>.
  (rbv: !$A.borrow(byte, l, c), k: int k, lead: !$A.arr(byte, lp, cp), pn: int pn,
   g: int g, ga: int ga, i: int i, gb: int gb, ie: int ie, r: int r, vs: variants): variants =
  if i + 1 >= gb then vs
  else let
    val prev = (if i > ga then ch(rbv, k, i - 1) else 0): int
    val matched = (ch(rbv, k, i) = 61 && ch(rbv, k, i + 1) = 61 && ~is_cmp(prev) && prev <> 33
      && (if i + 2 < gb then ch(rbv, k, i + 2) <> 61 else true)): bool
  in
    if matched then let
      val e = rhs_end(rbv, k, i + 2, gb, 0)
      var piece : $B.builder_v = $B.create()
      val () = bput_v(piece, " (")
      val () = put_stripped(rbv, k, i + 2, e, piece)
      val () = bput_v(piece, ") + 1 ")
      val st = guard_statement(rbv, k, lead, pn, g, i + 2, piece, e, ie, r)
      val vs2 = variant_add(vs, builder_of("guard=="), st, $B.create())
    in eq_variants(rbv, k, lead, pn, g, ga, i + 2, gb, ie, r, vs2) end
    else eq_variants(rbv, k, lead, pn, g, ga, i + 1, gb, ie, r, vs)
  end

(* The start of the last segment of [p, i) split by `;`, `&&` and `|` (re.split, from the left) *)
fun segment_start {l:agz}{c:pos}{k:nat | k <= c}{p,i:nat | p <= i; i <= k}{g:nat | g <= p} .<i - p>.
  (rbv: !$A.borrow(byte, l, c), k: int k, p: int p, i: int i, seg: int g): [r:nat | r <= i] int r =
  if p >= i then seg
  else let
    val x = ch(rbv, k, p)
  in
    if x = 59 || x = 124 then segment_start(rbv, k, p + 1, i, p + 1)
    else if x = 38 then
      (if p + 1 < i then (if ch(rbv, k, p + 1) = 38 then segment_start(rbv, k, p + 2, i, p + 2) else segment_start(rbv, k, p + 1, i, seg))
       else segment_start(rbv, k, p + 1, i, seg))
    else segment_start(rbv, k, p + 1, i, seg)
  end

(* Whether every byte of [a, b) is a word byte, a quote, a space, a plus, a star or a minus *)
fun bound_side {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (rbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): bool =
  if a >= b then true
  else let
    val x = ch(rbv, k, a)
  in
    if is_word(x) || x = 39 || x = 32 || x = 43 || x = 42 || x = 45 then bound_side(rbv, k, a + 1, b) else false
  end

(* The variants of `a < b` and `a <= b` (bound+1): the left side plus one *)
fun lt_variants {l,lp:agz}{c,cp:pos}{k:nat | k <= c}{pn:nat | pn <= cp}{g,ga,i,gb,ie,r:nat | g <= ga; ga <= i; i <= gb; gb <= ie; ie <= k; r <= k} .<gb - i>.
  (rbv: !$A.borrow(byte, l, c), k: int k, lead: !$A.arr(byte, lp, cp), pn: int pn,
   g: int g, ga: int ga, i: int i, gb: int gb, ie: int ie, r: int r, vs: variants): variants =
  if i >= gb then vs
  else let
    val prev = (if i > ga then ch(rbv, k, i - 1) else 0): int
    val next = (if i + 1 < gb then ch(rbv, k, i + 1) else 0): int
    val after = (if i + 2 < gb then ch(rbv, k, i + 2) else 0): int
    val starts = (ch(rbv, k, i) = 60 && ~is_cmp(prev) && prev <> 33 && prev <> 45): bool
    (* `<=` not followed by [=<>], else `<` not followed by [=<>] *)
    val stop = (if ~starts then 0 else if next = 61 then (if is_cmp(after) then 0 else 2) else if is_cmp(next) then 0 else 1): int
  in
    if stop = 0 then lt_variants(rbv, k, lead, pn, g, ga, i + 1, gb, ie, r, vs)
    else let
      val seg = segment_start(rbv, k, ga, i, ga)
      val s = skip_ws(rbv, k, (if seg >= ga then seg else ga): [x:nat | ga <= x; x <= i] int x, i)
      val t = trim_back(rbv, k, s, i)
      val vs2 = (if t > s && bound_side(rbv, k, s, t) then let
          var piece : $B.builder_v = $B.create()
          val () = put_char_v(piece, 40)
          val () = put_span(rbv, k, s, t, piece)
          val () = bput_v(piece, ") + 1 ")
          val st = guard_statement(rbv, k, lead, pn, g, s, piece, t, ie, r)
        in variant_add(vs, builder_of("bound+1"), st, $B.create()) end
        else vs): variants
      val i2 = (if i + 2 <= gb then (if stop = 2 then i + 2 else i + 1) else i + 1): [j:nat | i < j; j <= gb] int j
    in lt_variants(rbv, k, lead, pn, g, ga, i2, gb, ie, r, vs2) end
  end

(* The end of the digits from p *)
fun digits_stop {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (rbv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p
  else if is_digit(ch(rbv, k, p)) then digits_stop(rbv, k, p + 1, b)
  else p

(* The last position of [a, b) whose digit is not d, else ~1 *)
fun last_not {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (rbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, d: int): [r:int | r < b; r >= ~1] int r =
  if b <= a then ~1
  else if ch(rbv, k, b - 1) <> d then b - 1
  else last_not(rbv, k, a, b - 1, d)

fun put_repeat {i:nat} .<i>. (out: !$B.builder_v >> $B.builder_v, v: int, i: int i): void =
  if i <= 0 then () else let val () = put_char_v(out, v) in put_repeat(out, v, i - 1) end

(* The number written by the digits [a, b) plus one (up) or less one, as Python's str(int(..) +- 1); false when that is below 0 *)
fn put_number_changed {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a < b; b <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, up: bool, out: !$B.builder_v >> $B.builder_v): bool = let
  (* the leading zeros are not the number's *)
  fun zeros {p:nat | p <= b} .<b - p>. (rbv: !$A.borrow(byte, l, c), p: int p): [r:nat | p <= r; r <= b] int r =
    if p + 1 >= b then p
    else if ch(rbv, k, p) = 48 then zeros(rbv, p + 1)
    else p
  val s = zeros(rbv, a)
in
  if up then let
    val j = last_not(rbv, k, s, b, 57)
  in
    if j < 0 then let
      val () = put_char_v(out, 49)
    in put_repeat(out, 48, b - s); true end
    else if j < s then false
    else let
      val () = put_span(rbv, k, s, j, out)
      val () = put_char_v(out, ch(rbv, k, j) + 1)
    in put_repeat(out, 48, b - j - 1); true end
  end
  else let
    val j = last_not(rbv, k, s, b, 48)
  in
    if j < 0 then false
    else if j < s then false
    else let
      val d = ch(rbv, k, j) - 1 (* the digit before it, as a byte *)
    in
      if j = s && d = 48 && b - s > 1 then let
        val () = put_repeat(out, 57, b - j - 1)
      in true end
      else let
        val () = put_span(rbv, k, s, j, out)
        val () = put_char_v(out, d)
        val () = put_repeat(out, 57, b - j - 1)
      in true end
    end
  end
end

(* The variants of `>= N` and `<= N` (bound>=, bound<=): the bound tightened by one *)
fun digit_variants {l,lp:agz}{c,cp:pos}{k:nat | k <= c}{pn:nat | pn <= cp}{g,ga,i,gb,ie,r:nat | g <= ga; ga <= i; i <= gb; gb <= ie; ie <= k; r <= k} .<gb - i>.
  (rbv: !$A.borrow(byte, l, c), k: int k, lead: !$A.arr(byte, lp, cp), pn: int pn,
   g: int g, ga: int ga, i: int i, gb: int gb, ie: int ie, r: int r, vs: variants): variants =
  if i + 1 >= gb then vs
  else let
    val x = ch(rbv, k, i)
  in
    if (x = 62 || x = 60) && ch(rbv, k, i + 1) = 61 then let
      val d0 = skip_ws(rbv, k, i + 2, gb)
      val d1 = digits_stop(rbv, k, d0, gb)
    in
      if d1 > d0 then let
        val piece = $B.create()
        val fits = put_number_changed(rbv, k, d0, d1, x = 62, piece)
        val vs2 = (if fits then let
            val st = guard_statement(rbv, k, lead, pn, g, d0, piece, d1, ie, r)
          in variant_add(vs, builder_of(if x = 62 then "bound>=" else "bound<="), st, $B.create()) end
          else let val () = $B.builder_free(piece) in vs end): variants
      in digit_variants(rbv, k, lead, pn, g, ga, d1, gb, ie, r, vs2) end
      else digit_variants(rbv, k, lead, pn, g, ga, i + 1, gb, ie, r, vs)
    end
    else digit_variants(rbv, k, lead, pn, g, ga, i + 1, gb, ie, r, vs)
  end

(* ---- the proposition operators (prop_variants) ---- *)

(* The end of the word from p (up to whitespace) *)
fun word_stop {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p else if is_ws(ch(bv, k, p)) then p else word_stop(bv, k, p + 1, b)

(* Whether the sort tbv[a, b) is one of the int sorts by its first word *)
fn int_sort {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (tbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): bool = let
  val s = skip_ws(tbv, k, a, b)
  val e = word_stop(tbv, k, s, b)
in
  span_is(tbv, k, s, e, "int") || span_is(tbv, k, s, e, "nat") || span_is(tbv, k, s, e, "pos")
  || span_is(tbv, k, s, e, "intGte") || span_is(tbv, k, s, e, "intGt")
end

(* The identifiers of [p, b) (findall of an identifier), judged: ~1 when one is not of the sort the mode
   asks (1 an int sort; 2 bytes, or bcons or bnil), else their number *)
fun names_judged {l,lt:agz}{c,ct:pos}{k:nat | k <= c}{tn:nat | tn <= ct}{p,b:nat | p <= b; b <= k} .<b - p>.
  (rbv: !$A.borrow(byte, l, c), k: int k, tbv: !$A.borrow(byte, lt, ct), tn: int tn, p: int p, b: int b,
   mode: int, count: int): int =
  if p >= b then count
  else if is_ident_start(ch(rbv, k, p)) then let
    val e = ident_end(rbv, k, p + 1, b)
    val @(sa, sb) = sort_of(tbv, tn, 0, rbv, k, p, e, @(~1, ~1))
    val good = (if mode = 2 && (span_is(rbv, k, p, e, "bcons") || span_is(rbv, k, p, e, "bnil")) then true
      else if sa < 0 then false
      else if mode = 1 then int_sort(tbv, tn, sa, sb)
      else span_is(tbv, tn, sa, sb, "bytes")): bool
  in if good then names_judged(rbv, k, tbv, tn, e, b, mode, count + 1) else ~1 end
  else names_judged(rbv, k, tbv, tn, p + 1, b, mode, count)

(* ", " before every part but the first (a builder written in a branch is only merged at the end of a function) *)
fn put_sep (out: !$B.builder_v >> $B.builder_v, q: int): void =
  if q > 0 then bput_v(out, ", ") else ()

(* The argument [s, t), changed by the kind when it is the idx-th (1 plus one, 2 a byte consed, 3 a fresh variable) *)
fn put_arg {l:agz}{c:pos}{k:nat | k <= c}{s,t:nat | s <= t; t <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, s: int s, t: int t, q: int, idx: int, kind: int,
   out: !$B.builder_v >> $B.builder_v): void =
  if q <> idx then put_span(rbv, k, s, t, out)
  else if kind = 1 then let
    val () = put_char_v(out, 40)
    val () = put_span(rbv, k, s, t, out)
  in bput_v(out, ") + 1") end
  else if kind = 2 then let
    val () = bput_v(out, "bcons(0, ")
    val () = put_span(rbv, k, s, t, out)
  in put_char_v(out, 41) end
  else bput_v(out, "mutant_fresh")

(* The arguments of [a, b) joined by ", ", the idx-th changed by the kind *)
fun put_args {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}{q,n:nat | q <= n} .<n - q>.
  (rbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, q: int q, n: int n, idx: int, kind: int,
   out: !$B.builder_v >> $B.builder_v): void =
  if q >= n then ()
  else let
    val @(s, t) = part_at(rbv, k, a, b, 44, q)
    val () = put_sep(out, q)
    val () = put_arg(rbv, k, s, t, q, idx, kind, out)
  in put_args(rbv, k, a, b, q + 1, n, idx, kind, out) end

(* The proposition [pa, pb) whose name ends at the parenthesis po, with its idx-th argument changed *)
fn put_prop_changed {l:agz}{c:pos}{k:nat | k <= c}{pa,po,pb:nat | pa <= po; po + 2 <= pb; pb <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, pa: int pa, po: int po, pb: int pb, idx: int, kind: int,
   out: !$B.builder_v >> $B.builder_v): void = let
  val () = put_span(rbv, k, pa, po + 1, out)
  val n = parts_count(rbv, k, po + 1, pb - 1, 44)
  val () = put_args(rbv, k, po + 1, pb - 1, 0, n, idx, kind, out)
in put_char_v(out, 41) end

(* The q-th part of the tuple (ta, tb), the proposition changed when it is the part_j-th (from 1) *)
fn put_tuple_part {l:agz}{c:pos}{k:nat | k <= c}{ta,tb:nat | ta + 2 <= tb; tb <= k}{pa,po,pb:nat | pa <= po; po + 2 <= pb; pb <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, ta: int ta, tb: int tb, q: int, part_j: int,
   pa: int pa, po: int po, pb: int pb, idx: int, kind: int, out: !$B.builder_v >> $B.builder_v): void =
  if q + 1 = part_j then put_prop_changed(rbv, k, pa, po, pb, idx, kind, out)
  else let
    val @(s, t) = part_at(rbv, k, ta + 1, tb - 1, 44, q)
  in put_span(rbv, k, s, t, out) end

(* The parts of the tuple (ta, tb) joined by ", " in parentheses, the part_j-th (from 1) the proposition changed *)
fun put_tuple {l:agz}{c:pos}{k:nat | k <= c}{ta,tb:nat | ta + 2 <= tb; tb <= k}{pa,po,pb:nat | pa <= po; po + 2 <= pb; pb <= k}{q,n:nat | q <= n} .<n - q>.
  (rbv: !$A.borrow(byte, l, c), k: int k, ta: int ta, tb: int tb, q: int q, n: int n, part_j: int,
   pa: int pa, po: int po, pb: int pb, idx: int, kind: int, out: !$B.builder_v >> $B.builder_v): void =
  if q >= n then ()
  else let
    val () = put_sep(out, q)
    val () = put_tuple_part(rbv, k, ta, tb, q, part_j, pa, po, pb, idx, kind, out)
  in put_tuple(rbv, k, ta, tb, q + 1, n, part_j, pa, po, pb, idx, kind, out) end

(* The end of a proposition's name from p (word bytes, quote, dot, dollar) *)
fun prop_name_end {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (rbv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p
  else let val x = ch(rbv, k, p) in
    if is_ident_char(x) || x = 46 || x = 36 then prop_name_end(rbv, k, p + 1, b) else p
  end

(* Whether [a, b) has a digit *)
fn has_digit {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): bool = let
  fun go {p:nat | a <= p; p <= b} .<b - p>. (rbv: !$A.borrow(byte, l, c), p: int p): bool =
    if p >= b then false else if is_digit(ch(rbv, k, p)) then true else go(rbv, p + 1)
in go(rbv, a) end

(* Whether [s, t) is one identifier *)
fn is_name {l:agz}{c:pos}{k:nat | k <= c}{s,t:nat | s <= t; t <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, s: int s, t: int t): bool =
  if s >= t then false
  else if ~is_ident_start(ch(rbv, k, s)) then false
  else ident_end(rbv, k, s + 1, t) >= t

(* The variants of the idx-th argument of the proposition [pa, pb) and those before it (prop_variants, from the last argument) *)
fun prop_args {l,lt,lp:agz}{c,ct,cp:pos}{k:nat | k <= c}{tn:nat | tn <= ct}{pn:nat | pn <= cp}
  {pa,po,pb:nat | pa <= po; po + 2 <= pb; pb <= k}{ta,tb:nat | ta + 2 <= tb; tb <= k}{i:int | ~1 <= i} .<i + 1>.
  (rbv: !$A.borrow(byte, l, c), k: int k, tbv: !$A.borrow(byte, lt, ct), tn: int tn, lead: !$A.arr(byte, lp, cp), pn: int pn,
   pa: int pa, po: int po, pb: int pb, ta: int ta, tb: int tb, part_j: int, idx: int i, vs: variants): variants =
  if idx < 0 then vs
  else let
    val @(s, t) = part_at(rbv, k, po + 1, pb - 1, 44, idx)
    val ints = names_judged(rbv, k, tbv, tn, s, t, 1, 0)
    val digits = has_digit(rbv, k, s, t)
    val kind = (if ints >= 0 && (ints > 0 || digits) then 1
      else if names_judged(rbv, k, tbv, tn, s, t, 2, 0) > 0 then 2
      else if is_name(rbv, k, s, t) then 3
      else 0): int
    val @(sa, sb) = (if kind = 3 then sort_of(tbv, tn, 0, rbv, k, s, t, @(~1, ~1)) else @(~1, ~1)): found(tn)
    val kind2 = (if kind = 3 && (sa < 0 || sb <= sa) then 0 else kind): int
  in
    if kind2 = 0 then prop_args(rbv, k, tbv, tn, lead, pn, pa, po, pb, ta, tb, part_j, idx - 1, vs)
    else let
      var st : $B.builder_v = $B.create()
      val () = put_arr(lead, pn, 0, st)
      val () = (if part_j > 0 then let
          val () = put_char_v(st, 40)
          val n = parts_count(rbv, k, ta + 1, tb - 1, 44)
          val () = put_tuple(rbv, k, ta, tb, 0, n, part_j, pa, po, pb, idx, kind2, st)
        in put_char_v(st, 41) end
        else put_prop_changed(rbv, k, pa, po, pb, idx, kind2, st))
      var opb : $B.builder_v = $B.create()
      val () = (if part_j > 0 then let
          val () = bput_v(opb, "part")
          val () = put_int_v(opb, part_j)
        in put_char_v(opb, 32) end else ())
      val () = bput_v(opb, "arg")
      val () = put_int_v(opb, idx + 1)
      val () = (if kind2 = 1 then bput_v(opb, "+1") else if kind2 = 2 then bput_v(opb, ":bcons") else bput_v(opb, ":fresh"))
      var ex : $B.builder_v = $B.create()
      val () = (if sa >= 0 then (if kind2 = 3 then let
          val () = bput_v(ex, "{mutant_fresh: ")
          val () = put_span(tbv, tn, sa, sb, ex)
        in put_char_v(ex, 125) end else ()) else ())
      val vs2 = variant_add(vs, opb, st, ex)
    in prop_args(rbv, k, tbv, tn, lead, pn, pa, po, pb, ta, tb, part_j, idx - 1, vs2) end
  end

(* The variants of the proposition [pa, pb), Name(args), in the tuple (ta, tb) as its part_j-th (0: no tuple) *)
fn prop_variants {l,lt,lp:agz}{c,ct,cp:pos}{k:nat | k <= c}{tn:nat | tn <= ct}{pn:nat | pn <= cp}
  {pa,pb:nat | pa <= pb; pb <= k}{ta,tb:nat | ta + 2 <= tb; tb <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, tbv: !$A.borrow(byte, lt, ct), tn: int tn, lead: !$A.arr(byte, lp, cp), pn: int pn,
   pa: int pa, pb: int pb, ta: int ta, tb: int tb, part_j: int, vs: variants): variants =
  if pa >= pb then vs
  else if ~(is_ident_start(ch(rbv, k, pa)) || ch(rbv, k, pa) = 36) then vs
  else let
    val po = prop_name_end(rbv, k, pa + 1, pb)
  in
    if po + 1 >= pb then vs
    else if ch(rbv, k, po) <> 40 then vs
    else if ch(rbv, k, pb - 1) <> 41 then vs
    else let
      val n = parts_count(rbv, k, po + 1, pb - 1, 44)
    in prop_args(rbv, k, tbv, tn, lead, pn, pa, po, pb, ta, tb, part_j, n - 1, vs) end
  end

(* The variants of each part of the tuple (ta, tb), from the first *)
fun tuple_variants {l,lt,lp:agz}{c,ct,cp:pos}{k:nat | k <= c}{tn:nat | tn <= ct}{pn:nat | pn <= cp}
  {ta,tb:nat | ta + 2 <= tb; tb <= k}{q,n:nat | q <= n} .<n - q>.
  (rbv: !$A.borrow(byte, l, c), k: int k, tbv: !$A.borrow(byte, lt, ct), tn: int tn, lead: !$A.arr(byte, lp, cp), pn: int pn,
   ta: int ta, tb: int tb, q: int q, n: int n, vs: variants): variants =
  if q >= n then vs
  else let
    val @(s, t) = part_at(rbv, k, ta + 1, tb - 1, 44, q)
    val vs2 = prop_variants(rbv, k, tbv, tn, lead, pn, s, t, ta, tb, q + 1, vs)
  in tuple_variants(rbv, k, tbv, tn, lead, pn, ta, tb, q + 1, n, vs2) end

(* Whether [a, b) has one of < > = *)
fun has_cmp {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (rbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): bool =
  if a >= b then false else if is_cmp(ch(rbv, k, a)) then true else has_cmp(rbv, k, a + 1, b)

(* The inside of the group that opens at r and where it ends: (inside end, group end) *)
fn group_at {l:agz}{c:pos}{k:nat | k <= c}{r:nat | r < k}
  (rbv: !$A.borrow(byte, l, c), k: int k, r: int r): [ie,cut:nat | r + 1 <= ie; ie <= cut; cut <= k] @(int ie, int cut) = let
  val cut = balanced(rbv, k, r, k, 91, 93)
  val ie = inner_stop(r, cut)
in @(ie, cut) end

(* Whether a group's inside binds variables (binder_sorts is taken for it) *)
fn group_binds {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): bool =
  has_byte(rbv, k, a, b, 124) || (has_byte(rbv, k, a, b, 58) && ~has_cmp(rbv, k, a, b))

(* The binders of the statement's groups appended to the table *)
fun result_binders {l:agz}{c:pos}{k:nat | k <= c}{r:nat | r <= k} .<k - r>.
  (rbv: !$A.borrow(byte, l, c), k: int k, r: int r, out: !$B.builder_v >> $B.builder_v): void =
  if r >= k then ()
  else if ch(rbv, k, r) <> 91 then ()
  else let
    val @(ie, cut) = group_at(rbv, k, r)
    val () = (if group_binds(rbv, k, r + 1, ie) then binder_sorts(rbv, k, r + 1, ie, out) else ())
  in result_binders(rbv, k, skip_ws(rbv, k, cut, k), out) end

(* Where a group's guard starts: after its bar, else nowhere (its inside end) when it binds, else its inside *)
fn guard_start {r,ie,bar:nat | r + 1 <= bar; bar <= ie} (r: int r, ie: int ie, bar: int bar, binds: bool)
  : [x:nat | r + 1 <= x; x <= ie] int x =
  if bar < ie then bar + 1 else if binds then ie else r + 1

(* The groups of the statement from r, one at a time, then its proposition (mutate) *)
(* The statement after the last quantifier group, from r: the proposition operators *)
fn groups_rest {l,lt,lp:agz}{c,ct,cp:pos}{k:nat | k <= c}{tn:nat | tn <= ct}{pn:nat | pn <= cp}{r:nat | r <= k}
  (rbv: !$A.borrow(byte, l, c), k: int k, tbv: !$A.borrow(byte, lt, ct), tn: int tn,
   lead: $A.arr(byte, lp, cp), pn: int pn, r: int r, vs: variants): variants =
let
  val wa = skip_ws(rbv, k, r, k)
  val wb = trim_back(rbv, k, wa, k)
  (* a proposition Name(..) takes three bytes at least *)
  val vs2 = (if wa + 2 > wb then vs
    else if ch(rbv, k, wa) <> 40 then prop_variants(rbv, k, tbv, tn, lead, pn, wa, wb, wa, wb, 0, vs)
    else if balanced(rbv, k, wa, wb, 40, 41) < wb then prop_variants(rbv, k, tbv, tn, lead, pn, wa, wb, wa, wb, 0, vs)
    else let
      val n = parts_count(rbv, k, wa + 1, wb - 1, 44)
    in
      if n > 1 then tuple_variants(rbv, k, tbv, tn, lead, pn, wa, wb, 0, n, vs)
      else prop_variants(rbv, k, tbv, tn, lead, pn, wa, wb, wa, wb, 0, vs)
    end): variants
  val () = $A.free<byte>(lead)
in vs2 end

fun groups_walk {l,lt,lp:agz}{c,ct,cp:pos}{k:nat | k <= c}{tn:nat | tn <= ct}{pn:nat | pn <= cp}{r:nat | r <= k} .<k - r>.
  (rbv: !$A.borrow(byte, l, c), k: int k, tbv: !$A.borrow(byte, lt, ct), tn: int tn,
   lead: $A.arr(byte, lp, cp), pn: int pn, r: int r, vs: variants): variants =
  if r >= k then groups_rest(rbv, k, tbv, tn, lead, pn, r, vs)
  else if ch(rbv, k, r) = 91 then let
    val @(ie, cut) = group_at(rbv, k, r)
    val rest = skip_ws(rbv, k, cut, k)
    val bar = find_byte(rbv, k, r + 1, ie, 124)
    val binds = group_binds(rbv, k, r + 1, ie)
    val ga = guard_start(r, ie, bar, binds)
    val vs2 = (if skip_ws(rbv, k, ga, ie) < ie then let
        val v1 = eq_variants(rbv, k, lead, pn, r, ga, ga, ie, ie, rest, vs)
        val v2 = lt_variants(rbv, k, lead, pn, r, ga, ga, ie, ie, rest, v1)
      in digit_variants(rbv, k, lead, pn, r, ga, ga, ie, ie, rest, v2) end
      else vs): variants
    var np : $B.builder_v = $B.create()
    val () = put_arr(lead, pn, 0, np)
    val () = $A.free<byte>(lead)
    val () = put_span(rbv, k, r, cut, np)
    val () = put_char_v(np, 32)
    val @(na, nn) = own(np)
  in groups_walk(rbv, k, tbv, tn, na, nn, rest, vs2) end
  else groups_rest(rbv, k, tbv, tn, lead, pn, r, vs)

(* The variants of a statement rbv[0, k), oldest first, with the sorts of the table (mutate; keyword: mutate) *)
fn mutate_statement {l,lt:agz}{c,ct:pos}{k:nat | k <= c}{tn:nat | tn <= ct}
  (rbv: !$A.borrow(byte, l, c), k: int k, tbv: !$A.borrow(byte, lt, ct), tn: int tn): variants = let
  (* the probe: `[guard] void` becomes `[1 == 2] void` *)
  val probe = (if k <= 0 then false else if ch(rbv, k, 0) <> 91 then false else let
      val j = find_byte(rbv, k, 1, k, 93)
    in
      if j >= k then false
      else let val s = skip_ws(rbv, k, j + 1, k) in span_is(rbv, k, s, k, "void") end
    end): bool
  val vs0 = (if probe then variant_add(variant_nil(), builder_of("probe 1==2"), builder_of("[1 == 2] void"), $B.create())
    else variant_nil()): variants
  val @(pa, pn) = own($B.create())
  val vs = groups_walk(rbv, k, tbv, tn, pa, pn, 0, vs0)
in variants_reverse(vs, variant_nil()) end

(* ============================================================
   The chunks of a module and their declarations (Python's chunks_of and decls)
   ============================================================ *)

datatype decls(int, int) =
  | {k:int} decls_nil(k, 0) of ()
  | {k:int}{n:nat} decls_cons(k, n + 1) of (decl(k), decls(k, n))

fun decls_reverse {k:int}{n,j:nat} .<n>. (ds: decls(k, n), acc: decls(k, j)): decls(k, n + j) =
  case+ ds of
  | decls_nil() => acc
  | decls_cons(d, rest) => decls_reverse(rest, decls_cons(d, acc))

(* The first line from p that is not blank: its start (k when there is none) and its number *)
fun next_nonblank {l:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k} .<k - p>.
  (s: !$A.borrow(byte, l, c), k: int k, p: int p, line: int): @([q:nat | p <= q; q <= k] int q, int) =
  if p >= k then @(k, line)
  else let
    val e = line_stop(s, k, p)
  in
    if skip_ws(s, k, p, e) < e then @(p, line)
    else if e >= k then @(k, line)
    else next_nonblank(s, k, e + 1, line + 1)
  end

(* From the line at p, the chunk so far ending at e: the end of its last line, where the line after it starts,
   and the number of that line *)
fun chunk_stop {l:agz}{c:pos}{k:nat | k <= c}{a,e,p:nat | a <= e; e < p; p <= k} .<k - p>.
  (s: !$A.borrow(byte, l, c), k: int k, a: int a, p: int p, line: int, e: int e)
  : @([x:nat | a <= x; x <= k] int x, [q:nat | a < q; q <= k] int q, int) =
  if p >= k then @(e, k, line)
  else let
    val f = line_stop(s, k, p)
  in
    if skip_ws(s, k, p, f) >= f then @(e, p, line)
    else if f >= k then @(f, k, line + 1)
    else chunk_stop(s, k, a, f + 1, line + 1, f)
  end

(* The chunk whose first line starts at a, line number first: the end of its last line, where the line after it
   starts, and that line's number *)
fn chunk_at {l:agz}{c:pos}{k:nat | k <= c}{a:nat | a < k}
  (s: !$A.borrow(byte, l, c), k: int k, a: int a, first: int)
  : @([x:nat | a <= x; x <= k] int x, [q:nat | a < q; q <= k] int q, int) = let
  val e0 = line_stop(s, k, a)
in
  if e0 >= k then @(e0, k, first + 1) else chunk_stop(s, k, a, e0 + 1, first + 1, e0)
end

(* The declarations of the chunks from p, newest first *)
fun decls_walk {l:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k}{n:nat} .<k - p>.
  (s: !$A.borrow(byte, l, c), k: int k, p: int p, line: int, acc: decls(k, n)): [m:nat] decls(k, m) = let
  val @(a, first) = next_nonblank(s, k, p, line)
in
  if a >= k then acc
  else let
    val e0 = line_stop(s, k, a)
    val @(b, q, last) = chunk_at(s, k, a, first)
    val acc2 = (if starts_decl(s, k, a, e0) then let
        val d = decl_parse(s, k, a, b, first, last)
      in if d.ok then decls_cons(d, acc) else acc end
      else acc): [m:nat] decls(k, m)
  in decls_walk(s, k, q, last, acc2) end
end

(* ============================================================
   The lemmas of a module (Python's Lemma and lemmas_of)
   ============================================================ *)

(* A lemma, as spans of the module (stripped and original texts share their offsets) *)
typedef lemma(k:int) = @{
  name= span(k), public= bool, short_kw= bool,
  head= span(k),               (* the declaration's head, for its quantifier groups and their sorts *)
  has_metric= bool, metric= span(k),
  args= span(k),               (* the declaration's arguments *)
  impl_args= span(k),          (* the primplement's (a public lemma's) *)
  result= span(k),             (* the statement *)
  body= span(k),               (* the proof: the declaration's, or the primplement's *)
  ins= ps(k),                  (* the end of the chunk that defines it: its copies go after it *)
  inplace= bool,               (* public, and its body names it: it cannot be copied *)
  decl_qe= ps(k), impl_qe= ps(k), decl_first= bool,
  first= int,                  (* the first line (from 0) of its declaration and primplement *)
  stop= ps(k)                  (* the end of the later of the two *)
}

(* Whether s[a, ae) and s[b, be) are the same bytes *)
fun same_in_from {l:agz}{c:pos}{k:nat | k <= c}{a,b,n,i:nat | a + n <= k; b + n <= k; i <= n} .<n - i>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, n: int n, i: int i): bool =
  if i >= n then true
  else if ch(bv, k, a + i) <> ch(bv, k, b + i) then false
  else same_in_from(bv, k, a, b, n, i + 1)

fn same_in {l:agz}{c:pos}{k:nat | k <= c}{a,ae,b,be:nat | a <= ae; ae <= k; b <= be; be <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, ae: int ae, b: int b, be: int be): bool =
  if ae - a <> be - b then false else same_in_from(bv, k, a, b, ae - a, 0)

(* The first declaration of ds that is no primplement and names s[a, b) *)
fun find_decl {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}{n:nat} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, ds: decls(k, n), a: int a, b: int b): @(bool, decl(k)) =
  case+ ds of
  | decls_nil() => @(false, no_decl{k}())
  | decls_cons(d, rest) => let
      val @(da, db) = d.name
      val plain = (case+ d.kw of KwPrimplement() => false | _ => true): bool
    in
      if plain && same_in(s, k, da, db, a, b) then @(true, d)
      else find_decl(s, k, rest, a, b)
    end

(* Whether the word w[wa, wb) is at p of [a, b), with no identifier byte before or after it *)
fn word_at {l:agz}{c:pos}{k:nat | k <= c}{a,p,b:nat | a <= p; p <= b; b <= k}{wa,wb:nat | wa < wb; wb <= k}
  (o: !$A.borrow(byte, l, c), k: int k, a: int a, p: int p, b: int b, wa: int wa, wb: int wb): bool =
  if p + (wb - wa) > b then false
  else if ~same_in(o, k, p, p + (wb - wa), wa, wb) then false
  else if p > a && is_ident_char(ch(o, k, p - 1)) then false
  else if p + (wb - wa) < b && is_ident_char(ch(o, k, p + (wb - wa))) then false
  else true

(* Whether the text [a, b) names the word w[wa, wb) as a whole word (`(?<![\w'])name(?![\w'])`) *)
fun names_word {l:agz}{c:pos}{k:nat | k <= c}{a,p,b:nat | a <= p; p <= b; b <= k}{wa,wb:nat | wa < wb; wb <= k} .<b - p>.
  (o: !$A.borrow(byte, l, c), k: int k, a: int a, p: int p, b: int b, wa: int wa, wb: int wb): bool =
  if p + (wb - wa) > b then false
  else if word_at(o, k, a, p, b, wa, wb) then true
  else names_word(o, k, a, p + 1, b, wa, wb)

(* Whether the quantifier groups of two heads bind the same names *)
fn binders_same {l:agz}{c:pos}{k:nat | k <= c}{a1,b1,a2,b2:nat | a1 <= b1; b1 <= k; a2 <= b2; b2 <= k}
  (s: !$A.borrow(byte, l, c), k: int k, a1: int a1, b1: int b1, a2: int a2, b2: int b2): bool = let
  var x : $B.builder_v = $B.create()
  val () = head_groups(s, k, a1, b1, 2, x)
  var y : $B.builder_v = $B.create()
  val () = head_groups(s, k, a2, b2, 2, y)
  val @(xa, xn) = own(x)
  val @(ya, yn) = own(y)
  val same = arr_same(xa, xn, ya, yn)
  val () = $A.free<byte>(xa)
  val () = $A.free<byte>(ya)
in same end

(* Whether a #pub declaration and its primplement can make one copy (Lemma.parts): as many arguments,
   none with a proof bar, the same binders *)
fn public_ok {l:agz}{c:pos}{k:nat | k <= c}
  (s: !$A.borrow(byte, l, c), k: int k, dd: decl(k), i: decl(k)): bool = let
  val @(da, db) = dd.args
  val @(ia, ib) = i.args
  val @(ha, hb) = dd.head
  val @(ja, jb) = i.head
in
  if parts_count(s, k, da, db, 44) <> parts_count(s, k, ia, ib, 44) then false
  else if has_byte(s, k, da, db, 124) then false
  else binders_same(s, k, ha, hb, ja, jb)
end

(* Whether the word list of the command line from p names s[a, b) after an `--only`, or has no `--only` *)
fun only_scan {la,l:agz}{c:pos}{t:nat | t <= 65536}{p:nat | p <= t}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<t - p>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, p: int p, s: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b,
   seen: bool): bool =
  if p >= t then ~seen
  else let
    val w = find_byte(abv, t, p, t, 0)
  in
    if span_is(abv, t, p, w, "--only") then
      (if w >= t then ~seen
       else let
         val v = find_byte(abv, t, w + 1, t, 0)
       in
         if same_span(abv, t, w + 1, v, s, k, a, b) then true
         else if v >= t then false
         else only_scan(abv, t, v + 1, s, k, a, b, true)
       end)
    else if w >= t then ~seen
    else only_scan(abv, t, w + 1, s, k, a, b, seen)
  end

(* Whether the names zbv[p, zn), each ended by a line feed, hold s[a, b) (keyword: mutate diff) *)
fun name_listed {lz,l:agz}{cz,c:pos}{zn:nat | zn <= cz}{p:nat | p <= zn}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<zn - p>.
  (zbv: !$A.borrow(byte, lz, cz), zn: int zn, p: int p, s: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): bool =
  if p >= zn then false
  else let
    val e = find_byte(zbv, zn, p, zn, 10)
  in
    if same_span(zbv, zn, p, e, s, k, a, b) then true
    else if e >= zn then false
    else name_listed(zbv, zn, e + 1, s, k, a, b)
  end

(* The lemma a private prfun or prfn defines *)
fn private_lemma {k:nat} (d: decl(k)): lemma(k) = let
  val @(_, cb) = d.chunk
in
  @{name= d.name, public= false, short_kw= (case+ d.kw of KwPrfn() => true | _ => false): bool,
    head= d.head, has_metric= d.has_metric, metric= d.metric, args= d.args, impl_args= d.args,
    result= d.result, body= d.body, ins= cb, inplace= false, decl_qe= d.quant_end, impl_qe= d.quant_end,
    decl_first= true, first= d.first, stop= cb}
end

(* The lemma a #pub declaration dd and its primplement i define: the declaration's statement, the
   primplement's argument names and body *)
fn public_lemma {l:agz}{c:pos}{k:nat | k <= c}
  (o: !$A.borrow(byte, l, c), k: int k, dd: decl(k), i: decl(k)): lemma(k) = let
  val @(da, db) = dd.chunk
  val @(ia, ib) = i.chunk
  val @(na, nb) = i.name
  val @(ba, bb) = i.body
  val recursive = (if na < nb then names_word(o, k, ba, ba, bb, na, nb) else false): bool
in
  @{name= i.name, public= true, short_kw= true,
    head= dd.head, has_metric= false, metric= @(0, 0), args= dd.args, impl_args= i.args,
    result= dd.result, body= i.body, ins= ib, inplace= recursive, decl_qe= dd.quant_end, impl_qe= i.quant_end,
    decl_first= da <= ia, first= (if dd.first <= i.first then dd.first else i.first): int,
    stop= (if db >= ib then db else ib): ps(k)}
end

(* ============================================================
   The mutants of each lemma: its control and its variants
   ============================================================ *)

(* A mutant: its number, whether it is the control, its operator, statement and added quantifier, the lines
   of its copy in the module last written (from 1, both included), and how the compiler judged it
   (0 not yet, 1 REJECTED, 2 BROKEN, 3 CONTROL-FAILED, 4 accepted) *)
datavtype mlist(int) =
  | mnil(0) of ()
  | {m:nat}{lo,ls,le:agz}{co,cs,ce:pos}{no:nat | no <= co}{ns:nat | ns <= cs}{ne:nat | ne <= ce}
    mcons(m + 1) of (int, bool, $A.arr(byte, lo, co), int no, $A.arr(byte, ls, cs), int ns, $A.arr(byte, le, ce), int ne,
      int, int, int, mlist(m))

fun mlist_free {m:nat} .<m>. (ms: mlist(m)): void =
  case+ ms of
  | ~mnil() => ()
  | ~mcons(_, _, o, _, s, _, e, _, _, _, _, rest) => let
      val () = $A.free<byte>(o)
      val () = $A.free<byte>(s)
      val () = $A.free<byte>(e)
    in mlist_free(rest) end

fun mlist_reverse {m,j:nat} .<m>. (ms: mlist(m), acc: mlist(j)): mlist(m + j) =
  case+ ms of
  | ~mnil() => acc
  | ~mcons(n, c, o, on, s, sn, e, en, f, l, st, rest) => mlist_reverse(rest, mcons(n, c, o, on, s, sn, e, en, f, l, st, acc))

(* The variants put on the list (newest first), numbered from num: the list and the next number *)
fun mlist_add {m,j:nat} .<m>. (vs: variant_list(m), num: int, acc: mlist(j)): @(mlist(m + j), int) =
  case+ vs of
  | ~variant_nil() => @(acc, num)
  | ~variant_cons(o, on, s, sn, e, en, rest) => mlist_add(rest, num + 1, mcons(num, false, o, on, s, sn, e, en, 0, 0, 0, acc))

(* The number of mutants that are not controls *)
fun mlist_variants {m:nat} .<m>. (ms: !mlist(m)): int =
  case+ ms of
  | mnil() => 0
  | mcons(_, c, _, _, _, _, _, _, _, _, _, rest) => let
      val here = (if c then 0 else 1): int
    in here + mlist_variants(rest) end

(* The control and the variants of a lemma, numbered from num (Python's build): oldest first, and the next number *)
fn lemma_mutants {l:agz}{c:pos}{k:nat | k <= c}
  (s: !$A.borrow(byte, l, c), k: int k, lm: lemma(k), num: int): @([m:nat] mlist(m), int) = let
  val @(ra, rb) = lm.result
  val @(ha, hb) = lm.head
  var st : $B.builder_v = $B.create()
  val () = put_span(s, k, ra, rb, st)
  val @(sa, sn) = own(st)
  val @(fz, rbv) = $A.freeze<byte>(sa)
  var tb : $B.builder_v = $B.create()
  val () = head_groups(s, k, ha, hb, 1, tb)
  val () = result_binders(rbv, sn, 0, tb)
  val @(ta, tn) = own(tb)
  val @(tfz, tbv) = $A.freeze<byte>(ta)
  val vs = mutate_statement(rbv, sn, tbv, tn)
  val () = $A.drop<byte>(tfz, tbv)
  val () = $A.free<byte>($A.thaw<byte>(tfz))
  val () = $A.drop<byte>(fz, rbv)
  val sa2 = $A.thaw<byte>(fz)
  val @(oa, on) = own(builder_of("control"))
  val @(ea, en) = own($B.create())
  val control = mcons(num, true, oa, on, sa2, sn, ea, en, 0, 0, 0, mnil())
  val @(all, next) = mlist_add(vs, num + 1, control)
in @(mlist_reverse(all, mnil()), next) end

(* The lemmas of a module, each with its usable flag (its control checked) and its mutants *)
datavtype lemmalist(int, int) =
  | {k:int} lnil(k, 0) of ()
  | {k:int}{n,m:nat} lcons(k, n + 1) of (lemma(k), bool, mlist(m), lemmalist(k, n))

fun lemmalist_free {k:int}{n:nat} .<n>. (ls: lemmalist(k, n)): void =
  case+ ls of
  | ~lnil() => ()
  | ~lcons(_, _, ms, rest) => let val () = mlist_free(ms) in lemmalist_free(rest) end

fun lemmalist_reverse {k:int}{n,j:nat} .<n>. (ls: lemmalist(k, n), acc: lemmalist(k, j)): lemmalist(k, n + j) =
  case+ ls of
  | ~lnil() => acc
  | ~lcons(lm, u, ms, rest) => lemmalist_reverse(rest, lcons(lm, u, ms, acc))

(* The lemmas of the declarations ds (all: every declaration of the module), newest first, with their mutants
   numbered from num; only those the command line names with --only, when it names any (Python's lemmas_of and build) *)
fun lemmas_walk {lo,ls,la,lz:agz}{co,cs,cz:pos}{k:nat | k <= co; k <= cs}{t:nat | t <= 65536}{p:nat | p <= t}{zn:nat | zn <= cz}
  {n,na,j:nat} .<n>.
  (o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, all: decls(k, na), ds: decls(k, n),
   abv: !$A.borrow(byte, la, 65536), t: int t, p: int p, zbv: !$A.borrow(byte, lz, cz), zn: int zn, zall: bool,
   num: int, acc: lemmalist(k, j)): [m:nat] lemmalist(k, m) =
  case+ ds of
  | decls_nil() => acc
  | decls_cons(d, rest) => let
      val @(na, nb) = d.name
      val is_impl = (case+ d.kw of KwPrimplement() => true | _ => false): bool
      val @(found, dd) = (if is_impl then find_decl(s, k, all, na, nb) else @(false, d)): @(bool, decl(k))
      val take = (if ~only_scan(abv, t, p, s, k, na, nb, false) then 0
        else if ~(zall || name_listed(zbv, zn, 0, s, k, na, nb)) then 0
        else if is_impl then (if found && dd.has_result && ~dd.has_body then (if public_ok(s, k, dd, d) then 2 else 0) else 0)
        else if d.has_body && d.has_result then 1
        else 0): int
    in
      if take = 0 then lemmas_walk(o, s, k, all, rest, abv, t, p, zbv, zn, zall, num, acc)
      else let
        val lm = (if take = 2 then public_lemma(o, k, dd, d) else private_lemma{k}(d)): lemma(k)
        val @(ms, next) = lemma_mutants(s, k, lm, num)
      in lemmas_walk(o, s, k, all, rest, abv, t, p, zbv, zn, zall, next, lcons(lm, false, ms, acc)) end
    end

(* ============================================================
   The module written with the copies (Python's text_of and insert)
   ============================================================ *)

(* bv[a, b) put on the rope: the line feeds in it *)
fn rope_span {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (r: !$B.sized_rope, bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): int = let
  val () = $B.sized_rope_copy(r, bv, a, b)
in feeds(bv, k, a, b, 0) end

(* bv[a, b) put on the rope when a < b: the line feeds in it *)
fn rope_between {l:agz}{c:pos}{k:nat | k <= c}
  (r: !$B.sized_rope, bv: !$A.borrow(byte, l, c), k: int k, a: ps(k), b: ps(k)): int =
  if a < b then rope_span(r, bv, k, a, b) else 0

(* x[i, n) put on the rope, each run of spaces as one space (re.sub('  +', ' ')): the line feeds in it *)
fun rope_collapsed {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, x: !$A.arr(byte, l, c), n: int n, i: int i, space: bool, nl: int): int =
  if i >= n then nl
  else let
    val v = byte2int0($A.get<byte>(x, i))
  in
    if v = 32 && space then rope_collapsed(r, x, n, i + 1, true, nl)
    else let
      val () = rput(r, v)
    in rope_collapsed(r, x, n, i + 1, v = 32, if v = 10 then nl + 1 else nl) end
  end

(* x[i, n) put on the rope *)
fun rope_arr {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, x: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let val () = rput(r, byte2int0($A.get<byte>(x, i))) in rope_arr(r, x, n, i + 1) end

(* The end of a run of word bytes (\w) from p *)
fun word_end {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p else if is_word(ch(bv, k, p)) then word_end(bv, k, p + 1, b) else p

(* Where an argument's type starts: after a leading `name :` (re.sub(r"^\w+\s*:\s*", "")) *)
fn after_name_colon {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): [r:nat | a <= r; r <= b] int r = let
  val w = word_end(bv, k, a, b)
in
  if w <= a then a
  else let
    val x = skip_ws(bv, k, w, b)
  in
    if x >= b then a
    else if ch(bv, k, x) = 58 then skip_ws(bv, k, x + 1, b)
    else a
  end
end

(* Whether one of the parts q.. of [a, b) is not empty (any(decl_args)) *)
fun any_part {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}{q,n:nat | q <= n} .<n - q>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, q: int q, n: int n): bool =
  if q >= n then false
  else let
    val @(x, y) = part_at(bv, k, a, b, 44, q)
  in if y > x then true else any_part(bv, k, a, b, q + 1, n) end

(* A public lemma's arguments: the primplement's names with the declaration's types *)
fun put_pub_args {l:agz}{c:pos}{k:nat | k <= c}{da,db,ia,ib:nat | da <= db; db <= k; ia <= ib; ib <= k}{q,n:nat | q <= n} .<n - q>.
  (s: !$A.borrow(byte, l, c), k: int k, da: int da, db: int db, ia: int ia, ib: int ib, q: int q, n: int n,
   out: !$B.builder_v >> $B.builder_v): void =
  if q >= n then ()
  else let
    val @(xa, xb) = part_at(s, k, ia, ib, 44, q)
    val @(ya, yb) = part_at(s, k, da, db, 44, q)
    val () = put_sep(out, q)
    val () = put_span(s, k, xa, xb, out)
    val () = bput_v(out, ": ")
    val z = after_name_colon(s, k, ya, yb)
    val () = put_span(s, k, z, yb, out)
  in put_pub_args(s, k, da, db, ia, ib, q + 1, n, out) end

(* The copy's name, `_mutant_<n>_<name>` *)
fn put_private_name {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (s: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, num: int, out: !$B.builder_v >> $B.builder_v): void = let
  val () = bput_v(out, "_mutant_")
  val () = put_int_v(out, num)
  val () = put_char_v(out, 95)
in put_span(s, k, a, b, out) end

(* The body o[p, b) put on the rope with the lemma name w[wa, wb) as the copy's name: the line feeds in it *)
fun rope_body {l:agz}{c:pos}{k:nat | k <= c}{a,p,b:nat | a <= p; p <= b; b <= k}{wa,wb:nat | wa < wb; wb <= k} .<b - p>.
  (r: !$B.sized_rope, o: !$A.borrow(byte, l, c), k: int k, a: int a, p: int p, b: int b, wa: int wa, wb: int wb,
   num: int, nl: int): int =
  if p >= b then nl
  else if (if p + (wb - wa) <= b then word_at(o, k, a, p, b, wa, wb) else false) then
    (if p + (wb - wa) <= b then let
      var nb : $B.builder_v = $B.create()
      val () = put_private_name(o, k, wa, wb, num, nb)
      val () = $B.sized_rope_append(r, nb)
    in rope_body(r, o, k, a, p + (wb - wa), b, wa, wb, num, nl) end
    else nl)
  else let
    val v = ch(o, k, p)
    val () = rput(r, v)
  in rope_body(r, o, k, a, p + 1, b, wa, wb, num, if v = 10 then nl + 1 else nl) end

(* The head of a copy, before its spaces are collapsed: prfun NAME QUANTIFIERS EXTRA METRIC (ARGS)\n  : STATEMENT = *)
fn put_head {l:agz}{c:pos}{k:nat | k <= c}{ls,le:agz}{cs,ce:pos}{ns:nat | ns <= cs}{ne:nat | ne <= ce}
  (s: !$A.borrow(byte, l, c), k: int k, lm: lemma(k), num: int,
   st: !$A.arr(byte, ls, cs), sn: int ns, ex: !$A.arr(byte, le, ce), en: int ne, out: !$B.builder_v >> $B.builder_v): void = let
  val @(na, nb) = lm.name
  val @(ha, hb) = lm.head
  val @(ma, mb) = lm.metric
  val @(aa, ab) = lm.args
  val @(ia, ib) = lm.impl_args
  val () = (if lm.short_kw && ~lm.has_metric then bput_v(out, "prfn ") else bput_v(out, "prfun "))
  val () = put_private_name(s, k, na, nb, num, out)
  val () = put_char_v(out, 32)
  val () = head_groups(s, k, ha, hb, 0, out)
  val () = put_arr(ex, en, 0, out)
  val () = put_char_v(out, 32)
  val () = (if lm.has_metric then put_span(s, k, ma, mb, out) else ())
  val () = bput_v(out, " (")
  val () = (if ~lm.public then put_span(s, k, aa, ab, out)
    else let
      val n = parts_count(s, k, aa, ab, 44)
    in if any_part(s, k, aa, ab, 0, n) then put_pub_args(s, k, aa, ab, ia, ib, 0, n, out) else () end)
  val () = bput_v(out, ")\n  : ")
  val () = put_arr(st, sn, 0, out)
in bput_v(out, " =") end

(* The copy of a mutant after a blank line: "\n\n(* label *)\nHEAD\nBODY\n" on the rope; the line feeds in it *)
fn rope_mutant {lo,ls:agz}{co,cs:pos}{k:nat | k <= co; k <= cs}{lp,lt,le:agz}{cp,ct,ce:pos}{np:nat | np <= cp}{nt:nat | nt <= ct}{ne:nat | ne <= ce}
  (r: !$B.sized_rope, o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, lm: lemma(k), num: int, control: bool,
   opa: !$A.arr(byte, lp, cp), on: int np, st: !$A.arr(byte, lt, ct), sn: int nt, ex: !$A.arr(byte, le, ce), en: int ne): int = let
  val @(na, nb) = lm.name
  val @(ba, bb) = lm.body
  val () = rbput(r, "\n\n(* ")
  val () = (if control then rbput(r, "control") else let
      val () = rbput(r, "mutant ")
    in rope_arr(r, opa, on, 0) end)
  val () = rbput(r, " of ")
  val _ = rope_span(r, s, k, na, nb)
  val () = rbput(r, " *)\n")
  var hb : $B.builder_v = $B.create()
  val () = put_head(s, k, lm, num, st, sn, ex, en, hb)
  val @(ha, hn) = own(hb)
  val head_nl = rope_collapsed(r, ha, hn, 0, false, 0)
  val () = $A.free<byte>(ha)
  val () = rbput(r, "\n")
  val body_nl = (if na < nb then rope_body(r, o, k, ba, ba, bb, na, nb, num, 0) else rope_span(r, o, k, ba, bb)): int
  val () = rbput(r, "\n")
in 5 + head_nl + body_nl end

(* Whether a mutant is written in this round: 0 the controls, 1 the mutants still pending, 2 none (the module as it was) *)
fn chosen (round: int, inplace: bool, usable: bool, control: bool, status: int): bool =
  if inplace then false
  else if round = 0 then control
  else if round = 1 then (~control && usable && status = 0)
  else false

(* The mutants of one lemma written after it; each written one gets its lines *)
fun emit_mutants {lo,ls:agz}{co,cs:pos}{k:nat | k <= co; k <= cs}{m:nat} .<m>.
  (r: !$B.sized_rope, o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, lm: lemma(k), usable: bool,
   ms: !mlist(m), round: int, pos: ps(k), nl: int): @(ps(k), int) =
  case+ ms of
  | mnil() => @(pos, nl)
  | @mcons(num, control, opa, on, st, sn, ex, en, first, last, status, rest) =>
    if chosen(round, lm.inplace, usable, control, status) then let
      val ins = lm.ins
      val @(pos2, nl2) = (if ins > pos then @(ins, nl + rope_span(r, o, k, pos, ins)) else @(pos, nl)): @(ps(k), int)
      val () = first := nl2 + 3
      val nl3 = nl2 + rope_mutant(r, o, s, k, lm, num, control, opa, on, st, sn, ex, en)
      val () = last := nl3 + 1
      val res = emit_mutants(r, o, s, k, lm, usable, rest, round, pos2, nl3)
      prval () = fold@(ms)
    in res end
    else let
      val res = emit_mutants(r, o, s, k, lm, usable, rest, round, pos, nl)
      prval () = fold@(ms)
    in res end

fun emit_lemmas {lo,ls:agz}{co,cs:pos}{k:nat | k <= co; k <= cs}{n:nat} .<n>.
  (r: !$B.sized_rope, o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, lms: !lemmalist(k, n),
   round: int, pos: ps(k), nl: int): @(ps(k), int) =
  case+ lms of
  | lnil() => @(pos, nl)
  | @lcons(lm, usable, ms, rest) => let
      val @(p2, n2) = emit_mutants(r, o, s, k, lm, usable, ms, round, pos, nl)
      val res = emit_lemmas(r, o, s, k, rest, round, p2, n2)
      prval () = fold@(lms)
    in res end

(* bv[a, b) on stderr *)
fun print_err_span {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): void =
  if a >= b then ()
  else let
    val () = prerr_char(int2char0(ch(bv, k, a)))
  in print_err_span(bv, k, a + 1, b) end

(* The line feeds of x[i, n) *)
fun arr_feeds {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (x: !$A.arr(byte, l, c), n: int n, i: int i, acc: int): int =
  if i >= n then acc
  else arr_feeds(x, n, i + 1, if byte2int0($A.get<byte>(x, i)) = 10 then acc + 1 else acc)

(* n less one, and 0 for 0 *)
fn pred_nat {n:nat} (n: int n): [x:nat | x <= n; x < n || n == 0] int x =
  if n > 0 then n - 1 else 0

(* A path of the command line, NUL-ended, in an array of its own *)
fn arg_path {la:agz}{t:nat | t <= 65536}{a,b:nat | a <= b; b <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, a: int a, b: int b)
  : [l:agz][c:pos][n:nat | n < c; c <= $B.BUILDER_CAP] @($A.arr(byte, l, c), int n) = let
  var pb : $B.builder_v = $B.create()
  val () = put_span(abv, t, a, b, pb)
  val () = put_char_v(pb, 0)
  val @(arr, n) = $B.into_arr(pb)
  val m = pred_nat(n)
in @(arr, m) end

(* The rope written to the module file; false (and said) when it could not be *)
fn write_rope {la:agz}{t:nat | t <= 65536}{a,b:nat | a <= b; b <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, a: int a, b: int b, r: $B.sized_rope): bool = let
  val cs = rope_text(r)
  val @(pa, pn) = arg_path(abv, t, a, b)
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val w = write_file_from_rope(pbv, pn, cs)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val () = text_list_free(cs)
in
  case+ w of
  | ~Wrote() => true
  | ~NotWritten(_) => let
      val () = prerr! ("error: bats mutate: ")
      val () = print_err_span(abv, t, a, b)
      val () = prerr! (" could not be written\n")
    in false end
  | ~WriteTooLarge() => let
      val () = prerr! ("error: bats mutate: ")
      val () = print_err_span(abv, t, a, b)
      val () = prerr! (" is too large to write\n")
    in false end
end

(* The module written with the mutants of a round after their lemmas (round 2: the module as it was) *)
fn emit_round {lo,ls,la:agz}{co,cs:pos}{k:nat | k <= co; k <= cs}{n:nat}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, lms: !lemmalist(k, n), round: int,
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb): bool = let
  val r = $B.sized_rope_create()
  val @(pos, _) = emit_lemmas(r, o, s, k, lms, round, 0, 0)
  val _ = rope_between(r, o, k, pos, k)
in write_rope(abv, t, fa, fb, r) end

(* The module with one mutant of a public lemma written in place: its statement where the declaration states it,
   its quantifier added to the declaration and the primplement (Python's inplace_edit): the line after the two *)
fn emit_inplace {lo,la:agz}{co:pos}{k:nat | k <= co}{lt,le:agz}{ct,ce:pos}{nt:nat | nt <= ct}{ne:nat | ne <= ce}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (o: !$A.borrow(byte, lo, co), k: int k, lm: lemma(k), st: !$A.arr(byte, lt, ct), sn: int nt, ex: !$A.arr(byte, le, ce), en: int ne,
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb): @(bool, int) = let
  val r = $B.sized_rope_create()
  val @(ra, rb) = lm.result
  val dq = lm.decl_qe
  val iq = lm.impl_qe
  fn extra (r: !$B.sized_rope, ex: !$A.arr(byte, le, ce), en: int ne): void =
    if en > 0 then let val () = rbput(r, " ") in rope_arr(r, ex, en, 0) end else ()
  val () = (if lm.decl_first then let
      val _ = rope_between(r, o, k, 0, dq)
      val () = extra(r, ex, en)
      val _ = rope_between(r, o, k, dq, ra)
      val () = rope_arr(r, st, sn, 0)
      val _ = rope_between(r, o, k, rb, iq)
      val () = extra(r, ex, en)
      val _ = rope_between(r, o, k, iq, k)
    in () end
    else let
      val _ = rope_between(r, o, k, 0, iq)
      val () = extra(r, ex, en)
      val _ = rope_between(r, o, k, iq, dq)
      val () = extra(r, ex, en)
      val _ = rope_between(r, o, k, dq, ra)
      val () = rope_arr(r, st, sn, 0)
      val _ = rope_between(r, o, k, rb, k)
    in () end)
  val last = feeds(o, k, 0, lm.stop, 0) + 1 + arr_feeds(st, sn, 0, 0) - feeds(o, k, ra, rb, 0)
in @(write_rope(abv, t, fa, fb, r), last) end

(* ============================================================
   Running bats check (keyword: mutate)
   ============================================================ *)

(* The file the check's output goes to, in the directory the check runs in: not build/, which a check may remove
   and make again while it runs; removed when the module is done (keyword: mutate log) *)
fn log_path (): [l:agz][c:pos][n:nat | n < c; c <= $B.BUILDER_CAP] @($A.arr(byte, l, c), int n) = let
  var pb : $B.builder_v = $B.create()
  val () = bput_v(pb, ".bats-mutate.log")
  val () = put_char_v(pb, 0)
  val @(arr, n) = $B.into_arr(pb)
  val m = pred_nat(n)
in @(arr, m) end

(* The time bound of a check, in seconds: three times the setup action's 600 s cap on one patsopt run
   (keyword: check bound) *)
#define CHECK_SECONDS 1800

(* The output bound of a check, in bytes: 16 MiB (keyword: check bound) *)
#define CHECK_OUTPUT_BYTES 16777216

(* "check <file>: " on stderr, before a line that says a check began or ended (keyword: check bound) *)
fn check_lead {la:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb): void = let
  val () = prerr! ("check ")
  val () = print_err_span(abv, t, fa, fb)
in prerr! (": ") end

(* `<this bats> check [--repository <dir>]` in the current directory, its standard output and error in the log,
   within the bounds (keyword: check bound) *)
fn run_check {la:agz}{t:nat | t <= 65536}{a0,fa,fb:nat | a0 <= t; fa <= fb; fb <= t}{s:nat | s <= 86400}{b:nat}
  (abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, fa: int fa, fb: int fb, has_repo: bool, repo: span(t),
   seconds: int s, output_bytes: int b): check_outcome = let
  val () = check_lead(abv, t, fa, fb)
  val () = prerr! ("started\n")
  var prog : $B.builder_v = $B.create()
  val () = put_span(abv, t, 0, a0, prog)
  var argv0 : $B.builder_v = $B.create()
  val () = put_span(abv, t, 0, a0, argv0)
  var word : $B.builder_v = $B.create()
  val () = bput_v(word, "check")
  val @(ra, rb) = repo
  val rest = (if has_repo then let
      var flag : $B.builder_v = $B.create()
      val () = bput_v(flag, "--repository")
      var dir : $B.builder_v = $B.create()
      val () = put_span(abv, t, ra, rb, dir)
    in $L.list_vt_cons(mk_arg(flag), $L.list_vt_cons(mk_arg(dir), $L.list_vt_nil())) end
    else $L.list_vt_nil()): $L.listv($P.arg_entry)
  val argv = $L.list_vt_cons(mk_arg(argv0), $L.list_vt_cons(mk_arg(word), rest))
  val (nul | pa, _) = $P.path_of_builder_proved(prog)
  val @(fz, pbv) = $A.barr_freeze(pa)
  val ended = check_bounded(nul | pbv, argv, ".bats-mutate.log", seconds, output_bytes)
  val () = $A.cborrow_drop(fz, pbv)
  val () = $A.barr_free($A.barr_thaw(fz))
  val () = check_lead(abv, t, fa, fb)
  val () = (case+ ended of
    | CheckEnded(n) => prerr! ("exit ", n, "\n")
    | CheckPastTime(_) => prerr! ("TIMEOUT\n")
    | CheckPastOutput(_) => prerr! ("FLOOD\n")
    | CheckNotStarted() => prerr! ("could not be started\n")
    | CheckLost() => prerr! ("its end is not known\n"))
in ended end

(* ============================================================
   The errors of the check's output (Python's errors: patsopt's header lines, and bats's own
   `error:` line before ` --> path:line:col`), those of the module only
   ============================================================ *)

(* An error: the line of the module it names and its message, in the log's order *)
datatype errs(int, int) =
  | {k:int} errs_nil(k, 0) of ()
  | {k:int}{n:nat} errs_cons(k, n + 1) of (int, span(k), errs(k, n))

fun errs_reverse {k:int}{n,j:nat} .<n>. (es: errs(k, n), acc: errs(k, j)): errs(k, n + j) =
  case+ es of
  | errs_nil() => acc
  | errs_cons(x, m, rest) => errs_reverse(rest, errs_cons(x, m, acc))

(* The position after the text s at p, else ~1 *)
fn lit_at {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}{sl:nat}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, s: string sl): [r:int | r == ~1 || (p <= r && r <= b)] int r = let
  val n = g1u2i(string1_length(s))
in
  if p + n > b then ~1 else if has(bv, k, p, b, s) then p + n else ~1
end

(* The position after the digits at p (one at least), else ~1 *)
fn digits_at {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:int | r == ~1 || (p < r && r <= b)] int r = let
  val e = digits_stop(bv, k, p, b)
in if e > p then e else ~1 end

(* The number the digits [a, b) write (the first nine of them) *)
fun digits_value {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, acc: int, most: int): int =
  if a >= b then acc
  else if most <= 0 then acc
  else digits_value(bv, k, a + 1, b, acc * 10 + (ch(bv, k, a) - 48), most - 1)

(* The end of the token from p (up to whitespace) *)
fun token_end {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p else if is_ws(ch(bv, k, p)) then p else token_end(bv, k, p + 1, b)

(* The start of the digits that end at b *)
fun digits_back {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): [r:nat | a <= r; r <= b] int r =
  if b <= a then b else if is_digit(ch(bv, k, b - 1)) then digits_back(bv, k, a, b - 1) else b

(* Whether the path [a, b) of the log ends with the module's path, the command line's [fa, fb) (str.endswith) *)
fn path_is_module {l,la:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb): bool =
  if b - a < fb - fa then false
  else same_span(bv, k, b - (fb - fa), b, abv, t, fa, fb)

(* A patsopt header line [p, e) of the module: `<path>.bats: N(line=L, offs=N) -- N(line=N, offs=N): error(K): <message>`,
   its line and message *)
fn header_error {l,la:agz}{c:pos}{k:nat | k <= c}{p,e:nat | p <= e; e <= k}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, e: int e, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb)
  : @(bool, int, span(k)) = let
  val te = token_end(bv, k, p, e)
  val none = @(false, 0, @(p, p)): @(bool, int, span(k))
in
  if te < p + 7 then none
  else if ch(bv, k, te - 1) <> 58 then none
  else if ~span_is(bv, k, te - 6, te - 1, ".bats") then none
  else if ~path_is_module(bv, k, p, te - 1, abv, t, fa, fb) then none
  else let
    val q1 = lit_at(bv, k, te, e, " ")
    val q2 = (if q1 >= 0 then digits_at(bv, k, q1, e) else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q3 = (if q2 >= 0 then lit_at(bv, k, q2, e, "(line=") else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q4 = (if q3 >= 0 then digits_at(bv, k, q3, e) else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q5 = (if q4 >= 0 then lit_at(bv, k, q4, e, ", offs=") else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q6 = (if q5 >= 0 then digits_at(bv, k, q5, e) else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q7 = (if q6 >= 0 then lit_at(bv, k, q6, e, ") -- ") else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q8 = (if q7 >= 0 then digits_at(bv, k, q7, e) else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q9 = (if q8 >= 0 then lit_at(bv, k, q8, e, "(line=") else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q10 = (if q9 >= 0 then digits_at(bv, k, q9, e) else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q11 = (if q10 >= 0 then lit_at(bv, k, q10, e, ", offs=") else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q12 = (if q11 >= 0 then digits_at(bv, k, q11, e) else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q13 = (if q12 >= 0 then lit_at(bv, k, q12, e, "): error(") else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q14 = (if q13 < 0 then ~1
      else let
        val d = digits_at(bv, k, q13, e)
      in
        if d >= 0 then d
        else let
          val w = lit_at(bv, k, q13, e, "parsing")
        in if w >= 0 then w else lit_at(bv, k, q13, e, "lexing") end
      end): [r:int | r == ~1 || (p <= r && r <= e)] int r
    val q15 = (if q14 >= 0 then lit_at(bv, k, q14, e, "): ") else ~1): [r:int | r == ~1 || (p <= r && r <= e)] int r
  in
    if q15 < 0 then none
    else if q4 < 0 then none
    else if q3 < 0 then none
    else if q3 > q4 then none
    else @(true, digits_value(bv, k, q3, q4, 0, 9), @(q15, e))
  end
end

(* bats's own error, ` --> <path>:<line>:<col>` on the line [p, e) of the module: its line *)
fn arrow_error {l,la:agz}{c:pos}{k:nat | k <= c}{p,e:nat | p <= e; e <= k}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, e: int e, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb)
  : @(bool, int) = let
  val q = lit_at(bv, k, skip_ws(bv, k, p, e), e, "--> ")
in
  if q < 0 then @(false, 0)
  else let
    val te = token_end(bv, k, q, e)
    val c1 = digits_back(bv, k, q, te)
  in
    if c1 >= te then @(false, 0)
    else if c1 <= q then @(false, 0)
    else if ch(bv, k, c1 - 1) <> 58 then @(false, 0)
    else let
      val c2 = digits_back(bv, k, q, c1 - 1)
    in
      if c2 >= c1 - 1 then @(false, 0)
      else if c2 <= q then @(false, 0)
      else if ch(bv, k, c2 - 1) <> 58 then @(false, 0)
      else if ~path_is_module(bv, k, q, c2 - 1, abv, t, fa, fb) then @(false, 0)
      else @(true, digits_value(bv, k, c2, c1 - 1, 0, 9))
    end
  end
end

(* The errors of the module in the log from the line at p (the two lines before it given for bats's own errors) *)
fun log_errors {l,la:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}{n:nat} .<k - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, prev1: span(k), has1: bool, prev2: span(k), has2: bool,
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, acc: errs(k, n)): [m:nat] errs(k, m) =
  if p >= k then acc
  else let
    val e = line_stop(bv, k, p)
    val @(is_arrow, aline) = arrow_error(bv, k, p, e, abv, t, fa, fb)
    val @(a1, b1) = prev1
    val @(a2, b2) = prev2
    val from1 = (if is_arrow && has1 then (if a1 + 6 <= b1 then has(bv, k, a1, b1, "error:") else false) else false): bool
    val from2 = (if is_arrow && has2 && ~from1 then (if a2 + 6 <= b2 then has(bv, k, a2, b2, "error:") else false) else false): bool
    val acc2 = (if from1 then errs_cons(aline, prev1, acc)
      else if from2 then errs_cons(aline, prev2, acc)
      else let
        val @(is_header, hline, msg) = header_error(bv, k, p, e, abv, t, fa, fb)
      in if is_header then errs_cons(hline, msg, acc) else acc end): [m:nat] errs(k, m)
  in
    if e >= k then acc2
    else log_errors(bv, k, e + 1, @(p, e), true, prev1, has1, abv, t, fa, fb, acc2)
  end

(* The first error whose line is in [first, last], else (~1, ~1) *)
fun error_in {k:nat}{n:nat} .<n>. (es: errs(k, n), first: int, last: int): @(int, found(k)) =
  case+ es of
  | errs_nil() => @(0, @(~1, ~1))
  | errs_cons(x, m, rest) =>
    if x >= first && x <= last then let val @(a, b) = m in @(x, @(a, b)) end
    else error_in(rest, first, last)

(* The text s at p of [p, b), letters in either case *)
fun has_ci_from {l:agz}{c:pos}{k:nat | k <= c}{sl:nat}{i:nat | i <= sl}{p,b:nat | p <= b; b <= k} .<sl - i>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, s: string sl, sl: int sl, i: int i): bool =
  if i >= sl then true
  else if p + i >= b then false
  else let
    val x = ch(bv, k, p + i)
    val lower = (if x >= 65 && x <= 90 then x + 32 else x): int
  in
    if lower = char2int0(string_get_at(s, i)) then has_ci_from(bv, k, p, b, s, sl, i + 1) else false
  end

fun contains_ci {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}{sl:nat} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, s: string sl): bool =
  if p >= b then false
  else if has_ci_from(bv, k, p, b, s, g1u2i(string1_length(s)), 0) then true
  else contains_ci(bv, k, p + 1, b, s)

(* Whether a message says the copy does not parse or names what is not there (Python's classify:
   syntax|unrecogni[sz]ed|unbound|not defined|parsing): BROKEN, not REJECTED *)
fn message_broken {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): bool =
  contains_ci(bv, k, a, b, "syntax") || contains_ci(bv, k, a, b, "unrecognised") || contains_ci(bv, k, a, b, "unrecognized")
  || contains_ci(bv, k, a, b, "unbound") || contains_ci(bv, k, a, b, "not defined") || contains_ci(bv, k, a, b, "parsing")

(* ============================================================
   The report (Python's Report)
   ============================================================ *)

val g_rejected = ref<int>(0)
val g_accepted = ref<int>(0)
val g_broken = ref<int>(0)
val g_harness = ref<int>(0)
val g_stopped = ref<int>(0)

(* bv[a, min(b, a + most)) on stdout *)
fn print_cut {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}{m:nat}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, most: int m): void =
  if b - a > most then print_span(bv, k, a, a + most)
  else print_span(bv, k, a, b)

(* The last line of the stripped log, else "no output" (Python's log.strip().splitlines()[-1]: only the log's ends are stripped), cut at most bytes *)
fun line_back {l:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k} .<p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p): [r:nat | r <= p] int r =
  if p <= 0 then 0 else if ch(bv, k, p - 1) = 10 then p else line_back(bv, k, p - 1)

(* The start of the last line: the log's first byte that is not whitespace when it is the first line *)
fn last_line_start {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): [x:nat | a <= x; x <= b] int x =
  if a > 0 then a else skip_ws(bv, k, a, b)

fn put_last_line {l:agz}{c:pos}{k:nat | k <= c}{m:nat}
  (bv: !$A.borrow(byte, l, c), k: int k, most: int m, out: !$B.builder_v >> $B.builder_v): void = let
  val b = trim_back(bv, k, 0, k)
  val a = line_back(bv, k, b)
  val [a2:int] a2 = last_line_start(bv, k, a, b)
in
  if b <= 0 then bput_v(out, "no output")
  else put_span(bv, k, a2, (if b - a2 > most then a2 + most else b): [x:nat | a2 <= x; x <= k] int x, out)
end

fn print_last_line {l:agz}{c:pos}{k:nat | k <= c}{m:nat} (bv: !$A.borrow(byte, l, c), k: int k, most: int m): void = let
  var out : $B.builder_v = $B.create()
  val () = put_last_line(bv, k, most, out)
in print_builder(out) end

(* "<status padded to 9> <file> <lemma> <op>" *)
fn print_lead {la,lo,lp:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}{co:pos}{k:nat | k <= co}{cp:pos}{np:nat | np <= cp}{sl:nat}
  (status: string sl, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, name: span(k), opa: !$A.arr(byte, lp, cp), on: int np): void = let
  val () = print! (status)
  fun pad {i:nat} .<i>. (i: int i): void = if i <= 0 then () else let val () = print_char(' ') in pad(i - 1) end
  val n = g1u2i(string1_length(status))
  val () = (if n < 9 then pad(9 - n) else ())
  val () = print_char(' ')
  val () = print_span(abv, t, fa, fb)
  val () = print_char(' ')
  val @(na, nb) = name
  val () = print_span(o, k, na, nb)
  val () = print_char(' ')
in print_arr_text(opa, on, 0, on) end

(* Whether bv[a, b) is x[0, n) *)
fn span_arr_is {l,lx:agz}{c,cx:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}{n:nat | n <= cx}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, x: !$A.arr(byte, lx, cx), n: int n): bool = let
  fun go {i:nat | i <= n; a + n <= k} .<n - i>. (bv: !$A.borrow(byte, l, c), x: !$A.arr(byte, lx, cx), i: int i): bool =
    if i >= n then true
    else if ch(bv, k, a + i) <> byte2int0($A.get<byte>(x, i)) then false
    else go(bv, x, i + 1)
in if b - a <> n then false else go(bv, x, 0) end

(* The known file's line [p, e) names (file, lemma, op) (op "*" when star): its reason, else none *)
fn known_line {lk,la,lo,lp:agz}{ck:pos}{kn:nat | kn <= ck}{p,e:nat | p <= e; e <= kn}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{cp:pos}{np:nat | np <= cp}
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, p: int p, e: int e, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, name: span(k), opa: !$A.arr(byte, lp, cp), on: int np, star: bool): found(kn) =
  if skip_ws(kbv, kn, p, e) >= e then @(~1, ~1)
  else if ch(kbv, kn, p) = 35 then @(~1, ~1)
  else let
    val e1 = find_byte(kbv, kn, p, e, 124)
  in
    if e1 >= e then @(~1, ~1)
    else let
      val e2 = find_byte(kbv, kn, e1 + 1, e, 124)
    in
      if e2 >= e then @(~1, ~1)
      else let
        val e3 = find_byte(kbv, kn, e2 + 1, e, 124)
      in
        if e3 >= e then @(~1, ~1)
        else let
          val @(x0, y0) = part_span(kbv, kn, p, e1)
          val @(x1, y1) = part_span(kbv, kn, e1 + 1, e2)
          val @(x2, y2) = part_span(kbv, kn, e2 + 1, e3)
          val @(x3, y3) = part_span(kbv, kn, e3 + 1, e)
          val @(na, nb) = name
          val op_ok = (if star then span_is(kbv, kn, x2, y2, "*") else span_arr_is(kbv, kn, x2, y2, opa, on)): bool
        in
          if same_span(kbv, kn, x0, y0, abv, t, fa, fb) && same_span(kbv, kn, x1, y1, o, k, na, nb) && op_ok then @(x3, y3)
          else @(~1, ~1)
        end
      end
    end
  end

(* The reason of the last line from p that names it *)
fun known_from {lk,la,lo,lp:agz}{ck:pos}{kn:nat | kn <= ck}{p:nat | p <= kn}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{cp:pos}{np:nat | np <= cp} .<kn - p>.
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, p: int p, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, name: span(k), opa: !$A.arr(byte, lp, cp), on: int np, star: bool, acc: found(kn)): found(kn) =
  if p >= kn then acc
  else let
    val e = line_stop(kbv, kn, p)
    val here = known_line(kbv, kn, p, e, abv, t, fa, fb, o, k, name, opa, on, star)
    val @(ha, _) = here
    val acc2 = (if ha >= 0 then here else acc): found(kn)
  in if e >= kn then acc2 else known_from(kbv, kn, e + 1, abv, t, fa, fb, o, k, name, opa, on, star, acc2) end

(* ============================================================
   Judging the mutants (Python's classify, Report and check_file)
   ============================================================ *)

(* The text a found span names *)
fn print_found {l:agz}{c:pos}{k:nat | k <= c} (bv: !$A.borrow(byte, l, c), k: int k, f: found(k)): void = let
  val @(a, b) = f
in if a >= 0 then print_span(bv, k, a, b) else () end

(* "<status> <file> <lemma> <op>: <statement>" and the known reason; counted when not known (Python's accepted_mutant) *)
fn report_accepted {lk,la,lo,lp,lt:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{cp,ct:pos}{np:nat | np <= cp}{nt:nat | nt <= ct}
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, name: span(k), opa: !$A.arr(byte, lp, cp), on: int np,
   st: !$A.arr(byte, lt, ct), sn: int nt): void = let
  val exact = known_from(kbv, kn, 0, abv, t, fa, fb, o, k, name, opa, on, false, @(~1, ~1))
  val @(xa, xb) = exact
  val reason = (if xa >= 0 && xb > xa then exact
    else known_from(kbv, kn, 0, abv, t, fa, fb, o, k, name, opa, on, true, @(~1, ~1))): found(kn)
  val @(ra, rb) = reason
in
  if ra >= 0 && rb > ra then let
    val () = print_lead("KNOWN", abv, t, fa, fb, o, k, name, opa, on)
    val () = print! (": ")
    val () = print_arr_text(st, sn, 0, sn)
    val () = print! ("  (")
    val () = print_found(kbv, kn, reason)
  in print! (")\n") end
  else let
    val () = !g_accepted := !g_accepted + 1
    val () = print_lead("ACCEPTED", abv, t, fa, fb, o, k, name, opa, on)
    val () = print! (": ")
    val () = print_arr_text(st, sn, 0, sn)
  in print_newline() end
end

(* "<status> <file> <lemma> <op>[ (in place)]: <message, 90 bytes>", counted (Python's Report.mutant) *)
fn report_judged {ll,la,lo,lp:agz}{cl:pos}{ln:nat | ln <= cl}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{cp:pos}{np:nat | np <= cp}{ma,mb:nat | ma <= mb; mb <= ln}
  (status: int, inplace: bool, lbv: !$A.borrow(byte, ll, cl), ln: int ln, ma: int ma, mb: int mb,
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, name: span(k), opa: !$A.arr(byte, lp, cp), on: int np): void = let
  val () = (if status = 1 then let
      val () = !g_rejected := !g_rejected + 1
    in print_lead("REJECTED", abv, t, fa, fb, o, k, name, opa, on) end
    else let
      val () = !g_broken := !g_broken + 1
    in print_lead("BROKEN", abv, t, fa, fb, o, k, name, opa, on) end)
  val () = (if inplace then print! (" (in place)") else ())
  val () = print! (": ")
  val () = print_cut(lbv, ln, ma, mb, 90)
in print_newline() end

(* The mutants written in this round given their status from the errors in their lines: the number that got one.
   A mutant of round 1 is marked 10 more (11, 12) until its line is printed *)
fun classify {ll:agz}{cl:pos}{ln:nat | ln <= cl}{e:nat}{m:nat} .<m>.
  (lbv: !$A.borrow(byte, ll, cl), ln: int ln, es: errs(ln, e), inplace: bool, usable: bool, ms: !mlist(m), round: int): int =
  case+ ms of
  | mnil() => 0
  | @mcons(_, control, _, _, _, _, _, _, first, last, status, rest) =>
    if chosen(round, inplace, usable, control, status) then let
      val @(_, f) = error_in(es, first, last)
      val @(ma, mb) = f
      val got = (if ma >= 0 then let
          val judged = (if message_broken(lbv, ln, ma, mb) then 2 else if control then 3 else 1): int
          val () = status := (if round = 1 then judged + 10 else judged)
        in 1 end
        else 0): int
      val more = classify(lbv, ln, es, inplace, usable, rest, round)
      prval () = fold@(ms)
    in got + more end
    else let
      val more = classify(lbv, ln, es, inplace, usable, rest, round)
      prval () = fold@(ms)
    in more end

fun classify_lemmas {ll:agz}{cl:pos}{ln:nat | ln <= cl}{e:nat}{k:int}{n:nat} .<n>.
  (lbv: !$A.borrow(byte, ll, cl), ln: int ln, es: errs(ln, e), lms: !lemmalist(k, n), round: int): int =
  case+ lms of
  | lnil() => 0
  | @lcons(lm, usable, ms, rest) => let
      val here = classify(lbv, ln, es, lm.inplace, usable, ms, round)
      val more = classify_lemmas(lbv, ln, es, rest, round)
      prval () = fold@(lms)
    in here + more end

(* Whether the control of a list passed *)
fun control_passed {m:nat} .<m>. (ms: !mlist(m)): bool =
  case+ ms of
  | mnil() => true
  | mcons(_, control, _, _, _, _, _, _, _, _, status, rest) =>
    if control then status = 0 else control_passed(rest)

(* The HARNESS line of a failed control of a list *)
fn control_line {ll,la,lo:agz}{cl:pos}{ln:nat | ln <= cl}{e:nat}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{m:nat}
  (lbv: !$A.borrow(byte, ll, cl), ln: int ln, es: errs(ln, e), abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, name: span(k), inplace: bool, ms: !mlist(m)): void =
  case+ ms of
  | mnil() => ()
  | mcons(_, control, _, _, _, _, _, _, first, last, status, _) =>
    if ~control then ()
    else if inplace then ()
    else if status = 0 then ()
    else let
      val () = !g_harness := !g_harness + 1
      val () = print! ("HARNESS  ")
      val () = print_span(abv, t, fa, fb)
      val () = print_char(' ')
      val @(na, nb) = name
      val () = print_span(o, k, na, nb)
      val () = print! (": control ")
      val () = (if status = 2 then print! ("BROKEN") else print! ("CONTROL-FAILED"))
      val () = print! (": ")
      val @(_, f) = error_in(es, first, last)
      val @(ma, mb) = f
      val () = (if ma >= 0 then print_span(lbv, ln, ma, mb) else ())
    in print_newline() end

(* The failed controls said (HARNESS), each lemma's usable flag set from its control *)
fun controls_said {ll,la,lo:agz}{cl:pos}{ln:nat | ln <= cl}{e:nat}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{n:nat} .<n>.
  (lbv: !$A.borrow(byte, ll, cl), ln: int ln, es: errs(ln, e), abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, lms: !lemmalist(k, n)): void =
  case+ lms of
  | lnil() => ()
  | @lcons(lm, usable, ms, rest) => let
      val () = control_line(lbv, ln, es, abv, t, fa, fb, o, k, lm.name, lm.inplace, ms)
      val () = usable := control_passed(ms)
      val () = controls_said(lbv, ln, es, abv, t, fa, fb, o, k, rest)
      prval () = fold@(lms)
    in () end

(* The first error of the module in the log *)
fn errs_first {k:nat}{n:nat} (es: errs(k, n)): @(bool, int, span(k)) =
  case+ es of
  | errs_nil() => @(false, 0, @(0, 0))
  | errs_cons(x, m, _) => @(true, x, m)

(* ---- The memo of the checks' answers (keyword: mutate memo) ---- *)

(* The path b NUL-ended in an array of its own, and its length (keyword: mutate memo) *)
fn nul_path (b: $B.builder_v): [l:agz][c:pos][n:nat | n < c; c <= $B.BUILDER_CAP] @($A.arr(byte, l, c), int n) = let
  var pb = b
  val () = put_char_v(pb, 0)
  val @(arr, n) = $B.into_arr(pb)
  val m = pred_nat(n)
in @(arr, m) end

(* The sha256 of the file at b to out: whether it could be read (keyword: mutate memo) *)
fn path_sha (b: $B.builder_v, out: !$B.builder_v >> $B.builder_v): bool = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = put_file_sha256_m(bv, n, out)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* The directory at the path b made, when it is not there (keyword: mutate memo) *)
fn make_dir (b: $B.builder_v): void = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = $R.discard<int><$F.io_error>(file_mkdir_m(bv, n, 493))
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* bv[p, k) copied to buf[0, m) (keyword: mutate memo) *)
fun copy_chunk {l,lb:agz}{c:pos}{k:nat | k <= c}{p:nat}{m:nat | m <= 65536; p + m <= k}{i:nat | i <= m} .<m - i>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, buf: !$A.arr(byte, lb, 65536), m: int m, i: int i): void =
  if i >= m then ()
  else let
    val () = $A.set<byte>(buf, i, $A.read<byte>(bv, p + i))
  in copy_chunk(bv, k, p, buf, m, i + 1) end

fun sha_feed {l,lb:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k} .<k - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, buf: !$A.arr(byte, lb, 65536), ctx: !$SHA.proved_ctx): void =
  if p >= k then ()
  else let
    val m = (if k - p > 65536 then 65536 else k - p): [m:pos | m <= 65536; p + m <= k] int m
    val () = copy_chunk(bv, k, p, buf, m, 0)
    val () = $SHA.proved_update(ctx, buf, m)
  in sha_feed(bv, k, p + m, buf, ctx) end

(* The sha256 of bv[0, k), as 64 hex digits appended to out (keyword: mutate memo) *)
fn put_sha {l:agz}{c:pos}{k:nat | k <= c}
  (bv: !$A.borrow(byte, l, c), k: int k, out: !$B.builder_v >> $B.builder_v): void = let
  val ctx = $SHA.proved_init()
  val buf = $A.alloc<byte>(65536)
  val () = sha_feed(bv, k, 0, buf, ctx)
  val () = $A.free<byte>(buf)
  val hex = $A.alloc<byte>(64)
  val () = $SHA.proved_finish(ctx, hex)
  val () = put_arr(hex, 64, 0, out)
in $A.free<byte>(hex) end

(* The sha256 of the program abv[0, a0) names, looked up on PATH (keyword: mutate memo) *)
fun path_program {la,lp:agz}{t:nat | t <= 65536}{a0:nat | a0 <= t}{cp:pos}{kp:nat | kp <= cp}{p:nat | p <= kp}
  .<kp - p>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, pbv: !$A.borrow(byte, lp, cp), kp: int kp, p: int p,
   out: !$B.builder_v >> $B.builder_v): bool = let
  val e = find_byte(pbv, kp, p, kp, 58)
  var cand : $B.builder_v = $B.create()
  val () = (if e > p then put_span(pbv, kp, p, e, cand) else put_char_v(cand, 46))
  val () = put_char_v(cand, 47)
  val () = put_span(abv, t, 0, a0, cand)
in
  if path_sha(cand, out) then true
  else if e >= kp then false
  else path_program(abv, t, a0, pbv, kp, e + 1, out)
end

fn program_sha {la:agz}{t:nat | t <= 65536}{a0:nat | a0 <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, out: !$B.builder_v >> $B.builder_v): bool =
  if has_byte(abv, t, 0, a0, 47) then let
    var b : $B.builder_v = $B.create()
    val () = put_span(abv, t, 0, a0, b)
  in path_sha(b, out) end
  else let
    var pb : $B.builder_v = $B.create()
    val found = env_value("PATH", pb)
    val @(pa, pn) = own(pb)
    val @(fz, pbv) = $A.freeze<byte>(pa)
    val r = (if found then path_program(abv, t, a0, pbv, pn, 0, out) else false): bool
    val () = $A.drop<byte>(fz, pbv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in r end

(* A key line: a label and a file's sha256, "none" when unreadable (keyword: mutate memo) *)
fn put_file_line {sl:nat} (label: string sl, path: $B.builder_v, out: !$B.builder_v >> $B.builder_v): bool = let
  val () = bput_v(out, label)
  val () = put_char_v(out, 32)
  val r = path_sha(path, out)
  val () = (if r then () else bput_v(out, "none"))
  val () = put_char_v(out, 10)
in r end

(* "file <path> <sha256>" for each file of the NUL-separated lst[p, n) (keyword: mutate memo) *)
fun put_files {l:agz}{c:pos}{n:nat | n <= c}{p:nat | p <= n} .<n - p>.
  (lst: !$A.borrow(byte, l, c), n: int n, p: int p, out: !$B.builder_v >> $B.builder_v): void =
  if p >= n then ()
  else let
    val e = find_byte(lst, n, p, n, 0)
    val () = (if e > p then let
        val () = bput_v(out, "file ")
        val () = put_span(lst, n, p, e, out)
        var path : $B.builder_v = $B.create()
        val () = put_span(lst, n, p, e, path)
      in let val _ = put_file_line("", path, out) in () end end
      else ())
  in if e >= n then () else put_files(lst, n, e + 1, out) end

(* The text a key hashes; false when there is no stamp (keyword: mutate memo) *)
fn memo_key_text {la:agz}{t:nat | t <= 65536}{a0,fa,fb:nat | a0 <= t; fa <= fb; fb <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, fa: int fa, fb: int fb, has_repo: bool, repo: span(t),
   out: !$B.builder_v >> $B.builder_v): bool = let
  val () = bput_v(out, "bats-mutate-memo 1\ncommand ")
  val () = put_span(abv, t, 0, a0, out)
  val () = bput_v(out, " check")
  val @(ra, rb) = repo
  val () = (if has_repo then let
      val () = bput_v(out, " --repository ")
    in put_span(abv, t, ra, rb, out) end
    else ())
  val () = bput_v(out, "\ncompiler ")
  val () = (if program_sha(abv, t, a0, out) then () else bput_v(out, "none"))
  var home : $B.builder_v = $B.create()
  val has_home = env_value("HOME", home)
  val () = bput_v(home, "/.bats/ats2/bin/patsopt")
  val hb = home
  val () = bput_v(out, "\n")
  val _ = (if has_home then put_file_line("patsopt", hb, out)
    else let
      val () = $B.builder_free(hb)
    in put_file_line("patsopt", builder_of(""), out) end): bool
  val stamped = put_file_line("stamp", builder_of("build/.bats_stamp"), out)
  val _ = put_file_line("bats.toml", builder_of("bats.toml"), out)
  val _ = put_file_line("bats.lock", builder_of("bats.lock"), out)
  var module : $B.builder_v = $B.create()
  val () = put_span(abv, t, fa, fb, module)
  val _ = put_file_line("module", module, out)
  val @(fa, fl) = sorted_files_m(builder_of("src"))
  val @(ffz, fbv) = $A.freeze<byte>(fa)
  val () = put_files(fbv, fl, 0, out)
  val () = $A.drop<byte>(ffz, fbv)
  val () = $A.free<byte>($A.thaw<byte>(ffz))
in stamped end

(* An entry's path: <memo>/mutate/<two digits>/<key><suffix> (keyword: mutate memo) *)
fn entry_path {la,lk:agz}{t:nat | t <= 65536}{ck:pos}{kn:nat | kn <= ck}{sl:nat}
  (abv: !$A.borrow(byte, la, 65536), t: int t, memo: span(t), kbv: !$A.borrow(byte, lk, ck), kn: int kn,
   suffix: string sl): $B.builder_v = let
  val @(ma, mb) = memo
  var b : $B.builder_v = $B.create()
  val () = put_span(abv, t, ma, mb, b)
  val () = bput_v(b, "/mutate/")
  val () = put_span(kbv, kn, 0, (if kn >= 2 then 2 else kn): [x:nat | x <= kn] int x, b)
  val () = put_char_v(b, 47)
  val () = put_span(kbv, kn, 0, kn, b)
  val () = bput_v(b, suffix)
in b end

(* The directories of an entry made, the memo's parents first (keyword: mutate memo) *)
fun memo_parents {la:agz}{t:nat | t <= 65536}{ma,p,mb:nat | ma <= p; p <= mb; mb <= t} .<mb - p>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, ma: int ma, p: int p, mb: int mb): void =
  if p >= mb then ()
  else let
    val () = (if p > ma && ch(abv, t, p) = 47 then let
        var b : $B.builder_v = $B.create()
        val () = put_span(abv, t, ma, p, b)
      in make_dir(b) end
      else ())
  in memo_parents(abv, t, ma, p + 1, mb) end

fn memo_dirs {la,lk:agz}{t:nat | t <= 65536}{ck:pos}{kn:nat | kn <= ck}
  (abv: !$A.borrow(byte, la, 65536), t: int t, memo: span(t), kbv: !$A.borrow(byte, lk, ck), kn: int kn): void = let
  val @(ma, mb) = memo
  val () = memo_parents(abv, t, ma, ma, mb)
  var d : $B.builder_v = $B.create()
  val () = put_span(abv, t, ma, mb, d)
  val () = make_dir(d)
  var m : $B.builder_v = $B.create()
  val () = put_span(abv, t, ma, mb, m)
  val () = bput_v(m, "/mutate")
  val () = make_dir(m)
  var e : $B.builder_v = $B.create()
  val () = put_span(abv, t, ma, mb, e)
  val () = bput_v(e, "/mutate/")
  val () = put_span(kbv, kn, 0, (if kn >= 2 then 2 else kn): [x:nat | x <= kn] int x, e)
in make_dir(e) end

(* bv[0, k) written to the file at the path b: whether it was (keyword: mutate memo) *)
fn write_bytes {l:agz}{c:pos}{k:nat | k <= c} (path: $B.builder_v, bv: !$A.borrow(byte, l, c), k: int k): bool = let
  val r = $B.sized_rope_create()
  val () = $B.sized_rope_copy(r, bv, 0, k)
  val cs = rope_text(r)
  val @(pa, pn) = nul_path(path)
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val w = write_file_from_rope(pbv, pn, cs)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val () = text_list_free(cs)
in
  case+ w of
  | ~Wrote() => true
  | ~NotWritten(_) => false
  | ~WriteTooLarge() => false
end

(* The file at the path b read whole (keyword: mutate memo) *)
fn read_path (b: $B.builder_v): whole_file = let
  val @(pa, pn) = nul_path(b)
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val w = read_whole_m(pbv, pn)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in w end

(* An entry's status when its log is the one its .res names, else ~1 (keyword: mutate memo) *)
fn memo_serve {lr,ll:agz}{cr,cl:pos}{rn:nat | rn <= cr}{ln:nat | ln <= cl}
  (rv: !$A.borrow(byte, lr, cr), rn: int rn, lbv: !$A.borrow(byte, ll, cl), ln: int ln): int = let
  val p = lit_at(rv, rn, 0, rn, "bats-mutate-memo 1\n")
in
  if p < 0 then ~1
  else let
    val e = digits_at(rv, rn, p, rn)
  in
    if e < 0 then ~1
    else if e + 66 > rn then ~1
    else if ch(rv, rn, e) <> 10 || ch(rv, rn, e + 65) <> 10 then ~1
    else let
      var h : $B.builder_v = $B.create()
      val () = put_sha(lbv, ln, h)
      val @(ha, hn) = own(h)
      val @(hfz, hbv) = $A.freeze<byte>(ha)
      val same = same_span(hbv, hn, 0, hn, rv, rn, e + 1, e + 65)
      val () = $A.drop<byte>(hfz, hbv)
      val () = $A.free<byte>($A.thaw<byte>(hfz))
    in
      if ~same then ~1
      else if write_bytes(builder_of(".bats-mutate.log"), lbv, ln) then digits_value(rv, rn, p, e, 0, 9)
      else ~1
    end
  end
end

(* The status the memo keeps for the key, its log restored, else ~1 (keyword: mutate memo) *)
fn memo_lookup {la,lk:agz}{t:nat | t <= 65536}{ck:pos}{kn:nat | kn <= ck}
  (abv: !$A.borrow(byte, la, 65536), t: int t, memo: span(t), kbv: !$A.borrow(byte, lk, ck), kn: int kn): int =
  case+ read_path(entry_path(abv, t, memo, kbv, kn, ".res")) of
  | ~whole_err(_) => ~1
  | ~whole_ok(rar, rp, _, rn) =>
    (case+ read_path(entry_path(abv, t, memo, kbv, kn, ".log")) of
    | ~whole_err(_) => let val () = whole_free(rar, rp) in ~1 end
    | ~whole_ok(lar, lp, _, ln) => let
        val @(rfz, rv) = $A.freeze<byte>(rp)
        val @(lfz, lbv) = $A.freeze<byte>(lp)
        val code = memo_serve(rv, rn, lbv, ln)
        val () = $A.drop<byte>(lfz, lbv)
        val () = whole_free(lar, $A.thaw<byte>(lfz))
        val () = $A.drop<byte>(rfz, rv)
        val () = whole_free(rar, $A.thaw<byte>(rfz))
      in code end)

(* A check's answer kept under the key: the log, then its .res (keyword: mutate memo) *)
fn memo_store {la,lk:agz}{t:nat | t <= 65536}{ck:pos}{kn:nat | kn <= ck}
  (abv: !$A.borrow(byte, la, 65536), t: int t, memo: span(t), kbv: !$A.borrow(byte, lk, ck), kn: int kn, code: int): void =
  case+ read_path(builder_of(".bats-mutate.log")) of
  | ~whole_err(_) => ()
  | ~whole_ok(lar, lp, _, ln) => let
      val () = memo_dirs(abv, t, memo, kbv, kn)
      val @(lfz, lbv) = $A.freeze<byte>(lp)
      val kept = write_bytes(entry_path(abv, t, memo, kbv, kn, ".log"), lbv, ln)
      var res : $B.builder_v = builder_of("bats-mutate-memo 1\n")
      val () = put_int_v(res, code)
      val () = put_char_v(res, 10)
      val () = put_sha(lbv, ln, res)
      val () = put_char_v(res, 10)
      val rb = res
      val () = $A.drop<byte>(lfz, lbv)
      val () = whole_free(lar, $A.thaw<byte>(lfz))
      val @(pa, pn) = nul_path(entry_path(abv, t, memo, kbv, kn, ".res"))
      val @(fz, pbv) = $A.freeze<byte>(pa)
      val () = (if kept then
          (case+ write_settled(pbv, pn, write_file_from_builder_m(pbv, pn, rb)) of
          | ~Settled() => ()
          | ~Failed() => ())
        else $B.builder_free(rb))
      val () = $A.drop<byte>(fz, pbv)
    in $A.free<byte>($A.thaw<byte>(fz)) end

(* Who answers a check: bats check, or the stand-in of bats test (keyword: mutate memo) *)
datatype checker = RealCheck | StandInCheck

(* ... and the bounds it is held to (keyword: check bound) *)
typedef runner = @{by= checker, seconds= [s:nat | s <= 86400] int s, output_bytes= [b:nat] int b}

val g_stand_in_runs = ref<int>(0)

(* The stand-in: its log written, its run counted, the status 1 (keyword: mutate memo) *)
fn stand_in_check (): check_outcome = let
  val () = !g_stand_in_runs := !g_stand_in_runs + 1
  val @(pa, pn) = nul_path(builder_of(".bats-mutate.log"))
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val () = (case+ write_settled(pbv, pn, write_file_from_builder_m(pbv, pn, builder_of("the stand-in's log\n"))) of
    | ~Settled() => ()
    | ~Failed() => ())
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in CheckEnded(1) end

fn checked {la:agz}{t:nat | t <= 65536}{a0,fa,fb:nat | a0 <= t; fa <= fb; fb <= t}
  (how: runner, abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, fa: int fa, fb: int fb, has_repo: bool,
   repo: span(t)): check_outcome =
  case+ how.by of
  | RealCheck() => run_check(abv, t, a0, fa, fb, has_repo, repo, how.seconds, how.output_bytes)
  | StandInCheck() => stand_in_check()

(* The key of a check of the module as written; false with no stamp (keyword: mutate memo) *)
fn memo_key {la:agz}{t:nat | t <= 65536}{a0,fa,fb:nat | a0 <= t; fa <= fb; fb <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, fa: int fa, fb: int fb, has_repo: bool, repo: span(t),
   out: !$B.builder_v >> $B.builder_v): bool = let
  var kt : $B.builder_v = $B.create()
  val stamped = memo_key_text(abv, t, a0, fa, fb, has_repo, repo, kt)
  val @(ka, kn) = own(kt)
  val @(kfz, kbv) = $A.freeze<byte>(ka)
  val () = put_sha(kbv, kn, out)
  val () = $A.drop<byte>(kfz, kbv)
  val () = $A.free<byte>($A.thaw<byte>(kfz))
in stamped end

(* How a check ended: as the memo says for its key, else as the check did, kept when it ended within its bounds
   (keyword: mutate memo) *)
fn answered_check {la:agz}{t:nat | t <= 65536}{a0,fa,fb:nat | a0 <= t; fa <= fb; fb <= t}
  (how: runner, abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, fa: int fa, fb: int fb, has_repo: bool,
   repo: span(t), has_memo: bool, memo: span(t)): check_outcome =
  if ~has_memo then checked(how, abv, t, a0, fa, fb, has_repo, repo)
  else let
    var kh : $B.builder_v = $B.create()
    val stamped = memo_key(abv, t, a0, fa, fb, has_repo, repo, kh)
    val @(ha, hn) = own(kh)
    val @(hfz, hbv) = $A.freeze<byte>(ha)
    val served = (if stamped then memo_lookup(abv, t, memo, hbv, hn) else ~1): int
    val ended = (if served >= 0 then CheckEnded(served)
      else let
        val e = checked(how, abv, t, a0, fa, fb, has_repo, repo)
        val () = (case+ e of
          | CheckEnded(c) => (if stamped then memo_store(abv, t, memo, hbv, hn, c) else ())
          | CheckPastTime(_) => ()
          | CheckPastOutput(_) => ()
          | CheckNotStarted() => ()
          | CheckLost() => ())
      in e end): check_outcome
    val () = $A.drop<byte>(hfz, hbv)
    val () = $A.free<byte>($A.thaw<byte>(hfz))
  in ended end

(* The log of the last check *)
fn read_log (): whole_file = let
  val @(pa, pn) = log_path()
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val w = read_whole_m(pbv, pn)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in w end

(* The module written for a round and checked: how the check ended (one of a module not written did not start) *)
fn run_written {lo,ls,la:agz}{co,cs:pos}{k:nat | k <= co; k <= cs}{n:nat}{t:nat | t <= 65536}{fa,fb,a0:nat | fa <= fb; fb <= t; a0 <= t}
  (o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, lms: !lemmalist(k, n), round: int,
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, a0: int a0, has_repo: bool, repo: span(t), has_memo: bool, memo: span(t),
   how: runner): check_outcome =
  if emit_round(o, s, k, lms, round, abv, t, fa, fb) then answered_check(how, abv, t, a0, fa, fb, has_repo, repo, has_memo, memo)
  else CheckNotStarted()

(* "HARNESS  <file>: " and a count *)
fn harness_lead {la:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb): void = let
  val () = !g_harness := !g_harness + 1
  val () = print! ("HARNESS  ")
  val () = print_span(abv, t, fa, fb)
in print! (": ") end

(* What a check's end means for its mutants: a status to judge them by; none, for the check did not run; none,
   for it was stopped, and the module is checked no further (keyword: check bound) *)
datavtype answer =
  | AnswerStatus of (int)
  | AnswerNone of ()
  | AnswerStopped of ()

(* The last bytes of the check's log in buf, at most 4096: a stopped check's log can be larger than an arena
   (keyword: check bound) *)
fn log_tail {l:agz} (buf: !$A.arr(byte, l, 4096)): [k:nat | k <= 4096] int k = let
  val @(pa, pn) = log_path()
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val opened = file_open_m(pbv, pn, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(_) => 0
  | ~$R.ok(fd) => let
      val size = (case+ $F.fd_size(fd) of ~$R.ok(z) => z | ~$R.err(_) => 0): [z:nat] int z
      val from = (if size <= 4096 then 0 else if size <= 2147483647 then size - 4096 else 0): [x:nat | x <= 2147483647] int x
      val read = $F.file_read_at(fd, buf, 4096, 0, from)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in
      case+ read of
      | ~$F.ReadAtSome(n) => n
      | ~$F.ReadAtEnd() => 0
      | ~$F.ReadAtFailed(_) => 0
    end
end

(* "<verdict> <file>: a check <did> <bound> <unit>; its last line: <the log's>" (keyword: check bound) *)
fn stopped_line {la:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}{sv,sd,su:nat}
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, verdict: string sv, did: string sd, bound: int,
   unit: string su): $B.builder_v = let
  var out : $B.builder_v = $B.create()
  val () = bput_v(out, verdict)
  val () = put_span(abv, t, fa, fb, out)
  val () = bput_v(out, ": a check ")
  val () = bput_v(out, did)
  val () = put_int_v(out, bound)
  val () = bput_v(out, unit)
  val () = bput_v(out, "; its last line: ")
  val tail = $A.alloc<byte>(4096)
  val k = log_tail(tail)
  val @(tfz, tbv) = $A.freeze<byte>(tail)
  val () = put_last_line(tbv, k, 160, out)
  val () = $A.drop<byte>(tfz, tbv)
  val () = $A.free<byte>($A.thaw<byte>(tfz))
  val () = put_char_v(out, 10)
in out end

fn timeout_line {la:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, seconds: int): $B.builder_v =
  stopped_line(abv, t, fa, fb, "TIMEOUT   ", "ran past ", seconds, " s")

fn flood_line {la:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, output_bytes: int): $B.builder_v =
  stopped_line(abv, t, fa, fb, "FLOOD     ", "wrote more than ", output_bytes, " bytes")

(* How a check ended, said when it gives no status (keyword: check bound) *)
fn answer_of {la:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  (ended: check_outcome, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb): answer =
  case+ ended of
  | ~CheckEnded(code) => AnswerStatus(code)
  | ~CheckPastTime(seconds) => let
      val () = !g_stopped := !g_stopped + 1
      val () = print_builder(timeout_line(abv, t, fa, fb, seconds))
    in AnswerStopped() end
  | ~CheckPastOutput(output_bytes) => let
      val () = !g_stopped := !g_stopped + 1
      val () = print_builder(flood_line(abv, t, fa, fb, output_bytes))
    in AnswerStopped() end
  | ~CheckNotStarted() => let
      val () = harness_lead(abv, t, fa, fb)
      val () = print! ("the check could not be run\n")
    in AnswerNone() end
  | ~CheckLost() => let
      val () = harness_lead(abv, t, fa, fb)
      val () = print! ("the end of the check is not known\n")
    in AnswerNone() end

(* The controls checked: whether the module checks with them, each lemma's usable flag set *)
fn controls_round {lo,ls,la:agz}{co,cs:pos}{k:nat | k <= co; k <= cs}{n:nat}{t:nat | t <= 65536}{fa,fb,a0:nat | fa <= fb; fb <= t; a0 <= t}
  (o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, lms: !lemmalist(k, n),
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, a0: int a0, has_repo: bool, repo: span(t), has_memo: bool, memo: span(t),
   how: runner): bool =
  case+ answer_of(run_written(o, s, k, lms, 0, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how), abv, t, fa, fb) of
  | ~AnswerNone() => false
  | ~AnswerStopped() => false
  | ~AnswerStatus(code) => (case+ read_log() of
  | ~whole_err(_) => let
      val () = harness_lead(abv, t, fa, fb)
    in let val () = print! ("the log of the check could not be read\n") in false end end
  | ~whole_ok(ar, piece, _, ln) => let
      val @(lfz, lbv) = $A.freeze<byte>(piece)
      val es = errs_reverse(log_errors(lbv, ln, 0, @(0, 0), false, @(0, 0), false, abv, t, fa, fb, errs_nil()), errs_nil())
      val got = classify_lemmas(lbv, ln, es, lms, 0)
      val ok = (if code <> 0 && got = 0 then let
          val () = harness_lead(abv, t, fa, fb)
          val () = print! ("the check fails with the controls only: ")
          val () = print_last_line(lbv, ln, 160)
          val () = print_newline()
        in false end
        else let
          val () = controls_said(lbv, ln, es, abv, t, fa, fb, o, k, lms)
        in true end): bool
      val () = $A.drop<byte>(lfz, lbv)
      val () = whole_free(ar, $A.thaw<byte>(lfz))
    in ok end)

(* One mutant of a recursive public lemma judged from the check of the module changed in place *)
fn inplace_judged {lk,la,lo,lp,lt:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{cp,ct:pos}{np:nat | np <= cp}{nt:nat | nt <= ct}
  (code: int, first: int, last: int, kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t,
   fa: int fa, fb: int fb, o: !$A.borrow(byte, lo, co), k: int k, name: span(k), opa: !$A.arr(byte, lp, cp), on: int np,
   st: !$A.arr(byte, lt, ct), sn: int nt): void =
  case+ read_log() of
  | ~whole_err(_) => let
      val () = harness_lead(abv, t, fa, fb)
    in print! ("the log of the check could not be read\n") end
  | ~whole_ok(ar, piece, _, ln) => let
      val @(lfz, lbv) = $A.freeze<byte>(piece)
      val es = errs_reverse(log_errors(lbv, ln, 0, @(0, 0), false, @(0, 0), false, abv, t, fa, fb, errs_nil()), errs_nil())
      val @(_, inside) = error_in(es, first, last)
      val @(ia, ib) = inside
      val () = (if ia >= 0 then report_judged(1, true, lbv, ln, ia, ib, abv, t, fa, fb, o, k, name, opa, on)
        else if code = 0 then report_accepted(kbv, kn, abv, t, fa, fb, o, k, name, opa, on, st, sn)
        else let
          val @(any, _, m) = errs_first(es)
          val @(ma, mb) = m
        in
          if any then report_judged(2, true, lbv, ln, ma, mb, abv, t, fa, fb, o, k, name, opa, on)
          else let
            val () = !g_broken := !g_broken + 1
            val () = print_lead("BROKEN", abv, t, fa, fb, o, k, name, opa, on)
          in print! (" (in place): check failed\n") end
        end)
      val () = $A.drop<byte>(lfz, lbv)
      val () = whole_free(ar, $A.thaw<byte>(lfz))
    in () end

(* Each mutant of a recursive public lemma: its statement written where the lemma stands, one check each (--inplace);
   false when a check was stopped, and none after it ran (keyword: check bound) *)
fun inplace_mutants {lk,la,lo:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb,a0:nat | fa <= fb; fb <= t; a0 <= t}
  {co:pos}{k:nat | k <= co}{m:nat} .<m>.
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, a0: int a0,
   has_repo: bool, repo: span(t), has_memo: bool, memo: span(t), how: runner, o: !$A.borrow(byte, lo, co), k: int k, lm: lemma(k), ms: !mlist(m)): bool =
  case+ ms of
  | mnil() => true
  | @mcons(_, control, opa, on, st, sn, ex, en, _, _, _, rest) =>
    if control then let
      val more = inplace_mutants(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, o, k, lm, rest)
      prval () = fold@(ms)
    in more end
    else let
      val @(written, last) = emit_inplace(o, k, lm, st, sn, ex, en, abv, t, fa, fb)
      val ended = (if written then answered_check(how, abv, t, a0, fa, fb, has_repo, repo, has_memo, memo)
        else CheckNotStarted()): check_outcome
      val go_on = (case+ answer_of(ended, abv, t, fa, fb) of
        | ~AnswerStatus(code) => let
            val () = inplace_judged(code, lm.first + 1, last, kbv, kn, abv, t, fa, fb, o, k, lm.name, opa, on, st, sn)
          in true end
        | ~AnswerNone() => true
        | ~AnswerStopped() => false): bool
      val more = (if go_on then
          inplace_mutants(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, o, k, lm, rest)
        else false): bool
      prval () = fold@(ms)
    in more end

fun inplace_lemmas {lk,la,lo:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb,a0:nat | fa <= fb; fb <= t; a0 <= t}
  {co:pos}{k:nat | k <= co}{n:nat} .<n>.
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, a0: int a0,
   has_repo: bool, repo: span(t), has_memo: bool, memo: span(t), how: runner, o: !$A.borrow(byte, lo, co), k: int k, lms: !lemmalist(k, n)): bool =
  case+ lms of
  | lnil() => true
  | @lcons(lm, _, ms, rest) => let
      val here = (if lm.inplace then
          inplace_mutants(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, o, k, lm, ms)
        else true): bool
      val more = (if here then inplace_lemmas(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, o, k, rest)
        else false): bool
      prval () = fold@(lms)
    in more end

(* The number of mutants a round writes *)
fun round_count {k:int}{n:nat} .<n>. (lms: !lemmalist(k, n), round: int): [x:nat] int x =
  case+ lms of
  | lnil() => 0
  | @lcons(lm, usable, ms, rest) => let
      val here = mutants_count(ms, lm.inplace, usable, round)
      val more = round_count(rest, round)
      prval () = fold@(lms)
    in here + more end

and mutants_count {m:nat} .<0, m>. (ms: !mlist(m), inplace: bool, usable: bool, round: int): [x:nat] int x =
  case+ ms of
  | mnil() => 0
  | mcons(_, control, _, _, _, _, _, _, _, _, status, rest) => let
      val here = (if chosen(round, inplace, usable, control, status) then 1 else 0): [x:nat] int x
    in here + mutants_count(rest, inplace, usable, round) end

(* After a round that resolved none: each pending mutant said (BROKEN outside the mutants when the check
   failed, else accepted) and marked so that none is pending *)
fun pending_said {ll,lk,la,lo:agz}{cl:pos}{ln:nat | ln <= cl}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{m:nat}{e:nat} .<m>.
  (failed: bool, lbv: !$A.borrow(byte, ll, cl), ln: int ln, es: errs(ln, e), kbv: !$A.borrow(byte, lk, ck), kn: int kn,
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, o: !$A.borrow(byte, lo, co), k: int k,
   name: span(k), inplace: bool, usable: bool, ms: !mlist(m)): void =
  case+ ms of
  | mnil() => ()
  | @mcons(_, control, opa, on, st, sn, _, _, _, _, status, rest) => let
      val () = (if chosen(1, inplace, usable, control, status) then
        (if failed then let
          val () = status := 5
          val () = !g_broken := !g_broken + 1
          val () = print_lead("BROKEN", abv, t, fa, fb, o, k, name, opa, on)
          val () = print! (": check failed outside the mutants: ")
          val @(any, line, m) = errs_first(es)
          val @(ma, mb) = m
          val () = (if any then let
              val () = print_int(line)
              val () = print! (": ")
            in print_cut(lbv, ln, ma, mb, 80) end
            else print_last_line(lbv, ln, 100))
        in print_newline() end
        else let
          val () = status := 4
        in report_accepted(kbv, kn, abv, t, fa, fb, o, k, name, opa, on, st, sn) end)
        else ())
      val () = pending_said(failed, lbv, ln, es, kbv, kn, abv, t, fa, fb, o, k, name, inplace, usable, rest)
      prval () = fold@(ms)
    in () end

(* After a round that resolved some: each resolved mutant said and its mark taken off *)
fun resolved_said {ll,la,lo:agz}{cl:pos}{ln:nat | ln <= cl}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{m:nat}{e:nat} .<m>.
  (lbv: !$A.borrow(byte, ll, cl), ln: int ln, es: errs(ln, e), abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb,
   o: !$A.borrow(byte, lo, co), k: int k, name: span(k), ms: !mlist(m)): void =
  case+ ms of
  | mnil() => ()
  | @mcons(_, _, opa, on, _, _, _, _, first, last, status, rest) => let
      val () = (if status > 10 then let
          val () = status := status - 10
          val @(_, f) = error_in(es, first, last)
          val @(ma, mb) = f
        in if ma >= 0 then report_judged(status, false, lbv, ln, ma, mb, abv, t, fa, fb, o, k, name, opa, on) else () end
        else ())
      val () = resolved_said(lbv, ln, es, abv, t, fa, fb, o, k, name, rest)
      prval () = fold@(ms)
    in () end

fun lemmas_said {ll,lk,la,lo:agz}{cl:pos}{ln:nat | ln <= cl}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}
  {co:pos}{k:nat | k <= co}{n:nat}{e:nat} .<n>.
  (resolved: bool, failed: bool, lbv: !$A.borrow(byte, ll, cl), ln: int ln, es: errs(ln, e), kbv: !$A.borrow(byte, lk, ck), kn: int kn,
   abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, o: !$A.borrow(byte, lo, co), k: int k, lms: !lemmalist(k, n)): void =
  case+ lms of
  | lnil() => ()
  | @lcons(lm, usable, ms, rest) => let
      val () = (if resolved then resolved_said(lbv, ln, es, abv, t, fa, fb, o, k, lm.name, ms)
        else pending_said(failed, lbv, ln, es, kbv, kn, abv, t, fa, fb, o, k, lm.name, lm.inplace, usable, ms))
      val () = lemmas_said(resolved, failed, lbv, ln, es, kbv, kn, abv, t, fa, fb, o, k, rest)
      prval () = fold@(lms)
    in () end

(* The pending mutants written together and checked until none is pending: patsopt may stop at its first error,
   so those it did not reach go again; a round that resolves none ends it (fuel: the number of mutants) *)
fun pending_rounds {lk,la,lo,ls:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb,a0:nat | fa <= fb; fb <= t; a0 <= t}
  {co,cs:pos}{k:nat | k <= co; k <= cs}{n:nat}{f:nat} .<f>.
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, a0: int a0,
   has_repo: bool, repo: span(t), has_memo: bool, memo: span(t), how: runner, o: !$A.borrow(byte, lo, co),
   s: !$A.borrow(byte, ls, cs), k: int k, lms: !lemmalist(k, n), fuel: int f): void =
  if fuel <= 0 then ()
  else if round_count(lms, 1) = 0 then ()
  else
    (case+ answer_of(run_written(o, s, k, lms, 1, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how), abv, t, fa, fb) of
    | ~AnswerNone() => ()
    | ~AnswerStopped() => ()
    | ~AnswerStatus(code) => (case+ read_log() of
    | ~whole_err(_) => let
        val () = harness_lead(abv, t, fa, fb)
      in print! ("the log of the check could not be read\n") end
    | ~whole_ok(ar, piece, _, ln) => let
        val @(lfz, lbv) = $A.freeze<byte>(piece)
        val es = errs_reverse(log_errors(lbv, ln, 0, @(0, 0), false, @(0, 0), false, abv, t, fa, fb, errs_nil()), errs_nil())
        val got = classify_lemmas(lbv, ln, es, lms, 1)
        val () = lemmas_said(got > 0, code <> 0, lbv, ln, es, kbv, kn, abv, t, fa, fb, o, k, lms)
        val () = $A.drop<byte>(lfz, lbv)
        val () = whole_free(ar, $A.thaw<byte>(lfz))
      in
        if got > 0 then pending_rounds(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, o, s, k, lms, fuel - 1) else ()
      end))

(* ============================================================
   One module (Python's check_file, and its --list)
   ============================================================ *)

(* "control"/"mutant " " <file> <lemma> <op>: <statement>[ with <quantifier>]" for each mutant (--list) *)
fun list_mutants {la,lo:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}{co:pos}{k:nat | k <= co}{m:nat} .<m>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, o: !$A.borrow(byte, lo, co), k: int k,
   name: span(k), ms: !mlist(m)): void =
  case+ ms of
  | mnil() => ()
  | @mcons(_, control, opa, on, st, sn, ex, en, _, _, _, rest) => let
      val () = (if control then print! ("control ") else print! ("mutant  "))
      val () = print_span(abv, t, fa, fb)
      val () = print_char(' ')
      val @(na, nb) = name
      val () = print_span(o, k, na, nb)
      val () = print_char(' ')
      val () = print_arr_text(opa, on, 0, on)
      val () = print! (": ")
      val () = print_arr_text(st, sn, 0, sn)
      val () = (if en > 0 then let
          val () = print! (" with ")
        in print_arr_text(ex, en, 0, en) end
        else ())
      val () = print_newline()
      val () = list_mutants(abv, t, fa, fb, o, k, name, rest)
      prval () = fold@(ms)
    in () end

fun list_lemmas {la,lo:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}{co:pos}{k:nat | k <= co}{n:nat} .<n>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, o: !$A.borrow(byte, lo, co), k: int k,
   lms: !lemmalist(k, n)): void =
  case+ lms of
  | lnil() => ()
  | @lcons(lm, _, ms, rest) => let
      val () = list_mutants(abv, t, fa, fb, o, k, lm.name, ms)
      val () = list_lemmas(abv, t, fa, fb, o, k, rest)
      prval () = fold@(lms)
    in () end

(* The text bv[a, b) as Python's repr writes a str: in quotes, with its backslashes, quote and control bytes escaped *)
fun print_repr_from {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, quote: int): void =
  if a >= b then ()
  else let
    val x = ch(bv, k, a)
    val () = (if x = 92 then print! ("\\\\")
      else if x = quote then let val () = print_char('\\') in print_char(int2char0(x)) end
      else if x = 10 then print! ("\\n")
      else if x = 13 then print! ("\\r")
      else if x = 9 then print! ("\\t")
      else if x < 32 || x = 127 then let
        val () = print! ("\\x")
        val () = print_char(int2char0(if x / 16 < 10 then 48 + x / 16 else 87 + x / 16))
      in print_char(int2char0(if x mod 16 < 10 then 48 + x mod 16 else 87 + x mod 16)) end
      else print_char(int2char0(x)))
  in print_repr_from(bv, k, a + 1, b, quote) end

fn print_repr {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): void = let
  val quote = (if has_byte(bv, k, a, b, 39) && ~has_byte(bv, k, a, b, 34) then 34 else 39): int
  val () = print_char(int2char0(quote))
  val () = print_repr_from(bv, k, a, b, quote)
in print_char(int2char0(quote)) end

(* "NOMUTANT <file> <lemma>: no operator applies to <statement>" for each lemma with no variant *)
fun nomutant_lines {la,ls:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}{cs:pos}{k:nat | k <= cs}{n:nat} .<n>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, s: !$A.borrow(byte, ls, cs), k: int k,
   lms: !lemmalist(k, n)): void =
  case+ lms of
  | lnil() => ()
  | @lcons(lm, _, ms, rest) => let
      val () = (if mlist_variants(ms) = 0 then let
          val () = print! ("NOMUTANT ")
          val () = print_span(abv, t, fa, fb)
          val () = print_char(' ')
          val @(na, nb) = lm.name
          val () = print_span(s, k, na, nb)
          val () = print! (": no operator applies to ")
          val @(ra, rb) = lm.result
          val () = print_repr(s, k, ra, rb)
        in print_newline() end
        else ())
      val () = nomutant_lines(abv, t, fa, fb, s, k, rest)
      prval () = fold@(lms)
    in () end

(* Whether x[a, b) comes before x[c, d) (bytes, as Python's str order on UTF-8) *)
fun span_before {l:agz}{cp:pos}{k:nat | k <= cp}{a,b,c,d:nat | a <= b; b <= k; c <= d; d <= k} .<b - a>.
  (x: !$A.borrow(byte, l, cp), k: int k, a: int a, b: int b, c: int c, d: int d): bool =
  if c >= d then false
  else if a >= b then true
  else if ch(x, k, a) < ch(x, k, c) then true
  else if ch(x, k, a) > ch(x, k, c) then false
  else span_before(x, k, a + 1, b, c + 1, d)

(* The least name of a recursive public lemma with a variant that comes after prev (when has_prev) *)
fun inplace_least {l:agz}{cp:pos}{k:nat | k <= cp}{n:nat} .<n>.
  (o: !$A.borrow(byte, l, cp), k: int k, lms: !lemmalist(k, n), has_prev: bool, prev: span(k), has_best: bool, best: span(k))
  : @(bool, span(k)) =
  case+ lms of
  | lnil() => @(has_best, best)
  | @lcons(lm, _, ms, rest) => let
      val @(na, nb) = lm.name
      val @(pa, pb) = prev
      val @(ba, bb) = best
      val after = (if has_prev then span_before(o, k, pa, pb, na, nb) else true): bool
      val better = (if has_best then span_before(o, k, na, nb, ba, bb) else true): bool
      val take = lm.inplace && mlist_variants(ms) > 0 && after && better
      val res = (if take then inplace_least(o, k, rest, has_prev, prev, true, lm.name)
        else inplace_least(o, k, rest, has_prev, prev, has_best, best)): @(bool, span(k))
      prval () = fold@(lms)
    in res end

(* "SKIPPED  <file> <lemma>: recursive ..." for each recursive public lemma, by name, once: whether there was one *)
fun skipped_lines {la,lo:agz}{t:nat | t <= 65536}{fa,fb:nat | fa <= fb; fb <= t}{co:pos}{k:nat | k <= co}{n:nat}{f:nat} .<f>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, o: !$A.borrow(byte, lo, co), k: int k,
   lms: !lemmalist(k, n), has_prev: bool, prev: span(k), say: bool, fuel: int f): bool =
  if fuel <= 0 then has_prev
  else let
    val @(found, name) = inplace_least(o, k, lms, has_prev, prev, false, @(0, 0))
  in
    if ~found then has_prev
    else let
      val () = (if say then let
          val () = print! ("SKIPPED  ")
          val () = print_span(abv, t, fa, fb)
          val () = print_char(' ')
          val @(na, nb) = name
          val () = print_span(o, k, na, nb)
        in print! (": recursive (--inplace checks the module's dependents again for each of its mutants)\n") end
        else ())
    in skipped_lines(abv, t, fa, fb, o, k, lms, true, name, say, fuel - 1) end
  end

fun lemmalist_length {k:int}{n:nat} .<n>. (lms: !lemmalist(k, n)): int n =
  case+ lms of
  | lnil() => 0
  | lcons(_, _, _, rest) => 1 + lemmalist_length(rest)

(* The controls, then the recursive lemmas in place (--inplace), then the pending mutants, then the module as it was *)
fn check_module {lk,la,lo,ls:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb,a0:nat | fa <= fb; fb <= t; a0 <= t}
  {co,cs:pos}{k:nat | k <= co; k <= cs}{n:nat}
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, a0: int a0,
   has_repo: bool, repo: span(t), has_memo: bool, memo: span(t), how: runner, inplace: bool, o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k,
   lms: !lemmalist(k, n)): void = let
  val () = nomutant_lines(abv, t, fa, fb, s, k, lms)
  val count = lemmalist_length(lms)
  val any_inplace = skipped_lines(abv, t, fa, fb, o, k, lms, false, @(0, 0), ~inplace, count)
  val usable = controls_round(o, s, k, lms, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how)
  val go_on = (if ~usable then false
    else if inplace && any_inplace then inplace_lemmas(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, o, k, lms)
    else true): bool
  val () = (if go_on then let
      val fuel = round_count(lms, 1) + 1
    in pending_rounds(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, o, s, k, lms, (if fuel > 0 then fuel else 1): [x:nat] int x) end
    else ())
in
  if emit_round(o, s, k, lms, 2, abv, t, fa, fb) then () else !g_harness := !g_harness + 1
end

(* The path b3 removed with rm and its option (keyword: mutate log) *)
fn path_remove_by {sn:nat} (option: string sn, b3: $B.builder_v): void = let
  val (nul_x | exec) = $P.path_of_string_proved("rm")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "rm")
  var b2 = $B.create()
  val () = bput_v(b2, option)
  val _ = run_cmd(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil()))))
  val () = $A.cborrow_drop(fz_x, bv_x)
in $A.barr_free($A.barr_thaw(fz_x)) end

(* The file at b removed with rm -f: the file package has no unlink (keyword: mutate log) *)
fn path_remove (b: $B.builder_v): void = path_remove_by("-f", b)

fn local_remove {sn:nat} (name: string sn): void = path_remove(builder_of(name))

(* The log removed (keyword: mutate log) *)
fn log_remove (): void = local_remove(".bats-mutate.log")

(* ---- The lemmas a diff can have made vacuous (keyword: mutate diff) ---- *)

(* Set when a list of names did not fit: then every lemma is taken (keyword: mutate diff) *)
val g_list_full = ref<bool>(false)

(* The bytes a builder holds, its type kept (keyword: mutate diff) *)
fn builder_bytes (b: !$B.builder_v >> $B.builder_v): int = $B.length(b)

(* bv[a, b) and a line feed put in out when they fit, else full (keyword: mutate diff) *)
fn put_listed {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, out: !$B.builder_v >> $B.builder_v): void =
  if builder_bytes(out) + (b - a) + 1 > 524288 then !g_list_full := true
  else let
    val () = put_span(bv, k, a, b, out)
  in put_char_v(out, 10) end

(* After the groups `{...}` from p and the space after each (keyword: mutate diff) *)
fun groups_skip {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [r:nat | p <= r; r <= b] int r =
  if p >= b then p
  else if ch(bv, k, p) <> 123 then p
  else let
    val e = find_byte(bv, k, p + 1, b, 125)
  in
    if e >= b then p else groups_skip(bv, k, skip_ws(bv, k, e + 1, b), b)
  end

(* The length of the keyword of a declaration at p (DECLARED's), 0 for none *)
fn declaring_length {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): [n:nat] int n =
  if has(bv, k, p, b, "prfun") then 5 else if has(bv, k, p, b, "prfn") then 4
  else if has(bv, k, p, b, "primplement") then 11 else if has(bv, k, p, b, "dataprop") then 8
  else if has(bv, k, p, b, "dataview") then 8 else if has(bv, k, p, b, "datasort") then 8
  else if has(bv, k, p, b, "stadef") then 6 else if has(bv, k, p, b, "absprop") then 7
  else if has(bv, k, p, b, "propdef") then 7 else if has(bv, k, p, b, "prval") then 5
  else 0

(* The name a declaration at p names and its end, else ~1 (keyword: mutate diff) *)
typedef named(p:int, b:int) = [x,y:int | (x == ~1 && y == ~1) || (p < x && x < y && y <= b)] @(int x, int y)

fn declared_by_keyword {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): named(p, b) =
  if (if p > 0 then is_word(ch(bv, k, p - 1)) else false) then @(~1, ~1)
  else let
    val n = declaring_length(bv, k, p, b)
  in
    if n = 0 then @(~1, ~1)
    else if p + n >= b then @(~1, ~1)
    else if ~is_ws(ch(bv, k, p + n)) then @(~1, ~1)
    else let
      val q = skip_ws(bv, k, p + n, b)
      val g = groups_skip(bv, k, q, b)
    in
      if g >= b then @(~1, ~1)
      else if is_ident_start(ch(bv, k, g)) then let
        val y = ident_end(bv, k, g + 1, b)
      in @(g, y) end
      else @(~1, ~1)
    end
  end

(* The end of the name [a, e) without its quotes at the end (keyword: mutate diff) *)
fun quotes_trim {l:agz}{c:pos}{k:nat | k <= c}{a,e:nat | a < e; e <= k} .<e - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, e: int e): [r:nat | a < r; r <= e] int r =
  if e - 1 <= a then e
  else if ch(bv, k, e - 1) = 39 then quotes_trim(bv, k, a, e - 1)
  else e

(* The constructor a line at p names after its bar, else ~1 (keyword: mutate diff) *)
fn declared_by_bar {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b): named(p, b) =
  if (if p > 0 then ch(bv, k, p - 1) <> 10 else false) then @(~1, ~1)
  else let
    val q = skip_ws(bv, k, p, b)
  in
    if q >= b then @(~1, ~1)
    else if ch(bv, k, q) <> 124 then @(~1, ~1)
    else let
      val g = groups_skip(bv, k, skip_ws(bv, k, q + 1, b), b)
    in
      if g >= b then @(~1, ~1)
      else if is_ident_start(ch(bv, k, g)) then let
        val e = quotes_trim(bv, k, g, ident_end(bv, k, g + 1, b))
      in @(g, e) end
      else @(~1, ~1)
    end
  end

(* The names the declarations of [p, b) name, a line each (keyword: mutate diff) *)
fun declared_from {l:agz}{c:pos}{k:nat | k <= c}{p,b:nat | p <= b; b <= k} .<b - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, b: int b, out: !$B.builder_v >> $B.builder_v): void =
  if p >= b then ()
  else let
    val @(x, y) = declared_by_keyword(bv, k, p, b)
  in
    if x >= 0 then let
      val () = put_listed(bv, k, x, y, out)
    in declared_from(bv, k, y, b, out) end
    else let
      val @(x2, y2) = declared_by_bar(bv, k, p, b)
    in
      if x2 >= 0 then let
        val () = put_listed(bv, k, x2, y2, out)
      in declared_from(bv, k, y2, b, out) end
      else declared_from(bv, k, p + 1, b, out)
    end
  end

(* The names the changed text of one file declares, to out (keyword: mutate diff) *)
fn declared_in (txt: $B.builder_v, out: !$B.builder_v >> $B.builder_v): void = let
  val @(a, n) = own(txt)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = declared_from(bv, n, 0, n, out)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* The first new line of the hunk header [p, e), c of `+c,d` (keyword: mutate diff) *)
fn hunk_start {l:agz}{c:pos}{k:nat | k <= c}{p,e:nat | p <= e; e <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, e: int e): int = let
  val plus = find_byte(bv, k, p, e, 43)
in
  if plus >= e then 0
  else let
    val d = digits_stop(bv, k, plus + 1, e)
  in digits_value(bv, k, plus + 1, d, 0, 9) end
end

(* Whether the line [p, e) starts with x and is no `+++` or `---` (keyword: mutate diff) *)
fn changed_line {l:agz}{c:pos}{k:nat | k <= c}{p,e:nat | p <= e; e <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, e: int e, x: int): bool =
  if p >= e then false
  else if ch(bv, k, p) <> x then false
  else if p + 2 >= e then true
  else ~(ch(bv, k, p + 1) = x && ch(bv, k, p + 2) = x)

(* The names the changed lines of each .bats file declare, to out (keyword: mutate diff) *)
fun diff_names {l:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k} .<k - p>.
  (bv: !$A.borrow(byte, l, c), k: int k, p: int p, bats: bool, adding: bool, txt: $B.builder_v,
   out: !$B.builder_v >> $B.builder_v): void =
  if p >= k then (if bats then declared_in(txt, out) else $B.builder_free(txt))
  else let
    val e = line_stop(bv, k, p)
    val header = has(bv, k, p, e, "diff --git ")
    val t1 = (if header then let
        val () = (if bats then declared_in(txt, out) else $B.builder_free(txt))
      in $B.create() end
      else txt): $B.builder_v
    var t2 : $B.builder_v = t1
    val bats2 = (if header then (e - p >= 5 && has(bv, k, e - 5, e, ".bats")) else bats): bool
    val adding2 = (if header then false else if has(bv, k, p, e, "@@ ") then hunk_start(bv, k, p, e) > 0 else adding): bool
    val kept = (~header && bats && ((adding && changed_line(bv, k, p, e, 43)) || changed_line(bv, k, p, e, 45))): bool
    val () = (if p < e then
        (if ~kept then ()
         else if builder_bytes(t2) + (e - p) > 524288 then !g_list_full := true
         else let
           val () = put_span(bv, k, p + 1, e, t2)
         in put_char_v(t2, 10) end)
      else ())
    val t3 = t2
  in
    if e >= k then (if bats2 then declared_in(t3, out) else $B.builder_free(t3))
    else diff_names(bv, k, e + 1, bats2, adding2, t3, out)
  end

(* Whether d is a lemma, its lines [first, last) and its text (keyword: mutate diff) *)
fn lemma_spot {l:agz}{c:pos}{k:nat | k <= c}{na:nat}
  (s: !$A.borrow(byte, l, c), k: int k, all: decls(k, na), d: decl(k)): @(bool, int, int, span(k)) = let
  val @(na, nb) = d.name
  val @(ca, cb) = d.chunk
in
  case+ d.kw of
  | KwPrimplement() => let
      val @(found, dd) = find_decl(s, k, all, na, nb)
      val @(da, db) = dd.chunk
      val text = (if da <= ca then (if db >= cb then @(da, db) else @(da, cb))
        else (if db >= cb then @(ca, db) else @(ca, cb))): span(k)
      val first = (if dd.first <= d.first then dd.first else d.first): int
      val last = (if dd.last >= d.last then dd.last else d.last): int
    in @(found && dd.has_result && ~dd.has_body, first, last, text) end
  | _ => @(d.has_body && d.has_result, d.first, d.last, @(ca, cb))
end

(* The lemmas whose lines hold line n, to sel and names: any (keyword: mutate diff) *)
fun lemmas_at {l:agz}{c:pos}{k:nat | k <= c}{na,n:nat} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, all: decls(k, na), ds: decls(k, n), line: int,
   sel: !$B.builder_v >> $B.builder_v, names: !$B.builder_v >> $B.builder_v, any: bool): bool =
  case+ ds of
  | decls_nil() => any
  | decls_cons(d, rest) => let
      val @(ok, first, last, _) = lemma_spot(s, k, all, d)
      val inside = (ok && first <= line && line < last): bool
      val @(na, nb) = d.name
      val () = (if inside then let
          val () = put_listed(s, k, na, nb, sel)
        in put_listed(s, k, na, nb, names) end
        else ())
    in lemmas_at(s, k, all, rest, line, sel, names, any || inside) end

(* The start of line n of s, from the line at p numbered at (keyword: mutate diff) *)
fun line_start {l:agz}{c:pos}{k:nat | k <= c}{p:nat | p <= k} .<k - p>.
  (s: !$A.borrow(byte, l, c), k: int k, p: int p, at: int, n: int): [r:nat | r <= k] int r =
  if at >= n then p
  else let
    val e = line_stop(s, k, p)
  in
    if e >= k then k else line_start(s, k, e + 1, at + 1, n)
  end

(* New line n: true outside every lemma and not blank, else its lemmas (keyword: mutate diff) *)
fn line_changed {l:agz}{c:pos}{k:nat | k <= c}{na:nat}
  (s: !$A.borrow(byte, l, c), k: int k, all: decls(k, na), n: int,
   sel: !$B.builder_v >> $B.builder_v, names: !$B.builder_v >> $B.builder_v): bool = let
  val p = line_start(s, k, 0, 0, n - 1)
in
  if n < 1 then true
  else if p >= k then true
  else let
    val e = line_stop(s, k, p)
  in
    if skip_ws(s, k, p, e) >= e then false
    else ~lemmas_at(s, k, all, all, n - 1, sel, names, false)
  end
end

(* The lines the module's diff adds: true when one is outside every lemma (keyword: mutate diff) *)
fun diff_lines {lf,l:agz}{cf,c:pos}{kf:nat | kf <= cf}{p:nat | p <= kf}{k:nat | k <= c}{na:nat} .<kf - p>.
  (f: !$A.borrow(byte, lf, cf), kf: int kf, p: int p, current: int, s: !$A.borrow(byte, l, c), k: int k,
   all: decls(k, na), sel: !$B.builder_v >> $B.builder_v, names: !$B.builder_v >> $B.builder_v): bool =
  if p >= kf then false
  else let
    val e = line_stop(f, kf, p)
    val hunk = has(f, kf, p, e, "@@ ")
    val added = (~hunk && current > 0 && changed_line(f, kf, p, e, 43)): bool
    val outside = (if added then line_changed(s, k, all, current, sel, names) else false): bool
    val next = (if hunk then hunk_start(f, kf, p, e) else if added then current + 1 else current): int
  in
    if outside then true
    else if e >= kf then false
    else diff_lines(f, kf, e + 1, next, s, k, all, sel, names)
  end

(* Whether the name w[a, b) is in s[ta, tb) as a whole word, from p (keyword: mutate diff) *)
fun word_in {l,lw:agz}{c,cw:pos}{k:nat | k <= c}{kw:nat | kw <= cw}{ta,p,tb:nat | ta <= p; p <= tb; tb <= k}
  {a,b:nat | a < b; b <= kw} .<tb - p>.
  (s: !$A.borrow(byte, l, c), k: int k, ta: int ta, p: int p, tb: int tb, w: !$A.borrow(byte, lw, cw), kw: int kw,
   a: int a, b: int b): bool =
  if p + (b - a) > tb then false
  else if (if ~same_span(s, k, p, p + (b - a), w, kw, a, b) then false
    else if (if p <= ta then false else is_ident_char(ch(s, k, p - 1))) then false
    else if p + (b - a) >= tb then true
    else ~is_ident_char(ch(s, k, p + (b - a)))) then true
  else word_in(s, k, ta, p + 1, tb, w, kw, a, b)

(* Whether s[ta, tb) names one of the lines of w[p, kw) (keyword: mutate diff) *)
fun names_any {l,lw:agz}{c,cw:pos}{k:nat | k <= c}{kw:nat | kw <= cw}{ta,tb:nat | ta <= tb; tb <= k}{p:nat | p <= kw}
  .<kw - p>.
  (s: !$A.borrow(byte, l, c), k: int k, ta: int ta, tb: int tb, w: !$A.borrow(byte, lw, cw), kw: int kw, p: int p): bool =
  if p >= kw then false
  else let
    val e = find_byte(w, kw, p, kw, 10)
  in
    if e > p && word_in(s, k, ta, ta, tb, w, kw, p, e) then true
    else if e >= kw then false
    else names_any(s, k, ta, tb, w, kw, e + 1)
  end

(* The lemmas whose text names one of names, to sel (keyword: mutate diff) *)
fun naming_lemmas {l,lw:agz}{c,cw:pos}{k:nat | k <= c}{kw:nat | kw <= cw}{na,n:nat} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, all: decls(k, na), ds: decls(k, n), w: !$A.borrow(byte, lw, cw), kw: int kw,
   sel: !$B.builder_v >> $B.builder_v): void =
  case+ ds of
  | decls_nil() => ()
  | decls_cons(d, rest) => let
      val @(ok, _, _, text) = lemma_spot(s, k, all, d)
      val @(ta, tb) = text
      val @(na, nb) = d.name
      val () = (if ok && names_any(s, k, ta, tb, w, kw, 0) then put_listed(s, k, na, nb, sel) else ())
    in naming_lemmas(s, k, all, rest, w, kw, sel) end

(* The lemmas the diff can have made vacuous, to sel; true for all (keyword: mutate diff) *)
fn diff_select {l,lw,lf:agz}{c,cw,cf:pos}{k:nat | k <= c}{kw:nat | kw <= cw}{kf:nat | kf <= cf}{na:nat}
  (s: !$A.borrow(byte, l, c), k: int k, all: decls(k, na), w: !$A.borrow(byte, lw, cw), kw: int kw,
   f: !$A.borrow(byte, lf, cf), kf: int kf, sel: !$B.builder_v >> $B.builder_v): bool = let
  val () = !g_list_full := false
  var names : $B.builder_v = $B.create()
  val () = diff_names(w, kw, 0, false, false, $B.create(), names)
  val outside = diff_lines(f, kf, 0, 0, s, k, all, sel, names)
  val @(xa, xn) = own(names)
  val @(xfz, xbv) = $A.freeze<byte>(xa)
  val () = (if ~outside && xn > 0 then naming_lemmas(s, k, all, all, xbv, xn, sel) else ())
  val () = $A.drop<byte>(xfz, xbv)
  val () = $A.free<byte>($A.thaw<byte>(xfz))
in outside || !g_list_full end

(* ---- A shard of the lemmas, balanced by their mutants (keyword: mutate shard) ---- *)

(* Each name with its weight (its mutants) and its part, 0 for none (keyword: mutate shard) *)
datavtype weights(int, int) =
  | {k:int} weights_nil(k, 0) of ()
  | {k:int}{n:nat} weights_cons(k, n + 1) of (span(k), int, int, weights(k, n))

fun weights_free {k:int}{n:nat} .<n>. (ws: weights(k, n)): void =
  case+ ws of
  | ~weights_nil() => ()
  | ~weights_cons(_, _, _, rest) => weights_free(rest)

fun mlist_length {m:nat} .<m>. (ms: !mlist(m)): int =
  case+ ms of
  | mnil() => 0
  | mcons(_, _, _, _, _, _, _, _, _, _, _, rest) => 1 + mlist_length(rest)

(* Whether ws has the name s[a, b): its weight then grows by w (keyword: mutate shard) *)
fun weights_grow {l:agz}{c:pos}{k:nat | k <= c}{n:nat}{a,b:nat | a <= b; b <= k} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, ws: !weights(k, n), a: int a, b: int b, w: int): bool =
  case+ ws of
  | weights_nil() => false
  | @weights_cons(name, weight, _, rest) => let
      val @(x, y) = name
      val here = same_in(s, k, x, y, a, b)
      val () = (if here then weight := weight + w else ())
      val r = (if here then true else weights_grow(s, k, rest, a, b, w)): bool
      prval () = fold@(ws)
    in r end

(* The names of the lemmas z holds (all when zall), with their weights (keyword: mutate shard) *)
fun weights_of {l,lz:agz}{c,cz:pos}{k:nat | k <= c}{zn:nat | zn <= cz}{n,j:nat} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, lms: !lemmalist(k, n), zbv: !$A.borrow(byte, lz, cz), zn: int zn, zall: bool,
   acc: weights(k, j)): [m:nat] weights(k, m) =
  case+ lms of
  | lnil() => acc
  | @lcons(lm, _, ms, rest) => let
      val @(a, b) = lm.name
      val w = mlist_length(ms)
      val taken = (zall || name_listed(zbv, zn, 0, s, k, a, b)): bool
      val acc2 = (if ~taken then acc
        else if weights_grow(s, k, acc, a, b, w) then acc
        else weights_cons(lm.name, w, 0, acc)): [m:nat] weights(k, m)
      val res = weights_of(s, k, rest, zbv, zn, zall, acc2)
      prval () = fold@(lms)
    in res end

(* The heaviest name without a part, the least by bytes on a tie (keyword: mutate shard) *)
fun heaviest {l:agz}{c:pos}{k:nat | k <= c}{n:nat} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, ws: !weights(k, n), has: bool, best_w: int, best: span(k)): @(bool, int, span(k)) =
  case+ ws of
  | weights_nil() => @(has, best_w, best)
  | @weights_cons(name, weight, part, rest) => let
      val @(x, y) = name
      val @(bx, by) = best
      val better = (part = 0 && (~has || weight > best_w || (weight = best_w && span_before(s, k, x, y, bx, by)))): bool
      val res = (if better then heaviest(s, k, rest, true, weight, name)
        else heaviest(s, k, rest, has, best_w, best)): @(bool, int, span(k))
      prval () = fold@(ws)
    in res end

(* The part of the name s[a, b) set (keyword: mutate shard) *)
fun weights_place {l:agz}{c:pos}{k:nat | k <= c}{n:nat}{a,b:nat | a <= b; b <= k} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, ws: !weights(k, n), a: int a, b: int b, to: int): void =
  case+ ws of
  | weights_nil() => ()
  | @weights_cons(name, _, part, rest) => let
      val @(x, y) = name
      val here = (part = 0 && same_in(s, k, x, y, a, b)): bool
      val () = (if here then part := to else weights_place(s, k, rest, a, b, to))
      prval () = fold@(ws)
    in () end

(* The lightest of the parts totals[i, n), the first on a tie (keyword: mutate shard) *)
fun lightest {lt:agz}{n:pos}{i:nat | i <= n}{b:nat | b < n} .<n - i>.
  (totals: !$A.arr(int, lt, n), n: int n, i: int i, best: int b): [r:nat | r < n] int r =
  if i >= n then best
  else if $A.get<int>(totals, i) < $A.get<int>(totals, best) then lightest(totals, n, i + 1, i)
  else lightest(totals, n, i + 1, best)

(* Each name, heaviest first, put in the lightest part so far (keyword: mutate shard) *)
fun partition {l,lt:agz}{c:pos}{k:nat | k <= c}{m:nat}{n:pos}{f:nat} .<f>.
  (s: !$A.borrow(byte, l, c), k: int k, ws: !weights(k, m), totals: !$A.arr(int, lt, n), n: int n, fuel: int f): void =
  if fuel <= 0 then ()
  else let
    val @(found, w, name) = heaviest(s, k, ws, false, 0, @(0, 0))
  in
    if ~found then ()
    else let
      val i = lightest(totals, n, 1, 0)
      val () = $A.set<int>(totals, i, $A.get<int>(totals, i) + w)
      val @(a, b) = name
      val () = weights_place(s, k, ws, a, b, i + 1)
    in partition(s, k, ws, totals, n, fuel - 1) end
  end

(* The names of the part, each on a line of out (keyword: mutate shard) *)
fun part_names {l:agz}{c:pos}{k:nat | k <= c}{n:nat} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, ws: !weights(k, n), index: int, out: !$B.builder_v >> $B.builder_v): void =
  case+ ws of
  | weights_nil() => ()
  | @weights_cons(name, _, part, rest) => let
      val @(a, b) = name
      val () = (if part = index then put_listed(s, k, a, b, out) else ())
      val () = part_names(s, k, rest, index, out)
      prval () = fold@(ws)
    in () end

fun weights_length {k:int}{n:nat} .<n>. (ws: !weights(k, n)): [x:nat] int x =
  case+ ws of
  | weights_nil() => 0
  | weights_cons(_, _, _, rest) => 1 + weights_length(rest)

(* The names of part index of count of the lemmas z holds (keyword: mutate shard) *)
fn shard_select {l,lz:agz}{c,cz:pos}{k:nat | k <= c}{zn:nat | zn <= cz}{n:nat}{count:pos | count <= 4096}
  (s: !$A.borrow(byte, l, c), k: int k, lms: !lemmalist(k, n), zbv: !$A.borrow(byte, lz, cz), zn: int zn, zall: bool,
   index: int, count: int count, out: !$B.builder_v >> $B.builder_v): void = let
  val ws = weights_of(s, k, lms, zbv, zn, zall, weights_nil())
  val totals = $A.alloc<int>(count)
  val () = partition(s, k, ws, totals, count, weights_length(ws))
  val () = $A.free<int>(totals)
  val () = part_names(s, k, ws, index, out)
in weights_free(ws) end

(* ---- The lemmas of a module that a run takes (keyword: mutate shard) ---- *)

(* The --only lemmas, then the diff's, then the shard's (keyword: mutate shard) *)
fn lemmas_selected {lo,ls,la,lw,lf:agz}{co,cs,cw,cf:pos}{k:nat | k <= co; k <= cs}{t:nat | t <= 65536}{p:nat | p <= t}
  {kw:nat | kw <= cw}{kf:nat | kf <= cf}{na:nat}{count:pos | count <= 4096}
  (o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, ds: decls(k, na),
   abv: !$A.borrow(byte, la, 65536), t: int t, p: int p, use_diff: bool, w: !$A.borrow(byte, lw, cw), kw: int kw,
   f: !$A.borrow(byte, lf, cf), kf: int kf, has_shard: bool, index: int, count: int count): [m:nat] lemmalist(k, m) = let
  val ea = $A.alloc<byte>(1)
  val @(efz, ebv) = $A.freeze<byte>(ea)
  val first = lemmalist_reverse(lemmas_walk(o, s, k, ds, ds, abv, t, p, ebv, 0, true, 1, lnil()), lnil())
  val () = $A.drop<byte>(efz, ebv)
  val () = $A.free<byte>($A.thaw<byte>(efz))
in
  if ~use_diff && ~has_shard then first
  else let
    var sel : $B.builder_v = $B.create()
    val all = (if use_diff then diff_select(s, k, ds, w, kw, f, kf, sel) else true): bool
    val @(za, zn) = own(sel)
    val @(zfz, zbv) = $A.freeze<byte>(za)
    var part : $B.builder_v = $B.create()
    val () = (if has_shard then shard_select(s, k, first, zbv, zn, all, index, count, part) else ())
    val () = lemmalist_free(first)
    val @(pa, pn) = own(part)
    val @(pfz, pbv) = $A.freeze<byte>(pa)
    val lms = (if has_shard then lemmas_walk(o, s, k, ds, ds, abv, t, p, pbv, pn, false, 1, lnil())
      else lemmas_walk(o, s, k, ds, ds, abv, t, p, zbv, zn, all, 1, lnil())): [m:nat] lemmalist(k, m)
    val () = $A.drop<byte>(pfz, pbv)
    val () = $A.free<byte>($A.thaw<byte>(pfz))
    val () = $A.drop<byte>(zfz, zbv)
    val () = $A.free<byte>($A.thaw<byte>(zfz))
  in lemmalist_reverse(lms, lnil()) end
end

(* ---- The diff a run reads (keyword: mutate diff) ---- *)

(* `git diff -U0 --no-color <base> [-- <module>]` read whole (keyword: mutate diff) *)
fn git_diff {la:agz}{t:nat | t <= 65536}{ba,bb,fa,fb:nat | ba <= bb; bb <= t; fa <= fb; fb <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, ba: int ba, bb: int bb, of_module: bool, fa: int fa, fb: int fb)
  : whole_file = let
  val @(pa, pn) = nul_path(builder_of(".bats-mutate.diff"))
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val opened = file_open_m(pbv, pn, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(e) => whole_err(e)
  | ~$R.ok(fd) => let
      val rest = (if of_module then let
          var dashes : $B.builder_v = builder_of("--")
          var path : $B.builder_v = $B.create()
          val () = put_span(abv, t, fa, fb, path)
        in $L.list_vt_cons(mk_arg(dashes), $L.list_vt_cons(mk_arg(path), $L.list_vt_nil())) end
        else $L.list_vt_nil()): $L.listv($P.arg_entry)
      var base : $B.builder_v = $B.create()
      val () = put_span(abv, t, ba, bb, base)
      val argv = $L.list_vt_cons(mk_arg(builder_of("git")), $L.list_vt_cons(mk_arg(builder_of("diff")),
        $L.list_vt_cons(mk_arg(builder_of("-U0")), $L.list_vt_cons(mk_arg(builder_of("--no-color")),
        $L.list_vt_cons(mk_arg(base), rest)))))
      val (nul | exec) = $P.path_of_string_proved("git")
      val @(xfz, xbv) = $A.barr_freeze(exec)
      val spawned = spawn_child(nul | xbv, argv, $P.dev_null(), $P.inherit_fd(fd), $P.inherit())
      val () = $A.cborrow_drop(xfz, xbv)
      val () = $A.barr_free($A.barr_thaw(xfz))
      val status = (case+ spawned of
        | ~$R.err(_) => ~1
        | ~$R.ok(sp) => let
            val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
            val () = $P.pipe_end_close(sin_p)
            val () = $P.pipe_end_close(sout_p)
            val () = $P.pipe_end_close(serr_p)
          in wait_exit_status(child) end): int
      val read = (if status = 0 then read_path(builder_of(".bats-mutate.diff")) else whole_err($F.DeviceError())): whole_file
      val () = local_remove(".bats-mutate.diff")
    in read end
end

(* The lemmas the run takes; false when the diff could not be read (keyword: mutate diff) *)
fn module_lemmas {lo,ls,la:agz}{co,cs:pos}{k:nat | k <= co; k <= cs}{t:nat | t <= 65536}{p:nat | p <= t}
  {fa,fb:nat | fa <= fb; fb <= t}{na:nat}{count:pos | count <= 4096}
  (o: !$A.borrow(byte, lo, co), s: !$A.borrow(byte, ls, cs), k: int k, ds: decls(k, na),
   abv: !$A.borrow(byte, la, 65536), t: int t, p: int p, fa: int fa, fb: int fb, has_diff: bool, diff: span(t),
   has_shard: bool, index: int, count: int count): [m:nat] @(bool, lemmalist(k, m)) =
  if ~has_diff then let
    val ea = $A.alloc<byte>(1)
    val @(efz, ebv) = $A.freeze<byte>(ea)
    val ea2 = $A.alloc<byte>(1)
    val @(efz2, ebv2) = $A.freeze<byte>(ea2)
    val lms = lemmas_selected(o, s, k, ds, abv, t, p, false, ebv, 0, ebv2, 0, has_shard, index, count)
    val () = $A.drop<byte>(efz, ebv)
    val () = $A.free<byte>($A.thaw<byte>(efz))
    val () = $A.drop<byte>(efz2, ebv2)
    val () = $A.free<byte>($A.thaw<byte>(efz2))
  in @(true, lms) end
  else let
    val @(da, db) = diff
  in
    case+ git_diff(abv, t, da, db, false, fa, fb) of
    | ~whole_err(_) => @(false, lnil())
    | ~whole_ok(war, wp, _, wn) =>
      (case+ git_diff(abv, t, da, db, true, fa, fb) of
      | ~whole_err(_) => let val () = whole_free(war, wp) in @(false, lnil()) end
      | ~whole_ok(far, fp, _, fn0) => let
          val @(wfz, wbv) = $A.freeze<byte>(wp)
          val @(ffz, fbv) = $A.freeze<byte>(fp)
          val lms = lemmas_selected(o, s, k, ds, abv, t, p, true, wbv, wn, fbv, fn0, has_shard, index, count)
          val () = $A.drop<byte>(ffz, fbv)
          val () = whole_free(far, $A.thaw<byte>(ffz))
          val () = $A.drop<byte>(wfz, wbv)
          val () = whole_free(war, $A.thaw<byte>(wfz))
        in @(true, lms) end)
  end

(* One module of the command line: read, its lemmas and their mutants made, then listed or checked *)
fn process_file {lk,la:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{fa,fb,a0,p0:nat | fa <= fb; fb <= t; a0 <= t; p0 <= t}
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, fa: int fa, fb: int fb, a0: int a0,
   p0: int p0, has_repo: bool, repo: span(t), has_memo: bool, memo: span(t), how: runner, list: bool, inplace: bool,
   has_diff: bool, diff: span(t), has_shard: bool, index: int, count: [n:pos | n <= 4096] int n): void = let
  val @(pa, pn) = arg_path(abv, t, fa, fb)
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val whole = read_whole_m(pbv, pn)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ whole of
  | ~whole_err(_) => let
      val () = !g_harness := !g_harness + 1
      val () = prerr! ("error: bats mutate: ")
      val () = print_err_span(abv, t, fa, fb)
    in prerr! (" could not be read\n") end
  | ~whole_ok(ar, piece, m, n) =>
    if m > 1048576 then let
      val () = !g_harness := !g_harness + 1
      val () = prerr! ("error: bats mutate: ")
      val () = print_err_span(abv, t, fa, fb)
      val () = prerr! (" is larger than 1048575 bytes\n")
    in whole_free(ar, piece) end
    else let
      val @(ofz, obv) = $A.freeze<byte>(piece)
      val sa = $A.alloc<byte>(m)
      val () = strip_from(obv, sa, n, 0, 0)
      val @(sfz, sbv) = $A.freeze<byte>(sa)
      val ds = decls_reverse(decls_walk(sbv, n, 0, 0, decls_nil()), decls_nil())
      val @(read, lms) = module_lemmas(obv, sbv, n, ds, abv, t, p0, fa, fb, has_diff, diff, has_shard, index, count)
      val () = (if ~read then let
          val () = !g_harness := !g_harness + 1
          val () = prerr! ("error: bats mutate: the diff of ")
          val () = print_err_span(abv, t, fa, fb)
        in prerr! (" could not be read with git\n") end
        else if lemmalist_length(lms) = 0 then let
          val () = print! ("UNCHANGED ")
          val () = print_span(abv, t, fa, fb)
        in print! (": no lemma to mutate (the diff touches none, or the shard has none)\n") end
        else if list then list_lemmas(abv, t, fa, fb, obv, n, lms)
        else let
          val () = check_module(kbv, kn, abv, t, fa, fb, a0, has_repo, repo, has_memo, memo, how, inplace, obv, sbv, n, lms)
        in log_remove() end)
      val () = lemmalist_free(lms)
      val () = $A.drop<byte>(sfz, sbv)
      val () = $A.free<byte>($A.thaw<byte>(sfz))
      val () = $A.drop<byte>(ofz, obv)
    in whole_free(ar, $A.thaw<byte>(ofz)) end
end

(* ============================================================
   The command line (keyword: mutate)
   ============================================================ *)

(* What the words of the command line say *)
typedef opts(t:int) = @{
  list= bool, inplace= bool, has_known= bool, known= span(t), has_repo= bool, repo= span(t), files= int, bad= bool,
  has_diff= bool, diff= span(t), has_shard= bool, shard_index= int, shard_count= [n:pos | n <= 4096] int n,
  has_memo= bool, memo= span(t)
}

(* Whether the word [p, w) is an option that takes a value (keyword: mutate) *)
fn takes_value {la:agz}{t:nat | t <= 65536}{p,w:nat | p <= w; w <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, p: int p, w: int w): bool =
  span_is(abv, t, p, w, "--only") || span_is(abv, t, p, w, "--known") || span_is(abv, t, p, w, "--repository")
  || span_is(abv, t, p, w, "--diff") || span_is(abv, t, p, w, "--shard") || span_is(abv, t, p, w, "--memo")

(* A digit's value, ~1 for a byte that is no digit (keyword: mutate shard) *)
fn digit_of (c: int): [d:int | ~1 <= d; d <= 9] int d =
  if c = 48 then 0 else if c = 49 then 1 else if c = 50 then 2 else if c = 51 then 3 else if c = 52 then 4
  else if c = 53 then 5 else if c = 54 then 6 else if c = 55 then 7 else if c = 56 then 8 else if c = 57 then 9
  else ~1

(* The number the digits [a, b) write, ~1 for a non-digit or over 4096 (keyword: mutate shard) *)
fun small_number {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k} .<b - a>.
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b, acc: [x:nat | x <= 4096] int x): [x:int | ~1 <= x; x <= 4096] int x =
  if a >= b then acc
  else let
    val d = digit_of(ch(bv, k, a))
  in
    if d < 0 then ~1
    else let
      val v = acc * 10 + d
    in if v > 4096 then ~1 else small_number(bv, k, a + 1, b, v) end
  end

(* The shard `i/n` of [a, b), 1 <= i <= n <= 4096, and whether it is (keyword: mutate shard) *)
fn shard_of {l:agz}{c:pos}{k:nat | k <= c}{a,b:nat | a <= b; b <= k}
  (bv: !$A.borrow(byte, l, c), k: int k, a: int a, b: int b): @(bool, int, [n:pos | n <= 4096] int n) = let
  val m = find_byte(bv, k, a, b, 47)
in
  if m <= a || m >= b then @(false, 1, 1)
  else let
    val i = small_number(bv, k, a, m, 0)
    val n = (if m + 1 < b then small_number(bv, k, m + 1, b, 0) else ~1): [x:int | ~1 <= x; x <= 4096] int x
  in
    if n < 1 then @(false, 1, 1)
    else if i < 1 || i > n then @(false, 1, n)
    else @(true, i, n)
  end
end

(* The words from p: an option with its value, or a module *)
fun opts_scan {la:agz}{t:nat | t <= 65536}{p:nat | p <= t} .<t - p>.
  (abv: !$A.borrow(byte, la, 65536), t: int t, p: int p, opt: opts(t)): opts(t) =
  if p >= t then opt
  else let
    val w = find_byte(abv, t, p, t, 0)
    var o2 : opts(t) = opt
    val () = (if span_is(abv, t, p, w, "--list") then o2.list := true
      else if span_is(abv, t, p, w, "--inplace") then o2.inplace := true
      else if w = p then ()
      else if ch(abv, t, p) = 45 then (if takes_value(abv, t, p, w) then () else o2.bad := true)
      else o2.files := o2.files + 1)
    val takes = takes_value(abv, t, p, w)
  in
    if w >= t then (if takes then let val () = o2.bad := true in o2 end else o2)
    else if ~takes then opts_scan(abv, t, w + 1, o2)
    else let
      val v = find_byte(abv, t, w + 1, t, 0)
      val () = (if v = w + 1 then o2.bad := true
        else if span_is(abv, t, p, w, "--known") then let
          val () = o2.has_known := true
        in o2.known := @(w + 1, v) end
        else if span_is(abv, t, p, w, "--repository") then let
          val () = o2.has_repo := true
        in o2.repo := @(w + 1, v) end
        else if span_is(abv, t, p, w, "--diff") then let
          val () = o2.has_diff := true
        in o2.diff := @(w + 1, v) end
        else if span_is(abv, t, p, w, "--memo") then let
          val () = o2.has_memo := true
        in o2.memo := @(w + 1, v) end
        else if span_is(abv, t, p, w, "--shard") then let
          val @(ok, i, n) = shard_of(abv, t, w + 1, v)
          val () = o2.has_shard := true
          val () = o2.shard_index := i
          val () = o2.shard_count := n
        in if ok then () else o2.bad := true end
        else ())
    in if v >= t then o2 else opts_scan(abv, t, v + 1, o2) end
  end

(* Each module of the words from p processed in order *)
fun files_walk {lk,la:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{p,a0,p0:nat | p <= t; a0 <= t; p0 <= t} .<t - p>.
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, p: int p, a0: int a0, p0: int p0,
   opt: opts(t)): void =
  if p >= t then ()
  else let
    val w = find_byte(abv, t, p, t, 0)
    val takes = takes_value(abv, t, p, w)
    val () = (if w > p && ch(abv, t, p) <> 45 then
      process_file(kbv, kn, abv, t, p, w, a0, p0, opt.has_repo, opt.repo, opt.has_memo, opt.memo,
        @{by= RealCheck(), seconds= CHECK_SECONDS, output_bytes= CHECK_OUTPUT_BYTES}, opt.list,
        opt.inplace, opt.has_diff, opt.diff, opt.has_shard, opt.shard_index, opt.shard_count)
      else ())
  in
    if w >= t then ()
    else if ~takes then files_walk(kbv, kn, abv, t, w + 1, a0, p0, opt)
    else let
      val v = find_byte(abv, t, w + 1, t, 0)
    in if v >= t then () else files_walk(kbv, kn, abv, t, v + 1, a0, p0, opt) end
  end

fn mutate_usage (): void = let
  val () = prerr! ("usage: bats mutate [--list] [--inplace] [--known <file>] [--only <lemma>]... [--diff <base>] [--shard <i>/<n>] [--memo <dir>] [--repository <dir>] <module.bats>...\n")
in set_exit_code(2) end

(* The modules checked (or listed) with the known file's text, the summary, the exit status *)
fn mutate_run {lk,la:agz}{ck:pos}{kn:nat | kn <= ck}{t:nat | t <= 65536}{a0,p0:nat | a0 <= t; p0 <= t}
  (kbv: !$A.borrow(byte, lk, ck), kn: int kn, abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, p0: int p0,
   opt: opts(t)): void = let
  val () = files_walk(kbv, kn, abv, t, p0, a0, p0, opt)
  val () = (if opt.list then () else let
      val () = print_int(!g_rejected)
      val () = print! (" mutant(s) rejected, ")
      val () = print_int(!g_accepted)
      val () = print! (" accepted, ")
      val () = print_int(!g_broken)
      val () = print! (" broken, ")
      val () = print_int(!g_harness)
      val () = print! (" controls failed")
      val () = (if !g_stopped > 0 then let
          val () = print! (", ")
          val () = print_int(!g_stopped)
        in print! (" checks stopped") end
        else ())
    in print_newline() end)
in
  if !g_accepted + !g_broken + !g_harness + !g_stopped > 0 then set_exit_code(1) else ()
end

(* The command once its words are read: argv0 ends at a0, the options and modules start at p0 *)
fn mutate_args {la:agz}{t:nat | t <= 65536}{a0,p0:nat | a0 <= t; p0 <= t}
  (abv: !$A.borrow(byte, la, 65536), t: int t, a0: int a0, p0: int p0): void = let
  val none = @{list= false, inplace= false, has_known= false, known= @(0, 0), has_repo= false, repo= @(0, 0), files= 0, bad= false,
    has_diff= false, diff= @(0, 0), has_shard= false, shard_index= 1, shard_count= 1, has_memo= false, memo= @(0, 0)}: opts(t)
  val opt = opts_scan(abv, t, p0, none)
in
  if opt.bad || opt.files = 0 then mutate_usage()
  else if ~opt.has_known then let
    val ka = $A.alloc<byte>(1)
    val @(kfz, kbv) = $A.freeze<byte>(ka)
    val () = mutate_run(kbv, 0, abv, t, a0, p0, opt)
    val () = $A.drop<byte>(kfz, kbv)
  in $A.free<byte>($A.thaw<byte>(kfz)) end
  else let
    val @(ka, kb) = opt.known
    val @(pa, pn) = arg_path(abv, t, ka, kb)
    val @(fz, pbv) = $A.freeze<byte>(pa)
    val whole = read_whole_m(pbv, pn)
    val () = $A.drop<byte>(fz, pbv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ whole of
    | ~whole_err(_) => let
        val () = prerr! ("error: bats mutate: the known file ")
        val () = print_err_span(abv, t, ka, kb)
        val () = prerr! (" could not be read\n")
      in set_exit_code(2) end
    | ~whole_ok(ar, piece, _, n) => let
        val @(kfz, kbv) = $A.freeze<byte>(piece)
        val () = mutate_run(kbv, n, abv, t, a0, p0, opt)
        val () = $A.drop<byte>(kfz, kbv)
      in whole_free(ar, $A.thaw<byte>(kfz)) end
  end
end

(* Runs `bats mutate` when it is the command given (keyword: mutate) *)


implement mutate_main () = let
  val buf = $A.alloc<byte>(65536)
  val read = $E.args_read(buf, 65536)
  val @(fz, abv) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(t) => let
        val a0 = find_byte(abv, t, 0, t, 0)
      in
        if a0 >= t then false
        else let
          val w = find_byte(abv, t, a0 + 1, t, 0)
        in
          if ~span_is(abv, t, a0 + 1, w, "mutate") then false
          else if t >= 65536 then let
            val () = prerr! ("error: bats mutate: the command line is longer than 65535 bytes\n")
          in let val () = set_exit_code(2) in true end end
          else if w >= t then let val () = mutate_usage() in true end
          else let val () = mutate_args(abv, t, a0, w + 1) in true end
        end
      end): bool
  val () = $A.drop<byte>(fz, abv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end

(* ---- The fixtures of bats test (keyword: mutate tests) ---- *)

(* The names of lms, each on a line of out (keyword: mutate tests) *)
fun lemma_names {l:agz}{c:pos}{k:nat | k <= c}{n:nat} .<n>.
  (s: !$A.borrow(byte, l, c), k: int k, lms: !lemmalist(k, n), out: !$B.builder_v >> $B.builder_v): void =
  case+ lms of
  | lnil() => ()
  | @lcons(lm, _, _, rest) => let
      val @(a, b) = lm.name
      val () = put_listed(s, k, a, b, out)
      val () = lemma_names(s, k, rest, out)
      prval () = fold@(lms)
    in () end

(* Whether a run takes the lemmas expected names, by diff and shard (keyword: mutate tests) *)



implement mutate_selection_fixture (module, diff, has_shard, index, count, expected) = let
  val @(oa, n) = $B.into_arr(builder_of(module))
  val @(ofz, obv) = $A.freeze<byte>(oa)
  val sa = $A.alloc<byte>(n + 1)
  val () = strip_from(obv, sa, n, 0, 0)
  val @(sfz, sbv) = $A.freeze<byte>(sa)
  val ds = decls_reverse(decls_walk(sbv, n, 0, 0, decls_nil()), decls_nil())
  val ab = $A.alloc<byte>(65536)
  val @(afz, abv) = $A.freeze<byte>(ab)
  val @(da, dn) = $B.into_arr(builder_of(diff))
  val @(dfz, dbv) = $A.freeze<byte>(da)
  val @(fa, fn0) = $B.into_arr(builder_of(diff))
  val @(ffz, fbv) = $A.freeze<byte>(fa)
  val lms = lemmas_selected(obv, sbv, n, ds, abv, 0, 0, dn > 0, dbv, dn, fbv, fn0, has_shard, index, count)
  val () = $A.drop<byte>(ffz, fbv)
  val () = $A.free<byte>($A.thaw<byte>(ffz))
  var names : $B.builder_v = $B.create()
  val () = lemma_names(sbv, n, lms, names)
  val () = lemmalist_free(lms)
  val @(na, nn) = own(names)
  val @(ea, en) = own(builder_of(expected))
  val same = arr_same(na, nn, ea, en)
  val () = $A.free<byte>(na)
  val () = $A.free<byte>(ea)
  val () = $A.drop<byte>(dfz, dbv)
  val () = $A.free<byte>($A.thaw<byte>(dfz))
  val () = $A.drop<byte>(afz, abv)
  val () = $A.free<byte>($A.thaw<byte>(afz))
  val () = $A.drop<byte>(sfz, sbv)
  val () = $A.free<byte>($A.thaw<byte>(sfz))
  val () = $A.drop<byte>(ofz, obv)
  val () = $A.free<byte>($A.thaw<byte>(ofz))
in same end

(* x[i, min(t, n)) copied to the same places of y (keyword: mutate tests) *)
fun bytes_copy {l1,l2:agz}{c1:pos}{n:nat | n <= c1}{t:nat | t <= 65536}{i:nat} .<max(t - i, 0)>.
  (x: !$A.arr(byte, l1, c1), n: int n, i: int i, t: int t, y: !$A.arr(byte, l2, 65536)): void =
  if i >= t then ()
  else if i >= n then ()
  else let
    val () = $A.set<byte>(y, i, $A.get<byte>(x, i))
  in bytes_copy(x, n, i + 1, t, y) end

(* Stand-in runs in the second of two checks through one memo, else ~1 (keyword: mutate tests) *)


implement mutate_memo_fixture (memo) = let
  var b : $B.builder_v = builder_of("stand-in")
  val () = put_char_v(b, 0)
  val () = bput_v(b, "src/mutate.bats")
  val () = put_char_v(b, 0)
  val () = bput_v(b, memo)
  val @(xa, xn) = own(b)
  val ab = $A.alloc<byte>(65536)
  val t = (if xn <= 4200 then xn else 0): [x:nat | x <= 4200] int x
  val () = bytes_copy(xa, xn, 0, t, ab)
  val () = $A.free<byte>(xa)
  val @(afz, abv) = $A.freeze<byte>(ab)
  val runs = (if t < 25 then ~1
    else let
      val memo_span = @(25, t)
      var key : $B.builder_v = $B.create()
      val stamped = memo_key(abv, t, 8, 9, 24, false, @(0, 0), key)
      val @(ka, kn) = own(key)
      val @(kfz, kbv) = $A.freeze<byte>(ka)
      val () = path_remove(entry_path(abv, t, memo_span, kbv, kn, ".res"))
      val () = $A.drop<byte>(kfz, kbv)
      val () = $A.free<byte>($A.thaw<byte>(kfz))
      val () = !g_stand_in_runs := 0
      val stand_in = @{by= StandInCheck(), seconds= 0, output_bytes= 0}: runner
      val first = answered_check(stand_in, abv, t, 8, 9, 24, false, @(0, 0), true, memo_span)
      val before = !g_stand_in_runs
      val second = answered_check(stand_in, abv, t, 8, 9, 24, false, @(0, 0), true, memo_span)
      val () = log_remove()
      fn failed (e: check_outcome): bool =
        case+ e of
        | ~CheckEnded(c) => c = 1
        | ~CheckPastTime(_) => false
        | ~CheckPastOutput(_) => false
        | ~CheckNotStarted() => false
        | ~CheckLost() => false
      val first_failed = failed(first)
      val second_failed = failed(second)
    in
      if ~stamped then ~1
      else if ~first_failed || ~second_failed || before <> 1 then ~1
      else !g_stand_in_runs - before
    end): int
  val () = $A.drop<byte>(afz, abv)
  val () = $A.free<byte>($A.thaw<byte>(afz))
in runs end

(* What a module checked by a stand-in for bats gave: checks stopped, whether the memo kept an answer, whether
   the module is back as it was (keyword: check bound) *)


(* text written to the file at the path name, made with mode (keyword: check bound) *)
fn plant {sn:nat} (name: string sn, text: $B.builder_v, mode: int): void = let
  val @(pa, pn) = nul_path(builder_of(name))
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val () = (case+ file_open_m(pbv, pn, $F.WriteOnly(), $F.CreateOrTruncate(), mode) of
    | ~$R.ok(fd) => $R.discard<int><$F.io_error>($F.file_close(fd))
    | ~$R.err(_) => ())
  val () = (case+ write_settled(pbv, pn, write_file_from_builder_m(pbv, pn, text)) of
    | ~Settled() => ()
    | ~Failed() => ())
  val () = $A.drop<byte>(fz, pbv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* Whether the file at the path name holds text and no more (keyword: check bound) *)
fn holds {sn,tn:nat} (name: string sn, text: string tn): bool =
  case+ read_path(builder_of(name)) of
  | ~whole_err(_) => false
  | ~whole_ok(ar, p, _, n) => let
      val @(fz, bv) = $A.freeze<byte>(p)
      val same = span_is(bv, n, 0, n, text)
      val () = $A.drop<byte>(fz, bv)
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in same end

(* One module (a lemma, and a recursive public one) checked with --inplace by `sh` running script in place of
   bats, under the bounds and with an empty memo (keyword: check bound) *)


implement mutate_bound_fixture (script, seconds, output_bytes) = let
  val module = "#pub prfun below_double {n:nat} (): [n <= 2 * n] void\n\nprimplement below_double {n} () = sif n > 0 then below_double{n - 1}() else ()\n\nprfn successor_above {n:nat} (): [n < n + 1] void = ()\n"
  val () = path_remove_by("-rf", builder_of("build/mutate-bound"))
  val () = make_dir(builder_of("build/mutate-bound"))
  var text : $B.builder_v = builder_of("#!/bin/sh\n")
  val () = bput_v(text, script)
  val () = put_char_v(text, 10)
  val () = plant("build/mutate-bound/bats", text, 493)
  val () = plant("build/mutate-bound/module.bats", builder_of(module), 420)
  var words : $B.builder_v = builder_of("build/mutate-bound/bats")
  val () = put_char_v(words, 0)
  val () = bput_v(words, "build/mutate-bound/module.bats")
  val () = put_char_v(words, 0)
  val () = bput_v(words, "build/mutate-bound/memo")
  val @(xa, xn) = own(words)
  val [t:int] t = (if xn <= 4200 then xn else 0): [x:nat | x <= 4200] int x
  val ab = $A.alloc<byte>(65536)
  val () = bytes_copy(xa, xn, 0, t, ab)
  val () = $A.free<byte>(xa)
  val @(afz, abv) = $A.freeze<byte>(ab)
  val a0 = find_byte(abv, t, 0, t, 0)
  val fa = (if a0 < t then a0 + 1 else t): [x:nat | x <= t] int x
  val fb = find_byte(abv, t, fa, t, 0)
  val ma = (if fb < t then fb + 1 else t): [x:nat | x <= t] int x
  val ka = $A.alloc<byte>(1)
  val @(kfz, kbv) = $A.freeze<byte>(ka)
  val before = !g_stopped
  val () = process_file(kbv, 0, abv, t, fa, fb, a0, t, false, @(0, 0), true, @(ma, t), @{by= RealCheck(), seconds= seconds, output_bytes= output_bytes},
    false, true, false, @(0, 0), false, 1, 1)
  val () = $A.drop<byte>(kfz, kbv)
  val () = $A.free<byte>($A.thaw<byte>(kfz))
  val () = $A.drop<byte>(afz, abv)
  val () = $A.free<byte>($A.thaw<byte>(afz))
  val @(da, dn) = nul_path(builder_of("build/mutate-bound/memo/mutate"))
  val @(dfz, dbv) = $A.freeze<byte>(da)
  val kept = file_exists_m(dbv, dn)
  val () = $A.drop<byte>(dfz, dbv)
  val () = $A.free<byte>($A.thaw<byte>(dfz))
in @{stopped= !g_stopped - before, kept= kept, back= holds("build/mutate-bound/module.bats", module)} end

(* Whether the line of a check past its bound, its log being text, is expected (keyword: check bound) *)


implement mutate_verdict_fixture (flood, bound, text, expected) = let
  val () = plant(".bats-mutate.log", builder_of(text), 420)
  val ab = $A.alloc<byte>(65536)
  val @(xa, xn) = own(builder_of("src/x.bats"))
  val t = (if xn <= 4200 then xn else 0): [x:nat | x <= 4200] int x
  val () = bytes_copy(xa, xn, 0, t, ab)
  val () = $A.free<byte>(xa)
  val @(afz, abv) = $A.freeze<byte>(ab)
  val line = (if flood then flood_line(abv, t, 0, t, bound) else timeout_line(abv, t, 0, t, bound)): $B.builder_v
  val () = $A.drop<byte>(afz, abv)
  val () = $A.free<byte>($A.thaw<byte>(afz))
  val () = log_remove()
  val @(la, ln) = own(line)
  val @(ea, en) = own(builder_of(expected))
  val same = arr_same(la, ln, ea, en)
  val () = $A.free<byte>(la)
  val () = $A.free<byte>(ea)
in same end
