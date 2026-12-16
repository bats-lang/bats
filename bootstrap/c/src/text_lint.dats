staload "./text_lint.sats" staload _ = "./bats_instances/text_lint.dats"
staload BATS_SELF = "./text_lint.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* text_lint -- bats text-lint body|review|brief: a text against a phrase list and its form (bats-lang/bats#431; keyword: text-lint) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "pins.sats" staload _ = "bats_instances/pins.dats"

(* ------------------------------------------------------------------ *)
(* Bytes of a text (keyword: text-lint): a text is a borrow and the limit of what it holds; every position is proved in it *)

fn tl_low (c: int): int = if c >= 65 && c <= 90 then c + 32 else c

fn tl_word (c: int): bool =
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* The kinds of byte: 0 a word, a dot or a dash; 1 a digit; 2 a space or a tab; 3 a lowercase hex digit; 4 a word character;
   5 a number sign *)
fn tl_is_kind (c: int, kind: int): bool =
  if kind = 0 then (tl_word(c) || c = 46 || c = 45)
  else if kind = 1 then (c >= 48 && c <= 57)
  else if kind = 2 then (c = 32 || c = 9)
  else if kind = 3 then ((c >= 48 && c <= 57) || (c >= 97 && c <= 102))
  else if kind = 4 then tl_word(c)
  else c = 35

(* 1 for true, 0 for false *)
fn tl_one (b: bool): int = if b then 1 else 0

fn tl_at {l:agz}{n:pos}{i:nat | i < n} (bytes: !$A.borrow(byte, l, n), i: int i): int =
  byte2int0($A.read<byte>(bytes, i))

(* The first place at or after i of bytes[0, limit) that holds the byte wanted, else the limit *)
fun tl_find {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit} .<limit - i>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, wanted: int): [j:nat | i <= j; j <= limit] int j =
  if i >= limit then i
  else if tl_at(bytes, i) = wanted then i
  else tl_find(bytes, limit, i + 1, wanted)

(* The end of the run of bytes of the kind that starts at i *)
fun tl_run {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit} .<limit - i>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, kind: int): [j:nat | i <= j; j <= limit] int j =
  if i >= limit then i
  else if tl_is_kind(tl_at(bytes, i), kind) then tl_run(bytes, limit, i + 1, kind)
  else i

(* The end of a line without its CR: raw is where its LF is, or the limit *)
fn tl_trim_cr {l:agz}{n:pos}{start:nat}{raw:nat | start <= raw; raw <= n}
  (bytes: !$A.borrow(byte, l, n), start: int start, raw: int raw): [stop:nat | start <= stop; stop <= raw] int stop =
  if raw > start then (if tl_at(bytes, raw - 1) = 13 then raw - 1 else raw) else raw

(* The end of bytes[a, e) without its trailing blanks *)
fun tl_rstrip {l:agz}{n:pos}{a:nat}{e:nat | a <= e; e <= n} .<e - a>.
  (bytes: !$A.borrow(byte, l, n), a: int a, e: int e): [x:nat | a <= x; x <= e] int x =
  if e <= a then a
  else if tl_is_kind(tl_at(bytes, e - 1), 2) then tl_rstrip(bytes, a, e - 1)
  else e

fun tl_lit_at {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit}{ln:nat}{at:nat | at <= ln} .<ln - at>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, literal: string ln, lit_len: int ln, at: int at,
   ci: bool): bool =
  if at >= lit_len then true
  else if i >= limit then false
  else let
    val c = tl_at(bytes, i)
    val folded = (if ci then tl_low(c) else c): int
  in
    if folded = char2int0(string_get_at(literal, at)) then tl_lit_at(bytes, limit, i + 1, literal, lit_len, at + 1, ci)
    else false
  end

(* Whether the literal starts at i of bytes[0, limit) (a literal in lowercase when ci) *)
fn tl_starts {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit}{ln:nat}
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, literal: string ln, ci: bool): bool =
  tl_lit_at(bytes, limit, i, literal, g1u2i(string1_length(literal)), 0, ci)

(* Whether bytes[a, e) is the literal *)
fn tl_span_is {l:agz}{n:pos}{e:nat | e <= n}{a:nat | a <= e}{ln:nat}
  (bytes: !$A.borrow(byte, l, n), a: int a, e: int e, literal: string ln): bool =
  if e - a = g1u2i(string1_length(literal)) then tl_starts(bytes, e, a, literal, false) else false

(* Whether bytes[i, i + len) and other[j, j + len) are the same bytes *)
fun tl_same {l1,l2:agz}{n1,n2:pos}{i,j,len:nat | i + len <= n1; j + len <= n2}{k:nat | k <= len} .<len - k>.
  (bytes: !$A.borrow(byte, l1, n1), i: int i, other: !$A.borrow(byte, l2, n2), j: int j, len: int len, k: int k): bool =
  if k >= len then true
  else if tl_at(bytes, i + k) = tl_at(other, j + k) then tl_same(bytes, i, other, j, len, k + 1)
  else false

(* Whether other[a, e) is somewhere in bytes[i, limit) *)
fun tl_holds {l1,l2:agz}{n1,n2:pos}{limit:nat | limit <= n1}{i:nat | i <= limit}{e:nat | e <= n2}{a:nat | a <= e}
  .<limit - i>.
  (bytes: !$A.borrow(byte, l1, n1), limit: int limit, i: int i, other: !$A.borrow(byte, l2, n2), a: int a, e: int e)
  : bool =
  if i + (e - a) > limit then false
  else if tl_same(bytes, i, other, a, e - a, 0) then true
  else if i >= limit then false
  else tl_holds(bytes, limit, i + 1, other, a, e)

(* Whether the literal is somewhere in bytes[i, limit) *)
fun tl_holds_lit {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit}{ln:nat} .<limit - i>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, literal: string ln): bool =
  if tl_starts(bytes, limit, i, literal, false) then true
  else if i >= limit then false
  else tl_holds_lit(bytes, limit, i + 1, literal)

(* ------------------------------------------------------------------ *)
(* The pattern of a phrase (keyword: text-lint pattern), the language of bats-lang/repository-prototype's
   tools/text-lint/src/pattern.bats, so the organisation's phrases.txt is read as it is: a sequence of atoms, each a
   character, \s \d \w, \b (a word edge), \<c> (c itself), [...] or [^...], and an atom other than \b may be followed by ?,
   + or *. No group and no alternation: an alternative is a line of its own. Text and pattern are compared lowercased. *)

