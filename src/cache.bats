(* cache -- patsopt's C made independent of where the project is, and
   kept in a cache that checkouts of a project share (bats-lang/bats#250).

   patsopt is given relative paths but writes absolute ones into the C:
   mangled into symbol names (/a/b/ as _057_a_057_b_057_) and plain in
   location comments. After it succeeds, the project's directory is
   taken out of both, so every path in the C is relative to the project
   (build/src/m.dats), as GCC's -ffile-prefix-map or Rust's
   --remap-path-prefix make them: the same sources give the same C at
   any path.

   That C is kept in BATS_CACHE_DIR (by default the user's cache directory, below) under a key made of
   what patsopt reads: the digest of the running bats's own inputs (the
   stamp's `bats` line), the toolchain (patsopt and the files of its
   prelude and libraries, by content), patsopt's arguments, and the
   module's .dats with every file its staloads and includes reach
   (patsopt --depgen, followed to the end), each by path and sha256. A
   module bats would run patsopt on is looked up first; a hit is copied
   into place and checked as patsopt's output is (check_emitted_flaws),
   and only a run that passed is kept, so a hit never lets through what
   a cold build rejects. Entries are written to a temporary file and
   renamed into place, so checkouts and processes share the cache with
   no lock (the first store of a process also leaves README.md beside patsopt-1,
   shared-cache: README); an entry not used for 7 days is removed, and the least recently
   used go first when the cache is over BATS_CACHE_MAX_MB (shared-cache:
   size bound). *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R
#use sha256 as SHA
#use str as S

staload "helpers.sats"
staload "_bats_inputs.sats"

(* Whether this process has written build/.bats_toolchain, the listing
   the toolchain's part of a key is the hash of: it is made once per
   process, since another run may have had another toolchain *)
val g_toolchain_listed = ref<bool>(false)

(* Whether this process has already pruned the shared cache to its size
   limit (shared-cache: size bound): once, at its first store *)
val g_cache_pruned = ref<bool>(false)

(* The directory of the cache's entries under BATS_CACHE_DIR. It is only
   a name: what an entry is valid for is in its key, which begins with the
   digest of the running bats's own inputs (the stamp's `bats` line,
   stamp.bats), so another bats never hits what this one made, with no
   number to bump when the emitter changes. Entries of other bats
   versions stay in this directory until they are not used for 7 days. *)
#define CACHE_DIR_NAME "patsopt-1"

(* ============================================================
   Running sh
   ============================================================ *)

(* The NUL-terminated path p[0, len) (len counts the NUL) as an
   argument, up to its first NUL *)
fn path_arg_m {lp:agz}{np:pos}{m:nat | m <= np} (p: !$A.borrow(byte, lp, np), len: int m): $P.arg_entry = let
  val stop = find_null_bv_from(p, 0, len)
  var b = $B.create()
  val () = copy_to_builder_v(p, 0, (if stop < len - 1 then stop else len - 1), len, b)
in mk_arg(b) end

(* sh -c script, with args as $1, $2, ...: sh's exit status, -1 when it
   could not be run. What sh wrote to stderr is printed when it fails
   (run_cmd), so a script says nothing on a failure that is expected. *)
fn sh_script {sn:nat} (script: string sn, args: $L.listv($P.arg_entry)): int = let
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
   The project's directory, taken out of the C
   ============================================================ *)

(* The project's directory as getcwd(3) names it, which is how patsopt
   makes a relative path absolute, appended to root; false when it
   cannot be had *)
fn project_root (root: !$B.builder_v >> $B.builder_v): bool = let
  val (nul_x | exec) = $P.path_of_string_proved("sh")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "sh")
  var b2 = $B.create()
  val () = bput_v(b2, "-c")
  var b3 = $B.create()
  val () = bput_v(b3, "pwd -P")
  val cwd = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1),
    $L.list_vt_cons(mk_arg(b2), $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil()))), cwd)
  (* a directory name is what pwd -P printed and it succeeded: any other outcome has none (capture area) *)
  val k = (case+ outcome of
    | ~CaptureFits(n) => n
    | ~CaptureFailed(_, _) => 0
    | ~CaptureLonger(_, _, _) => 0
    | ~CaptureReadFailed(_, _) => 0
    | ~CaptureWaitFailed(_, _, _) => 0
    | ~CaptureNotRun(_) => 0): [k:nat | k <= 4096] int k
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
  (* without its newline *)
  val @(fz_o, bv_o) = $A.freeze<byte>(cwd)
  val e = (if k > 0 then (if peek(bv_o, k - 1, 4096) = 10 then k - 1 else k) else 0): int
  val ok = (e > 1)
  val () = (if ok then copy_to_builder_v(bv_o, 0, e, 4096, root) else bput_v(root, ""))
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
in ok end

(* p[0, k) appended to out as patsopt mangles a path into a C name: a
   letter, a digit or '_' as itself, any other byte as '_', its three
   octal digits and '_' (/ is _057_) *)
fun mangle_into {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m}{bm:nat | bm <= $B.BUILDER_CAP} .<m - i>.
  (p: !$A.borrow(byte, l, n), i: int i, k: int, m: int m, out: !$B.builder(bm) >> $B.builder_v): void =
  if i >= m then ()
  else if i >= k then ()
  else let
    val c = byte2int0($A.read<byte>(p, i))
    val plain = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95
    var esc : $B.builder_v = $B.create()
    val () = put_char_v(esc, (if plain then c else 95))
    val () = (if plain then bput_v(esc, "") else let
        val () = put_char_v(esc, 48 + c / 64)
        val () = put_char_v(esc, 48 + (c / 8 - (c / 64) * 8))
        val () = put_char_v(esc, 48 + (c - (c / 8) * 8))
      in put_char_v(esc, 95) end)
    val () = append_builder(out, esc)
  in mangle_into(p, i + 1, k, m, out) end

(* Whether pat[0, pl) is at c[i], within c[0, n) *)
fun at_pattern {lc,lp:agz}{m,nq:pos}{q:nat | q <= nq}{pl:nat | pl <= q}{j:nat | j <= pl} .<pl - j>.
  (c: !$A.borrow(byte, lc, m), i: pos_t, n: pos_t, m: int m,
   pat: !$A.borrow(byte, lp, nq), pl: int pl, q: int q, j: int j): bool =
  if j >= pl then true
  else if i + j >= n then false
  else if peek(c, i + j, m) <> peek(pat, j, q) then false
  else at_pattern(c, i, n, m, pat, pl, q, j + 1)

(* c[i, n) written to bw, the first error stopping it, each <root>/build/ (plain, of length p1) and
   <mangled root>build_057_ (of length p2) with the root left out: s1
   and s2 bytes of them, the root's, are skipped and the rest copied *)
fun put_relative {lc,l1,l2:agz}{m,n1,n2:pos}{q1:nat | q1 <= n1}{q2:nat | q2 <= n2}{p1,p2:pos | p1 <= q1; p2 <= q2}{s1,s2:pos}{i:nat} .<max(m - i, 0)>.
  (c: !$A.borrow(byte, lc, m), i: int i, n: pos_t, m: int m,
   plain: !$A.borrow(byte, l1, n1), p1: int p1, s1: int s1,
   mangled: !$A.borrow(byte, l2, n2), p2: int p2, s2: int s2, q1: int q1, q2: int q2,
   bw: !$F.buf_writer): write_result =
  if i >= n then Wrote()
  else if i >= m then Wrote()
  else if at_pattern(c, i, n, m, plain, p1, q1, 0) then
    put_relative(c, i + s1, n, m, plain, p1, s1, mangled, p2, s2, q1, q2, bw)
  else if at_pattern(c, i, n, m, mangled, p2, q2, 0) then
    put_relative(c, i + s2, n, m, plain, p1, s1, mangled, p2, s2, q1, q2, bw)
  else (case+ $F.buf_write_byte(bw, byte2int0($A.read<byte>(c, i))) of
    | ~$R.ok(_) => put_relative(c, i + 1, n, m, plain, p1, s1, mangled, p2, s2, q1, q2, bw)
    | ~$R.err(e) => NotWritten(e))

(* The index just after the k-th line feed of c at or after i, or the index
   where c ends (n, or m) when it has fewer *)
fun after_lines {lc:agz}{m:pos}{i:nat | i <= m} .<m - i>.
  (c: !$A.borrow(byte, lc, m), i: int i, k: int, n: pos_t, m: int m): [r:nat | r <= m] int r =
  if k <= 0 then i
  else if i >= n then i
  else if i >= m then i
  else if peek(c, i, m) = 10 then after_lines(c, i + 1, k - 1, n, m)
  else after_lines(c, i + 1, k, n, m)

(* The index of the first line feed of c at or after i, or where c ends *)
fun line_end {lc:agz}{m:pos}{i:nat | i <= m} .<m - i>.
  (c: !$A.borrow(byte, lc, m), i: int i, n: pos_t, m: int m): [r:nat | r <= m] int r =
  if i >= n then i
  else if i >= m then i
  else if peek(c, i, m) = 10 then i
  else line_end(c, i + 1, n, m)

(* t[j, k) written to bw, of the first k bytes of t, the first error
   stopping it *)
fun put_bytes {lt:agz}{q:pos}{k:nat | k <= q}{j:nat | j <= k} .<k - j>.
  (t: !$A.borrow(byte, lt, q), j: int j, k: int k, bw: !$F.buf_writer): write_result =
  if j >= k then Wrote()
  else (case+ $F.buf_write_byte(bw, byte2int0($A.read<byte>(t, j))) of
    | ~$R.ok(_) => put_bytes(t, j + 1, k, bw)
    | ~$R.err(e) => NotWritten(e))

(* c[0, n) written to bw as put_relative writes it, with one more change:
   patsopt's 4th line, "** The starting compilation time is: 2026-10-18:
   22h:29m" (the time of the run, to the minute, the only thing in its C
   that depends on when it ran), has what follows the colon replaced by
   "left out", so the same sources give the same bytes whenever they are
   built (bats-lang/bats#354: a cold build and an incremental one that
   straddled a minute differed in that line alone). It is a function of
   the bytes: a C whose 4th line does not begin with that text (or that
   has no 4th line) is written as put_relative writes it, and the line
   keeps its line feed, so the lines and their order are the same. The
   first write that fails ends it, and its error is the result. *)
