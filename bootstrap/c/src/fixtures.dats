staload "./fixtures.sats" staload _ = "./bats_instances/fixtures.dats"
staload BATS_SELF = "./fixtures.sats"
staload "arith/src/lib.dats" staload _ = "arith/src/bats_instances/lib.dats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "file/src/lib.dats" staload _ = "file/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
staload "sha256/src/lib.dats" staload _ = "sha256/src/bats_instances/lib.dats"
(* fixtures -- bats fixtures <dir> [--only <member>]... [--bless] [--cold] [--work <dir>]
   [--memo <dir>] [--prune] [--repository <dir>] (bats-lang/bats#267, item 4: quire's static-test
   runner, tests/static/run.sh and expect.py, folded into bats).

   <dir> holds fixtures, each a directory

     <dir>/accept/<name>/  file, before, snippet.bats
     <dir>/reject/<name>/  file, before, snippet.bats, expect

   A fixture is not a package of its own, because what it tests is private
   to a module: its snippet is put into a copy of the project (the current
   directory), in the module `file` names (a path from the project's
   root), followed by one blank line, before the first line of that module
   that is exactly `before`. An accept fixture must then pass `bats check`;
   a reject fixture must fail it, and exactly as its `expect` says:

     function <the snippet's declaration the error is in>
     line <the line of snippet.bats patsopt reports it at>
     <patsopt's error as it says it: its message after "error(N): " and the
      lines it adds to it>

   patsopt's errors must all be in the module `file`, at that line of the
   snippet, inside that function, and their text, line for line, that text;
   nothing else may fail. A substring that another error could also hold is
   not enough. Only patsopt's variable numbers, which change with anything
   before the snippet, are compared as "_": the number of S2EVar(N->, of
   S2EVar(N), $N( and of S2Evar(name(N)) and S2Eexi(name(N). An expect that is not "function <name>",
   "line <n>", then the error is an error of the fixture, never a pass.

   A fixture may instead be a package (bats-lang/bats#543, keyword: package
   fixture), as the library packages' tests/static/run.sh have them:

     <dir>/accept/<name>/  bats.toml, src/bin/<bin>.bats
     <dir>/reject/<name>/  bats.toml, src/bin/<bin>.bats, expect

   with no snippet.bats. The project's bats.toml and src/ are recorded in a
   git of their own and uploaded (bats upload) to a copy of --repository
   (else BATS_REPOSITORY), in place of the package's archives, once a run;
   the fixture is copied, locked against it (bats lock --dev) and built
   (bats build --only debug --only native). Its expect says the same as a
   snippet's, the line being the bin's, but the variable numbers are written
   as the packages' expect.py writes them: "$_" for every $N, $N$M and
   $N(M), and S2Evar(name(_)), S2Eexi(name(_), S2EVar(_-> and S2EVar(_).

   The project is copied to <work>/app (everything but build, dist, .git,
   node_modules and test-results; bats_modules is copied), checked whole
   first (the fixtures mean nothing if it does not check), and its build/
   kept in <work>/build-checked, put back after each fixture, so each
   starts from the project as the check left it and only its module is
   checked again. With --work the directory is kept (and the app's build/
   in it is reused by the next run, for a CI to restore); else a temporary
   one is made and removed. Fixtures run one after another, each one line
   as run.sh printed it:

     ok   accept/<name> (N s)
     FAIL reject/<name>: rejected, but not as its expect says: <why>

   --only <member> (repeatable; accept/<name> or reject/<name>) runs only
   those. The exit status is 1 when anything failed, 2 for a usage error.

   --bless (fixtures bless) writes each reject's expect from the error
   patsopt gave instead of judging it, and refuses what has no error to
   write; the new expects are read in the PR diff.

   The memo (below, "the memo") keeps the result of a fixture's check, so a
   second run does not run patsopt on what it already said; --cold reads
   no memo and audits it, --prune removes what a run did not use. *)

#include "share/atspre_staload.hats"

staload AR = "arith/src/lib.sats"
staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload F = "file/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"
staload SHA = "sha256/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "cache.sats" staload _ = "bats_instances/cache.dats"
staload "lock.sats" staload _ = "bats_instances/lock.dats"
staload "recursion.sats" staload _ = "bats_instances/recursion.dats"

(* An int of any index: what a function takes or answers when its index is
   not needed outside it (the sort-less int the prelude writes int as is not
   an indexed one, which peek, digits_end and the like are given) *)
typedef xi = [i:int] int i

(* ============================================================
   Text: a file read whole, at most 524288 bytes, with its length
   ============================================================ *)

(* The byte of bv[0, len) at p, or 0 outside it *)
fn byte_at {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: xi): int =
  if p < 0 then 0
  else if p >= len then 0
  else peek(bv, p, len)

(* Whether the bytes of s are those of bv at p + i, from i on *)
fun text_has_from {bv_cap:pos} {l:agz}{sl:nat}{i:nat | i <= sl}{len:nat | len <= bv_cap} .<sl - i>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: xi, s: string sl, slen: int sl, i: int i): bool =
  if i >= slen then true
  else if byte_at(bv, len, p + i) = char2int0(string_get_at(s, i))
  then text_has_from(bv, len, p, s, slen, i + 1)
  else false

(* Whether bv holds the text s at p *)
fn text_has {bv_cap:pos} {l:agz}{sl:nat}{len:nat | len <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: xi, s: string sl): bool =
  text_has_from(bv, len, p, s, g1u2i(string1_length(s)), 0)

(* p after the text s when bv holds it at p, else ~1 (a p below 0 stays ~1):
   the text is within bv[0, len), which is checked, so what is answered
   is a position of it *)
fn step_text {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{sl:nat}{p:int}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, s: string sl): [r:int | r < 0 || (0 <= p && p <= r && r <= len)] int r =
  if p < 0 then ~1
  else if p + g1u2i(string1_length(s)) <= len then
    (if text_has_from(bv, len, p, s, g1u2i(string1_length(s)), 0) then p + g1u2i(string1_length(s)) else ~1)
  else ~1

(* The first position at or after p holding a non-digit *)
fun digits_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else let
    val c = peek(bv, p, len)
  in
    if c >= 48 && c <= 57 then digits_end(bv, len, p + 1) else p
  end

(* p after the digits at p (at least one), else ~1 *)
fn step_digits {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:int}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [r:int | r < 0 || (0 <= p && p < r && r <= len)] int r =
  if p < 0 then ~1
  else if p >= len then ~1
  else let
    val e = digits_end(bv, len, p)
  in if e > p then e else ~1 end

(* The value of the digits of bv[p, q), at most 10^9 *)
fun digits_value {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p,q:nat | p <= q; q <= len} .<q - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, q: int q, acc: int): int =
  if p >= q then acc
  else if acc > 100000000 then 1000000000
  else digits_value(bv, len, p + 1, q, acc * 10 + (peek(bv, p, len) - 48))

(* The end of the line that starts at p: the first '\n' (or '\r' too when
   crlf, as Python's splitlines breaks a log), else len *)
fun line_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, crlf: bool): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else let
    val c = peek(bv, p, len)
  in
    if c = 10 then p
    else if crlf && c = 13 then p
    else line_end(bv, len, p + 1, crlf)
  end

(* Where the next line starts, given the line ended at e < len: after the
   terminator, which is "\r\n" as one when crlf *)
fn next_line {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{e:nat | e < len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, e: int e, crlf: bool): [r:nat | e < r; r <= len] int r =
  if e + 1 < len then
    (if crlf && peek(bv, e, len) = 13 && peek(bv, e + 1, len) = 10 then e + 2 else e + 1)
  else e + 1

(* Whitespace as Python's str.strip takes it (ASCII) *)
fn is_space (c: int): bool = c = 32 || (c >= 9 && c <= 13) || (c >= 28 && c <= 31)

(* The first position at or after p, below b, that is not whitespace *)
fun skip_space {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else if p >= b then p
  else if is_space(peek(bv, p, len)) then skip_space(bv, len, p + 1, b)
  else p

(* b less the whitespace that ends bv[a, b) *)
fun trim_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{a:nat}{b:nat | a <= b; b <= len} .<b>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: int a, b: int b): [r:nat | a <= r; r <= b] int r =
  if b <= a then b
  else if is_space(peek(bv, b - 1, len)) then trim_end(bv, len, a, b - 1)
  else b

(* len less the line feeds that end bv[0, len) *)
fun trim_feeds {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap} .<len>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len): [r:nat | r <= len] int r =
  if len <= 0 then len
  else if peek(bv, len - 1, len) = 10 then trim_feeds(bv, len - 1)
  else len

(* Whether bv[a, ae) and cv[c, ce) are the same bytes *)
fun same_range {bv_cap:pos}{cv_cap:pos} {l:agz}{m:agz}{la:nat}{j:nat | j <= la}{blen:nat | blen <= bv_cap}{clen:nat | clen <= cv_cap} .<la - j>.
  (bv: !$A.borrow(byte, l, bv_cap), blen: int blen, a: xi, cv: !$A.borrow(byte, m, cv_cap), clen: int clen, c: xi, la: int la, j: int j): bool =
  if j >= la then true
  else if byte_at(bv, blen, a + j) = byte_at(cv, clen, c + j) then same_range(bv, blen, a, cv, clen, c, la, j + 1)
  else false

(* The bytes b holds *)
fn bytes_in (b: !$B.builder_v >> $B.builder_v): [n:nat] int n = $B.length(b)

(* bv[a, b) appended to out *)
fun put_range {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi, out: !$B.builder_v >> $B.builder_v): void =
  if p >= len then ()
  else if p >= b then ()
  else let
    val () = put_char_v(out, peek(bv, p, len))
  in put_range(bv, len, p + 1, b, out) end

(* The first position at or after p of a[0, len) that is not whitespace *)
fun lead_blank {a_cap:pos} {l:agz}{len:nat | len <= a_cap}{p:nat | p <= len} .<len - p>.
  (a: !$A.arr(byte, l, a_cap), len: int len, p: int p): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else if is_space(byte2int0($A.get<byte>(a, p))) then lead_blank(a, len, p + 1)
  else p

(* b less the whitespace that ends a[lo, b) *)
fun trail_blank {a_cap:pos} {l:agz}{len:nat | len <= a_cap}{lo:nat}{b:nat | lo <= b; b <= len} .<b>.
  (a: !$A.arr(byte, l, a_cap), len: int len, lo: int lo, b: int b): [r:nat | lo <= r; r <= b] int r =
  if b <= lo then b
  else if is_space(byte2int0($A.get<byte>(a, b - 1))) then trail_blank(a, len, lo, b - 1)
  else b

(* a[from, from + n) moved down to a[0, n) *)
fun shift_down {a_cap:pos} {l:agz}{from:nat}{n:nat | from + n <= a_cap}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, a_cap), from: int from, n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(a, i, $A.get<byte>(a, from + i))
  in shift_down(a, from, n, i + 1) end

(* The file at the path in path[0, plen) as an array of its n bytes and one more, and whether it could be read (else an empty text) *)
fn read_text {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288} (path: !$A.borrow(byte, lp, np), plen: int pm)
  : [l:agz][m:pos][n:nat | n < m; n <= 524288] @($A.arr(byte, l, m), int n, bool) = let
  fun copy_text {ls:agz}{ld:agz}{m:pos}{dm:pos}{n:nat | n < m; n < dm}{i:nat | i <= n} .<n - i>.
    (src: !$A.borrow(byte, ls, m), dst: !$A.arr(byte, ld, dm), n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = $A.set<byte>(dst, i, $A.read<byte>(src, i))
    in copy_text(src, dst, n, i + 1) end
in
  case+ read_whole_m(path, plen) of
  | ~whole_err(_) => let
      val empty = $A.alloc<byte>(1)
    in @(empty, 0, false) end
  | ~whole_ok(ar, piece, m, n) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val text = (if n <= 524288 then let
          val dst = $A.alloc<byte>(n + 1)
          val () = copy_text(bv, dst, n, 0)
        in @(dst, n, true) end
        else let
          val empty = $A.alloc<byte>(1)
        in @(empty, 0, false) end): [l:agz][m:pos][n:nat | n < m; n <= 524288] @($A.arr(byte, l, m), int n, bool)
      val () = $A.drop<byte>(fz, bv)
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in text end
end

(* The file whose NUL-terminated path is in b, read as read_text does *)
fn read_file_text (b: $B.builder_v)
  : [l:agz][m:pos][n:nat | n < m; n <= 524288] @($A.arr(byte, l, m), int n, bool) = let
  val @(a, k) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = read_text(bv, k)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* ============================================================
   What patsopt printed: its errors
   ============================================================ *)

(* Whether the line bv[a, b) starts with a line that ends an error's added
   lines: patsopt's summary, its exit, and bats's own lines *)
fn ends_error {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: xi): bool =
  text_has(bv, len, a, "typechecking has failed") || text_has(bv, len, a, "exit(ATS)")
  || text_has(bv, len, a, "patsopt(") || text_has(bv, len, a, "error:")
  || text_has(bv, len, a, "warning:") || text_has(bv, len, a, "built ")
  || text_has(bv, len, a, "check ")

(* Whether bv[a, b) holds only whitespace *)
fn is_blank {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{a:nat | a <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: int a, b: xi): bool =
  skip_space(bv, len, a, b) >= b

(* The first position at or after p, below b, of a space (the end of the
   first word of a line) *)
fun word_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else if p >= b then p
  else if peek(bv, p, len) = 32 then p
  else word_end(bv, len, p + 1, b)

(* A patsopt error's first line,

     <path>.bats: N(line=L, offs=N) -- N(line=N, offs=N): error(N): <message>

   at bv[a, b): whether it is one, where the path ends (before the colon),
   L, and where the message starts *)
fn header_parse {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{a:nat | a <= len}{b:nat | b <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: int a, b: int b):
  @(bool, [pe:int | a <= pe; pe <= len] int pe, int, [m:int | a <= m; m <= len] int m) = let
  val w = word_end(bv, len, a, b)
in
  if w - a >= 7 then
    (if w < b then
      (if peek(bv, w - 1, len) = 58 && text_has(bv, len, w - 6, ".bats") && peek(bv, w, len) = 32 then
let
 val p2 = step_digits(bv, len, w + 1)
in if p2 >= 0 then let
 val p3 = step_text(bv, len, p2, "(line=")
in if p3 >= 0 then let
 val p4 = step_digits(bv, len, p3)
in if p4 >= 0 then let
val lineno = digits_value(bv, len, p3, p4, 0)
 val p5 = step_text(bv, len, p4, ", offs=")
in if p5 >= 0 then let
 val p6 = step_digits(bv, len, p5)
in if p6 >= 0 then let
 val p7 = step_text(bv, len, p6, ") -- ")
in if p7 >= 0 then let
 val p8 = step_digits(bv, len, p7)
in if p8 >= 0 then let
 val p9 = step_text(bv, len, p8, "(line=")
in if p9 >= 0 then let
 val p10 = step_digits(bv, len, p9)
in if p10 >= 0 then let
 val p11 = step_text(bv, len, p10, ", offs=")
in if p11 >= 0 then let
 val p12 = step_digits(bv, len, p11)
in if p12 >= 0 then let
 val p13 = step_text(bv, len, p12, "): error(")
in if p13 >= 0 then let
 val p14 = step_digits(bv, len, p13)
in if p14 >= 0 then let
 val p15 = step_text(bv, len, p14, "): ")
in if p15 >= 0 then (if p15 <= b then @(true, w - 1, lineno, p15) else @(false, a, 0, a)) else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end else @(false, a, 0, a) end
      else @(false, a, 0, a))
    else @(false, a, 0, a))
  else @(false, a, 0, a)
end

(* Whether the byte c is a digit *)
fn is_digit_byte (c: int): bool = c >= 48 && c <= 57

(* A name's end: letters, digits and '_', and a '$' followed by a digit (a
   variable's copy: message$15920$15923), from p; fixtures *)
fun ident_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else let
    val c = peek(bv, p, len)
  in
    if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c = 95
    then ident_end(bv, len, p + 1)
    else if c = 36 then
      (if p + 1 < len then
        (if is_digit_byte(peek(bv, p + 1, len)) then ident_end(bv, len, p + 2) else p)
      else p)
    else p
  end

(* bv[p, e) appended to out with the digits after each '$' as "_" (fixtures) *)
fun put_name {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, e: xi, out: !$B.builder_v >> $B.builder_v): void =
  if p >= len then ()
  else if p >= e then ()
  else let
    val c = peek(bv, p, len)
  in
    if c = 36 then let
      val () = bput_v(out, "$_")
    in put_name(bv, len, digits_end(bv, len, p + 1), e, out) end
    else let
      val () = put_char_v(out, c)
    in put_name(bv, len, p + 1, e, out) end
  end

(* Whether a binder's name may start with the byte c *)
fn name_start (c: int): bool = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* The end of an existential's binders at p, <name>(<n>) and, after ", ",
   the next, ~1 when p holds no binder (fixtures) *)
fun binder_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [r:int | r < 0 || (p < r && r <= len)] int r =
  if p >= len then ~1
  else if ~(name_start(peek(bv, p, len))) then ~1
  else let
    val e = ident_end(bv, len, p)
    val r = step_text(bv, len, step_digits(bv, len, step_text(bv, len, e, "(")), ")")
  in
    if r < 0 then ~1
    else if r > p then
      (if r + 2 <= len then
        (if text_has(bv, len, r, ", ") then
          (let val r2 = binder_end(bv, len, r + 2) in if r2 >= 0 then r2 else r end)
        else r)
      else r)
    else ~1
  end

(* The binders at p appended to out, their numbers and the digits after
   each '$' as "_" (fixtures; the shape binder_end checked) *)
fun put_binders {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, out: !$B.builder_v >> $B.builder_v): void = let
  val e = ident_end(bv, len, p)
  val () = put_name(bv, len, p, e, out)
  val () = bput_v(out, "(_)")
  val r = step_text(bv, len, step_digits(bv, len, step_text(bv, len, e, "(")), ")")
in
  if r >= 0 then
    (if r + 2 <= len then
      (if r > p then
        (if text_has(bv, len, r, ", ") then
          (if binder_end(bv, len, r + 2) >= 0 then let
            val () = bput_v(out, ", ")
          in put_binders(bv, len, r + 2, out) end else ())
        else ())
      else ())
    else ())
  else ()
end

(* Where a variable number at p ends, to be compared as "_": patsopt
   numbers its variables as it goes, so a change anywhere before the
   snippet renumbers them, and those numbers, only, are:

     S2EVar(<n>->           a unification variable (kind 1)
     S2EVar(<n>)            one not yet solved, with no arrow (kind 5)
     $<n>(                  a dynamic variable: handed$6116(-1) (kind 2)
     S2Evar(<name>(<n>))    a static variable (kind 3)
     S2Eexi(<name>(<n>), <name>(<n>)
                            the static variables an existential binds, each
                            of the list (kind 4): S2Eexi(n(8480), m(8481); ...

   a name may hold copies, message$15920$15923: those digits are numbers too

   the end of the match, ~1 when there is none *)
fn variable_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [q:int | q < 0 || (p < q && q <= len)] int q = let
  val raw = (if p >= len then ~1
    else if text_has(bv, len, p, "S2EVar(") then let
      val d = step_digits(bv, len, p + 7)
      val arrow = step_text(bv, len, d, "->")
    in
      (* fixtures: S2EVar(<n>->...) is solved, S2EVar(<n>) is not yet: the bare number ends at its digits *)
      if arrow >= 0 then arrow else (if byte_at(bv, len, d) = 41 then d else ~1)
    end
    else if peek(bv, p, len) = 36 then step_text(bv, len, step_digits(bv, len, p + 1), "(")
    else if text_has(bv, len, p, "S2Evar(") then let
      val s = p + 7
      val c = byte_at(bv, len, s)
      val named = ((c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95): bool
    in
      if named then
        (if s < len then step_text(bv, len, step_digits(bv, len, step_text(bv, len, ident_end(bv, len, s), "(")), "))") else ~1)
      else ~1
    end
    else if text_has(bv, len, p, "S2Eexi(") then
      (if p + 7 <= len then binder_end(bv, len, p + 7) else ~1)
    else ~1): xi
in
  if raw > p then (if raw <= len then raw else ~1) else ~1
end

(* The kind of the variable number at p (variable_end gave its end) *)
fn variable_kind {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: xi): int =
  if text_has(bv, len, p, "S2EVar(") then (if step_text(bv, len, step_digits(bv, len, p + 7), "->") >= 0 then 1 else 5)
  else if byte_at(bv, len, p) = 36 then 2
  else if text_has(bv, len, p, "S2Eexi(") then 4
  else 3

(* What stands for the variable number of the given kind at p *)
fn put_normal {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, kind: int, out: !$B.builder_v >> $B.builder_v): void =
  if kind = 1 then bput_v(out, "S2EVar(_->")
  else if kind = 5 then bput_v(out, "S2EVar(_")
  else if kind = 2 then bput_v(out, "$_(")
  else if kind = 4 then let
    val () = bput_v(out, "S2Eexi(")
    val s = p + 7
  in if s <= len then put_binders(bv, len, s, out) else () end
  else let
    val () = bput_v(out, "S2Evar(")
    val s = p + 7
    val () = (if s <= len then put_name(bv, len, s, ident_end(bv, len, s), out) else ())
  in bput_v(out, "(_))") end

(* bv[a, b) appended to out with its variable numbers as "_" *)
fun put_unnumbered {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi, out: !$B.builder_v >> $B.builder_v): void =
  if p >= len then ()
  else if p >= b then ()
  else let
    val q = variable_end(bv, len, p)
    val kind = variable_kind(bv, len, p)
  in
    if q > p then
      (if q <= b then
        (if q <= len then let
          val () = put_normal(bv, len, p, kind, out)
        in put_unnumbered(bv, len, q, b, out) end
        else let
          val () = put_char_v(out, peek(bv, p, len))
        in put_unnumbered(bv, len, p + 1, b, out) end)
      else let
        val () = put_char_v(out, peek(bv, p, len))
      in put_unnumbered(bv, len, p + 1, b, out) end)
    else let
      val () = put_char_v(out, peek(bv, p, len))
    in put_unnumbered(bv, len, p + 1, b, out) end
  end

(* The variable numbers of a package fixture's log (package fixture numbers): the
   rules of the packages' tests/static/expect.py, which their expects are
   written with, applied in one pass (no rule's text is in another's):

     S2EVar(<n>->  S2EVar(<n>)          S2EVar(_->  S2EVar(_)
     $<n>($<n>)* and an optional (<-n>)   $_   (l3$9992$9994(16461), x$4738(-1))
     S2Evar(<name>(<n>))                  S2Evar(<name>(_))
     S2Eexi(<name>(<n>)                   S2Eexi(<name>(_)

   where a name is a letter or '_' and then letters, digits and '_' *)

(* The end of a name's letters, digits and '_' from p, with no '$' *)
fun plain_name_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else let
    val c = peek(bv, p, len)
  in
    if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c = 95
    then plain_name_end(bv, len, p + 1) else p
  end

(* The end of the run "$<n>", then any number of "$<n>", at p; p when p holds none *)
fun dollar_run {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [r:nat | p <= r; r <= len] int r =
  if p + 1 < len then
    (if peek(bv, p, len) = 36 && is_digit_byte(peek(bv, p + 1, len)) then dollar_run(bv, len, digits_end(bv, len, p + 1)) else p)
  else p

(* Where a variable number of the package form at p ends, ~1 when there is none *)
fn package_number_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [q:int | q < 0 || (p < q && q <= len)] int q =
  if p >= len then ~1
  else if text_has(bv, len, p, "S2EVar(") then let
    val d = step_digits(bv, len, p + 7)
    val arrow = step_text(bv, len, d, "->")
  in if arrow >= 0 then arrow else step_text(bv, len, d, ")") end
  else if peek(bv, p, len) = 36 then let
    val [run_end:int] q = dollar_run(bv, len, p)
  in
    if q > p then let
      val o = step_text(bv, len, q, "(")
      val m = (if o >= 0 then (if byte_at(bv, len, o) = 45 then o + 1 else o) else ~1): [m:int | m < 0 || run_end <= m] int m
      val c = step_text(bv, len, step_digits(bv, len, m), ")")
    in if c >= 0 then c else q end
    else ~1
  end
  else if text_has(bv, len, p, "S2Evar(") || text_has(bv, len, p, "S2Eexi(") then
    (if p + 7 <= len then
      (if name_start(byte_at(bv, len, p + 7)) then let
        val d = step_digits(bv, len, step_text(bv, len, plain_name_end(bv, len, p + 7), "("))
      in if text_has(bv, len, p, "S2Evar(") then step_text(bv, len, d, "))") else step_text(bv, len, d, ")") end
      else ~1)
    else ~1)
  else ~1

(* What stands for the variable number of the package form at p *)
fn put_package_number {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, out: !$B.builder_v >> $B.builder_v): void =
  if text_has(bv, len, p, "S2EVar(") then
    (if step_text(bv, len, step_digits(bv, len, p + 7), "->") >= 0 then bput_v(out, "S2EVar(_->") else bput_v(out, "S2EVar(_)"))
  else if byte_at(bv, len, p) = 36 then bput_v(out, "$_")
  else if p + 7 <= len then
    (if text_has(bv, len, p, "S2Evar(") then let
      val () = bput_v(out, "S2Evar(")
      val () = put_range(bv, len, p + 7, plain_name_end(bv, len, p + 7), out)
    in bput_v(out, "(_))") end
    else let
      val () = bput_v(out, "S2Eexi(")
      val () = put_range(bv, len, p + 7, plain_name_end(bv, len, p + 7), out)
    in bput_v(out, "(_)") end)
  else ()

(* bv[a, b) appended to out with its variable numbers as the package form has them *)
fun put_unnumbered_package {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi, out: !$B.builder_v >> $B.builder_v): void =
  if p >= len then ()
  else if p >= b then ()
  else let
    val q = package_number_end(bv, len, p)
  in
    if q > p then
      (if q <= b then let
        val () = put_package_number(bv, len, p, out)
      in put_unnumbered_package(bv, len, q, b, out) end
      else let
        val () = put_char_v(out, peek(bv, p, len))
      in put_unnumbered_package(bv, len, p + 1, b, out) end)
    else let
      val () = put_char_v(out, peek(bv, p, len))
    in put_unnumbered_package(bv, len, p + 1, b, out) end
  end

(* bv[a, b) with its variable numbers as "_", in the form of a package
   fixture's expect (package) or of a snippet's *)
fn put_unnumbered_as {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi, out: !$B.builder_v >> $B.builder_v, package: bool): void =
  if package then put_unnumbered_package(bv, len, p, b, out) else put_unnumbered(bv, len, p, b, out)

(* ============================================================
   The snippet's declarations
   ============================================================ *)

(* Whether bv[a, e) is one of the words a declaration starts with *)
fn is_declaration_word {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: xi, e: xi): bool = let
  fn is {bv_cap:pos} {sl:nat}{len:nat | len <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: xi, e: xi, s: string sl): bool =
    e - a = g1u2i(string1_length(s)) && text_has(bv, len, a, s)
in
  is(bv, len, a, e, "fn") || is(bv, len, a, e, "fun") || is(bv, len, a, e, "fnx")
  || is(bv, len, a, e, "prfn") || is(bv, len, a, e, "prfun") || is(bv, len, a, e, "implement")
  || is(bv, len, a, e, "val") || is(bv, len, a, e, "var") || is(bv, len, a, e, "and")
end

(* The first position at or after p, below b, of a whitespace (Python's \s) *)
fun space_from {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi): [r:nat | p <= r; r <= len] int r =
  if p >= len then p
  else if p >= b then p
  else if is_space(peek(bv, p, len)) then p
  else space_from(bv, len, p + 1, b)

(* After the {...} groups (each with the whitespace after it) at p, below b:
   the position where a name could start *)
fun skip_groups {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi): xi =
  if p >= len then p
  else if p >= b then p
  else if peek(bv, p, len) <> 123 then p
  else let
    (* the first '}' after the '{' *)
    fun close {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{q:nat | q <= len} .<len - q>.
      (bv: !$A.borrow(byte, l, bv_cap), len: int len, q: int q, b: xi): [r:int | r < 0 || (q <= r && r < len)] int r =
      if q >= len then ~1
      else if q >= b then ~1
      else if peek(bv, q, len) = 125 then q
      else close(bv, len, q + 1, b)
    val c = close(bv, len, p + 1, b)
  in
    if c < 0 then p
    else if c + 1 > len then p
    else skip_groups(bv, len, skip_space(bv, len, c + 1, b), b)
  end

(* Where the declaration of the line bv[a, b) starts: the implement after the #pub of a shared implement (keyword:
   share-instance), else a *)
fn declaration_start {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{a:nat | a <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: int a, b: xi): [r:nat | a <= r; r <= len] int r = let
  val pub_end = space_from(bv, len, a, b)
  val word = skip_space(bv, len, pub_end, b)
  val word_end = space_from(bv, len, word, b)
in
  if pub_end - a <> 4 || word_end - word <> 9 then a
  else if text_has(bv, len, a, "#pub") && text_has(bv, len, word, "implement") then word
  else a
end

(* The name the declaration at line bv[a, b) declares as (start, end), if
   it is one: one of the words fn, fun, fnx, prfn, prfun, implement (after
   #pub too), val, var and and, then whitespace, then any number of {...} groups (each
   with the whitespace after it), then a name of letters, digits, '_' and
   '$' that starts with a letter or '_' (expect.py's DECLARATION) *)
fn declared_name {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{a:nat | a <= len}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: int a, b: xi): @(xi, xi) = let
  val a = declaration_start(bv, len, a, b)
  val w = space_from(bv, len, a, b)
in
  if w >= b then @(~1, ~1)
  else if ~is_declaration_word(bv, len, a, w) then @(~1, ~1)
  else let
    val s = skip_groups(bv, len, skip_space(bv, len, w, b), b)
    val c = byte_at(bv, len, s)
    fun name_end {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
      (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, b: xi): [r:nat | p <= r; r <= len] int r =
      if p >= len then p
      else if p >= b then p
      else let
        val d = peek(bv, p, len)
      in
        if (d >= 65 && d <= 90) || (d >= 97 && d <= 122) || (d >= 48 && d <= 57) || d = 95 || d = 36
        then name_end(bv, len, p + 1, b) else p
      end
  in
    if s >= 0 then
      (if s <= len then
        (if s < b then
          (if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95 then @(s, name_end(bv, len, s, b)) else @(~1, ~1))
        else @(~1, ~1))
      else @(~1, ~1))
    else @(~1, ~1)
  end
end

(* The name of the last declaration among the first `upto` lines of the
   snippet bv[0, len) (split at line feeds), as (start, end); (~1, ~1) when
   there is none. k is the number of the line at p. *)
fun enclosing {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, k: int, upto: int, ns: xi, ne: xi): @(xi, xi) =
  if k > upto then @(ns, ne)
  else let
    val e = line_end(bv, len, p, false)
    val @(s, t) = declared_name(bv, len, p, e)
    val ns2 = (if s >= 0 then s else ns): xi
    val ne2 = (if s >= 0 then t else ne): xi
  in
    if e >= len then @(ns2, ne2)
    else enclosing(bv, len, e + 1, k + 1, upto, ns2, ne2)
  end

(* ============================================================
   Whether a reject fixture failed exactly as it says it must
   ============================================================ *)

(* Whether the path bv[a, path_end) ends with "/" and the module mv[0, mlen) *)
fn ends_with_module {bv_cap:pos}{mv_cap:pos} {l:agz}{ls:agz}{len:nat | len <= bv_cap}{mlen:nat | mlen <= mv_cap}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: xi, path_end: xi,
   mv: !$A.borrow(byte, ls, mv_cap), mlen: int mlen): bool =
  if path_end - mlen - 1 >= a then
    (if byte_at(bv, len, path_end - mlen - 1) = 47 then same_range(bv, len, path_end - mlen, mv, mlen, 0, mlen, 0) else false)
  else false

(* Walks the log's lines from p: each patsopt error is checked in turn
   (its module, then its line), and its text, with the lines added to it,
   is appended to raw as written and to norm with the variable numbers
   as "_", a line feed after each line. A problem is appended to problem
   and ends the walk. Returns the number of errors seen. *)
fun walk_log {bv_cap:pos}{mv_cap:pos} {l:agz}{ls:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}{mlen:nat | mlen <= mv_cap} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, in_error: bool, count: int,
   mv: !$A.borrow(byte, ls, mv_cap), mlen: int mlen, first: int, want: int,
   raw: !$B.builder_v >> $B.builder_v, norm: !$B.builder_v >> $B.builder_v,
   problem: !$B.builder_v >> $B.builder_v, package: bool): int = let
  val e = line_end(bv, len, p, true)
  val @(is_header, path_end, lineno, msg) = header_parse(bv, len, p, e)
  (* the path must end with "/" and the module *)
  val in_module = (if is_header then ends_with_module(bv, len, p, path_end, mv, mlen) else false): bool
  val snippet_line = lineno - first + 1
  val continues = (~is_header && in_error && ~ends_error(bv, len, p) && ~is_blank(bv, len, p, e)): bool
  val () = (if is_header then
      (if ~in_module then let
          val () = bput_v(problem, "an error is in ")
          val () = put_range(bv, len, p, path_end, problem)
          val () = bput_v(problem, ", not ")
          val () = put_range(mv, mlen, 0, mlen, problem)
          val () = bput_v(problem, ": ")
        in put_range(bv, len, msg, e, problem) end
      else if snippet_line <> want then let
          val () = bput_v(problem, "an error is at line ")
          val () = put_int_v(problem, snippet_line)
          val () = (if package then bput_v(problem, " of its bin, not ") else bput_v(problem, " of its snippet, not "))
          val () = put_int_v(problem, want)
          val () = bput_v(problem, ": ")
        in put_range(bv, len, msg, e, problem) end
      else let
          val () = put_range(bv, len, msg, e, raw)
          val () = put_char_v(raw, 10)
          val () = put_unnumbered_as(bv, len, msg, e, norm, package)
        in put_char_v(norm, 10) end)
    else if continues then let
      val () = put_range(bv, len, p, e, raw)
      val () = put_char_v(raw, 10)
      val () = put_unnumbered_as(bv, len, p, e, norm, package)
    in put_char_v(norm, 10) end
    else ()): void
  val count2 = (if is_header then count + 1 else count): int
  val still = (if is_header then true else continues): bool
in
  if bytes_in(problem) > 0 then count2
  else if e >= len then count2
  else walk_log(bv, len, next_line(bv, len, e, true), still, count2, mv, mlen, first, want, raw, norm, problem, package)
end

(* What the unmatched constructors of a log say about one named (fixtures among) *)
datatype unmatched_answer = UnmatchedFound | UnmatchedAbsent | UnmatchedNotList

(* patsopt names each unmatched constructor in an error of its own, a line
   "pattern match is nonexhaustive:" and the constructor's line. Whether the
   constructor cv[c, c + la) is the line of one of the errors of nv[p, nlen),
   all of which must be of that form *)
fun unmatched_scan {nv_cap:pos}{cv_cap:pos} {l:agz}{m:agz}{nlen:nat | nlen <= nv_cap}{clen:nat | clen <= cv_cap}{p:nat | p <= nlen}{la:nat} .<nlen - p>.
  (nv: !$A.borrow(byte, l, nv_cap), nlen: int nlen, p: int p,
   cv: !$A.borrow(byte, m, cv_cap), clen: int clen, c: xi, la: int la): unmatched_answer =
  if p >= nlen then UnmatchedAbsent()
  else let
    val q = step_text(nv, nlen, p, "pattern match is nonexhaustive:\n")
  in
    if q < 0 then UnmatchedNotList()
    else let
      val e = line_end(nv, nlen, q, false)
    in
      if e - q = la && same_range(nv, nlen, q, cv, clen, c, la, 0) then UnmatchedFound()
      else if e >= nlen then UnmatchedAbsent()
      else unmatched_scan(nv, nlen, next_line(nv, nlen, e, false), cv, clen, c, la)
    end
  end

(* Whether bv[a, ae) is the text "kw" followed by the rest, and the rest's
   start; ~1 if not *)
fn after_word {bv_cap:pos} {l:agz}{kl:nat}{len:nat | len <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), len: int len, a: xi, kw: string kl): xi =
  if text_has(bv, len, a, kw) then a + g1u2i(string1_length(kw)) else ~1

(* Whether the name sv[ds, de) (the declaration the error is in, if ds is
   not negative) is the function ev[ns, ne) of the expect *)
fn decl_is {sv_cap:pos}{ev_cap:pos} {l1,l2:agz}{slen:nat | slen <= sv_cap}{elen:nat | elen <= ev_cap}
  (sv: !$A.borrow(byte, l1, sv_cap), slen: int slen, ds: xi, de: xi,
   ev: !$A.borrow(byte, l2, ev_cap), elen: int elen, ns: xi, ne: xi): bool =
  if ds >= 0 then
    (if de - ds = ne - ns then
      (if ne >= ns then same_range(sv, slen, ds, ev, elen, ns, ne - ns, 0) else false)
    else false)
  else false

(* The problem with a reject fixture's run, appended to problem (nothing
   when it failed as its expect says). lv is bats check's output; ev, sv
   and mv are the fixture's expect, snippet and module (`file`, trimmed);
   first is the line of the project's module at which the snippet's first
   line is. Each check is made only when none before it found a problem;
   the builders are all consumed on the one path, so none is dropped. *)
fn judge_in {lv_cap:pos}{ev_cap:pos}{sv_cap:pos}{mv_cap:pos} {l1,l2,l3,l4:agz}{elen:nat | elen <= ev_cap}{llen:nat | llen <= lv_cap}{slen:nat | slen <= sv_cap}{mlen:nat | mlen <= mv_cap}
  (lv: !$A.borrow(byte, l1, lv_cap), llen: int llen,
   ev: !$A.borrow(byte, l2, ev_cap), elen: int elen,
   sv: !$A.borrow(byte, l3, sv_cap), slen: int slen,
   mv: !$A.borrow(byte, l4, mv_cap), mlen: int mlen, first: int,
   problem: !$B.builder_v >> $B.builder_v, package: bool): void = let
  (* the expect: line 1 "function <name>", line 2 "line <n>", the rest *)
  val e1 = line_end(ev, elen, 0, false)
  val s1 = e1 + 1
  val e2 = (if e1 < elen then line_end(ev, elen, s1, false) else elen): [r:nat | r <= elen] int r
  val whole_form = (e1 < elen && e2 < elen && text_has(ev, elen, 0, "function ")
    && text_has(ev, elen, s1, "line ")): bool
  val ns = (if 9 <= elen then skip_space(ev, elen, 9, e1) else elen): [r:nat | r <= elen] int r
  val ne = (if ns <= e1 then trim_end(ev, elen, ns, e1) else ns): [r:nat | r <= elen] int r
  val ls = (if whole_form then (if s1 + 5 <= elen then skip_space(ev, elen, s1 + 5, e2) else elen) else 0): [r:nat | r <= elen] int r
  val le = (if whole_form then (if ls <= e2 then trim_end(ev, elen, ls, e2) else ls) else 0): [r:nat | r <= elen] int r
  val ld = (if whole_form then step_digits(ev, elen, ls) else ~1): int
  val numeric = (ld >= ls && ld = le && ld > ls): bool
  val wanted = (if numeric then (if ls <= le then digits_value(ev, elen, ls, le, 0) else 0) else 0): int
  val () = (if ~whole_form || ~numeric then
      bput_v(problem, "its expect is not \"function <name>\", \"line <n>\", then the error")
    else ())
  (* the declaration the error is said to be in *)
  val @(ds, de) = enclosing(sv, slen, 0, 1, wanted, ~1, ~1)
  val same = decl_is(sv, slen, ds, de, ev, elen, ns, ne)
  val () = (if bytes_in(problem) = 0 && ~same then let
      val () = bput_v(problem, "line ")
      val () = put_int_v(problem, wanted)
      val () = (if package then bput_v(problem, " of its bin is not in ") else bput_v(problem, " of its snippet is not in "))
    in put_range(ev, elen, ns, ne, problem) end
    else ())
  (* patsopt's errors: each checked, its text kept *)
  var raw : $B.builder_v = $B.create()
  var norm : $B.builder_v = $B.create()
  val count = (if bytes_in(problem) = 0 then walk_log(lv, llen, 0, false, 0, mv, mlen, first, wanted, raw, norm, problem, package) else 0): int
  val () = (if bytes_in(problem) = 0 && count = 0 then bput_v(problem, "no error of patsopt's") else ())
  (* the expected text from the expect's third line, a line feed after each *)
  var want : $B.builder_v = $B.create()
  val s3 = e2 + 1
  val () = (if s3 <= elen then put_unnumbered_as(ev, elen, s3, elen, want, package) else ())
  val () = put_char_v(want, 10)
  val @(na, nl) = $B.into_arr(norm)
  val @(wa, wl) = $B.into_arr(want)
  val @(ra, rl) = $B.into_arr(raw)
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  val @(fz_w, bv_w) = $A.freeze<byte>(wa)
  val @(fz_r, bv_r) = $A.freeze<byte>(ra)
  val equal = (nl = wl && same_range(bv_n, nl, 0, bv_w, wl, 0, nl, 0)): bool
  (* the expect's rest may be the two lines "pattern match is nonexhaustive:" and
     "among <Constructor>" (fixtures among): the constructor is one of the unmatched ones *)
  val ap = step_text(ev, elen, s3, "pattern match is nonexhaustive:\namong ")
  val cs = (if ap >= 0 then skip_space(ev, elen, ap, elen) else 0): [r:nat | r <= elen] int r
  val ce = (if ap >= 0 then trim_end(ev, elen, cs, elen) else 0): [r:nat | r <= elen] int r
  val among_form = (ap >= 0 && ce > cs): bool
  val answer = (if among_form then (if ce >= cs then unmatched_scan(bv_n, nl, 0, ev, elen, cs, ce - cs) else UnmatchedNotList())
    else UnmatchedNotList()): unmatched_answer
  val () = (if bytes_in(problem) > 0 then ()
    else if among_form then
      (case+ answer of
       | UnmatchedFound() => ()
       | UnmatchedAbsent() => let
           val () = bput_v(problem, "its error does not leave ")
           val () = put_range(ev, elen, cs, ce, problem)
           val () = bput_v(problem, " among the unmatched constructors; patsopt listed:\n")
         in put_range(bv_r, rl, 0, rl, problem) end
       | UnmatchedNotList() => let
           val () = bput_v(problem, "its error is not the one expected:\n")
         in put_range(bv_r, rl, 0, rl, problem) end)
    else if ~equal then let
      val () = bput_v(problem, "its error is not the one expected:\n")
    in put_range(bv_r, rl, 0, rl, problem) end
    else ())
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  val () = $A.drop<byte>(fz_w, bv_w)
  val () = $A.free<byte>($A.thaw<byte>(fz_w))
  val () = $A.drop<byte>(fz_r, bv_r)
  val () = $A.free<byte>($A.thaw<byte>(fz_r))
in end

fn judge {lv_cap:pos}{ev_cap:pos}{sv_cap:pos}{mv_cap:pos} {l1,l2,l3,l4:agz}{llen:nat | llen <= lv_cap}{elen0:nat | elen0 <= ev_cap}{slen:nat | slen <= sv_cap}{mlen:nat | mlen <= mv_cap}
  (lv: !$A.borrow(byte, l1, lv_cap), llen: int llen,
   ev: !$A.borrow(byte, l2, ev_cap), elen0: int elen0,
   sv: !$A.borrow(byte, l3, sv_cap), slen: int slen,
   mv: !$A.borrow(byte, l4, mv_cap), mlen: int mlen, first: int,
   problem: !$B.builder_v >> $B.builder_v, package: bool): void = let
  val elen = trim_feeds(ev, elen0)
in judge_in(lv, llen, ev, elen, sv, slen, mv, mlen, first, problem, package) end

(* ============================================================
   --bless: the expect a reject fixture's observed error gives (fixtures bless)
   ============================================================ *)

(* The line (of the project's module) of the first patsopt error of the log
   from p, ~1 when it has none *)
fun first_error_line {lv_cap:pos} {l:agz}{len:nat | len <= lv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, lv_cap), len: int len, p: int p): int = let
  val e = line_end(bv, len, p, true)
  val @(is_header, path_end, lineno, msg) = header_parse(bv, len, p, e)
in
  if is_header then lineno
  else if e >= len then ~1
  else first_error_line(bv, len, next_line(bv, len, e, true))
end

(* The expect for the log lv[0, llen) of a reject fixture: appended to out,
   "function <the snippet's declaration at the first error's line>", "line
   <n>", then patsopt's errors with their variable numbers as "_" (the form
   the matcher compares; a renumbering of patsopt's changes nothing in the
   diff). The problem is appended to problem, and out is left empty, when the
   log has no patsopt error, an error is not in the module `file` or not at
   the line of the first, or that line is in no declaration. *)
fn bless_in {lv_cap:pos}{sv_cap:pos}{mv_cap:pos} {l1,l3,l4:agz}{llen:nat | llen <= lv_cap}{slen:nat | slen <= sv_cap}{mlen:nat | mlen <= mv_cap}
  (lv: !$A.borrow(byte, l1, lv_cap), llen: int llen,
   sv: !$A.borrow(byte, l3, sv_cap), slen: int slen,
   mv: !$A.borrow(byte, l4, mv_cap), mlen: int mlen, first: int,
   problem: !$B.builder_v >> $B.builder_v, out: !$B.builder_v >> $B.builder_v, package: bool): void = let
  val header_line = first_error_line(lv, llen, 0)
  val want = header_line - first + 1
  var raw : $B.builder_v = $B.create()
  var norm : $B.builder_v = $B.create()
  val count = walk_log(lv, llen, 0, false, 0, mv, mlen, first, want, raw, norm, problem, package)
  val () = (if bytes_in(problem) = 0 && count = 0 then bput_v(problem, "no error of patsopt's") else ())
  val @(ds, de) = enclosing(sv, slen, 0, 1, want, ~1, ~1)
  val named = (ds >= 0 && ds <= slen): bool
  val () = (if bytes_in(problem) = 0 && ~named then let
      val () = bput_v(problem, "line ")
      val () = put_int_v(problem, want)
    in (if package then bput_v(problem, " of its bin is in no declaration") else bput_v(problem, " of its snippet is in no declaration")) end
    else ())
  val @(na, nl) = $B.into_arr(norm)
  val @(ra, rl) = $B.into_arr(raw)
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  val () = (if bytes_in(problem) = 0 then (if ds >= 0 then (if ds <= slen then let
        val () = bput_v(out, "function ")
        val () = put_range(sv, slen, ds, de, out)
        val () = bput_v(out, "\nline ")
        val () = put_int_v(out, want)
        val () = put_char_v(out, 10)
      in put_range(bv_n, nl, 0, nl, out) end else ()) else ()) else ())
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  val () = $A.free<byte>(ra)
in end

(* ============================================================
   Running sh for what only the system does: copying a tree, running
   bats check with its output in a file, and putting a snippet in
   ============================================================ *)

(* sh -c script, with args as $1, $2, ...: sh's exit status, ~1 when it
   could not be run *)
fn run_sh {sn:nat} (script: string sn, args: $L.listv($P.arg_entry)): int = let
  val (nul_x | exec) = $P.path_of_string_proved("sh")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "sh")
  var b2 = $B.create()
  val () = bput_v(b2, "-c")
  var b3 = $B.create()
  val () = bput_v(b3, script)
  var b4 = $B.create()
  val () = bput_v(b4, "sh")
  val rc = run_cmd(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_cons(mk_arg(b4), args)))))
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in rc end

(* ============================================================
   The settings of a run, as NUL-terminated strings in one buffer
   ============================================================ *)

(* Whether a run judges the rejects' expects, writes them (--bless: fixtures bless) or lists the
   fixtures a change reaches (--list-affected or --changed-since: fixtures list-affected) *)
datatype fixtures_mode = FixturesVerify | FixturesBless | FixturesList

typedef settings = @{program= xi, directory= xi, work= xi, repository= xi, memo= xi, cold= int, prune= int, mode= fixtures_mode, since= xi}

(* The string at s of cfg (up to its NUL) appended to out *)
fun put_cfg_from {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap}{s:nat | s <= cfg_len} .<cfg_len - s>.
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, s: int s, out: !$B.builder_v >> $B.builder_v): void =
  if s >= cfg_len then ()
  else let
    val c = peek(cfg, s, cfg_len)
  in
    if c = 0 then () else let val () = put_char_v(out, c) in put_cfg_from(cfg, cfg_len, s + 1, out) end
  end

fn put_cfg {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, s: xi, out: !$B.builder_v >> $B.builder_v): void =
  if s < 0 then ()
  else if s > cfg_len then ()
  else put_cfg_from(cfg, cfg_len, s, out)

(* The string at s of cfg as an argument *)
fn cfg_arg {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, s: xi): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, s, b)
in mk_arg(b) end

(* <directory>/<member>/<leaf> as a builder (no NUL) *)
fn fixture_text {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{sl:nat}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e, leaf: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.directory, b)
  val () = bput_v(b, "/")
  val () = put_range(mv, mv_len, a, e, b)
  val () = bput_v(b, "/")
  val () = bput_v(b, leaf)
in b end

(* The same, NUL-terminated, as a path *)
fn fixture_path {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{sl:nat}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e, leaf: string sl): $B.builder_v = let
  var b = fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, leaf)
  val () = put_char_v(b, 0)
in b end

(* <work>/app/<module>, NUL-terminated, from the module name text *)
fn app_module_path {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{sl:nat}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= mv_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mlen: int mlen, work_leaf: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, b)
  val () = bput_v(b, "/")
  val () = bput_v(b, work_leaf)
  val () = bput_v(b, "/")
  val () = put_range(mv, mlen, 0, mlen, b)
  val () = put_char_v(b, 0)
in b end

(* The number (from 1) of the first line of the module bv[0, n) (read whole,
   in a piece of m bytes) that is exactly cv[0, clen), or 0 *)
fn find_module_line {cv_cap:pos} {l:agz}{ls:agz}{m:pos}{n:nat | n < m}{clen:nat | clen <= cv_cap}
  (bv: !$A.borrow(byte, l, m), m: int m, n: int n, cv: !$A.borrow(byte, ls, cv_cap), clen: int clen): int = let
  (* the end of the line at p *)
  fun eol {p:nat | p <= n} .<n - p>. (bv: !$A.borrow(byte, l, m), m: int m, n: int n, p: int p): [r:nat | p <= r; r <= n] int r =
    if p >= n then p
    else if peek(bv, p, m) = 10 then p
    else eol(bv, m, n, p + 1)
  fun equal {cv_cap:pos} {c:nat | c <= cv_cap}{j:nat | j <= c} .<c - j>. (bv: !$A.borrow(byte, l, m), m: int m, p: xi, cv: !$A.borrow(byte, ls, cv_cap), clen: int c, j: int j): bool =
    if j >= clen then true
    else if peek(bv, p + j, m) = peek(cv, j, clen) then equal(bv, m, p, cv, clen, j + 1)
    else false
  fun walk {cv_cap:pos} {p:nat | p <= n}{clen:nat | clen <= cv_cap} .<n - p>.
    (bv: !$A.borrow(byte, l, m), m: int m, n: int n, p: int p, k: int, cv: !$A.borrow(byte, ls, cv_cap), clen: int clen): int = let
    val e = eol(bv, m, n, p)
    fn same_line {cv_cap:pos}{clen:nat | clen <= cv_cap} (bv: !$A.borrow(byte, l, m), m: int m, p: xi, e: xi, cv: !$A.borrow(byte, ls, cv_cap), clen: int clen): bool =
      if e - p = clen then (if clen >= 0 then equal(bv, m, p, cv, clen, 0) else false) else false
  in
    if same_line(bv, m, p, e, cv, clen) then k
    else if e >= n then 0
    else walk(bv, m, n, e + 1, k + 1, cv, clen)
  end
in
  if clen < 0 then 0 else walk(bv, m, n, 0, 1, cv, clen)
end

(* ============================================================
   The checked copy: the snippet put in, bats check run, the build put back
   ============================================================ *)

(* <work>/check.log and <work>/check.seconds, NUL-terminated *)
fn work_file {cfg_cap:pos} {l:agz}{sl:nat}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, leaf: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, b)
  val () = bput_v(b, "/")
  val () = bput_v(b, leaf)
  val () = put_char_v(b, 0)
in b end

fn log_path {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): $B.builder_v = work_file(cfg, cfg_len, w, "check.log")

(* The seconds the last check took, as its script wrote them; 0 if unread *)
fn read_elapsed {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): int = let
  val @(ta, n, _) = read_file_text(work_file(cfg, cfg_len, w, "check.seconds"))
  val @(fz, bv) = $A.freeze<byte>(ta)
  val e = digits_end(bv, n, 0)
  val v = digits_value(bv, n, 0, e, 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in v end

(* Puts the snippet of the fixture mv[a, e) into <work>/app's copy of the
   module bv_m[0, mlen), before line `at` and followed by one blank line:
   the exit status of the splice (98 when it could not be put in). The
   system does the splice (head, awk, tail: bats#297's); which line is
   decided here. *)
fn splice_snippet {cfg_cap:pos}{mv_cap:pos}{bv_m_cap:pos} {l:agz}{lm:agz}{lx:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_m_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_m: !$A.borrow(byte, lx, bv_m_cap), mlen: int mlen, at: int): int = let
  var app : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, app)
  val () = bput_v(app, "/app")
  var module : $B.builder_v = $B.create()
  val () = put_range(bv_m, mlen, 0, mlen, module)
  val snippet = fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "snippet.bats")
  var line : $B.builder_v = $B.create()
  val () = put_int_v(line, at)
in
  run_sh("app=$1; m=$2; snip=$3; at=$4; f=\"$app/$m\"; { head -n $((at - 1)) \"$f\"; awk 1 \"$snip\"; echo; tail -n +\"$at\" \"$f\"; } > \"$f.fixture\" || exit 98; mv -f \"$f.fixture\" \"$f\" || exit 98",
    $L.list_vt_cons(mk_arg(app), $L.list_vt_cons(mk_arg(module), $L.list_vt_cons(mk_arg(snippet),
    $L.list_vt_cons(mk_arg(line), $L.list_vt_nil())))))
end

(* ============================================================
   The fixtures' memo (bats-lang/bats#267, item 4b)

   A memo stands in for patsopt's answer on the spliced module and for
   nothing else: before it is asked, the project is validated as `bats
   check` validates it (validate_clean: the lexer's rules and the call
   cycles of every module, which have no patsopt in them), so a result
   kept is never served for a project that a check would refuse before
   patsopt. It lives in two files for each key:

     <memo>/<2 hex>/<key>.key   a bats-memo key (the check memo's text, see
                                cache.bats) of the files the module's check
                                reads, less the module's own .dats and .sats
     <memo>/<2 hex>/<key>.res   bats-fixture-result 2, the key, pass or log,
                                the sha256 of the .key's bytes, the log, and
                                the sha256 of every byte before it

   The memo is trusted only as far as it is checked: no file is renamed into
   place (the file package has no rename), a reader verifies the sum of the
   .res and the key's own test (closure_key_equal), so a file torn by a
   writer that died, or being written, is a miss and is written again.
   ============================================================ *)

(* A path (bytes, no NUL) as a NUL-terminated array, and the bytes it holds with the NUL *)
fn nul_path (b: $B.builder_v)
  : [n:nat | n <= $B.BUILDER_CAP][cap:pos | n <= cap; cap <= $B.BUILDER_CAP][l:agz] @($A.arr(byte, l, cap), int n) = let
  var p = b
  val () = put_char_v(p, 0)
  val @(a, k) = $B.into_arr(p)
in @(a, k) end

(* A builder holding the text s *)
fn str_builder {sn:nat | sn < $B.BUILDER_CAP} (s: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, s)
in b end

(* <memo><tail> as a builder *)
fn memo_plus {memo_cap:pos} {lm:agz}{sl:nat}{mlen:nat | mlen <= memo_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen, tail: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(memo, 0, mlen, mlen, b)
  val () = bput_v(b, tail)
in b end

(* <memo>/<2 hex of key><tail> as a builder *)
fn memo_sub_plus {memo_cap:pos}{key_cap:pos} {lm,lk:agz}{sl:nat}{mlen:nat | mlen <= memo_cap}{key_len:nat | key_len <= key_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
  key: !$A.borrow(byte, lk, key_cap), key_len: int key_len, tail: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(memo, 0, mlen, mlen, b)
  val () = put_char_v(b, 47)
  val () = copy_to_builder_v(key, 0, 2, key_len, b)
  val () = bput_v(b, tail)
in b end

fn path_exists (b: $B.builder_v): bool = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = file_exists_m(bv, n)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* The sha256 of the file as 64 hex digits appended to out; false when it
   cannot be read *)
fn path_sha (b: $B.builder_v, out: !$B.builder_v >> $B.builder_v): bool = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = put_file_sha256_m(bv, n, out)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* content written to the file; whether it was *)
fn path_write (b: $B.builder_v, content: $B.builder_v): bool = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = (case+ write_settled(bv, n, write_file_from_builder_m(bv, n, content)) of
    | ~Settled() => true
    | ~Failed() => false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* rm -f of the file (the process package has no unlink) *)
fn path_remove (b: $B.builder_v): void = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = remove_output_m(bv, n, n)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

fn path_mkdir (b: $B.builder_v): void = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = $R.discard<int><$F.io_error>(file_mkdir_m(bv, n, 493))
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* The directories of an absolute path made one after another (mkdir -p) *)
fun mkdirs_from {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{i:nat | i <= len} .<len - i>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, i: int i): void =
  if i >= len then ()
  else let
    val () = (if i > 0 && byte_at(bv, len, i) = 47 then let
        var pre : $B.builder_v = $B.create()
        val () = copy_to_builder_v(bv, 0, i, len, pre)
      in path_mkdir(pre) end else ())
  in mkdirs_from(bv, len, i + 1) end

fn mkdir_p (b: $B.builder_v): void = let
  val @(a, n) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val () = mkdirs_from(bv, n, 0)
  var whole : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, 0, n, n, whole)
  val () = path_mkdir(whole)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* The sha256 of the bytes b holds, as 64 hex digits appended to out *)
fn put_sha_of (b: $B.builder_v, out: !$B.builder_v >> $B.builder_v): void = let
  val @(a, n) = $B.into_arr(b)
  val c = $SHA.proved_init()
  val () = $SHA.proved_update(c, a, n)
  val () = $A.free<byte>(a)
  val hex = $A.alloc<byte>(64)
  val () = $SHA.proved_finish(c, hex)
  val @(fz, bv) = $A.freeze<byte>(hex)
  val () = copy_to_builder_v(bv, 0, 64, 64, out)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* The sha256 of bv[a, e), appended to out *)
fn put_sha_range {bv_cap:pos} {l:agz}{bv_len:nat | bv_len <= bv_cap}{a,e:int} (bv: !$A.borrow(byte, l, bv_cap), bv_len: int bv_len, a: int a, e: int e, out: !$B.builder_v >> $B.builder_v): void = let
  var tmp : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, a, e, bv_len, tmp)
in put_sha_of(tmp, out) end

(* Whether bv[0, len) holds the text s anywhere *)
fun find_text_from {bv_cap:pos} {l:agz}{sl:nat}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, s: string sl): bool =
  if p >= len then false
  else if text_has(bv, len, p, s) then true
  else find_text_from(bv, len, p + 1, s)

(* A byte of a word of a snippet: an identifier byte of the lexer, as the
   ticket says (bats#432); the apostrophe is not one, so load' is a word
   load. is_ident_byte is the lexer's own and is not changed for this *)
fn is_word_byte(b: int): bool = is_ident_byte(b)

(* Whether bv[0, len) holds the text s at or after p as a whole word: the
   bytes around it are not word bytes (keyword: fixtures memo, a snippet
   that loads) *)
fun find_word_from {bv_cap:pos} {l:agz}{sl:nat}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, s: string sl): bool =
  if p >= len then false
  else if text_has(bv, len, p, s)
    && ~is_word_byte(byte_at(bv, len, p - 1))
    && ~is_word_byte(byte_at(bv, len, p + g1u2i(string1_length(s)))) then true
  else find_word_from(bv, len, p + 1, s)

(* Whether the log bv[0, len) has a line that is a patsopt error's first *)
fun has_error_from {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): bool = let
  val e = line_end(bv, len, p, true)
  val @(is_header, _, _, _) = header_parse(bv, len, p, e)
in
  if is_header then true
  else if e >= len then false
  else has_error_from(bv, len, next_line(bv, len, e, true))
end

(* bv[i, e) appended to out, each occurrence of pv[0, plen) written /app/ *)
fun put_replaced {bv_cap:pos}{pv_cap:pos} {l:agz}{lp:agz}{len:nat | len <= bv_cap}{e:nat | e <= len}{i:nat | i <= e}{plen:nat | plen <= pv_cap} .<e - i>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, i: int i, e: int e,
   pv: !$A.borrow(byte, lp, pv_cap), plen: int plen, out: !$B.builder_v >> $B.builder_v): void =
  if i >= e then ()
  else if plen > 0 then
    (if i + plen <= e then
      (if same_range(bv, len, i, pv, plen, 0, plen, 0) then let
        val () = bput_v(out, "/app/")
      in put_replaced(bv, len, i + plen, e, pv, plen, out) end
      else let
        val () = put_char_v(out, byte_at(bv, len, i))
      in put_replaced(bv, len, i + 1, e, pv, plen, out) end)
    else let
      val () = put_char_v(out, byte_at(bv, len, i))
    in put_replaced(bv, len, i + 1, e, pv, plen, out) end)
  else let
    val () = put_char_v(out, byte_at(bv, len, i))
  in put_replaced(bv, len, i + 1, e, pv, plen, out) end

(* The log as it is kept: the work directory's path (pv, with its final
   slash) written /app/, the lines a waiting bats says dropped (they name
   this machine), a line feed after each line *)
fn normalize_line {bv_cap:pos}{pv_cap:pos} {l:agz}{lp:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}{e:nat | p <= e; e <= len}{plen:nat | plen <= pv_cap}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p, e: int e,
   pv: !$A.borrow(byte, lp, pv_cap), plen: int plen, out: !$B.builder_v >> $B.builder_v): void =
  if text_has(bv, len, p, "waiting for another bats") then ()
  else let
    val () = put_replaced(bv, len, p, e, pv, plen, out)
  in put_char_v(out, 10) end

fun normalize_from {bv_cap:pos}{pv_cap:pos} {l:agz}{lp:agz}{len:nat | len <= bv_cap}{p:nat | p <= len}{plen:nat | plen <= pv_cap} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p,
   pv: !$A.borrow(byte, lp, pv_cap), plen: int plen, out: !$B.builder_v >> $B.builder_v): void =
  if p >= len then ()
  else let
    val e = line_end(bv, len, p, false)
    val () = normalize_line(bv, len, p, e, pv, plen, out)
  in
    if e >= len then () else normalize_from(bv, len, next_line(bv, len, e, false), pv, plen, out)
  end

(* The current directory as a path (no NUL); empty when it is not known *)
fn cwd_into (out: !$B.builder_v >> $B.builder_v): void = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.cwd_read(buf, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val @(fz, bv) = $A.freeze<byte>(buf)
  val () = copy_to_builder_v(bv, 0, k, 4096, out)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

fn chdir_path (b: $B.builder_v): bool = let
  val @(a, n) = nul_path(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val ok = (case+ file_chdir_m(bv, n) of
    | ~$R.ok(_) => true | ~$R.err(_) => false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in ok end

(* ---- where the memo is ---- *)

(* The memo's directory (an absolute path) appended to out: --memo, else
   BATS_MEMO_DIR, else $XDG_CACHE_HOME/bats/fixtures, else
   $HOME/.cache/bats/fixtures; false when none can be named *)
fn memo_dir_into {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, out: !$B.builder_v >> $B.builder_v): bool =
  if w.memo >= 0 && byte_at(cfg, cfg_len, w.memo) <> 0 then let
    val () = put_cfg(cfg, cfg_len, w.memo, out)
  in true end
  else if env_value("BATS_MEMO_DIR", out) then true
  else if env_value("XDG_CACHE_HOME", out) then let
    val () = bput_v(out, "/bats/fixtures")
  in true end
  else if env_value("HOME", out) then let
    val () = bput_v(out, "/.cache/bats/fixtures")
  in true end
  else false

(* <memo>/<2 hex of key>/<key><suffix> appended to out (no NUL) *)
fn entry_into {memo_cap:pos}{key_cap:pos} {lm,lk:agz}{sl:nat}{mlen:nat | mlen <= memo_cap}{key_len:nat | key_len <= key_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
  key: !$A.borrow(byte, lk, key_cap), key_len: int key_len, suffix: string sl, out: !$B.builder_v >> $B.builder_v): void = let
  val () = copy_to_builder_v(memo, 0, mlen, mlen, out)
  val () = put_char_v(out, 47)
  val () = copy_to_builder_v(key, 0, 2, key_len, out)
  val () = put_char_v(out, 47)
  val () = copy_to_builder_v(key, 0, 64, key_len, out)
in bput_v(out, suffix) end

(* The same as a builder *)
fn entry_path {memo_cap:pos}{key_cap:pos} {lm,lk:agz}{sl:nat}{mlen:nat | mlen <= memo_cap}{key_len:nat | key_len <= key_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
  key: !$A.borrow(byte, lk, key_cap), key_len: int key_len, suffix: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = entry_into(memo, mlen, key, key_len, suffix, b)
in b end

(* <work>/<leaf> appended: a path (no NUL) of the work directory *)
fn work_text {cfg_cap:pos} {l:agz}{sl:nat}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, leaf: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, b)
  val () = put_char_v(b, 47)
  val () = bput_v(b, leaf)
in b end

(* The file's bytes read from the path in b (no NUL), as read_file_text does *)
fn path_read (b: $B.builder_v): [l:agz][m:pos][n:nat | n < m; n <= 524288] @($A.arr(byte, l, m), int n, bool) = let
  var p = b
  val () = put_char_v(p, 0)
in read_file_text(p) end

(* Whether the 64 hex digits builder b holds are bv[at, at + 64) *)
fn hex_is {bv_cap:pos} {l:agz}{n:nat | n <= bv_cap} (b: $B.builder_v, bv: !$A.borrow(byte, l, bv_cap), n: int n, at: xi): bool = let
  val @(ba, bn) = $B.into_arr(b)
  val @(fz, bb) = $A.freeze<byte>(ba)
  val r = (bn = 64 && same_range(bb, bn, 0, bv, n, at, 64, 0)): bool
  val () = $A.drop<byte>(fz, bb)
in ($A.free<byte>($A.thaw<byte>(fz)); r) end

(* key + a line feed added to <work>/memo-used (the keys this run asked
   for, which --prune keeps) *)
fn used_add {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, key: $B.builder_v): void = let
  val @(ra, n, _) = path_read(work_text(cfg, cfg_len, w, "memo-used"))
  val @(fz, bv) = $A.freeze<byte>(ra)
  var out : $B.builder_v = $B.create()
  val () = (if n > 0 then copy_to_builder_v(bv, 0, n, n, out) else ())
  val () = append_builder(out, key)
  val () = put_char_v(out, 10)
  val _ = path_write(work_text(cfg, cfg_len, w, "memo-used"), out)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* The key's text of the fixture, appended to t; false when a file of it
   cannot be read. The current directory is the app. *)
fn key_text {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos} {l:agz}{lm:agz}{lx:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen, t: !$B.builder_v >> $B.builder_v): bool = let
  val () = bput_v(t, "bats-fixture-key 2\nmodule ")
  val () = put_range(bv_f, mlen, 0, mlen, t)
  val () = bput_v(t, "\nbefore ")
  val a1 = path_sha(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "before"), t)
  val () = bput_v(t, "\nsnippet ")
  val a2 = path_sha(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "snippet.bats"), t)
  val () = bput_v(t, "\nspliced ")
  var mp : $B.builder_v = $B.create()
  val () = put_range(bv_f, mlen, 0, mlen, mp)
  val a3 = path_sha(mp, t)
  val () = bput_v(t, "\ntoml ")
  val a4 = path_sha(str_builder("bats.toml"), t)
  val () = bput_v(t, "\nlock ")
  val lq = str_builder("bats.lock")
  val a6 = (if path_exists(str_builder("bats.lock")) then path_sha(lq, t)
    else let
      val () = $B.builder_free(lq)
      val () = bput_v(t, "none")
    in true end): bool
  val () = bput_v(t, "\nstamp ")
  val a5 = path_sha(str_builder("build/.bats_stamp"), t)
  val () = put_char_v(t, 10)
in a1 && a2 && a3 && a4 && a5 && a6 end

(* Whether bv[0, n) ends with the text s *)
fn ends_with_text {bv_cap:pos} {l:agz}{sl:nat}{n:nat | n <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), n: int n, s: string sl): bool = let
  val k = g1u2i(string1_length(s))
in (if n >= k then text_has(bv, n, n - k, s) else false) end

(* build/<the module's path less its .bats><suffix> (the module's path must
   end with .bats: the caller has seen it does) *)
fn built_path {bv_cap:pos} {l:agz}{sl:nat}{n:nat | n <= bv_cap} (bv: !$A.borrow(byte, l, bv_cap), n: int n, suffix: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "build/")
  val () = put_range(bv, n, 0, (if n >= 5 then n - 5 else 0), b)
  val () = bput_v(b, suffix)
in b end

(* Lines from p of the key kb[0, len): each path that is not own1 or own2 is
   appended to out with a line feed, up to the rule "--"; whether the rule
   was reached *)
fn put_path_line {kb_cap:pos} {l:agz}{len:nat | len <= kb_cap}{p:nat | p <= len}{e:nat | p <= e; e <= len}
  (kb: !$A.borrow(byte, l, kb_cap), len: int len, p: int p, e: int e, own: bool,
   out: !$B.builder_v >> $B.builder_v): void =
  if own then ()
  else if e = p then ()
  else let
    val () = put_range(kb, len, p, e, out)
  in put_char_v(out, 10) end

fun list_paths {kb_cap:pos}{o1_cap:pos}{o2_cap:pos} {l:agz}{l1,l2:agz}{len:nat | len <= kb_cap}{p:nat | p <= len}{n1:nat | n1 <= o1_cap}{n2:nat | n2 <= o2_cap} .<len - p>.
  (kb: !$A.borrow(byte, l, kb_cap), len: int len, p: int p,
   o1: !$A.borrow(byte, l1, o1_cap), n1: int n1, o2: !$A.borrow(byte, l2, o2_cap), n2: int n2,
   out: !$B.builder_v >> $B.builder_v): bool = let
  val e = line_end(kb, len, p, false)
in
  if e - p = 2 && text_has(kb, len, p, "--") then true
  else let
    val own = ((e - p = n1 && same_range(kb, len, p, o1, n1, 0, n1, 0))
      || (e - p = n2 && same_range(kb, len, p, o2, n2, 0, n2, 0))): bool
    val () = put_path_line(kb, len, p, e, own, out)
  in
    if e >= len then false else list_paths(kb, len, next_line(kb, len, e, false), o1, n1, o2, n2, out)
  end
end

(* The closure the module's check reads, from its key in the base build
   (build/<module>_dats.c.key), less the module's own .dats and .sats:
   one path a line to <work>/memo.paths, its key to <work>/memo.closure,
   and the module's interface line to <work>/memo.iface. false when any
   of them cannot be had (the fixture is then not kept). The current
   directory is the app, whose build is the base's. *)
fn closure_state {cfg_cap:pos}{bv_f_cap:pos} {l:agz}{lx:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings,
  bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen): bool =
  if ~ends_with_text(bv_f, mlen, ".bats") then false
  else let
    val @(oda, odn) = $B.into_arr(built_path(bv_f, mlen, ".dats"))
    val @(fz_od, bv_od) = $A.freeze<byte>(oda)
    val @(osa, osn) = $B.into_arr(built_path(bv_f, mlen, ".sats"))
    val @(fz_os, bv_os) = $A.freeze<byte>(osa)
    val @(ka, knt, _) = path_read(built_path(bv_f, mlen, "_dats.c.key"))
    val @(fz_k, bv_k) = $A.freeze<byte>(ka)
    var lst : $B.builder_v = $B.create()
    val l1 = line_end(bv_k, knt, 0, false)
    val found = (if knt > 0 then
        (if l1 < knt then let
          val l2 = line_end(bv_k, knt, l1 + 1, false)
        in (if l2 < knt then list_paths(bv_k, knt, l2 + 1, bv_od, odn, bv_os, osn, lst) else false) end
        else false)
      else false): bool
    val lst2 = lst
    val wrote_list = (if found then path_write(work_text(cfg, cfg_len, w, "memo.paths"), lst2)
      else let val () = $B.builder_free(lst2) in false end): bool
    val keyed = (if wrote_list then let
        var list_path : $B.builder_v = work_text(cfg, cfg_len, w, "memo.paths")
        val () = put_char_v(list_path, 0)
        val @(la, la_len) = $B.into_arr(list_path)
        val @(fz_l, bv_l) = $A.freeze<byte>(la)
        var closure_path : $B.builder_v = work_text(cfg, cfg_len, w, "memo.closure")
        val () = put_char_v(closure_path, 0)
        val @(ca, ca_len) = $B.into_arr(closure_path)
        val @(fz_c, bv_c) = $A.freeze<byte>(ca)
        (* the base check ran in a process of its own, after any digest kept here *)
        val () = digests_forget()
        val r = closure_key_write(bv_l, la_len, bv_c, ca_len)
        val () = $A.drop<byte>(fz_l, bv_l)
        val () = $A.free<byte>($A.thaw<byte>(fz_l))
        val () = $A.drop<byte>(fz_c, bv_c)
        val () = $A.free<byte>($A.thaw<byte>(fz_c))
      in r end else false): bool
    (* the interface line of the module's .sats *)
    val @(ia, ia_len) = nul_path(built_path(bv_f, mlen, ".sats"))
    val @(fz_i, bv_i) = $A.freeze<byte>(ia)
    var iline : $B.builder_v = $B.create()
    val hashed = (if keyed then memo_entry_hash(bv_i, ia_len, iline) else false): bool
    val iline2 = iline
    val wrote_iface = (if hashed then path_write(work_text(cfg, cfg_len, w, "memo.iface"), iline2)
      else let val () = $B.builder_free(iline2) in false end): bool
    val () = $A.drop<byte>(fz_i, bv_i)
    val () = $A.free<byte>($A.thaw<byte>(fz_i))
    val () = $A.drop<byte>(fz_k, bv_k)
    val () = $A.free<byte>($A.thaw<byte>(fz_k))
    val () = $A.drop<byte>(fz_od, bv_od)
    val () = $A.free<byte>($A.thaw<byte>(fz_od))
    val () = $A.drop<byte>(fz_os, bv_os)
    val () = $A.free<byte>($A.thaw<byte>(fz_os))
  in wrote_iface end

(* ---- the .res file ---- *)

(* bats-fixture-result 2, the key, pass or log, the sha256 of the .key's
   bytes (closure_hex, 64 digits), the log (none for a pass), and the sha256
   of every byte before it; consumes closure_hex *)
fn res_content {key_cap:pos}{lv_cap:pos} {lk:agz}{ll:agz}{key_len:nat | key_len <= key_cap}{ln:nat | ln <= lv_cap} (key: !$A.borrow(byte, lk, key_cap), key_len: int key_len, pass: bool, closure_hex: $B.builder_v,
  lv: !$A.borrow(byte, ll, lv_cap), ln: int ln): $B.builder_v = let
  var r : $B.builder_v = $B.create()
  val () = bput_v(r, "bats-fixture-result 2\n")
  val () = copy_to_builder_v(key, 0, 64, key_len, r)
  val () = put_char_v(r, 10)
  val () = (if pass then bput_v(r, "pass\n") else bput_v(r, "log\n"))
  val () = append_builder(r, closure_hex)
  val () = put_char_v(r, 10)
  val () = (if pass then () else copy_to_builder_v(lv, 0, ln, ln, r))
  val @(ra, rn) = $B.into_arr(r)
  val @(fz, bv) = $A.freeze<byte>(ra)
  var sum : $B.builder_v = $B.create()
  val () = put_sha_range(bv, rn, 0, rn, sum)
  var out : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, 0, rn, rn, out)
  val () = append_builder(out, sum)
  val () = put_char_v(out, 10)
  val () = $A.drop<byte>(fz, bv)
in ($A.free<byte>($A.thaw<byte>(fz)); out) end

(* Where the closure's sha256 line starts in the .res rv[0, n) that is
   whole (its first line, the key, the kind asked for, its sum right), else
   ~1; the log is rv[that + 65, n - 65) *)
fn res_check {rv_cap:pos}{key_cap:pos} {l:agz}{lk:agz}{n:nat | n <= rv_cap}{key_len:nat | key_len <= key_cap} (rv: !$A.borrow(byte, l, rv_cap), n: int n,
  key: !$A.borrow(byte, lk, key_cap), key_len: int key_len, is_accept: bool): [c:int] int c =
  if n < 221 then ~1
  else if ~text_has(rv, n, 0, "bats-fixture-result 2\n") then ~1
  else if ~same_range(rv, n, 22, key, key_len, 0, 64, 0) then ~1
  else if byte_at(rv, n, 86) <> 10 then ~1
  else let
    val ok_kind = (if is_accept then text_has(rv, n, 87, "pass\n") else text_has(rv, n, 87, "log\n")): bool
    val cl = (if is_accept then 92 else 91): [c:int] int c
    val shaped = (ok_kind && byte_at(rv, n, cl + 64) = 10 && cl + 65 + 65 <= n
      && byte_at(rv, n, n - 1) = 10 && (if is_accept then cl + 65 + 65 = n else true)): bool
  in
    if ~shaped then ~1
    else let
      var sum : $B.builder_v = $B.create()
      val () = put_sha_range(rv, n, 0, n - 65, sum)
    in (if hex_is(sum, rv, n, n - 65) then cl else ~1) end
  end

(* ---- the probe ---- *)

(* Looks the fixture up in the memo at memo[0, mlen) under key[0, 64): 0 or
   1 for a hit, the status the check would have had (<work>/check.log is
   then the log it printed, check.seconds 0 and check.memo says hit); 100 for
   a miss. In a cold run (cold) an entry that would have been served is
   not: its result (pass or log, and the log) is kept in <work>/memo.prior
   for the audit of the run's own result, and the answer is a miss. A
   package fixture's .key (package) is the key's text itself, every input by
   its sha256, so it is as it says when its own sha256 is the key; a
   snippet's is a closure of files, judged by closure_key_equal. *)
fn lookup {cfg_cap:pos}{memo_cap:pos}{key_cap:pos} {l:agz}{lm:agz}{lk:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= memo_cap}{key_len:nat | key_len <= key_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings,
  is_accept: bool, cold: bool, package: bool, memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
  key: !$A.borrow(byte, lk, key_cap), key_len: int key_len): int = let
  val marked = path_exists(memo_plus(memo, mlen, "/.bats-fixtures-memo"))
  val rpath = entry_path(memo, mlen, key, key_len, ".res")
  val @(ra, rn, res_read) = path_read(rpath)
  val @(fz_r, bv_r) = $A.freeze<byte>(ra)
  val cl = (if marked then (if res_read then res_check(bv_r, rn, key, key_len, is_accept) else ~1) else ~1): [c:int] int c
  (* the .key is the one the .res names, and its files are as it says *)
  val kpath = entry_path(memo, mlen, key, key_len, ".key")
  var kh : $B.builder_v = $B.create()
  val kdone = (if cl >= 0 then path_sha(kpath, kh) else let val () = $B.builder_free(kpath) in false end): bool
  val kh2 = kh
  val same_key = (if kdone then hex_is(kh2, bv_r, rn, cl) else let val () = $B.builder_free(kh2) in false end): bool
  val kpath2 = entry_path(memo, mlen, key, key_len, ".key")
  val fresh = (if same_key then
    (if package then let
      var kh3 : $B.builder_v = $B.create()
      val hashed = path_sha(kpath2, kh3)
      val kh4 = kh3
    in (if hashed then hex_is(kh4, key, key_len, 0) else let val () = $B.builder_free(kh4) in false end) end
    else let
      val @(a, a_len) = nul_path(kpath2)
      val @(fz_a, bv_a) = $A.freeze<byte>(a)
      (* a check ran in a process of its own since any digest kept here *)
      val () = digests_forget()
      val r = closure_key_equal(bv_a, a_len)
      val () = $A.drop<byte>(fz_a, bv_a)
      val () = $A.free<byte>($A.thaw<byte>(fz_a))
    in r end) else let val () = $B.builder_free(kpath2) in false end): bool
  val status = (if fresh then let
      var lb : $B.builder_v = $B.create()
      val () = (if is_accept then () else copy_to_builder_v(bv_r, cl + 65, rn - 65, rn, lb))
      val lb2 = lb
    in
      if cold then let
        var pr : $B.builder_v = $B.create()
        val () = (if is_accept then bput_v(pr, "pass\n") else bput_v(pr, "log\n"))
        val () = append_builder(pr, lb2)
        val _ = path_write(work_text(cfg, cfg_len, w, "memo.prior"), pr)
      in 100 end
      else let
        val _ = path_write(work_text(cfg, cfg_len, w, "check.log"), lb2)
        val _ = path_write(work_text(cfg, cfg_len, w, "check.seconds"), str_builder("0\n"))
        val _ = path_write(work_text(cfg, cfg_len, w, "check.memo"), str_builder("hit"))
      in (if is_accept then 0 else 1) end
    end else 100): int
  val () = $A.drop<byte>(fz_r, bv_r)
in ($A.free<byte>($A.thaw<byte>(fz_r)); status) end

(* The probe, in the app (the current directory): 100 when the check must be
   run; the memo's state for the store that follows is then in the work
   directory *)
fn probe_in {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos} {l:agz}{lm:agz}{lx:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen, is_accept: bool, cold: bool): int = let
  var md0 : $B.builder_v = $B.create()
  val have_dir = memo_dir_into(cfg, cfg_len, w, md0)
  val md = md0
  (* scan memo: the unchanged files are not scanned again for each fixture (recursion.md) *)
  val () = remember_scans()
in
  (* what has no patsopt in it is checked first, as a check does it: a
     project that is refused there is not served from the memo *)
  if ~have_dir then let val () = $B.builder_free(md) in 100 end
  else if ~validate_clean() then let val () = $B.builder_free(md) in 100 end
  else let
    var t0 : $B.builder_v = $B.create()
    val ok = key_text(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, t0)
    val t = t0
  in
    if ~ok then let
      val () = $B.builder_free(t)
      val () = $B.builder_free(md)
    in 100 end
    else let
      val @(ta, tn) = $B.into_arr(t)
      val @(fz_t, bv_t) = $A.freeze<byte>(ta)
      var kh : $B.builder_v = $B.create()
      val () = put_sha_range(bv_t, tn, 0, tn, kh)
      val @(ka, kn) = $B.into_arr(kh)
      val @(fz_k, bv_k) = $A.freeze<byte>(ka)
      var kc : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_k, 0, 64, kn, kc)
      val () = put_char_v(kc, 10)
      val _ = path_write(work_text(cfg, cfg_len, w, "memo.key"), kc)
      var ku : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_k, 0, 64, kn, ku)
      val () = used_add(cfg, cfg_len, w, ku)
      val @(ma, mn) = $B.into_arr(md)
      val @(fz_m, bv_m) = $A.freeze<byte>(ma)
      val st = lookup(cfg, cfg_len, w, is_accept, cold, false, bv_m, mn, bv_k, kn)
      (* a miss: the closure the check will read, as the base has it *)
      val st2 = (if st = 100 then let
          val kept = closure_state(cfg, cfg_len, w, bv_f, mlen)
          val _ = (if kept then true else path_write(work_text(cfg, cfg_len, w, "memo.nostore"), str_builder("no")))
        in 100 end else st): int
      val () = $A.drop<byte>(fz_m, bv_m)
      val () = $A.free<byte>($A.thaw<byte>(fz_m))
      val () = $A.drop<byte>(fz_k, bv_k)
      val () = $A.free<byte>($A.thaw<byte>(fz_k))
      val () = $A.drop<byte>(fz_t, bv_t)
      val () = $A.free<byte>($A.thaw<byte>(fz_t))
    in st2 end
  end
end

(* The state of the last fixture removed *)
fn memo_clear {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): void = let
  val () = path_remove(work_text(cfg, cfg_len, w, "check.log"))
  val () = path_remove(work_text(cfg, cfg_len, w, "check.seconds"))
  val () = path_remove(work_text(cfg, cfg_len, w, "check.memo"))
  val () = path_remove(work_text(cfg, cfg_len, w, "check.stale"))
  val () = path_remove(work_text(cfg, cfg_len, w, "memo.key"))
  val () = path_remove(work_text(cfg, cfg_len, w, "memo.prior"))
  val () = path_remove(work_text(cfg, cfg_len, w, "memo.nostore"))
  val () = path_remove(work_text(cfg, cfg_len, w, "memo.paths"))
  val () = path_remove(work_text(cfg, cfg_len, w, "memo.closure"))
in path_remove(work_text(cfg, cfg_len, w, "memo.iface")) end

(* Looks the fixture up (the snippet is already in the app's module): 100 when
   the check must be run, else the check's status, served from the memo *)
fn memo_probe {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos} {l:agz}{lm:agz}{lx:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen, is_accept: bool): int = let
  val () = memo_clear(cfg, cfg_len, w)
  var here0 : $B.builder_v = $B.create()
  val () = cwd_into(here0)
  val here = here0
  var back0 : $B.builder_v = $B.create()
  val () = cwd_into(back0)
  val back = back0
  var app0 : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, app0)
  val () = bput_v(app0, "/app")
  val app = app0
  val known = ($B.length(here) > 0): bool
  val inside = (if known then chdir_path(app) else let val () = $B.builder_free(app) in false end): bool
  val () = $B.builder_free(here)
  val cold = (w.cold <> 0 || is_cold()): bool
  val r = (if inside then probe_in(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, is_accept, cold) else 100): int
  val _ = (if inside then chdir_path(back) else let val () = $B.builder_free(back) in false end)
in r end

(* ---- the store ---- *)

(* Whether the snippet names a file to load (staload, dynload, load or
   include as a word, #use or #require anywhere in it): it reads a file the
   closure of the base module does not name. A word inside a longer name
   (Download, unloaded) loads nothing (bats#432) *)
fn snippet_loads {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e): bool = let
  val @(sa, sn, snippet_read) = read_file_text(fixture_path(cfg, cfg_len, w, mv, mv_len, a, e, "snippet.bats"))
  val @(fz, bv) = $A.freeze<byte>(sa)
  val loads = (~snippet_read || find_word_from(bv, sn, 0, "staload") || find_word_from(bv, sn, 0, "dynload")
    || find_word_from(bv, sn, 0, "load") || find_word_from(bv, sn, 0, "include")
    || find_text_from(bv, sn, 0, "#use") || find_text_from(bv, sn, 0, "#require")): bool
  val () = $A.drop<byte>(fz, bv)
in ($A.free<byte>($A.thaw<byte>(fz)); loads) end

(* Whether the module's interface line, as it is now, is the one the probe
   kept in <work>/memo.iface: the digests kept in memory are dropped
   first, so the .sats is digested as it is now, not as it was *)
fn iface_same {cfg_cap:pos}{bv_f_cap:pos} {l:agz}{lx:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings,
  bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen): bool = let
  val () = digests_forget()
  val @(ia, ia_len) = nul_path(built_path(bv_f, mlen, ".sats"))
  val @(fz_i, bv_i) = $A.freeze<byte>(ia)
  var cur : $B.builder_v = $B.create()
  val ok = memo_entry_hash(bv_i, ia_len, cur)
  val @(ka, kn, _) = path_read(work_text(cfg, cfg_len, w, "memo.iface"))
  val @(fz_k, bv_k) = $A.freeze<byte>(ka)
  val @(ca, cn) = $B.into_arr(cur)
  val @(fz_c, bv_c) = $A.freeze<byte>(ca)
  val same = (ok && kn > 0 && cn = kn && same_range(bv_c, cn, 0, bv_k, kn, 0, cn, 0)): bool
  val () = $A.drop<byte>(fz_c, bv_c)
  val () = $A.free<byte>($A.thaw<byte>(fz_c))
  val () = $A.drop<byte>(fz_k, bv_k)
  val () = $A.free<byte>($A.thaw<byte>(fz_k))
  val () = $A.drop<byte>(fz_i, bv_i)
in ($A.free<byte>($A.thaw<byte>(fz_i)); same) end

(* Whether the memo at the absolute path memo can be written to: it holds
   the mark, or it is empty or not there yet (then it is made and marked).
   A directory that holds anything else is not a memo. *)
fn memo_ready {memo_cap:pos} {lm:agz}{mlen:nat | mlen <= memo_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen): bool =
  if path_exists(memo_plus(memo, mlen, "/.bats-fixtures-memo")) then true
  else let
    (* how many entries the directory has, . and .. included: ~1 when it is not there *)
    val @(da, da_len) = nul_path(memo_plus(memo, mlen, ""))
    val @(fz_d, bv_d) = $A.freeze<byte>(da)
    val held = (case+ dir_read_m(bv_d, da_len) of
      | ~$R.err(_) => ~1
      | ~$R.ok(es) => let
          val n = $F.entries_count(es)
          val () = $F.entries_free(es)
        in n end): int
    val () = $A.drop<byte>(fz_d, bv_d)
    val () = $A.free<byte>($A.thaw<byte>(fz_d))
  in
    if held > 2 then false
    else let
      val () = (if held < 0 then mkdir_p(memo_plus(memo, mlen, "")) else ())
    in path_write(memo_plus(memo, mlen, "/.bats-fixtures-memo"), str_builder("bats-fixture-memo 2\n")) end
  end

(* <memo>/<2 hex of key>, made and marked when it is not: whether it can
   be written to *)
fn memo_subdir {memo_cap:pos}{key_cap:pos} {lm:agz}{lk:agz}{mlen:nat | mlen <= memo_cap}{key_len:nat | key_len <= key_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
  key: !$A.borrow(byte, lk, key_cap), key_len: int key_len): bool = let
  val () = path_mkdir(memo_sub_plus(memo, mlen, key, key_len, ""))
in
  if path_exists(memo_sub_plus(memo, mlen, key, key_len, "/.memo-dir")) then true
  else path_write(memo_sub_plus(memo, mlen, key, key_len, "/.memo-dir"), str_builder("bats-fixture-memo 2\n"))
end

(* The audit of a cold run against the entry that would have been served
   (<work>/memo.prior, its kind and its log): when the run's own result is
   not what the entry says, the entry is dropped and <work>/check.stale
   says so; whether it did *)
fn audit {cfg_cap:pos}{nv_cap:pos}{memo_cap:pos}{key_cap:pos} {l:agz}{lm:agz}{lk:agz}{ln:agz}{cfg_len:nat | cfg_len <= cfg_cap}{nn:nat | nn <= nv_cap}{mlen:nat | mlen <= memo_cap}{key_len:nat | key_len <= key_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings,
  want_pass: bool, want_log: bool, nv: !$A.borrow(byte, ln, nv_cap), nn: int nn, status: int,
  memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen, key: !$A.borrow(byte, lk, key_cap), key_len: int key_len): bool = let
  val @(pa, pn, prior_read) = path_read(work_text(cfg, cfg_len, w, "memo.prior"))
  val @(fz, pv) = $A.freeze<byte>(pa)
  val prior_pass = (prior_read && text_has(pv, pn, 0, "pass\n")): bool
  val log_at = (if prior_pass then 5 else 4): [a:int] int a
  val same_log = (want_log && nn = pn - log_at && same_range(pv, pn, log_at, nv, nn, 0, nn, 0)): bool
  val stale = (prior_read && (if prior_pass then ~want_pass else ~same_log)): bool
  val () = (if stale then let
      var m : $B.builder_v = $B.create()
      val () = bput_v(m, "STALE MEMO: ")
      val () = (if prior_pass then let
          val () = bput_v(m, "the memo says the check passes, the cold run's status is ")
        in put_int_v(m, status) end
        else if ~want_log then let
          val () = bput_v(m, "the memo holds the log of a check that fails, the cold run's status is ")
        in put_int_v(m, status) end
        else bput_v(m, "the log the memo holds is not the cold run's"))
      val () = bput_v(m, " (key ")
      val () = copy_to_builder_v(key, 0, 64, key_len, m)
      val () = bput_v(m, ")\n")
      val _ = path_write(work_text(cfg, cfg_len, w, "check.stale"), m)
      val () = path_remove(entry_path(memo, mlen, key, key_len, ".res"))
    in path_remove(entry_path(memo, mlen, key, key_len, ".key")) end else ())
  val () = $A.drop<byte>(fz, pv)
in ($A.free<byte>($A.thaw<byte>(fz)); stale) end

(* What the check just run said, audited (a cold run) and kept under the key
   of <work>/memo.key, the .key's bytes from <work>/memo.closure: the log is
   kept with the directory the check ran in (pb, with its final slash) written
   /app/, and only when the caller's own conditions (usable_too) hold *)
fn store_core {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, is_accept: bool, status: int,
   pb: $B.builder_v, usable_too: bool): void = let
  val @(ka, kn, _) = path_read(work_text(cfg, cfg_len, w, "memo.key"))
  val @(fz_k, bv_k) = $A.freeze<byte>(ka)
  var md : $B.builder_v = $B.create()
  val have_dir = memo_dir_into(cfg, cfg_len, w, md)
  val @(ma, mn) = $B.into_arr(md)
  val @(fz_m, bv_m) = $A.freeze<byte>(ma)
  (* the log the check printed, as it is kept *)
  val @(la, ln, log_read) = read_file_text(log_path(cfg, cfg_len, w))
  val @(fz_l, bv_l) = $A.freeze<byte>(la)
  val want_pass = (is_accept && status = 0): bool
  val want_log0 = (~is_accept && status = 1 && log_read && ln > 0 && has_error_from(bv_l, ln, 0)): bool
  val @(pa, pn) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  var nb : $B.builder_v = $B.create()
  val () = (if want_log0 then normalize_from(bv_l, ln, 0, bv_p, pn, nb) else ())
  val @(na, nn) = $B.into_arr(nb)
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  (* a log is kept when it leaves room in an entry *)
  val want_log = (want_log0 && nn <= 262144): bool
  val usable = (kn >= 64 && have_dir): bool
  val stale = (if usable then audit(cfg, cfg_len, w, want_pass, want_log, bv_n, nn, status, bv_m, mn, bv_k, kn) else false): bool
  val keep = (usable && (want_pass || want_log)): bool
  val clean = (if keep then (usable_too && memo_ready(bv_m, mn) && memo_subdir(bv_m, mn, bv_k, kn)) else false): bool
  val () = (if clean then let
      (* the closure's key, then the result that names it *)
      val @(ca, cn, _) = path_read(work_text(cfg, cfg_len, w, "memo.closure"))
      val @(fz_c, bv_c) = $A.freeze<byte>(ca)
      var kb : $B.builder_v = $B.create()
      val () = (if cn > 0 then copy_to_builder_v(bv_c, 0, cn, cn, kb) else ())
      val kb2 = kb
      val wrote_key = (if cn > 0 then path_write(entry_path(bv_m, mn, bv_k, kn, ".key"), kb2)
        else let val () = $B.builder_free(kb2) in false end): bool
      (* fixtures-memo: the digest is of the bytes held, not of a read-back of the .key *)
      var ch : $B.builder_v = $B.create()
      val () = (if wrote_key then put_sha_range(bv_c, cn, 0, cn, ch) else ())
      val ch2 = ch
      val () = (if wrote_key then let
          val res = res_content(bv_k, kn, want_pass, ch2, bv_n, nn)
          val _ = path_write(entry_path(bv_m, mn, bv_k, kn, ".res"), res)
        in () end
        else $B.builder_free(ch2))
      val () = $A.drop<byte>(fz_c, bv_c)
    in $A.free<byte>($A.thaw<byte>(fz_c)) end else ())
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  val () = $A.drop<byte>(fz_l, bv_l)
  val () = $A.free<byte>($A.thaw<byte>(fz_l))
  val () = $A.drop<byte>(fz_m, bv_m)
  val () = $A.free<byte>($A.thaw<byte>(fz_m))
in ($A.drop<byte>(fz_k, bv_k); $A.free<byte>($A.thaw<byte>(fz_k))) end

(* The store, in the app (the current directory): what the check just run
   said is audited (a cold run) and kept, unless the probe kept no closure,
   the snippet loads a file or it changed the module's interface *)
fn store_in {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos} {l:agz}{lm:agz}{lx:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen, is_accept: bool, status: int): void = let
  var pb : $B.builder_v = $B.create()
  val () = cwd_into(pb)
  val () = put_char_v(pb, 47)
  val usable_too = (~path_exists(work_text(cfg, cfg_len, w, "memo.nostore")) && ~snippet_loads(cfg, cfg_len, w, mv, mv_len, a, e)
    && iface_same(cfg, cfg_len, w, bv_f, mlen)): bool
in store_core(cfg, cfg_len, w, is_accept, status, pb, usable_too) end

(* The store: the app is the current directory while it runs *)
fn memo_store {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos} {l:agz}{lm:agz}{lx:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen, is_accept: bool, status: int): void = let
  var here0 : $B.builder_v = $B.create()
  val () = cwd_into(here0)
  val here = here0
  var back0 : $B.builder_v = $B.create()
  val () = cwd_into(back0)
  val back = back0
  var app0 : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, app0)
  val () = bput_v(app0, "/app")
  val app = app0
  val known = ($B.length(here) > 0): bool
  val inside = (if known then chdir_path(app) else let val () = $B.builder_free(app) in false end): bool
  val () = $B.builder_free(here)
  val () = (if inside then store_in(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, is_accept, status) else ())
  val _ = (if inside then chdir_path(back) else let val () = $B.builder_free(back) in false end)
in end

(* ---- --prune ---- *)

fn is_hex_byte (c: int): bool = (c >= 48 && c <= 57) || (c >= 97 && c <= 102)

(* name[0, k) appended to out *)
fun name_copy {l:agz}{j:nat | j <= 1024} .<1024 - j>.
  (name: !$A.arr(byte, l, 1024), j: int j, k: int, out: !$B.builder_v >> $B.builder_v): void =
  if j >= 1024 then ()
  else if j >= k then ()
  else let
    val () = put_char_v(out, byte2int0($A.get<byte>(name, j)))
  in name_copy(name, j + 1, k, out) end

(* Whether bv[0, len) is 64 hex digits then the suffix s *)
fun hex_run {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{i:nat | i <= 64} .<64 - i>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, i: int i): bool =
  if i >= 64 then true
  else if is_hex_byte(byte_at(bv, len, i)) then hex_run(bv, len, i + 1)
  else false

(* Whether the 64 hex digits at nv[0, 64) are a line of the used keys uv[p, un) *)
fun key_used {uv_cap:pos}{nv_cap:pos} {l:agz}{ln:agz}{un:nat | un <= uv_cap}{p:nat | p <= un}{nlen:nat | nlen <= nv_cap} .<un - p>.
  (uv: !$A.borrow(byte, l, uv_cap), un: int un, p: int p, nv: !$A.borrow(byte, ln, nv_cap), nlen: int nlen): bool =
  if p + 64 > un then false
  else if same_range(uv, un, p, nv, nlen, 0, 64, 0) then true
  else key_used(uv, un, p + 1, nv, nlen)

val g_pruned = ref<int>(0)
val g_kept = ref<int>(0)

(* Entry i of es, its name appended to out *)
fn entry_name_into {n:nat}{i:nat | i < n} (es: !$F.entries(n), i: int i, out: !$B.builder_v >> $B.builder_v): void = let
  val name = $A.alloc<byte>(1024)
  val k = $F.entries_name(es, i, name, 1024)
  val () = name_copy(name, 0, k, out)
in $A.free<byte>(name) end

(* The files of a two-digit directory dir[0, dlen) of the memo (an
   absolute path, marked): each key file or result whose key is not among
   the used keys uv[0, un) is removed and said; removed and kept are counted
   in the cells *)
fun prune_files {dir_cap:pos}{uv_cap:pos} {n:nat}{i:nat | i <= n}{ld,lu:agz}{un:nat | un <= uv_cap}{dlen:nat | dlen <= dir_cap} .<n - i>.
  (es: !$F.entries(n), n: int n, i: int i, dir: !$A.borrow(byte, ld, dir_cap), dlen: int dlen,
   uv: !$A.borrow(byte, lu, uv_cap), un: int un): void =
  if i >= n then ()
  else let
    var nb : $B.builder_v = $B.create()
    val () = entry_name_into(es, i, nb)
    val @(na, nn) = $B.into_arr(nb)
    val @(fz_n, bv_n) = $A.freeze<byte>(na)
    (* <64 hex>.key or <64 hex>.res *)
    val shaped = (nn = 68 && hex_run(bv_n, nn, 0)
      && (text_has(bv_n, nn, 64, ".key") || text_has(bv_n, nn, 64, ".res"))): bool
    val used = (if shaped then key_used(uv, un, 0, bv_n, nn) else true): bool
    val () = (if shaped then (if used then !g_kept := !g_kept + 1 else let
        var rm : $B.builder_v = $B.create()
        val () = copy_to_builder_v(dir, 0, dlen, dlen, rm)
        val () = put_char_v(rm, 47)
        val () = copy_to_builder_v(bv_n, 0, nn, nn, rm)
        val () = path_remove(rm)
        val () = !g_pruned := !g_pruned + 1
        val () = print! ("pruned ")
        val () = print_borrow(dir, (if dlen >= 2 then dlen - 2 else 0), dlen, dlen)
        val () = print! ("/")
        val () = print_borrow(bv_n, 0, nn, nn)
      in println! () end) else ())
    val () = $A.drop<byte>(fz_n, bv_n)
    val () = $A.free<byte>($A.thaw<byte>(fz_n))
  in prune_files(es, n, i + 1, dir, dlen, uv, un) end

(* <memo>/<the two bytes of name><tail> as a builder *)
fn memo_sub2 {memo_cap:pos}{name_cap:pos} {lm,ln:agz}{sl:nat}{mlen:nat | mlen <= memo_cap}{name_len:nat | name_len <= name_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
  name: !$A.borrow(byte, ln, name_cap), name_len: int name_len, tail: string sl): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(memo, 0, mlen, mlen, b)
  val () = put_char_v(b, 47)
  val () = copy_to_builder_v(name, 0, 2, name_len, b)
  val () = bput_v(b, tail)
in b end

(* Whether <memo>/<name> is a directory of the memo itself and not a link to
   one elsewhere: the physical path the process stands in after a chdir into
   it (getcwd resolves links) is the memo's own physical path, a slash and the
   name. The file package lists names and gives no type, so this is how a
   link is told from a directory. The process is back where it was after *)
fn physical_sub {memo_cap:pos}{name_cap:pos} {lm,ln:agz}{mlen:nat | mlen <= memo_cap}{name_len:nat | name_len <= name_cap} (memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
  name: !$A.borrow(byte, ln, name_cap), name_len: int name_len): bool = let
  var home : $B.builder_v = $B.create()
  val () = cwd_into(home)
  val in_memo = chdir_path(memo_plus(memo, mlen, ""))
  var pa : $B.builder_v = $B.create()
  val () = cwd_into(pa)
  val in_sub = chdir_path(memo_sub2(memo, mlen, name, name_len, ""))
  var pb : $B.builder_v = $B.create()
  val () = cwd_into(pb)
  val _ = chdir_path(home)
  val @(aa, an) = $B.into_arr(pa)
  val @(fz_a, bv_a) = $A.freeze<byte>(aa)
  val @(ba, bn) = $B.into_arr(pb)
  val @(fz_b, bv_b) = $A.freeze<byte>(ba)
  val plain = (in_memo && in_sub && an > 0 && bn = an + 3 && byte_at(bv_b, bn, an) = 47
    && byte_at(bv_b, bn, an + 1) = byte_at(name, name_len, 0) && byte_at(bv_b, bn, an + 2) = byte_at(name, name_len, 1)
    && same_range(bv_a, an, 0, bv_b, bn, 0, an, 0)): bool
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val () = $A.drop<byte>(fz_b, bv_b)
in ($A.free<byte>($A.thaw<byte>(fz_b)); plain) end

(* The directories of the memo named by two hex digits, each that holds the
   memo's mark in turn *)
fun prune_dirs {memo_cap:pos}{uv_cap:pos} {n:nat}{i:nat | i <= n}{lm,lu:agz}{un:nat | un <= uv_cap}{mlen:nat | mlen <= memo_cap} .<n - i>.
  (es: !$F.entries(n), n: int n, i: int i, memo: !$A.borrow(byte, lm, memo_cap), mlen: int mlen,
   uv: !$A.borrow(byte, lu, uv_cap), un: int un): void =
  if i >= n then ()
  else let
    var nb : $B.builder_v = $B.create()
    val () = entry_name_into(es, i, nb)
    val @(na, nn) = $B.into_arr(nb)
    val @(fz_n, bv_n) = $A.freeze<byte>(na)
    val two = (nn = 2 && is_hex_byte(byte_at(bv_n, nn, 0)) && is_hex_byte(byte_at(bv_n, nn, 1))): bool
    val () = (if two then let
        val d1 = memo_sub2(memo, mlen, bv_n, nn, "")
        val dmarked = (path_exists(memo_sub2(memo, mlen, bv_n, nn, "/.memo-dir")) && physical_sub(memo, mlen, bv_n, nn)): bool
      in
        if dmarked then let
          val @(da, dn) = $B.into_arr(d1)
          val @(fz_d, bv_d) = $A.freeze<byte>(da)
          val @(dp, dp_len) = nul_path(memo_sub2(memo, mlen, bv_n, nn, ""))
          val @(fz_p, bv_p) = $A.freeze<byte>(dp)
          val () = (case+ dir_read_m(bv_p, dp_len) of
            | ~$R.err(_) => ()
            | ~$R.ok(fes) => let
                val () = prune_files(fes, $F.entries_count(fes), 0, bv_d, dn, uv, un)
              in $F.entries_free(fes) end)
          val () = $A.drop<byte>(fz_p, bv_p)
          val () = $A.free<byte>($A.thaw<byte>(fz_p))
          val () = $A.drop<byte>(fz_d, bv_d)
        in $A.free<byte>($A.thaw<byte>(fz_d)) end
        else $B.builder_free(d1)
      end else ())
    val () = $A.drop<byte>(fz_n, bv_n)
    val () = $A.free<byte>($A.thaw<byte>(fz_n))
  in prune_dirs(es, n, i + 1, memo, mlen, uv, un) end

(* Removes from the memo the files of the keys no fixture of this run asked
   for, saying each; only in a directory that holds the memo's mark, only in
   its two-digit directories that hold theirs, only files named by a key
   (rm -f of a name, never through a directory) *)
fn memo_prune {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): void = let
  var md : $B.builder_v = $B.create()
  val have_dir = memo_dir_into(cfg, cfg_len, w, md)
  val @(ma, mn) = $B.into_arr(md)
  val @(fz_m, bv_m) = $A.freeze<byte>(ma)
  val marked = (have_dir && path_exists(memo_plus(bv_m, mn, "/.bats-fixtures-memo"))): bool
  val @(ua, un, _) = path_read(work_text(cfg, cfg_len, w, "memo-used"))
  val @(fz_u, bv_u) = $A.freeze<byte>(ua)
  val () = (if ~marked then let
      val () = print! ("memo: nothing pruned, ")
      val () = print_borrow(bv_m, 0, mn, mn)
    in println! (" is not a fixtures memo") end
    else let
      val () = !g_pruned := 0
      val () = !g_kept := 0
      val @(da, da_len) = nul_path(memo_plus(bv_m, mn, ""))
      val @(fz_d, bv_d) = $A.freeze<byte>(da)
      val () = (case+ dir_read_m(bv_d, da_len) of
        | ~$R.err(_) => ()
        | ~$R.ok(es) => let
            val () = prune_dirs(es, $F.entries_count(es), 0, bv_m, mn, bv_u, un)
          in $F.entries_free(es) end)
      val () = $A.drop<byte>(fz_d, bv_d)
      val () = $A.free<byte>($A.thaw<byte>(fz_d))
    in println! ("memo: pruned ", !g_pruned, " files, kept ", !g_kept) end)
  val () = $A.drop<byte>(fz_u, bv_u)
  val () = $A.free<byte>($A.thaw<byte>(fz_u))
  val () = $A.drop<byte>(fz_m, bv_m)
in $A.free<byte>($A.thaw<byte>(fz_m)) end

(* Runs bats check in <work>/app with its output in <work>/check.log and the
   seconds it took in <work>/check.seconds: the exit status of the check *)
fn run_check {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): int = let
  var app : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, app)
  val () = bput_v(app, "/app")
  var repository : $B.builder_v = $B.create()
  val () = (if w.repository >= 0 then put_cfg(cfg, cfg_len, w.repository, repository) else ())
  var log : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, log)
  val () = bput_v(log, "/check.log")
  var secs : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, secs)
  val () = bput_v(secs, "/check.seconds")
  var project : $B.builder_v = $B.create()
  val () = bput_v(project, ".")
in
  run_sh("app=$1; prog=$2; repo=$3; log=$4; secs=$5; proj=$6; case $prog in */*) prog=$(cd \"$(dirname \"$prog\")\" && pwd)/$(basename \"$prog\") ;; esac; case $log in /*) ;; *) log=$PWD/$log ;; esac; case $secs in /*) ;; *) secs=$PWD/$secs ;; esac; case $repo in ''|/*) ;; *) repo=$PWD/$repo ;; esac; if [ -z \"${GIT_DIR:-}\" ]; then g=$(git -C \"$proj\" rev-parse --absolute-git-dir 2>/dev/null) && GIT_DIR=$g && export GIT_DIR; fi; s=$(date +%s); cd \"$app\" || exit 98; if [ -n \"$repo\" ]; then \"$prog\" check --repository \"$repo\"; else \"$prog\" check; fi > \"$log\" 2>&1; rc=$?; echo $(( $(date +%s) - s )) > \"$secs\"; exit $rc",
    $L.list_vt_cons(mk_arg(app), $L.list_vt_cons(cfg_arg(cfg, cfg_len, w.program), $L.list_vt_cons(mk_arg(repository),
    $L.list_vt_cons(mk_arg(log), $L.list_vt_cons(mk_arg(secs), $L.list_vt_cons(mk_arg(project), $L.list_vt_nil())))))))
end

(* The build and the module of <work>/app as the base check left them: the
   build from <work>/build-checked, the module from the project *)
fn restore_copy {cfg_cap:pos}{bv_m_cap:pos} {l:agz}{lx:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_m_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, bv_m: !$A.borrow(byte, lx, bv_m_cap), mlen: int mlen, hit: bool): void = let
  var work : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, work)
  var module : $B.builder_v = $B.create()
  val () = put_range(bv_m, mlen, 0, mlen, module)
  var project : $B.builder_v = $B.create()
  val () = bput_v(project, ".")
  var served : $B.builder_v = $B.create()
  val () = (if hit then bput_v(served, "hit") else bput_v(served, "run"))
  (* a memo hit ran no check, so the build is as the base check left it *)
  val _ = run_sh("if [ \"$4\" = run ]; then rm -rf \"$1/app/build\" && cp -a \"$1/build-checked\" \"$1/app/build\"; fi && cp -p \"$2/$3\" \"$1/app/$3\"",
    $L.list_vt_cons(mk_arg(work), $L.list_vt_cons(mk_arg(project), $L.list_vt_cons(mk_arg(module),
    $L.list_vt_cons(mk_arg(served), $L.list_vt_nil())))))
in end

(* ============================================================
   One fixture
   ============================================================ *)

val g_passed = ref<int>(0)
val g_failed = ref<int>(0)
val g_memo = ref<int>(0)

(* The length of the file <leaf> of the work directory (~1 when it is not
   there) *)
fn read_text_there {cfg_cap:pos} {l:agz}{sl:nat}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, leaf: string sl): int = let
  val @(ta, tn, readable) = read_file_text(work_file(cfg, cfg_len, w, leaf))
  val () = $A.free<byte>(ta)
in (if readable then tn else ~1) end

(* The file <leaf> of the work directory to the output *)
fn print_text_there {cfg_cap:pos} {l:agz}{sl:nat}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, leaf: string sl): void = let
  val @(ta, tn, _) = read_file_text(work_file(cfg, cfg_len, w, leaf))
  val @(fz, bv) = $A.freeze<byte>(ta)
  val () = (if tn > 0 then print_borrow(bv, 0, tn, tn) else ())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in end

(* A decimal number as text *)
fn say_failed_lines {lv_cap:pos} {l:agz}{llen:nat | llen <= lv_cap} (lv: !$A.borrow(byte, l, lv_cap), llen: int llen): void = let
  (* the first five lines of the log that name an error, as run.sh showed *)
  fun loop {lv_cap:pos} {len:nat | len <= lv_cap}{p:nat | p <= len} .<len - p>.
    (lv: !$A.borrow(byte, l, lv_cap), len: int len, p: int p, shown: xi): void =
    if p >= len then ()
    else if shown >= 5 then ()
    else let
      val e = line_end(lv, len, p, false)
      fun has_error {lv_cap:pos} {len:nat | len <= lv_cap}{q:nat | q <= len} .<len - q>.
        (lv: !$A.borrow(byte, l, lv_cap), len: int len, q: int q, e: xi): bool =
        if q >= len then false
        else if q >= e then false
        else if text_has(lv, len, q, "error") then true
        else has_error(lv, len, q + 1, e)
      val hit = has_error(lv, len, p, e)
      val () = (if hit then let
          val () = print_borrow(lv, p, e, len)
        in println! () end else ())
    in
      if e >= len then ()
      else loop(lv, len, e + 1, (if hit then shown + 1 else shown))
    end
in
  loop(lv, llen, 0, 0)
end

(* The member name mv[a, e) printed *)
fn say_member {mv_cap:pos} {lm:agz}{mv_len:nat | mv_len <= mv_cap}{a:nat | a <= mv_len}
  (mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: xi): void =
  print_borrow(mv, a, e, mv_len)

fn fail_member {mv_cap:pos} {lm:agz}{mv_len:nat | mv_len <= mv_cap}{a:nat | a <= mv_len}
  (mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: xi): void = let
  val () = !g_failed := !g_failed + 1
  val () = print! ("FAIL ")
in say_member(mv, mv_len, a, e) end

val g_wrote = ref<int>(0)
val g_left = ref<int>(0)

(* A reject fixture under --bless (fixtures bless): the expect its observed
   error gives, written to the fixture's expect unless the expect it has
   already passes the matcher against that error (left as it was, so a bless
   changes only what the PR's diff must show). The expect is never taken from
   the memo: the memo holds the log, and the new expect is made from the log
   at every run. Refused, and the run fails, when the check passed, or
   bless_in has a problem, or the expect it made does not pass the matcher. *)
fn bless_member {cfg_cap:pos}{mv_cap:pos}{lv_cap:pos}{xv_cap:pos}{sv_cap:pos}{fv_cap:pos}
  {l:agz}{lm:agz}{l1,l2,l3,l4:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  {llen:nat | llen <= lv_cap}{xlen:nat | xlen <= xv_cap}{slen:nat | slen <= sv_cap}{mlen:nat | mlen <= fv_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings,
   mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   lv: !$A.borrow(byte, l1, lv_cap), llen: int llen,
   xv: !$A.borrow(byte, l2, xv_cap), xlen: int xlen,
   sv: !$A.borrow(byte, l3, sv_cap), slen: int slen,
   fv: !$A.borrow(byte, l4, fv_cap), mlen: int mlen,
   at: int, rc: int, hit: bool, elapsed: int, package: bool): void = let
  var problem : $B.builder_v = $B.create()
  var out : $B.builder_v = $B.create()
  val () = (if rc = 0 then bput_v(problem, "it type-checks, so there is no error to write")
    else bless_in(lv, llen, sv, slen, fv, mlen, at, problem, out, package))
  val @(pa, pn) = $B.into_arr(problem)
  val @(oa, on) = $B.into_arr(out)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  (* the new expect against the log, and the old one *)
  var fresh : $B.builder_v = $B.create()
  val () = (if pn = 0 then judge(lv, llen, bv_o, on, sv, slen, fv, mlen, at, fresh, package) else ())
  var old : $B.builder_v = $B.create()
  val () = (if pn = 0 then judge(lv, llen, xv, xlen, sv, slen, fv, mlen, at, old, package) else ())
  val @(ga, gn) = $B.into_arr(fresh)
  val @(da, dn) = $B.into_arr(old)
  val @(fz_g, bv_g) = $A.freeze<byte>(ga)
  val marker = (if hit then " [memo]" else ""): string
  val () = (if pn > 0 then let
      val () = fail_member(mv, mv_len, a, e)
      val () = print! (": not blessed: ")
      val () = print_borrow(bv_p, 0, pn, pn)
      val () = println! ()
    in say_failed_lines(lv, llen) end
    else if gn > 0 then let
      val () = fail_member(mv, mv_len, a, e)
      val () = print! (": not blessed: the expect it would write does not pass: ")
      val () = print_borrow(bv_g, 0, gn, gn)
      val () = println! ()
    in say_failed_lines(lv, llen) end
    else if dn = 0 then let
      val () = !g_passed := !g_passed + 1
      val () = !g_left := !g_left + 1
      val () = (if hit then !g_memo := !g_memo + 1 else ())
      val () = print! ("left  ")
      val () = say_member(mv, mv_len, a, e)
    in println! (" (", elapsed, " s)", marker) end
    else let
      var content : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_o, 0, on, on, content)
      val written = path_write(fixture_path(cfg, cfg_len, w, mv, mv_len, a, e, "expect"), content)
    in
      if written then let
        val () = !g_passed := !g_passed + 1
        val () = !g_wrote := !g_wrote + 1
        val () = (if hit then !g_memo := !g_memo + 1 else ())
        val () = print! ("wrote ")
        val () = say_member(mv, mv_len, a, e)
      in println! (" (", elapsed, " s)", marker) end
      else let
        val () = fail_member(mv, mv_len, a, e)
      in println! (": not blessed: its expect cannot be written") end
    end)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
  val () = $A.drop<byte>(fz_g, bv_g)
  val () = $A.free<byte>($A.thaw<byte>(fz_g))
  val () = $A.free<byte>(da)
in end

(* ============================================================
   --list-affected (bats-lang/bats#570, keyword: list-affected)
   ============================================================ *)

(* The position after the "./" that begin bv[p, len) *)
fun skip_dot {bv_cap:pos} {l:agz}{len:nat | len <= bv_cap}{p:nat | p <= len} .<len - p>.
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, p: int p): [r:nat | p <= r; r <= len] int r =
  if p + 1 < len then
    (if peek(bv, p, len) = 46 && peek(bv, p + 1, len) = 47 then skip_dot(bv, len, p + 2) else p)
  else p

(* bv[0, len) as a path of the project: without a leading "./", and without the
   current directory cwd[0, cn) and its slash when it begins with them *)
fn norm_into {bv_cap:pos}{cc:pos} {l:agz}{lc:agz}{len:nat | len <= bv_cap}{cn:nat | cn <= cc}
  (bv: !$A.borrow(byte, l, bv_cap), len: int len, cwd: !$A.borrow(byte, lc, cc), cn: int cn,
   out: !$B.builder_v >> $B.builder_v): void = let
  val p0 = skip_dot(bv, len, 0)
  val p1 = (if cn > 0 then
      (if p0 + cn + 1 <= len then
        (if same_range(bv, len, p0, cwd, cn, 0, cn, 0) && byte_at(bv, len, p0 + cn) = 47 then p0 + cn + 1 else p0)
      else p0)
    else p0): [r:nat | r <= len] int r
in put_range(bv, len, p1, len, out) end

(* The path raw as norm_into writes it; consumes raw *)
fn norm_builder {cc:pos} {lc:agz}{cn:nat | cn <= cc}
  (raw: $B.builder_v, cwd: !$A.borrow(byte, lc, cc), cn: int cn): $B.builder_v = let
  val @(ra, rn) = $B.into_arr(raw)
  val @(fz, bv) = $A.freeze<byte>(ra)
  var out : $B.builder_v = $B.create()
  val () = norm_into(bv, rn, cwd, cn, out)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in out end

(* Whether a line of chg[0, clen), from p on, is exactly nv[0, n) *)
fun line_listed {chg_cap:pos}{nc:pos} {lg:agz}{ln:agz}{clen:nat | clen <= chg_cap}{p:nat | p <= clen}{n:nat | n <= nc} .<clen - p>.
  (chg: !$A.borrow(byte, lg, chg_cap), clen: int clen, p: int p, nv: !$A.borrow(byte, ln, nc), n: int n): bool = let
  val e = line_end(chg, clen, p, false)
in
  if e - p = n && n > 0 && same_range(chg, clen, p, nv, n, 0, n, 0) then true
  else if e >= clen then false
  else line_listed(chg, clen, next_line(chg, clen, e, false), nv, n)
end

(* Whether the path nb is a line of chg[0, clen); consumes nb *)
fn listed_builder {chg_cap:pos} {lg:agz}{clen:nat | clen <= chg_cap}
  (chg: !$A.borrow(byte, lg, chg_cap), clen: int clen, nb: $B.builder_v): bool = let
  val @(na, nn) = $B.into_arr(nb)
  val @(fz, nv) = $A.freeze<byte>(na)
  val r = line_listed(chg, clen, 0, nv, nn)
  val () = $A.drop<byte>(fz, nv)
in ($A.free<byte>($A.thaw<byte>(fz)); r) end

(* Whether the path kb[p, e) of a memo key is a changed path: the line chg[q, ...) of the
   changed paths is it, or is the module src/X.bats whose build/src/X.sats it is *)
fun read_matches {kb_cap:pos}{chg_cap:pos} {l:agz}{lg:agz}{len:nat | len <= kb_cap}{clen:nat | clen <= chg_cap}{p:nat}{e:nat | p <= e; e <= len}{q:nat | q <= clen} .<clen - q>.
  (kb: !$A.borrow(byte, l, kb_cap), len: int len, p: int p, e: int e,
   chg: !$A.borrow(byte, lg, chg_cap), clen: int clen, q: int q): bool = let
  val f = line_end(chg, clen, q, false)
  val same = (f - q = e - p && e - p > 0 && same_range(kb, len, p, chg, clen, q, e - p, 0)): bool
  val built = (if f - q > 5 then
      (if f - q + 6 = e - p then (text_has(chg, clen, f - 5, ".bats") && text_has(kb, len, p, "build/")
        && text_has(kb, len, e - 5, ".sats") && same_range(kb, len, p + 6, chg, clen, q, f - q - 5, 0)) else false)
    else false): bool
in
  if same || built then true
  else if f >= clen then false
  else read_matches(kb, len, p, e, chg, clen, next_line(chg, clen, f, false))
end

(* Whether a path of the key kb[0, len), from line p to its rule "--", is a changed path *)
fun reads_changed {kb_cap:pos}{chg_cap:pos} {l:agz}{lg:agz}{len:nat | len <= kb_cap}{clen:nat | clen <= chg_cap}{p:nat | p <= len} .<len - p>.
  (kb: !$A.borrow(byte, l, kb_cap), len: int len, p: int p, chg: !$A.borrow(byte, lg, chg_cap), clen: int clen): bool = let
  val e = line_end(kb, len, p, false)
in
  if e - p = 2 && text_has(kb, len, p, "--") then false
  else if clen > 0 && read_matches(kb, len, p, e, chg, clen, 0) then true
  else if e >= len then false
  else reads_changed(kb, len, next_line(kb, len, e, false), chg, clen)
end

(* Whether one of the fixture's own files (file, before, snippet.bats, expect) or its module is a
   changed path *)
fn own_changed {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos}{chg_cap:pos}{cc:pos} {l:agz}{lm:agz}{lx:agz}{lg:agz}{lc:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}{clen:nat | clen <= chg_cap}{cn:nat | cn <= cc}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen,
   chg: !$A.borrow(byte, lg, chg_cap), clen: int clen, cwd: !$A.borrow(byte, lc, cc), cn: int cn): bool = let
  var module : $B.builder_v = $B.create()
  val () = put_range(bv_f, mlen, 0, mlen, module)
in
  listed_builder(chg, clen, norm_builder(module, cwd, cn))
  || listed_builder(chg, clen, norm_builder(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "file"), cwd, cn))
  || listed_builder(chg, clen, norm_builder(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "before"), cwd, cn))
  || listed_builder(chg, clen, norm_builder(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "snippet.bats"), cwd, cn))
  || listed_builder(chg, clen, norm_builder(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "expect"), cwd, cn))
end

(* Whether the memo holds its mark: a directory that does not, or is not there, holds no entry a
   run would serve or a listing would read (memo_ready marks it before the first entry is
   written), so no fixture can be found in it (list-affected keyword) *)
fn memo_marked {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): bool = let
  var md : $B.builder_v = $B.create()
  val have_dir = memo_dir_into(cfg, cfg_len, w, md)
  val @(ma, mn) = $B.into_arr(md)
  val @(fz_m, bv_m) = $A.freeze<byte>(ma)
  val marked = (have_dir && path_exists(memo_plus(bv_m, mn, "/.bats-fixtures-memo"))): bool
  val () = $A.drop<byte>(fz_m, bv_m)
in ($A.free<byte>($A.thaw<byte>(fz_m)); marked) end

(* In the app (the current directory), the snippet in: whether the fixture's memo entry (its key
   as the run would ask for it) reads a changed path; true when there is no entry, or it is not
   whole (it cannot be known, so it is listed) *)