fn tl_escape_has (x: int, c: int): bool =
  if x = 115 then (c = 32 || c = 9 || c = 10 || c = 13)
  else if x = 100 then (c >= 48 && c <= 57)
  else if x = 119 then tl_word(c)
  else tl_low(x) = c

(* The end of a class from i: just after the closing bracket, else the limit *)
fun tl_close {l:agz}{n:pos}{plim:nat | plim <= n}{i:nat | i <= plim} .<plim - i>.
  (pat: !$A.borrow(byte, l, n), plim: int plim, i: int i): [e:nat | i <= e; e <= plim] int e =
  if i >= plim then i
  else if tl_at(pat, i) = 93 then i + 1
  else tl_close(pat, plim, i + 1)

(* The end of the atom that starts at pi *)
fn tl_atom_end {l:agz}{n:pos}{plim:nat | plim <= n}{pi:nat | pi < plim}
  (pat: !$A.borrow(byte, l, n), plim: int plim, pi: int pi): [e:nat | pi < e; e <= plim] int e = let
  val c = tl_at(pat, pi)
in
  if c = 92 then (if pi + 1 < plim then pi + 2 else pi + 1)
  else if c = 91 then tl_close(pat, plim, pi + 1)
  else pi + 1
end

(* Whether a character of the class pat[i, stop) is the lowered character c *)
fun tl_class_has {l:agz}{n:pos}{stop:nat | stop <= n}{i:nat | i <= stop} .<stop - i>.
  (pat: !$A.borrow(byte, l, n), stop: int stop, i: int i, c: int): bool =
  if i >= stop then false
  else let
    val b = tl_at(pat, i)
  in
    if b = 92 then
      (if i + 1 < stop then
         (if tl_escape_has(tl_at(pat, i + 1), c) then true else tl_class_has(pat, stop, i + 2, c))
       else (c = 92))
    else if tl_low(b) = c then true
    else tl_class_has(pat, stop, i + 1, c)
  end

(* Whether the atom pat[pi, e) matches the lowered character c *)
fn tl_atom_has {l:agz}{n:pos}{pi,e:nat | pi < e; e <= n}
  (pat: !$A.borrow(byte, l, n), pi: int pi, e: int e, c: int): bool = let
  val b = tl_at(pat, pi)
in
  if b = 92 then (if pi + 1 < e then tl_escape_has(tl_at(pat, pi + 1), c) else (c = 92))
  else if b = 91 then let
    val closed = (tl_at(pat, e - 1) = 93): bool
    val stop = (if closed then (if e - 1 > pi then e - 1 else e) else e): [s:nat | pi < s; s <= e] int s
    val negated = (if pi + 1 < stop then tl_at(pat, pi + 1) = 94 else false): bool
    val start = (if negated then pi + 2 else pi + 1): [s:nat | pi < s; s <= e + 1] int s
    val found = (if start <= stop then tl_class_has(pat, stop, start, c) else false): bool
  in if negated then ~found else found end
  else tl_low(b) = c
end

(* The quantifier after the atom that ends at e (a question mark, a plus or a star), else zero *)
fn tl_quantifier {l:agz}{n:pos}{plim:nat | plim <= n}{e:nat | e <= plim}
  (pat: !$A.borrow(byte, l, n), plim: int plim, e: int e): int =
  if e < plim then (let val q = tl_at(pat, e) in if q = 63 || q = 43 || q = 42 then q else 0 end)
  else 0

(* Where the next atom starts: after the atom that ends at e and its quantifier *)
fn tl_after {l:agz}{n:pos}{plim:nat | plim <= n}{e:nat | e <= plim}
  (pat: !$A.borrow(byte, l, n), plim: int plim, e: int e): [m:nat | e <= m; m <= plim] int m =
  if e < plim then (if tl_quantifier(pat, plim, e) > 0 then e + 1 else e) else e

(* Whether lo <= ti <= hi is a word edge of the text *)
fn tl_edge {l:agz}{n:pos}{lo,hi:nat | lo <= hi; hi <= n}{ti:nat | lo <= ti; ti <= hi}
  (text: !$A.borrow(byte, l, n), lo: int lo, hi: int hi, ti: int ti): bool = let
  val before = (if ti > lo then tl_word(tl_at(text, ti - 1)) else false): bool
  val after = (if ti < hi then tl_word(tl_at(text, ti)) else false): bool
in if before then ~after else after end

(* The end of the characters from j on that the atom pat[pi, e) matches *)
fun tl_span_end {pl,tl:agz}{pn,tn:pos}{hi:nat | hi <= tn}{pi,e:nat | pi < e; e <= pn}{j:nat | j <= hi} .<hi - j>.
  (pat: !$A.borrow(byte, pl, pn), pi: int pi, e: int e, text: !$A.borrow(byte, tl, tn), hi: int hi, j: int j)
  : [k:nat | j <= k; k <= hi] int k =
  if j >= hi then j
  else if tl_atom_has(pat, pi, e, tl_low(tl_at(text, j))) then tl_span_end(pat, pi, e, text, hi, j + 1)
  else j

(* Whether pat[pi, plim) matches the text text[lo, hi) from ti on *)
fun tl_match {pl,tl:agz}{pn,tn:pos}{plim:nat | plim <= pn}{lo,hi:nat | lo <= hi; hi <= tn}
  {pi:nat | pi <= plim}{ti:nat | lo <= ti; ti <= hi} .<plim - pi, hi + 2>.
  (pat: !$A.borrow(byte, pl, pn), plim: int plim, pi: int pi,
   text: !$A.borrow(byte, tl, tn), lo: int lo, hi: int hi, ti: int ti): bool =
  if pi >= plim then true
  else if tl_at(pat, pi) = 92 then
    (if pi + 1 < plim then
       (if tl_at(pat, pi + 1) = 98 then
          (if tl_edge(text, lo, hi, ti) then tl_match(pat, plim, pi + 2, text, lo, hi, ti) else false)
        else tl_atom(pat, plim, pi, text, lo, hi, ti))
     else tl_atom(pat, plim, pi, text, lo, hi, ti))
  else tl_atom(pat, plim, pi, text, lo, hi, ti)

