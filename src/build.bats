(* build -- build pipeline for the bats compiler *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use str as S
#use file as F
#use list as L
#use process as P
#use result as R
#use toml as T

staload "helpers.sats"
staload "cache.sats"
staload "facts.sats"
staload "inputs.sats"
staload "built.sats"
staload "stamp.sats"
staload "ats2.sats"
staload "lexer.sats"
staload "emitter.sats"
staload "closure.sats"
staload "lock.sats"

(* Preprocess one .bats file: read -> lex -> emit -> write .sats + .dats
   All three path borrows must be null-terminated builder arrays, in their
   first sm, ss and sd bytes. With --jobs over 1 the emit is a child's, run
   beside the others (keyword: emit jobs); the note (note_bv[0, nm), none
   when nm is 0) is printed, and the build fails, when the emit fails, after
   what the emit printed and in module order. *)
#pub fn preprocess_one
  {l1,l2,l3,ln:agz}{n1,n2,n3,nn:pos}{m1:nat | m1 <= n1; m1 <= 524288}{nm:nat | nm <= nn; nm <= 524288}
  {m2:nat | m2 <= n2; m2 <= 524288}{m3:nat | m3 <= n3; m3 <= 524288}
  (src_bv: !$A.borrow(byte, l1, n1), sm: int m1,
   sats_bv: !$A.borrow(byte, l2, n2), ss: int m2,
   dats_bv: !$A.borrow(byte, l3, n3), sd: int m3,
   build_target: target, owner: module_owner, is_unsafe: bool,
   target_changed: bool,
   note_bv: !$A.borrow(byte, ln, nn), nm: int nm): void

(* The shared implements inst written to bats_instances/<name>.dats beside
   the .dats at dats_bv, its directory made first (keyword: share-instance);
   true when written *)
fn write_instances {l3:agz}{n3:pos}{m3:nat | m3 <= n3; m3 <= 524288}
  (dats_bv: !$A.borrow(byte, l3, n3), sd: int m3, inst: $B.sized_rope): bool = let
  val dbn = find_basename_start(dats_bv, 0, sd, ~1)
  val de = find_null_bv_from(dats_bv, 0, sd)
  var db : $B.builder_v = $B.create()
  val () = copy_to_builder_v(dats_bv, 0, dbn, sd, db)
  val () = bput_v(db, "bats_instances")
  val () = put_char_v(db, 0)
  val @(da, da_len) = $B.into_arr(db)
  val @(fz_d, bv_d) = $A.freeze<byte>(da)
  val () = $R.discard<int><$F.io_error>(file_mkdir_m(bv_d, da_len, 493))
  val () = $A.drop<byte>(fz_d, bv_d)
  val () = $A.free<byte>($A.thaw<byte>(fz_d))
  var fb : $B.builder_v = $B.create()
  val () = copy_to_builder_v(dats_bv, 0, dbn, sd, fb)
  val () = bput_v(fb, "bats_instances/")
  val () = copy_to_builder_v(dats_bv, dbn, de, sd, fb)
  val () = put_char_v(fb, 0)
  val @(fa, fa_len) = $B.into_arr(fb)
  val @(fz_f, bv_f) = $A.freeze<byte>(fa)
  val [k:int] ic = rope_text(inst)
  val r = (case+ write_settled(bv_f, fa_len, write_file_from_rope(bv_f, fa_len, ic)) of
    | ~Settled() => true
    | ~Failed() => false): bool
  val () = text_list_free(ic)
  val () = $A.drop<byte>(fz_f, bv_f)
  val () = $A.free<byte>($A.thaw<byte>(fz_f))
in r end

(* The emission of a module whose .dats is not fresh; bv_sa is the path of
   its .src, in the first sl bytes, and hs the hash of the source *)
fn preprocess_changed {l1,l2,l3,ls:agz}{nsa:pos}{msa:nat | msa <= nsa; msa <= 524288}
  {n1,n2,n3:pos}{m1:nat | m1 <= n1; m1 <= 524288}
  {m2:nat | m2 <= n2; m2 <= 524288}{m3:nat | m3 <= n3; m3 <= 524288}
  (src_bv: !$A.borrow(byte, l1, n1), sm: int m1,
   sats_bv: !$A.borrow(byte, l2, n2), ss: int m2,
   dats_bv: !$A.borrow(byte, l3, n3), sd: int m3,
   bv_sa: !$A.borrow(byte, ls, nsa), sl: int msa, hs: $B.builder_v,
   build_target: target, owner: module_owner, is_unsafe: bool, child: bool): int = let
  (* the .src first emptied, before anything of the module is written: a
     .src that still holds the old hash, beside a .dats or .sats cut short
     by a write that failed, would make them fresh (bats-lang/bats#359) *)
  val emptied = (case+ write_settled(bv_sa, sl, write_file_from_builder_m(bv_sa, sl, $B.create())) of
    | ~Settled() => true
    | ~Failed() => false): bool
in
  if ~emptied then let
    val () = $B.builder_free(hs)
  in ~1 end
  else case+ read_whole_m(src_bv, sm) of
  | ~whole_ok(ar, piece, m, nbytes) => let
      val @(fz_src, bv_src) = $A.freeze<byte>(piece)
      val xs = lex_spans(bv_src, nbytes, m)
      val sats = $B.sized_rope_create()
      (* The .dats staloads its own .sats first *)
      val dats = $B.sized_rope_create()
      var hb : $B.builder_v = $B.create()
      val bn_start = find_basename_start(sats_bv, 0, ss, ~1)
      val bn_end = find_null_bv_from(sats_bv, bn_start, ss)
      val () = bput_v(hb, "staload \"./")
      val () = copy_to_builder_v(sats_bv, bn_start, bn_end, ss, hb)
      (* and its own shared implements, on the same line (keyword: share-instance) *)
      val () = bput_v(hb, "\" staload _ = \"./bats_instances/")
      val () = copy_to_builder_v(sats_bv, bn_start, bn_end - 5, ss, hb)
      val () = bput_v(hb, ".dats\"\n")
      (* and under BATS_SELF, so the module's __bats_test implementation names its own declaration (keyword: test dispatch) *)
      val () = bput_v(hb, "staload BATS_SELF = \"./")
      val () = copy_to_builder_v(sats_bv, bn_start, bn_end, ss, hb)
      val () = bput_v(hb, "\"\n")
      val () = $B.sized_rope_append(dats, hb)
      (* The shared implements, one directory down, line for line with the
         .bats: the prelude and the module's own .sats on its first line *)
      val inst = $B.sized_rope_create()
      var ib : $B.builder_v = $B.create()
      val () = bput_v(ib, "#include \"share/atspre_staload.hats\" staload \"./../")
      val () = copy_to_builder_v(sats_bv, bn_start, bn_end, ss, ib)
      val () = bput_v(ib, "\" ")
      val () = $B.sized_rope_append(inst, ib)
      val @(pre_lines, safety_errors, shares) =
        do_emit(bv_src, m, xs, build_target, owner, is_unsafe, sats, dats, inst)
      (* none shared: a text that does not move with the module's lines *)
      val inst = (if shares then inst else let
          val () = text_list_free(rope_text(inst))
          val none = $B.sized_rope_create()
          val () = $B.sized_rope_append(none, instances_none_text())
        in none end): $B.sized_rope
      val () = spans_free(xs)
      val () = $A.drop<byte>(fz_src, bv_src)
      val () = whole_free(ar, $A.thaw<byte>(fz_src))
      (* Write .sats, unless it holds these bytes already: every module that
         reads it is rebuilt when it changes (its key names it, keyword:
         build-module-keys). In
         check and test mode, whose C is never shipped, not when it has
         only moved (sats_moved): a private declaration added or changed
         before its #pub ones, as a static test's snippet is, changes no
         module that staloads it, so only this module is checked again. *)
      val [ks:int] sc = rope_text(sats)
      val r1 = (if file_has_rope(sats_bv, ss, sc) then true
        else let
          (* a child emit takes the stamp alone: others run beside it (keyword: emit jobs) *)
          val lk = (if child then emit_lock_take() else EmitNotNeeded()): emit_lock
          val r = (if ~emit_lock_held(lk) then false else let
            val before = (if is_test_mode() then read_whole_m(sats_bv, ss)
                          else whole_err($F.NotFound())): whole_file
            (* the stamp first (see sats_stamp_save): a kill between the two
               must not leave a C fresh that was built from the older .sats *)
            val saved = (if is_test_mode() then sats_stamp_save()
                         else whole_err($F.NotFound())): whole_file
            val stamped = touch_sats_stamp()
            val r = (if stamped = 0 then (case+ write_settled(sats_bv, ss, write_file_from_rope(sats_bv, ss, sc)) of
                | ~Settled() => true
                | ~Failed() => false)
              else false): bool
            val moved = (if r then sats_moved(before, sats_bv, ss)
              else let
                val () = (case+ before of
                  | ~whole_ok(ar, p, _, _) => whole_free(ar, p)
                  | ~whole_err(_) => ())
              in false end): bool
            val () = sats_stamp_end(saved, moved)
          in r end): bool
          val () = emit_lock_give(lk)
        in r end): bool
      val () = text_list_free(sc)
      val [kd:int] dc = rope_text(dats)
      (* a write that failed stops the module: nothing more of it is written *)
      val r2 = (if r1 then (case+ write_settled(dats_bv, sd, write_file_from_rope(dats_bv, sd, dc)) of
          | ~Settled() => true
          | ~Failed() => false)
        else false): bool
      val () = text_list_free(dc)
      val r2 = (if r2 then write_instances(dats_bv, sd, inst)
        else let val () = text_list_free(rope_text(inst)) in false end): bool
      (* <dats>.pre: its prelude line count, for mapping patsopt's line
         numbers back to the .bats (Rust: DatsFile.prelude_offset) *)
      var pb : $B.builder_v = $B.create()
      val de = find_null_bv_from(dats_bv, 0, sd)
      val () = copy_to_builder_v(dats_bv, 0, de, sd, pb)
      val () = bput_v(pb, ".pre")
      val () = put_char_v(pb, 0)
      val @(pa, pa_len) = $B.into_arr(pb)
      val @(fz_pa, bv_pa) = $A.freeze<byte>(pa)
      var nb : $B.builder_v = $B.create()
      val () = put_int_v(nb, pre_lines)
      val nbv = nb
      val r3 = (if r1 && r2 then (case+ write_settled(bv_pa, pa_len, write_file_from_builder_m(bv_pa, pa_len, nbv)) of
          | ~Settled() => true
          | ~Failed() => false)
        else let val () = $B.builder_free(nbv) in false end): bool
      val () = $A.drop<byte>(fz_pa, bv_pa)
      val () = $A.free<byte>($A.thaw<byte>(fz_pa))
      val rc0 = (if safety_errors > 0 then safety_errors
        else if r1 && r2 && r3 then 0 else ~1): int
      (* <dats>.src: the source's hash when the emission succeeded, else
         it stays empty (above), so that a failed emission is never fresh;
         a hash that cannot be written whole is a failure too *)
      val rc = (if rc0 = 0 then (case+ write_settled(bv_sa, sl, write_file_from_builder_m(bv_sa, sl, hs)) of
          | ~Settled() => 0
          | ~Failed() => ~1)
        else let
          val () = $B.builder_free(hs)
        in rc0 end): int
    in rc end
  | ~whole_err(_) => let
      val () = $B.builder_free(hs)
    in ~1 end
end

(* What the freshness of a module's .dats says: whether it is fresh, the
   source's hash (for <dats>.src once the .dats is written) and the path of
   the .src. Cache check: the .dats is fresh when the source still has the
   sha256 it was emitted from (kept in <dats>.src) and the target is the
   same. An mtime cannot tell: a relocked dependency's files keep their
   archive's mtimes, older than the .dats emitted from the files they
   replace. (The .dats is written on every emission; the .sats only when it
   changes.) *)
fn module_state {l1,l3:agz}{n1,n3:pos}{m1:nat | m1 <= n1; m1 <= 524288}{m3:nat | m3 <= n3; m3 <= 524288}
  (src_bv: !$A.borrow(byte, l1, n1), sm: int m1,
   dats_bv: !$A.borrow(byte, l3, n3), sd: int m3, target_changed: bool)
  : [ls:agz][nsa:pos][msa:nat | msa <= nsa; msa <= 524288] @(bool, $B.builder_v, $A.arr(byte, ls, nsa), int msa) = let
  var hb : $B.builder_v = $B.create()
  val hashed = put_file_sha256_m(src_bv, sm, hb)
  var sb : $B.builder_v = $B.create()
  val de0 = find_null_bv_from(dats_bv, 0, sd)
  val () = copy_to_builder_v(dats_bv, 0, de0, sd, sb)
  val () = bput_v(sb, ".src")
  val () = put_char_v(sb, 0)
  val @(sa, sl) = $B.into_arr(sb)
  val @(fz_sa, bv_sa) = $A.freeze<byte>(sa)
  val dats_there = file_exists_m(dats_bv, sd)
  val @(ha, hlen) = $B.into_arr(hb)
  val @(fz_ha, bv_ha) = $A.freeze<byte>(ha)
  val fresh = (if target_changed then false
    else if ~hashed then false
    else if ~dats_there then false
    else file_has_bytes_m(bv_sa, sl, bv_ha, hlen)): bool
  var hs : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv_ha, 0, hlen, hlen, hs)
  val () = $A.drop<byte>(fz_ha, bv_ha)
  val () = $A.free<byte>($A.thaw<byte>(fz_ha))
  val () = $A.drop<byte>(fz_sa, bv_sa)
in @(fresh, hs, $A.thaw<byte>(fz_sa), sl) end

(* emit jobs: the words a child emit is started with after its own path: _emit, the three paths, the target
   (0 native, 1 wasm), the package's unsafety, the test mode and whether the module is a dependency's
   (0 or 1, keyword: dependency tests), each ended by a NUL *)
fn emit_words {l1,l2,l3:agz}{n1,n2,n3:pos}{m1:nat | m1 <= n1}{m2:nat | m2 <= n2}{m3:nat | m3 <= n3}
  (src_bv: !$A.borrow(byte, l1, n1), sm: int m1,
   sats_bv: !$A.borrow(byte, l2, n2), ss: int m2,
   dats_bv: !$A.borrow(byte, l3, n3), sd: int m3,
   build_target: target, owner: module_owner, is_unsafe: bool): $B.builder_v = let
  var w : $B.builder_v = $B.create()
  val () = bput_v(w, "_emit")
  val () = put_char_v(w, 0)
  val () = copy_to_builder_v(src_bv, 0, find_null_bv_from(src_bv, 0, sm), sm, w)
  val () = put_char_v(w, 0)
  val () = copy_to_builder_v(sats_bv, 0, find_null_bv_from(sats_bv, 0, ss), ss, w)
  val () = put_char_v(w, 0)
  val () = copy_to_builder_v(dats_bv, 0, find_null_bv_from(dats_bv, 0, sd), sd, w)
  val () = put_char_v(w, 0)
  val () = put_char_v(w, (if same_target(build_target, Wasm()) then 49 else 48))
  val () = put_char_v(w, 0)
  val () = put_char_v(w, (if is_unsafe then 49 else 48))
  val () = put_char_v(w, 0)
  val () = put_char_v(w, (if is_test_mode() then 49 else 48))
  val () = put_char_v(w, 0)
  val () = put_char_v(w, (case+ owner of ProjectModule() => 48 | DependencyModule() => 49))
  val () = put_char_v(w, 0)
in w end

implement preprocess_one
  (src_bv, sm, sats_bv, ss, dats_bv, sd, build_target, owner, is_unsafe, target_changed, note_bv, nm) = let
  val @(fresh, hs, sa, sl) = module_state(src_bv, sm, dats_bv, sd, target_changed)
  val @(fz_sa, bv_sa) = $A.freeze<byte>(sa)
  (* a child when more than one emit may run (emit jobs); false when it was not started, every earlier job ended *)
  val started = (if fresh then false
    else if jobs_effective() > 1 then
      emit_start(emit_words(src_bv, sm, sats_bv, ss, dats_bv, sd, build_target, owner, is_unsafe),
        src_bv, sm, note_bv, nm)
    else false): bool
in
  if fresh || started then let
    val () = $B.builder_free(hs)
    val () = $A.drop<byte>(fz_sa, bv_sa)
    val () = $A.free<byte>($A.thaw<byte>(fz_sa))
  in end
  else let
    val rc = preprocess_changed(src_bv, sm, sats_bv, ss, dats_bv, sd, bv_sa, sl, hs, build_target, owner, is_unsafe, false)
    val () = $A.drop<byte>(fz_sa, bv_sa)
    val () = $A.free<byte>($A.thaw<byte>(fz_sa))
  in
    if rc <> 0 && nm > 0 then let
      val () = set_build_err()
    in print_borrow(note_bv, 0, nm, nm) end
    else ()
  end
end

(* preprocess_one with its note in a builder (consumed) *)
fn preprocess_noted
  {l1,l2,l3:agz}{n1,n2,n3:pos}{m1:nat | m1 <= n1; m1 <= 524288}
  {m2:nat | m2 <= n2; m2 <= 524288}{m3:nat | m3 <= n3; m3 <= 524288}
  (src_bv: !$A.borrow(byte, l1, n1), sm: int m1,
   sats_bv: !$A.borrow(byte, l2, n2), ss: int m2,
   dats_bv: !$A.borrow(byte, l3, n3), sd: int m3,
   build_target: target, owner: module_owner, is_unsafe: bool, target_changed: bool, note: $B.builder_v): void = let
  val @(na, nl) = $B.into_arr(note)
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  val () = preprocess_one(src_bv, sm, sats_bv, ss, dats_bv, sd, build_target, owner, is_unsafe, target_changed, bv_n, nl)
  val () = $A.drop<byte>(fz_n, bv_n)
in $A.free<byte>($A.thaw<byte>(fz_n)) end

(* emit jobs: the end of the word that starts at p of buf[0, k) *)
fun emit_word_end {l:agz}{k:nat | k <= 8192}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 8192), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else emit_word_end(buf, k, p + 1)

(* emit jobs: the start of word n (argv[0] is word 0) of buf[0, k) *)
fun emit_word_start {l:agz}{k:nat | k <= 8192}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 8192), k: int k, p: int p, n: int): [r:nat | r <= k] int r =
  if n <= 0 then p
  else let
    val e = emit_word_end(buf, k, p)
  in if e >= k then e else emit_word_start(buf, k, e + 1, n - 1) end

(* emit jobs: word n of buf[0, k), then a NUL, in a builder *)
fn emit_word {l:agz}{k:nat | k <= 8192} (buf: !$A.arr(byte, l, 8192), k: int k, n: int): $B.builder_v = let
  fun put {p,e:nat | p <= e; e <= k} .<e - p>.
    (buf: !$A.arr(byte, l, 8192), p: int p, e: int e, b: !$B.builder_v >> $B.builder_v): void =
    if p >= e then ()
    else let
      val () = put_char_v(b, byte2int0($A.get<byte>(buf, p)))
    in put(buf, p + 1, e, b) end
  val st = emit_word_start(buf, k, 0, n)
  val e = emit_word_end(buf, k, st)
  var b : $B.builder_v = $B.create()
  val () = put(buf, st, e, b)
  val () = put_char_v(b, 0)
in b end

(* emit jobs: whether word n of buf[0, k) is the one byte "1" *)
fn emit_word_one {l:agz}{k:nat | k <= 8192} (buf: !$A.arr(byte, l, 8192), k: int k, n: int): bool = let
  val st = emit_word_start(buf, k, 0, n)
  val e = emit_word_end(buf, k, st)
in e = st + 1 && byte2int0($A.get<byte>(buf, st)) = 49 end

(* emit jobs: whose module the child emits, from word 8 that emit_words wrote (keyword: dependency tests) *)
fn owner_of_words {l:agz}{k:nat | k <= 8192} (buf: !$A.arr(byte, l, 8192), k: int k): module_owner =
  if emit_word_one(buf, k, 8) then DependencyModule() else ProjectModule()

(* emit jobs: whether word 1 is _emit *)
fn emit_named {l:agz}{k:nat | k <= 8192} (buf: !$A.arr(byte, l, 8192), k: int k): bool = let
  val st = emit_word_start(buf, k, 0, 1)
  val e = emit_word_end(buf, k, st)
  fun same {s:nat | s <= k}{i:nat | i <= 5} .<5 - i>. (buf: !$A.arr(byte, l, 8192), k: int k, st: int s, i: int i): bool =
    if i >= 5 then true
    else if st + i >= k then false
    else if byte2int0($A.get<byte>(buf, st + i)) <> char2int0(string_get_at("_emit", i)) then false
    else same(buf, k, st, i + 1)
in e = st + 5 && same(buf, k, st, 0) end

(* emit jobs: what emit_main did: ran the child emit (and exited), found another command, could not read the
   arguments, or found _emit in arguments cut at the buffer's 8192 bytes *)
#pub datavtype emit_call =
  | EmitRan of ()
  | EmitNotCalled of ()
  | EmitArgsUnread of ()
  | EmitArgsCut of ()

(* emit jobs: a child emit, `bats _emit <src> <sats> <dats> <target> <unsafe> <test> <dependency>` (emit_words): the module
   is emitted as preprocess_one does it in bats itself, with the stamp under the emit lock, and the child exits
   with the status bits its parent reads (emit_job_end): 1 the emit failed, 2 the build failed, 4 the stamp
   moved, 8 the emit lock was refused. A cut _emit writes nothing (emit_start starts none over 8191 bytes). *)
#pub fn emit_main (): emit_call

implement emit_main () = let
  val args = $A.alloc<byte>(8192)
in
  case+ $E.args_read(args, 8192) of
  | ~$R.none() => let
      val () = $A.free<byte>(args)
    in EmitArgsUnread() end
  | ~$R.some(k) =>
      if ~emit_named(args, k) then let
        val () = $A.free<byte>(args)
      in EmitNotCalled() end
      else if k >= 8192 then let
        val () = $A.free<byte>(args)
      in EmitArgsCut() end
      else let
        val build_target = (if emit_word_one(args, k, 5) then Wasm() else Native()): target
        val is_unsafe = emit_word_one(args, k, 6)
        val () = set_test_mode(emit_word_one(args, k, 7))
        val owner = owner_of_words(args, k)
        val @(sp, sm) = $B.into_arr(emit_word(args, k, 2))
        val @(ssa, ss) = $B.into_arr(emit_word(args, k, 3))
        val @(sda, sd) = $B.into_arr(emit_word(args, k, 4))
        val () = $A.free<byte>(args)
        val @(fz_sp, bv_sp) = $A.freeze<byte>(sp)
        val @(fz_ss, bv_ss) = $A.freeze<byte>(ssa)
        val @(fz_sd, bv_sd) = $A.freeze<byte>(sda)
        (* names_fresh false at the end says the stamp moved (touch_sats_stamp) *)
        val () = names_set_fresh(true)
        val @(_, hs, sa, sl) = module_state(bv_sp, sm, bv_sd, sd, true)
        val @(fz_sa, bv_sa) = $A.freeze<byte>(sa)
        val rc = preprocess_changed(bv_sp, sm, bv_ss, ss, bv_sd, sd, bv_sa, sl, hs, build_target, owner, is_unsafe, true)
        val () = $A.drop<byte>(fz_sa, bv_sa)
        val () = $A.free<byte>($A.thaw<byte>(fz_sa))
        val () = $A.drop<byte>(fz_sd, bv_sd)
        val () = $A.free<byte>($A.thaw<byte>(fz_sd))
        val () = $A.drop<byte>(fz_ss, bv_ss)
        val () = $A.free<byte>($A.thaw<byte>(fz_ss))
        val () = $A.drop<byte>(fz_sp, bv_sp)
        val () = $A.free<byte>($A.thaw<byte>(fz_sp))
        val failed = (if rc <> 0 then 1 else 0): int
        val broke = (if has_build_err() then 2 else 0): int
        val moved = (if names_fresh() then 0 else 4): int
        val refused = (if emit_lock_refused() then 8 else 0): int
        val status = failed + broke + moved + refused
        val () = exit_void(status)
      in EmitRan() end
end

(* ============================================================
   Helpers: run patsopt/cc on all extra .dats/.c files in a dir
   ============================================================ *)

(* Run patsopt on all non-lib .dats files in a build src dir, skipping
   ones whose C output is already fresh. A failure is a build error.
   dir_bv: null-terminated path like "build/bats_modules/foo/src" *)
fn patsopt_dir_extra
  {ld:agz}{lph:agz}{nd:pos}{dm:nat | dm <= nd; dm <= 524288}
  (dir_bv: !$A.borrow(byte, ld, nd), dir_len: int dm,
   ph: !$A.borrow(byte, lph, 12288), phlen: int): void = let
  val dr = dir_read_m(dir_bv, dir_len)
in case+ dr of
  | ~$R.ok(d) => let
      fun loop {n,i:nat | i <= n} .<n - i>.
        (d: !$F.entries(n), i: int i, n: int n,
         dir_bv: !$A.borrow(byte, ld, nd), dir_len: int dm,
         ph: !$A.borrow(byte, lph, 12288), phlen: int): void =
        if i >= n then ()
        else let
          val e = $A.alloc<byte>(1024)
          val el = $F.entries_name(d, i, e, 1024)
        in let
            val is_d = has_dats_ext(e, el, 1024)
            val is_l = is_lib_dats(e, el, 1024)
          in if is_d then
            if is_l then let val () = $A.free<byte>(e)
            in loop(d, i + 1, n, dir_bv, dir_len, ph, phlen) end
            else let
              val stem = el - 5
              val @(fz_e, bv_e) = $A.freeze<byte>(e)
              val dl = dir_len - 1
              val fresh = let
                var fo : $B.builder_v = $B.create()
                val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, fo)
                val () = bput_v(fo, "/")
                val () = copy_to_builder_v(bv_e, 0, stem, 1024, fo)
                val () = bput_v(fo, "_dats.c")
                val () = put_char_v(fo, 0)
                var fi : $B.builder_v = $B.create()
                val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, fi)
                val () = bput_v(fi, "/")
                val () = copy_to_builder_v(bv_e, 0, el, 1024, fi)
                val () = put_char_v(fi, 0)
              in module_fresh(fo, fi) end
              (* the arrays run_patsopt takes are made only for a module that is run *)
              val rc = (if fresh then 0 else let
                  var ob : $B.builder_v = $B.create()
                  val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, ob)
                  val () = bput_v(ob, "/")
                  val () = copy_to_builder_v(bv_e, 0, stem, 1024, ob)
                  val () = bput_v(ob, "_dats.c")
                  val () = put_char_v(ob, 0)
                  val @(oa, ol) = $B.into_arr(ob)
                  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
                  var ib : $B.builder_v = $B.create()
                  val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, ib)
                  val () = bput_v(ib, "/")
                  val () = copy_to_builder_v(bv_e, 0, el, 1024, ib)
                  val () = put_char_v(ib, 0)
                  val @(ia, il) = $B.into_arr(ib)
                  val @(fz_i, bv_i) = $A.freeze<byte>(ia)
                  val r = run_patsopt(ph, phlen, bv_o, ol, bv_i, il)
                  val () = $A.drop<byte>(fz_o, bv_o)
                  val () = $A.free<byte>($A.thaw<byte>(fz_o))
                  val () = $A.drop<byte>(fz_i, bv_i)
                  val () = $A.free<byte>($A.thaw<byte>(fz_i))
                in r end): int
              val () = $A.drop<byte>(fz_e, bv_e)
              val () = $A.free<byte>($A.thaw<byte>(fz_e))
            in loop(d, i + 1, n, dir_bv, dir_len, ph, phlen) end
          else let val () = $A.free<byte>(e)
          in loop(d, i + 1, n, dir_bv, dir_len, ph, phlen) end
          end
        end
      val () = loop(d, 0, $F.entries_count(d), dir_bv, dir_len, ph, phlen)
      val () = $F.entries_free(d)
    in end
  | ~$R.err(_) => ()
end

(* Run cc on all non-lib _dats.c files in a build src dir. *)
fn cc_dir_extra
  {ld:agz}{lph:agz}{nd:pos}{dm:nat | dm <= nd; dm <= 524288}
  (dir_bv: !$A.borrow(byte, ld, nd), dir_len: int dm,
   ph: !$A.borrow(byte, lph, 12288), phlen: int,
   rel: profile): void = let
  val dr = dir_read_m(dir_bv, dir_len)