fn put_c {lc,l1,l2:agz}{m,n1,n2:pos}{q1:nat | q1 <= n1}{q2:nat | q2 <= n2}{p1,p2:pos | p1 <= q1; p2 <= q2}{s1,s2:pos}
  (c: !$A.borrow(byte, lc, m), n: pos_t, m: int m,
   plain: !$A.borrow(byte, l1, n1), p1: int p1, s1: int s1,
   mangled: !$A.borrow(byte, l2, n2), p2: int p2, s2: int s2, q1: int q1, q2: int q2,
   bw: !$F.buf_writer): write_result = let
  var head : $B.builder_v = $B.create()
  val () = bput_v(head, "** The starting compilation time is: ")
  val @(ha, hl) = $B.into_arr(head)
  val @(fz_h, bv_h) = $A.freeze<byte>(ha)
  var left : $B.builder_v = $B.create()
  val () = bput_v(left, "left out")
  val @(la, ll) = $B.into_arr(left)
  val @(fz_l, bv_l) = $A.freeze<byte>(la)
  (* the 4th line begins after the 3rd line feed *)
  val s = after_lines(c, 0, 3, n, m)
  val r = (if at_pattern(c, s, n, m, bv_h, hl, hl, 0) then
      (case+ put_relative(c, 0, s, m, plain, p1, s1, mangled, p2, s2, q1, q2, bw) of
       | ~Wrote() =>
         (case+ put_bytes(bv_h, 0, hl, bw) of
          | ~Wrote() =>
            (case+ put_bytes(bv_l, 0, ll, bw) of
             | ~Wrote() => put_relative(c, line_end(c, s, n, m), n, m, plain, p1, s1, mangled, p2, s2, q1, q2, bw)
             | ~NotWritten(e) => NotWritten(e)
             | ~WriteTooLarge() => WriteTooLarge())
          | ~NotWritten(e) => NotWritten(e)
          | ~WriteTooLarge() => WriteTooLarge())
       | ~NotWritten(e) => NotWritten(e)
       | ~WriteTooLarge() => WriteTooLarge())
    else put_relative(c, 0, n, m, plain, p1, s1, mangled, p2, s2, q1, q2, bw)): write_result
  val () = $A.drop<byte>(fz_h, bv_h)
  val () = $A.free<byte>($A.thaw<byte>(fz_h))
  val () = $A.drop<byte>(fz_l, bv_l)
  val () = $A.free<byte>($A.thaw<byte>(fz_l))
in r end

