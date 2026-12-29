(* emitter -- emit .sats/.dats from source + spans *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use str as S

staload "helpers.sats"
staload "lexer.sats"

(* The line of position pos: 1 plus the newlines of src[i, pos) *)
fun _byte_to_line {l:agz}{n:pos}{i,p:nat | i <= p; p <= n} .<p - i>.
  (src: !$A.borrow(byte, l, n), i: int i, pos: int p, line: int): int =
  if i >= pos then line
  else if byte2int0($A.read<byte>(src, i)) = 10 then _byte_to_line(src, i + 1, pos, line + 1)
  else _byte_to_line(src, i + 1, pos, line)

(* The column of position pos, looking back from i (< pos) for the
   newline before it *)
fun _byte_to_col {l:agz}{n:pos}{i:int | i >= ~1}{p:nat | i < p; p <= n} .<i + 1>.
  (src: !$A.borrow(byte, l, n), i: int i, pos: int p): int =
  if i < 0 then pos + 1
  else if byte2int0($A.read<byte>(src, i)) = 10 then pos - i
  else _byte_to_col(src, i - 1, pos)

(* ============================================================
   Emitter: read span records
   ============================================================ *)

(* ============================================================
   Emitter: copy source range to a rope, count newlines
   ============================================================ *)

(* Copy bytes from source borrow to a rope (text of any length) *)
fun emit_range {ls:agz}{ns:pos}{s,e:int} .<max(e - s, 0)>.
  (src: !$A.borrow(byte, ls, ns), start: int s, end_pos: int e,
   max: int ns, out: !$B.sized_rope): void =
  if start >= end_pos then ()
  else let
    val () = rput(out, peek(src, start, max))
  in emit_range(src, start + 1, end_pos, max, out) end

(* Copy bytes, transforming .bats" → .sats" for staload paths. *)
fun emit_range_stald {ls:agz}{ns:pos}{s,e:int} .<max(e - s, 0)>.
  (src: !$A.borrow(byte, ls, ns), start: int s, end_pos: int e,
   max: int ns, out: !$B.sized_rope): void =
  if start >= end_pos then ()
  else let
    val b = peek(src, start, max)
    (* Check for .bats" pattern: 46,98,97,116,115,34 → replace b(98) with s(115) *)
    val b_out = (if $AR.eq_int_int(b, 98) &&
      $AR.eq_int_int(peek(src, start - 1, max), 46) &&
      $AR.eq_int_int(peek(src, start + 1, max), 97) &&
      $AR.eq_int_int(peek(src, start + 2, max), 116) &&
      $AR.eq_int_int(peek(src, start + 3, max), 115) &&
      $AR.eq_int_int(peek(src, start + 4, max), 34)
    then 115 else b): int
    val () = rput(out, b_out)
  in emit_range_stald(src, start + 1, end_pos, max, out) end

(* The newlines of src[start, end_pos), so line numbers stay put *)
fun emit_blanks {ls:agz}{ns:pos}{s,e:int} .<max(e - s, 0)>.
  (src: !$A.borrow(byte, ls, ns), start: int s, end_pos: int e,
   max: int ns, out: !$B.sized_rope): void =
  if start >= end_pos then ()
  else let
    val b = peek(src, start, max)
    val () = (if $AR.eq_int_int(b, 10) then rput(out, 10) else ())
  in emit_blanks(src, start + 1, end_pos, max, out) end

(* Whether this file's "implement main0" has been renamed; set by
   emit_code_v, read by do_emit *)
val g_main0_renamed = ref<bool>(false)

(* The first "implement main0" in src[p, e) that is code on its own:
   no identifier byte right before or after it. ~1 when there is none. *)
fun find_main0 {l:agz}{n:pos}{p,e:nat | p <= e; e <= n} .<e - p>.
  (src: !$A.borrow(byte, l, n), p: int p, e: int e, max: int n): pos_t =
  if p + 15 > e then ~1
  else let
    var c = @[char][15]('i', 'm', 'p', 'l', 'e', 'm', 'e', 'n', 't', ' ', 'm', 'a', 'i', 'n', '0')
    val hit = lit_at(src, p, max, c, 15)
    val before_ok = (if p = 0 then true else ~is_ident_byte(byte2int0($A.read<byte>(src, p - 1)))): bool
    val after_ok = (if p + 15 >= max then true else ~is_ident_byte(byte2int0($A.read<byte>(src, p + 15)))): bool
  in
    if hit && before_ok && after_ok then p
    else find_main0(src, p + 1, e, max)
  end

fn emit_range_v {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), start: pos_t, end_pos: pos_t,
   max: int ns, out: !$B.sized_rope): void =
  emit_range(src, start, end_pos, max, out)

(* The sats declaration of the renamed entry point, when there is one *)
fn put_main0_decl(out: !$B.sized_rope): void =
  if !g_main0_renamed then rbput(out, "\nfun __BATS_main0 (): void\n")
  else ()

(* Code in [ss, se) to the dats, with the file's first "implement main0"
   renamed to "implement __BATS_main0". Comment and literal spans (aux1 = 1)
   never come here, so their text is never renamed. *)
fn emit_code_v {ls:agz}{ns:pos}{ss,se:nat | ss <= se; se <= ns}
  (src: !$A.borrow(byte, ls, ns), ss: int ss, se: int se,
   max: int ns, out: !$B.sized_rope): void =
  if !g_main0_renamed then emit_range_v(src, ss, se, max, out)
  else let
    val p = find_main0(src, ss, se, max)
  in
    if p < 0 then emit_range_v(src, ss, se, max, out)
    else let
      val () = emit_range_v(src, ss, p, max, out)
      val () = rbput(out, "implement __BATS_main0")
      val () = emit_range_v(src, p + 15, se, max, out)
    in !g_main0_renamed := true end
  end

fn emit_range_stald_v {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), start: pos_t, end_pos: pos_t,
   max: int ns, out: !$B.sized_rope): void =
  emit_range_stald(src, start, end_pos, max, out)