(* The atom at pi, which is not an edge, with its quantifier and the rest of the pattern *)
and tl_atom {pl,tl:agz}{pn,tn:pos}{plim:nat | plim <= pn}{lo,hi:nat | lo <= hi; hi <= tn}
  {pi:nat | pi < plim}{ti:nat | lo <= ti; ti <= hi} .<plim - pi, hi + 1>.
  (pat: !$A.borrow(byte, pl, pn), plim: int plim, pi: int pi,
   text: !$A.borrow(byte, tl, tn), lo: int lo, hi: int hi, ti: int ti): bool = let
  val e = tl_atom_end(pat, plim, pi)
  val q = tl_quantifier(pat, plim, e)
  val next = tl_after(pat, plim, e)
in
  if q = 63 then
    (if ti < hi then
       (if tl_atom_has(pat, pi, e, tl_low(tl_at(text, ti))) then
          (if tl_match(pat, plim, next, text, lo, hi, ti + 1) then true
           else tl_match(pat, plim, next, text, lo, hi, ti))
        else tl_match(pat, plim, next, text, lo, hi, ti))
     else tl_match(pat, plim, next, text, lo, hi, ti))
  else if q = 43 || q = 42 then let
    val j = tl_span_end(pat, pi, e, text, hi, ti)
    val floor = (if q = 43 then ti + 1 else ti): [f:nat | ti <= f; f <= ti + 1] int f
  in
    if j < floor then false
    else tl_back(pat, plim, pi, next, text, lo, hi, j, floor)
  end
  else
    (if ti < hi then
       (if tl_atom_has(pat, pi, e, tl_low(tl_at(text, ti))) then tl_match(pat, plim, next, text, lo, hi, ti + 1)
        else false)
     else false)
end

(* The rest of the pattern from next, after the repeated atom matched the text up to j, then to one fewer, down to floor *)
and tl_back {pl,tl:agz}{pn,tn:pos}{plim:nat | plim <= pn}{lo,hi:nat | lo <= hi; hi <= tn}
  {pi:nat | pi < plim}{next:nat | pi < next; next <= plim}
  {j:nat | j <= hi}{floor:nat | floor <= j; lo <= floor} .<plim - pi, j>.
  (pat: !$A.borrow(byte, pl, pn), plim: int plim, pi: int pi, next: int next,
   text: !$A.borrow(byte, tl, tn), lo: int lo, hi: int hi, j: int j, floor: int floor): bool =
  if tl_match(pat, plim, next, text, lo, hi, j) then true
  else if j > floor then tl_back(pat, plim, pi, next, text, lo, hi, j - 1, floor)
  else false

(* Whether the pattern pat[pstart, plim) matches somewhere in text[lo, hi), from ti on *)
fun tl_search {pl,tl:agz}{pn,tn:pos}{plim:nat | plim <= pn}{pstart:nat | pstart <= plim}
  {lo,hi:nat | lo <= hi; hi <= tn}{ti:nat | lo <= ti; ti <= hi} .<hi - ti>.
  (pat: !$A.borrow(byte, pl, pn), plim: int plim, pstart: int pstart,
   text: !$A.borrow(byte, tl, tn), lo: int lo, hi: int hi, ti: int ti): bool =
  if tl_match(pat, plim, pstart, text, lo, hi, ti) then true
  else if ti >= hi then false
  else tl_search(pat, plim, pstart, text, lo, hi, ti + 1)

(* ------------------------------------------------------------------ *)
(* Findings (keyword: text-lint): one line each in out, ending with the name of its check in parentheses *)

fn tl_put_span {l:agz}{n:pos}{e:nat | e <= n}{a:int}
  (out: !$B.builder_v >> $B.builder_v, bytes: !$A.borrow(byte, l, n), a: int a, e: int e): void =
  copy_to_builder_v(bytes, a, e, e, out)