(* The NUL-terminated path p[0, len) with ext after it, NUL-terminated *)
fn path_with_m {lp:agz}{np:pos}{len:nat | len <= np}{sn:nat} (p: !$A.borrow(byte, lp, np), len: int len, ext: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(p, 0, len - 1, len, b)
  val () = bput_v(b, ext)
  val () = put_char_v(b, 0)
in b end

(* Where the C went: into place (the project's directory left out of its
   paths, or as patsopt wrote it when the directory cannot be had), not
   into place (the move failed), or not written (the rewritten C could not
   be: the error is said already, and nothing is left of it) *)
datatype c_placed =
  | CPlaced
  | CNotPlaced
  | CNotWritten

(* The C at raw (patsopt's, just written) put at out with the project's
   directory left out of its paths. Every file patsopt reads of the
   project is under build/, so only a path followed by build/ (or, in a
   name, build_057_) is rewritten: a string in the program that merely
   holds the directory's name is left as it is. When the directory
   cannot be had, or is /, the C is put there as patsopt wrote it. It is
   written beside out and renamed into place, so a bats stopped at any
   point leaves out as it was or whole, never half written: out older
   than its .dats is built again, where a C left by patsopt with the
   paths still in it would be taken for fresh. A write that fails (the
   disk is full, bats-lang/bats#359) is an error naming the file and the
   reason, and neither the rewritten C nor patsopt's is put in place:
   never a C cut short, and never patsopt's as it is in its stead. *)
fn relative_c {lr,lo:agz}{nr,no:pos}{rm:nat | rm <= nr; rm <= 524288}{om:nat | om <= no; om <= 524288}
  (raw_bv: !$A.borrow(byte, lr, nr), raw_len: int rm,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om): c_placed = let
  var root : $B.builder_v = $B.create()
  val known = project_root(root)
  (* <root>/build/ *)
  var plain : $B.builder_v = $B.create()
  val () = append_builder(plain, root)
  val () = bput_v(plain, "/build/")
  val @(pa, pl) = $B.into_arr(plain)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  (* the same mangled: <root>/ mangled, then build_057_ *)
  var mangled : $B.builder_v = $B.create()
  val () = mangle_into(bv_p, 0, pl - 6, pl, mangled)
  val () = bput_v(mangled, "build_057_")
  val @(ma, ml) = $B.into_arr(mangled)
  val @(fz_m, bv_m) = $A.freeze<byte>(ma)
  val @(na, nl) = $B.into_arr(path_with_m(out_bv, out_len, ".new"))
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  val rewrite = (if ~known then CNotPlaced()
    else if pl <= 8 then CNotPlaced()
    else if ml <= 10 then CNotPlaced()
    else (case+ read_whole_m(raw_bv, raw_len) of
      | ~whole_err(_) => CNotPlaced()
      | ~whole_ok(ar, piece, m, n) => let
          val @(fz_c, bv_c) = $A.freeze<byte>(piece)
          val written = (case+ file_open_m(bv_n, nl, $F.WriteOnly(), $F.CreateOrTruncate(), 420) of
            | ~$R.ok(fd) => let
                val bw = $F.buf_writer_create(fd)
                val r = put_c(bv_c, n, m, bv_p, pl, pl - 6, bv_m, ml, ml - 10, pl, ml, bw)
              in writer_close(bw, r) end
            | ~$R.err(e) => NotWritten(e)): write_result
          val said = (case+ write_settled(bv_n, nl, written) of
            | ~Settled() => CPlaced()
            | ~Failed() => CNotWritten()): c_placed
          val () = $A.drop<byte>(fz_c, bv_c)
          val () = whole_free(ar, $A.thaw<byte>(fz_c))
        in said end)): c_placed
  (* the rewritten C into place, else patsopt's as it is; after a failed
     write neither, and what was written is removed *)
  val placed = (case+ rewrite of
    | CPlaced() => (if sh_script("mv -f \"$1\" \"$2\" && rm -f \"$3\"",
        $L.list_vt_cons(path_arg_m(bv_n, nl), $L.list_vt_cons(path_arg_m(out_bv, out_len),
        $L.list_vt_cons(path_arg_m(raw_bv, raw_len), $L.list_vt_nil())))) = 0 then CPlaced() else CNotPlaced())
    | CNotPlaced() => (if sh_script("rm -f \"$1\"; mv -f \"$2\" \"$3\"",
        $L.list_vt_cons(path_arg_m(bv_n, nl), $L.list_vt_cons(path_arg_m(raw_bv, raw_len),
        $L.list_vt_cons(path_arg_m(out_bv, out_len), $L.list_vt_nil())))) = 0 then CPlaced() else CNotPlaced())
    | CNotWritten() => let
        (* a failure of this clean-up is not another error: the file is
           beside the C and no one reads it *)
        val _ = sh_script("rm -f \"$1\" \"$2\"",
          $L.list_vt_cons(path_arg_m(bv_n, nl), $L.list_vt_cons(path_arg_m(raw_bv, raw_len), $L.list_vt_nil())))
      in CNotWritten() end): c_placed
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  val () = $A.drop<byte>(fz_m, bv_m)
  val () = $A.free<byte>($A.thaw<byte>(fz_m))
in placed end

(* ============================================================
   The key: what patsopt reads, by content
   ============================================================ *)

(* The cache's directory appended to dir: BATS_CACHE_DIR, else
   $XDG_CACHE_HOME/bats/patsopt, else $HOME/.cache/bats/patsopt (the shape of
   BATS_MEMO_DIR's default, fixtures.bats); false when BATS_CACHE_DIR is set
   to nothing (no cache: unset now means the default) or when none can be
   named *)
fn cache_dir (dir: !$B.builder_v >> $B.builder_v): bool = let
  var name_c = @[char][14]('B', 'A', 'T', 'S', '_', 'C', 'A', 'C', 'H', 'E', '_', 'D', 'I', 'R')
  val name = $S.from_char_array(name_c, 14)
  val @(fz_n, bv_n) = $A.freeze<byte>(name)
  val buf = $A.alloc<byte>(4096)
  val got = $E.get(bv_n, 14, buf, 4096)
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  (* -1: not set, 0: set to nothing *)
  val k = (case+ got of | ~$R.some(n) => n | ~$R.none() => ~1): int
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val () = (if k > 0 then copy_to_builder_v(bv_b, 0, k, 4096, dir) else bput_v(dir, ""))
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in
  if k > 0 then true
  else if k = 0 then false
  else if env_value("XDG_CACHE_HOME", dir) then let
    val () = bput_v(dir, "/bats/patsopt")
  in true end
  else if env_value("HOME", dir) then let
    val () = bput_v(dir, "/.cache/bats/patsopt")
  in true end
  else false
end

(* The sha256 of the file at the NUL-terminated b's path, appended to
   out; b is consumed. false when the file cannot be read. *)
fn put_path_sha256 (b: $B.builder_v, out: !$B.builder_v >> $B.builder_v): bool = let
  var p = b
  val () = put_char_v(p, 0)
  val @(pa, pl) = $B.into_arr(p)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val ok = put_file_sha256_m(bv_p, pl, out)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in ok end

(* The toolchain, appended to out as the sha256 of a listing of the sha256
   of each file of patsopt and of the prelude and libraries it reads
   (which --depgen does not name), made once per process into
   build/.bats_toolchain. By content, not by mtime: a patsopt rebuilt or
   a prelude edited in place is another toolchain. Symbolic links are
   followed (find -L): an install whose patsopt, or a directory of it, is
   a link to another place is judged by what the link reaches, which a
   plain -type f walk would not see at all (bats#305). This is the stamp's
   `patsopt` line and the cache key's toolchain. false when the listing
   cannot be made. The file stays in build/ when the mark's cache is swapped
   (cache_swap), else a stale one comes back from a stash and is hashed
   (bats#434; stamp keyword). *)
#pub fn toolchain_digest {lph:agz}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int, out: !$B.builder_v >> $B.builder_v): bool

implement toolchain_digest (ph, phlen, out) = let
  val @(listing, listing_len) = str_into_arr("build/.bats_toolchain")
  val @(fz_l, bv_l) = $A.freeze<byte>(listing)
  val have = (if !g_toolchain_listed then file_exists_m(bv_l, listing_len) else false): bool
  val listed = (if have then true
    else let
      var a1 : $B.builder_v = $B.create()
      val () = copy_to_builder_v(ph, 0, phlen, 12288, a1)
      var a2 : $B.builder_v = $B.create()
      val () = bput_v(a2, "build/.bats_toolchain")
      val rc = sh_script("l=\"$(pwd -P)/$2\"; t=\"$l.raw\"; cd \"$1\" || exit 1; for r in bin/patsopt prelude libats share ccomp; do [ -e \"$r\" ] || { echo \"error: the toolchain at $1 has no $r, so the stamp cannot be made from it: ATS2 is not whole\" >&2; exit 1; }; done; if command -v sha256sum >/dev/null 2>&1; then digest_cmd=sha256sum; else digest_cmd='shasum -a 256'; fi; find -L bin/patsopt prelude libats share ccomp -type f -exec $digest_cmd {} + > \"$t\" || { rm -f \"$t\"; echo \"error: the toolchain at $1 cannot be listed, so the stamp cannot be made from it\" >&2; exit 1; }; LC_ALL=C sort \"$t\" > \"$l\" || { rm -f \"$t\" \"$l\"; exit 1; }; rm -f \"$t\"",
        $L.list_vt_cons(mk_arg(a1), $L.list_vt_cons(mk_arg(a2), $L.list_vt_nil())))
      val () = (if rc = 0 then !g_toolchain_listed := true else ())
    in rc = 0 end): bool
  val ok = (if listed then put_file_sha256_m(bv_l, listing_len, out) else false): bool
  val () = $A.drop<byte>(fz_l, bv_l)
  val () = $A.free<byte>($A.thaw<byte>(fz_l))
in ok end

(* The toolchain, appended to key *)
fn put_toolchain {lph:agz}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int, key: !$B.builder_v >> $B.builder_v): bool = let
  val () = bput_v(key, "toolchain ")
  val ok = toolchain_digest(ph, phlen, key)
  val () = put_char_v(key, 10)
in ok end

(* Each line of c[i, n), a path, appended to key with the sha256 of its
   file; line holds the bytes of the line read so far. false when a file
   cannot be read. *)
fun put_lines {l:agz}{m:pos}{i:nat} .<max(m - i, 0)>.
  (c: !$A.borrow(byte, l, m), i: int i, n: pos_t, m: int m,
   line: $B.builder_v, key: !$B.builder_v >> $B.builder_v, ok: bool): bool =
  if i >= m then let
    val () = $B.builder_free(line)
  in false end
  else if i >= n then
    (if $B.length(line) > 0 then let
       val () = $B.builder_free(line)
     in false end (* a listing ends with a newline *)
     else let val () = $B.builder_free(line) in ok end)
  else let
    val b = byte2int0($A.read<byte>(c, i))
  in
    if b = 10 then let
      var path : $B.builder_v = $B.create()
      val () = append_builder(path, line)
      val @(pa, pl) = $B.into_arr(path)
      val @(fz_pa, bv_pa) = $A.freeze<byte>(pa)
      val () = copy_to_builder_v(bv_pa, 0, pl, pl, key)
      val () = put_char_v(key, 32)
      var again : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_pa, 0, pl, pl, again)
      val () = $A.drop<byte>(fz_pa, bv_pa)
      val () = $A.free<byte>($A.thaw<byte>(fz_pa))
      val hashed = put_path_sha256(again, key)
      val () = put_char_v(key, 10)
    in put_lines(c, i + 1, n, m, $B.create(), key, ok && hashed) end
    else let
      var more = line
      val () = put_char_v(more, b)
    in put_lines(c, i + 1, n, m, more, key, ok) end
  end

(* The files patsopt reads for the .dats at in (NUL-terminated, in_len
   with the NUL), besides the toolchain's: the .dats and every file its
   staloads and includes name, and theirs, to the end, sorted, one per
   line into build/.bats_depgen. patsopt --depgen names each file's own
   (one level), so each level's files not yet known are given to one
   --depgen, and what it says of each file is kept in a graph, a file with
   a line "<file> <TAB> <its files>": with graph true that is
   build/.bats_graph, which the first module of a pass fills with one
   --depgen of every .dats and .sats of build/src and build/bats_modules,
   is shared by the modules of the pass and is made
   again after anything that moves a .sats or .hats (names_digest removes
   it when it lists them again), so a file that many modules reach is read
   by patsopt once; otherwise it is a temporary one. --depgen runs under
   the caps of BATS_PATSOPT_TIMEOUT_S and BATS_PATSOPT_MEM_MB as patsopt_only
   holds a patsopt run to them (the same wrapper, in sh): 0 when it listed,
   124 when the time cap ended it, 125 when the memory cap did, else 1. *)
fn list_inputs {lph,li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im, graph: bool): int = let
  var a1 : $B.builder_v = $B.create()
  val () = copy_to_builder_v(ph, 0, phlen, 12288, a1)
  val () = bput_v(a1, "/bin/patsopt")
  var a2 : $B.builder_v = $B.create()
  val () = copy_to_builder_v(ph, 0, phlen, 12288, a2)
  var a4 : $B.builder_v = $B.create()
  val () = bput_v(a4, "build/.bats_depgen")
  var a5 : $B.builder_v = $B.create()
  val () = put_int_v(a5, cap_mb_now())
  var a6 : $B.builder_v = $B.create()
  val () = put_int_v(a6, cap_secs_now())
  var a7 : $B.builder_v = $B.create()
  val () = (if graph then bput_v(a7, "build/.bats_graph") else bput_v(a7, ""))
  val rc = sh_script("P=$1; PATSHOME=$2; export PATSHOME; in=$3; out=$4; mb=$5; secs=$6; g=$7; useg=$7\nt=$(mktemp -d) || exit 1; trap 'rm -rf \"$t\"' EXIT\n[ -n \"$g\" ] || g=\"$t/graph\"\ndg() {\n  if [ \"$mb\" = 0 ] && [ \"$secs\" = 0 ]; then \"$P\" -IATS build -IATS build/src -IATS build/bats_modules --depgen \"$@\" 2>/dev/null; return $?; fi\n  (\n    [ \"$mb\" = 0 ] || ulimit -v $((mb * 1024)) 2>/dev/null\n    if [ \"$secs\" = 0 ]; then \"$P\" -IATS build -IATS build/src -IATS build/bats_modules --depgen \"$@\" 2>/dev/null; exit $?; fi\n    \"$P\" -IATS build -IATS build/src -IATS build/bats_modules --depgen \"$@\" 2>/dev/null &\n    pid=$!\n    ( trap 'kill $sp 2>/dev/null; exit 0' TERM; sleep \"$secs\" & sp=$!; wait $sp; kill -s ALRM $pid 2>/dev/null ) >/dev/null 2>&1 &\n    wd=$!\n    wait $pid; rc=$?\n    kill $wd 2>/dev/null; wait $wd 2>/dev/null\n    [ $rc -eq 142 ] && exit 124\n    [ \"$mb\" != 0 ] && [ $rc -gt 128 ] && exit 125\n    exit $rc\n  )\n}\ndepsof() { sed -e 's/^[^:]*:[ ]*//' -e 's/[ ]*$//'; }\n[ -f \"$g\" ] || : > \"$g\"\nif [ -n \"$useg\" ] && [ ! -s \"$g\" ]; then\n  find build/src build/bats_modules -type f \\( -name '*.dats' -o -name '*.sats' \\) 2>/dev/null | LC_ALL=C sort > \"$t/all\"\n  if [ -s \"$t/all\" ]; then\n    set --; while IFS= read -r f; do case $f in *.sats) set -- \"$@\" -s \"$f\" ;; *) set -- \"$@\" -d \"$f\" ;; esac; done < \"$t/all\"\n    dg \"$@\" > \"$t/dep\"; rc=$?\n    [ $rc -eq 124 ] || [ $rc -eq 125 ] && exit $rc\n    if [ $rc -eq 0 ] && [ \"$(wc -l < \"$t/dep\")\" -eq \"$(wc -l < \"$t/all\")\" ]; then\n      depsof < \"$t/dep\" > \"$t/ds\"; paste -d '\\t' \"$t/all\" \"$t/ds\" >> \"$g\"\n    fi\n  fi\nfi\nprintf '%s\\n' \"$in\" > \"$t/seen\"; cp \"$t/seen\" \"$t/todo\"\nwhile [ -s \"$t/todo\" ]; do\n  awk -F'\\t' 'FILENAME==ARGV[1]{k[$1]=1; next} !($0 in k)' \"$g\" \"$t/todo\" > \"$t/miss\"\n  if [ -s \"$t/miss\" ]; then\n    set --; while IFS= read -r f; do case $f in *.sats) set -- \"$@\" -s \"$f\" ;; *) set -- \"$@\" -d \"$f\" ;; esac; done < \"$t/miss\"\n    dg \"$@\" > \"$t/dep\"; rc=$?; [ $rc -eq 0 ] || exit $rc\n    if [ \"$(wc -l < \"$t/dep\")\" -eq \"$(wc -l < \"$t/miss\")\" ]; then\n      depsof < \"$t/dep\" > \"$t/ds\"; paste -d '\\t' \"$t/miss\" \"$t/ds\" >> \"$g\"\n    else\n      while IFS= read -r f; do\n        case $f in *.sats) dg -s \"$f\" > \"$t/one\" ;; *) dg -d \"$f\" > \"$t/one\" ;; esac; rc=$?; [ $rc -eq 0 ] || exit $rc\n        printf '%s\\t%s\\n' \"$f\" \"$(depsof < \"$t/one\" | tr '\\n' ' ')\" >> \"$g\"\n      done < \"$t/miss\"\n    fi\n  fi\n  awk -F'\\t' 'FILENAME==ARGV[1]{d[$1]=$2; next} {n=split(d[$0],a,\" \"); for(i=1;i<=n;i++) print a[i]}' \"$g\" \"$t/todo\" | LC_ALL=C sort -u > \"$t/found\"\n  LC_ALL=C sort -u \"$t/seen\" > \"$t/known\"; LC_ALL=C comm -23 \"$t/found\" \"$t/known\" > \"$t/todo\"; cat \"$t/todo\" >> \"$t/seen\"\ndone\nLC_ALL=C sort -u \"$t/seen\" > \"$out\"\n",
    $L.list_vt_cons(mk_arg(a1), $L.list_vt_cons(mk_arg(a2),
    $L.list_vt_cons(path_arg_m(in_bv, in_len), $L.list_vt_cons(mk_arg(a4),
    $L.list_vt_cons(mk_arg(a5), $L.list_vt_cons(mk_arg(a6),
    $L.list_vt_cons(mk_arg(a7), $L.list_vt_nil()))))))))
in (if rc = 0 then 0 else if rc = 124 then 124 else if rc = 125 then 125 else 1) end

(* The key of patsopt's run on in into out, as 64 hex digits appended to
   hex; false when one of its parts cannot be had, and then the run is
   not cached. The lookup of every module of a pass reads the pass's one
   graph of --depgen's answers (build/.bats_graph, shared-cache, bats#681),
   so patsopt --depgen runs once for the batch, not once for each module *)
fn module_key {lph,lo,li:agz}{no,ni:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   hex: !$B.builder_v >> $B.builder_v): bool = let
  var key : $B.builder_v = $B.create()
  val () = bput_v(key, "bats ")
  val () = bput_v(key, bats_inputs_sha256())
  val () = put_char_v(key, 10)
  val tool = put_toolchain(ph, phlen, key)
  val () = bput_v(key, "patsopt -IATS build -IATS build/src -IATS build/bats_modules -o ")
  val () = copy_to_builder_v(out_bv, 0, out_len - 1, out_len, key)
  val () = bput_v(key, " -d ")
  val () = copy_to_builder_v(in_bv, 0, in_len - 1, in_len, key)
  val () = put_char_v(key, 10)
  val lrc = (if tool then list_inputs(ph, phlen, in_bv, in_len, true) else 1): int
  val () = (if lrc = 124 then cap_stopped(true, in_bv, in_len)
    else if lrc = 125 then cap_stopped(false, in_bv, in_len) else ())
  val listed = (lrc = 0): bool
  val read = (if ~listed then false
    else let
      val @(lp, lp_len) = str_into_arr("build/.bats_depgen")
      val @(fz_lp, bv_lp) = $A.freeze<byte>(lp)
      val r = (case+ read_whole_m(bv_lp, lp_len) of
        | ~whole_err(_) => false
        | ~whole_ok(ar, piece, m, n) => let
            val @(fz_c, bv_c) = $A.freeze<byte>(piece)
            val ok = put_lines(bv_c, 0, n, m, $B.create(), key, n > 0)
            val () = $A.drop<byte>(fz_c, bv_c)
            val () = whole_free(ar, $A.thaw<byte>(fz_c))
          in ok end): bool
      val () = $A.drop<byte>(fz_lp, bv_lp)
      val () = $A.free<byte>($A.thaw<byte>(fz_lp))
    in r end): bool
  (* a key past the builder's size would have lost bytes *)
  val whole = $B.length(key) < 524288
  val @(ka, kl) = $B.into_arr(key)
  val c = $SHA.proved_init()
  val () = $SHA.proved_update(c, ka, kl)
  val () = $A.free<byte>(ka)
  val digest = $A.alloc<byte>(64)
  val () = $SHA.proved_finish(c, digest)
  val @(fz_d, bv_d) = $A.freeze<byte>(digest)
  val () = copy_to_builder_v(bv_d, 0, 64, 64, hex)
  val () = $A.drop<byte>(fz_d, bv_d)
  val () = $A.free<byte>($A.thaw<byte>(fz_d))
in read && whole end

(* ============================================================
   The check memo (bats#267, item 3)
   ============================================================ *)

(* In check and test mode a module's C is the record that it type-checked.
   Beside it, <C>.key says under what: the text

     bats-memo 1
     names <sha256 of the names of the .sats and .hats files of build/>
     <path>               one line for each file patsopt read for the module
     --                   (cache.bats's list_inputs: its .dats and every
     <size>                file its staloads and includes reach, to the end)
     ...                  one for each path, in order, then build/.bats_stamp's
     <sha256>
     ...                  one for each path, in order, then build/.bats_stamp's

   with a .sats digested as its interface (helpers.bats's memo_entry_size
   and memo_entry_hash). The module is skipped when that text, made again
   from the files as they are now, is the one the key holds: the sizes first
   (a different size is a changed file, with no hashing) and then the
   hashes. No time is read. The list of paths is the key's own, read back
   from it, so patsopt --depgen runs once, when patsopt ran, and not at
   each lookup (bats#253 measured it at 0.4 s a module). A file that
   patsopt would have read had it existed (a .sats of the same name earlier
   on -IATS build -IATS build/src -IATS build/bats_modules) is in no list:
   the names line closes that, as every .sats and .hats name of build/
   (besides the stashes') is in it, so a file added or removed makes every
   module be checked again. The key is written after patsopt and
   check_emitted_flaws passed, to a temporary file renamed into place (so
   it is read whole or not at all), and removed before they run (a failed
   or killed run leaves none). A key that is missing, garbled, cut short or
   of another format is not equal to what its files give, so the module is
   checked. --cold and BATS_COLD ignore every key. *)

#define MEMO_HEAD_LEN 83

(* The sha256 of the sorted names of the .sats and .hats files of build/
   (not those of the stashes of other targets), appended to out as 64 hex
   digits; false when it cannot be had. The listing is made again only when
   names_fresh says build/ may have changed (helpers.bats). *)
fn names_digest (out: !$B.builder_v >> $B.builder_v): bool = let
  val @(lp, lp_len) = str_into_arr("build/.bats_names")
  val @(fz_l, bv_l) = $A.freeze<byte>(lp)
  (* listed once after anything moved a .sats or .hats (names_fresh), not
     for each module; listing it again also removes the graph of
     --depgen's answers, which is only as good as the files it was made
     from *)
  val have = (if names_fresh() then file_exists_m(bv_l, lp_len) else false): bool
  val rc = (if have then 0
    else let
      var a1 : $B.builder_v = $B.create()
      val () = bput_v(a1, "build/.bats_names")
      (* the digests kept for the pass are of files that may have moved *)
      val () = digests_forget()
      val r = sh_script("rm -rf build/.bats_graph build/.bats_dg; find build -path build/.stash -prune -o -type f \\( -name '*.sats' -o -name '*.hats' \\) -print | LC_ALL=C sort > \"$1\"",
        $L.list_vt_cons(mk_arg(a1), $L.list_vt_nil()))
      val () = (if r = 0 then names_set_fresh(true) else ())
    in r end): int
  val ok = (if rc = 0 then put_file_sha256_m(bv_l, lp_len, out) else false): bool
  val () = $A.drop<byte>(fz_l, bv_l)
  val () = $A.free<byte>($A.thaw<byte>(fz_l))
in ok end

(* Up to the end of the line that starts at or after i in c[0, n): the
   position of its line feed, or the end *)
fun line_end {l:agz}{m:pos}{i:nat} .<max(m - i, 0)>.
  (c: !$A.borrow(byte, l, m), i: int i, n: int, m: int m): [r:nat | i <= r] int r =
  if i >= m then i
  else if i >= n then i
  else if byte2int0($A.read<byte>(c, i)) = 10 then i
  else line_end(c, i + 1, n, m)

(* Where the first line of c[i, n) that is "--" starts, or ~1 *)
fun find_rule {l:agz}{m:pos}{i:nat} .<max(m - i, 0)>.
  (c: !$A.borrow(byte, l, m), i: int i, n: int, m: int m): int =
  if i >= m then ~1
  else if i >= n then ~1
  else if byte2int0($A.read<byte>(c, i)) = 45 && peek(c, i + 1, m) = 45
          && peek(c, i + 2, m) = 10 then i
  else let
    val e = line_end(c, i, n, m)
  in find_rule(c, e + 1, n, m) end

(* The size line of each of the paths in c[i, stop), one on each line (each
   ends with a line feed), appended to out; ok and false when a file cannot
   be read *)
fun walk_sizes {l:agz}{m:pos}{i:nat} .<max(m - i, 0)>.
  (c: !$A.borrow(byte, l, m), i: int i, stop: int, m: int m,
   line: $B.builder_v, out: !$B.builder_v >> $B.builder_v, ok: bool): bool =
  if i >= m then let val () = $B.builder_free(line) in ok end
  else if i >= stop then let val () = $B.builder_free(line) in ok end
  else let
    val b = byte2int0($A.read<byte>(c, i))
  in
    if b = 10 then let
      var p = line
      val () = put_char_v(p, 0)
      val @(pa, pl) = $B.into_arr(p)
      val @(fz_pa, bv_pa) = $A.freeze<byte>(pa)
      val good = memo_entry_size(bv_pa, pl, out)
      val () = $A.drop<byte>(fz_pa, bv_pa)
      val () = $A.free<byte>($A.thaw<byte>(fz_pa))
    in walk_sizes(c, i + 1, stop, m, $B.create(), out, ok && good) end
    else let
      var more = line
      val () = put_char_v(more, b)
    in walk_sizes(c, i + 1, stop, m, more, out, ok) end
  end

(* The same for the hash lines *)
fun walk_hashes {l:agz}{m:pos}{i:nat} .<max(m - i, 0)>.
  (c: !$A.borrow(byte, l, m), i: int i, stop: int, m: int m,
   line: $B.builder_v, out: !$B.builder_v >> $B.builder_v, ok: bool): bool =
  if i >= m then let val () = $B.builder_free(line) in ok end
  else if i >= stop then let val () = $B.builder_free(line) in ok end
  else let
    val b = byte2int0($A.read<byte>(c, i))
  in
    if b = 10 then let
      var p = line
      val () = put_char_v(p, 0)
      val @(pa, pl) = $B.into_arr(p)
      val @(fz_pa, bv_pa) = $A.freeze<byte>(pa)
      val good = memo_entry_hash(bv_pa, pl, out)
      val () = $A.drop<byte>(fz_pa, bv_pa)
      val () = $A.free<byte>($A.thaw<byte>(fz_pa))
    in walk_hashes(c, i + 1, stop, m, $B.create(), out, ok && good) end
    else let
      var more = line
      val () = put_char_v(more, b)
    in walk_hashes(c, i + 1, stop, m, more, out, ok) end
  end

(* The head of the key's text: its format, then the names line *)
fn memo_head {ln:agz}{nn:pos}{nl:nat | nl <= nn}
  (names: !$A.borrow(byte, ln, nn), nl: int nl, out: !$B.builder_v >> $B.builder_v): void = let
  val () = bput_v(out, "bats-memo 1\nnames ")
  val () = copy_to_builder_v(names, 0, 64, nl, out)
in put_char_v(out, 10) end

(* The key's text up to and including the sizes, for the paths in
   c[from, stop) (each line ends with a line feed): the head, the paths,
   the rule, their sizes and the stamp's *)
fn memo_sizes_text {ln,lc:agz}{nn:pos}{nl:nat | nl <= nn}{m:pos}{f:nat}
  (names: !$A.borrow(byte, ln, nn), nl: int nl, c: !$A.borrow(byte, lc, m), from: int f, stop: int, m: int m,
   out: !$B.builder_v >> $B.builder_v): bool = let
  val () = memo_head(names, nl, out)
  val () = copy_to_builder_v(c, from, stop, m, out)
  val () = bput_v(out, "--\n")
  val sized = walk_sizes(c, from, stop, m, $B.create(), out, true)
  val () = stamp_digest_sizes(out)
in sized end

(* ... and the hashes, appended to the text memo_sizes_text made *)
fn memo_hashes_text {lc:agz}{m:pos}{f:nat}
  (c: !$A.borrow(byte, lc, m), from: int f, stop: int, m: int m,
   out: !$B.builder_v >> $B.builder_v): bool = let
  val hashed = walk_hashes(c, from, stop, m, $B.create(), out, true)
  val () = stamp_digest_hashes(out)
in hashed end

(* Whether the key at the NUL-terminated path key_bv is what the files it
   lists give now (the same names, the same sizes and then the same hashes,
   the stamp's included): the test of a module's key, and of the closure
   of a fixture's entry (bats#267), which is a key of the same text *)
#pub fn closure_key_equal {lk:agz}{nk:pos}{mk:nat | mk <= nk; mk <= 524288}
  (key_bv: !$A.borrow(byte, lk, nk), mk: int mk): bool

implement closure_key_equal(bv_k, mk) =
  (case+ read_whole_m(bv_k, mk) of
    | ~whole_err(_) => false
    | ~whole_ok(ar, piece, m, n) => let
        val @(fz_c, bv_c) = $A.freeze<byte>(piece)
        val rule = find_rule(bv_c, MEMO_HEAD_LEN, n, m)
        var nb : $B.builder_v = $B.create()
        val named = (if rule >= MEMO_HEAD_LEN then names_digest(nb) else false): bool
        val @(na, nl) = $B.into_arr(nb)
        val @(fz_na, bv_na) = $A.freeze<byte>(na)
        (* the sizes first *)
        var eb : $B.builder_v = $B.create()
        val sized = (if named && nl = 64
          then memo_sizes_text(bv_na, nl, bv_c, MEMO_HEAD_LEN, rule, m, eb) else false): bool
        val @(ea, el) = $B.into_arr(eb)
        val @(fz_e, bv_e) = $A.freeze<byte>(ea)
        val same_sizes = (if sized then file_starts_with(bv_k, mk, bv_e, el) else false): bool
        var hb : $B.builder_v = $B.create()
        val () = (if same_sizes then copy_to_builder_v(bv_e, 0, el, el, hb) else ())
        val hashed = (if same_sizes
          then memo_hashes_text(bv_c, MEMO_HEAD_LEN, rule, m, hb) else false): bool
        val @(ha, hl) = $B.into_arr(hb)
        val @(fz_h, bv_h) = $A.freeze<byte>(ha)
        val equal = (if hashed then file_has_bytes_m(bv_k, mk, bv_h, hl) else false): bool
        val () = $A.drop<byte>(fz_h, bv_h)
        val () = $A.free<byte>($A.thaw<byte>(fz_h))
        val () = $A.drop<byte>(fz_e, bv_e)
        val () = $A.free<byte>($A.thaw<byte>(fz_e))
        val () = $A.drop<byte>(fz_na, bv_na)
        val () = $A.free<byte>($A.thaw<byte>(fz_na))
        val () = $A.drop<byte>(fz_c, bv_c)
        val () = whole_free(ar, $A.thaw<byte>(fz_c))
      in equal end)

(* Whether the C at out_b is still the record of a check of the module
   whose .dats is in_b: the key beside it equals what the files it lists
   give now *)
#pub fn memo_fresh (out_b: $B.builder_v, in_b: $B.builder_v): bool

implement memo_fresh(out_b, in_b) = let
  val @(oa, ol) = $B.into_arr(out_b)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val () = $B.builder_free(in_b)
  val there = file_exists_m(bv_o, ol)
  val @(ka, kl) = $B.into_arr(path_with_m(bv_o, ol, ".key"))
  val @(fz_k, bv_k) = $A.freeze<byte>(ka)
  val fresh = (if ~there then false
    else if is_cold() then false
    else closure_key_equal(bv_k, kl)): bool
  val () = (if fresh && is_verbose() then let
      val () = print! ("  = ")
      val () = print_borrow(bv_o, 0, ol - 1, ol)
    in println! (" (unchanged)") end else ())
  val () = $A.drop<byte>(fz_k, bv_k)
  val () = $A.free<byte>($A.thaw<byte>(fz_k))
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
in fresh end

(* Whether the C at out_b is fresh, in every mode, by the memo: the key
   beside it names the files patsopt read for the module (its .dats, every
   .sats and .hats it staloads or includes and a staloaded dependency's
   .dats, whose templates are instantiated in this module's C: bats#323),
   in a build as in a check (keyword: build-module-keys, bats#716) *)
#pub fn module_fresh (out_b: $B.builder_v, in_b: $B.builder_v): bool

implement module_fresh(out_b, in_b) = memo_fresh(out_b, in_b)

(* Whether the C at out_b is fresh by the memo in check and test mode;
   false in a build, where nothing is skipped (for the modules that were
   never skipped there) *)
#pub fn memo_fresh_in_check (out_b: $B.builder_v, in_b: $B.builder_v): bool

implement memo_fresh_in_check(out_b, in_b) =
  if is_test_mode() then memo_fresh(out_b, in_b)
  else let
    val () = $B.builder_free(out_b)
    val () = $B.builder_free(in_b)
  in false end

(* The key's text for the paths listed in c[0, n) (whole lines): the head
   with names, the paths, the sizes and then the hashes, into b; false when
   a file cannot be read or the list is not whole lines (an empty list is
   one: the closure of a module that reads nothing but itself) *)
fn list_key_text {ln,lc:agz}{nn:pos}{nl:nat | nl <= nn}{m:pos}{n:nat}
  (names: !$A.borrow(byte, ln, nn), nl: int nl, c: !$A.borrow(byte, lc, m), n: int n, m: int m,
   b: !$B.builder_v >> $B.builder_v): bool = let
  val whole_lines = (n = 0 || (n > 0 && peek(c, n - 1, m) = 10)): bool
  val sized = (if whole_lines then memo_sizes_text(names, nl, c, 0, n, m, b) else false): bool
in (if sized then memo_hashes_text(c, 0, n, m, b) else false) end

(* Writes at the NUL-terminated path out_bv the key of the files listed
   (one path a line, each line ending with a line feed) in the file at
   list_bv, as the check memo's keys are written: false when a file cannot
   be read, the key would not fit, or it cannot be written. It is a key of
   the closure of a fixture's check, kept in the fixtures' memo (bats#267),
   and read by closure_key_equal. *)
#pub fn closure_key_write {ll,lo:agz}{nl,no:pos}{lm:nat | lm <= nl; lm <= 524288}{om:nat | om <= no; om <= 524288}
  (list_bv: !$A.borrow(byte, ll, nl), list_len: int lm, out_bv: !$A.borrow(byte, lo, no), out_len: int om): bool

implement closure_key_write(list_bv, list_len, out_bv, out_len) =
  (case+ read_whole_m(list_bv, list_len) of
    | ~whole_err(_) => false
    | ~whole_ok(ar, piece, m, n) => let
        val @(fz_c, bv_c) = $A.freeze<byte>(piece)
        var nb : $B.builder_v = $B.create()
        val named = names_digest(nb)
        val @(na, nl) = $B.into_arr(nb)
        val @(fz_na, bv_na) = $A.freeze<byte>(na)
        var b : $B.builder_v = $B.create()
        val hashed = (if named && nl = 64 then list_key_text(bv_na, nl, bv_c, n, m, b) else false): bool
        val fits = ($B.length(b) < 524288): bool
        val bf = b
        val wrote = (if hashed && fits then (case+ write_settled(out_bv, out_len, write_file_from_builder_m(out_bv, out_len, bf)) of
            | ~Settled() => true
            | ~Failed() => false)
          else let val () = $B.builder_free(bf) in false end): bool
        val () = $A.drop<byte>(fz_na, bv_na)
        val () = $A.free<byte>($A.thaw<byte>(fz_na))
        val () = $A.drop<byte>(fz_c, bv_c)
        val () = whole_free(ar, $A.thaw<byte>(fz_c))
      in wrote end)

(* Writes <out>.key after patsopt passed on the module: names is the
   digest of the names made before patsopt ran (nl bytes; the key is not
   written unless they are the 64 of a sha256), listed whether
   build/.bats_depgen holds this module's files already (module_key made
   it) or list_inputs is to make it. The key is written beside its place
   and renamed into it. *)
fn memo_record {lph,ln,lo,li:agz}{nn:pos}{nl:nat | nl <= nn}{no,ni:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   names: !$A.borrow(byte, ln, nn), nl: int nl, listed: bool,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im): void = let
  val lrc = (if nl <> 64 then 1
    else if listed then 0
    else list_inputs(ph, phlen, in_bv, in_len, true)): int
  val () = (if lrc = 124 then cap_stopped(true, in_bv, in_len)
    else if lrc = 125 then cap_stopped(false, in_bv, in_len) else ())
  val have = (lrc = 0): bool
  (* no key without the list: the module is made again at each run, which
     -v says, so that it is not silent (bats#323) *)
  val () = (if ~have && is_verbose() then let
      val () = print! ("  ! no key for ")
      val () = print_borrow(out_bv, 0, out_len - 1, out_len)
    in println! (" (depgen failed): the module is made again next time") end else ())
  val @(lp, lp_len) = str_into_arr("build/.bats_depgen")
  val @(fz_lp, bv_lp) = $A.freeze<byte>(lp)
  val () = (if ~have then ()
    else (case+ read_whole_m(bv_lp, lp_len) of
      | ~whole_err(_) => ()
      | ~whole_ok(ar, piece, m, n) => let
          val @(fz_c, bv_c) = $A.freeze<byte>(piece)
          var b : $B.builder_v = $B.create()
          val hashed = list_key_text(names, nl, bv_c, n, m, b)
          val fits = ($B.length(b) < 524288): bool
          val @(ba, bl) = $B.into_arr(b)
          val @(fz_b, bv_b) = $A.freeze<byte>(ba)
          val () = (if hashed && ~fits && is_verbose() then let
              val () = print! ("  ! no key for ")
              val () = print_borrow(out_bv, 0, out_len - 1, out_len)
            in println! (": it would reach 524288 bytes, the most bats writes, so the module is checked again next time") end else ())
          val () = (if hashed && fits then let
              val @(ta, tl) = $B.into_arr(path_with_m(out_bv, out_len, ".key.new"))
              val @(fz_t, bv_t) = $A.freeze<byte>(ta)
              var content : $B.builder_v = $B.create()
              val () = copy_to_builder_v(bv_b, 0, bl, bl, content)
              (* said, and the build fails, if the key cannot be written;
                 a key cut short is never moved to its place *)
              val wrote = (case+ write_settled(bv_t, tl, write_file_from_builder_m(bv_t, tl, content)) of
                | ~Settled() => true
                | ~Failed() => false): bool
              val @(ka, kl) = $B.into_arr(path_with_m(out_bv, out_len, ".key"))
              val @(fz_k, bv_k) = $A.freeze<byte>(ka)
              val _ = (if wrote then sh_script("mv -f \"$1\" \"$2\"",
                  $L.list_vt_cons(path_arg_m(bv_t, tl), $L.list_vt_cons(path_arg_m(bv_k, kl), $L.list_vt_nil())))
                else 0): int
              val () = $A.drop<byte>(fz_k, bv_k)
              val () = $A.free<byte>($A.thaw<byte>(fz_k))
              val () = $A.drop<byte>(fz_t, bv_t)
              val () = $A.free<byte>($A.thaw<byte>(fz_t))
            in end else ())
          val () = $A.drop<byte>(fz_b, bv_b)
          val () = $A.free<byte>($A.thaw<byte>(fz_b))
          val () = $A.drop<byte>(fz_c, bv_c)
          val () = whole_free(ar, $A.thaw<byte>(fz_c))
        in end))
  val () = $A.drop<byte>(fz_lp, bv_lp)
  val () = $A.free<byte>($A.thaw<byte>(fz_lp))
in end

(* ============================================================
   The seed's runtime header (runtime-header keyword, bats#624)
   ============================================================ *)

(* Whether the C of this pass is also compiled against the runtime header
   `bats build --to-c` writes, alone: set by do_build for the native pass of
   a project whose bats.toml says seed = true (build/.bats_seed holds the header) *)
val g_seed_check = ref<bool>(false)

#pub fn set_seed_check (on: bool): void

implement set_seed_check (on) = !g_seed_check := on

(* The C out[0, out_len) (a NUL-terminated path) compiled for its syntax with the
   flags of the seed's Makefile and no header but the runtime header, as the seed is
   built from bootstrap/c: an undeclared name (a prelude function the header lacks,
   atspre_exit or atspre_FILE_stdout) is reported with the C's path, its line and the
   name, and the build fails, at check as at build. -Werror=implicit-function-declaration
   because older compilers only warn of a call to an undeclared function. 0 when it
   compiles or the pass is not checked, else 1 *)
#pub fn check_seed_header {lo:agz}{no:pos}{om:nat | om <= no}
  (out_bv: !$A.borrow(byte, lo, no), out_len: int om): int

implement check_seed_header {lo}{no}{om} (out_bv, out_len) =
  if ~(!g_seed_check) then 0 else let
    val (nul_x | exec) = $P.path_of_string_proved("clang")
    val @(fz_x, bv_x) = $A.barr_freeze(exec)
    var a1 = $B.create() val () = bput_v(a1, "clang")
    var a2 = $B.create() val () = bput_v(a2, "-fsyntax-only")
    var a3 = $B.create() val () = bput_v(a3, "-Werror=implicit-function-declaration")
    var a4 = $B.create() val () = bput_v(a4, "-D_ATS_CCOMP_HEADER_NONE_")
    var a5 = $B.create() val () = bput_v(a5, "-D_ATS_CCOMP_EXCEPTION_NONE_")
    var a6 = $B.create() val () = bput_v(a6, "-D_ATS_CCOMP_PRELUDE_NONE_")
    var a7 = $B.create() val () = bput_v(a7, "-D_ATS_CCOMP_RUNTIME_NONE_")
    var a8 = $B.create() val () = bput_v(a8, "-include")
    var a9 = $B.create() val () = bput_v(a9, "build/.bats_seed/_bats_native_runtime.h")
    var a10 = $B.create() val () = bput_v(a10, "-Ibuild/.bats_seed/_bats_native_stubs")
    val rc = run_cmd(nul_x | bv_x, $L.list_vt_cons(mk_arg(a1), $L.list_vt_cons(mk_arg(a2),
      $L.list_vt_cons(mk_arg(a3), $L.list_vt_cons(mk_arg(a4), $L.list_vt_cons(mk_arg(a5),
      $L.list_vt_cons(mk_arg(a6), $L.list_vt_cons(mk_arg(a7), $L.list_vt_cons(mk_arg(a8),
      $L.list_vt_cons(mk_arg(a9), $L.list_vt_cons(mk_arg(a10),
      $L.list_vt_cons(path_arg_m(out_bv, out_len), $L.list_vt_nil()))))))))))))
    val () = $A.cborrow_drop(fz_x, bv_x)
    val () = $A.barr_free($A.barr_thaw(fz_x))
    val () = (if rc <> 0 then let
        val () = prerr! ("error: the C does not compile against _bats_native_runtime.h alone, as the seed in bootstrap/c is built; use only what the header declares\n")
      in set_build_err() end else ())
  in (if rc = 0 then 0 else 1) end

(* ============================================================
   patsopt, through the cache
   ============================================================ *)

#pub fn run_patsopt {lph:agz}{lo:agz}{li:agz}{no,ni:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im): int

(* ============================================================
   patsopt jobs (bats-lang/bats#563, keyword: patsopt jobs): with --jobs above 1 a module whose C is not kept
   starts patsopt and queues a job, and the rest of its run (patsopt_after) is done when the job ends, in the
   parent, oldest job first, so messages and the memo's files come in module order. Everything that is not
   patsopt itself stays serial. A job that ends after a failure was said prints nothing (patsopt_drop). The
   barrier is patsopt_pool_drain. patsopt-jobs.md has the reasons.
   ============================================================ *)

(* What is done after patsopt ended on a module (ran: 0 or its failure; hit: the C was the shared cache's):
   the C put in place, the flaws looked for, kept in the shared cache and the memo's key written. listed: the
   file build/.bats_depgen holds this module's list (module_key made it just before, no other run since) *)
fn patsopt_after {lph,lo,li,ln,ls,le:agz}{no,ni,nn,ns,ne:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}{nl:nat | nl <= nn}{sm:nat | sm <= ns; sm <= 524288}{em:nat | em <= ne; em <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   bv_nma: !$A.borrow(byte, ln, nn), nml: int nl, named: bool, keyed: bool, listed: bool,
   bv_sa: !$A.borrow(byte, ls, ns), sl: int sm, bv_ea: !$A.borrow(byte, le, ne), el: int em,
   hit: bool, ran: int): int = let
  (* patsopt wrote <out>.raw, which relative_c puts at out *)
  val @(ra, rl) = $B.into_arr(path_with_m(out_bv, out_len, ".raw"))
  val @(fz_ra, bv_ra) = $A.freeze<byte>(ra)
  (* a run that failed leaves no C, as before: the old one goes too *)
  val () = (if ran <> 0 then remove_output_m(out_bv, out_len, out_len) else ())
  val rc = (if hit then 0 else if ran <> 0 then ran
    else (case+ relative_c(bv_ra, rl, out_bv, out_len) of
      | CPlaced() => 0
      | CNotPlaced() => let
          val () = prerr! ("error: patsopt's output could not be put in place\n")
          val () = set_build_err()
        in 1 end
      (* said by relative_c, with the file and the reason; no C is left,
         so none is taken for fresh *)
      | CNotWritten() => let
          val () = remove_output_m(out_bv, out_len, out_len)
        in 1 end)): int
  val () = $A.drop<byte>(fz_ra, bv_ra)
  val () = $A.free<byte>($A.thaw<byte>(fz_ra))
  val rc2 = (if rc <> 0 then rc
    else let
      val flawed0 = check_emitted_flaws(out_bv, out_len, in_bv, in_len)
      val flawed = (if flawed0 <> 0 then flawed0 else check_seed_header(out_bv, out_len)): int
      val () = (if flawed <> 0 then remove_output_m(out_bv, out_len, out_len) else ())
    in flawed end): int
  (* kept only when patsopt passed, and what follows it too *)
  val () = (if rc2 <> 0 then ()
    else if hit then ()
    else if ~keyed then ()
    else let
      var e2 : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_ea, 0, el, el, e2)
      var s2 : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_sa, 0, sl, sl, s2)
      val stored = sh_script("set -e; d=$(dirname \"$2\"); mkdir -p \"$d\"; t=$(mktemp \"$d/.tmp.XXXXXX\"); cp \"$1\" \"$t\"; mv -f \"$t\" \"$2\"; cd \"$3\"; if [ -z \"$(find .trimmed -mtime -1 2>/dev/null)\" ]; then touch .trimmed; find . -type f -name '*.c' -mtime +7 -exec rm -f {} +; find . -type f -name '.tmp.*' -mtime +1 -exec rm -f {} +; fi",
        $L.list_vt_cons(path_arg_m(out_bv, out_len), $L.list_vt_cons(mk_arg(e2),
        $L.list_vt_cons(mk_arg(s2), $L.list_vt_nil()))))
      (* shared-cache: size bound; the least recently used entries go when the cache is over the limit, once a process *)
      val () = (if stored <> 0 then ()
        else if !g_cache_pruned then ()
        else let
          val () = !g_cache_pruned := true
          (* shared-cache: README; written beside its place and renamed, only when its text differs, never counted or pruned *)
          var r1 : $B.builder_v = $B.create()
          val () = copy_to_builder_v(bv_sa, 0, sl, sl, r1)
          var r2 : $B.builder_v = $B.create()
          val () = bput_v(r2, bats_inputs_sha256())
          var r3 : $B.builder_v = $B.create()
          val _ = toolchain_digest(ph, phlen, r3)
          val wrote = sh_script("d=$(dirname \"$1\"); r=\"$d/README.md\"; max=${BATS_CACHE_MAX_MB:-}\nif [ -z \"$max\" ]; then max=2048; why='the default, since BATS_CACHE_MAX_MB is not set'\nelse case $max in *[!0-9]*) why=\"the default, since BATS_CACHE_MAX_MB='$max' is not a whole number of megabytes\"; max=2048 ;; *) why='BATS_CACHE_MAX_MB, as set' ;; esac; fi\nt=$(mktemp \"$1/.tmp.XXXXXX\") || exit 1\n{ cat <<'EOF'\n# The bats cache\n\nThis directory is the shared cache of bats (https://github.com/bats-lang/bats), the build tool for ATS2 projects. bats writes this file and the entries below it; nothing else does.\n\nWhat it holds: patsopt's C, one file for each module, in the directory patsopt-1. An entry is kept under a key of what patsopt read (the toolchain, patsopt's arguments, and the module's source with every file it includes or staloads, each by its sha256), so a build in any checkout of a project whose files have the same bytes gets the C back and does not run patsopt.\n\nIs it safe to delete? Yes. Delete this directory, or any file in it: a removed entry is only a miss, the next build runs patsopt and keeps the C again. Nothing else in it needs keeping.\n\nHow entries leave it: an entry not used for 7 days is removed (at most once a day, after a store), and when the entries are over the size limit below, the least recently used go first (a hit counts as a use) until the entries are at nine tenths of the limit. This file is not an entry: it is not counted toward the limit and neither rule removes it.\n\nWhere it is: BATS_CACHE_DIR when that is set, else $XDG_CACHE_HOME/bats/patsopt, else ~/.cache/bats/patsopt. BATS_CACHE_DIR set to nothing means no cache.\n\nTo change the limit, set BATS_CACHE_MAX_MB to a whole number of megabytes in the environment of bats.\n\nEOF\nprintf 'The limit in effect when this file was written: %s MB, from %s.\\n\\n' \"$max\" \"$why\"\nprintf 'Written by bats with the digest of its own inputs %s and the ATS2 toolchain with the digest %s.\\n\\n' \"$2\" \"$3\"\nprintf 'The full note is .claude/rules/shared-cache.md in the bats repository.\\n'; } > \"$t\" || { rm -f \"$t\"; exit 1; }\nchmod 644 \"$t\"\nif cmp -s \"$t\" \"$r\"; then rm -f \"$t\"; else mv -f \"$t\" \"$r\" || { rm -f \"$t\"; exit 1; }; fi\n",
            $L.list_vt_cons(mk_arg(r1), $L.list_vt_cons(mk_arg(r2), $L.list_vt_cons(mk_arg(r3), $L.list_vt_nil()))))
          val () = (if wrote = 0 then ()
            else prerr! ("warning: the README.md of BATS_CACHE_DIR could not be written\n"))
          var s3 : $B.builder_v = $B.create()
          val () = copy_to_builder_v(bv_sa, 0, sl, sl, s3)
          val pruned = sh_script("cd \"$1\" || exit 1; bad=0; max=${BATS_CACHE_MAX_MB:-2048}; case $max in ''|*[!0-9]*) echo \"warning: BATS_CACHE_MAX_MB='$max' is not a whole number of megabytes; 2048 is used\" >&2; max=2048; bad=4 ;; esac; limit=$((max * 1048576)); target=$((limit / 10 * 9)); l=$(mktemp \".tmp.XXXXXX\") || exit 1; trap 'rm -f \"$l\"' EXIT; if stat -c '%Y %s' . >/dev/null 2>&1; then find . -type f -name '*.c' -exec stat -c '%Y %s %n' {} + > \"$l\" 2>/dev/null; else find . -type f -name '*.c' -exec stat -f '%m %z %N' {} + > \"$l\" 2>/dev/null; fi; total=$(awk '{ s += $2 } END { print s + 0 }' \"$l\"); if [ \"$total\" -gt \"$limit\" ]; then LC_ALL=C sort -n \"$l\" | awk -v over=$((total - target)) 'freed < over { print $3; freed += $2 }' | xargs rm -f; fi; exit $bad",
            $L.list_vt_cons(mk_arg(s3), $L.list_vt_nil()))
          (* 4: a limit that is no number, said by the script (sh_script prints stderr of a failure), the default used *)
          val () = (if pruned = 0 || pruned = 4 then ()
            else prerr! ("warning: BATS_CACHE_DIR could not be pruned to BATS_CACHE_MAX_MB\n"))
        in end)
      (* the copy is made beside its place and moved whole, so a failed copy
         leaves no entry a later run could take for the C: said, and the
         build goes on, since the shared cache is not what is built *)
      val () = (if stored = 0 then ()
        else let
          val () = prerr! ("warning: the C of ")
          val () = prerr_seg(out_bv, 0, out_len - 1, out_len)
          val () = prerr! (" could not be kept in BATS_CACHE_DIR\n")
        in end)
    in end)
  val () = (if rc2 <> 0 then ()
    else if named then memo_record(ph, phlen, bv_nma, nml, listed, out_bv, out_len, in_bv, in_len)
    else memo_record(ph, phlen, bv_nma, 0, listed, out_bv, out_len, in_bv, in_len))
in rc2 end

(* A patsopt run begun, with what its end needs: copies of the paths and of the ATS2 home (the caller's
   borrows do not outlive its call), the names digest, the cache entry and store paths *)
datavtype patsopt_job =
  | {lh,lo,li,ln,ls,le:agz}{no,ni,nn,ns,ne:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}{nl:nat | nl <= nn; nl <= 524288}{sm:nat | sm <= ns; sm <= 524288}{em:nat | em <= ne; em <= 524288}
    patsopt_job_mk of (patsopt_started, $A.arr(byte, lh, 12288), int,
      $A.arr(byte, lo, no), int om, $A.arr(byte, li, ni), int im,
      $A.arr(byte, ln, nn), int nl, bool,
      $A.arr(byte, ls, ns), int sm, $A.arr(byte, le, ne), int em, bool)

(* The queue, oldest first; the count is in the type, at most 256 (as cc_pool) *)
datavtype patsopt_pool =
  | {n:nat | n <= 256} patsopt_pool_mk of (int n, $L.list_vt(patsopt_job, n))

val g_patsopt_pool = ref<patsopt_pool>(patsopt_pool_mk(0, $L.list_vt_nil()))

(* How many runs were begun: the slot of a run's stdout file is that count mod the jobs, and at most that many
   runs are in flight, oldest ending first, so no two share a file *)
val g_patsopt_begun = ref<int>(0)

(* A job ends: the run waited for and said (or, after a failure was said already, only waited for), then the
   rest of the module's run *)
fn patsopt_job_end (job: patsopt_job): void = let
  val+ ~patsopt_job_mk(st, pha, phlen, oa, om, ia, im, na, nl, named, sa, sm, ea, em, keyed) = job
  val @(fz_ph, bv_ph) = $A.freeze<byte>(pha)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val @(fz_i, bv_i) = $A.freeze<byte>(ia)
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  val @(fz_s, bv_s) = $A.freeze<byte>(sa)
  val @(fz_e, bv_e) = $A.freeze<byte>(ea)
  val @(ra, rl) = $B.into_arr(path_with_m(bv_o, om, ".raw"))
  val @(fz_r, bv_r) = $A.freeze<byte>(ra)
  val already = has_build_err()
  val rc = (if already then let
      val () = patsopt_drop(st, bv_r, rl)
    in 1 end
    else let
      (* the verbose line, said here so that it keeps its place among the messages *)
      val () = (if is_verbose() then let
          val () = print! ("  + patsopt -o ")
          val () = print_borrow(bv_r, 0, rl, rl)
          val () = print! (" -d ")
          val () = print_borrow(bv_i, 0, im, im)
        in print_newline() end else ())
      val ran = patsopt_end(st, bv_i, im, bv_r, rl)
    in patsopt_after(bv_ph, phlen, bv_o, om, bv_i, im, bv_n, nl, named, keyed, false, bv_s, sm, bv_e, em, false, ran) end): int
  val () = $A.drop<byte>(fz_r, bv_r)
  val () = $A.free<byte>($A.thaw<byte>(fz_r))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
  val () = $A.drop<byte>(fz_s, bv_s)
  val () = $A.free<byte>($A.thaw<byte>(fz_s))
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  val () = $A.drop<byte>(fz_i, bv_i)
  val () = $A.free<byte>($A.thaw<byte>(fz_i))
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
  val () = $A.drop<byte>(fz_ph, bv_ph)
in $A.free<byte>($A.thaw<byte>(fz_ph)) end

(* The oldest jobs end until fewer than j are left *)
fun patsopt_make_room {n:nat | n <= 256}{j:pos | j <= 256} .<n>.
  (xs: $L.list_vt(patsopt_job, n), n: int n, j: int j): [m:nat | m < j] @(int m, $L.list_vt(patsopt_job, m)) =
  if n < j then @(n, xs)
  else (case+ xs of
    | ~$L.list_vt_nil() => @(0, $L.list_vt_nil())
    | ~$L.list_vt_cons(job, rest) => let
        val () = patsopt_job_end(job)
      in patsopt_make_room(rest, n - 1, j) end)

(* The job after the newest *)
fun patsopt_push_last {n:nat} .<n>. (xs: $L.list_vt(patsopt_job, n), job: patsopt_job): $L.list_vt(patsopt_job, n + 1) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_cons(job, $L.list_vt_nil())
  | ~$L.list_vt_cons(x, tl) => $L.list_vt_cons(x, patsopt_push_last(tl, job))

(* Every job ended, oldest first *)
fun patsopt_drain_list {n:nat} .<n>. (xs: $L.list_vt(patsopt_job, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(job, tl) => let
      val () = patsopt_job_end(job)
    in patsopt_drain_list(tl) end

fn patsopt_pool_take (): patsopt_pool = let
  var taken : patsopt_pool = patsopt_pool_mk(0, $L.list_vt_nil())
  val () = ref_exch_elt<patsopt_pool>(g_patsopt_pool, taken)
in taken end

fn patsopt_pool_put (pool: patsopt_pool): void = let
  var back : patsopt_pool = pool
  val () = ref_exch_elt<patsopt_pool>(g_patsopt_pool, back)
in
  case+ back of
  | ~patsopt_pool_mk(_, xs) => patsopt_drain_list(xs)
end

(* Room for one more run: the oldest jobs end until fewer than --jobs are running *)
fn patsopt_pool_room (): void = let
  val j = jobs_effective()
  val+ ~patsopt_pool_mk(n, xs) = patsopt_pool_take()
  val @(m, ys) = patsopt_make_room(xs, n, j)
in patsopt_pool_put(patsopt_pool_mk(m, ys)) end

fn patsopt_pool_submit (job: patsopt_job): void = let
  val j = jobs_effective()
  val+ ~patsopt_pool_mk(n, xs) = patsopt_pool_take()
  val @(m, ys) = patsopt_make_room(xs, n, j)
in patsopt_pool_put(patsopt_pool_mk(m + 1, patsopt_push_last(ys, job))) end

(* The barrier: every patsopt job ended, so every C is in place and every key written *)
#pub fn patsopt_pool_drain (): void

implement patsopt_pool_drain () = let
  val+ ~patsopt_pool_mk(_, xs) = patsopt_pool_take()
in patsopt_drain_list(xs) end

(* patsopt, through the cache *)
fn patsopt_body {lph:agz}{lo:agz}{li:agz}{no,ni:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im): int = let
  val () = key_drop(out_bv, out_len)
  (* the names of the files patsopt could read, as they are before it runs
     (see the check memo): in a build too (bats#323, bats#716) *)
  var nm : $B.builder_v = $B.create()
  val named = names_digest(nm)
  val @(nma, nml) = $B.into_arr(nm)
  val @(fz_nma, bv_nma) = $A.freeze<byte>(nma)
  var dir : $B.builder_v = $B.create()
  val shared = cache_dir(dir)
  var hex : $B.builder_v = $B.create()
  val keyed = (if shared then module_key(ph, phlen, out_bv, out_len, in_bv, in_len, hex) else false): bool
  (* <dir>/<format>, and the entry <dir>/<format>/<2 hex>/<hex>.c *)
  val @(da, dl) = $B.into_arr(dir)
  val @(fz_da, bv_da) = $A.freeze<byte>(da)
  var store : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv_da, 0, dl, dl, store)
  val () = put_char_v(store, 47)
  val () = bput_v(store, CACHE_DIR_NAME)
  val () = $A.drop<byte>(fz_da, bv_da)
  val () = $A.free<byte>($A.thaw<byte>(fz_da))
  val @(ha, hl) = $B.into_arr(hex)
  val @(fz_ha, bv_ha) = $A.freeze<byte>(ha)
  val @(sa, sl) = $B.into_arr(store)
  val @(fz_sa, bv_sa) = $A.freeze<byte>(sa)
  var entry : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv_sa, 0, sl, sl, entry)
  val () = put_char_v(entry, 47)
  val () = copy_to_builder_v(bv_ha, 0, 2, hl, entry)
  val () = put_char_v(entry, 47)
  val () = copy_to_builder_v(bv_ha, 0, hl, hl, entry)
  val () = bput_v(entry, ".c")
  val @(ea, el) = $B.into_arr(entry)
  val @(fz_ea, bv_ea) = $A.freeze<byte>(ea)
  val () = $A.drop<byte>(fz_ha, bv_ha)
  val () = $A.free<byte>($A.thaw<byte>(fz_ha))
  (* a hit: the entry copied into place, and touched for eviction *)
  val hit = (if ~keyed then false
    else let
      var e1 : $B.builder_v = $B.create()
      val () = copy_to_builder_v(bv_ea, 0, el, el, e1)
      (* copied beside the C and renamed into place, as relative_c does *)
      val rc = sh_script("[ -f \"$1\" ] || exit 3; cp \"$1\" \"$2.new\" && mv -f \"$2.new\" \"$2\" && touch \"$1\"",
        $L.list_vt_cons(mk_arg(e1), $L.list_vt_cons(path_arg_m(out_bv, out_len), $L.list_vt_nil())))
    in rc = 0 end): bool
  val () = (if hit && is_verbose() then let
      val () = print! ("  + patsopt -o ")
      val () = print_borrow(out_bv, 0, out_len, out_len)
      val () = print! (" -d ")
      val () = print_borrow(in_bv, 0, in_len, in_len)
    in println! (" (cached)") end else ())
  val jobs = jobs_effective()
in
  if ~hit && jobs > 1 then let
    (* patsopt is started and the rest of the run waits for the job's end (patsopt_after) *)
    val @(ra, rl) = $B.into_arr(path_with_m(out_bv, out_len, ".raw"))
    val @(fz_ra, bv_ra) = $A.freeze<byte>(ra)
    val slot = !g_patsopt_begun mod jobs
    val () = !g_patsopt_begun := !g_patsopt_begun + 1
    val st = patsopt_start(ph, phlen, bv_ra, rl, in_bv, in_len, slot, false)
    val () = $A.drop<byte>(fz_ra, bv_ra)
    val () = $A.free<byte>($A.thaw<byte>(fz_ra))
    val pha = $A.alloc<byte>(12288)
    val () = $S.copy_from_borrow(ph, 0, 12288, pha, 0, 12288, 12288)
    var ob : $B.builder_v = $B.create()
    val () = copy_to_builder_v(out_bv, 0, out_len, out_len, ob)
    val @(oa, ol) = $B.into_arr(ob)
    var ib : $B.builder_v = $B.create()
    val () = copy_to_builder_v(in_bv, 0, in_len, in_len, ib)
    val @(ia, il) = $B.into_arr(ib)
    val () = $A.drop<byte>(fz_nma, bv_nma)
    val () = $A.drop<byte>(fz_ea, bv_ea)
    val () = $A.drop<byte>(fz_sa, bv_sa)
    val () = patsopt_pool_submit(patsopt_job_mk(st, pha, phlen, oa, ol, ia, il,
      $A.thaw<byte>(fz_nma), nml, named, $A.thaw<byte>(fz_sa), sl, $A.thaw<byte>(fz_ea), el, keyed))
  in 0 end
  else let
    (* patsopt run here, as the serial build does *)
    val @(ra, rl) = $B.into_arr(path_with_m(out_bv, out_len, ".raw"))
    val @(fz_ra, bv_ra) = $A.freeze<byte>(ra)
    val ran = (if hit then 0 else patsopt_only(ph, phlen, bv_ra, rl, in_bv, in_len)): int
    val () = $A.drop<byte>(fz_ra, bv_ra)
    val () = $A.free<byte>($A.thaw<byte>(fz_ra))
    val rc2 = patsopt_after(ph, phlen, out_bv, out_len, in_bv, in_len, bv_nma, nml, named, keyed, keyed, bv_sa, sl, bv_ea, el, hit, ran)
    val () = $A.drop<byte>(fz_nma, bv_nma)
    val () = $A.free<byte>($A.thaw<byte>(fz_nma))
    val () = $A.drop<byte>(fz_ea, bv_ea)
    val () = $A.free<byte>($A.thaw<byte>(fz_ea))
    val () = $A.drop<byte>(fz_sa, bv_sa)
    val () = $A.free<byte>($A.thaw<byte>(fz_sa))
  in rc2 end
end

implement run_patsopt (ph, phlen, out_bv, out_len, in_bv, in_len) = let
  (* the oldest runs end first, so a failure they have is known before this one begins *)
  val () = patsopt_pool_room()
in
  if has_build_err() then 1 else patsopt_body(ph, phlen, out_bv, out_len, in_bv, in_len)
end