fn list_in_app {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos}{chg_cap:pos} {l:agz}{lm:agz}{lx:agz}{lg:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}{clen:nat | clen <= chg_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen, chg: !$A.borrow(byte, lg, chg_cap), clen: int clen): bool = let
  var md0 : $B.builder_v = $B.create()
  val have_dir = memo_dir_into(cfg, cfg_len, w, md0)
  val md = md0
in
  if ~have_dir then let val () = $B.builder_free(md) in true end
  else let
    var t0 : $B.builder_v = $B.create()
    val ok = key_text(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, t0)
    val t = t0
  in
    if ~ok then let
      val () = $B.builder_free(t)
      val () = $B.builder_free(md)
    in true end
    else let
      val @(ta, tn) = $B.into_arr(t)
      val @(fz_t, bv_t) = $A.freeze<byte>(ta)
      var kh : $B.builder_v = $B.create()
      val () = put_sha_range(bv_t, tn, 0, tn, kh)
      val @(ka, kn) = $B.into_arr(kh)
      val @(fz_k, bv_k) = $A.freeze<byte>(ka)
      val @(ma, mn) = $B.into_arr(md)
      val @(fz_m, bv_m) = $A.freeze<byte>(ma)
      val @(ya, yn, yok) = path_read(entry_path(bv_m, mn, bv_k, kn, ".key"))
      val @(fz_y, bv_y) = $A.freeze<byte>(ya)
      val whole = (yok && path_exists(entry_path(bv_m, mn, bv_k, kn, ".res"))
        && text_has(bv_y, yn, 0, "bats-memo 1\n")): bool
      val affected = (if whole then reads_changed(bv_y, yn, 0, chg, clen) else true): bool
      val () = $A.drop<byte>(fz_y, bv_y)
      val () = $A.free<byte>($A.thaw<byte>(fz_y))
      val () = $A.drop<byte>(fz_m, bv_m)
      val () = $A.free<byte>($A.thaw<byte>(fz_m))
      val () = $A.drop<byte>(fz_k, bv_k)
      val () = $A.free<byte>($A.thaw<byte>(fz_k))
      val () = $A.drop<byte>(fz_t, bv_t)
      val () = $A.free<byte>($A.thaw<byte>(fz_t))
    in affected end
  end