(* The phrases (keyword: text-lint phrases): each line of the file from start (its number is pline) is blank, a comment
   (it starts with #), or a label, a pattern, an example and what to do instead, separated by tabs. Every line of the text
   the pattern is found in is a finding; a line of another form, or with an empty pattern, is a finding of its own. *)
fun tl_phrase_in {tl,pl:agz}{tn,pn:pos}{tlim:nat | tlim <= tn}{start:nat | start <= tlim}
  {pe:nat | pe <= pn}{ps:nat | ps <= pe}{ls:nat | ls <= pn}{le:nat | ls <= le; le <= pn}{rs:nat | rs <= pn}
  {re:nat | rs <= re; re <= pn}{nn:nat} .<tlim - start>.
  (text: !$A.borrow(byte, tl, tn), tlim: int tlim, start: int start, line: int,
   phrases: !$A.borrow(byte, pl, pn), ps: int ps, pe: int pe, ls: int ls, le: int le, rs: int rs, re: int re,
   pline: int, name: string nn, out: !$B.builder_v >> $B.builder_v): int = let
  val raw = tl_find(text, tlim, start, 10)
  val stop = tl_trim_cr(text, start, raw)
  val here = (if tl_search(phrases, pe, ps, text, start, stop, start) then let
      val () = bput_v(out, name)
      val () = bput_v(out, ":")
      val () = put_int_v(out, line)
      val () = bput_v(out, ": ")
      val () = tl_put_span(out, phrases, ls, le)
      val () = bput_v(out, ": a refused phrase (phrases line ")
      val () = put_int_v(out, pline)
      val () = bput_v(out, "): ")
      val () = tl_put_span(out, phrases, rs, re)
      val () = bput_v(out, " (phrases)\n")
    in 1 end else 0): int
in
  if raw >= tlim then here
  else here + tl_phrase_in(text, tlim, raw + 1, line + 1, phrases, ps, pe, ls, le, rs, re, pline, name, out)
end

fn tl_malformed (pline: int, out: !$B.builder_v >> $B.builder_v): int = let
  val () = bput_v(out, "phrases:")
  val () = put_int_v(out, pline)
  val () = bput_v(out, ": not a label, a pattern, an example and a reason separated by tabs (phrases-file)\n")
in 1 end

fun tl_phrases {tl,pl:agz}{tn,pn:pos}{tlim:nat | tlim <= tn}{plim:nat | plim <= pn}{start:nat | start <= plim}{nn:nat}
  .<plim - start>.
  (text: !$A.borrow(byte, tl, tn), tlim: int tlim, phrases: !$A.borrow(byte, pl, pn), plim: int plim,
   start: int start, pline: int, name: string nn, out: !$B.builder_v >> $B.builder_v): int = let
  val raw = tl_find(phrases, plim, start, 10)
  val e = tl_rstrip(phrases, start, tl_trim_cr(phrases, start, raw))
  val here =
    (if e <= start then 0
     else if tl_at(phrases, start) = 35 then 0
     else let
       val t1 = tl_find(phrases, e, start, 9)
     in
       if t1 >= e then tl_malformed(pline, out)
       else let
         val t2 = tl_find(phrases, e, t1 + 1, 9)
       in
         if t2 >= e then tl_malformed(pline, out)
         else if t2 <= t1 + 1 then tl_malformed(pline, out)
         else let
           val t3 = tl_find(phrases, e, t2 + 1, 9)
         in
           if t3 >= e then tl_malformed(pline, out)
           else tl_phrase_in(text, tlim, 0, 1, phrases, t1 + 1, t2, start, t1, t3 + 1, e, pline, name, out)
         end
       end
     end): int
in
  if raw >= plim then here
  else here + tl_phrases(text, tlim, phrases, plim, raw + 1, pline + 1, name, out)
end

(* ------------------------------------------------------------------ *)
(* The session URL the harness appends (keyword: text-lint session URL, as repository-prototype#559): a line that is only
   a https://claude.ai/code/session_... URL is made blank, and the /session_... of a [Claude Code](...) link becomes blanks
   at the end of its line, so the text with and without the URL gets the same findings, at the same line numbers. *)

fun tl_spaces {k:nat} .<k>. (k: int k, out: !$B.builder_v >> $B.builder_v): void =
  if k <= 0 then () else let val () = put_char_v(out, 32) in tl_spaces(k - 1, out) end

fun tl_find_lit {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit}{ln:nat} .<limit - i>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, literal: string ln): [j:nat | i <= j; j <= limit] int j =
  if i >= limit then i
  else if tl_starts(bytes, limit, i, literal, false) then i
  else tl_find_lit(bytes, limit, i + 1, literal)

fn tl_session_only {l:agz}{n:pos}{stop:nat | stop <= n}{start:nat | start <= stop}
  (bytes: !$A.borrow(byte, l, n), stop: int stop, start: int start): bool = let
  val a = tl_run(bytes, stop, start, 2)
in
  if a + 31 > stop then false
  else if ~tl_starts(bytes, stop, a, "https://claude.ai/code/session_", false) then false
  else tl_run(bytes, stop, tl_run(bytes, stop, a + 31, 0), 2) >= stop
end

fun tl_scrub {l:agz}{n:pos}{limit:nat | limit <= n}{start:nat | start <= limit} .<limit - start>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, start: int start, out: !$B.builder_v >> $B.builder_v): void = let
  val raw = tl_find(bytes, limit, start, 10)
  val stop = tl_trim_cr(bytes, start, raw)
  val () = (if tl_session_only(bytes, stop, start) then tl_spaces(raw - start, out)
    else let
      val link = tl_find_lit(bytes, stop, start, "[Claude Code](https://claude.ai/code/session_")
    in
      if link + 45 > stop then tl_put_span(out, bytes, start, raw)
      else let
        val q = tl_run(bytes, stop, link + 45, 0)
        val () = tl_put_span(out, bytes, start, link + 36)
        val () = tl_put_span(out, bytes, q, raw)
      in tl_spaces(q - (link + 36), out) end
    end)
in
  if raw >= limit then ()
  else let val () = put_char_v(out, 10) in tl_scrub(bytes, limit, raw + 1, out) end
end

(* ------------------------------------------------------------------ *)
(* The form of a PR body (keyword: text-lint body), the checks of repository-prototype's tools/text-lint (first-line,
   one-ticket, head, evidence) *)

(* The start of the first line that is not blank, else the limit *)
fun tl_first_line {l:agz}{n:pos}{limit:nat | limit <= n}{start:nat | start <= limit} .<limit - start>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, start: int start): [s:nat | s <= limit] int s =
  if start >= limit then limit
  else let
    val raw = tl_find(bytes, limit, start, 10)
    val stop = tl_trim_cr(bytes, start, raw)
  in
    if tl_run(bytes, stop, start, 2) >= stop then (if raw >= limit then limit else tl_first_line(bytes, limit, raw + 1))
    else start
  end

(* After a number sign at p - 1, the end of its digits; fallback when there is none *)
fn tl_digits_after {l:agz}{n:pos}{limit:nat | limit <= n}{p:nat | p <= limit}{fallback:nat | fallback <= p}
  (bytes: !$A.borrow(byte, l, n), limit: int limit, p: int p, fallback: int fallback)
  : [e:nat | fallback <= e; e <= limit] int e = let
  val e = tl_run(bytes, limit, p, 1)
in if e > p then e else fallback end

fn tl_is_at {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat}
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, wanted: int): bool =
  if i < limit then tl_at(bytes, i) = wanted else false

(* The end of a ticket reference that starts at j, owner/repo#digits or #digits; j when it is none *)
fn tl_ref_end {l:agz}{n:pos}{limit:nat | limit <= n}{j:nat | j <= limit}
  (bytes: !$A.borrow(byte, l, n), limit: int limit, j: int j): [e:nat | j <= e; e <= limit] int e = let
  val k = tl_run(bytes, limit, j, 0)
in
  if k > j then
    (if ~tl_is_at(bytes, limit, k, 47) then j
     else if k + 1 > limit then j
     else let
       val m = tl_run(bytes, limit, k + 1, 0)
     in
       if m <= k + 1 then j
       else if m >= limit then j
       else if tl_is_at(bytes, limit, m, 35) then tl_digits_after(bytes, limit, m + 1, j)
       else j
     end)
  else if j >= limit then j
  else if tl_is_at(bytes, limit, j, 35) then tl_digits_after(bytes, limit, j + 1, j)
  else j
end

(* "Fixes <ticket>" at i: the span of the ticket, empty when it is none *)
fn tl_ticket_at {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit}
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i): [rs,re:nat | rs <= re; re <= limit] @(int rs, int re) =
  if i + 5 > limit then @(0, 0)
  else if ~tl_starts(bytes, limit, i, "fixes", true) then @(0, 0)
  else let
    val j = tl_run(bytes, limit, i + 5, 2)
  in
    if j <= i + 5 then @(0, 0)
    else let val e = tl_ref_end(bytes, limit, j) in if e <= j then @(0, 0) else @(j, e) end
  end