in case+ dr of
  | ~$R.ok(d) => let
      fun loop {n,i:nat | i <= n} .<n - i>.
        (d: !$F.entries(n), i: int i, n: int n,
         dir_bv: !$A.borrow(byte, ld, nd), dir_len: int dm,
         ph: !$A.borrow(byte, lph, 12288), phlen: int,
         rel: profile): void =
        if i >= n then ()
        else let
          val e = $A.alloc<byte>(1024)
          val el = $F.entries_name(d, i, e, 1024)
        in let
            val is_c = has_dats_c_ext(e, el, 1024)
          in if ~is_c then let val () = $A.free<byte>(e)
            in loop(d, i + 1, n, dir_bv, dir_len, ph, phlen, rel) end
          else let
            val is_l = has_lib_dats_c_sfx(e, el, 1024)
          in if is_l then let val () = $A.free<byte>(e)
            in loop(d, i + 1, n, dir_bv, dir_len, ph, phlen, rel) end
            else let
              val stem = el - 2
              val @(fz_e, bv_e) = $A.freeze<byte>(e)
              val dl = dir_len - 1
              (* fresh like a plain dependency's object (bats#254) *)
              val cc_fresh = let
                var fo : $B.builder_v = $B.create()
                val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, fo)
                val () = bput_v(fo, "/")
                val () = copy_to_builder_v(bv_e, 0, stem, 1024, fo)
                val () = bput_v(fo, ".o")
                val () = put_char_v(fo, 0)
                var fi : $B.builder_v = $B.create()
                val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, fi)
                val () = bput_v(fi, "/")
                val () = copy_to_builder_v(bv_e, 0, el, 1024, fi)
                val () = put_char_v(fi, 0)
              in native_object_fresh(rel, ph, phlen, fo, fi) end
              (* the arrays run_cc takes are made only for an object that is made *)
              val _ = (if cc_fresh then 0 else let
                  var ob : $B.builder_v = $B.create()
                  val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, ob)
                  val () = bput_v(ob, "/")
                  val () = copy_to_builder_v(bv_e, 0, stem, 1024, ob)
                  val () = bput_v(ob, ".o")
                  val () = put_char_v(ob, 0)
                  val @(oa, ol) = $B.into_arr(ob)
                  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
                  var ib : $B.builder_v = $B.create()
                  val () = copy_to_builder_v(dir_bv, 0, dl, dir_len, ib)
                  val () = bput_v(ib, "/")
                  val () = copy_to_builder_v(bv_e, 0, el, 1024, ib)
                  val () = put_char_v(ib, 0)
                  val @(ia, il) = $B.into_arr(ib)
                  val @(fz_i, bv_i) = $A.freeze<byte>(ia)
                  val r = run_cc(ph, phlen, bv_o, ol, bv_i, il, rel)
                  val () = $A.drop<byte>(fz_o, bv_o)
                  val () = $A.free<byte>($A.thaw<byte>(fz_o))
                  val () = $A.drop<byte>(fz_i, bv_i)
                  val () = $A.free<byte>($A.thaw<byte>(fz_i))
                in r end): int
              val () = $A.drop<byte>(fz_e, bv_e)
              val () = $A.free<byte>($A.thaw<byte>(fz_e))
            in loop(d, i + 1, n, dir_bv, dir_len, ph, phlen, rel) end
            end
          end
        end
      val () = loop(d, 0, $F.entries_count(d), dir_bv, dir_len, ph, phlen, rel)
      val () = $F.entries_free(d)
    in end
  | ~$R.err(_) => ()
end