end

(* Whether the fixture is reached by the changed paths chg[0, clen): one of its own files or its
   module is one, or its memo entry reads one, or it has no entry. The snippet is put into the
   app's module for the key (as a run does) and the module put back. *)
fn list_member {cfg_cap:pos}{mv_cap:pos}{bv_f_cap:pos}{chg_cap:pos}{cc:pos} {l:agz}{lm:agz}{lx:agz}{lg:agz}{lc:agz}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}{cfg_len:nat | cfg_len <= cfg_cap}{mlen:nat | mlen <= bv_f_cap}{clen:nat | clen <= chg_cap}{cn:nat | cn <= cc}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_f: !$A.borrow(byte, lx, bv_f_cap), mlen: int mlen, at: int,
   chg: !$A.borrow(byte, lg, chg_cap), clen: int clen, cwd: !$A.borrow(byte, lc, cc), cn: int cn): bool =
  if own_changed(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, chg, clen, cwd, cn) then true
  (* no memo to read: the entry cannot be found, so it is listed, with no snippet put in (list-affected keyword, #657) *)
  else if ~memo_marked(cfg, cfg_len, w) then true
  else let
    val spliced = splice_snippet(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, at)
    var here0 : $B.builder_v = $B.create()
    val () = cwd_into(here0)
    val here = here0
    var back0 : $B.builder_v = $B.create()
    val () = cwd_into(back0)
    val back = back0
    var app0 : $B.builder_v = $B.create()
    val () = put_cfg(cfg, cfg_len, w.work, app0)
    val () = bput_v(app0, "/app")
    val app = app0
    val known = ($B.length(here) > 0): bool
    val inside = (if known then chdir_path(app) else let val () = $B.builder_free(app) in false end): bool
    val () = $B.builder_free(here)
    val r = (if spliced <> 0 then true else if inside then list_in_app(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, chg, clen) else true): bool
    val _ = (if inside then chdir_path(back) else let val () = $B.builder_free(back) in false end)
    val () = restore_copy(cfg, cfg_len, w, bv_f, mlen, true)
  in r end

(* What the check of a fixture said, judged and printed: the check's status
   rc (from the memo when hit) and its log in <work>/check.log; xv is the
   fixture's expect, sv the source its lines are counted in (from line at of
   the module fv[0, mlen)) *)
fn say_verdict {cfg_cap:pos}{mv_cap:pos}{xv_cap:pos}{sv_cap:pos}{fv_cap:pos}
  {l:agz}{lm:agz}{l2,l3,l4:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  {xlen:nat | xlen <= xv_cap}{slen:nat | slen <= sv_cap}{mlen:nat | mlen <= fv_cap}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings,
   mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   bv_x: !$A.borrow(byte, l2, xv_cap), xlen: int xlen,
   bv_s: !$A.borrow(byte, l3, sv_cap), slen: int slen,
   bv_f: !$A.borrow(byte, l4, fv_cap), mlen: int mlen,
   at: int, is_accept: bool, is_bless: bool, rc: int, hit: bool, package: bool): void = let
      val elapsed = read_elapsed(cfg, cfg_len, w)
      val stale = (read_text_there(cfg, cfg_len, w, "check.stale") > 0): bool
      val marker = (if hit then " [memo]" else ""): string
      val @(la, llen, log_read) = read_file_text(log_path(cfg, cfg_len, w))
      val @(fz_l, bv_l) = $A.freeze<byte>(la)
      val () = (if stale then let
          val () = fail_member(mv, mv_len, a, e)
          val () = print! (": ")
        in print_text_there(cfg, cfg_len, w, "check.stale") end
        else if ~log_read then let
          val () = fail_member(mv, mv_len, a, e)
        in println! (": the check's log cannot be read") end
        else if is_accept then
          (if rc = 0 then let
              val () = !g_passed := !g_passed + 1
              val () = (if hit then !g_memo := !g_memo + 1 else ())
              val () = print! ("ok   ")
              val () = say_member(mv, mv_len, a, e)
            in println! (" (", elapsed, " s)", marker) end
          else let
              val () = fail_member(mv, mv_len, a, e)
              val () = println! (": should type-check")
            in say_failed_lines(bv_l, llen) end)
        else if is_bless then
          bless_member(cfg, cfg_len, w, mv, mv_len, a, e, bv_l, llen, bv_x, xlen, bv_s, slen, bv_f, mlen, at, rc, hit, elapsed, package)
        else
          (if rc = 0 then let
              val () = fail_member(mv, mv_len, a, e)
            in println! (": should be rejected") end
          else let
              var problem : $B.builder_v = $B.create()
              val () = judge(bv_l, llen, bv_x, xlen, bv_s, slen, bv_f, mlen, at, problem, package)
              val @(pa2, pl2) = $B.into_arr(problem)
              val @(fz_q, bv_q) = $A.freeze<byte>(pa2)
              val () = (if pl2 > 0 then let
                  val () = fail_member(mv, mv_len, a, e)
                  val () = print! (": rejected, but not as its expect says: ")
                  val () = print_borrow(bv_q, 0, pl2, pl2)
                  val () = println! ()
                in say_failed_lines(bv_l, llen) end
                else let
                  val () = !g_passed := !g_passed + 1
                  val () = (if hit then !g_memo := !g_memo + 1 else ())
                  val () = print! ("ok   ")
                  val () = say_member(mv, mv_len, a, e)
                in println! (" (", elapsed, " s)", marker) end)
              val () = $A.drop<byte>(fz_q, bv_q)
              val () = $A.free<byte>($A.thaw<byte>(fz_q))
            in () end))
      val () = $A.drop<byte>(fz_l, bv_l)
in $A.free<byte>($A.thaw<byte>(fz_l)) end

(* Runs the fixture whose name is mv[a, e) (accept/<name> or reject/<name>),
   a snippet, in the checked copy, and says how it went *)
fn run_snippet_member {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e): void = let
  val is_accept = text_has(mv, e, a, "accept/")
  val is_bless = (case+ w.mode of
    | FixturesBless() => true
    | FixturesVerify() => false
    | FixturesList() => false): bool
  val is_list = (case+ w.mode of
    | FixturesList() => true
    | FixturesBless() => false
    | FixturesVerify() => false): bool
  (* the module and the line the snippet goes before *)
  val @(fa, flen, file_read) = read_file_text(fixture_path(cfg, cfg_len, w, mv, mv_len, a, e, "file"))
  val @(ba, blen1, before_read) = read_file_text(fixture_path(cfg, cfg_len, w, mv, mv_len, a, e, "before"))
  val @(sa, slen, snippet_read) = read_file_text(fixture_path(cfg, cfg_len, w, mv, mv_len, a, e, "snippet.bats"))
  val @(xa, xlen, expect_read) = read_file_text(fixture_path(cfg, cfg_len, w, mv, mv_len, a, e, "expect"))
  (* `file`, as expect.py reads it, stripped (moved down in its array, so
     the module's name is fa[0, mlen)) *)
  val fstart = lead_blank(fa, flen, 0)
  val fstop = trail_blank(fa, flen, fstart, flen)
  val mlen = fstop - fstart
  val () = shift_down(fa, fstart, mlen, 0)
  val @(fz_f, bv_f) = $A.freeze<byte>(fa)
  val @(fz_b, bv_b) = $A.freeze<byte>(ba)
  val @(fz_s, bv_s) = $A.freeze<byte>(sa)
  val @(fz_x, bv_x) = $A.freeze<byte>(xa)
  (* `before`, as the shell reads it, without its trailing line feeds *)
  val blen = trim_feeds(bv_b, blen1)
  val missing = (~file_read || ~before_read || ~snippet_read || (~expect_read && ~is_accept && ~is_bless)): bool
in
  if missing then let
    (* listing: what cannot be read cannot be known, so it is listed *)
    val () = (if is_list then let
        val () = say_member(mv, mv_len, a, e)
      in println! () end
      else let
        val () = fail_member(mv, mv_len, a, e)
      in println! (": a file of the fixture (file, before, snippet.bats, expect) cannot be read") end)
    val () = $A.drop<byte>(fz_f, bv_f)
    val () = $A.free<byte>($A.thaw<byte>(fz_f))
    val () = $A.drop<byte>(fz_b, bv_b)
    val () = $A.free<byte>($A.thaw<byte>(fz_b))
    val () = $A.drop<byte>(fz_s, bv_s)
    val () = $A.free<byte>($A.thaw<byte>(fz_s))
    val () = $A.drop<byte>(fz_x, bv_x)
    val () = $A.free<byte>($A.thaw<byte>(fz_x))
  in () end
  else let
    (* the module of the fixture is bv_f[0, mlen) *)
    (* the module of the checked copy, to find the line in *)
    val @(pa, pa_len) = $B.into_arr(app_module_path(cfg, cfg_len, w, bv_f, mlen, "app"))
    val @(fz_p, bv_p) = $A.freeze<byte>(pa)
    val at = (case+ read_whole_m(bv_p, pa_len) of
      | ~whole_err(_) => ~1
      | ~whole_ok(ar, piece, pm, pn) => let
          val @(fz_pc, bv_pc) = $A.freeze<byte>(piece)
          (* the module may be larger than a text; find_line reads it
             through peek, which is bounded by the array it is given *)
          val r = find_module_line(bv_pc, pm, pn, bv_b, blen)
          val () = $A.drop<byte>(fz_pc, bv_pc)
          val () = whole_free(ar, $A.thaw<byte>(fz_pc))
        in r end): int
  in
    if at <= 0 then let
      val () = (if is_list then let
          val () = say_member(mv, mv_len, a, e)
        in println! () end
        else let
          val () = fail_member(mv, mv_len, a, e)
        in (if at < 0 then println! (": the module ", "cannot be read in the checked copy") else let
          val () = print! (": no line \"")
          val () = print_borrow(bv_b, 0, blen, blen)
          val () = print! ("\" in ")
          val () = print_borrow(bv_f, 0, mlen, mlen)
        in println! () end) end)
      val () = $A.drop<byte>(fz_f, bv_f)
      val () = $A.free<byte>($A.thaw<byte>(fz_f))
      val () = $A.drop<byte>(fz_p, bv_p)
      val () = $A.free<byte>($A.thaw<byte>(fz_p))
      val () = $A.drop<byte>(fz_b, bv_b)
      val () = $A.free<byte>($A.thaw<byte>(fz_b))
      val () = $A.drop<byte>(fz_s, bv_s)
      val () = $A.free<byte>($A.thaw<byte>(fz_s))
      val () = $A.drop<byte>(fz_x, bv_x)
      val () = $A.free<byte>($A.thaw<byte>(fz_x))
    in () end
    else if is_list then let
      val () = $A.drop<byte>(fz_p, bv_p)
      val () = $A.free<byte>($A.thaw<byte>(fz_p))
      val @(ca, clen, _) = path_read(work_text(cfg, cfg_len, w, "changed"))
      val @(fz_c, bv_c) = $A.freeze<byte>(ca)
      var cw : $B.builder_v = $B.create()
      val () = cwd_into(cw)
      val @(wa, wn) = $B.into_arr(cw)
      val @(fz_w, bv_w) = $A.freeze<byte>(wa)
      val reached = list_member(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, at, bv_c, clen, bv_w, wn)
      val () = (if reached then let
          val () = say_member(mv, mv_len, a, e)
        in println! () end else ())
      val () = $A.drop<byte>(fz_w, bv_w)
      val () = $A.free<byte>($A.thaw<byte>(fz_w))
      val () = $A.drop<byte>(fz_c, bv_c)
      val () = $A.free<byte>($A.thaw<byte>(fz_c))
      val () = $A.drop<byte>(fz_f, bv_f)
      val () = $A.free<byte>($A.thaw<byte>(fz_f))
      val () = $A.drop<byte>(fz_b, bv_b)
      val () = $A.free<byte>($A.thaw<byte>(fz_b))
      val () = $A.drop<byte>(fz_s, bv_s)
      val () = $A.free<byte>($A.thaw<byte>(fz_s))
      val () = $A.drop<byte>(fz_x, bv_x)
      val () = $A.free<byte>($A.thaw<byte>(fz_x))
    in () end
    else let
      val () = $A.drop<byte>(fz_p, bv_p)
      val () = $A.free<byte>($A.thaw<byte>(fz_p))
      (* put the snippet in and ask the memo; on a miss run the check and
         keep what it said; then read what it said *)
      val () = memo_clear(cfg, cfg_len, w)
      val spliced = splice_snippet(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, at)
      val probed = (if spliced = 0 then memo_probe(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, is_accept) else spliced): int
      val hit = (probed = 0 || probed = 1): bool
      val rc = (if hit then probed
        else if probed = 100 then let
          val ran = run_check(cfg, cfg_len, w)
          val () = memo_store(cfg, cfg_len, w, mv, mv_len, a, e, bv_f, mlen, is_accept, ran)
        in ran end
        else probed): int
      val () = say_verdict(cfg, cfg_len, w, mv, mv_len, a, e, bv_x, xlen, bv_s, slen, bv_f, mlen, at, is_accept, is_bless, rc, hit, false)
      val () = restore_copy(cfg, cfg_len, w, bv_f, mlen, hit)
      val () = $A.drop<byte>(fz_f, bv_f)
      val () = $A.free<byte>($A.thaw<byte>(fz_f))
      val () = $A.drop<byte>(fz_b, bv_b)
      val () = $A.free<byte>($A.thaw<byte>(fz_b))
      val () = $A.drop<byte>(fz_s, bv_s)
      val () = $A.free<byte>($A.thaw<byte>(fz_s))
      val () = $A.drop<byte>(fz_x, bv_x)
      val () = $A.free<byte>($A.thaw<byte>(fz_x))
    in () end
  end
end

(* ============================================================
   A fixture that is a package (bats-lang/bats#543, keyword: package fixture)

     <dir>/accept/<name>/  bats.toml, src/bin/<bin>.bats
     <dir>/reject/<name>/  bats.toml, src/bin/<bin>.bats, expect

   A bin of its own that depends on the package under test and calls its
   public API from outside, as arith's, sha256's and array's tests/static
   are. The project (its copy in <work>/app) is uploaded once a run to a
   scratch copy of the repository (<work>/repo), with no other archive of
   the package left in it, as their tests/static/run.sh does; each fixture
   is copied to <work>/pkg, locked (bats lock --dev) and built (bats build
   --only debug --only native). The expect is judged as a snippet's, its
   lines those of src/bin/<bin>.bats. The memo's key is every file of the
   fixture but its expect, the lock's other packages, every source of the
   upload (bats.toml and src/) and the toolchain's stamp, each by sha256.
   ============================================================ *)

(* Whether the run uploaded the project: 0 not yet, 1 it did, 2 it could not *)
val g_package = ref<int>(0)

(* Whether the fixture mv[a, e) is a package: a bats.toml and no snippet.bats *)
fn is_package_fixture {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e): bool =
  path_exists(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "bats.toml"))
  && ~path_exists(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "snippet.bats"))

(* The scratch repository: --repository (else BATS_REPOSITORY) copied to
   <work>/repo, the app's bats.toml and src/ recorded in a git of their own
   (<work>/upsrc: bats upload refuses a dirty tree, and a fixture run edits
   none of the project's files) and uploaded to <work>/up, and put in the
   scratch repository in place of every archive of the package; the
   package's name to <work>/pkg.name, the upload's sources (bats.toml and
   src/, a path a line) to <work>/pkg.sources, what failed to
   <work>/upload.log. The system copies trees (the file package has no copy:
   fixtures-memo.md) and bats upload makes the archive. 0 when it is ready *)
fn package_upload {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): int = let
  var work : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, work)
  var repository : $B.builder_v = $B.create()
  val () = (if w.repository >= 0 then put_cfg(cfg, cfg_len, w.repository, repository) else ())
in
  run_sh("w=$1; prog=$2; repo=$3; log=$w/upload.log; : > \"$log\" || exit 98; case $prog in */*) prog=$(cd \"$(dirname \"$prog\")\" && pwd)/$(basename \"$prog\") ;; esac; [ -n \"$repo\" ] || repo=${BATS_REPOSITORY:-}; if [ -z \"$repo\" ]; then echo 'a fixture that is a package needs the package repository: --repository <dir> or BATS_REPOSITORY' > \"$log\"; exit 1; fi; case $repo in /*) ;; *) repo=$PWD/$repo ;; esac; rm -rf \"$w/repo\" \"$w/up\" \"$w/upsrc\" && mkdir -p \"$w/repo\" \"$w/up\" \"$w/upsrc\" || exit 98; (cd \"$repo\" && tar cf - --exclude=./.git .) | (cd \"$w/repo\" && tar xf -) || { echo \"the repository $repo cannot be copied\" > \"$log\"; exit 1; }; cp -R \"$w/app/bats.toml\" \"$w/app/src\" \"$w/upsrc/\" && printf 'build/\\ndocs/\\n' > \"$w/upsrc/.gitignore\" || exit 98; unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR; cd \"$w/upsrc\" && { git init -q . && git -c core.hooksPath=/dev/null add -A && git -c user.name=bats -c user.email=bats@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m 'bats fixtures'; } > \"$log\" 2>&1 || { echo 'git cannot record the sources to upload' >> \"$log\"; exit 1; }; \"$prog\" upload --repository \"$w/up\" > \"$log\" 2>&1 || exit 1; a=$(cd \"$w/up\" && find . -type f -name '*.bats'); n=$(dirname \"$a\"); n=${n#./}; if [ -z \"$a\" ] || [ ! -f \"$w/up/$a\" ] || [ \"$n\" = . ]; then echo 'bats upload left no one archive' >> \"$log\"; exit 1; fi; printf '%s\\n' \"$n\" > \"$w/pkg.name\" && rm -rf \"$w/repo/$n\" && mkdir -p \"$w/repo/$n\" && cp \"$w/up/$n\"/* \"$w/repo/$n/\" && cd \"$w/upsrc\" && find bats.toml src -type f | LC_ALL=C sort > \"$w/pkg.sources\"",
    $L.list_vt_cons(mk_arg(work), $L.list_vt_cons(cfg_arg(cfg, cfg_len, w.program), $L.list_vt_cons(mk_arg(repository),
    $L.list_vt_nil()))))
end

(* The fixture mv[a, e) copied to <work>/pkg and locked against the scratch
   repository: its bin to <work>/pkg.bin (src/bin/<bin>.bats), its files but
   the expect to <work>/pkg.files (a path a line, from ./), the lock's lines
   of the other packages to <work>/pkg.deps, the lock's output to
   <work>/check.log. 0 when it is locked, 1 when the lock failed (the log
   says why), 96 when it has not exactly one src/bin/*.bats, 98 when it
   cannot be copied *)
fn package_stage {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e): int = let
  var work : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, work)
in
  run_sh("w=$1; prog=$2; fix=${3%/}; case $prog in */*) prog=$(cd \"$(dirname \"$prog\")\" && pwd)/$(basename \"$prog\") ;; esac; rm -rf \"$w/pkg\" \"$w/pkg.bin\" \"$w/pkg.files\" \"$w/pkg.deps\" && cp -R \"$fix\" \"$w/pkg\" && cd \"$w/pkg\" || exit 98; set -- src/bin/*.bats; if [ $# != 1 ] || [ ! -f \"$1\" ]; then exit 96; fi; printf '%s' \"$1\" > \"$w/pkg.bin\" && find . -type f ! -path ./expect | LC_ALL=C sort > \"$w/pkg.files\" || exit 98; s=$(date +%s); \"$prog\" lock --dev --repository \"$w/repo\" > \"$w/pkg.lock.log\" 2>&1; rc=$?; echo $(( $(date +%s) - s )) > \"$w/check.seconds\"; if [ $rc != 0 ]; then cp \"$w/pkg.lock.log\" \"$w/check.log\"; exit 1; fi; awk -v n=\"$(cat \"$w/pkg.name\")\" '$1 != n' bats.lock > \"$w/pkg.deps\" || exit 98",
    $L.list_vt_cons(mk_arg(work), $L.list_vt_cons(cfg_arg(cfg, cfg_len, w.program),
    $L.list_vt_cons(mk_arg(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "")), $L.list_vt_nil()))))
end

(* bats build --only debug --only native of <work>/pkg, its output after the
   lock's in <work>/check.log and its seconds in <work>/check.seconds: its
   exit status *)
fn package_build {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): int = let
  var work : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, work)