fun tl_ci_same {l:agz}{n:pos}{s1,s2,len:nat | s1 + len <= n; s2 + len <= n}{k:nat | k <= len} .<len - k>.
  (bytes: !$A.borrow(byte, l, n), s1: int s1, s2: int s2, len: int len, k: int k): bool =
  if k >= len then true
  else if tl_low(tl_at(bytes, s1 + k)) = tl_low(tl_at(bytes, s2 + k)) then tl_ci_same(bytes, s1, s2, len, k + 1)
  else false

(* one-ticket: whether a ticket that "Fixes" names anywhere is not the first one named (fs, fe) *)
fun tl_differs {l:agz}{n:pos}{limit:nat | limit <= n}{i:nat | i <= limit}{fs,fe:nat | fs <= fe; fe <= limit}
  .<limit - i>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, i: int i, fs: int fs, fe: int fe): bool =
  if i >= limit then false
  else if (if i > 0 then tl_word(tl_at(bytes, i - 1)) else false) then tl_differs(bytes, limit, i + 1, fs, fe)
  else let
    val @(rs, re) = tl_ticket_at(bytes, limit, i)
  in
    if re <= rs then tl_differs(bytes, limit, i + 1, fs, fe)
    else if fe <= fs then tl_differs(bytes, limit, i + 1, rs, re)
    else if re - rs = fe - fs then
      (if tl_ci_same(bytes, rs, fs, re - rs, 0) then tl_differs(bytes, limit, i + 1, fs, fe) else true)
    else true
  end

(* head: the start of the 40 hex digits of the last line Head: <SHA>, else a negative number *)
fun tl_head_line {l:agz}{n:pos}{limit:nat | limit <= n}{start:nat | start <= limit}
  {last:int | last < 0 || (last >= 0 && last + 40 <= limit)} .<limit - start>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, start: int start, last: int last)
  : [s:int | s < 0 || (s >= 0 && s + 40 <= limit)] int s = let
  val raw = tl_find(bytes, limit, start, 10)
  val stop = tl_trim_cr(bytes, start, raw)
  val here = (if start + 5 <= stop then
    (if tl_starts(bytes, stop, start, "Head:", false) then let
       val j = tl_run(bytes, stop, start + 5, 2)
       val k = tl_run(bytes, stop, j, 3)
     in if k - j = 40 then (if tl_run(bytes, stop, k, 2) >= stop then j else last) else last end
     else last)
    else last): [s:int | s < 0 || (s >= 0 && s + 40 <= limit)] int s
in
  if raw >= limit then here else tl_head_line(bytes, limit, raw + 1, here)
end

(* A heading line of number signs, blanks, then the word, lowercase, at a word edge *)
fn tl_heading_is {l:agz}{n:pos}{stop:nat | stop <= n}{start:nat | start <= stop}{ln:nat}
  (bytes: !$A.borrow(byte, l, n), stop: int stop, start: int start, word: string ln): bool = let
  val h = tl_run(bytes, stop, start, 5)
  val wl = g1u2i(string1_length(word))
in
  if h <= start then false
  else let
    val k = tl_run(bytes, stop, h, 2)
  in
    if k + wl > stop then false
    else if tl_starts(bytes, stop, k, word, true) then
      (if k + wl = stop then true else ~tl_is_kind(tl_at(bytes, k + wl), 4))
    else false
  end
end

(* evidence: 1 for a heading Evidence, 2 for a line $ ... right after a fence line, and their sum *)
fun tl_evidence {l:agz}{n:pos}{limit:nat | limit <= n}{start:nat | start <= limit} .<limit - start>.
  (bytes: !$A.borrow(byte, l, n), limit: int limit, start: int start, after_fence: bool, heading: bool,
   command: bool): int =
  if start >= limit then tl_one(heading) + 2 * tl_one(command)
  else let
    val raw = tl_find(bytes, limit, start, 10)
    val stop = tl_trim_cr(bytes, start, raw)
    val is_heading = heading || tl_heading_is(bytes, stop, start, "evidence")
    val is_command = command || (after_fence && tl_starts(bytes, stop, start, "$ ", false))
    val is_fence = tl_starts(bytes, stop, start, "```", false) || tl_starts(bytes, stop, start, "~~~", false)
  in
    if raw >= limit then tl_evidence(bytes, limit, limit, false, is_heading, is_command)
    else tl_evidence(bytes, limit, raw + 1, is_fence, is_heading, is_command)
  end

fn tl_body {tl,hl:agz}{tn,hn:pos}{tlim:nat | tlim <= tn}{hlim:nat | hlim <= hn}
  (text: !$A.borrow(byte, tl, tn), tlim: int tlim, head: !$A.borrow(byte, hl, hn), hlim: int hlim,
   out: !$B.builder_v >> $B.builder_v): int = let
  val s = tl_first_line(text, tlim, 0)
  val first_ok = (if s >= tlim then false else let val @(rs, re) = tl_ticket_at(text, tlim, s) in re > rs end): bool
  val () = if first_ok then () else
    bput_v(out, "PR body: the first line is Fixes #N for the ticket, and the pull request meets the Done-when as written (first-line)\n")
  val differ = tl_differs(text, tlim, 0, 0, 0)
  val () = if differ then
    bput_v(out, "PR body: Fixes names more than one ticket; one ticket, one PR, and a dependency is its own ticket and PR (one-ticket)\n")
    else ()
  val at = tl_head_line(text, tlim, 0, ~1)
  val head_bad = (if at < 0 then let
      val () = bput_v(out, "PR body: no line Head: <the commit SHA>; the body names the head it describes (head)\n")
    in 1 end
    else if hlim = 40 then (if tl_same(text, at, head, 0, 40, 0) then 0 else let
      val () = bput_v(out, "PR body: it describes head ")
      val () = tl_put_span(out, text, at, at + 40)
      val () = bput_v(out, " but the head is ")
      val () = tl_put_span(out, head, 0, hlim)
      val () = bput_v(out, "; rewrite the body for the head (head)\n")
    in 1 end)
    else let
      val () = bput_v(out, "PR body: the head given is not a 40-character commit SHA (head)\n")
    in 1 end): int
  val evidence = tl_evidence(text, tlim, 0, false, false, false)
  val () = if evidence = 0 || evidence = 2 then
      bput_v(out, "PR body: no Evidence heading; every claim has its command and raw output (evidence)\n")
    else if evidence = 1 then
      bput_v(out, "PR body: no fenced block that starts with $ <command> and holds its raw output (evidence)\n")
    else ()