fn emit_blanks_v {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), start: pos_t, end_pos: pos_t,
   max: int ns, out: !$B.sized_rope): void =
  emit_blanks(src, start, end_pos, max, out)

(* ============================================================
   Emitter: name mangling (__BATS__<mangled_pkg>_<member>)
   ============================================================ *)

(* $alias.member, as written: src[as0, ae) and src[ms, me) *)
fn emit_qualified {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns,
   as0: spos(ns), ae: spos(ns), ms: spos(ns), me: spos(ns),
   out: !$B.sized_rope): void = let
  val () = rput(out, 36)  (* $ *)
  val () = emit_range_v(src, as0, ae, src_max, out)
  val () = rput(out, 46)  (* . *)
in emit_range_v(src, ms, me, src_max, out) end

(* ============================================================
   Emitter: generate dats prelude (staload self + dependencies)
   ============================================================ *)

(* Emit one staload line for a #use dependency: staload "pkg/src/lib.dats" (no alias) *)
fn emit_dep_stld {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns,
   pkg_s: spos(ns), pkg_e: spos(ns),
   out: !$B.sized_rope): void = let
  (* staload " *)
  val () = rput(out, 115)
  val () = rput(out, 116)
  val () = rput(out, 97)
  val () = rput(out, 108)
  val () = rput(out, 111)
  val () = rput(out, 97)
  val () = rput(out, 100)
  val () = rput(out, 32)
  val () = rput(out, 34)
  (* package path *)
  val () = emit_range_v(src, pkg_s, pkg_e, src_max, out)
  (* /src/lib.dats"\n *)
  val () = rput(out, 47)   (* / *)
  val () = rput(out, 115)  (* s *)
  val () = rput(out, 114)  (* r *)
  val () = rput(out, 99)   (* c *)
  val () = rput(out, 47)   (* / *)
  val () = rput(out, 108)  (* l *)
  val () = rput(out, 105)  (* i *)
  val () = rput(out, 98)   (* b *)
  val () = rput(out, 46)   (* . *)
  val () = rput(out, 100)  (* d *)
  val () = rput(out, 97)   (* a *)
  val () = rput(out, 116)  (* t *)
  val () = rput(out, 115)  (* s *)
  val () = rput(out, 34)   (* " *)
  (* and its shared implements, on the same line (keyword: share-instance) *)
  val () = rbput(out, " staload _ = \"")
  val () = emit_range_v(src, pkg_s, pkg_e, src_max, out)
  val () = rbput(out, "/src/bats_instances/lib.dats\"")
  val () = rput(out, 10)   (* \n *)
in end

(* Emit one staload line for .sats: staload ALIAS = "pkg/src/lib.sats" *)
fn emit_dep_stld_sats {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns,
   pkg_s: spos(ns), pkg_e: spos(ns), alias_s: spos(ns), alias_e: spos(ns),
   out: !$B.sized_rope): void = let
  (* staload  *)
  val () = rput(out, 115)
  val () = rput(out, 116)
  val () = rput(out, 97)
  val () = rput(out, 108)
  val () = rput(out, 111)
  val () = rput(out, 97)
  val () = rput(out, 100)
  val () = rput(out, 32)
  (* ALIAS = " *)
  val () = emit_range_v(src, alias_s, alias_e, src_max, out)
  val () = rput(out, 32)   (* space *)
  val () = rput(out, 61)   (* = *)
  val () = rput(out, 32)   (* space *)
  val () = rput(out, 34)   (* " *)
  (* package path *)
  val () = emit_range_v(src, pkg_s, pkg_e, src_max, out)
  (* /src/lib.sats"\n *)
  val () = rput(out, 47)   (* / *)
  val () = rput(out, 115)  (* s *)
  val () = rput(out, 114)  (* r *)
  val () = rput(out, 99)   (* c *)
  val () = rput(out, 47)   (* / *)
  val () = rput(out, 108)  (* l *)
  val () = rput(out, 105)  (* i *)
  val () = rput(out, 98)   (* b *)
  val () = rput(out, 46)   (* . *)
  val () = rput(out, 115)  (* s *)
  val () = rput(out, 97)   (* a *)
  val () = rput(out, 116)  (* t *)
  val () = rput(out, 115)  (* s *)
  val () = rput(out, 34)   (* " *)
  val () = rput(out, 10)   (* \n *)
in end

(* ============================================================
   Shared implements (keyword: share-instance): a "#pub implement" goes
   to the module's bats_instances/<name>.dats, which the module and each
   module that staloads its .sats staload, since patsopt finds an
   implement only in the file it compiles or in a .dats that file
   staloads itself
   ============================================================ *)

(* The first '"' of src[p, e), or e *)
fun quote_at {ls:agz}{ns:pos}{p,e:int} .<max(e - p, 0)>.
  (src: !$A.borrow(byte, ls, ns), p: int p, e: int e, max: int ns): [q:int] int q =
  if p >= e then e
  else if peek(src, p, max) = 34 then p
  else quote_at(src, p + 1, e, max)

(* Whether src[p, e) holds a '/' *)
fun has_slash {ls:agz}{ns:pos}{p,e:int} .<max(e - p, 0)>.
  (src: !$A.borrow(byte, ls, ns), p: int p, e: int e, max: int ns): bool =
  if p >= e then false
  else if peek(src, p, max) = 47 then true
  else has_slash(src, p + 1, e, max)

(* Where the name of a module of the package starts in the staload path
   src[ps, pe): past "./" for "./name.sats", ps for "name.sats" (.bats
   too), ~1 for any other path *)
fn module_name_start {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), ps: pos_t, pe: pos_t, max: int ns): pos_t = let
  val ns0 = (if peek(src, ps, max) = 46 && peek(src, ps + 1, max) = 47 then ps + 2 else ps): pos_t
  val ext = pe - 5
  val dotted = (pe - ns0 > 5 && peek(src, ext, max) = 46 &&
    (peek(src, ext + 1, max) = 115 || peek(src, ext + 1, max) = 98) &&
    peek(src, ext + 2, max) = 97 && peek(src, ext + 3, max) = 116 && peek(src, ext + 4, max) = 115): bool
in if dotted && ~has_slash(src, ns0, pe, max) then ns0 else ~1 end

(* A staload line [ss, se) to the dats: a staload of a module of the
   package also staloads its shared implements, on the same line *)
fn emit_dats_staload {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), ss: pos_t, se: pos_t, max: int ns, out: !$B.sized_rope): void = let
  val q1 = quote_at(src, ss, se, max)
  val q2 = quote_at(src, q1 + 1, se, max)
  val name_start = (if q2 < se then module_name_start(src, q1 + 1, q2, max) else ~1): pos_t
in
  if name_start < 0 then emit_range_stald_v(src, ss, se, max, out)
  else let
    val () = emit_range_stald_v(src, ss, q2 + 1, max, out)
    val () = rbput(out, " staload _ = \"")
    val () = emit_range_v(src, q1 + 1, name_start, max, out)
    val () = rbput(out, "bats_instances/")
    val () = emit_range_v(src, name_start, q2 - 5, max, out)
    val () = rbput(out, ".dats\"")
  in emit_range_stald_v(src, q2 + 1, se, max, out) end
end

(* A staload line [ss, se) to the shared implements, one directory down:
   a path relative to the module's file ("./") is made so again *)
fn emit_inst_staload {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), ss: pos_t, se: pos_t, max: int ns, out: !$B.sized_rope): void = let
  val q1 = quote_at(src, ss, se, max)
in
  if q1 < se && peek(src, q1 + 1, max) = 46 && peek(src, q1 + 2, max) = 47 then let
    val () = emit_range_stald_v(src, ss, q1 + 3, max, out)
    val () = rbput(out, "../")
  in emit_range_stald_v(src, q1 + 3, se, max, out) end
  else emit_range_stald_v(src, ss, se, max, out)
end

(* Whose module is emitted: the project's, or a dependency's under bats_modules/ (keyword: dependency tests) *)
#pub datatype module_owner = ProjectModule | DependencyModule

(* Whether the $UNITTEST blocks of a module are code: the project's in check and test mode, a
   dependency's never, its tests being its own check's and test's (keyword: dependency tests) *)
fn keeps_unittest (owner: module_owner): bool =
  case+ owner of
  | ProjectModule() => is_test_mode()
  | DependencyModule() => false

(* The target state inside a $UNITTEST block entered at target_state:
   its contents are code when the module keeps its tests, and blanked
   otherwise (as in a non-matching #target block) *)
fn unittest_enter (target_state: int, owner: module_owner): int =
  if target_state > 0 then target_state + 1
  else if keeps_unittest(owner) then 0
  else 1

(* ============================================================
   Emitter: main emit loop
   ============================================================ *)

(* The range of sp *)
fn span_range {n:int} (sp: !span(n)): @(spos(n), spos(n)) =
  case+ sp of
  | SPass(s, e, _) => @(s, e) | SUse(s, e, _, _, _, _, _) => @(s, e)
  | SPub(s, e, _, _) => @(s, e) | SQual(s, e, _, _, _, _) => @(s, e)
  | SUnsafeBlock(s, e, _, _) => @(s, e) | SConstruct(s, e) => @(s, e)
  | SExtcode(s, e, _, _, _) => @(s, e) | STarget(s, e, _) => @(s, e)
  | SStaload(s, e) => @(s, e) | STargetBegin(s, e, _) => @(s, e)
  | STargetEnd(s, e) => @(s, e) | SUnittestBegin(s, e, _, _) => @(s, e)
  | SUnittestEnd(s, e) => @(s, e) | SLexError(a, _, _, _, _) => @(a, a)
  | SShareBegin(s, e) => @(s, e) | SShareEnd(s, e) => @(s, e)
  | SDeprecated(s, e, _, _) => @(s, e)

(* sp, outside a shared implement, to the shared implements: what their
   bodies may name (the #use aliases and the staloads) as the dats has
   it, and the newlines of anything else *)
fn emit_inst_span {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, sp: !span(ns), inst: !$B.sized_rope): void =
  case+ sp of
  | SUse(_, _, _, ps, pe, as0, ae) => emit_dep_stld_sats(src, src_max, ps, pe, as0, ae, inst)
  | SStaload(ss, se) => emit_inst_staload(src, ss, se, src_max, inst)
  | _ => let
      val @(ss, se) = span_range(sp)
    in emit_blanks_v(src, ss, se, src_max, inst) end

(* An unsafe construct outside $UNSAFE at ss: reported, blanked *)
fn emit_rejected {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, ss: spos(ns), se: spos(ns),
   sats: !$B.sized_rope, dats: !$B.sized_rope): void = let
  val () = println! ("error: unsafe construct at line ", _byte_to_line(src, 0, ss, 1), " column ", _byte_to_col(src, ss - 1, ss), " outside $UNSAFE block")
  val () = emit_blanks_v(src, ss, se, src_max, dats)
in emit_blanks_v(src, ss, se, src_max, sats) end

(* sp, outside a blanked block, to sats and dats; the number of errors
   it adds *)
fn emit_code_span {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, sp: !span(ns),
   sats: !$B.sized_rope, dats: !$B.sized_rope,
   is_unsafe: bool): int =
  case+ sp of
  | SPass(ss, se, verbatim) => let
      val () = (if verbatim then emit_range_v(src, ss, se, src_max, dats)
                else emit_code_v(src, ss, se, src_max, dats))
      val () = emit_blanks_v(src, ss, se, src_max, sats)
    in 0 end
  (* #use: its staload in the dats, blank in the sats *)
  | SUse(ss, se, _, ps, pe, as0, ae) => let
      val () = emit_blanks_v(src, ss, se, src_max, sats)
      val () = emit_dep_stld_sats(src, src_max, ps, pe, as0, ae, dats)
    in 0 end
  (* #pub: the declaration to the sats, blank in the dats *)
  | SPub(ss, se, rejected, cs) =>
    if rejected then let
      val () = emit_rejected(src, src_max, ss, se, sats, dats)
    in 1 end
    else let
      val () = emit_blanks_v(src, ss, cs, src_max, sats)
      val () = emit_range_v(src, cs, se, src_max, sats)
      val () = emit_blanks_v(src, ss, se, src_max, dats)
    in 0 end
  | SQual(_, _, as0, ae, ms, me) => let
      val () = emit_qualified(src, src_max, as0, ae, ms, me, dats)
    in 0 end
  (* $UNSAFE begin...end: its contents in an unsafe package, an error in
     a safe one *)
  | SUnsafeBlock(ss, se, cs, ce) =>
    if is_unsafe then let
      val () = emit_blanks_v(src, ss, cs, src_max, dats)
      val () = emit_blanks_v(src, ss, cs, src_max, sats)
      val () = emit_range_v(src, cs, ce, src_max, dats)
      val () = emit_blanks_v(src, ce, se, src_max, dats)
      val () = emit_blanks_v(src, ce, se, src_max, sats)
    in 0 end
    else let
      val () = println! ("error: $UNSAFE block at line ", _byte_to_line(src, 0, ss, 1), " column ", _byte_to_col(src, ss - 1, ss), " not allowed in safe package")
      val () = emit_blanks_v(src, ss, se, src_max, dats)
      val () = emit_blanks_v(src, ss, se, src_max, sats)
    in 1 end
  | SConstruct(ss, se) => let
      val () = emit_rejected(src, src_max, ss, se, sats, dats)
    in 1 end
  (* %{ ... %}: as is to the dats *)
  | SExtcode(ss, se, _, _, _) => let
      val () = emit_range_v(src, ss, se, src_max, dats)
      val () = emit_blanks_v(src, ss, se, src_max, sats)
    in 0 end
  | SStaload(ss, se) => let
      val () = emit_dats_staload(src, ss, se, src_max, dats)
      val () = emit_range_stald_v(src, ss, se, src_max, sats)
    in 0 end
  (* #target lines, block markers, #deprecated: blank *)
  | _ => let
      val @(ss, se) = span_range(sp)
      val () = emit_blanks_v(src, ss, se, src_max, sats)
      val () = emit_blanks_v(src, ss, se, src_max, dats)
    in 0 end

(* The target state after sp: entering a #target block for another
   target, or a $UNITTEST block the module does not keep, blanks what
   is in it *)
fn next_state {n:int} (sp: !span(n), ts: int, build_target: target, owner: module_owner): int =
  case+ sp of
  | STargetBegin(_, _, t) =>
    if ts > 0 then ts + 1 else if same_target(t, build_target) then 0 else 1
  | SUnittestBegin(_, _, _, _) => unittest_enter(ts, owner)
  | STargetEnd(_, _) => (if ts > 0 then ts - 1 else 0)
  | SUnittestEnd(_, _) => (if ts > 0 then ts - 1 else 0)
  | _ => ts

(* Whether sp opens or closes a block *)
fn is_marker {n:int} (sp: !span(n)): bool =
  case+ sp of
  | STargetBegin(_, _, _) => true | SUnittestBegin(_, _, _, _) => true
  | STargetEnd(_, _) => true | SUnittestEnd(_, _) => true
  | SShareBegin(_, _) => true | SShareEnd(_, _) => true
  | _ => false

(* sp blanked in sats, dats and the shared implements *)
fn emit_blank_span {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, sp: !span(ns),
   sats: !$B.sized_rope, dats: !$B.sized_rope, inst: !$B.sized_rope): void = let
  val @(ss, se) = span_range(sp)
  val () = emit_blanks_v(src, ss, se, src_max, sats)
  val () = emit_blanks_v(src, ss, se, src_max, inst)
in emit_blanks_v(src, ss, se, src_max, dats) end

(* sp to sats, dats and the shared implements: blanked in a blanked block
   (ts > 0) or when it is a block marker; inside a shared implement (sh)
   its code goes to the shared implements instead of the dats
   (keyword: share-instance); the number of errors it adds *)
fn emit_one {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, sp: !span(ns),
   sats: !$B.sized_rope, dats: !$B.sized_rope, inst: !$B.sized_rope,
   is_unsafe: bool, ts: int, sh: bool): int =
  if ts > 0 then let
    val () = emit_blank_span(src, src_max, sp, sats, dats, inst)
  in 0 end
  else if is_marker(sp) then let
    val () = emit_blank_span(src, src_max, sp, sats, dats, inst)
  in 0 end
  else if sh then let
    val @(ss, se) = span_range(sp)
    val () = emit_blanks_v(src, ss, se, src_max, dats)
  in
    case+ sp of
    | SStaload(s1, e1) => let
        val () = emit_inst_staload(src, s1, e1, src_max, inst)
        val () = emit_blanks_v(src, s1, e1, src_max, sats)
      in 0 end
    | _ => emit_code_span(src, src_max, sp, sats, inst, is_unsafe)
  end
  else let
    val () = emit_inst_span(src, src_max, sp, inst)
  in emit_code_span(src, src_max, sp, sats, dats, is_unsafe) end

(* Whether the code after sp is inside a shared implement *)
fn next_share {n:int} (sp: !span(n), sh: bool): bool =
  case+ sp of
  | SShareBegin(_, _) => true
  | SShareEnd(_, _) => false
  | _ => sh

(* The staload of a #use not in a blanked block (ts = 0), to prelude:
   for the sats (with its alias) or the dats; 1 when there was one *)
fn prelude_line {ls:agz}{ns:pos}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, sp: !span(ns),
   prelude: !$B.sized_rope, ts: int, for_sats: bool): int =
  if ts > 0 then 0
  else case+ sp of
    | SUse(_, _, _, ps, pe, as0, ae) =>
      if for_sats then let
        val () = emit_dep_stld_sats(src, src_max, ps, pe, as0, ae, prelude)
      in 1 end
      else let
        val () = emit_dep_stld(src, src_max, ps, pe, prelude)
      in 1 end
    | _ => 0

(* xs to sats and dats; ts > 0 inside a blanked block. The number of
   errors, added to errors. *)
fun emit_spans {ls:agz}{ns:pos}{k:nat} .<k>.
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, xs: !spans(ns, k),
   sats: !$B.sized_rope, dats: !$B.sized_rope, inst: !$B.sized_rope,
   build_target: target, owner: module_owner, is_unsafe: bool, errors: int, ts: int, sh: bool): int =
  case+ xs of
  | spans_nil() => errors
  | spans_cons(sp, tl) => let
      val e1 = emit_one(src, src_max, sp, sats, dats, inst, is_unsafe, ts, sh)
    in emit_spans(src, src_max, tl, sats, dats, inst, build_target, owner, is_unsafe, errors + e1,
                  next_state(sp, ts, build_target, owner), next_share(sp, sh)) end

(* Whether a shared implement among xs is code, not in a blanked block
   (keyword: share-instance) *)
fun shares_any {ns:int}{k:nat} .<k>.
  (xs: !spans(ns, k), build_target: target, owner: module_owner, ts: int): bool =
  case+ xs of
  | spans_nil() => false
  | spans_cons(sp, tl) => let
      val here = (if ts > 0 then false else next_share(sp, false)): bool
    in if here then true else shares_any(tl, build_target, owner, next_state(sp, ts, build_target, owner)) end

(* Build dats prelude: a staload of each #use dependency, not in a
   blanked block; the number of them *)
fun build_prelude {ls:agz}{ns:pos}{k:nat} .<k>.
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, xs: !spans(ns, k),
   prelude: !$B.sized_rope, build_target: target, owner: module_owner, ts: int): int =
  case+ xs of
  | spans_nil() => 0
  | spans_cons(sp, tl) => let
      val c = prelude_line(src, src_max, sp, prelude, ts, false)
    in c + build_prelude(src, src_max, tl, prelude, build_target, owner, next_state(sp, ts, build_target, owner)) end

(* Build sats prelude: staload ALIAS = "pkg/src/lib.sats" for each #use
   not in a blanked block *)
fun build_prelude_sats {ls:agz}{ns:pos}{k:nat} .<k>.
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, xs: !spans(ns, k),
   prelude: !$B.sized_rope, build_target: target, owner: module_owner, ts: int): void =
  case+ xs of
  | spans_nil() => ()
  | spans_cons(sp, tl) => let
      val _ = prelude_line(src, src_max, sp, prelude, ts, true)
    in build_prelude_sats(src, src_max, tl, prelude, build_target, owner, next_state(sp, ts, build_target, owner)) end

(* ============================================================
   Test functions: each "fn <name> ()" of a $UNITTEST.run block
   ============================================================ *)

(* Past the space, tabs and newlines at p, before e *)
fun skip_blank {l:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (src: !$A.borrow(byte, l, n), p: int p, e: int, max: int n): [q:int | p <= q; q <= n] int q =
  if p >= e then p
  else if p >= max then p
  else let val b = byte2int0($A.read<byte>(src, p)) in
    if b = 32 || b = 9 || b = 10 || b = 13 then skip_blank(src, p + 1, e, max) else p
  end

(* Past the identifier at p, before e *)
fun skip_name {l:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (src: !$A.borrow(byte, l, n), p: int p, e: int, max: int n): [q:int | p <= q; q <= n] int q =
  if p >= e then p
  else if p >= max then p
  else if is_ident_byte(byte2int0($A.read<byte>(src, p))) then skip_name(src, p + 1, e, max)
  else p

(* The byte at p, or ~1 at or past e *)
fn byte_before {l:agz}{n:pos}{p:nat}
  (src: !$A.borrow(byte, l, n), p: int p, e: int, max: int n): int =
  if p >= e then ~1 else if p >= max then ~1 else byte2int0($A.read<byte>(src, p))

(* Each test in the code src[p, e): "fn", a name, "()", appended to out
   as <targets><name>NUL (targets_byte); the number of them *)
fun scan_tests {l:agz}{n:pos}{p:nat | p <= n}{k:nat} .<n - p>.
  (src: !$A.borrow(byte, l, n), p: int p, e: int, max: int n, targets: test_targets,
   out: !$B.builder_v >> $B.builder_v, k: int k): [r:nat] int r =
  if p >= e then k
  else if p >= max then k
  else let
    val prev = (if p > 0 then byte_before(src, p - 1, e, max) else ~1): int
    val at_fn = (if is_ident_byte(prev) then false
                 else if byte_before(src, p, e, max) <> 102 then false
                 else byte_before(src, p + 1, e, max) = 110): bool
  in
    if ~at_fn then scan_tests(src, p + 1, e, max, targets, out, k)
    else let
      val q0 = (if p + 2 <= max then p + 2 else max): [q:int | p < q; q <= n] int q
      val ns = skip_blank(src, q0, e, max)
      val ne = skip_name(src, ns, e, max)
      val q1 = skip_blank(src, ne, e, max)
      val q2 = (if q1 >= max then q1
                else if byte_before(src, q1, e, max) = 40 then skip_blank(src, q1 + 1, e, max)
                else q1): [q:nat | q <= n] int q
      val is_test = (if ns = q0 then false
                     else if ne = ns then false
                     else if q2 = q1 then false
                     else byte_before(src, q2, e, max) = 41): bool
    in
      if is_test then let
        val () = put_char_v(out, targets_byte(targets))
        val () = copy_to_builder_v(src, ns, ne, max, out)
        val () = put_char_v(out, 0)
      in scan_tests(src, ne, e, max, targets, out, k + 1) end
      else scan_tests(src, q0, e, max, targets, out, k)
    end
  end

(* scan_tests over the code span src[ss, se) *)
fn scan_span {l:agz}{n:pos}{k:nat}
  (src: !$A.borrow(byte, l, n), ss: pos_t, se: int, max: int n, targets: test_targets,
   out: !$B.builder_v >> $B.builder_v, k: int k): [r:nat] int r =
  if ss < 0 then k
  else if ss > max then k
  else scan_tests(src, ss, se, max, targets, out, k)

(* The run a span leaves: a $UNITTEST.run block's targets from its
   begin to its end, else none *)
fn next_run {ns:int} (sp: !span(ns), run: test_targets): test_targets =
  case+ sp of
  | SUnittestBegin(_, _, r, targets) => (if r then targets else NoTestTargets())
  | SUnittestEnd(_, _) => NoTestTargets()
  | _ => run

(* The tests sp holds when it is code in a $UNITTEST.run block of the
   targets run (some), appended to out; k plus their number *)
fn span_tests {ls:agz}{ns:pos}{k:nat}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, sp: !span(ns), run: test_targets,
   out: !$B.builder_v >> $B.builder_v, k: int k): [r:nat] int r =
  case+ run of
  | NoTestTargets() => k
  | _ => (case+ sp of
    | SPass(ss, se, v) => (if v then k else scan_tests(src, ss, se, src_max, run, out, k))
    | _ => k)

(* The tests of the $UNITTEST.run blocks among xs, in order, appended
   to out as <targets><name>NUL (targets_byte); run: the targets of the
   block xs starts in, or none *)
fun collect_spans {ls:agz}{ns:pos}{k:nat}{c:nat} .<k>.
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, xs: !spans(ns, k),
   run: test_targets, out: !$B.builder_v >> $B.builder_v, n: int c): [r:nat] int r =
  case+ xs of
  | spans_nil() => n
  | spans_cons(sp, tl) => let
      val n2 = span_tests(src, src_max, sp, run, out, n)
    in collect_spans(src, src_max, tl, next_run(sp, run), out, n2) end

(* The test functions of the $UNITTEST.run blocks of src, in order, as
   <targets><name>NUL entries (targets_byte: the block's targets); the
   number of them. A test is "fn <name> (): bool" in a
   block's code. *)
#pub fn collect_tests {ls:agz}{ns:pos}{k:nat}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, xs: !spans(ns, k),
   out: !$B.builder_v >> $B.builder_v): [r:nat] int r

implement collect_tests (src, src_max, xs, out) =
  collect_spans(src, src_max, xs, NoTestTargets(), out, 0)

(* The offset in t[0, m) of the entry j entries after the one at p (an
   entry is <targets><name>NUL); m when t ends first *)
fun entry_after {l:agz}{nt:pos}{m:nat | m <= nt}{p:nat | p <= m}{j:nat} .<j>.
  (t: !$A.borrow(byte, l, nt), m: int m, p: int p, j: int j): [r:nat | p <= r; r <= m] int r =
  if j <= 0 then p
  else if p >= m then p
  else let
    val ne = nul_in(t, p + 1, m)
  in
    if ne >= m then m
    else entry_after(t, m, ne + 1, j - 1)
  end

(* The dispatch of the tests lo to hi - 1, the entry of test lo at t[p]:
   "<name> ()" for one test, else "(if i < <mid> then <the first half>
   else <the second half>)", so the nesting grows with log2 of the
   number of tests; one else for each test nested past clang's bracket
   depth of 256 (bats#749, keyword: test dispatch) *)
fun put_dispatch {l:agz}{nt:pos}{m:nat | m <= nt}{p:nat | p <= m}{lo,hi:nat | lo < hi} .<hi - lo>.
  (t: !$A.borrow(byte, l, nt), m: int m, p: int p, lo: int lo, hi: int hi,
   dats: !$B.sized_rope): void =
  if hi - lo <= 1 then
    (if p >= m then rbput(dats, "false")
     else let
       val ne = nul_in(t, p + 1, m)
       val () = $B.sized_rope_copy(dats, t, p + 1, ne)
     in rbput(dats, " ()") end)
  else let
    val mid = lo + ndiv(hi - lo, 2)
    val () = rbput(dats, "(if i < ")
    val () = rput_int(dats, mid)
    val () = rbput(dats, " then ")
    val () = put_dispatch(t, m, p, lo, mid, dats)
    val () = rbput(dats, "\n  else ")
    val () = put_dispatch(t, m, entry_after(t, m, p, mid - lo), mid, hi, dats)
  in rbput(dats, ")") end

(* When there are n > 0 tests t[0, tlen): the declaration of
   __bats_test to sats, its implementation to dats; an i outside
   [0, n) is false *)
fn put_dispatch_decl {l:agz}{nt:pos}{tlen:nat | tlen <= nt}{n:nat}
  (n: int n, t: !$A.borrow(byte, l, nt), tlen: int tlen,
   sats: !$B.sized_rope, dats: !$B.sized_rope): void =
  if n <= 0 then ()
  else let
    val () = rbput(sats, "\nfun __bats_test (i: int): bool\n")
    val () = rbput(dats, "\n(* bats test: the i-th test of this module *)\nimplement $BATS_SELF.__bats_test (i) =\n  if i < 0 then false\n  else if i >= ")
    val () = rput_int(dats, n)
    val () = rbput(dats, " then false\n  else ")
    val () = put_dispatch(t, tlen, 0, 0, n, dats)
  in rbput(dats, "\n") end

(* A module that keeps its tests (keeps_unittest) declares
   __bats_test (i: int): bool, which runs its i-th test (in source
   order), for bats test's runner to call *)
fn put_test_dispatch {ls:agz}{ns:pos}{k:nat}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, xs: !spans(ns, k),
   owner: module_owner, sats: !$B.sized_rope, dats: !$B.sized_rope): void =
  if ~keeps_unittest(owner) then () else let
  var tb : $B.builder_v = $B.create()
  val k = collect_tests(src, src_max, xs, tb)
  val @(ta, tlen) = $B.into_arr(tb)
  val @(fz_t, bv_t) = $A.freeze<byte>(ta)
  val () = put_dispatch_decl(k, bv_t, tlen, sats, dats)
  val () = $A.drop<byte>(fz_t, bv_t)
in $A.free<byte>($A.thaw<byte>(fz_t)) end

(* Top-level emit: the module's .sats text appended to sats, its .dats
   text to dats (which holds its two self-staload lines), its shared
   implements to inst, line for line with the .bats (keyword:
   share-instance); @(the lines of the dats prelude, both self-staloads
   included, the number of errors, whether inst has any shared
   implement) *)
#pub fn do_emit {ls:agz}{ns:pos}{k:nat}
  (src: !$A.borrow(byte, ls, ns), src_max: int ns, xs: !spans(ns, k),
   build_target: target, owner: module_owner, is_unsafe: bool, sats: !$B.sized_rope, dats: !$B.sized_rope, inst: !$B.sized_rope
  ): @(int, int, bool)

implement do_emit (src, src_max, xs, build_target, owner, is_unsafe, sats, dats, inst) = let
  (* The staload of each dependency, to the dats (after its self-staload
     line) and, with its alias, to the sats *)
  val dep_count = build_prelude(src, src_max, xs, dats, build_target, owner, 0)
  val () = build_prelude_sats(src, src_max, xs, sats, build_target, owner, 0)
  val () = !g_main0_renamed := false
  val emit_errors = emit_spans(src, src_max, xs, sats, dats, inst, build_target, owner, is_unsafe, 0, 0, false)
  (* The entry point was renamed in the dats (emit_code_v); declare it *)
  val () = put_main0_decl(sats)
  val () = put_test_dispatch(src, src_max, xs, owner, sats, dats)
in @(dep_count + 2, emit_errors, shares_any(xs, build_target, owner, 0)) end

$UNITTEST.run(native) begin

(* dependency tests: whether a[i, i + len) is the bytes of needle *)
fun needle_at {l:agz}{cap:pos}{sn:pos}{i:nat | i + sn <= cap}{j:nat | j <= sn} .<sn - j>.
  (a: !$A.arr(byte, l, cap), i: int i, needle: string sn, len: int sn, j: int j): bool =
  if j >= len then true
  else if byte2int0($A.get<byte>(a, i + j)) <> char2int0(string_get_at(needle, j)) then false
  else needle_at(a, i, needle, len, j + 1)

(* dependency tests: whether a[i, n) holds needle *)
fun holds_needle {l:agz}{cap:pos}{n:nat | n <= cap}{sn:pos}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, cap), n: int n, needle: string sn, len: int sn, i: int i): bool =
  if i + len > n then false
  else if needle_at(a, i, needle, len, 0) then true
  else holds_needle(a, n, needle, len, i + 1)

(* dependency tests: whether a chunk of the text holds needle; the chunks are freed *)
fun chunks_hold {k:nat}{sn:pos} .<k>. (chunks: text_list(k), needle: string sn, len: int sn): bool =
  case+ chunks of
  | ~text_nil() => false
  | ~text_cons(a, n, rest) => let
      val here = holds_needle(a, n, needle, len, 0)
      val () = $A.free<byte>(a)
      val later = chunks_hold(rest, needle, len)
    in here || later end

(* dependency tests: the text emitted in check mode, as owner's, from a module whose test block uses file *)
datatype emitted_text = EmittedDats | EmittedSats

(* dependency tests: whether the .dats or .sats emitted in check mode, as owner's, from a module whose
   $UNITTEST.run block has a #use of file and a test, holds needle *)
fn emitted_holds {sn:pos} (owner: module_owner, text: emitted_text, needle: string sn): bool = let
  val source = $A.alloc<byte>(124)
  val () = $A.write_text(source, 0, $A.text_lit("#pub fn one (): int\n\nimplement one () = 1\n\n$UNITTEST.run(native) begin\n#use file as F\nfn test_kept (): bool = one() = 1\nend\n"), 124)
  val @(frozen, borrowed) = $A.freeze<byte>(source)
  val xs = lex_spans(borrowed, 124, 124)
  val sats = $B.sized_rope_create()
  val dats = $B.sized_rope_create()
  val inst = $B.sized_rope_create()
  val mode = is_test_mode()
  val () = set_test_mode(true)
  val _ = do_emit(borrowed, 124, xs, Native(), owner, false, sats, dats, inst)
  val () = set_test_mode(mode)
  val () = text_list_free(rope_text(inst))
  val () = spans_free(xs)
  val () = $A.drop<byte>(frozen, borrowed)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val len = g1u2i(string1_length(needle))
in
  case+ text of
  | EmittedDats() => let
      val () = text_list_free(rope_text(sats))
    in chunks_hold(rope_text(dats), needle, len) end
  | EmittedSats() => let
      val () = text_list_free(rope_text(dats))
    in chunks_hold(rope_text(sats), needle, len) end
end

(* the block and the test dispatch name the test *)
fn test_dependency_module_emits_no_test (): bool = ~emitted_holds(DependencyModule(), EmittedDats(), "test_kept")

fn test_project_module_emits_its_test (): bool = emitted_holds(ProjectModule(), EmittedDats(), "test_kept")

(* the .dats prelude (build_prelude) staloads the used package's .dats *)
fn test_dependency_module_dats_prelude_staloads_no_test_package (): bool =
  ~emitted_holds(DependencyModule(), EmittedDats(), "\"file/src/lib.dats\"")

fn test_project_module_dats_prelude_staloads_its_test_package (): bool =
  emitted_holds(ProjectModule(), EmittedDats(), "\"file/src/lib.dats\"")

(* the .sats prelude (build_prelude_sats) staloads the used package's .sats *)
fn test_dependency_module_sats_prelude_staloads_no_test_package (): bool =
  ~emitted_holds(DependencyModule(), EmittedSats(), "file/src/lib.sats")

fn test_project_module_sats_prelude_staloads_its_test_package (): bool =
  emitted_holds(ProjectModule(), EmittedSats(), "file/src/lib.sats")

end