in
  run_sh("w=$1; prog=$2; case $prog in */*) prog=$(cd \"$(dirname \"$prog\")\" && pwd)/$(basename \"$prog\") ;; esac; s=$(date +%s); cd \"$w/pkg\" || exit 98; \"$prog\" build --only debug --only native --repository \"$w/repo\" > \"$w/check.log\" 2>&1; rc=$?; echo $(( $(date +%s) - s )) > \"$w/check.seconds\"; exit $rc",
    $L.list_vt_cons(mk_arg(work), $L.list_vt_cons(cfg_arg(cfg, cfg_len, w.program), $L.list_vt_nil())))
end

(* For each line of lv[p, len) that is not empty, "<tag> <line> <the sha256
   of the file base[0, bn) followed by the line>" and a line feed appended to
   t; whether every file could be read (package fixture) *)
fun hash_lines {lv_cap:pos}{bv_cap:pos} {l:agz}{lb:agz}{sl:nat}{len:nat | len <= lv_cap}{p:nat | p <= len}{bn:nat | bn <= bv_cap} .<len - p>.
  (lv: !$A.borrow(byte, l, lv_cap), len: int len, p: int p, base: !$A.borrow(byte, lb, bv_cap), bn: int bn,
   tag: string sl, t: !$B.builder_v >> $B.builder_v, ok: bool): bool = let
  val e = line_end(lv, len, p, false)
  val ok2 = (if e > p then let
      val () = bput_v(t, tag)
      val () = put_char_v(t, 32)
      val () = put_range(lv, len, p, e, t)
      val () = put_char_v(t, 32)
      var path : $B.builder_v = $B.create()
      val () = copy_to_builder_v(base, 0, bn, bn, path)
      val () = put_range(lv, len, p, e, path)
      val hashed = path_sha(path, t)
      val () = put_char_v(t, 10)
    in ok && hashed end
    else ok): bool