in tl_one(~first_ok) + tl_one(differ) + head_bad + tl_one(evidence <> 3) end

(* ------------------------------------------------------------------ *)
(* The form of a review comment (keyword: text-lint review): the review gate's of bridge, pwa and capacitor-plugins
   when its first line is ## Adversarial review (exactly one Verdict: line, which is Verdict: approved or Verdict: changes
   needed, and exactly one Reviewed: line, which is Reviewed: <40-character SHA>), else the one first line of a review in
   a repository without a gate (quire's reviewer.md) *)

(* The lines of text[start, limit) that hold the literal: how many, and where the last one starts and stops *)
fun tl_lines_with {l:agz}{n:pos}{limit:nat | limit <= n}{start:nat | start <= limit}{ln:nat}
  {a,e:nat | a <= e; e <= limit} .<limit - start>.
  (text: !$A.borrow(byte, l, n), limit: int limit, start: int start, literal: string ln, count: int, a: int a, e: int e)
  : [a2,e2:nat | a2 <= e2; e2 <= limit] @(int, int a2, int e2) = let
  val raw = tl_find(text, limit, start, 10)
  val stop = tl_trim_cr(text, start, raw)
  val held = tl_holds_lit(text, stop, start, literal)
in
  if raw >= limit then (if held then @(count + 1, start, stop) else @(count, a, e))
  else if held then tl_lines_with(text, limit, raw + 1, literal, count + 1, start, stop)
  else tl_lines_with(text, limit, raw + 1, literal, count, a, e)
end

fn tl_hex40 {l:agz}{n:pos}{e:nat | e <= n}{a:nat | a <= e}
  (text: !$A.borrow(byte, l, n), a: int a, e: int e): bool =
  e - a = 40 && tl_run(text, e, a, 3) = e

fn tl_review {tl:agz}{tn:pos}{tlim:nat | tlim <= tn}
  (text: !$A.borrow(byte, tl, tn), tlim: int tlim, out: !$B.builder_v >> $B.builder_v): int = let
  val s = tl_first_line(text, tlim, 0)
  val raw = tl_find(text, tlim, s, 10)
  val stop = tl_trim_cr(text, s, raw)
  val a = tl_run(text, stop, s, 2)
  val e = tl_rstrip(text, a, stop)
in
  if tl_span_is(text, a, e, "## Adversarial review") then let
    val @(verdicts, va, ve) = tl_lines_with(text, tlim, 0, "Verdict:", 0, 0, 0)
    val verdict_ok = verdicts = 1 && (tl_span_is(text, va, ve, "Verdict: approved") || tl_span_is(text, va, ve, "Verdict: changes needed"))
    val () = if verdict_ok then () else let
        val () = bput_v(out, "review: exactly one line holds Verdict:, and it is exactly Verdict: approved or Verdict: changes needed (found ")
        val () = put_int_v(out, verdicts)
        val () = bput_v(out, " lines) (verdict)\n")
      in () end
    val @(reviewed, ra, re) = tl_lines_with(text, tlim, 0, "Reviewed:", 0, 0, 0)
    val reviewed_ok = (if reviewed <> 1 then false
      else if ra + 10 > re then false
      else if tl_starts(text, re, ra, "Reviewed: ", false) then tl_hex40(text, ra + 10, re)
      else false): bool
    val () = if reviewed_ok then () else let
        val () = bput_v(out, "review: exactly one line holds Reviewed:, and it is Reviewed: <40-character SHA> (found ")
        val () = put_int_v(out, reviewed)
        val () = bput_v(out, " lines); do not write the word in any other line (reviewed)\n")
      in () end
  in tl_one(~verdict_ok) + tl_one(~reviewed_ok) end
  else let
    val lead = "Independent review (a separate reviewer agent, not the author) of head "
    val k = a + 71
    val first_ok = (if k + 40 > e then false
      else if ~tl_starts(text, e, a, lead, false) then false
      else if ~tl_hex40(text, k, k + 40) then false
      else tl_span_is(text, k + 40, e, ": approved") || tl_span_is(text, k + 40, e, ": changes needed")): bool
  in
    if first_ok then 0
    else let
      val () = bput_v(out, "review: the first line is exactly ## Adversarial review (the review gate's form), or ")
      val () = bput_v(out, lead)
      val () = bput_v(out, "<40-character SHA>: approved or : changes needed (review-first-line)\n")
    in 1 end
  end
end

(* ------------------------------------------------------------------ *)
(* A brief and its ticket (keyword: text-lint brief): every line of the ticket's Done when section (from its heading to
   the next heading), blanks around it taken off, is in the brief word for word *)

(* The end of the first 80 bytes of [a, e) *)
fn tl_cut {a,e:nat | a <= e} (a: int a, e: int e): [x:nat | a <= x; x <= e] int x =
  if e - a > 80 then a + 80 else e

(* Whether text[start, stop) is a heading: number signs, then a blank or the end of the line *)
fn tl_any_heading {l:agz}{n:pos}{stop:nat | stop <= n}{start:nat | start <= stop}
  (text: !$A.borrow(byte, l, n), stop: int stop, start: int start): bool = let
  val h = tl_run(text, stop, start, 5)
in
  if h <= start then false else if h >= stop then true else tl_is_kind(tl_at(text, h), 2)
end

