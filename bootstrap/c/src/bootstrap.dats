staload "./bootstrap.sats" staload _ = "./bats_instances/bootstrap.dats"
staload BATS_SELF = "./bootstrap.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "file/src/lib.dats" staload _ = "file/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* bootstrap -- bats _bootstrap <repository> [<out>]: bootstrap/c, the C seed of the
   compiler, made from the sources and normalized so it is byte-identical on every
   machine (bats-lang/bats#665; keyword: bootstrap-seed). Internal: not in bats's usage. *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload F = "file/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "pins.sats" staload _ = "bats_instances/pins.dats"
staload "cache.sats" staload _ = "bats_instances/cache.dats"
staload "lock.sats" staload _ = "bats_instances/lock.dats"
staload "merge_proof.sats" staload _ = "bats_instances/merge_proof.dats"

(* ------------------------------------------------------------------ *)
(* Names (keyword: bootstrap-seed) *)

(* Whether s is e[off, off + |s|) *)
fun name_from {le:agz}{sn:nat}{i:nat | i <= sn} .<sn - i>.
  (e: !$A.borrow(byte, le, 1024), off: pos_t, s: string sn, sl: int sn, i: int i): bool =
  if i >= sl then true
  else if peek(e, off + i, 1024) <> char2int0(string_get_at(s, i)) then false
  else name_from(e, off, s, sl, i + 1)

(* Whether the name e[0, el) is s *)
fn name_is {le:agz}{sn:nat} (e: !$A.borrow(byte, le, 1024), el: pos_t, s: string sn): bool = let
  val sl = g1u2i(string1_length(s))
in el = sl && name_from(e, 0, s, sl, 0) end

(* Whether the name e[0, el) ends with s *)
fn name_ends {le:agz}{sn:nat} (e: !$A.borrow(byte, le, 1024), el: pos_t, s: string sn): bool = let
  val sl = g1u2i(string1_length(s))
in el >= sl && name_from(e, el - sl, s, sl, 0) end

(* Whether the name e[0, el) starts with s *)
fn name_starts {le:agz}{sn:nat} (e: !$A.borrow(byte, le, 1024), el: pos_t, s: string sn): bool = let
  val sl = g1u2i(string1_length(s))
in el >= sl && name_from(e, 0, s, sl, 0) end

(* What a build leaves at the top of its C that is a record of this machine or this
   checkout, not of the sources: the shared cache's working files, each module key's
   files, patsopt's stdout (one file for each of its jobs' slots, bats#563), the stamp and its listings, and what validation judged *)
fn machine_record {le:agz} (e: !$A.borrow(byte, le, 1024), el: pos_t): bool =
  name_is(e, el, ".sats_changed") || name_is(e, el, ".bats_toolchain") || name_is(e, el, ".bats_depgen")
  || name_is(e, el, ".bats_names") || name_is(e, el, ".bats_graph") || name_is(e, el, ".bats_dg")
  || name_starts(e, el, ".patsopt_stdout") || name_is(e, el, ".bats_stamp") || name_is(e, el, ".bats_stamp.new")
  || name_is(e, el, ".bats_cc") || name_is(e, el, ".bats_libs") || name_is(e, el, ".bats_link")
  || name_is(e, el, ".bats_valid")

(* What a build leaves anywhere that the seed's Makefile uses none of: objects, their keys
   (which hash patsopt's raw C, naming this machine's paths) and depfiles *)
fn build_record {le:agz} (e: !$A.borrow(byte, le, 1024), el: pos_t): bool =
  name_ends(e, el, ".o") || name_ends(e, el, ".key") || name_ends(e, el, ".o.d")

(* Whether the file is text the normalization reads: C, .dats and .sats *)
fn normalized_name {le:agz} (e: !$A.borrow(byte, le, 1024), el: pos_t): bool =
  name_ends(e, el, ".c") || name_ends(e, el, ".dats") || name_ends(e, el, ".sats")

(* ------------------------------------------------------------------ *)
(* The normalization (keyword: bootstrap-seed) *)

(* The index after the line feed that ends the line at i, or n *)
fun past_line {lc:agz}{m:pos}{i:nat | i < m} .<m - i>.
  (c: !$A.borrow(byte, lc, m), i: int i, n: pos_t, m: int m): [r:int | i < r; r <= m] int r =
  if i + 1 >= m then i + 1
  else if i + 1 >= n then i + 1
  else if peek(c, i, m) = 10 then i + 1
  else past_line(c, i + 1, n, m)

(* s[i, sl) written to bw, the first error stopping it *)
fun put_text {sn:nat}{i:nat | i <= sn} .<sn - i>.
  (bw: !$F.buf_writer, s: string sn, sl: int sn, i: int i): write_result =
  if i >= sl then Wrote()
  else (case+ $F.buf_write_byte(bw, char2int0(string_get_at(s, i))) of
    | ~$R.ok(_) => put_text(bw, s, sl, i + 1)
    | ~$R.err(e) => NotWritten(e))

(* c[i, n) written to bw, the first error stopping it: a line that starts with patsopt's
   time line (stamp) is left out with its line feed, the mangled root and the root are
   left out, and the ATS2 home is written $(PATSHOME); the rest is copied. At each byte
   the mangled root is tried first, then the root, then the home, the order the old
   script's sed applied them in *)
fun put_seed {lc,ls,lr,lm,lh:agz}{m,ns,nr,nm,nh:pos}
  {qs:nat | qs <= ns}{qr:nat | qr <= nr}{qm:nat | qm <= nm}{qh:nat | qh <= nh}
  {ps:pos | ps <= qs}{pr:pos | pr <= qr}{pm:pos | pm <= qm}{ph:pos | ph <= qh}{i:nat} .<max(m - i, 0)>.
  (c: !$A.borrow(byte, lc, m), i: int i, n: pos_t, m: int m,
   stamp: !$A.borrow(byte, ls, ns), ps: int ps, qs: int qs,
   root: !$A.borrow(byte, lr, nr), pr: int pr, qr: int qr,
   mangled: !$A.borrow(byte, lm, nm), pm: int pm, qm: int qm,
   home: !$A.borrow(byte, lh, nh), ph: int ph, qh: int qh,
   bw: !$F.buf_writer): write_result =
  if i >= n then Wrote()
  else if i >= m then Wrote()
  else if (i = 0 || peek(c, i - 1, m) = 10) && pattern_at(c, i, n, m, stamp, ps, qs) then
    put_seed(c, past_line(c, i, n, m), n, m, stamp, ps, qs, root, pr, qr, mangled, pm, qm, home, ph, qh, bw)
  else if pattern_at(c, i, n, m, mangled, pm, qm) then
    put_seed(c, i + pm, n, m, stamp, ps, qs, root, pr, qr, mangled, pm, qm, home, ph, qh, bw)
  else if pattern_at(c, i, n, m, root, pr, qr) then
    put_seed(c, i + pr, n, m, stamp, ps, qs, root, pr, qr, mangled, pm, qm, home, ph, qh, bw)
  else if pattern_at(c, i, n, m, home, ph, qh) then
    (case+ put_text(bw, "$(PATSHOME)", 11, 0) of
     | ~Wrote() => put_seed(c, i + ph, n, m, stamp, ps, qs, root, pr, qr, mangled, pm, qm, home, ph, qh, bw)
     | ~NotWritten(e) => NotWritten(e)
     | ~WriteTooLarge() => WriteTooLarge())
  else (case+ $F.buf_write_byte(bw, byte2int0($A.read<byte>(c, i))) of
    | ~$R.ok(_) => put_seed(c, i + 1, n, m, stamp, ps, qs, root, pr, qr, mangled, pm, qm, home, ph, qh, bw)
    | ~$R.err(e) => NotWritten(e))

(* The patterns, frozen: stamp, root, mangled root, home (keyword: bootstrap-seed) *)
datavtype patterns =
  | {ls,lr,lm,lh:agz}{ns,nr,nm,nh:pos}{qs:nat | qs <= ns}{qr:nat | qr <= nr}{qm:nat | qm <= nm}{qh:nat | qh <= nh}
    {ps:pos | ps <= qs}{pr:pos | pr <= qr}{pm:pos | pm <= qm}{ph:pos | ph <= qh}
    Patterns of ($A.arr(byte, ls, ns), int ps, int qs, $A.arr(byte, lr, nr), int pr, int qr,
                 $A.arr(byte, lm, nm), int pm, int qm, $A.arr(byte, lh, nh), int ph, int qh)

fn patterns_free (p: patterns): void = let
  val+ ~Patterns(s, _, _, r, _, _, g, _, _, h, _, _) = p
  val () = $A.free<byte>(s)
  val () = $A.free<byte>(r)
  val () = $A.free<byte>(g)
in $A.free<byte>(h) end

(* The file at s[0, sm) written normalized to d[0, dm); false after saying why *)
fn normalize_file {ls,ld:agz}{ns:pos}{nd:pos}{sm:nat | sm <= ns; sm <= 524288}{dm:nat | dm <= nd; dm <= 524288}
  (s: !$A.borrow(byte, ls, ns), sm: int sm, d: !$A.borrow(byte, ld, nd), dm: int dm, pats: !patterns): bool =
  case+ read_whole_m(s, sm) of
  | ~whole_err(_) => let
      val () = prerr! ("error: bats _bootstrap: cannot read '")
      val () = prerr_seg(s, 0, sm, sm)
      val () = prerr! ("'\n")
    in false end
  | ~whole_ok(ar, piece, m, n) => let
      val @(fz_c, bv_c) = $A.freeze<byte>(piece)
      val+ @Patterns(sa, ps, qs, ra, pr, qr, ga, pm, qm, ha, ph, qh) = pats
      val @(fz_s, bv_s) = $A.freeze<byte>(sa)
      val @(fz_r, bv_r) = $A.freeze<byte>(ra)
      val @(fz_g, bv_g) = $A.freeze<byte>(ga)
      val @(fz_h, bv_h) = $A.freeze<byte>(ha)
      val written = (case+ file_open_m(d, dm, $F.WriteOnly(), $F.CreateOrTruncate(), 420) of
        | ~$R.ok(fd) => let
            val bw = $F.buf_writer_create(fd)
            val r = put_seed(bv_c, 0, n, m, bv_s, ps, qs, bv_r, pr, qr, bv_g, pm, qm, bv_h, ph, qh, bw)
          in writer_close(bw, r) end
        | ~$R.err(e) => NotWritten(e)): write_result
      val () = $A.drop<byte>(fz_s, bv_s)
      val () = sa := $A.thaw<byte>(fz_s)
      val () = $A.drop<byte>(fz_r, bv_r)
      val () = ra := $A.thaw<byte>(fz_r)
      val () = $A.drop<byte>(fz_g, bv_g)
      val () = ga := $A.thaw<byte>(fz_g)
      val () = $A.drop<byte>(fz_h, bv_h)
      val () = ha := $A.thaw<byte>(fz_h)
      prval () = fold@(pats)
      val () = $A.drop<byte>(fz_c, bv_c)
      val () = whole_free(ar, $A.thaw<byte>(fz_c))
    in
      case+ write_settled(d, dm, written) of
      | ~Settled() => true
      | ~Failed() => false
    end

(* ------------------------------------------------------------------ *)
(* The walk (keyword: bootstrap-seed) *)

(* Says that the path p[0, pm) could not be copied or made *)
fn walk_error {lp:agz}{np:pos}{pm:nat | pm <= np} (what: string, p: !$A.borrow(byte, lp, np), pm: int pm): void = let
  val () = prerr! ("error: bats _bootstrap: ", what, " '")
  val () = prerr_seg(p, 0, pm, pm)
in prerr! ("'\n") end

(* Entries i.. of the directory at s[0, sl) put into d[0, dl): a build's record of this
   machine left out (at the top, machine_record; anywhere, build_record), a directory
   walked, a C, .dats or .sats normalized, any other file copied. false after saying
   why. f bounds the depth still allowed, far past what a path can reach (lock.bats's
   copy_tree) *)
fun seed_entries {n,i:nat | i <= n}{ls,ld:agz}{ns:pos}{sl:nat | sl <= ns; sl <= 524288}{nd:pos}{dl:nat | dl <= nd; dl <= 524288}{f:nat} .<f, 0, n - i>.
  (dir: !$F.entries(n), i: int i, n: int n, s: !$A.borrow(byte, ls, ns), sl: int sl,
   d: !$A.borrow(byte, ld, nd), dl: int dl, top: bool, pats: !patterns, f: int f): bool =
  if i >= n then true
  else let
    val e = $A.alloc<byte>(1024)
    val el = $F.entries_name(dir, i, e, 1024)
    val @(fz_e, bv_e) = $A.freeze<byte>(e)
    val @(ca, cl) = child_path(s, sl, bv_e, el)
    val @(da, dl2) = child_path(d, dl, bv_e, el)
    val @(fz_c, bv_c) = $A.freeze<byte>(ca)
    val @(fz_d, bv_d) = $A.freeze<byte>(da)
    val dots = name_is(bv_e, el, ".") || name_is(bv_e, el, "..")
    val is_dir = (if dots then false else is_directory(bv_c, cl)): bool
    val ok = (if dots then true
      else if top && machine_record(bv_e, el) then true
      else if build_record(bv_e, el) then true
      else if is_dir then (if f > 0 then seed_tree(bv_c, cl, bv_d, dl2, false, pats, f - 1)
        else let val () = walk_error("a directory is deeper than the walk goes:", bv_c, cl) in false end)
      else if normalized_name(bv_e, el) then normalize_file(bv_c, cl, bv_d, dl2, pats)
      else if copy_file(bv_c, cl, bv_d, dl2) then true
      else let val () = walk_error("cannot copy", bv_c, cl) in false end): bool
    val () = $A.drop<byte>(fz_d, bv_d)
    val () = $A.free<byte>($A.thaw<byte>(fz_d))
    val () = $A.drop<byte>(fz_c, bv_c)
    val () = $A.free<byte>($A.thaw<byte>(fz_c))
    val () = $A.drop<byte>(fz_e, bv_e)
    val () = $A.free<byte>($A.thaw<byte>(fz_e))
  in
    if ok then seed_entries(dir, i + 1, n, s, sl, d, dl, top, pats, f) else false
  end

(* The directory s[0, sl) put into d[0, dl), which is made *)
and seed_tree {ls,ld:agz}{ns:pos}{sl:nat | sl <= ns; sl <= 524288}{nd:pos}{dl:nat | dl <= nd; dl <= 524288}{f:nat} .<f, 1, 0>.
  (s: !$A.borrow(byte, ls, ns), sl: int sl,
   d: !$A.borrow(byte, ld, nd), dl: int dl, top: bool, pats: !patterns, f: int f): bool =
  case+ file_mkdir_m(d, dl, 493) of
  | ~$R.err(_) => let val () = walk_error("cannot make the directory", d, dl) in false end
  | ~$R.ok(_) =>
    (case+ dir_read_m(s, sl) of
     | ~$R.err(_) => let val () = walk_error("cannot list", s, sl) in false end
     | ~$R.ok(dir) => let
         val ok = seed_entries(dir, 0, $F.entries_count(dir), s, sl, d, dl, top, pats, f)
         val () = $F.entries_free(dir)
       in ok end)

(* ------------------------------------------------------------------ *)
(* Running the steps (keyword: bootstrap-seed) *)

(* An argument of the text in b[0, k) *)
fn text_arg {lb:agz}{nb:pos}{k:nat | k <= nb} (b: !$A.borrow(byte, lb, nb), k: int k): $P.arg_entry = let
  var a : $B.builder_v = $B.create()
  val () = copy_to_builder_v(b, 0, k, k, a)
in mk_arg(a) end

(* An argument of the text in b[0, k) and s after it *)
fn text_with_arg {lb:agz}{nb:pos}{k:nat | k <= nb}{sn:nat} (b: !$A.borrow(byte, lb, nb), k: int k, s: string sn): $P.arg_entry = let
  var a : $B.builder_v = $B.create()
  val () = copy_to_builder_v(b, 0, k, k, a)
  val () = bput_v(a, s)
in mk_arg(a) end

(* Runs the program named in exe and waits; true when it exited 0. Its stdout is
   dropped, its stdin and stderr are this process's; extra's NAME=VALUE are added
   to its environment *)
fn program_ok (exe: $B.builder_v, argv: $L.listv($P.arg_entry), extra: $L.listv($P.arg_entry)): bool = let
  val (nul | exec, _) = $P.path_of_builder_proved(exe)
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  val spawned = spawn_child_with(nul | bv_x, argv, extra, $P.inherit(), $P.dev_null(), $P.inherit())
  val ok = (case+ spawned of
    | ~$R.ok(pipes) => let
        val+ ~$P.spawn_pipes_mk(child, stdin_end, stdout_end, stderr_end) = pipes
        val () = $P.pipe_end_close(stdin_end)
        val () = $P.pipe_end_close(stdout_end)
        val () = $P.pipe_end_close(stderr_end)
      in
        (case+ $P.child_wait_outcome(child) of
          | ~$P.child_exited(status) => status = 0
          | ~$P.child_signaled(_) => false
          | ~$P.child_wait_failed(_) => false
          | ~$P.child_wait_unexpected(_) => false)
      end
    | ~$R.err(_) => false): bool
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in ok end

(* A program named by a string *)
fn named_program {sn:nat} (name: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, name)
in b end

(* The directory the temporary one is made in, appended to out: BATS_KEPT_DIR, else
   TMPDIR, else /tmp (tests/keep-on-fail.sh's) *)
fn kept_base (out: !$B.builder_v >> $B.builder_v): void =
  if env_value("BATS_KEPT_DIR", out) then ()
  else if env_value("TMPDIR", out) then ()
  else bput_v(out, "/tmp")

(* A new directory bats-tmp.XXXXXX made by mktemp -d in kept_base, appended to out;
   false when it cannot be made *)
fn make_temp (out: !$B.builder_v >> $B.builder_v): bool = let
  var base : $B.builder_v = $B.create()
  val () = kept_base(base)
  val @(ba, bl) = $B.into_arr(base)
  val @(fz_b, bv_b) = $A.freeze<byte>(ba)
  val made = program_ok(named_program("mkdir"), word("mkdir", word("-p", $L.list_vt_cons(text_arg(bv_b, bl), $L.list_vt_nil()))), $L.list_vt_nil())
  val (nul_x | exec) = $P.path_of_string_proved("mktemp")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  val cap = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_x | bv_x,
    word("mktemp", word("-d", $L.list_vt_cons(text_with_arg(bv_b, bl, "/bats-tmp.XXXXXX"), $L.list_vt_nil()))), cap)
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
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
  val @(fz_o, bv_o) = $A.freeze<byte>(cap)
  val stop = (if k > 0 then (if peek(bv_o, k - 1, 4096) = 10 then k - 1 else k) else 0): int
  val () = (if made && stop > 0 then copy_to_builder_v(bv_o, 0, stop, 4096, out) else ())
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
in made && stop > 0 end

(* The patterns of this machine: patsopt's time line, the project's directory and the
   same mangled, each followed by '/', and the ATS2 home (PATSHOME, else
   ~/.bats/ats2); none when the directory cannot be had *)
fn machine_patterns (): $R.option(patterns) = let
  var stamp : $B.builder_v = $B.create()
  val () = bput_v(stamp, "** The starting compilation time is:")
  var root : $B.builder_v = $B.create()
  val known = project_dir(root)
  val () = bput_v(root, "/")
  val @(ra, rl) = $B.into_arr(root)
  val @(fz_r, bv_r) = $A.freeze<byte>(ra)
  var mangled : $B.builder_v = $B.create()
  val () = mangle_path(bv_r, rl, mangled)
  val () = $A.drop<byte>(fz_r, bv_r)
  val ra = $A.thaw<byte>(fz_r)
  var home : $B.builder_v = $B.create()
  val () = (if env_value("PATSHOME", home) then ()
    else let
      val _ = env_value("HOME", home)
    in bput_v(home, "/.bats/ats2") end)
  val @(sa, sl) = $B.into_arr(stamp)
  val @(ga, gl) = $B.into_arr(mangled)
  val @(ha, hl) = $B.into_arr(home)
in
  if ~known then let
    val () = $A.free<byte>(sa) val () = $A.free<byte>(ra)
    val () = $A.free<byte>(ga) val () = $A.free<byte>(ha)
  in $R.none() end
  else if sl <= 0 then let
    val () = $A.free<byte>(sa) val () = $A.free<byte>(ra)
    val () = $A.free<byte>(ga) val () = $A.free<byte>(ha)
  in $R.none() end
  else if rl <= 1 then let
    val () = $A.free<byte>(sa) val () = $A.free<byte>(ra)
    val () = $A.free<byte>(ga) val () = $A.free<byte>(ha)
  in $R.none() end
  else if gl <= 0 then let
    val () = $A.free<byte>(sa) val () = $A.free<byte>(ra)
    val () = $A.free<byte>(ga) val () = $A.free<byte>(ha)
  in $R.none() end
  else if hl <= 0 then let
    val () = $A.free<byte>(sa) val () = $A.free<byte>(ra)
    val () = $A.free<byte>(ga) val () = $A.free<byte>(ha)
  in $R.none() end
  else $R.some(Patterns(sa, sl, sl, ra, rl, rl, ga, gl, gl, ha, hl, hl))
end

(* Removes the tree at p[0, k); true when rm did *)
fn remove_tree {lp:agz}{np:pos}{k:nat | k <= np} (p: !$A.borrow(byte, lp, np), k: int k): bool =
  program_ok(named_program("rm"), word("rm", word("-rf", $L.list_vt_cons(text_arg(p, k), $L.list_vt_nil()))), $L.list_vt_nil())

(* The steps, in the temporary directory t[0, tl): the build's C into t/c with the
   compiler unnamed (BATS_COMMIT empty: a commit cannot name itself, built.bats), the
   normalized tree into t/seed, then out replaced by it; false after saying why *)
fn seed_steps {lc,lt:agz}{nt:pos}{tl:nat | tl <= nt}
  (cmd: !$A.borrow(byte, lc, 4096), argv0_to: int, repo_at: pos_t, repo_to: int,
   out_at: pos_t, out_to: int, t: !$A.borrow(byte, lt, nt), tl: int tl): bool = let
  var self : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, 0, argv0_to, 4096, self)
  var name : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, 0, argv0_to, 4096, name)
  var commit : $B.builder_v = $B.create()
  val () = bput_v(commit, "BATS_COMMIT=")
  var repo : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, repo)
  val built = program_ok(self,
    $L.list_vt_cons(mk_arg(name), word("build", word("--to-c",
      $L.list_vt_cons(text_with_arg(t, tl, "/c"), word("--repository", $L.list_vt_cons(mk_arg(repo), $L.list_vt_nil())))))),
    $L.list_vt_cons(mk_arg(commit), $L.list_vt_nil()))
in
  if ~built then let
    val () = prerr! ("error: bats _bootstrap: bats build --to-c did not succeed\n")
  in false end
  else (case+ machine_patterns() of
    | ~$R.none() => let
        val () = prerr! ("error: bats _bootstrap: the project's directory cannot be had\n")
      in false end
    | ~$R.some(pats) => let
        var cb : $B.builder_v = $B.create()
        val () = copy_to_builder_v(t, 0, tl, tl, cb)
        val () = bput_v(cb, "/c")
        val @(ca, cl) = $B.into_arr(cb)
        val @(fz_c, bv_c) = $A.freeze<byte>(ca)
        var sb : $B.builder_v = $B.create()
        val () = copy_to_builder_v(t, 0, tl, tl, sb)
        val () = bput_v(sb, "/seed")
        val @(sa, sl) = $B.into_arr(sb)
        val @(fz_s, bv_s) = $A.freeze<byte>(sa)
        val seeded = seed_tree(bv_c, cl, bv_s, sl, true, pats, 64)
        val () = patterns_free(pats)
        val () = $A.drop<byte>(fz_c, bv_c)
        val () = $A.free<byte>($A.thaw<byte>(fz_c))
        var ob : $B.builder_v = $B.create()
        val () = (if out_at >= 0 then copy_to_builder_v(cmd, out_at, out_to, 4096, ob) else bput_v(ob, "bootstrap/c"))
        val @(oa, ol) = $B.into_arr(ob)
        val @(fz_o, bv_o) = $A.freeze<byte>(oa)
        val placed = (if ~seeded then false
          else if ~remove_tree(bv_o, ol) then let
            val () = walk_error("cannot remove", bv_o, ol) in false end
          else if ~program_ok(named_program("mkdir"), word("mkdir", word("-p", $L.list_vt_cons(text_arg(bv_o, ol), $L.list_vt_nil()))), $L.list_vt_nil()) then let
            val () = walk_error("cannot make the directory", bv_o, ol) in false end
          else if ~program_ok(named_program("cp"), word("cp", word("-R", $L.list_vt_cons(text_with_arg(bv_s, sl, "/."),
              $L.list_vt_cons(text_arg(bv_o, ol), $L.list_vt_nil())))), $L.list_vt_nil()) then let
            val () = walk_error("cannot copy the seed into", bv_o, ol) in false end
          else true): bool
        val () = $A.drop<byte>(fz_o, bv_o)
        val () = $A.free<byte>($A.thaw<byte>(fz_o))
        val () = $A.drop<byte>(fz_s, bv_s)
        val () = $A.free<byte>($A.thaw<byte>(fz_s))
      in placed end)
end

(* Makes the seed: the temporary directory is removed after a success and kept after a
   failure, with a line kept: <dir> (keep-on-fail) *)
fn run_bootstrap {lc:agz}
  (cmd: !$A.borrow(byte, lc, 4096), argv0_to: int, repo_at: pos_t, repo_to: int, out_at: pos_t, out_to: int): void = let
  var tb : $B.builder_v = $B.create()
  val made = make_temp(tb)
  val @(ta, tl) = $B.into_arr(tb)
  val @(fz_t, bv_t) = $A.freeze<byte>(ta)
  val () = (if ~made then let
      val () = prerr! ("error: bats _bootstrap: cannot make a temporary directory\n")
    in set_exit_code(1) end
    else if seed_steps(cmd, argv0_to, repo_at, repo_to, out_at, out_to, bv_t, tl) then
      (if remove_tree(bv_t, tl) then () else let
        val () = walk_error("cannot remove", bv_t, tl) in set_exit_code(1) end)
    else let
      val () = prerr! ("kept: ")
      val () = prerr_seg(bv_t, 0, tl, tl)
      val () = prerr! (" (bats _bootstrap)\n")
    in set_exit_code(1) end)
  val () = $A.drop<byte>(fz_t, bv_t)
in $A.free<byte>($A.thaw<byte>(fz_t)) end

(* ------------------------------------------------------------------ *)
(* The command line (keyword: bootstrap-seed) *)

fn usage_error (): void = let
  val () = prerr! ("usage: bats _bootstrap <repository> [<out-dir>] (out-dir defaults to bootstrap/c)")
  val () = prerr_newline()
in set_exit_code(2) end

(* Where the arguments after _bootstrap start, or ~1 when argv[1] is not _bootstrap *)
fn arguments_at {l:agz}
  (cmd: !$A.borrow(byte, l, 4096)): [r:int | r == ~1 || (0 <= r && r <= 4096)] int r = let
  val a = find_nul(cmd, 0) + 1
in
  if a > 4096 then ~1
  else let
    val z = find_nul(cmd, a)
  in
    if z - a <> 10 then ~1
    else if z + 1 > 4096 then ~1
    else if named_file(cmd, a, z, "_bootstrap", 10) then z + 1
    else ~1
  end
end

(* The repository and an optional out directory, neither empty: anything else is a usage error *)
fn run_arguments {l:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, l, 4096), argv0_to: int, first: int first, total: int): void = let
  val repo_to = find_nul(cmd, first)
in
  if repo_to = first then usage_error()
  else if repo_to + 1 >= total then run_bootstrap(cmd, argv0_to, first, repo_to, ~1, 0)
  else if repo_to + 1 > 4096 then usage_error()
  else let
    val out_at = repo_to + 1
    val out_to = find_nul(cmd, out_at)
  in
    if out_to = out_at then usage_error()
    else if out_to + 1 < total then usage_error()
    else run_bootstrap(cmd, argv0_to, first, repo_to, out_at, out_to)
  end
end

(* Runs bats _bootstrap when it is the command given and answers true; false for any other command *)


implement bootstrap_main () = let
  val buf = $A.alloc<byte>(4096)
  val read = $E.args_read(buf, 4096)
  val @(fz, cmd) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(total) => let
        val first = arguments_at(cmd)
      in
        if first < 0 then false
        else let
          val argv0_to = find_nul(cmd, 0)
          val () = (if total >= 4096 then let
              val () = prerr! ("error: bats _bootstrap: the command line is longer than 4095 bytes")
              val () = prerr_newline()
            in set_exit_code(2) end
            else if first >= total then usage_error()
            else run_arguments(cmd, argv0_to, first, total))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