in
  if e >= len then ok2 else hash_lines(lv, len, next_line(lv, len, e, false), base, bn, tag, t, ok2)
end

(* The text of a package fixture's key, appended to t (package fixture): its
   bin, each of its files but the expect (pkg.files, as the fixture holds
   them), the lock's other packages (pkg.deps: name, version and sha256 of
   each archive), each source of the upload (pkg.sources, as the app holds
   them) and the app's build/.bats_stamp (bats, patsopt, the C compiler, the
   libraries and the linker), each by sha256. The archive itself is not
   digested: bats upload writes the docs and zip their times, so its bytes
   change at each run with the same sources. false when a file cannot be
   read *)
fn package_key_text {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   t: !$B.builder_v >> $B.builder_v): bool = let
  val () = bput_v(t, "bats-fixture-key 3 package\nbin ")
  val @(ba, bn, b_read) = path_read(work_text(cfg, cfg_len, w, "pkg.bin"))
  val @(fz_b, bv_b) = $A.freeze<byte>(ba)
  val () = put_range(bv_b, bn, 0, bn, t)
  val () = put_char_v(t, 10)
  val @(fa, fl, f_read) = path_read(work_text(cfg, cfg_len, w, "pkg.files"))
  val @(fz_f, bv_f) = $A.freeze<byte>(fa)
  val @(da, dn) = $B.into_arr(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, ""))
  val @(fz_d, bv_d) = $A.freeze<byte>(da)
  val files_ok = (if f_read && fl > 0 then hash_lines(bv_f, fl, 0, bv_d, dn, "fixture", t, true) else false): bool
  val () = bput_v(t, "deps ")
  val deps_ok = path_sha(work_text(cfg, cfg_len, w, "pkg.deps"), t)
  val () = put_char_v(t, 10)
  val @(sa, sl, s_read) = path_read(work_text(cfg, cfg_len, w, "pkg.sources"))
  val @(fz_s, bv_s) = $A.freeze<byte>(sa)
  val @(pa, pn) = $B.into_arr(work_text(cfg, cfg_len, w, "app/"))
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val sources_ok = (if s_read && sl > 0 then hash_lines(bv_s, sl, 0, bv_p, pn, "source", t, true) else false): bool
  val () = bput_v(t, "stamp ")
  val stamp_ok = path_sha(work_text(cfg, cfg_len, w, "app/build/.bats_stamp"), t)
  val () = put_char_v(t, 10)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  val () = $A.drop<byte>(fz_s, bv_s)
  val () = $A.free<byte>($A.thaw<byte>(fz_s))
  val () = $A.drop<byte>(fz_d, bv_d)
  val () = $A.free<byte>($A.thaw<byte>(fz_d))
  val () = $A.drop<byte>(fz_f, bv_f)
  val () = $A.free<byte>($A.thaw<byte>(fz_f))
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in b_read && bn > 0 && files_ok && deps_ok && sources_ok && stamp_ok end