(* The lines of the ticket from start: inside (true) the section, each that is not blank is looked for in the brief *)
fun tl_done_lines {bl,tl:agz}{bn,tn:pos}{blim:nat | blim <= bn}{tlim:nat | tlim <= tn}{start:nat | start <= tlim}
  .<tlim - start>.
  (brief: !$A.borrow(byte, bl, bn), blim: int blim, ticket: !$A.borrow(byte, tl, tn), tlim: int tlim,
   start: int start, line: int, inside: bool, seen: bool, out: !$B.builder_v >> $B.builder_v): @(bool, int) = let
  val raw = tl_find(ticket, tlim, start, 10)
  val stop = tl_trim_cr(ticket, start, raw)
  val opens = tl_heading_is(ticket, stop, start, "done when")
  val closes = (inside && tl_any_heading(ticket, stop, start)): bool
  val a = tl_run(ticket, stop, start, 2)
  val e = tl_rstrip(ticket, a, stop)
  val missing = (if opens then 0 else if closes then 0 else if ~inside then 0 else if e <= a then 0
    else if tl_holds(brief, blim, 0, ticket, a, e) then 0
    else let
      val () = bput_v(out, "brief: line ")
      val () = put_int_v(out, line)
      val () = bput_v(out, " of the ticket's Done when is not in the brief word for word: ")
      val () = tl_put_span(out, ticket, a, tl_cut(a, e))
      val () = bput_v(out, " (done-when)\n")
    in 1 end): int
  val now_in = (if opens then true else if closes then false else inside): bool
  val now_seen = (seen || opens): bool
in
  if raw >= tlim then @(now_seen, missing)
  else let
    val @(s2, m2) = tl_done_lines(brief, blim, ticket, tlim, raw + 1, line + 1, now_in, now_seen, out)
  in @(s2, missing + m2) end
end

fn tl_brief {bl,tl:agz}{bn,tn:pos}{blim:nat | blim <= bn}{tlim:nat | tlim <= tn}
  (brief: !$A.borrow(byte, bl, bn), blim: int blim, ticket: !$A.borrow(byte, tl, tn), tlim: int tlim,
   out: !$B.builder_v >> $B.builder_v): int = let
  val @(seen, missing) = tl_done_lines(brief, blim, ticket, tlim, 0, 1, false, false, out)
in
  if seen then missing
  else let
    val () = bput_v(out, "ticket: it has no Done when section; the Done-when is what the work is measured by (done-when)\n")
  in 1 end
end

(* ------------------------------------------------------------------ *)
(* One run (keyword: text-lint): kind 0 a PR body (extra: the head), 1 a review comment, 2 a brief (extra: its ticket).
   The text is read as scrubbed of the session URL; the findings are appended to out, and their number is the answer *)

(* k less the one byte the scrub put after the text *)
fn tl_less_one {k:nat} (k: int k): [j:nat | j <= k] int j = if k > 0 then k - 1 else 0

fn tl_name (kind: int): [k:nat] string k = if kind = 0 then "PR body" else if kind = 1 then "review" else "brief"

fn tl_lint {xl,el,pl:agz}{xn,en,pn:pos}{xlim:nat | xlim <= xn}{elim:nat | elim <= en}{plim:nat | plim <= pn}
  (kind: int, raw_text: !$A.borrow(byte, xl, xn), xlim: int xlim, extra: !$A.borrow(byte, el, en), elim: int elim,
   phrases: !$A.borrow(byte, pl, pn), plim: int plim, out: !$B.builder_v >> $B.builder_v): int = let
  var clean : $B.builder_v = $B.create()
  val () = tl_scrub(raw_text, xlim, 0, clean)
  val () = put_char_v(clean, 10)
  val @(ca, cl) = $B.into_arr(clean)
  val @(fz, text) = $A.freeze<byte>(ca)
  val tlim = tl_less_one(cl)
  val form = (if kind = 0 then tl_body(text, tlim, extra, elim, out)
    else if kind = 1 then tl_review(text, tlim, out)
    else tl_brief(raw_text, xlim, extra, elim, out)): int
  val found = tl_phrases(text, tlim, phrases, plim, 0, 1, tl_name(kind), out)
  val () = $A.drop<byte>(fz, text)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in form + found end

(* ------------------------------------------------------------------ *)
(* The command (keyword: text-lint) *)

fn tl_usage (): void = let
  val () = prerr! ("usage: bats text-lint body <file> <phrases> <head SHA>")
  val () = prerr_newline()
  val () = prerr! ("       bats text-lint review <file> <phrases>")
  val () = prerr_newline()
  val () = prerr! ("       bats text-lint brief <file> <phrases> <ticket file>")
  val () = prerr_newline()
in set_exit_code(2) end

fn tl_unreadable (what: string): void = let
  val () = prerr! ("error: bats text-lint: cannot read the ", what, " file")
  val () = prerr_newline()
in set_exit_code(2) end

(* The file the command line names at cmd[at, to), read whole *)
fn tl_read {lc:agz} (cmd: !$A.borrow(byte, lc, 4096), at: pos_t, to: pos_t): whole_file = let
  var path : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, at, to, 4096, path)
  val () = put_char_v(path, 0)
  val @(path_a, path_len) = $B.into_arr(path)
  val @(fz_p, bv_p) = $A.freeze<byte>(path_a)
  val whole = read_whole_m(bv_p, path_len)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in whole end

fn tl_print (out: $B.builder_v): void = let
  val @(oa, ol) = $B.into_arr(out)
  val @(fz, bv) = $A.freeze<byte>(oa)
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
    (bv: !$A.borrow(byte, l, n), m: int m, i: int i): void =
    if i >= m then () else let
      val () = print_char(int2char0(tl_at(bv, i)))
    in loop(bv, m, i + 1) end
  val () = loop(bv, ol, 0)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* Lints the text with the phrases and the extra file or word: prints the findings, exit 1 when there is one *)