(* ============================================================
   The cache's orphans: a module's files in build/src (its .sats,
   .dats, .dats.src, .dats.pre, _dats.c and objects) are kept between
   builds, and the module list is read from there, so a module deleted
   from src/ (or absent from the branch checked out) was still compiled
   and linked (#219). Before anything is compiled, each cached file
   whose src/<module>.bats is gone is removed.
   ============================================================ *)

(* Whether name[i, i + 6) is "_dats." or "_sats." *)
fn is_c_mark {l:agz}{n:pos}{i:nat | i + 6 <= n}
  (name: !$A.arr(byte, l, n), i: int i): bool = let
  fn at {l:agz}{n:pos}{j:nat | j < n} (name: !$A.arr(byte, l, n), j: int j): int =
    byte2int0($A.get<byte>(name, j))
  val kind = at(name, i + 1)
in
  at(name, i) = 95 && (kind = 100 || kind = 115) && at(name, i + 2) = 97
  && at(name, i + 3) = 116 && at(name, i + 4) = 115 && at(name, i + 5) = 46
end

(* Where the module's name ends in a cached file's name[0, k): before
   "_dats." or "_sats." (its C and objects), else before the first '.';
   k when there is neither (a directory, such as bin) *)
fun module_name_end {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (name: !$A.arr(byte, l, n), k: int k, i: int i): [e:nat | e <= k] int e =
  if i >= k then k
  else if byte2int0($A.get<byte>(name, i)) = 46 then i
  else if i + 6 <= k then (if is_c_mark(name, i) then i else module_name_end(name, k, i + 1))
  else module_name_end(name, k, i + 1)

(* Removes <dir>/<name> (dir is build/src, or its bats_instances) when
   src/<module>.bats is gone; name's buffer is freed *)
fn prune_cached {l:agz}{n:pos}{k:nat | k <= n}{dn:nat | dn < $B.BUILDER_CAP}
  (name: $A.arr(byte, l, n), k: int k, max: int n, dir: string dn): void = let
  val stop = module_name_end(name, k, 0)
  (* bats's own modules (_bats_facts, _bats_inputs) have no source in src/ *)
  val own = (if k >= 6 then
      peek_arr(name, 0, max) = 95 && peek_arr(name, 1, max) = 98 && peek_arr(name, 2, max) = 97
      && peek_arr(name, 3, max) = 116 && peek_arr(name, 4, max) = 115 && peek_arr(name, 5, max) = 95
    else false): bool
in
  if own then $A.free<byte>(name)
  else if stop <= 0 then $A.free<byte>(name)
  else if stop >= k then $A.free<byte>(name)
  else let
    val @(fz_name, bv_name) = $A.freeze<byte>(name)
    var source : $B.builder_v = $B.create()
    val () = bput_v(source, "src/")
    val () = copy_to_builder_v(bv_name, 0, stop, max, source)
    val () = bput_v(source, ".bats")
    val () = put_char_v(source, 0)
    val @(source_arr, source_len) = $B.into_arr(source)
    val @(fz_source, bv_source) = $A.freeze<byte>(source_arr)
    val present = file_exists_m(bv_source, source_len)
    val () = $A.drop<byte>(fz_source, bv_source)
    val () = $A.free<byte>($A.thaw<byte>(fz_source))
    val () = (if present then ()
      else let
        val (nul_x | exec) = $P.path_of_string_proved("rm")
        val @(fz_x, bv_x) = $A.barr_freeze(exec)
        var b1 = $B.create()
        val () = bput_v(b1, "rm")
        var b2 = $B.create()
        val () = bput_v(b2, "-f")
        var b3 = $B.create()
        val () = bput_v(b3, dir)
        val () = bput_v(b3, "/")
        val () = copy_to_builder_v(bv_name, 0, k, max, b3)
        val _ = run_cmd(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
          $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil()))))
        val () = $A.cborrow_drop(fz_x, bv_x)
      in $A.barr_free($A.barr_thaw(fz_x)) end)
    val () = $A.drop<byte>(fz_name, bv_name)
  in $A.free<byte>($A.thaw<byte>(fz_name)) end
end

(* Removes each file of dir (build/src, or its bats_instances) whose module
   is no longer in src/ *)
fn prune_orphans_in {dn:nat | dn < $B.BUILDER_CAP} (dir_name: string dn): void = let
  fun prune_each {n,i:nat | i <= n} .<n - i>.
    (es: !$F.entries(n), i: int i, n: int n, dir_name: string dn): void =
    if i >= n then ()
    else let
      val name = $A.alloc<byte>(1024)
      val name_len = $F.entries_name(es, i, name, 1024)
      val () = (if is_dot_or_dotdot(name, name_len, 1024) then $A.free<byte>(name)
        else prune_cached(name, name_len, 1024, dir_name))
    in prune_each(es, i + 1, n, dir_name) end
  val @(dir, dir_len) = str_into_arr(dir_name)
  val @(fz_dir, bv_dir) = $A.freeze<byte>(dir)
  val listed = dir_read_m(bv_dir, dir_len)
  val () = $A.drop<byte>(fz_dir, bv_dir)
  val () = $A.free<byte>($A.thaw<byte>(fz_dir))
in
  case+ listed of
  | ~$R.ok(es) => let
      val () = prune_each(es, 0, $F.entries_count(es), dir_name)
    in $F.entries_free(es) end
  | ~$R.err(_) => ()
end

(* Removes each file of build/src whose module is no longer in src/, and
   its shared implements (keyword: share-instance) *)
fn prune_orphans (): void = let
  val () = names_set_fresh(false)
  val () = prune_orphans_in("build/src")
in prune_orphans_in("build/src/bats_instances") end

(* ============================================================
   clean: remove build/, dist/ and docs/, as the Rust bats does:
   "cleaned N artifacts", N being how many of them existed
   ============================================================ *)
fn dir_present {sn:nat | sn < $B.BUILDER_CAP} (name: string sn): int = let
  val @(p, p_len) = str_into_arr(name)
  val @(fz_p, bv_p) = $A.freeze<byte>(p)
  val e = file_exists_m(bv_p, p_len)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in if e then 1 else 0 end

#pub fn do_clean(): void

implement do_clean() = let
  val removed = dir_present("build") + dir_present("dist") + dir_present("docs")
  val (nul_exec | exec) = $P.path_of_string_proved("rm")
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "rm")
  var b2 = $B.create()
  val () = bput_v(b2, "-rf")
  var b3 = $B.create()
  val () = bput_v(b3, "build")
  var b4 = $B.create()
  val () = bput_v(b4, "dist")
  var b5 = $B.create()
  val () = bput_v(b5, "docs")
  val argv = $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_cons(mk_arg(b4),
    $L.list_vt_cons(mk_arg(b5), $L.list_vt_nil())))))
  (* Removal errors are ignored, as the Rust bats's remove_dir_all *)
  val _ = run_cmd(nul_exec | bv_exec, argv)
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
in
  if is_quiet() then ()
  else prerr! ("cleaned ", removed, " artifacts\n")
end


(* The macros and functions of the ATS2 C runtime that the C patsopt emits
   uses, for the native bootstrap and for the wasm build. The text is
   written from the use sites in the emitted C and from what each name is
   documented to do, with its own parameter names, bodies and order
   (ATS2's headers are GPL-3.0-or-later and not copied: runtime header, bats#283). *)
fn put_runtime_macros (b: !$B.builder_v >> $B.builder_v): void = let
  val () = bput_v(b, "/* Types the emitted C names, alphabetically. */\ntypedef void atsvoid_t0ype;\ntypedef void atstype_void;\ntypedef void *atstype_arrptr;\ntypedef int atstype_bool;\ntypedef void *atstype_boxed;\ntypedef unsigned char atstype_byte;\ntypedef char atstype_char;\n")
  val () = bput_v(b, "typedef void *atstype_cloptr;\ntypedef void *atstype_datconptr;\ntypedef void *atstype_datcontyp;\ntypedef void *atstype_funptr;\ntypedef int atstype_int;\ntypedef long atstype_lint;\ntypedef long long atstype_llint;\ntypedef void *atstype_ptr;\n")
  val () = bput_v(b, "typedef void *atstype_ptrk;\ntypedef void *atstype_ref;\ntypedef signed char atstype_schar;\ntypedef short atstype_sint;\ntypedef __SIZE_TYPE__ atstype_size;\ntypedef __PTRDIFF_TYPE__ atstype_ssize;\ntypedef char *atstype_string;\ntypedef char *atstype_stropt;\n")
  val () = bput_v(b, "typedef char *atstype_strptr;\ntypedef unsigned char atstype_uchar;\ntypedef unsigned int atstype_uint;\ntypedef unsigned long atstype_ulint;\ntypedef unsigned long long atstype_ullint;\ntypedef unsigned short atstype_usint;\n/* A type variable stands for a value of unknown size, which is only ever\n   pointed to: a zero-length array of bytes. */\n")
  val () = bput_v(b, "typedef char atstype_var[0];\n")
  val () = bput_v(b, "/* Where a function starts and how it is bracketed, and the linkage of what is declared. */\n#define ATSfunbody_beg()\n#define ATSfunbody_end()\n#define ATSextern() extern\n#define ATSstatic() static\n#define ATSinline() static __inline__\n#define ATSstruct struct\n#define ATSextcode_beg()\n#define ATSextcode_end()\n")
  val () = bput_v(b, "/* What a function declares before it does anything: its temporaries. */\n#define ATStmpdec(name, ty) ty name\n#define ATStmpdec_void(name)\n#define ATSstatmpdec(name, ty) static ty name\n#define ATSstatmpdec_void(name)\n")
  val () = bput_v(b, "/* How a function ends. */\n#define ATSreturn(result) return (result)\n#define ATSreturn_void(ignored) return\n#define ATSFCreturn(result) return (result)\n#define ATSFCreturn_void(call) ((void)(call)); return\n")
  val () = bput_v(b, "/* Values: literals, conversions and the address of a place. */\n#define ATSPMVint(literal) literal\n#define ATSPMVi0nt(literal) (literal)\n#define ATSPMVintrep(literal) (literal)\n#define ATSPMVchar(literal) (literal)\n#define ATSPMVstring(literal) (literal)\n#define ATSPMVbool_true() atsbool_true\n#define ATSPMVbool_false() atsbool_false\n#define ATSPMVempty()\n#define ATSPMVsizeof(ty) ((atstype_size)sizeof(ty))\n#define ATSPMVptrof(place) (&(place))\n#define ATSPMVptrof_void(place) atsptr_null\n#define ATSPMVrefarg0(value) (value)\n#define ATSPMVrefarg1(pointer) (pointer)\n#define ATSPMVfunlab(label) (label)\n#define ATSPMVextval(sym) (sym)\n#define ATSPMVtyrep(repr) (repr)\n#define ATSPMVcastfn(name, ty, operand) BATS_CAST(ty, operand)\n")
  val () = bput_v(b, "/* Calls. A closure begins with the address of its code. */\n#define ATSfuncall(callee, args) ((callee) args)\n#define ATSextfcall(callee, args) ((callee) args)\n#define ATSextmcall(receiver, method, args) ((receiver)->method) args\n#define ATSfunclo_fun(callee, params, result) BATS_CAST(result (*) params, callee)\n#define ATSfunclo_clo(callee, params, result) BATS_CAST(result (*) params, ((ATStyclo() *)(callee))->cfun)\n#define ATStyclo() struct { void *cfun; }\n")
  val () = bput_v(b, "/* Moves, loads and stores. */\n#define ATSINSmove(dest, value) (dest = (value))\n#define ATSINSmove_nil(dest) (dest = atsptr_null)\n#define ATSINSmove_void(dest, call) call\n#define ATSINSpmove(dest, ty, value) (*(ty *)(dest) = (value))\n#define ATSINSpmove_void(dest, ty, call) call\n#define ATSINSload(dest, place) (dest = (place))\n#define ATSINSstore(place, value) (place = (value))\n#define ATSINSxstore(scratch, left, right) (scratch = (left), left = (right), right = scratch)\n#define ATSINSupdate_ptrinc(ptrvar, elty) (ptrvar = 1 + (elty *)(ptrvar))\n#define ATSINSupdate_ptrdec(ptrvar, elty) (ptrvar = (elty *)(ptrvar) + (-1))\n#define ATSINSargmove_tlcal(param, applied) (param = (applied))\n#define ATSINSmove_tlcal(applied, source) (applied = (source))\n#define ATSderef(place, ty) (((ty *)(place))[0])\n")
  val () = bput_v(b, "/* Conditions and the branches they choose. */\n#define ATSif(test) if (test)\n#define ATSifthen(test) if (test)\n#define ATSifnthen(test) if ((test) == 0)\n#define ATSthen()\n#define ATSelse() else\n#define ATSCKnot(test) (0 == (test))\n#define ATSCKiseqz(operand) (0 == (operand))\n#define ATSCKisneqz(operand) (0 != (operand))\n#define ATSCKptrisnull(operand) (atsptr_null == (void *)(operand))\n#define ATSCKptriscons(operand) (atsptr_null != (void *)(operand))\n")
  val () = bput_v(b, "/* Matching a value against patterns. A constructor without fields is a small integer; one with fields is a pointer to a block whose first word is the tag, and blocks lie at 1024 and above. */\n#define ATScaseof_beg() for (;;) {\n#define ATScaseof_end() break; }\n#define ATSbranch_beg()\n#define ATSbranch_end() break;\n#define ATSCKpat_bool(subject, literal) (literal == (subject))\n#define ATSCKpat_char(subject, literal) (literal == (subject))\n#define ATSCKpat_int(subject, literal) (literal == (subject))\n#define ATSCKpat_float(subject, literal) (literal == (subject))\n#define ATSCKpat_con0(subject, tag) ((void *)(tag) == (void *)(subject))\n#define ATSCKpat_con1(subject, tag) ((void *)1024 <= (void *)(subject) && (tag) == *(int *)(subject))\n#define ATSINSdeadcode_fail() /* unreachable by the types */\n")
  val () = bput_v(b, "/* Loops by tail call, and the labels jumped to. */\n#define ATStailcal_beg() for (;;) {\n#define ATStailcal_end() break; }\n#define ATSINSlab(target) target\n#define ATSINSflab(target) target\n#define ATSINSgoto(target) goto target\n#define ATSINSfgoto(target) goto target\n")
  val () = bput_v(b, "/* Constructor blocks: made, tagged, filled, read and freed. */\n#define ATSINSmove_con0(dest, tag) (dest = (void *)(tag))\n#define ATSINSmove_con1_beg()\n#define ATSINSmove_con1_new(dest, conty) (dest = (void *)ATS_MALLOC(sizeof(conty)))\n#define ATSINSstore_con1_tag(block, tag) (*(int *)(block) = (tag))\n#define ATSINSstore_con1_ofs(block, conty, field, value) ((*(conty *)(block)).field = (value))\n#define ATSINSmove_con1_end()\n#define ATSSELcon(block, conty, field) ((*(conty *)(block)).field)\n#define ATSINSfreecon(block) ((void)ATS_MFREE(block))\n")
  val () = bput_v(b, "/* Flat records, and arrays indexed through a pointer. */\n#define ATSINSmove_fltrec_beg()\n#define ATSINSstore_fltrec_ofs(rec, recty, field, value) ((rec).field = (value))\n#define ATSINSmove_fltrec_end()\n#define ATSSELfltrec(rec, recty, field) ((rec).field)\n#define ATSSELrecsin(rec, recty, field) (rec)\n#define ATSSELarrptrind(base, elty, index) (BATS_CAST(elty *, base) index)\n")
  val () = bput_v(b, "/* Closures are made and freed whole. */\n#define ATSclosurerize_beg(label, envs, params, result)\n#define ATSclosurerize_end()\n#define ATSPMVcfunlab(kind, label, envargs) ((label##__closurerize) envargs)\n#define ATSINScloptr_make(dest, nbytes) (dest = ATS_MALLOC(nbytes))\n#define ATSINScloptr_free(clo) ATS_MFREE(clo)\n")
  val () = bput_v(b, "/* Constants the module uses but does not define. */\n#define ATSdyncst_valdec(name, ty) extern ty name\n#define ATSdyncst_valimp(name, ty) ty name\n#define ATSdyncst_extfun(name, params, result) extern result name params\n#define ATSdyncst_stafun(name, params, result) static result name params\n#define ATSdyncst_mac(name)\n#define ATSdyncst_castfn(name)\n")
  val () = bput_v(b, "/* A module is loaded once: a flag per module, set when its initialiser has run. */\n#define ATSdynload()\n#define ATSdynloadflag_sta(flagvar)\n#define ATSdynloadflag_ext(flagvar) extern int flagvar\n#define ATSdynloadflag_init(flagvar) int flagvar\n#define ATSdynloadflag_minit(flagvar) int flagvar\n#define ATSdynloadset(flagvar) (flagvar = 1)\n#define ATSdynloadfcall(initfn) (initfn)()\n#define ATSassume(sym) void *sym = atsptr_null\n")
  val () = bput_v(b, "/* The program ends in its entry. */\n#define ATSmainats_0_void(errcode) mainats_0_void()\n")
  val () = bput_v(b, "/* Kinds and roles wrap a type; all are transparent but a reference argument and a boxed value, which are pointers. */\n#define atsrefarg0_type(ty) ty\n#define atsrefarg1_type(ty) atstype_ref\n#define atstkind_t0ype(kind) kind\n#define atstkind_type(kind) kind\n#define atstyarr_type(ty) ty\n#define atstybox_type(ty) atstype_boxed\n#define atstyvar_type(name) atstype_var\n")
  val () = bput_v(b, "/* Constants, and a cast spelt once for the macros that cast an operand. */\n#define atsbool_true 1\n#define atsbool_false 0\n#define atsptr_null ((atstype_ptr)0)\n#define the_atsptr_null atsptr_null\n#define BATS_CAST(ty, operand) ((ty)(operand))\n")
  val () = bput_v(b, "extern void mainats_0_void(void);\n/* The prelude's arithmetic, comparison and conversion functions the emitted\n   C calls by name. Each is a typed inline function whose name says its\n   signature (g0 and g1 are the unchecked and the checked flavour of the\n")
  val () = bput_v(b, "   same operation; the C does not tell them apart). */\n#define BATS_FN2(fname, result, operand, expr) \\\n  static inline result fname(operand lhs, operand rhs) { return expr; }\n#define BATS_FN1(fname, result, operand, expr) \\\n  static inline result fname(operand val) { return expr; }\n\nBATS_FN2(atspre_g0int_add_int, atstype_int, atstype_int, lhs + rhs)\nBATS_FN2(atspre_g1int_add_int, atstype_int, atstype_int, lhs + rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_g0int_sub_int, atstype_int, atstype_int, lhs - rhs)\nBATS_FN2(atspre_g1int_sub_int, atstype_int, atstype_int, lhs - rhs)\nBATS_FN2(atspre_g0int_mul_int, atstype_int, atstype_int, lhs * rhs)\nBATS_FN2(atspre_g1int_mul_int, atstype_int, atstype_int, lhs * rhs)\nBATS_FN2(atspre_g0int_div_int, atstype_int, atstype_int, lhs / rhs)\nBATS_FN2(atspre_g1int_div_int, atstype_int, atstype_int, lhs / rhs)\nBATS_FN2(atspre_g0int_mod_int, atstype_int, atstype_int, lhs % rhs)\nBATS_FN2(atspre_g1int_mod_int, atstype_int, atstype_int, lhs % rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_g0int_nmod_int, atstype_int, atstype_int, lhs % rhs)\nBATS_FN2(atspre_g1int_nmod_int, atstype_int, atstype_int, lhs % rhs)\nBATS_FN2(atspre_g1int_min_int, atstype_int, atstype_int, lhs < rhs ? lhs : rhs)\nBATS_FN1(atspre_g0int_neg_int, atstype_int, atstype_int, 0 - val)\nBATS_FN1(atspre_g1int_neg_int, atstype_int, atstype_int, 0 - val)\nBATS_FN2(atspre_g0int_lt_int, atstype_bool, atstype_int, lhs < rhs)\nBATS_FN2(atspre_g1int_lt_int, atstype_bool, atstype_int, lhs < rhs)\nBATS_FN2(atspre_g0int_lte_int, atstype_bool, atstype_int, lhs <= rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_g1int_lte_int, atstype_bool, atstype_int, lhs <= rhs)\nBATS_FN2(atspre_g0int_gt_int, atstype_bool, atstype_int, lhs > rhs)\nBATS_FN2(atspre_g1int_gt_int, atstype_bool, atstype_int, lhs > rhs)\nBATS_FN2(atspre_g0int_gte_int, atstype_bool, atstype_int, lhs >= rhs)\nBATS_FN2(atspre_g1int_gte_int, atstype_bool, atstype_int, lhs >= rhs)\nBATS_FN2(atspre_g0int_eq_int, atstype_bool, atstype_int, lhs == rhs)\nBATS_FN2(atspre_g1int_eq_int, atstype_bool, atstype_int, lhs == rhs)\nBATS_FN2(atspre_g0int_neq_int, atstype_bool, atstype_int, lhs != rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_g1int_neq_int, atstype_bool, atstype_int, lhs != rhs)\nBATS_FN2(atspre_g0int_asl_int, atstype_int, atstype_int, lhs << rhs)\nBATS_FN2(atspre_g0int_asr_int, atstype_int, atstype_int, lhs >> rhs)\nBATS_FN2(atspre_lor_int_int, atstype_int, atstype_int, lhs | rhs)\nBATS_FN2(atspre_land_int_int, atstype_int, atstype_int, lhs & rhs)\nBATS_FN1(atspre_g0int2int_int_int, atstype_int, atstype_int, val)\nBATS_FN1(atspre_g1int2int_int_int, atstype_int, atstype_int, val)\nBATS_FN1(atspre_g1ofg0_int, atstype_int, atstype_int, val)\n")
  val () = bput_v(b, "BATS_FN1(atspre_g0ofg1_int, atstype_int, atstype_int, val)\n\nBATS_FN2(atspre_g0uint_add_uint, atstype_uint, atstype_uint, lhs + rhs)\nBATS_FN2(atspre_g1uint_add_uint, atstype_uint, atstype_uint, lhs + rhs)\nBATS_FN2(atspre_g0uint_sub_uint, atstype_uint, atstype_uint, lhs - rhs)\nBATS_FN2(atspre_g1uint_sub_uint, atstype_uint, atstype_uint, lhs - rhs)\nBATS_FN2(atspre_g0uint_mul_uint, atstype_uint, atstype_uint, lhs * rhs)\nBATS_FN2(atspre_g0uint_div_uint, atstype_uint, atstype_uint, lhs / rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_g0uint_mod_uint, atstype_uint, atstype_uint, lhs % rhs)\nBATS_FN2(atspre_g0uint_lt_uint, atstype_bool, atstype_uint, lhs < rhs)\nBATS_FN2(atspre_g1uint_lt_uint, atstype_bool, atstype_uint, lhs < rhs)\nBATS_FN2(atspre_g0uint_lte_uint, atstype_bool, atstype_uint, lhs <= rhs)\nBATS_FN2(atspre_g1uint_lte_uint, atstype_bool, atstype_uint, lhs <= rhs)\nBATS_FN2(atspre_g0uint_gt_uint, atstype_bool, atstype_uint, lhs > rhs)\nBATS_FN2(atspre_g1uint_gt_uint, atstype_bool, atstype_uint, lhs > rhs)\nBATS_FN2(atspre_g0uint_gte_uint, atstype_bool, atstype_uint, lhs >= rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_g1uint_gte_uint, atstype_bool, atstype_uint, lhs >= rhs)\nBATS_FN2(atspre_g0uint_eq_uint, atstype_bool, atstype_uint, lhs == rhs)\nBATS_FN2(atspre_g1uint_eq_uint, atstype_bool, atstype_uint, lhs == rhs)\nBATS_FN2(atspre_g0uint_neq_uint, atstype_bool, atstype_uint, lhs != rhs)\nBATS_FN2(atspre_g1uint_neq_uint, atstype_bool, atstype_uint, lhs != rhs)\nBATS_FN2(atspre_g0uint_lsl_uint, atstype_uint, atstype_uint, lhs << rhs)\nBATS_FN2(atspre_g0uint_lsr_uint, atstype_uint, atstype_uint, lhs >> rhs)\nBATS_FN2(atspre_g0uint_lor_uint, atstype_uint, atstype_uint, lhs | rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_g0uint_land_uint, atstype_uint, atstype_uint, lhs & rhs)\nBATS_FN2(atspre_g0uint_lxor_uint, atstype_uint, atstype_uint, lhs ^ rhs)\nBATS_FN1(atspre_g0uint_lnot_uint, atstype_uint, atstype_uint, ~val)\nBATS_FN1(atspre_g0int2uint_int_uint, atstype_uint, atstype_int, (atstype_uint)val)\nBATS_FN1(atspre_g1int2uint_int_uint, atstype_uint, atstype_int, (atstype_uint)val)\nBATS_FN1(atspre_g0uint2int_uint_int, atstype_int, atstype_uint, (atstype_int)val)\nBATS_FN1(atspre_g1uint2int_uint_int, atstype_int, atstype_uint, (atstype_int)val)\n\n")
  val () = bput_v(b, "BATS_FN2(atspre_g0uint_add_size, atstype_size, atstype_size, lhs + rhs)\nBATS_FN2(atspre_g0uint_mul_size, atstype_size, atstype_size, lhs * rhs)\nBATS_FN2(atspre_g1uint_gte_size, atstype_bool, atstype_size, lhs >= rhs)\nBATS_FN1(atspre_g0int2uint_int_size, atstype_size, atstype_int, (atstype_size)val)\nBATS_FN1(atspre_g1int2uint_int_size, atstype_size, atstype_int, (atstype_size)val)\nBATS_FN1(atspre_g1uint2int_size_int, atstype_int, atstype_size, (atstype_int)val)\n\nBATS_FN2(atspre_eq_char0_char0, atstype_bool, atstype_char, lhs == rhs)\n")
  val () = bput_v(b, "BATS_FN2(atspre_eq_char1_char1, atstype_bool, atstype_char, lhs == rhs)\nBATS_FN2(atspre_neq_char0_char0, atstype_bool, atstype_char, lhs != rhs)\nBATS_FN2(atspre_neq_char1_char1, atstype_bool, atstype_char, lhs != rhs)\nBATS_FN2(atspre_lt_char0_char0, atstype_bool, atstype_char, lhs < rhs)\nBATS_FN2(atspre_gt_char0_char0, atstype_bool, atstype_char, lhs > rhs)\nBATS_FN1(atspre_char2int0, atstype_int, atstype_char, (atstype_int)val)\nBATS_FN1(atspre_char2int1, atstype_int, atstype_char, (atstype_int)val)\nBATS_FN1(atspre_int2char0, atstype_char, atstype_int, (atstype_char)val)\n")
  val () = bput_v(b, "BATS_FN1(atspre_byte2int0, atstype_int, atstype_byte, (atstype_int)val)\nBATS_FN1(atspre_int2byte0, atstype_byte, atstype_int, (atstype_byte)val)\nBATS_FN2(atspre_eq_bool0_bool0, atstype_bool, atstype_bool, lhs == rhs)\nBATS_FN1(atspre_neg_bool, atstype_bool, atstype_bool, !val)\nBATS_FN1(atspre_neg_bool0, atstype_bool, atstype_bool, !val)\nBATS_FN1(atspre_neg_bool1, atstype_bool, atstype_bool, !val)\n\n/* Pointers. */\n")
  val () = bput_v(b, "static inline atstype_ptr atspre_ptr_null(void) { return atsptr_null; }\nBATS_FN1(atspre_ptr_is_null, atstype_bool, atstype_ptr, atsptr_null == val)\nBATS_FN1(atspre_ptr0_is_null, atstype_bool, atstype_ptr, atsptr_null == val)\nBATS_FN1(atspre_ptr1_is_null, atstype_bool, atstype_ptr, atsptr_null == val)\nBATS_FN1(atspre_ptr_isnot_null, atstype_bool, atstype_ptr, atsptr_null != val)\nBATS_FN1(atspre_ptr0_isnot_null, atstype_bool, atstype_ptr, atsptr_null != val)\nBATS_FN1(atspre_ptr1_isnot_null, atstype_bool, atstype_ptr, atsptr_null != val)\nstatic inline atstype_ptr atspre_add_ptr0_bsz(atstype_ptr base, atstype_size nbytes)\n")
  val () = bput_v(b, "{ return (char *)base + nbytes; }\nstatic inline atstype_ptr atspre_add_ptr1_bsz(atstype_ptr base, atstype_size nbytes)\n{ return (char *)base + nbytes; }\n#undef BATS_FN1\n#undef BATS_FN2\n\n/* Memory: blocks are the C library's (wasm: the runtime's own malloc behind bats_alloc, which traps (wasm unreachable, no import) on a refused one). */\n#define ATS_MALLOC(nbytes) bats_alloc(nbytes)\n")
  val () = bput_v(b, "#define ATS_MFREE(block) free(block)\n#define atspre_cloptr_free(clo) ATS_MFREE(clo)\n#define atspre_ptr_alloc_tsz(nbytes) ATS_MALLOC(nbytes)\n#define atspre_strlen strlen\n")
in end

(* The native bootstrap's runtime header: the same macros, over libc
   (bootstrap/c, bats#283). The generated C is compiled with
   -D_ATS_CCOMP_HEADER_NONE_ -D_ATS_CCOMP_EXCEPTION_NONE_
   -D_ATS_CCOMP_PRELUDE_NONE_ -D_ATS_CCOMP_RUNTIME_NONE_ -include
   _bats_native_runtime.h, as the wasm build is, and the three empty
   files of libats/libc/CATS (the C names them) are in
   _bats_native_stubs. Written into dir (a path NUL-terminated at
   dlen) *)
#pub fn write_native_runtime_h {l:agz}
  (dir: !$A.borrow(byte, l, 4096), dlen: int): int

implement write_native_runtime_h (dir, dlen) = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "/* _bats_native_runtime.h -- the C runtime the emitted C is compiled against, over libc */\n#ifndef BATS_NATIVE_RUNTIME_H\n#define BATS_NATIVE_RUNTIME_H\n#include <stdlib.h>\n#include <string.h>\n#include <stdio.h>\n")
  val () = put_runtime_macros(b)
  val () = bput_v(b, "static inline void *bats_alloc(size_t nbytes) { void *block = malloc(nbytes); if (block == NULL) { fputs(\"bats: out of memory\\n\", stderr); exit(1); } return block; }\nstatic inline void atspre_print_string(const char *text) { fputs(text, stdout); }\nstatic inline void atspre_print_newline(void) { fputc(10, stdout); fflush(stdout); }\nstatic inline void atspre_print_int(int number) { fprintf(stdout, \"%d\", number); }\nstatic inline void atspre_print_char(int code) { fputc(code, stdout); }\nstatic inline void atspre_prerr_string(const char *text) { fputs(text, stderr); }\nstatic inline void atspre_prerr_newline(void) { fputc(10, stderr); fflush(stderr); }\nstatic inline void atspre_prerr_int(int number) { fprintf(stderr, \"%d\", number); }\nstatic inline void atspre_prerr_char(int code) { fputc(code, stderr); }\nstatic inline void atspre_exit_void(int status) { exit(status); }\n#endif\n")
  var pb : $B.builder_v = $B.create()
  val () = copy_to_builder_v(dir, 0, dlen, 4096, pb)
  val () = bput_v(pb, "/_bats_native_runtime.h")
  val () = put_char_v(pb, 0)
  val @(pa, pa_len) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val rc = (case+ write_settled(bv_p, pa_len, write_file_from_builder_m(bv_p, pa_len, b)) of
    | ~Settled() => 0
    | ~Failed() => ~1): int
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  (* the stubs *)
  var mb : $B.builder_v = $B.create()
  val () = copy_to_builder_v(dir, 0, dlen, 4096, mb)
  val () = bput_v(mb, "/_bats_native_stubs/libats/libc/CATS/sys")
  val r0 = run_mkdir(mb)
  fn stub {l2:agz}{sn:nat} (dir: !$A.borrow(byte, l2, 4096), dlen: int, name: string sn): int = let
    var sb : $B.builder_v = $B.create()
    val () = bput_v(sb, "/* stub */\n")
    var sp : $B.builder_v = $B.create()
    val () = copy_to_builder_v(dir, 0, dlen, 4096, sp)
    val () = bput_v(sp, "/_bats_native_stubs/libats/libc/CATS/")
    val () = bput_v(sp, name)
    val () = put_char_v(sp, 0)
    val @(spa, spa_len) = $B.into_arr(sp)
    val @(fz_s, bv_s) = $A.freeze<byte>(spa)
    val rc = (case+ write_settled(bv_s, spa_len, write_file_from_builder_m(bv_s, spa_len, sb)) of
      | ~Settled() => 0
      | ~Failed() => ~1): int
    val () = $A.drop<byte>(fz_s, bv_s)
    val () = $A.free<byte>($A.thaw<byte>(fz_s))
  in rc end
  val r1 = stub(dir, dlen, "stdio.cats")
  val r2 = stub(dir, dlen, "sys/stat.cats")
  val r3 = stub(dir, dlen, "sys/types.cats")
in rc + r0 + r1 + r2 + r3 end

(* For a native pass of a project whose bats.toml says seed = true, the header
   `--to-c` writes and its stubs go to build/.bats_seed, where run_patsopt compiles
   each C against them alone (check_seed_header, runtime-header keyword, bats#624):
   whether the C is checked so. A header that cannot be written fails the build. *)
fn prepare_seed_header (build_target: target): bool =
  case+ build_target of
  | Wasm() => false
  | Native() =>
    (* the seed's C has no $UNITTEST blocks, whose closures the header does not declare *)
    if is_test_mode() then false
    else if ~read_seed_flag() then false
    else let
      var mb : $B.builder_v = $B.create()
      val () = bput_v(mb, "build/.bats_seed")
      val made = run_mkdir(mb)
      val dir = str_to_arr4096("build/.bats_seed")
      val @(fz_d, bv_d) = $A.freeze<byte>(dir)
      val wrote = (if made = 0 then write_native_runtime_h(bv_d, 16) else made): int
      val () = $A.drop<byte>(fz_d, bv_d)
      val () = $A.free<byte>($A.thaw<byte>(fz_d))
    in
      if wrote = 0 then true
      else let
        val () = set_build_err()
        val () = prerr! ("error: the runtime header could not be written to build/.bats_seed, so the C cannot be checked against it\n")
      in false end
    end

(* Write WASM freestanding runtime header *)
#pub fn write_wasm_runtime_h(): int

implement write_wasm_runtime_h() = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "/* runtime.h -- Freestanding WASM runtime for ATS2 */\n#ifndef BATS_WASM_RUNTIME_H\n#define BATS_WASM_RUNTIME_H\n")
  val () = put_runtime_macros(b)
  val () = bput_v(b, "void *malloc(int size);\nvoid free(void *ptr);\nvoid *memset(void *s, int c, unsigned int n);\nvoid *memcpy(void *dst, const void *src, unsigned int n);\nvoid *memmove(void *dst, const void *src, unsigned int n);\nint memcmp(const void *a, const void *b, unsigned int n);\nstatic inline unsigned int strlen(const char *s) { unsigned int n = 0; while (s[n]) n++; return n; }\n")
  val () = bput_v(b, "static inline void *calloc(int n, int sz) { return malloc(n * sz); }\n")
  (* print and exit_void, from the host: bats test's wasm runner prints
     its PASS and FAIL lines and exits with them *)
  val () = bput_v(b, "__attribute__((import_module(\"env\"), import_name(\"bats_host_print\"))) extern void bats_host_print(const char *s, int n);\n")
  val () = bput_v(b, "__attribute__((import_module(\"env\"), import_name(\"bats_host_exit\"))) extern void bats_host_exit(int code);\n")
  val () = bput_v(b, "#define atspre_print_string(s) bats_host_print((s), (int)strlen(s))\n#define atspre_print_newline() bats_host_print(\"\\n\", 1)\n#define atspre_exit_void(c) bats_host_exit(c)\n")
  (* a refused allocation traps and never answers 0; no message, so no new env import for a host (bats#816, keyword: native-malloc) *)
  val () = bput_v(b, "static inline void *bats_alloc(int nbytes) { void *block = malloc(nbytes); if (block == 0) __builtin_trap(); return block; }\n")
  val () = bput_v(b, "static inline void atspre_print_int(int x) { char d[12]; int i = 12; int neg = x < 0; unsigned int u = neg ? 0u - (unsigned int)x : (unsigned int)x; do { d[--i] = (char)(48 + u % 10u); u /= 10u; } while (u); if (neg) d[--i] = 45; bats_host_print(d + i, 12 - i); }\n")
  val () = bput_v(b, "#endif\n")
  val @(p, p_len) = str_into_arr("build/_bats_wasm_runtime.h")
  val @(fz_p, bv_p) = $A.freeze<byte>(p)
  val rc = (case+ write_settled(bv_p, p_len, write_file_from_builder_m(bv_p, p_len, b)) of
    | ~Settled() => 0
    | ~Failed() => ~1): int
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in rc end

#pub fn write_wasm_runtime_c(): int

implement write_wasm_runtime_c() = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "/* runtime.c -- Freestanding WASM: free-list allocator */\nextern unsigned char __heap_base;\nstatic unsigned char *heap_ptr = &__heap_base;\n")
  val () = bput_v(b, "#define WARD_HEADER 8\n#define WARD_NBUCKET 9\nstatic const unsigned int ward_bsz[WARD_NBUCKET] = {32,128,512,4096,8192,16384,65536,262144,1048576};\n")
  val () = bput_v(b, "static void *ward_fl[WARD_NBUCKET] = {0,0,0,0,0,0,0,0,0};\nstatic void *ward_fl_over = 0;\n")
  val () = bput_v(b, "void *memset(void *s,int c,unsigned int n){unsigned char *p=(unsigned char*)s;unsigned char byte=(unsigned char)c;while(n--)*p++=byte;return s;}\n")
  val () = bput_v(b, "void *memcpy(void *dst,const void *src,unsigned int n){unsigned char *d=(unsigned char*)dst;const unsigned char *s=(const unsigned char*)src;while(n--)*d++=*s++;return dst;}\n")
  (* clang lowers some copies to memmove (an overlap it cannot rule out)
     and some comparisons to memcmp, on its own: -nostdlib gives neither,
     so without these a large record copy left env.memmove to import and
     the module failed to load (#220). no_builtin keeps clang from
     turning their own loops back into calls to themselves *)
  val () = bput_v(b, "__attribute__((no_builtin)) void *memmove(void *dst,const void *src,unsigned int n){unsigned char *d=(unsigned char*)dst;const unsigned char *s=(const unsigned char*)src;if(d<=s){while(n--)*d++=*s++;}else{d+=n;s+=n;while(n--)*--d=*--s;}return dst;}\n")
  val () = bput_v(b, "__attribute__((no_builtin)) int memcmp(const void *a,const void *b,unsigned int n){const unsigned char *p=(const unsigned char*)a;const unsigned char *q=(const unsigned char*)b;while(n--){if(*p!=*q)return (int)*p-(int)*q;p++;q++;}return 0;}\n")
  val () = bput_v(b, "static inline unsigned int ward_hdr_read(void *p){return *(unsigned int*)((char*)p-WARD_HEADER);}\n")
  val () = bput_v(b, "static inline int ward_bucket(unsigned int n){if(n<=32)return 0;if(n<=128)return 1;if(n<=512)return 2;if(n<=4096)return 3;\n")
  val () = bput_v(b, "if(n<=8192)return 4;if(n<=16384)return 5;if(n<=65536)return 6;if(n<=262144)return 7;if(n<=1048576)return 8;return -1;}\n")
  val () = bput_v(b, "static void *ward_bump(unsigned int usable){unsigned long a=(unsigned long)heap_ptr;a=(a+7u)&~7u;unsigned long end=a+WARD_HEADER+usable;\n")
  val () = bput_v(b, "unsigned long limit=(unsigned long)__builtin_wasm_memory_size(0)*65536UL;if(end>limit){unsigned long pages=(end-limit+65535UL)/65536UL;\n")
  val () = bput_v(b, "if(__builtin_wasm_memory_grow(0,pages)==(unsigned long)(-1))return(void*)0;}*(unsigned int*)a=usable;void *p=(void*)(a+WARD_HEADER);heap_ptr=(unsigned char*)end;return p;}\n")
  (* what malloc answers, zeroed; memory that cannot grow is NULL, and nothing is written (#814) *)
  val () = bput_v(b, "static inline void *ward_zeroed(void *p,unsigned int n){return p?memset(p,0,n):p;}\n")
  val () = bput_v(b, "void *malloc(int size){if(size<=0)size=1;unsigned int n=(unsigned int)size;int b=ward_bucket(n);if(b>=0){unsigned int bsz=ward_bsz[b];void *p;\n")
  val () = bput_v(b, "if(ward_fl[b]){p=ward_fl[b];ward_fl[b]=*(void**)p;}else{p=ward_bump(bsz);}return ward_zeroed(p,bsz);}\n")
  val () = bput_v(b, "void **prev=&ward_fl_over;void *cur=ward_fl_over;while(cur){unsigned int bsz=ward_hdr_read(cur);if(bsz>=n&&bsz<=2*n){*prev=*(void**)cur;return ward_zeroed(cur,bsz);}\n")
  val () = bput_v(b, "prev=(void**)cur;cur=*(void**)cur;}return ward_zeroed(ward_bump(n),n);}\n")
  val () = bput_v(b, "void free(void *ptr){if(!ptr)return;unsigned int sz=ward_hdr_read(ptr);int b=ward_bucket(sz);if(b>=0&&ward_bsz[b]==sz){*(void**)ptr=ward_fl[b];ward_fl[b]=ptr;}\n")
  val () = bput_v(b, "else{*(void**)ptr=ward_fl_over;ward_fl_over=ptr;}}\n")
  val @(p, p_len) = str_into_arr("build/_bats_wasm_runtime.c")
  val @(fz_p, bv_p) = $A.freeze<byte>(p)
  val rc = (case+ write_settled(bv_p, p_len, write_file_from_builder_m(bv_p, p_len, b)) of
    | ~Settled() => 0
    | ~Failed() => ~1): int
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in rc end

#pub fn write_wasm_stubs(): int

implement write_wasm_stubs() = let
  var mb : $B.builder_v = $B.create()
  val () = bput_v(mb, "build/_bats_wasm_stubs/libats/libc/CATS/sys")
  val r0 = run_mkdir(mb)
  val stub = "/* stub */\n"
  fn write_stub {sn:nat | sn < $B.BUILDER_CAP} (path: string sn): int = let
    var sb : $B.builder_v = $B.create()
    val () = bput_v(sb, stub)
    val @(pp, pp_len) = str_into_arr(path)
    val @(fz_pp, bv_pp) = $A.freeze<byte>(pp)
    val rc = (case+ write_settled(bv_pp, pp_len, write_file_from_builder_m(bv_pp, pp_len, sb)) of
      | ~Settled() => 0
      | ~Failed() => ~1): int
    val () = $A.drop<byte>(fz_pp, bv_pp)
    val () = $A.free<byte>($A.thaw<byte>(fz_pp))
  in rc end
  val r1 = write_stub("build/_bats_wasm_stubs/libats/libc/CATS/stdio.cats")
  val r2 = write_stub("build/_bats_wasm_stubs/libats/libc/CATS/sys/stat.cats")
  val r3 = write_stub("build/_bats_wasm_stubs/libats/libc/CATS/sys/types.cats")
in r0 + r1 + r2 + r3 end

(* build/_bats_native_runtime.c, which do_build wrote, to its object *)
fn compile_native_runtime(): int = let
  val (nul_nrt_exec | nrt_exec) = $P.path_of_string_proved("clang")
  val @(fz_nrt_exec, bv_nrt_exec) = $A.barr_freeze(nrt_exec)
  var na1 = $B.create() val () = bput_v(na1, "clang")
  var na2 = $B.create() val () = bput_v(na2, "-c")
  var na3 = $B.create() val () = bput_v(na3, "-o")
  var na4 = $B.create() val () = bput_v(na4, "build/_bats_native_runtime.o")
  var na5 = $B.create() val () = bput_v(na5, "build/_bats_native_runtime.c")
  val nrt_argv = $L.list_vt_cons(mk_arg(na1), $L.list_vt_cons(mk_arg(na2),
    $L.list_vt_cons(mk_arg(na3), $L.list_vt_cons(mk_arg(na4),
    $L.list_vt_cons(mk_arg(na5), $L.list_vt_nil())))))
  val nrt_r = run_cmd(nul_nrt_exec | bv_nrt_exec, nrt_argv)
  val () = $A.cborrow_drop(fz_nrt_exec, bv_nrt_exec)
  val () = $A.barr_free($A.barr_thaw(fz_nrt_exec))
in nrt_r end

fn compile_wasm_runtime(): int = let
  val (nul_exec | exec) = $P.path_of_string_proved("clang")
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  var wa1 = $B.create() val () = bput_v(wa1, "clang")
  var wa2 = $B.create() val () = bput_v(wa2, "--target=wasm32")
  var wa3 = $B.create() val () = bput_v(wa3, "-O2")
  var wa4 = $B.create() val () = bput_v(wa4, "-nostdlib")
  var wa5 = $B.create() val () = bput_v(wa5, "-ffreestanding")
  var wa6 = $B.create() val () = bput_v(wa6, "-fvisibility=default")
  var wa7 = $B.create() val () = bput_v(wa7, "-D_ATS_CCOMP_HEADER_NONE_")
  var wa8 = $B.create() val () = bput_v(wa8, "-D_ATS_CCOMP_EXCEPTION_NONE_")
  var wa9 = $B.create() val () = bput_v(wa9, "-D_ATS_CCOMP_PRELUDE_NONE_")
  var wa10 = $B.create() val () = bput_v(wa10, "-D_ATS_CCOMP_RUNTIME_NONE_")
  var wa11 = $B.create() val () = bput_v(wa11, "-include")
  var wa12 = $B.create() val () = bput_v(wa12, "build/_bats_wasm_runtime.h")
  var wa13 = $B.create() val () = bput_v(wa13, "-I")
  var wa14 = $B.create() val () = bput_v(wa14, "build/_bats_wasm_stubs")
  var wa15 = $B.create() val () = bput_v(wa15, "-c")
  var wa16 = $B.create() val () = bput_v(wa16, "-o")
  var wa17 = $B.create() val () = bput_v(wa17, "build/_bats_wasm_runtime.wasm.o")
  var wa18 = $B.create() val () = bput_v(wa18, "build/_bats_wasm_runtime.c")
  val argv = $L.list_vt_cons(mk_arg(wa1), $L.list_vt_cons(mk_arg(wa2),
    $L.list_vt_cons(mk_arg(wa3), $L.list_vt_cons(mk_arg(wa4),
    $L.list_vt_cons(mk_arg(wa5), $L.list_vt_cons(mk_arg(wa6),
    $L.list_vt_cons(mk_arg(wa7), $L.list_vt_cons(mk_arg(wa8),
    $L.list_vt_cons(mk_arg(wa9), $L.list_vt_cons(mk_arg(wa10),
    $L.list_vt_cons(mk_arg(wa11), $L.list_vt_cons(mk_arg(wa12),
    $L.list_vt_cons(mk_arg(wa13), $L.list_vt_cons(mk_arg(wa14),
    $L.list_vt_cons(mk_arg(wa15), $L.list_vt_cons(mk_arg(wa16),
    $L.list_vt_cons(mk_arg(wa17), $L.list_vt_cons(mk_arg(wa18),
    $L.list_vt_nil()))))))))))))))))))
  val rc = run_cmd(nul_exec | bv_exec, argv)
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
in rc end

fn wasm_cc_file {lph:agz}{l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   path: !$A.borrow(byte, l, n), path_len: int m): int = let
  (* path is like "build/.../_dats.c", replace .c with .wasm.o for output *)
  var ob : $B.builder_v = $B.create()
  val pl = path_len - 1
  val () = copy_to_builder_v(path, 0, pl - 1, path_len, ob)
  val () = bput_v(ob, "wasm.o")
  val () = put_char_v(ob, 0)
  (* fresh by content like every object (bats#254): the key of its C *)
  var wfo : $B.builder_v = $B.create()
  val () = copy_to_builder_v(path, 0, pl - 1, path_len, wfo)
  val () = bput_v(wfo, "wasm.o")
  val () = put_char_v(wfo, 0)
  var wfi : $B.builder_v = $B.create()
  val () = copy_to_builder_v(path, 0, pl, path_len, wfi)
  val () = put_char_v(wfi, 0)
  val wasm_fresh = wasm_object_fresh(ph, phlen, wfo, wfi)
  val @(oa, ol) = $B.into_arr(ob)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  (* build-jobs: a job in flight of this object ends before its key and its .i are touched *)
  val () = (if wasm_fresh then () else cc_pool_wait(bv_o, ol))
  val () = (if wasm_fresh then () else key_drop(bv_o, ol))
  (* the text the object is made from, before cc reads the headers (preprocess keyword) *)
  val _ = (if wasm_fresh then 0 else preprocess_wasm(ph, phlen, path, path_len, bv_o, ol)): int
  val rc = (if wasm_fresh then 0 else run_wasm_cc(path, path_len, bv_o, ol)): int
  (* build-jobs: the key is written when the queued compile ends well (cc_job_end) *)
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
in rc end

(* ============================================================
   The dependency closure's dynloads, objects and wasm objects
   ============================================================ *)

(* What a dependency's extra files are wanted as: its .dats as dynloads,
   its _dats.o as link objects, or its _dats.c compiled to wasm objects *)
datatype wanted = Dynloads | LinkObjects | WasmObjects

(* What a dependency's source directory entry is: its lib, an extra file
   of the suffix sought, or anything else *)
datatype extra = LibFile | ExtraFile | Unrelated

fn extra_kind {l:agz}{k:nat | k <= 1024} (e: !$A.arr(byte, l, 1024), el: int k, want: wanted): extra =
  case+ want of
  | Dynloads() =>
    (if ~has_dats_ext(e, el, 1024) then Unrelated() else if is_lib_dats(e, el, 1024) then LibFile() else ExtraFile())
  | LinkObjects() =>
    (if ~has_dats_o_ext(e, el, 1024) then Unrelated() else if has_lib_dats_o_sfx(e, el, 1024) then LibFile() else ExtraFile())
  | WasmObjects() =>
    (if ~has_dats_c_ext(e, el, 1024) then Unrelated() else if has_lib_dats_c_sfx(e, el, 1024) then LibFile() else ExtraFile())

(* For each extra file of dependency d's build/bats_modules/<d>/src, as
   want says (the .dats as dynloads to eb, the _dats.o as link objects
   to eb, the _dats.c compiled to wasm objects whose paths go to eb):
   the count of wasm objects added to c *)
fun dep_extras {n,i:nat | i <= n}{lph:agz} .<n - i>.
  (es: !$F.entries(n), i: int i, n: int n, d: !dep, want: wanted,
   eb: !$B.builder_v >> $B.builder_v, c: int,
   ph: !$A.borrow(byte, lph, 12288), phlen: int): int =
  if i >= n then c
  else let
    val e = $A.alloc<byte>(1024)
    val el = $F.entries_name(es, i, e, 1024)
    val kind = extra_kind(e, el, want)
    val @(fz_e, bv_e) = $A.freeze<byte>(e)
    val is_extra = (case+ kind of ExtraFile() => true | _ => false): bool
    val c2 = (if ~is_extra then c
      else (case+ want of
      | Dynloads() => let
        val () = bput_v(eb, "dynload \"./bats_modules/")
        val () = put_dep(eb, d)
        val () = bput_v(eb, "/src/")
        val () = copy_to_builder_v(bv_e, 0, el, 1024, eb)
        val () = bput_v(eb, "\"\n")
      in c end
      | LinkObjects() => let
        val () = bput_v(eb, " build/bats_modules/")
        val () = put_dep(eb, d)
        val () = bput_v(eb, "/src/")
        val () = copy_to_builder_v(bv_e, 0, el, 1024, eb)
      in c end
      | WasmObjects() => let
        var wp : $B.builder_v = $B.create()
        val () = bput_v(wp, "build/bats_modules/")
        val () = put_dep(wp, d)
        val () = bput_v(wp, "/src/")
        val () = copy_to_builder_v(bv_e, 0, el, 1024, wp)
        val () = put_char_v(wp, 0)
        val @(wpa, wp_len) = $B.into_arr(wp)
        val @(fz_wp, bv_wp) = $A.freeze<byte>(wpa)
        val rc = wasm_cc_file(ph, phlen, bv_wp, wp_len)
        val c3 = (if rc = 0 then let
          val () = copy_to_builder_v(bv_wp, 0, wp_len - 2, wp_len, eb)
          val () = bput_v(eb, "wasm.o")
          val () = put_char_v(eb, 0)
        in c + 1 end else c): int
        val () = $A.drop<byte>(fz_wp, bv_wp)
        val () = $A.free<byte>($A.thaw<byte>(fz_wp))
      in c3 end)): int
    val () = $A.drop<byte>(fz_e, bv_e)
    val () = $A.free<byte>($A.thaw<byte>(fz_e))
  in dep_extras(es, i + 1, n, d, want, eb, c2, ph, phlen) end

(* ============================================================
   The wasm exports: a callback JS calls on the instance is declared
   #pub fun ... = "ext#<name>" in the package that holds it, and is
   exported from the linked module by that name. The names are read
   from the .sats of every module linked (each dependency's, the
   project's src/ and its binary), not kept in a list here (#222)
   ============================================================ *)

(* Whether an entry's name ends in .sats *)
fn has_sats_ext {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool = let
  var c = @[char][5]('.', 's', 'a', 't', 's')
in ent_has_suffix(ent, len, max, c, 5) end

(* Whether b[i, i + 5) is "ext# after a quote: the bytes 34 101 120 116
   35 *)
fn at_ext_mark {l:agz}{n:pos}{i:nat | i + 5 <= n} (b: !$A.borrow(byte, l, n), i: int i): bool = let
  fn at {l:agz}{n:pos}{j:nat | j < n} (b: !$A.borrow(byte, l, n), j: int j): int =
    byte2int0($A.read<byte>(b, j))
in at(b, i) = 34 && at(b, i + 1) = 101 && at(b, i + 2) = 120 && at(b, i + 3) = 116 && at(b, i + 4) = 35 end

(* Whether a byte may be in a C name: a letter, a digit or _ *)
fn is_name_byte (c: int): bool =
  (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c = 95

(* Where the name that starts at b[i] ends, before the first byte that
   cannot be in one, at most k *)
fun name_end {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i): [e:nat | i <= e; e <= k] int e =
  if i >= k then k
  else if is_name_byte(byte2int0($A.read<byte>(b, i))) then name_end(b, k, i + 1)
  else i

(* Each "ext#<name>" in b[i, k): --export=<name> and a NUL appended to
   lb; c plus how many *)
fun put_ext_names {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, size: int n, lb: !$B.builder_v >> $B.builder_v, c: int): int =
  if i + 5 > k then c
  else if at_ext_mark(b, i) then let
    val stop = name_end(b, k, i + 5)
  in
    if stop <= i + 5 then put_ext_names(b, k, i + 1, size, lb, c)
    else if stop >= k then put_ext_names(b, k, i + 1, size, lb, c)
    else if byte2int0($A.read<byte>(b, stop)) <> 34 then put_ext_names(b, k, i + 1, size, lb, c)
    else let
      val () = bput_v(lb, "--export=")
      val () = copy_to_builder_v(b, i + 5, stop, size, lb)
      val () = put_char_v(lb, 0)
    in put_ext_names(b, k, stop, size, lb, c + 1) end
  end
  else put_ext_names(b, k, i + 1, size, lb, c)

(* The ext# names of the .sats at the NUL-terminated path, as
   put_ext_names *)
fn put_file_exports {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}
  (path: !$A.borrow(byte, lp, np), pm: int pm, lb: !$B.builder_v >> $B.builder_v, c: int): int =
  case+ read_whole_m(path, pm) of
  | ~whole_err(_) => c
  | ~whole_ok(ar, piece, m, nbytes) => let
      val @(fz_s, bv_s) = $A.freeze<byte>(piece)
      val c2 = put_ext_names(bv_s, nbytes, 0, m, lb, c)
      val () = $A.drop<byte>(fz_s, bv_s)
      val () = whole_free(ar, $A.thaw<byte>(fz_s))
    in c2 end

(* The ext# names of entry e[0, el) of dir, when it is a .sats; e's
   buffer is freed *)
fn entry_exports {le,ld:agz}{k:nat | k <= 1024}{nd:pos}{dm:nat | dm <= nd}
  (e: $A.arr(byte, le, 1024), el: int k, dir: !$A.borrow(byte, ld, nd), dm: int dm, dir_len: int,
   lb: !$B.builder_v >> $B.builder_v, c: int): int =
  if ~has_sats_ext(e, el, 1024) then let val () = $A.free<byte>(e) in c end
  else let
    val @(fz_e, bv_e) = $A.freeze<byte>(e)
    var pb : $B.builder_v = $B.create()
    val () = copy_to_builder_v(dir, 0, dir_len, dm, pb)
    val () = bput_v(pb, "/")
    val () = copy_to_builder_v(bv_e, 0, el, 1024, pb)
    val () = $A.drop<byte>(fz_e, bv_e)
    val () = $A.free<byte>($A.thaw<byte>(fz_e))
    val () = put_char_v(pb, 0)
    val @(pa, pal) = $B.into_arr(pb)
    val @(fz_p, bv_p) = $A.freeze<byte>(pa)
    val c2 = put_file_exports(bv_p, pal, lb, c)
    val () = $A.drop<byte>(fz_p, bv_p)
    val () = $A.free<byte>($A.thaw<byte>(fz_p))
  in c2 end

(* The ext# names of the .sats among es[i, n), each in dir *)
fun dir_exports_each {ld:agz}{nd:pos}{dm:nat | dm <= nd}{n,i:nat | i <= n} .<n - i>.
  (es: !$F.entries(n), i: int i, n: int n, dir: !$A.borrow(byte, ld, nd), dm: int dm, dir_len: int,
   lb: !$B.builder_v >> $B.builder_v, c: int): int =
  if i >= n then c
  else let
    val e = $A.alloc<byte>(1024)
    val el = $F.entries_name(es, i, e, 1024)
    val c2 = entry_exports(e, el, dir, dm, dir_len, lb, c)
  in dir_exports_each(es, i + 1, n, dir, dm, dir_len, lb, c2) end

(* The ext# names of every .sats in the directory dir (NUL-terminated,
   with no trailing slash, dir_len bytes), as put_ext_names *)
fn put_dir_exports {ld:agz}{nd:pos}{dm:nat | dm <= nd; dm <= 524288}
  (dir: !$A.borrow(byte, ld, nd), dm: int dm, dir_len: int, lb: !$B.builder_v >> $B.builder_v, c: int): int =
  case+ dir_read_m(dir, dm) of
  | ~$R.ok(es) => let
      val c2 = dir_exports_each(es, 0, $F.entries_count(es), dir, dm, dir_len, lb, c)
      val () = $F.entries_free(es)
    in c2 end
  | ~$R.err(_) => c

(* The ext# names of the dependencies xs, as put_ext_names *)
fun put_dep_exports {k:nat} .<k>. (xs: !deps(k), lb: !$B.builder_v >> $B.builder_v, c: int): int =
  case+ xs of
  | deps_nil() => c
  | deps_cons(d, tl) => let
      var pb : $B.builder_v = $B.create()
      val () = bput_v(pb, "build/bats_modules/")
      val () = put_dep(pb, d)
      val () = bput_v(pb, "/src")
      val () = put_char_v(pb, 0)
      val @(pa, plen) = $B.into_arr(pb)
      val @(fz_p, bv_p) = $A.freeze<byte>(pa)
      val c2 = put_dir_exports(bv_p, plen, plen - 1, lb, c)
      val () = $A.drop<byte>(fz_p, bv_p)
      val () = $A.free<byte>($A.thaw<byte>(fz_p))
    in put_dep_exports(tl, lb, c2) end

(* The extra files of d (as dep_extras) *)
fn dep_dir_extras {lph:agz}(d: !dep, want: wanted, eb: !$B.builder_v >> $B.builder_v, c: int,
  ph: !$A.borrow(byte, lph, 12288), phlen: int): int = let
  var pb : $B.builder_v = $B.create()
  val () = bput_v(pb, "build/bats_modules/")
  val () = put_dep(pb, d)
  val () = bput_v(pb, "/src")
  val () = put_char_v(pb, 0)
  val @(pa, pa_len) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val dr = dir_read_m(bv_p, pa_len)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in
  case+ dr of
  | ~$R.ok(es) => let
      val c2 = dep_extras(es, 0, $F.entries_count(es), d, want, eb, c, ph, phlen)
      val () = $F.entries_free(es)
    in c2 end
  | ~$R.err(_) => c
end

(* The dynloads of the dependencies xs and of their extra modules *)
fun put_dep_dynloads {k:nat}{lph:agz} .<k>. (xs: !deps(k), eb: !$B.builder_v >> $B.builder_v,
  ph: !$A.borrow(byte, lph, 12288), phlen: int): void =
  case+ xs of
  | deps_nil() => ()
  | deps_cons(d, tl) => let
      val () = bput_v(eb, "dynload \"./bats_modules/")
      val () = put_dep(eb, d)
      val () = bput_v(eb, "/src/lib.dats\"\n")
      val _ = dep_dir_extras(d, Dynloads(), eb, 0, ph, phlen)
    in put_dep_dynloads(tl, eb, ph, phlen) end

(* The link objects of the dependencies xs and of their extra modules *)
fun put_dep_objects {k:nat}{lph:agz} .<k>. (xs: !deps(k), lb: !$B.builder_v >> $B.builder_v,
  ph: !$A.borrow(byte, lph, 12288), phlen: int): void =
  case+ xs of
  | deps_nil() => ()
  | deps_cons(d, tl) => let
      val () = bput_v(lb, " build/bats_modules/")
      val () = put_dep(lb, d)
      val () = bput_v(lb, "/src/lib_dats.o")
      val _ = dep_dir_extras(d, LinkObjects(), lb, 0, ph, phlen)
    in put_dep_objects(tl, lb, ph, phlen) end

(* The dependencies xs compiled to wasm objects, their NUL-terminated
   paths appended to lb; cnt plus how many *)
fun put_dep_wasm_objects {k:nat}{lph:agz} .<k>.
  (xs: !deps(k), lb: !$B.builder_v >> $B.builder_v, cnt: int,
  ph: !$A.borrow(byte, lph, 12288), phlen: int): int =
  case+ xs of
  | deps_nil() => cnt
  | deps_cons(d, tl) => let
      var wdc : $B.builder_v = $B.create()
      val () = bput_v(wdc, "build/bats_modules/")
      val () = put_dep(wdc, d)
      val () = bput_v(wdc, "/src/lib_dats.c")
      val () = put_char_v(wdc, 0)
      val @(wdca, wdc_len) = $B.into_arr(wdc)
      val @(fz_wdc, bv_wdc) = $A.freeze<byte>(wdca)
      val rc = wasm_cc_file(ph, phlen, bv_wdc, wdc_len)
      val () = $A.drop<byte>(fz_wdc, bv_wdc)
      val () = $A.free<byte>($A.thaw<byte>(fz_wdc))
      val cnt2 = (if rc = 0 then let
          val () = bput_v(lb, "build/bats_modules/")
          val () = put_dep(lb, d)
          val () = bput_v(lb, "/src/lib_dats.wasm.o")
          val () = put_char_v(lb, 0)
        in cnt + 1 end else cnt): int
      val cnt3 = dep_dir_extras(d, WasmObjects(), lb, cnt2, ph, phlen)
    in put_dep_wasm_objects(tl, lb, cnt3, ph, phlen) end

(* The target of the binary entry at path: wasm when a #target line
   names wasm (Rust: lex_target), else native *)
#pub fn check_wasm_binary {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (path: !$A.borrow(byte, l, n), m: int m): target

(* Whether xs hold a #target line naming wasm (#target wasm, or #target
   wasm binary), as Rust's lex_target reads it *)
fun has_wasm_target {ns:int}{k:nat} .<k>. (xs: !spans(ns, k)): bool =
  case+ xs of
  | spans_nil() => false
  | spans_cons(sp, tl) => let
      val w = (case+ sp of | STarget(_, _, NativeLine()) => false | STarget(_, _, _) => true | _ => false): bool
    in if w then true else has_wasm_target(tl) end

(* The target of each binary source seen in this run, by the sha256 of its bytes, so that a pass does not lex it again (bats#368) *)
datavtype target_memo(int) =
  | target_memo_nil(0) of ()
  | {l:agz}{n:pos}{m:nat | m <= n}{k:nat}
    target_memo_cons(k + 1) of ($A.arr(byte, l, n), int m, bool, target_memo(k))

vtypedef target_memo_v = [k:nat] target_memo(k)

val g_target_memo = ref<target_memo_v>(target_memo_nil())

(* Whether the digest b[0, kb) is a[0, ka) *)
fun same_digest {la,lb:agz}{na,nb:pos}{ka:nat | ka <= na}{kb:nat | kb <= nb}{i:nat | i <= ka} .<ka - i>.
  (a: !$A.arr(byte, la, na), ka: int ka, b: !$A.arr(byte, lb, nb), kb: int kb, i: int i): bool =
  if i >= ka then ka = kb
  else if i >= kb then false
  else if byte2int0($A.get<byte>(a, i)) = byte2int0($A.get<byte>(b, i)) then same_digest(a, ka, b, kb, i + 1)
  else false

(* 1: native, 2: wasm, 0: not seen *)
fun memo_find {k:nat}{lb:agz}{nb:pos}{kb:nat | kb <= nb} .<k>.
  (memo: !target_memo(k), digest: !$A.arr(byte, lb, nb), kb: int kb): int =
  case+ memo of
  | target_memo_nil() => 0
  | @target_memo_cons(stored, stored_len, wasm, rest) => let
      val seen = same_digest(stored, stored_len, digest, kb, 0)
      val found = (if seen then (if wasm then 2 else 1) else memo_find(rest, digest, kb)): int
      prval () = fold@(memo)
    in found end

fun memo_free {k:nat} .<k>. (memo: target_memo(k)): void =
  case+ memo of
  | ~target_memo_nil() => ()
  | ~target_memo_cons(stored, _, _, rest) => let
      val () = $A.free<byte>(stored)
    in memo_free(rest) end

(* The memo taken out of its place (nothing is in it until it is put back) *)
fn memo_take (): target_memo_v = let
  var taken : target_memo_v = target_memo_nil()
  val () = ref_exch_elt<target_memo_v>(g_target_memo, taken)
in taken end

fn memo_put (memo: target_memo_v): void = let
  var back : target_memo_v = memo
  val () = ref_exch_elt<target_memo_v>(g_target_memo, back)
in memo_free(back) end

implement check_wasm_binary(path, pm) = let
  var digest : $B.builder_v = $B.create()
  val hashed = put_file_sha256_m(path, pm, digest)
  val @(dg_arr, dg_len) = $B.into_arr(digest)
  val memo = memo_take()
  val seen = memo_find(memo, dg_arr, dg_len)
in
  if seen > 0 then let
    val () = memo_put(memo)
    val () = $A.free<byte>(dg_arr)
  in (if seen = 2 then Wasm() else Native()): target end
  else (case+ read_whole_m(path, pm) of
    | ~whole_err(_) => let
        val () = memo_put(memo)
        val () = $A.free<byte>(dg_arr)
      in Native() end
    | ~whole_ok(ar, piece, m, n) => let
        val @(fz_s, bv_s) = $A.freeze<byte>(piece)
        val xs = lex_spans(bv_s, n, m)
        val w = has_wasm_target(xs)
        val () = spans_free(xs)
        val () = $A.drop<byte>(fz_s, bv_s)
        val () = whole_free(ar, $A.thaw<byte>(fz_s))
        val () = (if hashed then memo_put(target_memo_cons(dg_arr, dg_len, w, memo))
          else let
            val () = memo_put(memo)
          in $A.free<byte>(dg_arr) end)
      in (if w then Wasm() else Native()): target end)
end

(* The cache of the target and mode mark: build/ holds one target and
   mode's (the digit in build/.bats_target), and each other one is kept
   aside in build/.stash/<digit>, not wiped. When build/ holds another
   mark's, it goes aside and this mark's comes back, if there is one; its
   files keep their mtimes, so it is as fresh as when it was put aside.
   check builds native and then wasm, so without this each pass found the
   other's cache, made every .dats again and patsopt ran on every module
   twice, every time. Each stash is a whole build/ that only ever saw its
   own mark, which the freshness rules already handle. build/.bats_valid
   (validated.bats) is no mark's: it stays, and a stash that holds one is
   not put back over it. So does build/.bats_toolchain (cache.bats's
   toolchain_digest, stamp keyword): it is the toolchain's listing, made once
   per process, and one swapped in from a stash is another bats's, which would
   be hashed for this run's stamp (bats#434). *)
fn cache_swap (mark: int): void = let
  val () = names_set_fresh(false)
  val @(tgt_path, tgt_path_len) = str_into_arr("build/.bats_target")
  val @(fz_t, bv_t) = $A.freeze<byte>(tgt_path)
  val held = (case+ file_open_m(bv_t, tgt_path_len, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.ok(fd) => let
        val tb = $A.alloc<byte>(16)
        val tr = $F.file_read(fd, tb, 16)
        val tl = (case+ tr of | ~$R.ok(n) => n | ~$R.err(_) => 0): int
        val tc = $F.file_close(fd)
        val () = $R.discard<int><$F.io_error>(tc)
        val b = byte2int0($A.get<byte>(tb, 0))
        val () = $A.free<byte>(tb)
      in (if tl > 0 then b - 48 else ~1): int end
    | ~$R.err(_) => ~1): int
  val () = $A.drop<byte>(fz_t, bv_t)
  val () = $A.free<byte>($A.thaw<byte>(fz_t))
in
  if held < 0 then ()
  else if held > 9 then ()
  else if held = mark then ()
  else let
    val (nul_exec | exec) = $P.path_of_string_proved("sh")
    val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
    var b1 = $B.create()
    val () = bput_v(b1, "sh")
    var b2 = $B.create()
    val () = bput_v(b2, "-c")
    var b3 = $B.create()
    val () = bput_v(b3, "cd build && rm -rf .stash/")
    val () = put_int_v(b3, held)
    val () = bput_v(b3, " && mkdir -p .stash/")
    val () = put_int_v(b3, held)
    val () = bput_v(b3, " && find . -mindepth 1 -maxdepth 1 ! -name .stash ! -name .bats_valid ! -name .bats_toolchain -exec mv {} .stash/")
    val () = put_int_v(b3, held)
    val () = bput_v(b3, "/ \\; && if [ -d .stash/")
    val () = put_int_v(b3, mark)
    val () = bput_v(b3, " ]; then find .stash/")
    val () = put_int_v(b3, mark)
    val () = bput_v(b3, " -mindepth 1 -maxdepth 1 ! -name .bats_valid ! -name .bats_toolchain -exec mv {} . \\; && rm -rf .stash/")
    val () = put_int_v(b3, mark)
    val () = bput_v(b3, "/.bats_valid .stash/")
    val () = put_int_v(b3, mark)
    val () = bput_v(b3, "/.bats_toolchain && rmdir .stash/")
    val () = put_int_v(b3, mark)
    val () = bput_v(b3, "; fi")
    val argv = $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
      $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil())))
    val _ = run_cmd(nul_exec | bv_exec, argv)
    val () = $A.cborrow_drop(fz_exec, bv_exec)
  in $A.barr_free($A.barr_thaw(fz_exec)) end
end

(* The build's target and mode as the digit kept in build/.bats_target:
   0 native, 1 wasm, plus 2 in check and test mode, whose output also
   holds the project's $UNITTEST blocks (keyword: dependency tests) *)
fn target_mark (build_target: target, test_mode: bool): int = let
  val base = (case+ build_target of Native() => 0 | Wasm() => 1): int
in if test_mode then base + 2 else base end

(* the seed (bats#756; keyword: runtime-header): the files of directory <to_c><sub> that a module none of owners names owns are removed, the
   entries i to n of its listing. With prefixed, the files are those of the entry of a bin (_bats_entry_<name>.dats and
   its C), and every other file of the directory is kept. *)
fun purge_loop {n,i:nat | i <= n}{lt:agz}{sd:nat}{m:nat} .<n - i>.
  (es: !$F.entries(n), i: int i, n: int n, to_c: !$A.borrow(byte, lt, 4096), tclen: int,
   sub: string sd, owners: !deps(m), prefixed: bool): void =
  if i >= n then ()
  else let
    val ent = $A.alloc<byte>(1024)
    val elen = $F.entries_name(es, i, ent, 1024)
    val @(fz_ent, bv_ent) = $A.freeze<byte>(ent)
    var entry_c = @[char][12]('_', 'b', 'a', 't', 's', '_', 'e', 'n', 't', 'r', 'y', '_')
    val gone = (if ~prefixed then unowned_file(owners, bv_ent, 0, elen)
      else if elen < 12 then false
      else if lit_at(bv_ent, 0, 1024, entry_c, 12) then unowned_file(owners, bv_ent, 12, elen)
      else false): bool
    val () = (if gone then let
        var pb : $B.builder_v = $B.create()
        val () = copy_to_builder_v(to_c, 0, tclen, 4096, pb)
        val () = bput_v(pb, sub)
        val () = bput_v(pb, "/")
        val () = copy_to_builder_v(bv_ent, 0, elen, 1024, pb)
        val () = put_char_v(pb, 0)
        val @(pa, pl) = $B.into_arr(pb)
        val @(fz_p, bv_p) = $A.freeze<byte>(pa)
        val () = remove_output_m(bv_p, pl, pl)
        val () = $A.drop<byte>(fz_p, bv_p)
      in $A.free<byte>($A.thaw<byte>(fz_p)) end
      else ())
    val () = $A.drop<byte>(fz_ent, bv_ent)
    val () = $A.free<byte>($A.thaw<byte>(fz_ent))
  in purge_loop(es, i + 1, n, to_c, tclen, sub, owners, prefixed) end

fn purge_directory {lt:agz}{sd,m:nat}
  (to_c: !$A.borrow(byte, lt, 4096), tclen: int, sub: string sd, owners: !deps(m), prefixed: bool): void = let
  var db : $B.builder_v = $B.create()
  val () = copy_to_builder_v(to_c, 0, tclen, 4096, db)
  val () = bput_v(db, sub)
  val () = put_char_v(db, 0)
  val @(da, dl) = $B.into_arr(db)
  val @(fz, bv) = $A.freeze<byte>(da)
  val dr = dir_read_m(bv, dl)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ dr of
  | ~$R.ok(es) => let
      val () = purge_loop(es, 0, $F.entries_count(es), to_c, tclen, sub, owners, prefixed)
    in $F.entries_free(es) end
  | ~$R.err(_) => ()
end

(* the seed (bats#756; keyword: runtime-header): of the C that `--to-c` copied, only the modules src/bin/bats.bats reaches, and that bin
   and its entry, stay: the Makefile compiles every _dats.c into debug/modules.a, so another bin's C would be built for nothing *)
fn purge_to_c {lt:agz} (to_c: !$A.borrow(byte, lt, 4096), tclen: int): void = let
  val @(entry_arr, entry_len) = str_into_arr("build/src/bin/bats.dats")
  val @(fz_entry, bv_entry) = $A.freeze<byte>(entry_arr)
  val modules = module_reach(bv_entry, entry_len)
  val bins = seed_bin()
  val () = purge_directory(to_c, tclen, "/src", modules, false)
  val () = purge_directory(to_c, tclen, "/src/bin", bins, false)
  val () = purge_directory(to_c, tclen, "", bins, true)
  val () = deps_free(modules)
  val () = deps_free(bins)
  val () = $A.drop<byte>(fz_entry, bv_entry)
in $A.free<byte>($A.thaw<byte>(fz_entry)) end

(* to_c: the --to-c directory in to_c[0, tclen); tclen is 0 when it was
   not given. *)
#pub fn do_build {lt:agz}
  (release: profile, build_target: target, extent: extent, to_c: !$A.borrow(byte, lt, 4096), tclen: int): void

(* do_build without --to-c *)
#pub fn do_build_plain(release: profile, build_target: target, extent: extent): void

implement do_build_plain(release, build_target, extent) = let
  val none = $A.alloc<byte>(4096)
  val @(fz_n, bv_n) = $A.freeze<byte>(none)
  val () = do_build(release, build_target, extent, bv_n, 0)
  val () = $A.drop<byte>(fz_n, bv_n)
in $A.free<byte>($A.thaw<byte>(fz_n)) end

(* After an error nothing more is built: Rust's build stops at its first
   error *)
implement do_build {lt} (release, build_target, extent, to_c, tclen) =
  if has_build_err() then () else let
  (* objects are made and binaries linked: not by a check, nor with --to-c (keyword: check compiles nothing) *)
  val links = (case+ extent of CheckOnly() => false | ThroughLink() => ~is_to_c()): bool
  val is_unsafe = read_unsafe_flag()
  (* This target and mode's cache in build/ (cache_swap) *)
  val () = cache_swap(target_mark(build_target, is_test_mode()))
  (* the digest table is per build (digest keyword) *)
  val () = digests_forget()
  (* Step 1: mkdir build directories *)
  var mb1 : $B.builder_v = $B.create()
  val () = bput_v(mb1, "build/src/bin")
  val _ = run_mkdir(mb1)
  var mb2 : $B.builder_v = $B.create()
  val () = bput_v(mb2, "build/bats_modules")
  val _ = run_mkdir(mb2)
  var mb3 : $B.builder_v = $B.create()
  val () = bput_v(mb3, "dist/debug")
  val _ = run_mkdir(mb3)
  var mb4 : $B.builder_v = $B.create()
  val () = bput_v(mb4, "dist/release")
  val r0 = run_mkdir(mb4)
  val () = (if r0 <> 0 then let val () = set_build_err() in println! ("error: mkdir failed") end else ())
in
  if r0 <> 0 then ()
  else let
    (* Step 2: Ensure ATS2 toolchain at $HOME/.bats/ats2 *)
    val phbuf = $A.alloc<byte>(12288)
    val hk = $A.alloc<byte>(4)
    val () = $A.write_byte(hk, 0, 72) (* H *)
    val () = $A.write_byte(hk, 1, 79) (* O *)
    val () = $A.write_byte(hk, 2, 77) (* M *)
    val () = $A.write_byte(hk, 3, 69) (* E *)
    val @(fz_hk, bv_hk) = $A.freeze<byte>(hk)
    val hr = $E.get(bv_hk, 4, phbuf, 12288)
    val () = $A.drop<byte>(fz_hk, bv_hk)
    val () = $A.free<byte>($A.thaw<byte>(fz_hk))
    val hlen = (case+ hr of | ~$R.some(n) => n | ~$R.none() => 0): [k:nat | k <= 12288] int k
    (* Append /.bats/ats2 to HOME *)
    fn append_bats_path {l:agz}
      (buf: !$A.arr(byte, l, 12288), pos: pos_t): pos_t =
      if pos < 0 then pos
      else if pos + 10 >= 4096 then pos
      else let
        val () = poke_arr(buf, pos, 12288, 47)
        val () = poke_arr(buf, pos+1, 12288, 46)
        val () = poke_arr(buf, pos+2, 12288, 98)
        val () = poke_arr(buf, pos+3, 12288, 97)
        val () = poke_arr(buf, pos+4, 12288, 116)
        val () = poke_arr(buf, pos+5, 12288, 115)
        val () = poke_arr(buf, pos+6, 12288, 47)
        val () = poke_arr(buf, pos+7, 12288, 97)
        val () = poke_arr(buf, pos+8, 12288, 116)
        val () = poke_arr(buf, pos+9, 12288, 115)
        val () = poke_arr(buf, pos+10, 12288, 50)
      in pos + 11 end
    val phlen = append_bats_path(phbuf, hlen)
    val () = ask_roots(phbuf, phlen)
    (* patsopt: bats keeps it in ~/.bats/ats2 and installs it, checked
       against the pin in ats2.bats, when it is not there (bats ats2 install) *)
    fn ensure_ats2 {l:agz}
      (buf: !$A.borrow(byte, l, 12288), plen: int): void =
      if plen <= 0 then ()
      else if ats2_ensure(Quiet()) then ()
      else let
        val () = set_build_err()
      in println! ("error: ATS2 installation failed") end
    val @(fz_patshome, bv_patshome) = $A.freeze<byte>(phbuf)
    val () = ensure_ats2(bv_patshome, phlen)
  in
    if phlen <= 0 then let
      val () = $A.drop<byte>(fz_patshome, bv_patshome)
      val () = $A.free<byte>($A.thaw<byte>(fz_patshome))
    val () = set_build_err()
    in println! ("error: HOME not set, cannot find ATS2 toolchain") end
    else let

      (* The stamp (stamp.bats): build/ is kept only when it was made by
         this bats, this ATS2 and this C compiler, with these flags, for
         this target and mode. It is judged here, after cache_swap has put
         this mark's build/ in place and the ATS2 toolchain is known. *)
      val mode_mark = target_mark(build_target, is_test_mode())
      val () = stamp_check(bv_patshome, phlen, mode_mark)
      (* a seed project's native C is compiled against the runtime header alone as well *)
      val () = set_seed_check(prepare_seed_header(build_target))

      (* Read old target marker to detect target change, then write new one.
         target_changed is passed to preprocess_one to force reprocessing.
         With the stamp it is true only for a build/ that holds no build
         (nothing was there, or the stamp dropped it): the files it would
         force are not there either, so it is a belt for a marker that
         cannot be read. The hand-bumped build/.bats_cache_id and the
         removal of every .o that it and a changed target caused are gone:
         a build/ of another bats or toolchain no longer exists by now, and
         one of another target or mode is in its stash (cache_swap), so
         there is no stale object left to remove. *)
      val @(tgt_path_r, tgt_path_r_len) = str_into_arr("build/.bats_target")
      val @(fz_tgtr, bv_tgtr) = $A.freeze<byte>(tgt_path_r)
      val old_tgt_or = file_open_m(bv_tgtr, tgt_path_r_len, $F.ReadOnly(), $F.OpenExisting(), 0)
      val old_target = (case+ old_tgt_or of
        | ~$R.ok(otfd) => let
            val otb = $A.alloc<byte>(16)
            val otr = $F.file_read(otfd, otb, 16)
            val otl = (case+ otr of | ~$R.ok(n) => n | ~$R.err(_) => 0): int
            val otc = $F.file_close(otfd)
            val () = $R.discard<int><$F.io_error>(otc)
            val ob = byte2int0($A.get<byte>(otb, 0))
            val () = $A.free<byte>(otb)
          in (if otl > 0 then ob - 48 else ~1): int end
        | ~$R.err(_) => ~1): int
      val () = $A.drop<byte>(fz_tgtr, bv_tgtr)
      val () = $A.free<byte>($A.thaw<byte>(fz_tgtr))
      val target_changed = ~($AR.eq_int_int(old_target, mode_mark))
      (* Now write new target marker *)
      var tgt_b : $B.builder_v = $B.create()
      val () = put_char_v(tgt_b, 48 + mode_mark)
      val @(tgt_path, tgt_path_len) = str_into_arr("build/.bats_target")
      val @(fz_tgtp, bv_tgtp) = $A.freeze<byte>(tgt_path)
      (* a marker that is not written stops the build: nothing is written after it (write-errors keyword) *)
      val marker_kept = (case+ write_settled(bv_tgtp, tgt_path_len, write_file_from_builder_m(bv_tgtp, tgt_path_len, tgt_b)) of
        | ~Settled() => true
        | ~Failed() => false): bool
      val () = $A.drop<byte>(fz_tgtp, bv_tgtp)
      val () = $A.free<byte>($A.thaw<byte>(fz_tgtp))

      (* Step 2b: Write and compile native runtime (after stale .o removal) *)
      var nrt_b : $B.builder_v = $B.create()
      val () = bput_v(nrt_b, "/* _bats_native_runtime.c -- ATS2 memory allocator backed by libc */\n")
      val () = bput_v(nrt_b, "#include <stdlib.h>\n")
      val () = bput_v(nrt_b, "void atsruntime_mfree_undef(void *ptr) { free(ptr); }\n")
      val () = bput_v(nrt_b, "void *atsruntime_malloc_undef(size_t bsz) { return malloc(bsz); }\n")
      val () = bput_v(nrt_b, "void *atsruntime_calloc_undef(size_t asz, size_t tsz) { return calloc(asz, tsz); }\n")
      val () = bput_v(nrt_b, "void *atsruntime_realloc_undef(void *ptr, size_t bsz) { return realloc(ptr, bsz); }\n")
      val @(nrt_path, nrt_path_len) = str_into_arr("build/_bats_native_runtime.c")
      val @(fz_nrtp, bv_nrtp) = $A.freeze<byte>(nrt_path)
      val nrt_bf = nrt_b
      val runtime_kept = (if marker_kept then (case+ write_settled(bv_nrtp, nrt_path_len, write_file_from_builder_m(bv_nrtp, nrt_path_len, nrt_bf)) of
          | ~Settled() => true
          | ~Failed() => false)
        else let val () = $B.builder_free(nrt_bf) in false end): bool
      val () = $A.drop<byte>(fz_nrtp, bv_nrtp)
      val () = $A.free<byte>($A.thaw<byte>(fz_nrtp))
    in
      if ~runtime_kept then let
        val () = $A.drop<byte>(fz_patshome, bv_patshome)
      in $A.free<byte>($A.thaw<byte>(fz_patshome)) end
      else let
      val nrt_r = (case+ extent of
        | CheckOnly() => 0
        | ThroughLink() => compile_native_runtime()): int
      val () = (if nrt_r <> 0 then let val () = set_build_err() in println! ("error: failed to compile native runtime") end else ())

      (* Step 3: Scan bats_modules/ for deps and preprocess *)
      val @(bm_arr, bm_arr_len) = str_into_arr("bats_modules")
      val @(fz_bm, bv_bm) = $A.freeze<byte>(bm_arr)
      val bmdir_r = dir_read_m(bv_bm, bm_arr_len)
      val () = $A.drop<byte>(fz_bm, bv_bm)
      val () = $A.free<byte>($A.thaw<byte>(fz_bm))
      val () = (case+ bmdir_r of
        | ~$R.ok(d) => let
            fun scan_deps {n,i:nat | i <= n}{lph:agz} .<n - i>.
              (d: !$F.entries(n), i: int i, n: int n, ph: !$A.borrow(byte, lph, 12288)): void =
              if i >= n then ()
              else let
                val ent = $A.alloc<byte>(1024)
                val elen = $F.entries_name(d, i, ent, 1024)
              in
                let
                  val dd = is_dot_or_dotdot(ent, elen, 1024)
                in
                  if dd then let
                    val () = $A.free<byte>(ent)
                  in scan_deps(d, i + 1, n, ph) end
                  else let
                    val @(fz_e, bv_e) = $A.freeze<byte>(ent)
                    (* Check if this is a package (has bats.toml) or a namespace dir *)
                    var chk_b : $B.builder_v = $B.create()
                    val () = bput_v(chk_b, "bats_modules/")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, chk_b)
                    val () = bput_v(chk_b, "/bats.toml")
                    val () = put_char_v(chk_b, 0)
                    val @(chk_a, chk_a_len) = $B.into_arr(chk_b)
                    val @(fz_chk, bv_chk) = $A.freeze<byte>(chk_a)
                    val is_pkg = file_exists_m(bv_chk, chk_a_len)
                    val () = $A.drop<byte>(fz_chk, bv_chk)
                    val () = $A.free<byte>($A.thaw<byte>(fz_chk))
                  in
                    if ~is_pkg then let
                      (* Namespace directory: scan subdirs as packages *)
                      var nsd : $B.builder_v = $B.create()
                      val () = bput_v(nsd, "bats_modules/")
                      val () = copy_to_builder_v(bv_e, 0, elen, 1024, nsd)
                      val () = put_char_v(nsd, 0)
                      val @(nsd_a, nsd_a_len) = $B.into_arr(nsd)
                      val @(fz_nsd, bv_nsd) = $A.freeze<byte>(nsd_a)
                      val nsd_r = dir_read_m(bv_nsd, nsd_a_len)
                      val () = $A.drop<byte>(fz_nsd, bv_nsd)
                      val () = $A.free<byte>($A.thaw<byte>(fz_nsd))
                      val () = (case+ nsd_r of
                        | ~$R.ok(nsd2) => let
                            (* Process each subdir as if it were a top-level dep
                               with name <namespace>/<subdir> *)
                            fun scan_ns {n,i:nat | i <= n}{lph2:agz}{lns:agz} .<n - i>.
                              (nsd2: !$F.entries(n), i: int i, n: int n,
                               ph2: !$A.borrow(byte, lph2, 12288),
                               ns_bv: !$A.borrow(byte, lns, 1024), ns_len: int): void =
                              if i >= n then ()
                              else let
                                val se = $A.alloc<byte>(1024)
                                val sel = $F.entries_name(nsd2, i, se, 1024)
                              in
                                let
                                  val sdd = is_dot_or_dotdot(se, sel, 1024)
                                in
                                  if sdd then let val () = $A.free<byte>(se)
                                  in scan_ns(nsd2, i + 1, n, ph2, ns_bv, ns_len) end
                                  else let
                                    val @(fz_se, bv_se) = $A.freeze<byte>(se)
                                    (* Check that subdir is a package (has bats.toml) *)
                                    var ns_chk : $B.builder_v = $B.create()
                                    val () = bput_v(ns_chk, "bats_modules/")
                                    val () = copy_to_builder_v(ns_bv, 0, ns_len, 1024, ns_chk)
                                    val () = bput_v(ns_chk, "/")
                                    val () = copy_to_builder_v(bv_se, 0, sel, 1024, ns_chk)
                                    val () = bput_v(ns_chk, "/bats.toml")
                                    val () = put_char_v(ns_chk, 0)
                                    val @(ns_chk_a, ns_chk_a_len) = $B.into_arr(ns_chk)
                                    val @(fz_nsc, bv_nsc) = $A.freeze<byte>(ns_chk_a)
                                    val ns_is_pkg = file_exists_m(bv_nsc, ns_chk_a_len)
                                    val () = $A.drop<byte>(fz_nsc, bv_nsc)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_nsc))
                                  in
                                    if ~ns_is_pkg then let
                                      val () = $A.drop<byte>(fz_se, bv_se)
                                      val () = $A.free<byte>($A.thaw<byte>(fz_se))
                                    in scan_ns(nsd2, i + 1, n, ph2, ns_bv, ns_len) end
                                    else let
                                    (* Build full dep name: <namespace>/<subdir> *)
                                    (* mkdir build/bats_modules/<namespace>/<subdir>/src *)
                                    var mc2 : $B.builder_v = $B.create()
                                    val () = bput_v(mc2, "build/bats_modules/")
                                    val () = copy_to_builder_v(ns_bv, 0, ns_len, 1024, mc2)
                                    val () = bput_v(mc2, "/")
                                    val () = copy_to_builder_v(bv_se, 0, sel, 1024, mc2)
                                    val () = bput_v(mc2, "/src")
                                    val _ = run_mkdir(mc2)
                                    (* source *)
                                    var sp2 : $B.builder_v = $B.create()
                                    val () = bput_v(sp2, "bats_modules/")
                                    val () = copy_to_builder_v(ns_bv, 0, ns_len, 1024, sp2)
                                    val () = bput_v(sp2, "/")
                                    val () = copy_to_builder_v(bv_se, 0, sel, 1024, sp2)
                                    val () = bput_v(sp2, "/src/lib.bats")
                                    val () = put_char_v(sp2, 0)
                                    val @(sa2, len_bv_sp2) = $B.into_arr(sp2)
                                    val @(fz_sp2, bv_sp2) = $A.freeze<byte>(sa2)
                                    (* sats *)
                                    var ss2 : $B.builder_v = $B.create()
                                    val () = bput_v(ss2, "build/bats_modules/")
                                    val () = copy_to_builder_v(ns_bv, 0, ns_len, 1024, ss2)
                                    val () = bput_v(ss2, "/")
                                    val () = copy_to_builder_v(bv_se, 0, sel, 1024, ss2)
                                    val () = bput_v(ss2, "/src/lib.sats")
                                    val () = put_char_v(ss2, 0)
                                    val @(ssa2, len_bv_ss2) = $B.into_arr(ss2)
                                    val @(fz_ss2, bv_ss2) = $A.freeze<byte>(ssa2)
                                    (* dats *)
                                    var sd2 : $B.builder_v = $B.create()
                                    val () = bput_v(sd2, "build/bats_modules/")
                                    val () = copy_to_builder_v(ns_bv, 0, ns_len, 1024, sd2)
                                    val () = bput_v(sd2, "/")
                                    val () = copy_to_builder_v(bv_se, 0, sel, 1024, sd2)
                                    val () = bput_v(sd2, "/src/lib.dats")
                                    val () = put_char_v(sd2, 0)
                                    val @(sda2, len_bv_sd2) = $B.into_arr(sd2)
                                    val @(fz_sd2, bv_sd2) = $A.freeze<byte>(sda2)
                                    var note2 : $B.builder_v = $B.create()
                                    val () = bput_v(note2, "warning: preprocess failed for dep ")
                                    val () = copy_to_builder_v(ns_bv, 0, ns_len, 1024, note2)
                                    val () = bput_v(note2, "/")
                                    val () = copy_to_builder_v(bv_se, 0, sel, 1024, note2)
                                    val () = bput_v(note2, "\n")
                                    val () = preprocess_noted(bv_sp2, len_bv_sp2, bv_ss2, len_bv_ss2, bv_sd2, len_bv_sd2, build_target, DependencyModule(), true, target_changed, note2)
                                    val () = $A.drop<byte>(fz_sp2, bv_sp2)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_sp2))
                                    val () = $A.drop<byte>(fz_ss2, bv_ss2)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_ss2))
                                    val () = $A.drop<byte>(fz_sd2, bv_sd2)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_sd2))
                                    (* Scan extra .bats shared modules for this namespaced dep *)
                                    var nsd_src : $B.builder_v = $B.create()
                                    val () = bput_v(nsd_src, "bats_modules/")
                                    val () = copy_to_builder_v(ns_bv, 0, ns_len, 1024, nsd_src)
                                    val () = bput_v(nsd_src, "/")
                                    val () = copy_to_builder_v(bv_se, 0, sel, 1024, nsd_src)
                                    val () = bput_v(nsd_src, "/src")
                                    val () = put_char_v(nsd_src, 0)
                                    val @(nsd_sa, nsd_sa_len) = $B.into_arr(nsd_src)
                                    val @(fz_nsd, bv_nsd) = $A.freeze<byte>(nsd_sa)
                                    val nsd_dir = dir_read_m(bv_nsd, nsd_sa_len)
                                    val () = $A.drop<byte>(fz_nsd, bv_nsd)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_nsd))
                                    val () = (case+ nsd_dir of
                                      | ~$R.ok(d_ns_ex) => let
                                          fun scan_ns_extra
                                            {n,i:nat | i <= n}{ld2:agz}{ld3:agz} .<n - i>.
                                            (d_ns_ex: !$F.entries(n), i: int i, n: int n,
                                             ns_bv2: !$A.borrow(byte, ld2, 1024),
                                             ns_len2: int,
                                             se_bv2: !$A.borrow(byte, ld3, 1024),
                                             se_len2: int): void =
                                            if i >= n then ()
                                            else let
                                              val ent_ns = $A.alloc<byte>(1024)
                                              val elen_ns = $F.entries_name(d_ns_ex, i, ent_ns, 1024)
                                            in
                                              let
                                                val is_bats_ns = has_bats_ext(ent_ns, elen_ns, 1024)
                                                val is_lib_ns = is_lib_bats(ent_ns, elen_ns, 1024)
                                              in
                                                if is_bats_ns then
                                                  if is_lib_ns then let
                                                    val () = $A.free<byte>(ent_ns)
                                                  in scan_ns_extra(d_ns_ex, i + 1, n, ns_bv2, ns_len2, se_bv2, se_len2) end
                                                  else let
                                                    val stem_ns = elen_ns - 5
                                                    val @(fz_ens, bv_ens) = $A.freeze<byte>(ent_ns)
                                                    var sp_ns : $B.builder_v = $B.create()
                                                    val () = bput_v(sp_ns, "bats_modules/")
                                                    val () = copy_to_builder_v(ns_bv2, 0, ns_len2, 1024, sp_ns)
                                                    val () = bput_v(sp_ns, "/")
                                                    val () = copy_to_builder_v(se_bv2, 0, se_len2, 1024, sp_ns)
                                                    val () = bput_v(sp_ns, "/src/")
                                                    val () = copy_to_builder_v(bv_ens, 0, elen_ns, 1024, sp_ns)
                                                    val () = put_char_v(sp_ns, 0)
                                                    val @(spa_ns, len_bv_spn) = $B.into_arr(sp_ns)
                                                    val @(fz_spn, bv_spn) = $A.freeze<byte>(spa_ns)
                                                    var ss_ns : $B.builder_v = $B.create()
                                                    val () = bput_v(ss_ns, "build/bats_modules/")
                                                    val () = copy_to_builder_v(ns_bv2, 0, ns_len2, 1024, ss_ns)
                                                    val () = bput_v(ss_ns, "/")
                                                    val () = copy_to_builder_v(se_bv2, 0, se_len2, 1024, ss_ns)
                                                    val () = bput_v(ss_ns, "/src/")
                                                    val () = copy_to_builder_v(bv_ens, 0, stem_ns, 1024, ss_ns)
                                                    val () = bput_v(ss_ns, ".sats")
                                                    val () = put_char_v(ss_ns, 0)
                                                    val @(ssa_ns, len_bv_ssn) = $B.into_arr(ss_ns)
                                                    val @(fz_ssn, bv_ssn) = $A.freeze<byte>(ssa_ns)
                                                    var sd_ns : $B.builder_v = $B.create()
                                                    val () = bput_v(sd_ns, "build/bats_modules/")
                                                    val () = copy_to_builder_v(ns_bv2, 0, ns_len2, 1024, sd_ns)
                                                    val () = bput_v(sd_ns, "/")
                                                    val () = copy_to_builder_v(se_bv2, 0, se_len2, 1024, sd_ns)
                                                    val () = bput_v(sd_ns, "/src/")
                                                    val () = copy_to_builder_v(bv_ens, 0, stem_ns, 1024, sd_ns)
                                                    val () = bput_v(sd_ns, ".dats")
                                                    val () = put_char_v(sd_ns, 0)
                                                    val @(sda_ns, len_bv_sdn) = $B.into_arr(sd_ns)
                                                    val @(fz_sdn, bv_sdn) = $A.freeze<byte>(sda_ns)
                                                    val () = preprocess_noted(bv_spn, len_bv_spn, bv_ssn, len_bv_ssn, bv_sdn, len_bv_sdn, build_target, DependencyModule(), true, target_changed, $B.create())
                                                    val () = $A.drop<byte>(fz_spn, bv_spn)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_spn))
                                                    val () = $A.drop<byte>(fz_ssn, bv_ssn)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_ssn))
                                                    val () = $A.drop<byte>(fz_sdn, bv_sdn)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_sdn))
                                                    val () = $A.drop<byte>(fz_ens, bv_ens)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_ens))
                                                  in scan_ns_extra(d_ns_ex, i + 1, n, ns_bv2, ns_len2, se_bv2, se_len2) end
                                                else let
                                                  val () = $A.free<byte>(ent_ns)
                                                in scan_ns_extra(d_ns_ex, i + 1, n, ns_bv2, ns_len2, se_bv2, se_len2) end
                                              end
                                            end
                                        in
                                          scan_ns_extra(d_ns_ex, 0, $F.entries_count(d_ns_ex), ns_bv, ns_len, bv_se, sel);
                                          $F.entries_free(d_ns_ex)
                                        end
                                      | ~$R.err(_) => ())
                                    val () = $A.drop<byte>(fz_se, bv_se)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_se))
                                  in scan_ns(nsd2, i + 1, n, ph2, ns_bv, ns_len) end
                                  end
                                end
                              end
                            val () = scan_ns(nsd2, 0, $F.entries_count(nsd2), ph, bv_e, elen)
                            val () = $F.entries_free(nsd2)
                          in end
                        | ~$R.err(_) => ())
                      val () = $A.drop<byte>(fz_e, bv_e)
                      val () = $A.free<byte>($A.thaw<byte>(fz_e))
                    in scan_deps(d, i + 1, n, ph) end
                    else let
                    (* Regular package *)
                    (* mkdir -p build/bats_modules/<name>/src *)
                    var mc : $B.builder_v = $B.create()
                    val () = bput_v(mc, "build/bats_modules/")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, mc)
                    val () = bput_v(mc, "/src")
                    val _ = run_mkdir(mc)
                    (* source: bats_modules/<name>/src/lib.bats *)
                    var sp : $B.builder_v = $B.create()
                    val () = bput_v(sp, "bats_modules/")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, sp)
                    val () = bput_v(sp, "/src/lib.bats")
                    val () = put_char_v(sp, 0)
                    val @(sa, len_bv_sp) = $B.into_arr(sp)
                    val @(fz_sp, bv_sp) = $A.freeze<byte>(sa)
                    (* sats: build/bats_modules/<name>/src/lib.sats *)
                    var ss : $B.builder_v = $B.create()
                    val () = bput_v(ss, "build/bats_modules/")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, ss)
                    val () = bput_v(ss, "/src/lib.sats")
                    val () = put_char_v(ss, 0)
                    val @(ssa, len_bv_ss) = $B.into_arr(ss)
                    val @(fz_ss, bv_ss) = $A.freeze<byte>(ssa)
                    (* dats: build/bats_modules/<name>/src/lib.dats *)
                    var sd : $B.builder_v = $B.create()
                    val () = bput_v(sd, "build/bats_modules/")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, sd)
                    val () = bput_v(sd, "/src/lib.dats")
                    val () = put_char_v(sd, 0)
                    val @(sda, len_bv_sd) = $B.into_arr(sd)
                    val @(fz_sd, bv_sd) = $A.freeze<byte>(sda)
                    var note : $B.builder_v = $B.create()
                    val () = bput_v(note, "warning: preprocess failed for dep ")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, note)
                    val () = bput_v(note, "\n")
                    val () = preprocess_noted(bv_sp, len_bv_sp, bv_ss, len_bv_ss, bv_sd, len_bv_sd, build_target, DependencyModule(), true, target_changed, note)
                    (* Scan additional .bats files in this dep *)
                    var dep_src_b : $B.builder_v = $B.create()
                    val () = bput_v(dep_src_b, "bats_modules/")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, dep_src_b)
                    val () = bput_v(dep_src_b, "/src")
                    val () = put_char_v(dep_src_b, 0)
                    val @(dsp_arr, dsp_arr_len) = $B.into_arr(dep_src_b)
                    val @(fz_dsp, bv_dsp) = $A.freeze<byte>(dsp_arr)
                    val dep_src_dir = dir_read_m(bv_dsp, dsp_arr_len)
                    val () = $A.drop<byte>(fz_dsp, bv_dsp)
                    val () = $A.free<byte>($A.thaw<byte>(fz_dsp))
                    val () = (case+ dep_src_dir of
                      | ~$R.ok(d_ex) => let
                          fun scan_extra_bats
                            {n,i:nat | i <= n}{ld:agz} .<n - i>.
                            (d_ex: !$F.entries(n), i: int i, n: int n,
                             dep_bv: !$A.borrow(byte, ld, 1024),
                             dep_len: int): void =
                            if i >= n then ()
                            else let
                              val ent_ex = $A.alloc<byte>(1024)
                              val elen_ex = $F.entries_name(d_ex, i, ent_ex, 1024)
                            in
                              let
                                val is_bats = has_bats_ext(ent_ex, elen_ex, 1024)
                                val is_lib = is_lib_bats(ent_ex, elen_ex, 1024)
                              in
                                if is_bats then
                                  if is_lib then let
                                    val () = $A.free<byte>(ent_ex)
                                  in scan_extra_bats(d_ex, i + 1, n, dep_bv, dep_len) end
                                  else let
                                    val stem_ex = elen_ex - 5
                                    val @(fz_ex, bv_ex) = $A.freeze<byte>(ent_ex)
                                    var sp_ex : $B.builder_v = $B.create()
                                    val () = bput_v(sp_ex, "bats_modules/")
                                    val () = copy_to_builder_v(dep_bv, 0, dep_len, 1024, sp_ex)
                                    val () = bput_v(sp_ex, "/src/")
                                    val () = copy_to_builder_v(bv_ex, 0, elen_ex, 1024, sp_ex)
                                    val () = put_char_v(sp_ex, 0)
                                    val @(spa_ex, len_bv_spa) = $B.into_arr(sp_ex)
                                    val @(fz_spa, bv_spa) = $A.freeze<byte>(spa_ex)
                                    var ss_ex : $B.builder_v = $B.create()
                                    val () = bput_v(ss_ex, "build/bats_modules/")
                                    val () = copy_to_builder_v(dep_bv, 0, dep_len, 1024, ss_ex)
                                    val () = bput_v(ss_ex, "/src/")
                                    val () = copy_to_builder_v(bv_ex, 0, stem_ex, 1024, ss_ex)
                                    val () = bput_v(ss_ex, ".sats")
                                    val () = put_char_v(ss_ex, 0)
                                    val @(ssa_ex, len_bv_ssa) = $B.into_arr(ss_ex)
                                    val @(fz_ssa, bv_ssa) = $A.freeze<byte>(ssa_ex)
                                    var sd_ex : $B.builder_v = $B.create()
                                    val () = bput_v(sd_ex, "build/bats_modules/")
                                    val () = copy_to_builder_v(dep_bv, 0, dep_len, 1024, sd_ex)
                                    val () = bput_v(sd_ex, "/src/")
                                    val () = copy_to_builder_v(bv_ex, 0, stem_ex, 1024, sd_ex)
                                    val () = bput_v(sd_ex, ".dats")
                                    val () = put_char_v(sd_ex, 0)
                                    val @(sda_ex, len_bv_sda) = $B.into_arr(sd_ex)
                                    val @(fz_sda, bv_sda) = $A.freeze<byte>(sda_ex)
                                    var note_ex : $B.builder_v = $B.create()
                                    val () = bput_v(note_ex, "warning: preprocess failed for extra file in dep ")
                                    val () = copy_to_builder_v(dep_bv, 0, dep_len, 1024, note_ex)
                                    val () = bput_v(note_ex, "\n")
                                    val () = preprocess_noted(bv_spa, len_bv_spa, bv_ssa, len_bv_ssa, bv_sda, len_bv_sda, build_target, DependencyModule(), true, target_changed, note_ex)
                                    val () = $A.drop<byte>(fz_spa, bv_spa)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_spa))
                                    val () = $A.drop<byte>(fz_ssa, bv_ssa)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_ssa))
                                    val () = $A.drop<byte>(fz_sda, bv_sda)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_sda))
                                    val () = $A.drop<byte>(fz_ex, bv_ex)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_ex))
                                  in scan_extra_bats(d_ex, i + 1, n, dep_bv, dep_len) end
                                else let
                                  val () = $A.free<byte>(ent_ex)
                                in scan_extra_bats(d_ex, i + 1, n, dep_bv, dep_len) end
                              end
                            end
                          val () = scan_extra_bats(d_ex, 0, $F.entries_count(d_ex), bv_e, elen)
                          val () = $F.entries_free(d_ex)
                        in end
                      | ~$R.err(_) => ())
                    val () = $A.drop<byte>(fz_sp, bv_sp)
                    val () = $A.free<byte>($A.thaw<byte>(fz_sp))
                    val () = $A.drop<byte>(fz_ss, bv_ss)
                    val () = $A.free<byte>($A.thaw<byte>(fz_ss))
                    val () = $A.drop<byte>(fz_sd, bv_sd)
                    val () = $A.free<byte>($A.thaw<byte>(fz_sd))
                    val () = $A.drop<byte>(fz_e, bv_e)
                    val () = $A.free<byte>($A.thaw<byte>(fz_e))
                  in scan_deps(d, i + 1, n, ph) end
                  end (* if ~is_pkg *)
                end
              end
            val () = scan_deps(d, 0, $F.entries_count(d), bv_patshome)
            val () = $F.entries_free(d)
          in end
        | ~$R.err(_) => ())

      (* the dependencies' emits end before the stamp is written here
         (facts, inputs, built) and build/src is pruned (emit jobs) *)
      val () = cc_pool_drain()
      (* Step 3a': the cache's orphans go, before the module list is
         read from build/src (#219) *)
      val () = prune_orphans()
      (* Step 3a'': the commit's facts, for a project that names them *)
      val () = write_facts()
      (* and the digest of its inputs *)
      val () = write_inputs()
      (* and the commit it is built from, for a project that names it (bats#575) *)
      val () = write_built()
      (* Step 3b: Preprocess src/*.bats shared modules *)
      val @(sm_arr, sm_arr_len) = str_into_arr("src")
      val @(fz_sm, bv_sm) = $A.freeze<byte>(sm_arr)
      val smdir_r = dir_read_m(bv_sm, sm_arr_len)
      val () = $A.drop<byte>(fz_sm, bv_sm)
      val () = $A.free<byte>($A.thaw<byte>(fz_sm))
      val () = (case+ smdir_r of
        | ~$R.ok(d_sm) => let
            fun scan_src_modules {n,i:nat | i <= n} .<n - i>.
              (d_sm: !$F.entries(n), i: int i, n: int n): void =
              if i >= n then ()
              else let
                val ent_sm = $A.alloc<byte>(1024)
                val elen_sm = $F.entries_name(d_sm, i, ent_sm, 1024)
              in
                let
                  val dd_sm = is_dot_or_dotdot(ent_sm, elen_sm, 1024)
                  val bb_sm = has_bats_ext(ent_sm, elen_sm, 1024)
                in
                  if dd_sm then let
                    val () = $A.free<byte>(ent_sm)
                  in scan_src_modules(d_sm, i + 1, n) end
                  else if bb_sm then let
                    val stem_sm = elen_sm - 5
                    val @(fz_esm, bv_esm) = $A.freeze<byte>(ent_sm)
                    (* source: src/<name>.bats *)
                    var sp_sm : $B.builder_v = $B.create()
                    val () = bput_v(sp_sm, "src/")
                    val () = copy_to_builder_v(bv_esm, 0, elen_sm, 1024, sp_sm)
                    val () = put_char_v(sp_sm, 0)
                    val @(spa_sm, len_bv_spa_sm) = $B.into_arr(sp_sm)
                    val @(fz_spa_sm, bv_spa_sm) = $A.freeze<byte>(spa_sm)
                    (* sats: build/src/<stem>.sats *)
                    var ss_sm : $B.builder_v = $B.create()
                    val () = bput_v(ss_sm, "build/src/")
                    val () = copy_to_builder_v(bv_esm, 0, stem_sm, 1024, ss_sm)
                    val () = bput_v(ss_sm, ".sats")
                    val () = put_char_v(ss_sm, 0)
                    val @(ssa_sm, len_bv_ssa_sm) = $B.into_arr(ss_sm)
                    val @(fz_ssa_sm, bv_ssa_sm) = $A.freeze<byte>(ssa_sm)
                    (* dats: build/src/<stem>.dats *)
                    var sd_sm : $B.builder_v = $B.create()
                    val () = bput_v(sd_sm, "build/src/")
                    val () = copy_to_builder_v(bv_esm, 0, stem_sm, 1024, sd_sm)
                    val () = bput_v(sd_sm, ".dats")
                    val () = put_char_v(sd_sm, 0)
                    val @(sda_sm, len_bv_sda_sm) = $B.into_arr(sd_sm)
                    val @(fz_sda_sm, bv_sda_sm) = $A.freeze<byte>(sda_sm)
                    var note_sm : $B.builder_v = $B.create()
                    val () = bput_v(note_sm, "warning: preprocess failed for src/")
                    val () = copy_to_builder_v(bv_esm, 0, elen_sm, 1024, note_sm)
                    val () = bput_v(note_sm, "\n")
                    val () = preprocess_noted(bv_spa_sm, len_bv_spa_sm, bv_ssa_sm, len_bv_ssa_sm, bv_sda_sm, len_bv_sda_sm, build_target, ProjectModule(), is_unsafe, target_changed, note_sm)
                    val () = $A.drop<byte>(fz_spa_sm, bv_spa_sm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_spa_sm))
                    val () = $A.drop<byte>(fz_ssa_sm, bv_ssa_sm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_ssa_sm))
                    val () = $A.drop<byte>(fz_sda_sm, bv_sda_sm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_sda_sm))
                    val () = $A.drop<byte>(fz_esm, bv_esm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_esm))
                  in scan_src_modules(d_sm, i + 1, n) end
                  else let
                    val () = $A.free<byte>(ent_sm)
                  in scan_src_modules(d_sm, i + 1, n) end
                end
              end
            val () = scan_src_modules(d_sm, 0, $F.entries_count(d_sm))
            val () = $F.entries_free(d_sm)
          in end
        | ~$R.err(_) => ())

      (* Step 4: Preprocess src/bin/*.bats *)
      val @(sb_arr, sb_arr_len) = str_into_arr("src/bin")
      val @(fz_sb, bv_sb) = $A.freeze<byte>(sb_arr)
      val sbdir_r = dir_read_m(bv_sb, sb_arr_len)
      val () = $A.drop<byte>(fz_sb, bv_sb)
      val () = $A.free<byte>($A.thaw<byte>(fz_sb))
      val () = (case+ sbdir_r of
        | ~$R.ok(d2) => let
            (* Every bin of this target is emitted before any is checked
               (bats#353): the check memo's key of a module names the .sats of
               build/ as they are when patsopt runs, so a second bin's .sats
               written after the first bin was checked would make that key
               one name short, and the next check would run again. *)
            fun emit_bins {n,i:nat | i <= n} .<n - i>.
              (d: !$F.entries(n), i: int i, n: int n): void =
              if i >= n then ()
              else let
                val ent = $A.alloc<byte>(1024)
                val elen = $F.entries_name(d, i, ent, 1024)
                val dd = is_dot_or_dotdot(ent, elen, 1024)
                val bb = has_bats_ext(ent, elen, 1024)
              in
                if dd then let
                  val () = $A.free<byte>(ent)
                in emit_bins(d, i + 1, n) end
                else if ~bb then let
                  val () = $A.free<byte>(ent)
                in emit_bins(d, i + 1, n) end
                else let
                  val @(fz_e, bv_e) = $A.freeze<byte>(ent)
                  val stem_len = elen - 5
                  var sp : $B.builder_v = $B.create()
                  val () = bput_v(sp, "src/bin/")
                  val () = copy_to_builder_v(bv_e, 0, elen, 1024, sp)
                  val () = put_char_v(sp, 0)
                  val @(sa, len_bv_sp) = $B.into_arr(sp)
                  val @(fz_sp, bv_sp) = $A.freeze<byte>(sa)
                  val binary_target = check_wasm_binary(bv_sp, len_bv_sp)
                  val skip_bin = ~same_target(binary_target, build_target)
                  var ss : $B.builder_v = $B.create()
                  val () = bput_v(ss, "build/src/bin/")
                  val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ss)
                  val () = bput_v(ss, ".sats")
                  val () = put_char_v(ss, 0)
                  val @(ssa, len_bv_ss) = $B.into_arr(ss)
                  val @(fz_ss, bv_ss) = $A.freeze<byte>(ssa)
                  var sd : $B.builder_v = $B.create()
                  val () = bput_v(sd, "build/src/bin/")
                  val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, sd)
                  val () = bput_v(sd, ".dats")
                  val () = put_char_v(sd, 0)
                  val @(sda, len_bv_sd) = $B.into_arr(sd)
                  val @(fz_sd, bv_sd) = $A.freeze<byte>(sda)
                  val () = (if skip_bin then () else let
                      var note : $B.builder_v = $B.create()
                      val () = bput_v(note, "error: preprocess failed for ")
                      val () = copy_to_builder_v(bv_e, 0, elen, 1024, note)
                      val () = bput_v(note, "\n")
                    in preprocess_noted(bv_sp, len_bv_sp, bv_ss, len_bv_ss, bv_sd, len_bv_sd, binary_target, ProjectModule(), is_unsafe, target_changed, note) end)
                  val () = $A.drop<byte>(fz_sd, bv_sd)
                  val () = $A.free<byte>($A.thaw<byte>(fz_sd))
                  val () = $A.drop<byte>(fz_ss, bv_ss)
                  val () = $A.free<byte>($A.thaw<byte>(fz_ss))
                  val () = $A.drop<byte>(fz_sp, bv_sp)
                  val () = $A.free<byte>($A.thaw<byte>(fz_sp))
                  val () = $A.drop<byte>(fz_e, bv_e)
                  val () = $A.free<byte>($A.thaw<byte>(fz_e))
                in emit_bins(d, i + 1, n) end
              end
            fun scan_bins {n,i:nat | i <= n}{lph:agz} .<n - i>.
              (d: !$F.entries(n), i: int i, n: int n, ph: !$A.borrow(byte, lph, 12288),
               phlen: int, rel: profile): void =
              if i >= n then ()
              else let
                val ent = $A.alloc<byte>(1024)
                val elen = $F.entries_name(d, i, ent, 1024)
              in
                let
                  val dd = is_dot_or_dotdot(ent, elen, 1024)
                  val bb = has_bats_ext(ent, elen, 1024)
                in
                  if dd then let
                    val () = $A.free<byte>(ent)
                  in scan_bins(d, i + 1, n, ph, phlen, rel) end
                  else if ~bb then let
                    val () = $A.free<byte>(ent)
                  in scan_bins(d, i + 1, n, ph, phlen, rel) end
                  else let
                    val @(fz_e, bv_e) = $A.freeze<byte>(ent)
                    val stem_len = elen - 5
                    var sp : $B.builder_v = $B.create()
                    val () = bput_v(sp, "src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, elen, 1024, sp)
                    val () = put_char_v(sp, 0)
                    val @(sa, len_bv_sp) = $B.into_arr(sp)
                    val @(fz_sp, bv_sp) = $A.freeze<byte>(sa)
                    val binary_target = check_wasm_binary(bv_sp, len_bv_sp)
                    (* Skip: wasm binary during native pass, or native binary during wasm pass *)
                    val skip_bin = ~same_target(binary_target, build_target)
                  in if skip_bin then let
                    val () = $A.drop<byte>(fz_sp, bv_sp)
                    val () = $A.free<byte>($A.thaw<byte>(fz_sp))
                    val () = $A.drop<byte>(fz_e, bv_e)
                    val () = $A.free<byte>($A.thaw<byte>(fz_e))
                  in scan_bins(d, i + 1, n, ph, phlen, rel) end
                  else let
                    var ss : $B.builder_v = $B.create()
                    val () = bput_v(ss, "build/src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ss)
                    val () = bput_v(ss, ".sats")
                    val () = put_char_v(ss, 0)
                    val @(ssa, len_bv_ss) = $B.into_arr(ss)
                    val @(fz_ss, bv_ss) = $A.freeze<byte>(ssa)
                    (* dats: build/src/bin/<name>.dats *)
                    var sd : $B.builder_v = $B.create()
                    val () = bput_v(sd, "build/src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, sd)
                    val () = bput_v(sd, ".dats")
                    val () = put_char_v(sd, 0)
                    val @(sda, len_bv_sd) = $B.into_arr(sd)
                    val @(fz_sd, bv_sd) = $A.freeze<byte>(sda)
                    (* already emitted, with the other bins (emit_bins) *)
                    (* Step 5: Generate synthetic entry *)
                    var entry : $B.builder_v = $B.create()
                    (* A wasm module has no C main to run the dynloads, which
                       initialize every module's vals; patsopt names this
                       entry's dynload bats_dynload, which the host calls
                       before mainats_0_void *)
                    val () = (if same_target(binary_target, Wasm()) then
                      bput_v(entry, "#define ATS_DYNLOADNAME \"bats_dynload\"\n")
                      else ())
                    val () = bput_v(entry, "staload \"./src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, entry)
                    val () = bput_v(entry, ".sats\"\n")
                    (* dynload deps via staload-chain scanning *)
                    val cl = dep_closure(bv_sd, len_bv_sd)
                    val () = put_dep_dynloads(cl, entry, ph, phlen)
                    val () = deps_free(cl)
                    (* the seed (bats#756; keyword: runtime-header): the seed's entry dynloads only the modules the seed bin reaches *)
                    val seed_reach = (is_to_c() && read_seed_flag() && is_seed_bin(bv_e, stem_len))
                    val reach = (if seed_reach then module_reach(bv_sd, len_bv_sd) else deps_nil()): [r:nat] deps(r)
                    (* dynload src/*.dats shared modules, in sorted order *)
                    fun add_src_dynloads {n,i:nat | i <= n}{r:nat} .<n - i>.
                      (es: !$F.entries(n), i: int i, n: int n,
                       eb: !$B.builder_v >> $B.builder_v,
                       limited: bool, reach: !deps(r)): void =
                      if i >= n then ()
                      else let
                        val de_sm = $A.alloc<byte>(1024)
                        val dl_sm = $F.entries_name(es, i, de_sm, 1024)
                        val is_d = has_dats_ext(de_sm, dl_sm, 1024)
                        val @(fz_dsme, bv_dsme) = $A.freeze<byte>(de_sm)
                        val wanted = (if is_d then (if limited then reached_dats(reach, bv_dsme, dl_sm) else true) else false): bool
                        val () = (if wanted then let
                            val () = bput_v(eb, "dynload \"./src/")
                            val () = copy_to_builder_v(bv_dsme, 0, dl_sm, 1024,
                              eb)
                          in bput_v(eb, "\"\n") end
                          else ())
                        val () = $A.drop<byte>(fz_dsme, bv_dsme)
                        val () = $A.free<byte>($A.thaw<byte>(fz_dsme))
                      in add_src_dynloads(es, i + 1, n, eb, limited, reach) end
                    val @(dsm_arr, dsm_arr_len) = str_into_arr("build/src")
                    val @(fz_dsm, bv_dsm) = $A.freeze<byte>(dsm_arr)
                    val () = (case+ dir_read_m(bv_dsm, dsm_arr_len) of
                      | ~$R.ok(es) => let
                          val () = add_src_dynloads(es, 0, $F.entries_count(es), entry, seed_reach, reach)
                          val () = deps_free(reach)
                        in $F.entries_free(es) end
                      | ~$R.err(_) => deps_free(reach))
                    val () = $A.drop<byte>(fz_dsm, bv_dsm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_dsm))
                    val () = bput_v(entry, "dynload \"./src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, entry)
                    val () = bput_v(entry, ".dats\"\n")
                    val () = bput_v(entry, "implement ")
                    val () = bput_v(entry, "main0 () = __BATS_main0 ()\n")
                    (* Write synthetic entry *)
                    var ep : $B.builder_v = $B.create()
                    val () = bput_v(ep, "build/_bats_entry_")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ep)
                    val () = bput_v(ep, ".dats")
                    val () = put_char_v(ep, 0)
                    val @(epa, epa_len) = $B.into_arr(ep)
                    val @(fz_ep, bv_ep) = $A.freeze<byte>(epa)
                    val () = (case+ write_settled(bv_ep, epa_len, write_file_from_builder_m(bv_ep, epa_len, entry)) of
                      | ~Settled() => ()
                      (* write_settled said why, and failed the build *)
                      | ~Failed() => ())
                    val () = $A.drop<byte>(fz_ep, bv_ep)
                    val () = $A.free<byte>($A.thaw<byte>(fz_ep))

                    (* Step 6: Run patsopt on all .dats files *)
                    (* patsopt for dep modules *)
                    val @(bm3_arr, bm3_arr_len) = str_into_arr("bats_modules")
                    val @(fz_bm3, bv_bm3) = $A.freeze<byte>(bm3_arr)
                    val bdir3 = dir_read_m(bv_bm3, bm3_arr_len)
                    val () = $A.drop<byte>(fz_bm3, bv_bm3)
                    val () = $A.free<byte>($A.thaw<byte>(fz_bm3))
                    val () = (case+ bdir3 of
                      | ~$R.ok(dd3) => let
                          fun patsopt_deps {n,i:nat | i <= n}{lph:agz} .<n - i>.
                            (dd3: !$F.entries(n), i: int i, n: int n,
                             ph: !$A.borrow(byte, lph, 12288), phlen: int): void =
                            if i >= n then ()
                            else let
                              val de = $A.alloc<byte>(1024)
                              val dlen = $F.entries_name(dd3, i, de, 1024)
                            in
                              let
                                val ddd = is_dot_or_dotdot(de, dlen, 1024)
                              in
                                if ddd then let
                                  val () = $A.free<byte>(de)
                                in patsopt_deps(dd3, i + 1, n, ph, phlen) end
                                else let
                                  val @(fz_de, bv_de) = $A.freeze<byte>(de)
                                  (* Check if package (has bats.toml) — skip namespace dirs *)
                                  var pk_b : $B.builder_v = $B.create()
                                  val () = bput_v(pk_b, "bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, pk_b)
                                  val () = bput_v(pk_b, "/bats.toml")
                                  val () = put_char_v(pk_b, 0)
                                  val @(pka, pka_len) = $B.into_arr(pk_b)
                                  val @(fz_pk, bv_pk) = $A.freeze<byte>(pka)
                                  val is_p = file_exists_m(bv_pk, pka_len)
                                  val () = $A.drop<byte>(fz_pk, bv_pk)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_pk))
                                in
                                  if ~is_p then let
                                    (* Namespace dir — iterate subdirs *)
                                    var ns_d : $B.builder_v = $B.create()
                                    val () = bput_v(ns_d, "bats_modules/")
                                    val () = copy_to_builder_v(bv_de, 0, dlen, 1024, ns_d)
                                    val () = put_char_v(ns_d, 0)
                                    val @(ns_da, ns_da_len) = $B.into_arr(ns_d)
                                    val @(fz_nsd, bv_nsd) = $A.freeze<byte>(ns_da)
                                    val ns_r = dir_read_m(bv_nsd, ns_da_len)
                                    val () = $A.drop<byte>(fz_nsd, bv_nsd)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_nsd))
                                    val () = (case+ ns_r of
                                      | ~$R.ok(nsd) => let
                                          fun patsopt_ns {n,i:nat | i <= n}{lph2:agz}{lns2:agz} .<n - i>.
                                            (nsd: !$F.entries(n), i: int i, n: int n,
                                             ph2: !$A.borrow(byte, lph2, 12288), ph2len: int,
                                             ns_name: !$A.borrow(byte, lns2, 1024), ns_len: int): void =
                                            if i >= n then ()
                                            else let
                                              val sde = $A.alloc<byte>(1024)
                                              val sel = $F.entries_name(nsd, i, sde, 1024)
                                            in let val sdd = is_dot_or_dotdot(sde, sel, 1024) in
                                                if sdd then let val () = $A.free<byte>(sde)
                                                in patsopt_ns(nsd, i + 1, n, ph2, ph2len, ns_name, ns_len) end
                                                else let
                                                  val @(fz_sde, bv_sde) = $A.freeze<byte>(sde)
                                                  (* Build paths: build/bats_modules/<ns>/<sub>/src/lib.dats *)
                                                  var po : $B.builder_v = $B.create()
                                                  val () = bput_v(po, "build/bats_modules/")
                                                  val () = copy_to_builder_v(ns_name, 0, ns_len, 1024, po)
                                                  val () = bput_v(po, "/")
                                                  val () = copy_to_builder_v(bv_sde, 0, sel, 1024, po)
                                                  val () = bput_v(po, "/src/lib_dats.c")
                                                  val () = put_char_v(po, 0)
                                                  val @(poa, po_len) = $B.into_arr(po)
                                                  val @(fz_po, bv_po) = $A.freeze<byte>(poa)
                                                  var pi : $B.builder_v = $B.create()
                                                  val () = bput_v(pi, "build/bats_modules/")
                                                  val () = copy_to_builder_v(ns_name, 0, ns_len, 1024, pi)
                                                  val () = bput_v(pi, "/")
                                                  val () = copy_to_builder_v(bv_sde, 0, sel, 1024, pi)
                                                  val () = bput_v(pi, "/src/lib.dats")
                                                  val () = put_char_v(pi, 0)
                                                  val @(pia, pi_len) = $B.into_arr(pi)
                                                  val @(fz_pi, bv_pi) = $A.freeze<byte>(pia)
                                                  (* fresh like a plain dependency's lib_dats.c (bats#254): without
                        this, patsopt ran on every dependency under a namespace
                        (bridge, dom) in every pass of every build, which made
                        its C newer than its object and ran cc on it again *)
                     val ns_fresh = let
                       var nfo : $B.builder_v = $B.create()
                       val () = bput_v(nfo, "build/bats_modules/")
                       val () = copy_to_builder_v(ns_name, 0, ns_len, 1024, nfo)
                       val () = bput_v(nfo, "/")
                       val () = copy_to_builder_v(bv_sde, 0, sel, 1024, nfo)
                       val () = bput_v(nfo, "/src/lib_dats.c")
                       val () = put_char_v(nfo, 0)
                       var nfi : $B.builder_v = $B.create()
                       val () = bput_v(nfi, "build/bats_modules/")
                       val () = copy_to_builder_v(ns_name, 0, ns_len, 1024, nfi)
                       val () = bput_v(nfi, "/")
                       val () = copy_to_builder_v(bv_sde, 0, sel, 1024, nfi)
                       val () = bput_v(nfi, "/src/lib.dats")
                       val () = put_char_v(nfi, 0)
                     in module_fresh(nfo, nfi) end
                     val rc_ns = (if ns_fresh then 0 else run_patsopt(ph2, ph2len, bv_po, po_len, bv_pi, pi_len)): int
                                                  val () = $A.drop<byte>(fz_po, bv_po)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_po))
                                                  val () = $A.drop<byte>(fz_pi, bv_pi)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_pi))
                                                  val () = ()
                                                  (* patsopt extra .dats in this sub-package *)
                                                  var peb : $B.builder_v = $B.create()
                                                  val () = bput_v(peb, "build/bats_modules/")
                                                  val () = copy_to_builder_v(ns_name, 0, ns_len, 1024, peb)
                                                  val () = bput_v(peb, "/")
                                                  val () = copy_to_builder_v(bv_sde, 0, sel, 1024, peb)
                                                  val () = bput_v(peb, "/src")
                                                  val () = put_char_v(peb, 0)
                                                  val @(pea, pel) = $B.into_arr(peb)
                                                  val @(fz_pe, bv_pe) = $A.freeze<byte>(pea)
                                                  val () = patsopt_dir_extra(bv_pe, pel, ph2, ph2len)
                                                  val () = $A.drop<byte>(fz_pe, bv_pe)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_pe))
                                                  val () = $A.drop<byte>(fz_sde, bv_sde)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_sde))
                                                in patsopt_ns(nsd, i + 1, n, ph2, ph2len, ns_name, ns_len) end
                                              end
                                            end
                                          val () = patsopt_ns(nsd, 0, $F.entries_count(nsd), ph, phlen, bv_de, dlen)
                                          val () = $F.entries_free(nsd)
                                        in end
                                      | ~$R.err(_) => ())
                                    val () = $A.drop<byte>(fz_de, bv_de)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_de))
                                  in patsopt_deps(dd3, i + 1, n, ph, phlen) end
                                  else let
                                  val pats_fresh = let
                                    var ob : $B.builder_v = $B.create()
                                    val () = bput_v(ob, "build/bats_modules/")
                                    val () = copy_to_builder_v(bv_de, 0, dlen, 1024, ob)
                                    val () = bput_v(ob, "/src/lib_dats.c")
                                    val () = put_char_v(ob, 0)
                                    var ib : $B.builder_v = $B.create()
                                    val () = bput_v(ib, "build/bats_modules/")
                                    val () = copy_to_builder_v(bv_de, 0, dlen, 1024, ib)
                                    val () = bput_v(ib, "/src/lib.dats")
                                    val () = put_char_v(ib, 0)
                                  in (if module_fresh(ob, ib) then 1 else 0): int end
                                  val () = (if pats_fresh > 0 then ()
                                  else let
                                  var po_b : $B.builder_v = $B.create()
                                  val () = bput_v(po_b, "build/bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, po_b)
                                  val () = bput_v(po_b, "/src/lib_dats.c")
                                  val () = put_char_v(po_b, 0)
                                  val @(po_a, po_len) = $B.into_arr(po_b)
                                  val @(fz_po, bv_po) = $A.freeze<byte>(po_a)
                                  var pi_b : $B.builder_v = $B.create()
                                  val () = bput_v(pi_b, "build/bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, pi_b)
                                  val () = bput_v(pi_b, "/src/lib.dats")
                                  val () = put_char_v(pi_b, 0)
                                  val @(pi_a, pi_len) = $B.into_arr(pi_b)
                                  val @(fz_pi, bv_pi) = $A.freeze<byte>(pi_a)
                                  val rc = run_patsopt(ph, phlen, bv_po, po_len, bv_pi, pi_len)
                                  val () = $A.drop<byte>(fz_po, bv_po)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_po))
                                  val () = $A.drop<byte>(fz_pi, bv_pi)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_pi))
                                  in () end)
                                  (* patsopt extra .dats files for this dep *)
                                  var pats_src_b : $B.builder_v = $B.create()
                                  val () = bput_v(pats_src_b, "build/bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, pats_src_b)
                                  val () = bput_v(pats_src_b, "/src")
                                  val () = put_char_v(pats_src_b, 0)
                                  val @(ps_a, ps_a_len) = $B.into_arr(pats_src_b)
                                  val @(fz_ps, bv_ps) = $A.freeze<byte>(ps_a)
                                  val pats_dir = dir_read_m(bv_ps, ps_a_len)
                                  val () = $A.drop<byte>(fz_ps, bv_ps)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_ps))
                                  val () = (case+ pats_dir of
                                    | ~$R.ok(d_pt) => let
                                        fun patsopt_extra
                                          {n,i:nat | i <= n}{lph2:agz}{ld3:agz} .<n - i>.
                                          (d_pt: !$F.entries(n), i: int i, n: int n,
                                           ph2: !$A.borrow(byte, lph2, 12288), ph2len: int,
                                           dep3: !$A.borrow(byte, ld3, 1024), dep3_len: int): void =
                                          if i >= n then ()
                                          else let
                                            val de3 = $A.alloc<byte>(1024)
                                            val dl3 = $F.entries_name(d_pt, i, de3, 1024)
                                          in
                                            let
                                              val is_d = has_dats_ext(de3, dl3, 1024)
                                              val is_l = is_lib_dats(de3, dl3, 1024)
                                            in
                                              if is_d then
                                                if is_l then let
                                                  val () = $A.free<byte>(de3)
                                                in patsopt_extra(d_pt, i + 1, n, ph2, ph2len, dep3, dep3_len) end
                                                else let
                                                  val stem3 = dl3 - 5
                                                  val @(fz_d3, bv_d3) = $A.freeze<byte>(de3)
                                                  (* freshness: _dats.c vs .dats *)
                                                  val pf = let
                                                    var fo : $B.builder_v = $B.create()
                                                    val () = bput_v(fo, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep3, 0, dep3_len, 1024, fo)
                                                    val () = bput_v(fo, "/src/")
                                                    val () = copy_to_builder_v(bv_d3, 0, stem3, 1024, fo)
                                                    val () = bput_v(fo, "_dats.c")
                                                    val () = put_char_v(fo, 0)
                                                    var fi : $B.builder_v = $B.create()
                                                    val () = bput_v(fi, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep3, 0, dep3_len, 1024, fi)
                                                    val () = bput_v(fi, "/src/")
                                                    val () = copy_to_builder_v(bv_d3, 0, dl3, 1024, fi)
                                                    val () = put_char_v(fi, 0)
                                                  in (if module_fresh(fo, fi) then 1 else 0): int end
                                                  val () = (if pf > 0 then ()
                                                  else let
                                                    var eo : $B.builder_v = $B.create()
                                                    val () = bput_v(eo, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep3, 0, dep3_len, 1024, eo)
                                                    val () = bput_v(eo, "/src/")
                                                    val () = copy_to_builder_v(bv_d3, 0, stem3, 1024, eo)
                                                    val () = bput_v(eo, "_dats.c")
                                                    val () = put_char_v(eo, 0)
                                                    val @(eoa, eo_len) = $B.into_arr(eo)
                                                    val @(fz_eo, bv_eo) = $A.freeze<byte>(eoa)
                                                    var ei : $B.builder_v = $B.create()
                                                    val () = bput_v(ei, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep3, 0, dep3_len, 1024, ei)
                                                    val () = bput_v(ei, "/src/")
                                                    val () = copy_to_builder_v(bv_d3, 0, dl3, 1024, ei)
                                                    val () = put_char_v(ei, 0)
                                                    val @(eia, ei_len) = $B.into_arr(ei)
                                                    val @(fz_ei, bv_ei) = $A.freeze<byte>(eia)
                                                    val rc3 = run_patsopt(ph2, ph2len, bv_eo, eo_len, bv_ei, ei_len)
                                                    val () = $A.drop<byte>(fz_eo, bv_eo)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_eo))
                                                    val () = $A.drop<byte>(fz_ei, bv_ei)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_ei))
                                                  in () end)
                                                  val () = $A.drop<byte>(fz_d3, bv_d3)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_d3))
                                                in patsopt_extra(d_pt, i + 1, n, ph2, ph2len, dep3, dep3_len) end
                                              else let
                                                val () = $A.free<byte>(de3)
                                              in patsopt_extra(d_pt, i + 1, n, ph2, ph2len, dep3, dep3_len) end
                                            end
                                          end
                                        val () = patsopt_extra(d_pt, 0, $F.entries_count(d_pt), ph, phlen, bv_de, dlen)
                                        val () = $F.entries_free(d_pt)
                                      in end
                                    | ~$R.err(_) => ())
                                  val () = $A.drop<byte>(fz_de, bv_de)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_de))
                                in patsopt_deps(dd3, i + 1, n, ph, phlen) end
                                  end (* if ~is_p *)
                              end
                            end
                          val () = patsopt_deps(dd3, 0, $F.entries_count(dd3), ph, phlen)
                          val () = $F.entries_free(dd3)
                        in end
                      | ~$R.err(_) => ())

                    (* patsopt for src/*.dats shared modules *)
                    val @(psm_arr, psm_arr_len) = str_into_arr("build/src")
                    val @(fz_psm, bv_psm) = $A.freeze<byte>(psm_arr)
                    val psm_dir = dir_read_m(bv_psm, psm_arr_len)
                    val () = $A.drop<byte>(fz_psm, bv_psm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_psm))
                    val () = (case+ psm_dir of
                      | ~$R.ok(d_psm) => let
                          fun patsopt_src_modules
                            {n,i:nat | i <= n}{lph_sm:agz} .<n - i>.
                            (d_psm: !$F.entries(n), i: int i, n: int n,
                             ph_sm: !$A.borrow(byte, lph_sm, 12288), ph_sm_len: int): void =
                            if i >= n then ()
                            else let
                              val de_psm = $A.alloc<byte>(1024)
                              val dl_psm = $F.entries_name(d_psm, i, de_psm, 1024)
                            in
                              let
                                val is_d = has_dats_ext(de_psm, dl_psm, 1024)
                              in
                                if is_d then let
                                  val stem_psm = dl_psm - 5
                                  val @(fz_dpsm, bv_dpsm) = $A.freeze<byte>(de_psm)
                                  val pf_sm = let
                                    var fo : $B.builder_v = $B.create()
                                    val () = bput_v(fo, "build/src/")
                                    val () = copy_to_builder_v(bv_dpsm, 0, stem_psm, 1024, fo)
                                    val () = bput_v(fo, "_dats.c")
                                    val () = put_char_v(fo, 0)
                                    var fi : $B.builder_v = $B.create()
                                    val () = bput_v(fi, "build/src/")
                                    val () = copy_to_builder_v(bv_dpsm, 0, dl_psm, 1024, fi)
                                    val () = put_char_v(fi, 0)
                                  in (if module_fresh(fo, fi) then 1 else 0): int end
                                  val () = (if pf_sm > 0 then ()
                                  else let
                                    var eo_sm : $B.builder_v = $B.create()
                                    val () = bput_v(eo_sm, "build/src/")
                                    val () = copy_to_builder_v(bv_dpsm, 0, stem_psm, 1024, eo_sm)
                                    val () = bput_v(eo_sm, "_dats.c")
                                    val () = put_char_v(eo_sm, 0)
                                    val @(eoa_sm, eo_sm_len) = $B.into_arr(eo_sm)
                                    val @(fz_eosm, bv_eosm) = $A.freeze<byte>(eoa_sm)
                                    var ei_sm : $B.builder_v = $B.create()
                                    val () = bput_v(ei_sm, "build/src/")
                                    val () = copy_to_builder_v(bv_dpsm, 0, dl_psm, 1024, ei_sm)
                                    val () = put_char_v(ei_sm, 0)
                                    val @(eia_sm, ei_sm_len) = $B.into_arr(ei_sm)
                                    val @(fz_eism, bv_eism) = $A.freeze<byte>(eia_sm)
                                    val rc_sm = run_patsopt(ph_sm, ph_sm_len, bv_eosm, eo_sm_len, bv_eism, ei_sm_len)
                                    val () = $A.drop<byte>(fz_eosm, bv_eosm)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_eosm))
                                    val () = $A.drop<byte>(fz_eism, bv_eism)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_eism))
                                  in () end)
                                  val () = $A.drop<byte>(fz_dpsm, bv_dpsm)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_dpsm))
                                in patsopt_src_modules(d_psm, i + 1, n, ph_sm, ph_sm_len) end
                                else let
                                  val () = $A.free<byte>(de_psm)
                                in patsopt_src_modules(d_psm, i + 1, n, ph_sm, ph_sm_len) end
                              end
                            end
                          val () = patsopt_src_modules(d_psm, 0, $F.entries_count(d_psm), ph, phlen)
                          val () = $F.entries_free(d_psm)
                        in end
                      | ~$R.err(_) => ())

                    (* patsopt for the binary *)
                    val bin_pats_fresh = let
                      var ob : $B.builder_v = $B.create()
                      val () = bput_v(ob, "build/src/bin/")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ob)
                      val () = bput_v(ob, "_dats.c")
                      val () = put_char_v(ob, 0)
                      var ib : $B.builder_v = $B.create()
                      val () = bput_v(ib, "build/src/bin/")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ib)
                      val () = bput_v(ib, ".dats")
                      val () = put_char_v(ib, 0)
                    in (if module_fresh(ob, ib) then 1 else 0): int end
                    val () = (if bin_pats_fresh > 0 then ()
                    else let
                    var po_b : $B.builder_v = $B.create()
                    val () = bput_v(po_b, "build/src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, po_b)
                    val () = bput_v(po_b, "_dats.c")
                    val () = put_char_v(po_b, 0)
                    val @(po_a, po_len) = $B.into_arr(po_b)
                    val @(fz_po, bv_po) = $A.freeze<byte>(po_a)
                    var pi_b : $B.builder_v = $B.create()
                    val () = bput_v(pi_b, "build/src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, pi_b)
                    val () = bput_v(pi_b, ".dats")
                    val () = put_char_v(pi_b, 0)
                    val @(pi_a, pi_len) = $B.into_arr(pi_b)
                    val @(fz_pi, bv_pi) = $A.freeze<byte>(pi_a)
                    val rbp = run_patsopt(ph, phlen, bv_po, po_len, bv_pi, pi_len)
                    val () = $A.drop<byte>(fz_po, bv_po)
                    val () = $A.free<byte>($A.thaw<byte>(fz_po))
                    val () = $A.drop<byte>(fz_pi, bv_pi)
                    val () = $A.free<byte>($A.thaw<byte>(fz_pi))
                    in () end)

                    (* patsopt for synthetic entry *)
                    val ent_pats_fresh = let
                      var ob : $B.builder_v = $B.create()
                      val () = bput_v(ob, "build/_bats_entry_")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ob)
                      val () = bput_v(ob, "_dats.c")
                      val () = put_char_v(ob, 0)
                      var ib : $B.builder_v = $B.create()
                      val () = bput_v(ib, "build/_bats_entry_")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ib)
                      val () = bput_v(ib, ".dats")
                      val () = put_char_v(ib, 0)
                    in (if module_fresh(ob, ib) then 1 else 0): int end
                    val () = (if ent_pats_fresh > 0 then ()
                    else let
                    var eo_b : $B.builder_v = $B.create()
                    val () = bput_v(eo_b, "build/_bats_entry_")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, eo_b)
                    val () = bput_v(eo_b, "_dats.c")
                    val () = put_char_v(eo_b, 0)
                    val @(eo_a, eo_len) = $B.into_arr(eo_b)
                    val @(fz_eo, bv_eo) = $A.freeze<byte>(eo_a)
                    var ei_b : $B.builder_v = $B.create()
                    val () = bput_v(ei_b, "build/_bats_entry_")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ei_b)
                    val () = bput_v(ei_b, ".dats")
                    val () = put_char_v(ei_b, 0)
                    val @(ei_a, ei_len) = $B.into_arr(ei_b)
                    val @(fz_ei, bv_ei) = $A.freeze<byte>(ei_a)
                    val rep = run_patsopt(ph, phlen, bv_eo, eo_len, bv_ei, ei_len)
                    val () = $A.drop<byte>(fz_eo, bv_eo)
                    val () = $A.free<byte>($A.thaw<byte>(fz_eo))
                    val () = $A.drop<byte>(fz_ei, bv_ei)
                    val () = $A.free<byte>($A.thaw<byte>(fz_ei))
                    in () end)

                    (* every patsopt job ended, so every C is in place (bats#563, keyword: patsopt jobs) *)
                    val () = patsopt_pool_drain()
                    (* Step 7: clang compile all _dats.c -- skip in a check and when --to-c *)
                    val rl = (if ~links then 0 else if has_build_err() then 1 else let
                    (* Compile deps *)
                    val @(bm4_arr, bm4_arr_len) = str_into_arr("bats_modules")
                    val @(fz_bm4, bv_bm4) = $A.freeze<byte>(bm4_arr)
                    val bdir4 = dir_read_m(bv_bm4, bm4_arr_len)
                    val () = $A.drop<byte>(fz_bm4, bv_bm4)
                    val () = $A.free<byte>($A.thaw<byte>(fz_bm4))
                    val () = (case+ bdir4 of
                      | ~$R.ok(dd4) => let
                          fun clang_deps {n,i:nat | i <= n}{lph:agz} .<n - i>.
                            (dd4: !$F.entries(n), i: int i, n: int n,
                             ph: !$A.borrow(byte, lph, 12288), phlen: int,
                             rr: profile): void =
                            if i >= n then ()
                            else let
                              val de = $A.alloc<byte>(1024)
                              val dlen = $F.entries_name(dd4, i, de, 1024)
                            in
                              let
                                val ddd = is_dot_or_dotdot(de, dlen, 1024)
                              in
                                if ddd then let
                                  val () = $A.free<byte>(de)
                                in clang_deps(dd4, i + 1, n, ph, phlen, rr) end
                                else let
                                  val @(fz_de, bv_de) = $A.freeze<byte>(de)
                                  var pk_b3 : $B.builder_v = $B.create()
                                  val () = bput_v(pk_b3, "bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, pk_b3)
                                  val () = bput_v(pk_b3, "/bats.toml")
                                  val () = put_char_v(pk_b3, 0)
                                  val @(pka3, pka3_len) = $B.into_arr(pk_b3)
                                  val @(fz_pk3, bv_pk3) = $A.freeze<byte>(pka3)
                                  val is_p3 = file_exists_m(bv_pk3, pka3_len)
                                  val () = $A.drop<byte>(fz_pk3, bv_pk3)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_pk3))
                                in
                                  if ~is_p3 then let
                                    (* Namespace dir — iterate subdirs for clang *)
                                    var ns_cd : $B.builder_v = $B.create()
                                    val () = bput_v(ns_cd, "bats_modules/")
                                    val () = copy_to_builder_v(bv_de, 0, dlen, 1024, ns_cd)
                                    val () = put_char_v(ns_cd, 0)
                                    val @(ns_cda, ns_cda_len) = $B.into_arr(ns_cd)
                                    val @(fz_nscd, bv_nscd) = $A.freeze<byte>(ns_cda)
                                    val ns_cr = dir_read_m(bv_nscd, ns_cda_len)
                                    val () = $A.drop<byte>(fz_nscd, bv_nscd)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_nscd))
                                    val () = (case+ ns_cr of
                                      | ~$R.ok(nscd) => let
                                          fun clang_ns {n,i:nat | i <= n}{lph3:agz}{lns3:agz} .<n - i>.
                                            (nscd: !$F.entries(n), i: int i, n: int n,
                                             ph3: !$A.borrow(byte, lph3, 12288), ph3len: int,
                                             ns3: !$A.borrow(byte, lns3, 1024), ns3len: int,
                                             rr3: profile): void =
                                            if i >= n then ()
                                            else let
                                              val sde = $A.alloc<byte>(1024)
                                              val sel = $F.entries_name(nscd, i, sde, 1024)
                                            in let val sdd = is_dot_or_dotdot(sde, sel, 1024) in
                                                if sdd then let val () = $A.free<byte>(sde)
                                                in clang_ns(nscd, i + 1, n, ph3, ph3len, ns3, ns3len, rr3) end
                                                else let
                                                  val @(fz_sde, bv_sde) = $A.freeze<byte>(sde)
                                                  var co : $B.builder_v = $B.create()
                                                  val () = bput_v(co, "build/bats_modules/")
                                                  val () = copy_to_builder_v(ns3, 0, ns3len, 1024, co)
                                                  val () = bput_v(co, "/")
                                                  val () = copy_to_builder_v(bv_sde, 0, sel, 1024, co)
                                                  val () = bput_v(co, "/src/lib_dats.o")
                                                  val () = put_char_v(co, 0)
                                                  val @(coa, co_len) = $B.into_arr(co)
                                                  val @(fz_co, bv_co) = $A.freeze<byte>(coa)
                                                  var ci : $B.builder_v = $B.create()
                                                  val () = bput_v(ci, "build/bats_modules/")
                                                  val () = copy_to_builder_v(ns3, 0, ns3len, 1024, ci)
                                                  val () = bput_v(ci, "/")
                                                  val () = copy_to_builder_v(bv_sde, 0, sel, 1024, ci)
                                                  val () = bput_v(ci, "/src/lib_dats.c")
                                                  val () = put_char_v(ci, 0)
                                                  val @(cia, ci_len) = $B.into_arr(ci)
                                                  val @(fz_ci, bv_ci) = $A.freeze<byte>(cia)
                                                  (* fresh like a plain dependency's object (bats#254) *)
                     val ns_cc_fresh = let
                       var nco : $B.builder_v = $B.create()
                       val () = bput_v(nco, "build/bats_modules/")
                       val () = copy_to_builder_v(ns3, 0, ns3len, 1024, nco)
                       val () = bput_v(nco, "/")
                       val () = copy_to_builder_v(bv_sde, 0, sel, 1024, nco)
                       val () = bput_v(nco, "/src/lib_dats.o")
                       val () = put_char_v(nco, 0)
                       var nci : $B.builder_v = $B.create()
                       val () = bput_v(nci, "build/bats_modules/")
                       val () = copy_to_builder_v(ns3, 0, ns3len, 1024, nci)
                       val () = bput_v(nci, "/")
                       val () = copy_to_builder_v(bv_sde, 0, sel, 1024, nci)
                       val () = bput_v(nci, "/src/lib_dats.c")
                       val () = put_char_v(nci, 0)
                     in native_object_fresh(rr3, ph3, ph3len, nco, nci) end
                     val _ = (if ns_cc_fresh then 0 else run_cc(ph3, ph3len, bv_co, co_len, bv_ci, ci_len, rr3)): int
                                                  val () = $A.drop<byte>(fz_co, bv_co)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_co))
                                                  val () = $A.drop<byte>(fz_ci, bv_ci)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_ci))
                                                  (* cc extra _dats.c in this sub-package *)
                                                  var ceb : $B.builder_v = $B.create()
                                                  val () = bput_v(ceb, "build/bats_modules/")
                                                  val () = copy_to_builder_v(ns3, 0, ns3len, 1024, ceb)
                                                  val () = bput_v(ceb, "/")
                                                  val () = copy_to_builder_v(bv_sde, 0, sel, 1024, ceb)
                                                  val () = bput_v(ceb, "/src")
                                                  val () = put_char_v(ceb, 0)
                                                  val @(cea, cel) = $B.into_arr(ceb)
                                                  val @(fz_ce, bv_ce) = $A.freeze<byte>(cea)
                                                  val () = cc_dir_extra(bv_ce, cel, ph3, ph3len, rr3)
                                                  val () = $A.drop<byte>(fz_ce, bv_ce)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_ce))
                                                  val () = $A.drop<byte>(fz_sde, bv_sde)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_sde))
                                                in clang_ns(nscd, i + 1, n, ph3, ph3len, ns3, ns3len, rr3) end
                                              end
                                            end
                                          val () = clang_ns(nscd, 0, $F.entries_count(nscd), ph, phlen, bv_de, dlen, rr)
                                          val () = $F.entries_free(nscd)
                                        in end
                                      | ~$R.err(_) => ())
                                    val () = $A.drop<byte>(fz_de, bv_de)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_de))
                                  in clang_deps(dd4, i + 1, n, ph, phlen, rr) end
                                  else let
                                  val cc_fresh = let
                                    var ob : $B.builder_v = $B.create()
                                    val () = bput_v(ob, "build/bats_modules/")
                                    val () = copy_to_builder_v(bv_de, 0, dlen, 1024, ob)
                                    val () = bput_v(ob, "/src/lib_dats.o")
                                    val () = put_char_v(ob, 0)
                                    var ib : $B.builder_v = $B.create()
                                    val () = bput_v(ib, "build/bats_modules/")
                                    val () = copy_to_builder_v(bv_de, 0, dlen, 1024, ib)
                                    val () = bput_v(ib, "/src/lib_dats.c")
                                    val () = put_char_v(ib, 0)
                                  in (if native_object_fresh(rr, ph, phlen, ob, ib)
                                      then 1 else 0): int end
                                  val () = (if cc_fresh > 0 then ()
                                  else let
                                  var co_b : $B.builder_v = $B.create()
                                  val () = bput_v(co_b, "build/bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, co_b)
                                  val () = bput_v(co_b, "/src/lib_dats.o")
                                  val () = put_char_v(co_b, 0)
                                  val @(co_a, co_len) = $B.into_arr(co_b)
                                  val @(fz_co, bv_co) = $A.freeze<byte>(co_a)
                                  var ci_b : $B.builder_v = $B.create()
                                  val () = bput_v(ci_b, "build/bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, ci_b)
                                  val () = bput_v(ci_b, "/src/lib_dats.c")
                                  val () = put_char_v(ci_b, 0)
                                  val @(ci_a, ci_len) = $B.into_arr(ci_b)
                                  val @(fz_ci, bv_ci) = $A.freeze<byte>(ci_a)
                                  var dep_note : $B.builder_v = $B.create()
                                  val () = bput_v(dep_note, "error: cc failed for dep ")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, dep_note)
                                  val () = bput_v(dep_note, "\n")
                                  val @(dna, dnl) = $B.into_arr(dep_note)
                                  val @(fz_dn, bv_dn) = $A.freeze<byte>(dna)
                                  val rc = run_cc_noted(ph, phlen, bv_co, co_len, bv_ci, ci_len, rr, bv_dn, dnl)
                                  val () = $A.drop<byte>(fz_dn, bv_dn)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_dn))
                                  val () = $A.drop<byte>(fz_co, bv_co)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_co))
                                  val () = $A.drop<byte>(fz_ci, bv_ci)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_ci))
                                  in (if rc <> 0 then let
                                    val () = set_build_err()
                                    val () = print! ("error: cc failed for dep ")
                                    val () = print_borrow(bv_de, 0, dlen, 1024)
                                  in print_newline() end else ()) end)
                                  (* compile extra _dats.c files for this dep *)
                                  var cc_src_b : $B.builder_v = $B.create()
                                  val () = bput_v(cc_src_b, "build/bats_modules/")
                                  val () = copy_to_builder_v(bv_de, 0, dlen, 1024, cc_src_b)
                                  val () = bput_v(cc_src_b, "/src")
                                  val () = put_char_v(cc_src_b, 0)
                                  val @(cs_a, cs_a_len) = $B.into_arr(cc_src_b)
                                  val @(fz_cs, bv_cs) = $A.freeze<byte>(cs_a)
                                  val cc_dir = dir_read_m(bv_cs, cs_a_len)
                                  val () = $A.drop<byte>(fz_cs, bv_cs)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_cs))
                                  val () = (case+ cc_dir of
                                    | ~$R.ok(d_cc) => let
                                        fun clang_extra
                                          {n,i:nat | i <= n}{lph2:agz}{ld4:agz} .<n - i>.
                                          (d_cc: !$F.entries(n), i: int i, n: int n,
                                           ph2: !$A.borrow(byte, lph2, 12288), ph2len: int,
                                           dep4: !$A.borrow(byte, ld4, 1024), dep4_len: int,
                                           rr2: profile): void =
                                          if i >= n then ()
                                          else let
                                            val de4 = $A.alloc<byte>(1024)
                                            val dl4 = $F.entries_name(d_cc, i, de4, 1024)
                                          in
                                            let
                                              val is_c = has_dats_c_ext(de4, dl4, 1024)
                                              val is_l = is_lib_dats_c(de4, dl4, 1024)
                                            in
                                              if is_c then
                                                if is_l then let
                                                  val () = $A.free<byte>(de4)
                                                in clang_extra(d_cc, i + 1, n, ph2, ph2len, dep4, dep4_len, rr2) end
                                                else let
                                                  val stem4 = dl4 - 7
                                                  val @(fz_d4, bv_d4) = $A.freeze<byte>(de4)
                                                  val cf = let
                                                    var fo : $B.builder_v = $B.create()
                                                    val () = bput_v(fo, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep4, 0, dep4_len, 1024, fo)
                                                    val () = bput_v(fo, "/src/")
                                                    val () = copy_to_builder_v(bv_d4, 0, stem4, 1024, fo)
                                                    val () = bput_v(fo, "_dats.o")
                                                    val () = put_char_v(fo, 0)
                                                    var fi : $B.builder_v = $B.create()
                                                    val () = bput_v(fi, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep4, 0, dep4_len, 1024, fi)
                                                    val () = bput_v(fi, "/src/")
                                                    val () = copy_to_builder_v(bv_d4, 0, dl4, 1024, fi)
                                                    val () = put_char_v(fi, 0)
                                                  in (if native_object_fresh(rr2, ph2,
                                                        ph2len, fo, fi) then 1 else 0): int end
                                                  val () = (if cf > 0 then ()
                                                  else let
                                                    var xo : $B.builder_v = $B.create()
                                                    val () = bput_v(xo, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep4, 0, dep4_len, 1024, xo)
                                                    val () = bput_v(xo, "/src/")
                                                    val () = copy_to_builder_v(bv_d4, 0, stem4, 1024, xo)
                                                    val () = bput_v(xo, "_dats.o")
                                                    val () = put_char_v(xo, 0)
                                                    val @(xoa, xo_len) = $B.into_arr(xo)
                                                    val @(fz_xo, bv_xo) = $A.freeze<byte>(xoa)
                                                    var xi : $B.builder_v = $B.create()
                                                    val () = bput_v(xi, "build/bats_modules/")
                                                    val () = copy_to_builder_v(dep4, 0, dep4_len, 1024, xi)
                                                    val () = bput_v(xi, "/src/")
                                                    val () = copy_to_builder_v(bv_d4, 0, dl4, 1024, xi)
                                                    val () = put_char_v(xi, 0)
                                                    val @(xia, xi_len) = $B.into_arr(xi)
                                                    val @(fz_xi, bv_xi) = $A.freeze<byte>(xia)
                                                    var ext_note : $B.builder_v = $B.create()
                                                    val () = bput_v(ext_note, "error: cc failed for extra ")
                                                    val () = copy_to_builder_v(bv_d4, 0, dl4, 1024, ext_note)
                                                    val () = bput_v(ext_note, "\n")
                                                    val @(ena, enl) = $B.into_arr(ext_note)
                                                    val @(fz_en, bv_en) = $A.freeze<byte>(ena)
                                                    val rc4 = run_cc_noted(ph2, ph2len, bv_xo, xo_len, bv_xi, xi_len, rr2, bv_en, enl)
                                                    val () = $A.drop<byte>(fz_en, bv_en)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_en))
                                                    val () = $A.drop<byte>(fz_xo, bv_xo)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_xo))
                                                    val () = $A.drop<byte>(fz_xi, bv_xi)
                                                    val () = $A.free<byte>($A.thaw<byte>(fz_xi))
                                                  in (if rc4 <> 0 then let
                                                    val () = set_build_err()
                                                    val () = print! ("error: cc failed for extra ")
                                                    val () = print_borrow(bv_d4, 0, dl4, 1024)
                                                  in print_newline() end else ()) end)
                                                  val () = $A.drop<byte>(fz_d4, bv_d4)
                                                  val () = $A.free<byte>($A.thaw<byte>(fz_d4))
                                                in clang_extra(d_cc, i + 1, n, ph2, ph2len, dep4, dep4_len, rr2) end
                                              else let
                                                val () = $A.free<byte>(de4)
                                              in clang_extra(d_cc, i + 1, n, ph2, ph2len, dep4, dep4_len, rr2) end
                                            end
                                          end
                                        val () = clang_extra(d_cc, 0, $F.entries_count(d_cc), ph, phlen, bv_de, dlen, rr)
                                        val () = $F.entries_free(d_cc)
                                      in end
                                    | ~$R.err(_) => ())
                                  val () = $A.drop<byte>(fz_de, bv_de)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_de))
                                in clang_deps(dd4, i + 1, n, ph, phlen, rr) end
                                  end (* if ~is_p3 *)
                              end
                            end
                          val () = clang_deps(dd4, 0, $F.entries_count(dd4), ph, phlen, rel)
                          val () = $F.entries_free(dd4)
                        in end
                      | ~$R.err(_) => ())

                    (* Compile src/*.dats shared modules *)
                    val @(csm_arr, csm_arr_len) = str_into_arr("build/src")
                    val @(fz_csm, bv_csm) = $A.freeze<byte>(csm_arr)
                    val csm_dir = dir_read_m(bv_csm, csm_arr_len)
                    val () = $A.drop<byte>(fz_csm, bv_csm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_csm))
                    val () = (case+ csm_dir of
                      | ~$R.ok(d_csm) => let
                          fun clang_src_modules
                            {n,i:nat | i <= n}{lph_cm:agz} .<n - i>.
                            (d_csm: !$F.entries(n), i: int i, n: int n,
                             ph_cm: !$A.borrow(byte, lph_cm, 12288), ph_cm_len: int,
                             rr_cm: profile): void =
                            if i >= n then ()
                            else let
                              val de_csm = $A.alloc<byte>(1024)
                              val dl_csm = $F.entries_name(d_csm, i, de_csm, 1024)
                            in
                              let
                                val is_c = has_dats_c_ext(de_csm, dl_csm, 1024)
                              in
                                if is_c then let
                                  val stem_csm = dl_csm - 7
                                  val @(fz_dcsm, bv_dcsm) = $A.freeze<byte>(de_csm)
                                  val cf_sm = let
                                    var fo : $B.builder_v = $B.create()
                                    val () = bput_v(fo, "build/src/")
                                    val () = copy_to_builder_v(bv_dcsm, 0, stem_csm, 1024, fo)
                                    val () = bput_v(fo, "_dats.o")
                                    val () = put_char_v(fo, 0)
                                    var fi : $B.builder_v = $B.create()
                                    val () = bput_v(fi, "build/src/")
                                    val () = copy_to_builder_v(bv_dcsm, 0, dl_csm, 1024, fi)
                                    val () = put_char_v(fi, 0)
                                  in (if native_object_fresh(rr_cm, ph_cm, ph_cm_len, fo, fi)
                                      then 1 else 0): int end
                                  val () = (if cf_sm > 0 then ()
                                  else let
                                    var xo_sm : $B.builder_v = $B.create()
                                    val () = bput_v(xo_sm, "build/src/")
                                    val () = copy_to_builder_v(bv_dcsm, 0, stem_csm, 1024, xo_sm)
                                    val () = bput_v(xo_sm, "_dats.o")
                                    val () = put_char_v(xo_sm, 0)
                                    val @(xoa_sm, xo_sm_len) = $B.into_arr(xo_sm)
                                    val @(fz_xosm, bv_xosm) = $A.freeze<byte>(xoa_sm)
                                    var xi_sm : $B.builder_v = $B.create()
                                    val () = bput_v(xi_sm, "build/src/")
                                    val () = copy_to_builder_v(bv_dcsm, 0, dl_csm, 1024, xi_sm)
                                    val () = put_char_v(xi_sm, 0)
                                    val @(xia_sm, xi_sm_len) = $B.into_arr(xi_sm)
                                    val @(fz_xism, bv_xism) = $A.freeze<byte>(xia_sm)
                                    var src_note : $B.builder_v = $B.create()
                                    val () = bput_v(src_note, "error: cc failed for src module ")
                                    val () = copy_to_builder_v(bv_dcsm, 0, dl_csm, 1024, src_note)
                                    val () = bput_v(src_note, "\n")
                                    val @(sna, snl) = $B.into_arr(src_note)
                                    val @(fz_sn, bv_sn) = $A.freeze<byte>(sna)
                                    val rc_csm = run_cc_noted(ph_cm, ph_cm_len, bv_xosm, xo_sm_len, bv_xism, xi_sm_len, rr_cm, bv_sn, snl)
                                    val () = $A.drop<byte>(fz_sn, bv_sn)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_sn))
                                    val () = $A.drop<byte>(fz_xosm, bv_xosm)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_xosm))
                                    val () = $A.drop<byte>(fz_xism, bv_xism)
                                    val () = $A.free<byte>($A.thaw<byte>(fz_xism))
                                  in (if rc_csm <> 0 then let
                                    val () = set_build_err()
                                    val () = print! ("error: cc failed for src module ")
                                    val () = print_borrow(bv_dcsm, 0, dl_csm, 1024)
                                  in print_newline() end else ()) end)
                                  val () = $A.drop<byte>(fz_dcsm, bv_dcsm)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_dcsm))
                                in clang_src_modules(d_csm, i + 1, n, ph_cm, ph_cm_len, rr_cm) end
                                else let
                                  val () = $A.free<byte>(de_csm)
                                in clang_src_modules(d_csm, i + 1, n, ph_cm, ph_cm_len, rr_cm) end
                              end
                            end
                          val () = clang_src_modules(d_csm, 0, $F.entries_count(d_csm), ph, phlen, rel)
                          val () = $F.entries_free(d_csm)
                        in end
                      | ~$R.err(_) => ())

                    (* WASM cc+link for wasm binaries, native cc+link otherwise *)
                    val rl = (if same_target(binary_target, Wasm()) then let
                      val _ = write_wasm_runtime_h()
                      (* the runtime header is a header of every wasm object: the digests kept
                         before bats wrote it are not its bytes (bats#550) *)
                      val () = digests_forget()
                      val _ = write_wasm_runtime_c()
                      val _ = write_wasm_stubs()
                      val wrt_rc = compile_wasm_runtime()
                      val () = (if wrt_rc <> 0 then let val () = set_build_err() in println! ("error: WASM runtime compile failed") end else ())
                      (* Compile entry _dats.c *)
                      var we_b : $B.builder_v = $B.create()
                      val () = bput_v(we_b, "build/_bats_entry_")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, we_b)
                      val () = bput_v(we_b, "_dats.c")
                      val () = put_char_v(we_b, 0)
                      val @(wea, we_len) = $B.into_arr(we_b)
                      val @(fz_we, bv_we) = $A.freeze<byte>(wea)
                      val _ = wasm_cc_file(ph, phlen, bv_we, we_len)
                      val () = $A.drop<byte>(fz_we, bv_we)
                      val () = $A.free<byte>($A.thaw<byte>(fz_we))
                      (* Compile binary _dats.c *)
                      var wb_b : $B.builder_v = $B.create()
                      val () = bput_v(wb_b, "build/src/bin/")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, wb_b)
                      val () = bput_v(wb_b, "_dats.c")
                      val () = put_char_v(wb_b, 0)
                      val @(wba, wb_len) = $B.into_arr(wb_b)
                      val @(fz_wb, bv_wb) = $A.freeze<byte>(wba)
                      val _ = wasm_cc_file(ph, phlen, bv_wb, wb_len)
                      val () = $A.drop<byte>(fz_wb, bv_wb)
                      val () = $A.free<byte>($A.thaw<byte>(fz_wb))
                      (* Build wasm-ld argv *)
                      var wl : $B.builder_v = $B.create()
                      val () = bput_v(wl, "wasm-ld") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--no-entry") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--allow-undefined") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--lto-O2") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "-z") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "stack-size=1048576") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--initial-memory=16777216") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--max-memory=268435456") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--export=bats_dynload") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--export=mainats_0_void") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--export=malloc") val () = put_char_v(wl, 0)
                      (* C functions bridge defines in its own C (not ext#)
                         that JS reaches on the instance; each ext#
                         callback is exported by name below *)
                      val () = bput_v(wl, "--export=bats_measure_set") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--export=bats_bridge_stash_set_int") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--export=bats_bridge_stash_get_int") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "--export=bats_listener_get") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "-o") val () = put_char_v(wl, 0)
                      (* Rust: out_dir/<name>.wasm, out_dir = dist/<profile> *)
                      val () = (if is_release(rel) then bput_v(wl, "dist/release/") else bput_v(wl, "dist/debug/"))
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, wl)
                      val () = bput_v(wl, ".wasm") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "build/_bats_wasm_runtime.wasm.o") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "build/_bats_entry_")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, wl)
                      val () = bput_v(wl, "_dats.wasm.o") val () = put_char_v(wl, 0)
                      val () = bput_v(wl, "build/src/bin/")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, wl)
                      val () = bput_v(wl, "_dats.wasm.o") val () = put_char_v(wl, 0)
                      val wl_argc0 = 32
                      (* Compile deps from staload chain and add .o to link *)
                      val w_cl = dep_closure(bv_sd, len_bv_sd)
                      val w_dc = put_dep_wasm_objects(w_cl, wl, 0, ph, phlen)
                      val () = deps_free(w_cl)
                      val wl_argc1 = wl_argc0 + w_dc
                      (* Compile src modules and add .o to link *)
                      val @(wsm_a, wsm_a_len) = str_into_arr("build/src")
                      val @(fz_wsma, bv_wsma) = $A.freeze<byte>(wsm_a)
                      val wsm_dr = dir_read_m(bv_wsma, wsm_a_len)
                      val () = $A.drop<byte>(fz_wsma, bv_wsma)
                      val () = $A.free<byte>($A.thaw<byte>(fz_wsma))
                      val wl_sm_cnt = (case+ wsm_dr of
                        | ~$R.ok(wsm_d) => let
                            fun wcc_sm {n,i:nat | i <= n}{lph_w:agz} .<n - i>.
                              (d: !$F.entries(n), i: int i, n: int n, lb: !$B.builder_v >> $B.builder_v,
                               c: int, ph: !$A.borrow(byte, lph_w, 12288), phlen: int): int =
                              if i >= n then c
                              else let
                                val se = $A.alloc<byte>(1024)
                                val sl = $F.entries_name(d, i, se, 1024)
                              in let
                                val isc = has_dats_c_ext(se, sl, 1024)
                              in if ~isc then let val () = $A.free<byte>(se)
                                in wcc_sm(d, i + 1, n, lb, c, ph, phlen) end
                              else let
                                val @(fz_se2, bv_se2) = $A.freeze<byte>(se)
                                var smp : $B.builder_v = $B.create()
                                val () = bput_v(smp, "build/src/")
                                val () = copy_to_builder_v(bv_se2, 0, sl, 1024, smp)
                                val () = put_char_v(smp, 0)
                                val @(smpa, smpl) = $B.into_arr(smp)
                                val @(fz_smp, bv_smp) = $A.freeze<byte>(smpa)
                                val rc = wasm_cc_file(ph, phlen, bv_smp, smpl)
                                val c2 = (if rc = 0 then let
                                  val () = copy_to_builder_v(bv_smp, 0, smpl - 2, smpl, lb)
                                  val () = bput_v(lb, "wasm.o")
                                  val () = put_char_v(lb, 0)
                                in c + 1 end else c): int
                                val () = $A.drop<byte>(fz_smp, bv_smp)
                                val () = $A.free<byte>($A.thaw<byte>(fz_smp))
                                val () = $A.drop<byte>(fz_se2, bv_se2)
                                val () = $A.free<byte>($A.thaw<byte>(fz_se2))
                              in wcc_sm(d, i + 1, n, lb, c2, ph, phlen) end
                              end
                              end
                            val sc = wcc_sm(wsm_d, 0, $F.entries_count(wsm_d), wl, 0, ph, phlen)
                            val () = $F.entries_free(wsm_d)
                          in sc end
                        | ~$R.err(_) => 0): int
                      val wl_argc2 = wl_argc1 + wl_sm_cnt
                      (* The ext# callbacks of every module linked (#222) *)
                      val x_cl = dep_closure(bv_sd, len_bv_sd)
                      val x_dc = put_dep_exports(x_cl, wl, 0)
                      val () = deps_free(x_cl)
                      val @(x_src, x_src_len) = str_into_arr("build/src")
                      val @(fz_xs, bv_xs) = $A.freeze<byte>(x_src)
                      val x_sc = put_dir_exports(bv_xs, x_src_len, 9, wl, x_dc)
                      val () = $A.drop<byte>(fz_xs, bv_xs)
                      val () = $A.free<byte>($A.thaw<byte>(fz_xs))
                      val @(x_bin, x_bin_len) = str_into_arr("build/src/bin")
                      val @(fz_xb, bv_xb) = $A.freeze<byte>(x_bin)
                      val _ = put_dir_exports(bv_xb, x_bin_len, 13, wl, x_sc)
                      val () = $A.drop<byte>(fz_xb, bv_xb)
                      val () = $A.free<byte>($A.thaw<byte>(fz_xb))
                      var mb_w1 : $B.builder_v = $B.create()
                      val () = bput_v(mb_w1, "dist")
                      val _ = run_mkdir(mb_w1)
                      var mb_w2 : $B.builder_v = $B.create()
                      val () = (if is_release(rel) then bput_v(mb_w2, "dist/release") else bput_v(mb_w2, "dist/debug"))
                      val _ = run_mkdir(mb_w2)
                      val (nul_wld | wld_exec) = $P.path_of_string_proved("wasm-ld")
                      val @(fz_wld, bv_wld) = $A.barr_freeze(wld_exec)
                      val wl_list = split_null_to_list(wl)
                      (* build-jobs: every compile ended before the link reads an object *)
                      val () = cc_pool_drain()
                      val wlr = run_cmd(nul_wld | bv_wld, wl_list)
                      val () = $A.cborrow_drop(fz_wld, bv_wld)
                      val () = $A.barr_free($A.barr_thaw(fz_wld))
                    in wlr end else let

                    (* Compile binary *)
                    val bin_cc_fresh = let
                      var ob : $B.builder_v = $B.create()
                      val () = bput_v(ob, "build/src/bin/")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ob)
                      val () = bput_v(ob, "_dats.o")
                      val () = put_char_v(ob, 0)
                      var ib : $B.builder_v = $B.create()
                      val () = bput_v(ib, "build/src/bin/")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ib)
                      val () = bput_v(ib, "_dats.c")
                      val () = put_char_v(ib, 0)
                    in (if native_object_fresh(rel, ph, phlen, ob, ib) then 1 else 0): int end
                    val () = (if bin_cc_fresh > 0 then ()
                    else let
                    var co_b : $B.builder_v = $B.create()
                    val () = bput_v(co_b, "build/src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, co_b)
                    val () = bput_v(co_b, "_dats.o")
                    val () = put_char_v(co_b, 0)
                    val @(co_a, co_len) = $B.into_arr(co_b)
                    val @(fz_co, bv_co) = $A.freeze<byte>(co_a)
                    var ci_b : $B.builder_v = $B.create()
                    val () = bput_v(ci_b, "build/src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ci_b)
                    val () = bput_v(ci_b, "_dats.c")
                    val () = put_char_v(ci_b, 0)
                    val @(ci_a, ci_len) = $B.into_arr(ci_b)
                    val @(fz_ci, bv_ci) = $A.freeze<byte>(ci_a)
                    val _ = run_cc(ph, phlen, bv_co, co_len, bv_ci, ci_len, rel)
                    val () = $A.drop<byte>(fz_co, bv_co)
                    val () = $A.free<byte>($A.thaw<byte>(fz_co))
                    val () = $A.drop<byte>(fz_ci, bv_ci)
                    val () = $A.free<byte>($A.thaw<byte>(fz_ci))
                    in end)

                    (* Compile entry *)
                    val ent_cc_fresh = let
                      var ob : $B.builder_v = $B.create()
                      val () = bput_v(ob, "build/_bats_entry_")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ob)
                      val () = bput_v(ob, "_dats.o")
                      val () = put_char_v(ob, 0)
                      var ib : $B.builder_v = $B.create()
                      val () = bput_v(ib, "build/_bats_entry_")
                      val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ib)
                      val () = bput_v(ib, "_dats.c")
                      val () = put_char_v(ib, 0)
                    in (if native_object_fresh(rel, ph, phlen, ob, ib) then 1 else 0): int end
                    val () = (if ent_cc_fresh > 0 then ()
                    else let
                    var ceo_b : $B.builder_v = $B.create()
                    val () = bput_v(ceo_b, "build/_bats_entry_")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, ceo_b)
                    val () = bput_v(ceo_b, "_dats.o")
                    val () = put_char_v(ceo_b, 0)
                    val @(ceo_a, ceo_len) = $B.into_arr(ceo_b)
                    val @(fz_ceo, bv_ceo) = $A.freeze<byte>(ceo_a)
                    var cei_b : $B.builder_v = $B.create()
                    val () = bput_v(cei_b, "build/_bats_entry_")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, cei_b)
                    val () = bput_v(cei_b, "_dats.c")
                    val () = put_char_v(cei_b, 0)
                    val @(cei_a, cei_len) = $B.into_arr(cei_b)
                    val @(fz_cei, bv_cei) = $A.freeze<byte>(cei_a)
                    val _ = run_cc(ph, phlen, bv_ceo, ceo_len, bv_cei, cei_len, rel)
                    val () = $A.drop<byte>(fz_ceo, bv_ceo)
                    val () = $A.free<byte>($A.thaw<byte>(fz_ceo))
                    val () = $A.drop<byte>(fz_cei, bv_cei)
                    val () = $A.free<byte>($A.thaw<byte>(fz_cei))
                    in end)

                    (* build-jobs: every compile ended before anything reads an object *)
                    val () = cc_pool_drain()

                    (* Step 8: Link to .new then atomic rename *)
                    var link : $B.builder_v = $B.create()
                    val () = (if is_release(rel) then
                      bput_v(link, "clang -o dist/release/")
                      else bput_v(link, "clang -o dist/debug/"))
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, link)
                    val () = bput_v(link, ".new")
                    val () = bput_v(link, " build/_bats_entry_")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, link)
                    val () = bput_v(link, "_dats.o build/src/bin/")
                    val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, link)
                    val () = bput_v(link, "_dats.o build/_bats_native_runtime.o")
                    (* Add dep .o files via staload-chain scanning *)
                    val lk_cl = dep_closure(bv_sd, len_bv_sd)
                    val () = put_dep_objects(lk_cl, link, ph, phlen)
                    val () = deps_free(lk_cl)
                    (* Link src/*.dats shared module .o files *)
                    val @(lsm_arr, lsm_arr_len) = str_into_arr("build/src")
                    val @(fz_lsm, bv_lsm) = $A.freeze<byte>(lsm_arr)
                    val lsm_dir = dir_read_m(bv_lsm, lsm_arr_len)
                    val () = $A.drop<byte>(fz_lsm, bv_lsm)
                    val () = $A.free<byte>($A.thaw<byte>(fz_lsm))
                    val () = (case+ lsm_dir of
                      | ~$R.ok(d_lsm) => let
                          fun link_src_modules {n,i:nat | i <= n} .<n - i>.
                            (d_lsm: !$F.entries(n), i: int i, n: int n, lb: !$B.builder_v >> $B.builder_v): void =
                            if i >= n then ()
                            else let
                              val de_lsm = $A.alloc<byte>(1024)
                              val dl_lsm = $F.entries_name(d_lsm, i, de_lsm, 1024)
                            in
                              let
                                val is_o = has_dats_o_ext(de_lsm, dl_lsm, 1024)
                              in
                                if is_o then let
                                  val @(fz_dlsm, bv_dlsm) = $A.freeze<byte>(de_lsm)
                                  val () = bput_v(lb, " build/src/")
                                  val () = copy_to_builder_v(bv_dlsm, 0, dl_lsm, 1024,
                                    lb)
                                  val () = $A.drop<byte>(fz_dlsm, bv_dlsm)
                                  val () = $A.free<byte>($A.thaw<byte>(fz_dlsm))
                                in link_src_modules(d_lsm, i + 1, n, lb) end
                                else let
                                  val () = $A.free<byte>(de_lsm)
                                in link_src_modules(d_lsm, i + 1, n, lb) end
                              end
                            end
                          val () = link_src_modules(d_lsm, 0, $F.entries_count(d_lsm), link)
                          val () = $F.entries_free(d_lsm)
                        in end
                      | ~$R.err(_) => ())
                    (* lto: release objects are bitcode (native_cc_argv); the linker must run LLVM's LTO plugin
                       (ld64, lld, or gold/bfd with LLVMgold.so, as clang's packages install), and a link
                       without one fails with the linker's own error, never a silent -O2 per module *)
                    val () = (if is_release(rel) then bput_v(link, " -O2 -flto=thin")
                      else bput_v(link, " -g -O0"))
                    (* Convert space-separated link command to arg_entry list *)
                    val link_argv = split_spaces_to_list(link)
                    val (nul_cce | cc_exec) = $P.path_of_string_proved("clang")
                    val @(fz_cce, bv_cce) = $A.barr_freeze(cc_exec)
                    val lr = run_cmd(nul_cce | bv_cce, link_argv)
                    val () = $A.cborrow_drop(fz_cce, bv_cce)
                    val () = $A.barr_free($A.barr_thaw(fz_cce))
                    in lr end): int
                    in rl end): int

                    val () = $A.drop<byte>(fz_sp, bv_sp)
                    val () = $A.free<byte>($A.thaw<byte>(fz_sp))
                    val () = $A.drop<byte>(fz_ss, bv_ss)
                    val () = $A.free<byte>($A.thaw<byte>(fz_ss))
                    val () = $A.drop<byte>(fz_sd, bv_sd)
                    val () = $A.free<byte>($A.thaw<byte>(fz_sd))
                    (* Rename .new to final for native builds *)
                    val () = (if ~links then ()
                    else if rl = 0 then
                      if same_target(binary_target, Native()) then let
                        var mv_src : $B.builder_v = $B.create()
                        val () = (if is_release(rel) then bput_v(mv_src, "dist/release/")
                          else bput_v(mv_src, "dist/debug/"))
                        val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, mv_src)
                        val () = bput_v(mv_src, ".new")
                        val a1 = mk_arg(mv_src)
                        var mv_dst : $B.builder_v = $B.create()
                        val () = (if is_release(rel) then bput_v(mv_dst, "dist/release/")
                          else bput_v(mv_dst, "dist/debug/"))
                        val () = copy_to_builder_v(bv_e, 0, stem_len, 1024, mv_dst)
                        val a2 = mk_arg(mv_dst)
                        var mv_n : $B.builder_v = $B.create()
                        val () = bput_v(mv_n, "mv")
                        val a0 = mk_arg(mv_n)
                        val (nul_mve | mv_exec) = $P.path_of_string_proved("mv")
                        val @(fz_mve, bv_mve) = $A.barr_freeze(mv_exec)
                        val mv_argv = $L.list_vt_cons(a0,
                          $L.list_vt_cons(a1,
                          $L.list_vt_cons(a2, $L.list_vt_nil())))
                        val _mvr = run_cmd(nul_mve | bv_mve, mv_argv)
                        val () = $A.cborrow_drop(fz_mve, bv_mve)
                        val () = $A.barr_free($A.barr_thaw(fz_mve))
                      in end else ()
                    else ())
                    val () = (if ~links then ()
                    else if has_build_err() then ()
                    else if rl = 0 then
                      if ~is_quiet() then
                        if same_target(binary_target, Wasm()) then let
                          (* Rust: "built <wasm> (wasm)" on stderr *)
                          val () = (if is_release(rel) then prerr! ("built ./dist/release/")
                            else prerr! ("built ./dist/debug/"))
                          val () = prerr_seg(bv_e, 0, stem_len, 1024)
                        in prerr! (".wasm (wasm)\n") end
                        else let
                          (* Rust: "built <exe> (<profile>)" on stderr *)
                          val () = (if is_release(rel) then prerr! ("built ./dist/release/")
                            else prerr! ("built ./dist/debug/"))
                          val () = prerr_seg(bv_e, 0, stem_len, 1024)
                        in
                          if is_release(rel) then prerr! (" (release)\n") else prerr! (" (debug)\n")
                        end
                      else ()
                    else let val () = set_build_err() in println! ("error: link failed") end)
                    val () = $A.drop<byte>(fz_e, bv_e)
                    val () = $A.free<byte>($A.thaw<byte>(fz_e))
                  in scan_bins(d, i + 1, n, ph, phlen, rel) end
                end
              end
              end
            val () = emit_bins(d2, 0, $F.entries_count(d2))
            (* every emit ends before a bin is checked (emit jobs) *)
            val () = cc_pool_drain()
            val () = scan_bins(d2, 0, $F.entries_count(d2), bv_patshome, phlen, release)
            val () = $F.entries_free(d2)
          in end
        | ~$R.err(_) => ())

      (* every emit ends before patsopt reads a .sats or .dats (emit jobs) *)
      val () = cc_pool_drain()
      (* Run patsopt on src/lib.bats if scan_src_modules preprocessed it *)
      val @(lib_d_path, lib_d_path_len) = str_into_arr("build/src/lib.dats")
      val @(fz_ldp, bv_ldp) = $A.freeze<byte>(lib_d_path)
      val lib_or = file_open_m(bv_ldp, lib_d_path_len, $F.ReadOnly(), $F.OpenExisting(), 0)
      val () = $A.drop<byte>(fz_ldp, bv_ldp)
      val () = $A.free<byte>($A.thaw<byte>(fz_ldp))
      val lib_exists = (case+ lib_or of
        | ~$R.ok(fd) => let
            val cr = $F.file_close(fd)
            val () = $R.discard<int><$F.io_error>(cr)
          in true end
        | ~$R.err(_) => false): bool
      val () = (if lib_exists then let
          var lc_b : $B.builder_v = $B.create()
          val () = bput_v(lc_b, "build/src/lib_dats.c")
          val () = put_char_v(lc_b, 0)
          val @(lib_c_out, lc_len) = $B.into_arr(lc_b)
          val @(fz_lc, bv_lc) = $A.freeze<byte>(lib_c_out)
          var ld_b : $B.builder_v = $B.create()
          val () = bput_v(ld_b, "build/src/lib.dats")
          val () = put_char_v(ld_b, 0)
          val @(lib_d_in, ld_len) = $B.into_arr(ld_b)
          val @(fz_ld, bv_ld) = $A.freeze<byte>(lib_d_in)
          (* fresh like the dependencies' lib_dats.c: a library's own is
             checked again only when its closure changed, in check and
             test mode (bats#267) *)
          val lib_fresh = let
            var fo : $B.builder_v = $B.create()
            val () = bput_v(fo, "build/src/lib_dats.c")
            val () = put_char_v(fo, 0)
            var fi : $B.builder_v = $B.create()
            val () = bput_v(fi, "build/src/lib.dats")
            val () = put_char_v(fi, 0)
          in memo_fresh_in_check(fo, fi) end
          val lrc = (if lib_fresh then 0
            else run_patsopt(bv_patshome, phlen, bv_lc, lc_len, bv_ld, ld_len)): int
          val () = $A.drop<byte>(fz_lc, bv_lc)
          val () = $A.free<byte>($A.thaw<byte>(fz_lc))
          val () = $A.drop<byte>(fz_ld, bv_ld)
          val () = $A.free<byte>($A.thaw<byte>(fz_ld))
          val () = ()
          (* The library's other modules: type-check them too, or an
             error in one only shows up in some consumer's build. *)
          val @(src_dir, src_dir_len) = str_into_arr("build/src")
          val @(fz_sd, bv_sd) = $A.freeze<byte>(src_dir)
          val () = patsopt_dir_extra(bv_sd, src_dir_len, bv_patshome, phlen)
          val () = patsopt_pool_drain()
          val () = $A.drop<byte>(fz_sd, bv_sd)
          val () = $A.free<byte>($A.thaw<byte>(fz_sd))
        in end
        else ())

      (* --to-c: copy C files and generate Makefile *)
      val () = (if is_to_c() then if ~is_to_c_done() then let
        val () = set_to_c_done(true)
        val () = (
              if tclen > 0 then let
                (* mkdir target *)
                var md : $B.builder_v = $B.create()
                val () = copy_to_builder_v(to_c, 0, tclen, 4096, md)
                val _ = run_mkdir(md)
                (* cp -r build/ <target>/ — copy all C files *)
                val (nul_cpe | cp_exec) = $P.path_of_string_proved("cp")
                val @(fz_cpe, bv_cpe) = $A.barr_freeze(cp_exec)
                var cpa1 = $B.create() val () = bput_v(cpa1, "cp")
                var cpa2 = $B.create() val () = bput_v(cpa2, "-r")
                var cpa3 = $B.create() val () = bput_v(cpa3, "build/.")
                var cpa4 = $B.create()
                val () = copy_to_builder_v(to_c, 0, tclen, 4096, cpa4)
                val () = bput_v(cpa4, "/")
                val cp_argv = $L.list_vt_cons(mk_arg(cpa1), $L.list_vt_cons(mk_arg(cpa2),
                  $L.list_vt_cons(mk_arg(cpa3), $L.list_vt_cons(mk_arg(cpa4),
                  $L.list_vt_nil()))))
                val _ = run_cmd(nul_cpe | bv_cpe, cp_argv)
                val () = $A.cborrow_drop(fz_cpe, bv_cpe)
                val () = $A.barr_free($A.barr_thaw(fz_cpe))
                (* but not the other targets' and modes' caches (cache_swap):
                   only this build's C, and not the runtime header a check
                   compiled it against (build/.bats_seed, bats#624): the seed
                   writes its own header below *)
                val (nul_rme | rm_exec) = $P.path_of_string_proved("rm")
                val @(fz_rme, bv_rme) = $A.barr_freeze(rm_exec)
                var rma1 = $B.create() val () = bput_v(rma1, "rm")
                var rma2 = $B.create() val () = bput_v(rma2, "-rf")
                var rma3 = $B.create()
                val () = copy_to_builder_v(to_c, 0, tclen, 4096, rma3)
                val () = bput_v(rma3, "/.stash")
                var rma4 = $B.create()
                val () = copy_to_builder_v(to_c, 0, tclen, 4096, rma4)
                val () = bput_v(rma4, "/.bats_seed")
                val rm_argv = $L.list_vt_cons(mk_arg(rma1), $L.list_vt_cons(mk_arg(rma2),
                  $L.list_vt_cons(mk_arg(rma3), $L.list_vt_cons(mk_arg(rma4), $L.list_vt_nil()))))
                val _ = run_cmd(nul_rme | bv_rme, rm_argv)
                val () = $A.cborrow_drop(fz_rme, bv_rme)
                val () = $A.barr_free($A.barr_thaw(fz_rme))
                (* a seed project keeps only what its seed bin reaches (bats#756; keyword: runtime-header) *)
                val () = (if read_seed_flag() then purge_to_c(to_c, tclen) else ())
                (* Generate Makefile *)
                var mf : $B.builder_v = $B.create()
                (* The C is compiled with bats's own runtime header and not ATS2's
                   (write_native_runtime_h), so the compiler is built from this
                   directory with no ATS2 on the machine; PATSHOME is for running
                   patsopt only (bats#283) *)
                val _ = write_native_runtime_h(to_c, tclen)
                val () = bput_v(mf, "CC ?= cc\n")
                val () = bput_v(mf, "ATSFLAGS := -D_ATS_CCOMP_HEADER_NONE_ -D_ATS_CCOMP_EXCEPTION_NONE_ -D_ATS_CCOMP_PRELUDE_NONE_ -D_ATS_CCOMP_RUNTIME_NONE_ -include _bats_native_runtime.h -I_bats_native_stubs\n\n")
                (* the dependencies are -O1 in a debug build, the own modules -O0 (bats#328) *)
                val () = bput_v(mf, "./bats_modules/%_debug.o: ./bats_modules/%.c\n\t$(CC) -c -o $@ $< -g -O1 $(ATSFLAGS)\n\n")
                val () = bput_v(mf, "%_debug.o: %.c\n\t$(CC) -c -o $@ $< -g -O0 $(ATSFLAGS)\n\n")
                val () = bput_v(mf, "%_release.o: %.c\n\t$(CC) -c -o $@ $< -O2 $(ATSFLAGS)\n\n")
                val () = bput_v(mf, "SRCS := $(shell find . -name '*_dats.c') _bats_native_runtime.c\n")
                val () = bput_v(mf, "DEBUG_OBJS := $(SRCS:.c=_debug.o)\n")
                val () = bput_v(mf, "RELEASE_OBJS := $(SRCS:.c=_release.o)\n\n")
                (* modules from an archive: only those the entry reaches link, not a deleted one's C (bats#790) *)
                val () = bput_v(mf, "# Modules from an archive: only those the entry reaches link, not a deleted module's C (bats#790)\n")
                val () = bput_v(mf, "LINKED := _bats_entry_% _bats_native_runtime_%\n\n")
                val () = bput_v(mf, "all: debug/bats release/bats\n\n")
                val () = bput_v(mf, "debug/bats: $(DEBUG_OBJS)\n\tmkdir -p debug\n\trm -f debug/modules.a\n\t$(AR) rcs debug/modules.a $(filter-out $(LINKED),$^)\n\t$(CC) -o $@ $(filter $(LINKED),$^) debug/modules.a -g -O0\n\n")
                val () = bput_v(mf, "release/bats: $(RELEASE_OBJS)\n\tmkdir -p release\n\trm -f release/modules.a\n\t$(AR) rcs release/modules.a $(filter-out $(LINKED),$^)\n\t$(CC) -o $@ $(filter $(LINKED),$^) release/modules.a -O2\n\n")
                (* make install: the compiler beside the ATS2 toolchain
                   bats keeps in ~/.bats, so ~/.bats/bin on PATH, once, is
                   all a machine needs (bats-lang/bats#250) *)
                val () = bput_v(mf, "PREFIX ?= $(HOME)/.bats\n\n")
                val () = bput_v(mf, "install: release/bats\n\tmkdir -p $(PREFIX)/bin\n\tcp release/bats $(PREFIX)/bin/bats.new\n\tmv -f $(PREFIX)/bin/bats.new $(PREFIX)/bin/bats\n\n")
                val () = bput_v(mf, "clean:\n\trm -f *.o\n\trm -rf debug release\n")
                var mfp : $B.builder_v = $B.create()
                val () = copy_to_builder_v(to_c, 0, tclen, 4096, mfp)
                val () = bput_v(mfp, "/Makefile")
                val () = put_char_v(mfp, 0)
                val @(mfpa, mfpa_len) = $B.into_arr(mfp)
                val @(fz_mfp, bv_mfp) = $A.freeze<byte>(mfpa)
                val manifest_kept = (case+ write_settled(bv_mfp, mfpa_len, write_file_from_builder_m(bv_mfp, mfpa_len, mf)) of
                  | ~Settled() => true
                  | ~Failed() => false): bool
                val () = $A.drop<byte>(fz_mfp, bv_mfp)
                val () = $A.free<byte>($A.thaw<byte>(fz_mfp))
                (* "generated" is said only of a Makefile that was written *)
                val () = (if manifest_kept && ~is_quiet() then println! ("  to-c: generated") else ())
              in end
              else ())
      in end else () else ())

      val () = $A.drop<byte>(fz_patshome, bv_patshome)
      val () = $A.free<byte>($A.thaw<byte>(fz_patshome))
    in end
    end
  end
end

$UNITTEST.run(native) begin

(* dependency tests: buf[at, at + n) is the bytes of a *)
fun copy_words {l,la:agz}{cap:pos}{n:nat | n <= cap}{at:nat | at + n <= 8192}{i:nat | i <= n} .<n - i>.
  (buf: !$A.arr(byte, l, 8192), a: !$A.borrow(byte, la, cap), at: int at, n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(buf, at + i, $A.read<byte>(a, i))
  in copy_words(buf, a, at, n, i + 1) end

(* dependency tests: the owner read from words[0, n) after an argv[0]; words that do not fit the child's 8192
   bytes are read back as the other owner than asked, so both tests fail *)
fn owner_of_copy {la:agz}{cap:pos}{n:nat | n <= cap}
  (words: !$A.borrow(byte, la, cap), n: int n, asked: module_owner): module_owner =
  if n + 2 > 8192 then (case+ asked of ProjectModule() => DependencyModule() | DependencyModule() => ProjectModule())
  else let
    val buf = $A.alloc<byte>(8192)
    val () = $A.set<byte>(buf, 0, $A.int2byte(98))
    val () = copy_words(buf, words, 2, n, 0)
    val read = owner_of_words(buf, n + 2)
    val () = $A.free<byte>(buf)
  in read end

(* dependency tests: the owner a child emit reads from the words emit_words made for owner *)
fn owner_read_back (owner: module_owner): module_owner = let
  val path = $A.alloc<byte>(2)
  val () = $A.set<byte>(path, 0, $A.int2byte(120))
  val @(frozen, source) = $A.freeze<byte>(path)
  val sats = $A.dup<byte>(frozen, source)
  val dats = $A.dup<byte>(frozen, source)
  val made = emit_words(source, 2, sats, 2, dats, 2, Native(), owner, false)
  val () = $A.drop<byte>(frozen, source)
  val () = $A.drop<byte>(frozen, sats)
  val () = $A.drop<byte>(frozen, dats)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val @(words, n) = $B.into_arr(made)
  val @(frozen_words, borrowed_words) = $A.freeze<byte>(words)
  val read = owner_of_copy(borrowed_words, n, owner)
  val () = $A.drop<byte>(frozen_words, borrowed_words)
  val () = $A.free<byte>($A.thaw<byte>(frozen_words))
in read end

fn test_child_emits_a_dependency_module_as_one (): bool =
  case+ owner_read_back(DependencyModule()) of
  | DependencyModule() => true
  | ProjectModule() => false

fn test_child_emits_a_project_module_as_one (): bool =
  case+ owner_read_back(ProjectModule()) of
  | ProjectModule() => true
  | DependencyModule() => false

end