(* Looks the staged package fixture up in the memo: 100 when it must be
   built, else the status the build had, served (lookup); the key to
   <work>/memo.key and its text to <work>/memo.closure for the store *)
fn package_probe {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e,
   is_accept: bool): int = let
  var md0 : $B.builder_v = $B.create()
  val have_dir = memo_dir_into(cfg, cfg_len, w, md0)
  val md = md0
in
  if ~have_dir then let val () = $B.builder_free(md) in 100 end
  else let
    var t0 : $B.builder_v = $B.create()
    val ok = package_key_text(cfg, cfg_len, w, mv, mv_len, a, e, t0)
    val t = t0
  in
    if ~ok then let
      val () = $B.builder_free(t)
      val () = $B.builder_free(md)
    in 100 end
    else let
      val @(ta, tn) = $B.into_arr(t)
      val @(fz_t, bv_t) = $A.freeze<byte>(ta)
      var kh : $B.builder_v = $B.create()
      val () = put_sha_range(bv_t, tn, 0, tn, kh)
      val @(ka, kn) = $B.into_arr(kh)
      val @(fz_k, bv_k) = $A.freeze<byte>(ka)
      var kc : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_k, 0, 64, kn, kc)
      val () = put_char_v(kc, 10)
      val _ = path_write(work_text(cfg, cfg_len, w, "memo.key"), kc)
      var kt : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_t, 0, tn, tn, kt)
      val _ = path_write(work_text(cfg, cfg_len, w, "memo.closure"), kt)
      var ku : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_k, 0, 64, kn, ku)
      val () = used_add(cfg, cfg_len, w, ku)
      val @(ma, mn) = $B.into_arr(md)
      val @(fz_m, bv_m) = $A.freeze<byte>(ma)
      val cold = (w.cold <> 0 || is_cold()): bool
      val st = lookup(cfg, cfg_len, w, is_accept, cold, true, bv_m, mn, bv_k, kn)
      val () = $A.drop<byte>(fz_m, bv_m)
      val () = $A.free<byte>($A.thaw<byte>(fz_m))
      val () = $A.drop<byte>(fz_k, bv_k)
      val () = $A.free<byte>($A.thaw<byte>(fz_k))
      val () = $A.drop<byte>(fz_t, bv_t)
      val () = $A.free<byte>($A.thaw<byte>(fz_t))
    in st end
  end