fn tl_run_with {lc,el:agz}{en:pos}{elim:nat | elim <= en}
  (cmd: !$A.borrow(byte, lc, 4096), kind: int, text_at: pos_t, text_to: pos_t, phr_at: pos_t, phr_to: pos_t,
   extra: !$A.borrow(byte, el, en), elim: int elim): void =
  (case+ tl_read(cmd, text_at, text_to) of
  | ~whole_err(_) => tl_unreadable(tl_name(kind))
  | ~whole_ok(ar_t, piece_t, size_t, len_t) =>
    (case+ tl_read(cmd, phr_at, phr_to) of
    | ~whole_err(_) => let
        val () = tl_unreadable("phrases")
      in whole_free(ar_t, piece_t) end
    | ~whole_ok(ar_p, piece_p, size_p, len_p) => let
        val @(fz_t, bv_t) = $A.freeze<byte>(piece_t)
        val @(fz_p, bv_p) = $A.freeze<byte>(piece_p)
        var out : $B.builder_v = $B.create()
        val count = tl_lint(kind, bv_t, len_t, extra, elim, bv_p, len_p, out)
        val () = tl_print(out)
        val () = (if count = 0 then println! ("bats text-lint: ok") else set_exit_code(1))
        val () = $A.drop<byte>(fz_t, bv_t)
        val () = $A.drop<byte>(fz_p, bv_p)
        val () = whole_free(ar_t, $A.thaw<byte>(fz_t))
      in whole_free(ar_p, $A.thaw<byte>(fz_p)) end))

(* The word that starts at p of cmd[0, total): where it stops (its NUL), or ~1 when there is none *)
fn tl_word_at {lc:agz}{p:int}
  (cmd: !$A.borrow(byte, lc, 4096), p: int p, total: int): [r:int | r == ~1 || (p <= r && r <= 4096)] int r =
  if p < 0 then ~1
  else if p >= total then ~1
  else if p >= 4096 then ~1
  else find_nul(cmd, p)

fn tl_command {lc:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, lc, 4096), first: int first, total: int): void = let
  val k_to = tl_word_at(cmd, first, total)
  val f_at = k_to + 1
  val f_to = tl_word_at(cmd, f_at, total)
  val p_at = f_to + 1
  val p_to = tl_word_at(cmd, p_at, total)
  val x_at = p_to + 1
  val x_to = tl_word_at(cmd, x_at, total)
  val after = tl_word_at(cmd, x_to + 1, total)
  val kind = (if k_to < 0 then ~1
    else if tl_span_is(cmd, first, k_to, "body") then 0
    else if tl_span_is(cmd, first, k_to, "review") then 1
    else if tl_span_is(cmd, first, k_to, "brief") then 2
    else ~1): int
in
  if kind < 0 then tl_usage()
  else if f_to < 0 then tl_usage()
  else if p_to < 0 then tl_usage()
  else if kind = 1 then
    (if x_to >= 0 then tl_usage()
     else let
       val none = str_to_arr4096("")
       val @(fz, bv) = $A.freeze<byte>(none)
       val () = tl_run_with(cmd, kind, f_at, f_to, p_at, p_to, bv, 0)
       val () = $A.drop<byte>(fz, bv)
     in $A.free<byte>($A.thaw<byte>(fz)) end)
  else if x_to < 0 then tl_usage()
  else if after >= 0 then tl_usage()
  else if kind = 0 then
    (if x_at >= 0 && x_at <= x_to then let
       var head : $B.builder_v = $B.create()
       val () = copy_to_builder_v(cmd, x_at, x_to, 4096, head)
       val () = put_char_v(head, 0)
       val @(ha, hl) = $B.into_arr(head)
       val @(fz, bv) = $A.freeze<byte>(ha)
       val () = tl_run_with(cmd, kind, f_at, f_to, p_at, p_to, bv, tl_less_one(hl))
       val () = $A.drop<byte>(fz, bv)
     in $A.free<byte>($A.thaw<byte>(fz)) end
     else tl_usage())
  else
    (case+ tl_read(cmd, x_at, x_to) of
    | ~whole_err(_) => tl_unreadable("ticket")
    | ~whole_ok(ar_x, piece_x, size_x, len_x) => let
        val @(fz, bv) = $A.freeze<byte>(piece_x)
        val () = tl_run_with(cmd, kind, f_at, f_to, p_at, p_to, bv, len_x)
        val () = $A.drop<byte>(fz, bv)
      in whole_free(ar_x, $A.thaw<byte>(fz)) end)
end

(* Where the arguments start, or ~1 when argv[1] is not text-lint *)
fn tl_arguments_at {l:agz}
  (cmd: !$A.borrow(byte, l, 4096)): [r:int | r == ~1 || (0 <= r && r <= 4096)] int r = let
  val a = find_nul(cmd, 0) + 1
in
  if a > 4096 then ~1
  else let
    val z = find_nul(cmd, a)
  in
    if z + 1 > 4096 then ~1
    else if tl_span_is(cmd, a, z, "text-lint") then z + 1
    else ~1
  end
end

(* Runs the command when it is the one given (keyword: text-lint) *)


implement text_lint_main () = let
  val buf = $A.alloc<byte>(4096)
  val read = $E.args_read(buf, 4096)
  val @(fz, cmd) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(total) => let
        val first = tl_arguments_at(cmd)
      in
        if first < 0 then false
        else let
          val () = (if total >= 4096 then let
              val () = prerr! ("error: bats text-lint: the command line is longer than 4095 bytes")
              val () = prerr_newline()
            in set_exit_code(2) end
            else tl_command(cmd, first, total))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end

(* ------------------------------------------------------------------ *)
(* What the tests of text_lint_tests.bats call (keyword: text-lint tests): a module of their own, which does not staload
   helpers.sats (keyword: test dispatch, as prcheck_tests.bats) *)

(* The findings of a run held in memory (kind 0 body, 1 review, 2 brief; extra the head or the ticket): their number when
   one of them holds want (or want is empty), else ~1 *)
(* The length of a string *)
fn tl_len {sn:nat} (s: string sn): int sn = g1u2i(string1_length(s))




implement text_lint_fixture (kind, text, extra, phrases, want) = let
  val @(fz_t, bv_t) = $A.freeze<byte>(str_to_arr4096(text))
  val @(fz_e, bv_e) = $A.freeze<byte>(str_to_arr4096(extra))
  val @(fz_p, bv_p) = $A.freeze<byte>(str_to_arr4096(phrases))
  var out : $B.builder_v = $B.create()
  val count = tl_lint(kind, bv_t, g1u2i(string1_length(text)), bv_e, g1u2i(string1_length(extra)),
    bv_p, g1u2i(string1_length(phrases)), out)
  val @(oa, ol) = $B.into_arr(out)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val says = (if tl_len(want) = 0 then true else tl_holds_lit(bv_o, ol, 0, want)): bool
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
  val () = $A.drop<byte>(fz_t, bv_t)
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_t))
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in if says then count else ~1 end