end

(* What the build of a package fixture said, audited and kept: the log with
   <work>/pkg's physical path written /app/, as the build printed it, so a
   run in another work directory reads the same log (package fixture) *)
fn package_store {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings,
  is_accept: bool, status: int): void = let
  var back0 : $B.builder_v = $B.create()
  val () = cwd_into(back0)
  val back = back0
  val known = ($B.length(back) > 0): bool
  val inside = (if known then chdir_path(work_text(cfg, cfg_len, w, "pkg")) else false): bool
  var pb : $B.builder_v = $B.create()
  val () = (if inside then cwd_into(pb) else let
      val () = put_cfg(cfg, cfg_len, w.work, pb)
    in bput_v(pb, "/pkg") end)
  val () = put_char_v(pb, 47)
  val _ = (if inside then chdir_path(back) else let val () = $B.builder_free(back) in false end)
in store_core(cfg, cfg_len, w, is_accept, status, pb, path_exists(work_text(cfg, cfg_len, w, "memo.closure"))) end

(* Runs the package fixture mv[a, e) and says how it went (package fixture).
   A listing (--list-affected) lists it: its key holds the upload of the
   whole project, which only a run makes, so what it reads cannot be known
   (fail closed) *)
fn run_package_member {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e): void = let
  val is_accept = text_has(mv, e, a, "accept/")
  val is_bless = (case+ w.mode of
    | FixturesBless() => true
    | FixturesVerify() => false
    | FixturesList() => false): bool
  val is_list = (case+ w.mode of
    | FixturesList() => true
    | FixturesBless() => false
    | FixturesVerify() => false): bool
in
  if is_list then let
    val () = say_member(mv, mv_len, a, e)
  in println! () end
  else if ~is_accept && ~is_bless && ~path_exists(fixture_text(cfg, cfg_len, w, mv, mv_len, a, e, "expect")) then let
    val () = fail_member(mv, mv_len, a, e)
  in println! (": a file of the fixture (bats.toml, src/bin/<bin>.bats, expect) cannot be read") end
  else let
    val () = memo_clear(cfg, cfg_len, w)
    (* the upload, once a run, at its first package fixture *)
    val () = (if !g_package = 0 then !g_package := (if package_upload(cfg, cfg_len, w) = 0 then 1 else 2) else ())
  in
    if !g_package <> 1 then let
      val () = fail_member(mv, mv_len, a, e)
      val () = println! (": the project cannot be uploaded to a scratch repository:")
    in print_text_there(cfg, cfg_len, w, "upload.log") end
    else let
      val staged = package_stage(cfg, cfg_len, w, mv, mv_len, a, e)
    in
      if staged = 96 then let
        val () = fail_member(mv, mv_len, a, e)
      in println! (": it does not have exactly one src/bin/<bin>.bats") end
      else if staged <> 0 && staged <> 1 then let
        val () = fail_member(mv, mv_len, a, e)
      in println! (": it cannot be copied into the work directory") end
      else let
        (* a lock that failed is the check's failure, its log the lock's; it is not kept *)
        val probed = (if staged = 0 then package_probe(cfg, cfg_len, w, mv, mv_len, a, e, is_accept) else 100): int
        val hit = (probed = 0 || probed = 1): bool
        val rc = (if hit then probed
          else if staged = 1 then 1
          else let
            val ran = package_build(cfg, cfg_len, w)
            val () = package_store(cfg, cfg_len, w, is_accept, ran)
          in ran end): int
        (* the bin's path and source, as the copy holds them, and the expect *)
        val @(fa, flen, f_read) = path_read(work_text(cfg, cfg_len, w, "pkg.bin"))
        val @(fz_f, bv_f) = $A.freeze<byte>(fa)
        var sp : $B.builder_v = work_text(cfg, cfg_len, w, "pkg/")
        val () = put_range(bv_f, flen, 0, flen, sp)
        val @(sa, slen, s_read) = path_read(sp)
        val @(fz_s, bv_s) = $A.freeze<byte>(sa)
        val @(xa, xlen, _) = read_file_text(fixture_path(cfg, cfg_len, w, mv, mv_len, a, e, "expect"))
        val @(fz_x, bv_x) = $A.freeze<byte>(xa)
        val () = (if f_read && flen > 0 && s_read then
            say_verdict(cfg, cfg_len, w, mv, mv_len, a, e, bv_x, xlen, bv_s, slen, bv_f, flen, 1, is_accept, is_bless, rc, hit, true)
          else let
            val () = fail_member(mv, mv_len, a, e)
          in println! (": a file of the fixture (bats.toml, src/bin/<bin>.bats, expect) cannot be read") end)
        val () = $A.drop<byte>(fz_x, bv_x)
        val () = $A.free<byte>($A.thaw<byte>(fz_x))
        val () = $A.drop<byte>(fz_s, bv_s)
        val () = $A.free<byte>($A.thaw<byte>(fz_s))
        val () = $A.drop<byte>(fz_f, bv_f)
      in $A.free<byte>($A.thaw<byte>(fz_f)) end
    end
  end
end

(* Runs the fixture mv[a, e): a package (package fixture) or a snippet *)
fn run_member {cfg_cap:pos}{mv_cap:pos} {l:agz}{lm:agz}{cfg_len:nat | cfg_len <= cfg_cap}{mv_len:nat | mv_len <= mv_cap}{a,e:nat | a <= e; e <= mv_len}
  (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mv_len: int mv_len, a: int a, e: int e): void =
  if is_package_fixture(cfg, cfg_len, w, mv, mv_len, a, e) then run_package_member(cfg, cfg_len, w, mv, mv_len, a, e)
  else run_snippet_member(cfg, cfg_len, w, mv, mv_len, a, e)

(* ============================================================
   The command line: bats fixtures <dir> [--only <member>]... [--cold]
   [--work <dir>] [--repository <dir>]
   ============================================================ *)

(* The end of the word at p of the NUL-separated arguments *)
fun word_stop {l:agz}{t:nat | t <= 65536}{p:nat | p <= t} .<t - p>.
  (bv: !$A.borrow(byte, l, 65536), t: int t, p: int p): [r:nat | p <= r; r <= t] int r =
  if p >= t then p
  else if peek(bv, p, 65536) = 0 then p
  else word_stop(bv, t, p + 1)

fun arg_is_from {l:agz}{sl:nat}{i:nat | i <= sl} .<sl - i>.
  (bv: !$A.borrow(byte, l, 65536), p: xi, s: string sl, slen: int sl, i: int i): bool =
  if i >= slen then true
  else if peek(bv, p + i, 65536) = char2int0(string_get_at(s, i)) then arg_is_from(bv, p, s, slen, i + 1)
  else false

(* Whether the word bv[a, e) is exactly the text s *)
fn arg_is {l:agz}{sl:nat} (bv: !$A.borrow(byte, l, 65536), a: xi, e: xi, s: string sl): bool =
  e - a = g1u2i(string1_length(s)) && arg_is_from(bv, a, s, g1u2i(string1_length(s)), 0)

(* What the options said: the spans of the directory, --work, --repository
   and --memo (~1 when not given), whether --cold, --prune and --only were
   given (1 or 0), the first thing wrong with the line (kind 1: an
   option that is not one of ours, 2: an option with no value, 3: a second
   directory, 4: --bless with --list-affected, 5: --bless with --changed-since,
   6: --changed-since with --list-affected, 7: a revision that is empty or
   starts with -), as a span, and the revision of --changed-since *)
typedef options = @{dir_s= xi, dir_e= xi, work_s= xi, work_e= xi, repo_s= xi, repo_e= xi,
  memo_s= xi, memo_e= xi, cold= int, prune= int, only= int, mode= fixtures_mode,
  bad_kind= int, bad_s= xi, bad_e= xi, since_s= xi, since_e= xi}

fn opt_dir (o: options, s: xi, e: xi): options =
  @{dir_s= s, dir_e= e, work_s= o.work_s, work_e= o.work_e, repo_s= o.repo_s, repo_e= o.repo_e,
    memo_s= o.memo_s, memo_e= o.memo_e, cold= o.cold, prune= o.prune, only= o.only, mode= o.mode,
    bad_kind= o.bad_kind, bad_s= o.bad_s, bad_e= o.bad_e, since_s= o.since_s, since_e= o.since_e}

fn opt_work (o: options, s: xi, e: xi): options =
  @{dir_s= o.dir_s, dir_e= o.dir_e, work_s= s, work_e= e, repo_s= o.repo_s, repo_e= o.repo_e,
    memo_s= o.memo_s, memo_e= o.memo_e, cold= o.cold, prune= o.prune, only= o.only, mode= o.mode,
    bad_kind= o.bad_kind, bad_s= o.bad_s, bad_e= o.bad_e, since_s= o.since_s, since_e= o.since_e}

fn opt_repo (o: options, s: xi, e: xi): options =
  @{dir_s= o.dir_s, dir_e= o.dir_e, work_s= o.work_s, work_e= o.work_e, repo_s= s, repo_e= e,
    memo_s= o.memo_s, memo_e= o.memo_e, cold= o.cold, prune= o.prune, only= o.only, mode= o.mode,
    bad_kind= o.bad_kind, bad_s= o.bad_s, bad_e= o.bad_e, since_s= o.since_s, since_e= o.since_e}

fn opt_memo (o: options, s: xi, e: xi): options =
  @{dir_s= o.dir_s, dir_e= o.dir_e, work_s= o.work_s, work_e= o.work_e, repo_s= o.repo_s, repo_e= o.repo_e,
    memo_s= s, memo_e= e, cold= o.cold, prune= o.prune, only= o.only, mode= o.mode,
    bad_kind= o.bad_kind, bad_s= o.bad_s, bad_e= o.bad_e, since_s= o.since_s, since_e= o.since_e}

fn opt_flags (o: options, cold: int, prune: int, only: int, mode: fixtures_mode): options =
  @{dir_s= o.dir_s, dir_e= o.dir_e, work_s= o.work_s, work_e= o.work_e, repo_s= o.repo_s, repo_e= o.repo_e,
    memo_s= o.memo_s, memo_e= o.memo_e, cold= cold, prune= prune, only= only, mode= mode,
    bad_kind= o.bad_kind, bad_s= o.bad_s, bad_e= o.bad_e, since_s= o.since_s, since_e= o.since_e}

fn opt_bad (o: options, kind: int, s: xi, e: xi): options =
  @{dir_s= o.dir_s, dir_e= o.dir_e, work_s= o.work_s, work_e= o.work_e, repo_s= o.repo_s, repo_e= o.repo_e,
    memo_s= o.memo_s, memo_e= o.memo_e, cold= o.cold, prune= o.prune, only= o.only, mode= o.mode,
    bad_kind= kind, bad_s= s, bad_e= e, since_s= o.since_s, since_e= o.since_e}

fn opt_since (o: options, s: xi, e: xi): options =
  @{dir_s= o.dir_s, dir_e= o.dir_e, work_s= o.work_s, work_e= o.work_e, repo_s= o.repo_s, repo_e= o.repo_e,
    memo_s= o.memo_s, memo_e= o.memo_e, cold= o.cold, prune= o.prune, only= o.only, mode= FixturesList(),
    bad_kind= o.bad_kind, bad_s= o.bad_s, bad_e= o.bad_e, since_s= s, since_e= e}

fn is_listing (o: options): bool = (case+ o.mode of
  | FixturesList() => true
  | FixturesBless() => false
  | FixturesVerify() => false)

fn is_blessing (o: options): bool = (case+ o.mode of
  | FixturesBless() => true
  | FixturesList() => false
  | FixturesVerify() => false)

fun parse_options {l:agz}{t:nat | t <= 65536}{p:nat | p <= t} .<t - p>.
  (bv: !$A.borrow(byte, l, 65536), t: int t, p: int p, o: options): options =
  if p >= t then o
  else if o.bad_kind <> 0 then o
  else let
    val e = word_stop(bv, t, p)
    val nxt = e + 1
    val valued = (arg_is(bv, p, e, "--only") || arg_is(bv, p, e, "--work") || arg_is(bv, p, e, "--repository")
      || arg_is(bv, p, e, "--memo")): bool
  in
    if arg_is(bv, p, e, "--cold") then let
      val o2 = opt_flags(o, 1, o.prune, o.only, o.mode)
    in (if nxt <= t then parse_options(bv, t, nxt, o2) else o2) end
    else if arg_is(bv, p, e, "--prune") then let
      val o2 = opt_flags(o, o.cold, 1, o.only, o.mode)
    in (if nxt <= t then parse_options(bv, t, nxt, o2) else o2) end
    else if arg_is(bv, p, e, "--bless") then
      (if o.since_s >= 0 then opt_bad(o, 5, p, e)
      else if is_listing(o) then opt_bad(o, 4, p, e)
      else let
        val o2 = opt_flags(o, o.cold, o.prune, o.only, FixturesBless())
      in (if nxt <= t then parse_options(bv, t, nxt, o2) else o2) end)
    else if arg_is(bv, p, e, "--list-affected") then
      (if is_blessing(o) then opt_bad(o, 4, p, e)
      else if o.since_s >= 0 then opt_bad(o, 6, p, e)
      else let
        val o2 = opt_flags(o, o.cold, o.prune, o.only, FixturesList())
      in (if nxt <= t then parse_options(bv, t, nxt, o2) else o2) end)
    (* changed-since keyword: the revision is the next word; git would take one that starts with - for an option *)
    else if arg_is(bv, p, e, "--changed-since") then
      (if nxt >= t then opt_bad(o, 2, p, e)
      else let
        val ve = word_stop(bv, t, nxt)
      in
        if is_blessing(o) then opt_bad(o, 5, p, e)
        else if o.since_s >= 0 then opt_bad(o, 6, p, e)
        else if is_listing(o) then opt_bad(o, 6, p, e)
        else if ve = nxt then opt_bad(o, 7, nxt, ve)
        else if peek(bv, nxt, 65536) = 45 then opt_bad(o, 7, nxt, ve)
        else let
          val o2 = opt_since(o, nxt, ve)
        in (if ve + 1 <= t then parse_options(bv, t, ve + 1, o2) else o2) end
      end)
    else if valued then
      (if nxt >= t then opt_bad(o, 2, p, e)
      else let
        val ve = word_stop(bv, t, nxt)
        val o2 = (if arg_is(bv, p, e, "--work") then opt_work(o, nxt, ve)
          else if arg_is(bv, p, e, "--repository") then opt_repo(o, nxt, ve)
          else if arg_is(bv, p, e, "--memo") then opt_memo(o, nxt, ve)
          else if arg_is(bv, p, e, "--only") then opt_flags(o, o.cold, o.prune, 1, o.mode)
          else o): options
      in
        if ve + 1 <= t then parse_options(bv, t, ve + 1, o2) else o2
      end)
    else if e - p >= 2 && peek(bv, p, 65536) = 45 && peek(bv, p + 1, 65536) = 45 then opt_bad(o, 1, p, e)
    else if o.dir_s >= 0 then
      (* after --list-affected the words are the changed paths (collect_changed); --changed-since takes none *)
      (if is_listing(o) && o.since_s < 0 then (if nxt <= t then parse_options(bv, t, nxt, o) else o) else opt_bad(o, 3, p, e))
    else let
      val o2 = opt_dir(o, p, e)
    in
      if nxt <= t then parse_options(bv, t, nxt, o2) else o2
    end
  end

(* Whether member mv[a, e) is the word bv[vs, ve) *)
fn member_is {mv_cap:pos} {lm:agz}{l:agz}{mlen:nat | mlen <= mv_cap} (mv: !$A.borrow(byte, lm, mv_cap), mlen: int mlen, a: xi, e: xi,
  bv: !$A.borrow(byte, l, 65536), vs: xi, ve: xi): bool = let
  fun same {mv_cap:pos} {n:nat}{j:nat | j <= n}{mlen:nat | mlen <= mv_cap} .<n - j>. (mv: !$A.borrow(byte, lm, mv_cap), mlen: int mlen, a: xi, bv: !$A.borrow(byte, l, 65536), vs: xi, n: int n, j: int j): bool =
    if j >= n then true
    else if byte_at(mv, mlen, a + j) = peek(bv, vs + j, 65536) then same(mv, mlen, a, bv, vs, n, j + 1)
    else false
in if e - a = ve - vs then (if ve >= vs then same(mv, mlen, a, bv, vs, ve - vs, 0) else false) else false end

(* The end of the word after the one that ends at we when that was --only,
   else we *)
fn value_end {l:agz}{t:nat | t <= 65536}{we:nat | we <= t}
  (bv: !$A.borrow(byte, l, 65536), t: int t, we: int we, is_only: bool): [r:nat | we <= r; r <= t] int r =
  if is_only then (if we + 1 <= t then word_stop(bv, t, we + 1) else we) else we

(* Whether the member mv[a, e) is among those the --only options name, or
   there are none: scans the words after `fixtures` *)
fun chosen {mv_cap:pos} {lm:agz}{l:agz}{t:nat | t <= 65536}{p:nat | p <= t}{mlen:nat | mlen <= mv_cap} .<t - p>.
  (mv: !$A.borrow(byte, lm, mv_cap), mlen: int mlen, a: xi, e: xi,
   bv: !$A.borrow(byte, l, 65536), t: int t, p: int p, only_seen: bool, named: bool): bool =
  if p >= t then (if only_seen then named else true)
  else let
    val we = word_stop(bv, t, p)
    val is_only = arg_is(bv, p, we, "--only")
    val ve = value_end(bv, t, we, is_only)
    val hit = (is_only && we + 1 < t && member_is(mv, mlen, a, e, bv, we + 1, ve)): bool
    val nxt = ve + 1
  in
    if nxt > t then (if only_seen || is_only then (named || hit) else true)
    else chosen(mv, mlen, a, e, bv, t, nxt, only_seen || is_only, named || hit)
  end

(* Whether every --only value is a member listed in mv[0, mlen): the
   first that is not is returned as a span (~1 if all are) *)
fun unlisted {mv_cap:pos} {lm:agz}{l:agz}{t:nat | t <= 65536}{p:nat | p <= t}{mlen:nat | mlen <= mv_cap} .<t - p>.
  (mv: !$A.borrow(byte, lm, mv_cap), mlen: int mlen, bv: !$A.borrow(byte, l, 65536), t: int t, p: int p): @(xi, xi) = let
  fun listed {mv_cap:pos} {mlen:nat | mlen <= mv_cap}{q:nat | q <= mlen} .<mlen - q>.
    (mv: !$A.borrow(byte, lm, mv_cap), mlen: int mlen, q: int q, bv: !$A.borrow(byte, l, 65536), vs: xi, ve: xi): bool = let
    val e = line_end(mv, mlen, q, false)
  in
    if member_is(mv, mlen, q, e, bv, vs, ve) then true
    else if e >= mlen then false
    else listed(mv, mlen, e + 1, bv, vs, ve)
  end
in
  if p >= t then @(~1, ~1)
  else let
    val we = word_stop(bv, t, p)
  in
    if arg_is(bv, p, we, "--only") then
      (if we + 1 < t then let
        val ve = word_stop(bv, t, we + 1)
        val ok = listed(mv, mlen, 0, bv, we + 1, ve)
      in
        if ~ok then @(we + 1, ve)
        else if ve + 1 <= t then unlisted(mv, mlen, bv, t, ve + 1)
        else @(~1, ~1)
      end
      else if we + 1 <= t then unlisted(mv, mlen, bv, t, we + 1)
      else @(~1, ~1))
    else if we + 1 <= t then unlisted(mv, mlen, bv, t, we + 1)
    else @(~1, ~1)
  end
end

(* Runs (or only counts, when run is false) the chosen members among the
   lines of mv[0, mlen) from q on; returns the number chosen *)
fun members_loop {cfg_cap:pos}{mv_cap:pos} {lc:agz}{lm:agz}{l:agz}{mlen:nat | mlen <= mv_cap}{t:nat | t <= 65536}{o:nat | o <= t}{q:nat | q <= mlen}{cfg_len:nat | cfg_len <= cfg_cap} .<mlen - q>.
  (cfg: !$A.borrow(byte, lc, cfg_cap), cfg_len: int cfg_len, w: settings, mv: !$A.borrow(byte, lm, mv_cap), mlen: int mlen, q: int q,
   bv: !$A.borrow(byte, l, 65536), t: int t, o: int o, run: bool, n: xi): xi =
  if q >= mlen then n
  else let
    val e = line_end(mv, mlen, q, false)
    val take = (e > q && chosen(mv, mlen, q, e, bv, t, o, false, false)): bool
    val () = (if take && run then run_member(cfg, cfg_len, w, mv, mlen, q, e) else ())
  in
    if e >= mlen then (if take then n + 1 else n)
    else members_loop(cfg, cfg_len, w, mv, mlen, e + 1, bv, t, o, run, (if take then n + 1 else n))
  end

(* The words of the arguments bv[p, t) after --list-affected and before the next option, each as
   the project names it (norm_into), a line each, appended to out: the changed paths. The
   directory of the fixtures is the first word and is given before the option. *)
fun collect_changed {l:agz}{lc:agz}{cc:pos}{t:nat | t <= 65536}{p:nat | p <= t}{cn:nat | cn <= cc} .<t - p>.
  (bv: !$A.borrow(byte, l, 65536), t: int t, p: int p, on: bool, cwd: !$A.borrow(byte, lc, cc), cn: int cn,
   out: !$B.builder_v >> $B.builder_v): void =
  if p >= t then ()
  else let
    val e = word_stop(bv, t, p)
    val is_opt = (e - p >= 2 && peek(bv, p, 65536) = 45 && peek(bv, p + 1, 65536) = 45): bool
    val on2 = (if arg_is(bv, p, e, "--list-affected") then true else if is_opt then false else on): bool
    val valued = (arg_is(bv, p, e, "--only") || arg_is(bv, p, e, "--work") || arg_is(bv, p, e, "--repository")
      || arg_is(bv, p, e, "--memo")): bool
    val () = (if on && ~is_opt && e > p then let
        var raw : $B.builder_v = $B.create()
        val () = copy_to_builder_v(bv, p, e, 65536, raw)
        val nb = norm_builder(raw, cwd, cn)
        val () = append_builder(out, nb)
      in put_char_v(out, 10) end else ())
    val nxt = e + 1
    val skip = (if valued then (if nxt < t then word_stop(bv, t, nxt) + 1 else nxt) else nxt): [r:int | p < r] int r
  in
    if skip <= t then collect_changed(bv, t, skip, on2, cwd, cn, out) else ()
  end

(* ============================================================
   --changed-since (bats-lang/bats#582, keyword: changed-since)
   ============================================================ *)

(* bv[i, n) appended to out with each NUL a line feed: git's -z list as the lines of the changed
   paths (a path with a line feed in it is two lines, each listed) *)
fun put_nul_lines {l:agz}{cap:pos}{n:nat | n <= cap}{i:nat | i <= n} .<n - i>.
  (bv: !$A.borrow(byte, l, cap), n: int n, i: int i, out: !$B.builder_v >> $B.builder_v): void =
  if i >= n then ()
  else let
    val c = byte2int0($A.read<byte>(bv, i))
    val () = put_char_v(out, (if c = 0 then 10 else c))
  in put_nul_lines(bv, n, i + 1, out) end

(* Says on stderr that the git command what did not list the changed paths, and why *)
fn changed_unknown {sn,rn:nat} (what: string sn, why: string rn): void = let
  val () = prerr! ("error: bats fixtures: --changed-since: `git ")
  val () = prerr! (what)
  val () = prerr! ("` ")
  val () = prerr! (why)
in prerr! (", so the changed paths are not known and nothing is listed\n") end

(* Runs git with the arguments rest in the current directory (the project's), its stderr this
   process's (git says its own reason), and appends its -z list to out as lines: the number of
   bytes it listed, or ~1 when it failed, said on stderr (changed-since keyword) *)
fn git_paths_into {sn:nat} (what: string sn, rest: $L.listv($P.arg_entry), out: !$B.builder_v >> $B.builder_v): int = let
  val (nul_git | git_exec) = $P.path_of_string_proved("git")
  val @(fz_git, bv_git) = $A.barr_freeze(git_exec)
  val argv = $L.list_vt_cons(mk_arg(str_builder("git")), rest)
  val buf = $A.alloc<byte>(524288)
  val outcome = run_cmd_capture_shown(nul_git | bv_git, argv, buf, 524288)
  val () = $A.cborrow_drop(fz_git, bv_git)
  val () = $A.barr_free($A.barr_thaw(fz_git))
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val listed = (case+ outcome of
    | ~ShownFits(n) => let val () = put_nul_lines(bv_b, n, 0, out) in n end
    | ~ShownFailed(status) => let
        val () = prerr! ("error: bats fixtures: --changed-since: `git ")
        val () = prerr! (what)
        val () = prerr! ("` failed with status ")
        val () = prerr! (status)
        val () = prerr! (" (git said why above), so the changed paths are not known and nothing is listed\n")
      in ~1 end
    | ~ShownLonger(_) => let
        val () = changed_unknown(what, "listed more than 524288 bytes, the most a listing reads (name a nearer revision)")
      in ~1 end
    | ~ShownReadFailed(_) => let val () = changed_unknown(what, "could not be read to its end") in ~1 end
    | ~ShownWaitFailed() => let val () = changed_unknown(what, "ended with no exit status") in ~1 end
    | ~ShownNotRun(_) => let val () = changed_unknown(what, "could not be run") in ~1 end): int
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in listed end

(* The changed paths since the revision of --changed-since, written to the work directory's
   `changed` as the lines --list-affected writes there: the paths git diff lists (a deleted one
   included) and the untracked ones, each as the project names it. Answers whether they are
   known; when not, it has said why on stderr (changed-since keyword) *)
fn changed_since_write {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, w: settings): bool = let
  var changed : $B.builder_v = $B.create()
  (* the revision is asked for first: outside a repository git diff would fall back to comparing
     two paths and print its usage, so rev-parse says git's reason in one line (changed-since keyword) *)
  var commit : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.since, commit)
  val () = bput_v(commit, "^{commit}")
  var named : $B.builder_v = $B.create()
  val resolved = git_paths_into("rev-parse --verify <rev>^{commit}",
    $L.list_vt_cons(mk_arg(str_builder("rev-parse")), $L.list_vt_cons(mk_arg(str_builder("--verify")),
    $L.list_vt_cons(mk_arg(commit), $L.list_vt_nil()))), named)
  val named_free = named
  val () = $B.builder_free(named_free)
  var rev0 : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.since, rev0)
  val rev = rev0
  (* --relative: the paths as the project names them, from its directory; --no-renames: a moved
     file is its old path and its new one, both read before or after (changed-since keyword) *)
  val diffed = (if resolved < 0 then let val () = $B.builder_free(rev) in ~1 end else git_paths_into("diff --name-only --no-renames --relative -z <rev> --",
    $L.list_vt_cons(mk_arg(str_builder("diff")), $L.list_vt_cons(mk_arg(str_builder("--name-only")),
    $L.list_vt_cons(mk_arg(str_builder("--no-renames")), $L.list_vt_cons(mk_arg(str_builder("--relative")),
    $L.list_vt_cons(mk_arg(str_builder("-z")), $L.list_vt_cons(mk_arg(rev),
    $L.list_vt_cons(mk_arg(str_builder("--")), $L.list_vt_nil()))))))), changed)): int
  val untracked = (if diffed < 0 then ~1 else git_paths_into("ls-files --others --exclude-standard -z",
    $L.list_vt_cons(mk_arg(str_builder("ls-files")), $L.list_vt_cons(mk_arg(str_builder("--others")),
    $L.list_vt_cons(mk_arg(str_builder("--exclude-standard")), $L.list_vt_cons(mk_arg(str_builder("-z")),
    $L.list_vt_nil())))), changed)): int
  val listed = changed
in
  if diffed < 0 || untracked < 0 then let val () = $B.builder_free(listed) in false end
  else if diffed + untracked > 524288 then let
    val () = $B.builder_free(listed)
    val () = prerr! ("error: bats fixtures: --changed-since: the changed and untracked paths are more than 524288 bytes, the most a listing reads (name a nearer revision), so nothing is listed\n")
  in false end
  else if path_write(work_text(cfg, cfg_len, w, "changed"), listed) then true
  else let
    val () = prerr! ("error: bats fixtures: --changed-since: the changed paths could not be written to the work directory, so nothing is listed\n")
  in false end
end

(* A directory made by mktemp -d, as a builder; empty when it cannot be *)
fn make_work_dir (out: !$B.builder_v >> $B.builder_v): void = let
  val (nul_x | exec) = $P.path_of_string_proved("sh")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "sh")
  var b2 = $B.create()
  val () = bput_v(b2, "-c")
  var b3 = $B.create()
  val () = bput_v(b3, "mktemp -d")
  val cap = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1),
    $L.list_vt_cons(mk_arg(b2), $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil()))), cap)
  (* a directory name is what mktemp printed and it succeeded: any other outcome has none (capture area) *)
  val k = (case+ outcome of
    | ~CaptureFits(n) => n
    | ~CaptureFailed(_, _) => 0
    | ~CaptureLonger(_, _, _) => 0
    | ~CaptureReadFailed(_, _) => 0
    | ~CaptureWaitFailed(_, _, _) => 0
    | ~CaptureNotRun(_) => 0): [k:nat | k <= 4096] int k
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
  val @(fz_o, bv_o) = $A.freeze<byte>(cap)
  val stop = (if k > 0 then (if peek(bv_o, k - 1, 4096) = 10 then k - 1 else k) else 0): xi
  val () = (if stop > 0 then copy_to_builder_v(bv_o, 0, stop, 4096, out) else ())
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
in end

(* The string at s of cfg to stderr *)
fn prerr_cfg {cfg_cap:pos} {l:agz}{cfg_len:nat | cfg_len <= cfg_cap} (cfg: !$A.borrow(byte, l, cfg_cap), cfg_len: int cfg_len, s: xi): void = let
  var b : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, s, b)
in prerr_builder(b) end

(* The word bv[s, e) to stderr *)
fn prerr_args {l:agz} (bv: !$A.borrow(byte, l, 65536), s: xi, e: xi): void = prerr_seg(bv, s, e, 65536)

fn usage (): void = let
  val () = prerr! ("usage: bats fixtures <dir> [--only <member>]... [--bless] [--cold] [--work <dir>] [--memo <dir>] [--prune] [--repository <dir>] [--list-affected <path>... | --changed-since <rev>]\n")
in set_exit_code(2) end

(* Runs the fixtures: the chosen ones of <dir> against a copy of the
   project in <work>/app *)
fn fixtures_with {cfg_cap:pos} {lc:agz}{l:agz}{t:nat | t <= 65536}{o:nat | o <= t}{cfg_len:nat | cfg_len <= cfg_cap}
  (cfg: !$A.borrow(byte, lc, cfg_cap), cfg_len: int cfg_len, w: settings, bv: !$A.borrow(byte, l, 65536), t: int t, o: int o): void = let
  val listing = (case+ w.mode of
    | FixturesList() => true
    | FixturesBless() => false
    | FixturesVerify() => false): bool
  var work : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.work, work)
  var dir : $B.builder_v = $B.create()
  val () = put_cfg(cfg, cfg_len, w.directory, dir)
  (* the members, in the order of the directory's names *)
  val listed = run_sh("mkdir -p \"$1\" && LC_ALL=C && export LC_ALL && for v in accept reject; do for d in \"$2/$v\"/*/; do if [ -d \"$d\" ]; then printf '%s/%s\\n' \"$v\" \"$(basename \"$d\")\"; fi; done; done > \"$1/members\"",
    $L.list_vt_cons(mk_arg(work), $L.list_vt_cons(mk_arg(dir), $L.list_vt_nil())))
  val @(ma, mlen, members_read) = read_file_text(work_file(cfg, cfg_len, w, "members"))
  val @(fz_m, bv_m) = $A.freeze<byte>(ma)
  val @(bad_s, bad_e) = unlisted(bv_m, mlen, bv, t, o)
  val () = (
  if listed <> 0 || ~members_read then let
    val () = prerr! ("error: bats fixtures: the fixtures in ")
    val () = prerr_cfg(cfg, cfg_len, w.directory)
    val () = prerr! (" cannot be listed\n")
  in set_exit_code(2) end
  else if mlen = 0 then let
    val () = prerr! ("error: bats fixtures: no fixtures in ")
    val () = prerr_cfg(cfg, cfg_len, w.directory)
    val () = prerr! (" (it holds accept/<name> and reject/<name> directories)\n")
  in set_exit_code(2) end
  else if bad_s >= 0 then let
    val () = prerr! ("error: bats fixtures: no fixture ")
    val () = prerr_args(bv, bad_s, bad_e)
    val () = prerr! (" (a member is accept/<name> or reject/<name>)\n")
  in set_exit_code(2) end
  else let
    val chosen_count = members_loop(cfg, cfg_len, w, bv_m, mlen, 0, bv, t, o, false, 0)
    (* changed-since keyword: git is asked first, so a failure costs no copy and no check *)
    val since_known = (if w.since >= 0 then changed_since_write(cfg, cfg_len, w) else true): bool
  in
    if ~since_known then set_exit_code(1)
    else if chosen_count = 0 then (if listing then () else println! ("fixtures: 0 ok, 0 failed"))
    else let
      (* the app: a copy of the project, checked whole *)
      var work2 : $B.builder_v = $B.create()
      val () = put_cfg(cfg, cfg_len, w.work, work2)
      var project2 : $B.builder_v = $B.create()
      val () = bput_v(project2, ".")
      val copied = run_sh("mkdir -p \"$1/app\" && p=$(cd \"$2\" && pwd -P) && w=$(cd \"$1\" && pwd -P) && x=--exclude=./build && case $w in \"$p\"/*) x=--exclude=./${w#$p/} ;; esac && find \"$1/app\" -mindepth 1 -maxdepth 1 ! -name build -exec rm -rf {} + && (cd \"$2\" && tar cf - --exclude=./build --exclude=./dist --exclude=./.git --exclude=./node_modules --exclude=./test-results \"$x\" .) | (cd \"$1/app\" && tar xf -)",
        $L.list_vt_cons(mk_arg(work2), $L.list_vt_cons(mk_arg(project2), $L.list_vt_nil())))
      (* list-affected keyword: a listing with no memo entry to read lists every fixture (fail
         closed), so the base check, whose build/.bats_stamp only the key of an entry needs, is not paid *)
      val skip_base = (if listing then ~memo_marked(cfg, cfg_len, w) else false): bool
      val checked = (if copied <> 0 then 97 else if skip_base then 0 else let
          var work3 : $B.builder_v = $B.create()
          val () = put_cfg(cfg, cfg_len, w.work, work3)
          var repository : $B.builder_v = $B.create()
          val () = (if w.repository >= 0 then put_cfg(cfg, cfg_len, w.repository, repository) else ())
          var project3 : $B.builder_v = $B.create()
          val () = bput_v(project3, ".")
        in
        run_sh("w=$1; prog=$2; repo=$3; proj=$4; case $prog in */*) prog=$(cd \"$(dirname \"$prog\")\" && pwd)/$(basename \"$prog\") ;; esac; case $w in /*) ;; *) w=$PWD/$w ;; esac; case $repo in ''|/*) ;; *) repo=$PWD/$repo ;; esac; if [ -z \"${GIT_DIR:-}\" ]; then g=$(git -C \"$proj\" rev-parse --absolute-git-dir 2>/dev/null) && GIT_DIR=$g && export GIT_DIR; fi; cd \"$w/app\" || exit 98; if [ -n \"$repo\" ]; then \"$prog\" check --repository \"$repo\"; else \"$prog\" check; fi > \"$w/app.log\" 2>&1 || exit 1; rm -rf \"$w/build-checked\" && cp -a build \"$w/build-checked\"",
          $L.list_vt_cons(mk_arg(work3), $L.list_vt_cons(cfg_arg(cfg, cfg_len, w.program), $L.list_vt_cons(mk_arg(repository),
          $L.list_vt_cons(mk_arg(project3), $L.list_vt_nil()))))) end): int
    in
      if checked <> 0 then let
        val () = set_exit_code(1)
        val () = println! ("FAIL check (the app, which the fixtures start from):")
        val () = (if copied <> 0 then println! ("the project could not be copied") else let
            val @(la, ln, _) = read_file_text(work_file(cfg, cfg_len, w, "app.log"))
            val @(fz_l, bv_l) = $A.freeze<byte>(la)
            val () = (if ln > 0 then print_borrow(bv_l, 0, ln, ln) else ())
            val () = $A.drop<byte>(fz_l, bv_l)
            val () = $A.free<byte>($A.thaw<byte>(fz_l))
          in () end)
      in () end
      else let
        val () = path_remove(work_text(cfg, cfg_len, w, "memo-used"))
        (* --list-affected: the changed paths, as the project names them, a line each *)
        var changed : $B.builder_v = $B.create()
        var cw : $B.builder_v = $B.create()
        val () = (if listing then cwd_into(cw) else ())
        val @(cwa, cwn) = $B.into_arr(cw)
        val @(fz_cw, bv_cw) = $A.freeze<byte>(cwa)
        val () = (if listing && w.since < 0 then collect_changed(bv, t, o, false, bv_cw, cwn, changed) else ())
        (* changed-since keyword: changed_since_write has written them *)
        val paths = changed
        val _ = (if w.since >= 0 then let val () = $B.builder_free(paths) in true end
          else path_write(work_text(cfg, cfg_len, w, "changed"), paths)): bool
        val () = $A.drop<byte>(fz_cw, bv_cw)
        val () = $A.free<byte>($A.thaw<byte>(fz_cw))
        val ran = members_loop(cfg, cfg_len, w, bv_m, mlen, 0, bv, t, o, true, 0)
        val () = (if w.prune <> 0 then memo_prune(cfg, cfg_len, w) else ())
        val () = (case+ w.mode of
          | FixturesBless() => println! ("bless: ", !g_wrote, " written, ", !g_left, " left as they were")
          | FixturesVerify() => ()
          | FixturesList() => ())
        val () = (if listing then () else let
            val () = print! ("fixtures: ", !g_passed, " ok, ", !g_failed, " failed")
            val () = (if !g_memo > 0 then print! (" (", !g_memo, " from the memo)") else ())
          in println! () end)
      in (if !g_failed > 0 then set_exit_code(1) else ()) end
    end
  end): void
  val () = $A.drop<byte>(fz_m, bv_m)
  val () = $A.free<byte>($A.thaw<byte>(fz_m))
in end

(* The argument bv[s, e) appended to out as an absolute path: as it is when
   it begins with a slash, else after the current directory cwd[0, cn) (the
   memo works in the app, where a relative path would be another's) *)
fn put_absolute {cwd_cap:pos} {l:agz}{lc:agz}{s,e:int}{cn:nat | cn <= cwd_cap} (bv: !$A.borrow(byte, l, 65536), s: int s, e: int e,
  cwd: !$A.borrow(byte, lc, cwd_cap), cn: int cn, out: !$B.builder_v >> $B.builder_v): void =
  if peek(bv, s, 65536) = 47 then copy_to_builder_v(bv, s, e, 65536, out)
  else let
    val () = copy_to_builder_v(cwd, 0, cn, cn, out)
    val () = put_char_v(out, 47)
  in copy_to_builder_v(bv, s, e, 65536, out) end

(* Runs bats fixtures for the arguments bv[0, t) *)
fn fixtures_run {l:agz}{t:nat | t <= 65536} (bv: !$A.borrow(byte, l, 65536), t: int t): void = let
  val a0 = word_stop(bv, t, 0)
  val a1 = a0 + 1
  val a1e = (if a1 <= t then word_stop(bv, t, a1) else t): [r:nat | r <= t] int r
  val none = @{dir_s= ~1, dir_e= ~1, work_s= ~1, work_e= ~1, repo_s= ~1, repo_e= ~1,
    memo_s= ~1, memo_e= ~1, cold= 0, prune= 0, only= 0, mode= FixturesVerify(), bad_kind= 0, bad_s= ~1, bad_e= ~1, since_s= ~1, since_e= ~1}: options
  val o = (if a1e + 1 <= t then parse_options(bv, t, a1e + 1, none) else none): options
in
  if o.bad_kind <> 0 then let
    val () = (if o.bad_kind = 1 then prerr! ("error: bats fixtures: unknown option ")
      else if o.bad_kind = 2 then prerr! ("error: bats fixtures: no value after ")
      else if o.bad_kind = 4 then prerr! ("error: bats fixtures: --bless writes expects and --list-affected writes nothing, so not both: ")
      else if o.bad_kind = 5 then prerr! ("error: bats fixtures: --bless writes expects and --changed-since writes nothing, so not both: ")
      else if o.bad_kind = 6 then prerr! ("error: bats fixtures: --changed-since and --list-affected each say the changed paths, so not both: ")
      else if o.bad_kind = 7 then prerr! ("error: bats fixtures: --changed-since takes a revision, not empty and not starting with -: ")
      else prerr! ("error: bats fixtures: a second directory, "))
    val () = prerr_args(bv, o.bad_s, o.bad_e)
    val () = prerr_newline()
  in usage() end
  else if o.dir_s < 0 then usage()
  else if o.prune <> 0 && o.since_s >= 0 then let
    val () = prerr! ("error: bats fixtures: --changed-since runs no fixture, so there is nothing for --prune to keep: not with --prune\n")
  in set_exit_code(2) end
  else if o.prune <> 0 && is_listing(o) then let
    val () = prerr! ("error: bats fixtures: --list-affected runs no fixture, so there is nothing for --prune to keep: not with --prune\n")
  in set_exit_code(2) end
  else if o.prune <> 0 && o.only <> 0 then let
    val () = prerr! ("error: bats fixtures: --prune removes what no fixture of the run used, so it needs the whole set: not with --only\n")
  in set_exit_code(2) end
  else let
    (* the work directory: --work, else a temporary one, removed at the end *)
    var made : $B.builder_v = $B.create()
    val () = (if o.work_s < 0 then make_work_dir(made) else ())
    val @(ma, made_len) = $B.into_arr(made)
    val have_work = (o.work_s >= 0 || made_len > 0): bool
  in
    if ~have_work then let
      val () = $A.free<byte>(ma)
      val () = prerr! ("error: bats fixtures: a temporary directory cannot be made (use --work)\n")
    in set_exit_code(2) end
    else let
      (* the settings, as NUL-terminated strings in one buffer *)
      var cb : $B.builder_v = $B.create()
      var cw : $B.builder_v = $B.create()
      val () = cwd_into(cw)
      val @(cwa, cwn) = $B.into_arr(cw)
      val @(fz_cw, bv_cw) = $A.freeze<byte>(cwa)
      val () = copy_to_builder_v(bv, 0, a0, 65536, cb)
      val () = put_char_v(cb, 0)
      val off_dir = bytes_in(cb)
      val () = put_absolute(bv, o.dir_s, o.dir_e, bv_cw, cwn, cb)
      val () = put_char_v(cb, 0)
      val off_work = bytes_in(cb)
      val @(fz_ma, bv_ma) = $A.freeze<byte>(ma)
      val () = (if o.work_s >= 0 then put_absolute(bv, o.work_s, o.work_e, bv_cw, cwn, cb)
        else copy_to_builder_v(bv_ma, 0, made_len, made_len, cb))
      val () = $A.drop<byte>(fz_ma, bv_ma)
      val () = $A.free<byte>($A.thaw<byte>(fz_ma))
      val () = put_char_v(cb, 0)
      val off_repo = bytes_in(cb)
      val has_repo = (o.repo_s >= 0): bool
      val () = (if has_repo then copy_to_builder_v(bv, o.repo_s, o.repo_e, 65536, cb) else ())
      val () = put_char_v(cb, 0)
      val off_memo = bytes_in(cb)
      val has_memo = (o.memo_s >= 0): bool
      val () = (if has_memo then put_absolute(bv, o.memo_s, o.memo_e, bv_cw, cwn, cb) else ())
      val () = put_char_v(cb, 0)
      val off_since = bytes_in(cb)
      val has_since = (o.since_s >= 0): bool
      val () = (if has_since then copy_to_builder_v(bv, o.since_s, o.since_e, 65536, cb) else ())
      val () = put_char_v(cb, 0)
      val () = $A.drop<byte>(fz_cw, bv_cw)
      val () = $A.free<byte>($A.thaw<byte>(fz_cw))
      val w = @{program= 0, directory= off_dir, work= off_work, repository= (if has_repo then off_repo else ~1),
        memo= off_memo, cold= o.cold, prune= o.prune, mode= o.mode, since= (if has_since then off_since else ~1)}: settings
      val @(ca, cfg_len) = $B.into_arr(cb)
      val @(fz_c, bv_c) = $A.freeze<byte>(ca)
      val () = (if a1e + 1 <= t then fixtures_with(bv_c, cfg_len, w, bv, t, a1e + 1) else fixtures_with(bv_c, cfg_len, w, bv, t, t))
      (* a temporary directory goes; a --work one is kept *)
      val () = (if o.work_s < 0 then let
          var rm : $B.builder_v = $B.create()
          val () = put_cfg(bv_c, cfg_len, off_work, rm)
          val _ = run_sh("rm -rf \"$1\"", $L.list_vt_cons(mk_arg(rm), $L.list_vt_nil()))
        in () end else ())
      val () = $A.drop<byte>(fz_c, bv_c)
      val () = $A.free<byte>($A.thaw<byte>(fz_c))
    in end
  end
end

(* Whether argv[1] is fixtures *)
fn names_fixtures {l:agz}{t:nat | t <= 65536} (bv: !$A.borrow(byte, l, 65536), t: int t): bool = let
  val a0 = word_stop(bv, t, 0)
in
  if a0 + 1 >= t then false
  else arg_is(bv, a0 + 1, word_stop(bv, t, a0 + 1), "fixtures")
end

(* Runs bats fixtures when that is the command given and answers true;
   false for any other command, which is left to the caller *)


implement fixtures_main () = let
  val buf = $A.alloc<byte>(65536)
  val read = $E.args_read(buf, 65536)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(total) =>
        if names_fixtures(bv, total) then
          (* args_read fills the buffer when the line is not shorter, so a full buffer may be a cut line:
             refused and said (keyword: fixtures-line-limit, bats#659), never run on its first words *)
          (if total >= 65536 then let
            val () = prerr! ("error: bats fixtures: the command line is 65536 bytes or longer, the most bats fixtures reads; name fewer --only members\n")
          in set_exit_code(2); true end
          else let val () = fixtures_run(bv, total) in true end)
        else false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
