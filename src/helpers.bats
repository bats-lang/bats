(* helpers -- shared utilities for the bats compiler *)

#include "share/atspre_staload.hats"

#use argparse as AP
#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use list as L
#use path as PA
#use process as P
#use result as R
#use str as S
#use sha256 as SHA
#use toml as T

(* ============================================================
   Proven byte reads
   ============================================================ *)

(* A position in a buffer. Indexed, so a read at it is proven in bounds
   by the comparisons in peek, with no cast. *)
#pub typedef pos_t = [p:int] int p

(* Byte at p, or 0 outside [0, m), the first m bytes of src (an array may
   be larger than the bytes written to it: a builder's own array, bats#327) *)
#pub fn peek {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (src: !$A.borrow(byte, l, n), p: int p, m: int m): int

implement peek (src, p, m) =
  if p < 0 then 0
  else if p >= m then 0
  else byte2int0($A.read<byte>(src, p))

(* Byte at p of an array, or 0 outside [0, n). *)
#pub fn peek_arr {l:agz}{n:pos}{p:int}
  (buf: !$A.arr(byte, l, n), p: int p, n: int n): int

implement peek_arr (buf, p, n) =
  if p < 0 then 0
  else if p >= n then 0
  else byte2int0($A.get<byte>(buf, p))

(* Writes byte v at p of an array; does nothing outside [0, n). *)
#pub fn poke_arr {l:agz}{n:pos}{p:int}
  (buf: !$A.arr(byte, l, n), p: int p, n: int n, v: int): void

implement poke_arr (buf, p, n, v) =
  if p < 0 then ()
  else if p >= n then ()
  else $A.set<byte>(buf, p, int2byte0(v))

(* First NUL at or after p, or p itself when p is outside [0, n]. *)
#pub fn find_null_from {l:agz}{n:pos}{p:int}
  (buf: !$A.arr(byte, l, n), p: int p, n: int n): pos_t

implement find_null_from (buf, p, n) =
  if p < 0 then p
  else if p > n then p
  else $S.find_null_at(buf, p, n)

(* First NUL of bv[p, m) at or after p, or m when there is none; p itself
   when p is outside [0, m] *)
fun nul_within {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (bv: !$A.borrow(byte, l, n), i: int i, m: int m): [r:nat | i <= r; r <= m] int r =
  if i >= m then i
  else if byte2int0($A.read<byte>(bv, i)) = 0 then i
  else nul_within(bv, i + 1, m)

(* The first NUL of bv[i, m), or m, proved to lie in [i, m] *)
#pub fn nul_in {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m}
  (bv: !$A.borrow(byte, l, n), i: int i, m: int m): [r:nat | i <= r; r <= m] int r

implement nul_in (bv, i, m) = nul_within(bv, i, m)

#pub fn find_null_bv_from {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m): pos_t

implement find_null_bv_from (bv, p, m) =
  if p < 0 then p
  else if p > m then p
  else nul_within(bv, p, m)

(* ============================================================
   Opening a path at its own length
   ============================================================ *)

(* A path in bats is a string in an array of its own size (bats#368: the
   builder's text, by into_arr, not a copy of 524288 bytes), and the file
   package copies the whole of the length it is given to make the C
   string: file_open of such a path allocated, zeroed and copied 512 KiB
   to open a name of 60 bytes (bats#296: 20,000 opens made 37% of an
   unchanged check's instructions, and the zeroing 19% more). These open
   the path at its own length: the bytes up to and including its first
   NUL are copied into an array of that size, which is the path the file
   package is given. A path with no NUL in the first m bytes is given
   whole, with a NUL after it. *)

fun fill_path {l:agz}{lc:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (p: !$A.borrow(byte, l, n), c: !$A.arr(byte, lc, k + 1), i: int i, k: int k): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(c, i, $A.read<byte>(p, i))
  in fill_path(p, c, i + 1, k) end

(* The path's bytes up to its first NUL, and that NUL, in an array of
   their number *)
fn path_short {l:agz}{n:pos}{m:nat | m <= n; m <= 524288} (p: !$A.borrow(byte, l, n), m: int m)
  : [k:pos | k <= 524289][lc:agz] @($A.arr(byte, lc, k), int k) = let
  val z = nul_within(p, 0, m)
  val c = $A.alloc<byte>(z + 1)
  val () = fill_path(p, c, 0, z)
in @(c, z + 1) end

(* ... of the path in the first m bytes of an array of n: a builder's own
   array holds the path and is larger than it (bats#327) *)
#pub fn file_open_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m, access: $F.access, opening: $F.opening, mode: int)
  : $R.result($F.fd, $F.io_error)

implement file_open_m (p, m, access, opening, mode) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.file_open(bv, k, access, opening, mode)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* $F.file_open of the path p[0, n) at its own length *)
#pub fn file_open_n {l:agz}{n:pos | n < 1048576}
  (p: !$A.borrow(byte, l, n), n: int n, access: $F.access, opening: $F.opening, mode: int)
  : $R.result($F.fd, $F.io_error)

implement file_open_n (p, n, access, opening, mode) =
  if n <= 524288 then file_open_m(p, n, access, opening, mode)
  else $F.file_open(p, n, access, opening, mode)

(* $F.file_exists of the path at its own length, in the first m bytes *)
#pub fn file_exists_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m): bool

implement file_exists_m (p, m) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.file_exists(bv, k)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* ... of a path in the first m bytes of an array of n *)
#pub fn dir_open_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m): $R.result($F.dir, $F.io_error)

implement dir_open_m (p, m) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.dir_open(bv, k)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* $F.dir_read of the path at its own length, in the first m bytes of an
   array of n *)
#pub fn dir_read_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m): $R.result([k:nat] $F.entries(k), $F.io_error)

implement dir_read_m (p, m) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.dir_read(bv, k)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* $F.file_mkdir of the path at its own length, in the first m bytes of an
   array of n (the length path_short gives is positive by its type) *)
#pub fn file_mkdir_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m, mode: int): $R.result(int, $F.io_error)

implement file_mkdir_m (p, m, mode) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.file_mkdir(bv, k, mode)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* $F.file_chdir of the path at its own length, in the first m bytes of an
   array of n *)
#pub fn file_chdir_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m): $R.result(int, $F.io_error)

implement file_chdir_m (p, m) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.file_chdir(bv, k)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* $F.file_mode of the path at its own length, in the first m bytes of an
   array of n *)
#pub fn file_mode_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m): $R.result([k:nat | k <= 4095] int k, $F.io_error)

implement file_mode_m (p, m) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.file_mode(bv, k)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* $F.file_chmod of the path at its own length, in the first m bytes of an
   array of n *)
#pub fn file_chmod_m {l:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, l, n), m: int m, mode: int): $R.result(int, $F.io_error)

implement file_chmod_m (p, m, mode) = let
  val @(c, k) = path_short(p, m)
  val @(fz, bv) = $A.freeze<byte>(c)
  val r = $F.file_chmod(bv, k, mode)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* ============================================================
   Global state using ATS2 refs (replaces C statics)
   ============================================================ *)

val g_verbose = ref<bool>(false)
val g_quiet = ref<bool>(false)
val g_test_mode = ref<bool>(false)
val g_cold = ref<bool>(false)
val g_deny_deprecated = ref<bool>(false)
val g_names_fresh = ref<bool>(false)
val g_lock_dev = ref<bool>(false)
val g_repo: ref(string) = ref("")
val g_bin: ref(string) = ref("")
val g_to_c = ref<bool>(false)
val g_to_c_done = ref<bool>(false)
val g_self_path: ref(string) = ref("")
val g_build_err = ref<bool>(false)
(* The machine slot this bats holds (bats-lang/bats#252): its number
   plus 1, 0 when it holds none *)
val g_slot_held = ref<int>(0)
val g_exit_code = ref<int>(0)
(* The optional cap on every patsopt run (BATS_PATSOPT_TIMEOUT_S,
   BATS_PATSOPT_MEM_MB): whether the environment was read, the seconds
   and the megabytes (0: no cap), and the status bats exits with when
   the cap ended a run (0 when none did) *)
val g_cap_read = ref<bool>(false)
val g_cap_secs = ref<int>(0)
val g_cap_mb = ref<int>(0)
val g_cap_exit = ref<int>(0)

#pub fn is_verbose(): bool

#pub fn is_quiet(): bool

#pub fn is_test_mode(): bool

#pub fn is_to_c(): bool

#pub fn set_verbose(v: bool): void

#pub fn set_quiet(v: bool): void

#pub fn set_test_mode(v: bool): void

#pub fn set_cold(v: bool): void

(* --deny-deprecated: a use of a function the package marks #deprecated is an error (keyword: deprecated) *)
#pub fn set_deny_deprecated(v: bool): void

#pub fn is_deny_deprecated(): bool

(* Whether the listing of the names of build/'s .sats and .hats (the check
   memo's `names`, build/.bats_names) is still the one of build/ as it is:
   it is made once after anything that adds, removes or moves such a file
   (a .sats emitted, build/ swapped in, the orphans pruned) and not for
   each module *)
#pub fn names_fresh (): bool

#pub fn names_set_fresh (v: bool): void

#pub fn set_lock_dev(v: bool): void

#pub fn is_lock_dev(): bool

#pub fn set_repo {sn:nat} (s: string sn): void

#pub fn get_repo(): string

#pub fn set_bin {sn:nat} (s: string sn): void

#pub fn get_bin(): string

(* Whether --to-c was given: the build writes C to a directory *)
#pub fn set_to_c(v: bool): void

(* Whether the --to-c output was written *)
#pub fn set_to_c_done(v: bool): void

#pub fn is_to_c_done(): bool

#pub fn set_self_path {sn:nat} (s: string sn): void

#pub fn get_self_path(): string

#pub fn set_build_err(): void

#pub fn has_build_err(): bool

#pub fn clear_build_err(): void

(* The status bats exits with when no error was recorded (bats run
   passes on its program's). *)
#pub fn set_exit_code(v: int): void

#pub fn get_exit_code(): int

(* The status bats exits with when a build error was recorded, as
   patsopt_only sets it when a cap ended a patsopt run: 124 for the time
   cap, 125 for the memory cap, 0 when no cap did (the status is 1) *)
#pub fn get_cap_exit(): int

implement is_verbose() = !g_verbose
implement is_quiet() = !g_quiet
implement is_test_mode() = !g_test_mode
implement is_to_c() = !g_to_c
implement set_verbose(v) = !g_verbose := v
implement set_quiet(v) = !g_quiet := v
implement set_test_mode(v) = !g_test_mode := v
implement set_cold(v) = !g_cold := v
implement set_deny_deprecated(v) = !g_deny_deprecated := v
implement is_deny_deprecated() = !g_deny_deprecated
implement names_fresh () = !g_names_fresh
implement names_set_fresh (v) = !g_names_fresh := v
implement set_lock_dev(v) = !g_lock_dev := v
implement is_lock_dev() = !g_lock_dev
implement set_repo(s) = !g_repo := s
implement get_repo() = !g_repo
implement set_bin(s) = !g_bin := s
implement get_bin() = !g_bin
implement set_to_c(v) = !g_to_c := v
implement set_to_c_done(v) = !g_to_c_done := v
implement is_to_c_done() = !g_to_c_done
implement set_self_path(s) = !g_self_path := s
implement get_self_path() = !g_self_path
implement set_build_err() = !g_build_err := true
implement has_build_err() = !g_build_err
implement clear_build_err() = !g_build_err := false
implement set_exit_code(v) = !g_exit_code := v
implement get_exit_code() = !g_exit_code
implement get_cap_exit() = !g_cap_exit

(* ============================================================
   String builder helpers
   ============================================================ *)

(* buf[i, len) to stdout, stopping at the end of buf *)
#pub fn print_arr {l:agz}{n:pos}  (buf: !$A.arr(byte, l, n), i: pos_t, len: int, max: int n): void

implement print_arr(buf, i, len, max) = let
  fun loop {l:agz}{n:pos}{j:nat | j <= n} .<n - j>.
    (buf: !$A.arr(byte, l, n), j: int j, len: int, max: int n): void =
    if j >= max then ()
    else if j >= len then ()
    else let
      val () = print_char(int2char0(byte2int0($A.get<byte>(buf, j))))
    in loop(buf, j + 1, len, max) end
in
  if i < 0 then loop(buf, 0, len, max)
  else if i > max then ()
  else loop(buf, i, len, max)
end

#pub fn is_dot_or_dotdot {l:agz}{n:pos}
  (ent: !$A.arr(byte, l, n), len: int, max: int n): bool

implement is_dot_or_dotdot(ent, len, max) =
  if len = 1 then
    $AR.eq_int_int(byte2int0($A.get<byte>(ent, 0)), 46)
  else if len = 2 then
    $AR.eq_int_int(byte2int0($A.get<byte>(ent, 0)), 46) &&
    $AR.eq_int_int(peek_arr(ent, 1, max), 46)
  else false

(* ============================================================
   Filename matchers
   ============================================================ *)

(* Whether ent[0, len) ends with the chars sfx. *)
#pub fn ent_has_suffix {l:agz}{n:pos}{k:nat | k <= n}{m:pos | m <= 1048576}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n, sfx: &(@[char][m]), m: int m): bool

implement ent_has_suffix(ent, len, max, sfx, m) = let
  val @(f, b) = $A.freeze<byte>($S.from_char_array(sfx, m))
  val r = $S.has_suffix(ent, len, max, b, m)
  val () = $A.drop<byte>(f, b)
  val () = $A.free<byte>($A.thaw<byte>(f))
in r end

(* Whether ent[0, len) is exactly the chars s. *)
#pub fn ent_name_eq {l:agz}{n:pos}{k:nat | k <= n}{m:pos | m <= 1048576}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n, s: &(@[char][m]), m: int m): bool

implement ent_name_eq(ent, len, max, s, m) = let
  val @(f, b) = $A.freeze<byte>($S.from_char_array(s, m))
  val r = $S.name_eq(ent, len, max, b, m)
  val () = $A.drop<byte>(f, b)
  val () = $A.free<byte>($A.thaw<byte>(f))
in r end

(* Whether a byte can be part of an identifier *)
#pub fn is_ident_byte(b: int): bool

implement is_ident_byte(b) =
  (b >= 97 && b <= 122) ||
  (b >= 65 && b <= 90) ||
  (b >= 48 && b <= 57) ||
  $AR.eq_int_int(b, 95)

(* Whether src[pos, pos + m) spells the chars lit. *)
(* ============================================================
   The prelude's non-linear builders
   ============================================================ *)

(* What a word of the ATS prelude, or of libats/ML, builds that is boxed
   and not linear: allocated, and never freed without a garbage
   collector (bats-lang/bats#228) *)
#pub datatype prelude_build = NoPreludeBuild | BuildsList | BuildsOption | BuildsStream

(* The words, each followed by one space, in a table for each first letter (below) so that a token is looked for only among the words that begin as it does (bats#368). Enumerated from the prelude's
   SATS files (list.sats, option.sats, stream.sats, stream_vt.sats,
   grandom.sats, basics_dyn.sats) and libats/ML's basis.sats: the
   constructors of list, option and stream_con, the nil and cons macros,
   and every function whose result is a non-linear list, option or
   stream built from something that is not one (list_tail, which shares
   a list it is given, is not) *)

(* The end of the table's word that starts at i: the next space, or the
   table's end *)
fun table_word_end {t:nat}{i:nat | i <= t} .<t - i>.
  (table: string t, table_len: int t, i: int i): [j:nat | i <= j; j <= t] int j =
  if i >= table_len then i
  else if string_get_at(table, i) = ' ' then i
  else table_word_end(table, table_len, i + 1)

(* Whether src[s, s + k) holds table[i, i + k) *)
fun table_bytes_match {l:agz}{n:pos}{p:int}{t:nat}{i,k:nat | i + k <= t} .<k>.
  (src: !$A.borrow(byte, l, n), s: int p, max: int n, table: string t, i: int i, k: int k): bool =
  if k <= 0 then true
  else if peek(src, s, max) = char2int0(string_get_at(table, i)) then
    table_bytes_match(src, s + 1, max, table, i + 1, k - 1)
  else false

(* Whether src[s, s + len) is one of the words of table[i, ...) *)
fun in_table {l:agz}{n:pos}{p:int}{t:nat}{i:nat | i <= t} .<t - i>.
  (src: !$A.borrow(byte, l, n), s: int p, len: int, max: int n,
   table: string t, table_len: int t, i: int i): bool =
  if i >= table_len then false
  else let
    val j = table_word_end(table, table_len, i)
  in
    if j - i = len && table_bytes_match(src, s, max, table, i, j - i) then true
    else if j >= table_len then false
    else in_table(src, s, len, max, table, table_len, j + 1)
  end

fn in_word_table {l:agz}{n:pos}{p:int}{t:nat}
  (src: !$A.borrow(byte, l, n), s: int p, len: int, max: int n, table: string t): bool =
  in_table(src, s, len, max, table, g1u2i(string1_length(table)), 0)

(* Whether src[s, s + len) is one of the words of table, all of which begin with lead *)
fn in_bucket {l:agz}{n:pos}{p:int}{d,t:nat}
  (src: !$A.borrow(byte, l, n), s: int p, len: int, max: int n, lead: string d, table: string t): bool = let
  val lead_len = g1u2i(string1_length(lead))
in
  if len < lead_len then false
  else if ~(table_bytes_match(src, s, max, lead, 0, lead_len)) then false
  else in_word_table(src, s, len, max, table)
end

(* Whether src[s, s + len), which begins with c, is a word of the prelude that builds a non-linear list *)
fn list_builds {l:agz}{n:pos}{p:int}
  (src: !$A.borrow(byte, l, n), s: int p, len: int, max: int n, c: int): bool =
  if c = 108 then in_bucket(src, s, len, max, "list", "list_cons list_nil list_append list_append1_vt list_reverse_append list_reverse_append1_vt list_insert_at list_remove_at list_takeout_at list_fset_at list_fexch_at list_split_at list_tuple_0 list_tuple_1 list_tuple_2 list_tuple_3 list_tuple_4 list_tuple_5 list_tuple_6 list_of_list_vt list_vt2t list0 list0_cons list0_nil ")
  else if c = 110 then in_bucket(src, s, len, max, "nil", "nil nil0 ")
  else if c = 99 then in_bucket(src, s, len, max, "cons", "cons cons0 ")
  else if c = 103 then in_bucket(src, s, len, max, "grandom_list", "grandom_list ")
  else false

(* ... a non-linear option *)
fn option_builds {l:agz}{n:pos}{p:int}
  (src: !$A.borrow(byte, l, n), s: int p, len: int, max: int n, c: int): bool =
  if c = 83 then in_bucket(src, s, len, max, "Some", "Some Some0 ")
  else if c = 78 then in_bucket(src, s, len, max, "None", "None None0 ")
  else if c = 111 then in_bucket(src, s, len, max, "option", "option_some option_none option_of_option_vt option_vt2t option0 ")
  else false

(* ... a non-linear stream *)
fn stream_builds {l:agz}{n:pos}{p:int}
  (src: !$A.borrow(byte, l, n), s: int p, len: int, max: int n, c: int): bool =
  if c = 115 then in_bucket(src, s, len, max, "stream_", "stream_cons stream_nil stream_append stream_concat stream_cross stream_differ stream_drop_exn stream_filter stream_filter_cloref stream_filter_fun stream_imap stream_imap_cloref stream_imap_fun stream_inter stream_labelize stream_make_cons stream_make_nil stream_make_sing stream_map stream_map2 stream_map2_cloref stream_map2_fun stream_map_cloref stream_map_fun stream_merge stream_merge_cloref stream_merge_fun stream_mergeq stream_mergeq_cloref stream_mergeq_fun stream_scan stream_scan_cloref stream_scan_fun stream_symdiff stream_tabulate stream_tabulate_cloref stream_tabulate_fun stream_tail_exn stream_union stream_vt2t stream_zip ")
  else false


(* Whether build is the kind of build kind *)
#pub fn prelude_build_is (build: prelude_build, kind: prelude_build): bool

implement prelude_build_is (build, kind) =
  case+ (build, kind) of
  | (NoPreludeBuild(), NoPreludeBuild()) => true
  | (BuildsList(), BuildsList()) => true
  | (BuildsOption(), BuildsOption()) => true
  | (BuildsStream(), BuildsStream()) => true
  | (_, _) => false

#pub fn prelude_build_of {l:agz}{n:pos}{p,q:int}
  (src: !$A.borrow(byte, l, n), s: int p, e: int q, max: int n): prelude_build

implement prelude_build_of (src, s, e, max) = let
  val len = e - s
in
  if len <= 0 then NoPreludeBuild()
  else let
    val first = peek(src, s, max)
  in
    if list_builds(src, s, len, max, first) then BuildsList()
    else if option_builds(src, s, len, max, first) then BuildsOption()
    else if stream_builds(src, s, len, max, first) then BuildsStream()
    else NoPreludeBuild()
  end
end

(* A package's kind: a library (kind = "lib", the default) or a binary
   (kind = "bin") *)
#pub datatype package_kind = Library | Binary

#pub fn lit_at {l:agz}{n:pos}{mx:nat | mx <= n}{m:pos | m <= 1048576}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int mx, lit: &(@[char][m]), m: int m): bool

(* Whether src[p, p + m) is lit[0, m) from index i, compared in place: literal compare, lexer.md *)
fun lit_cmp {l:agz}{n:pos}{m:pos}{p:nat | p + m <= n}{i:nat | i <= m} .<m - i>.
  (src: !$A.borrow(byte, l, n), p: int p, lit: &(@[char][m]), m: int m, i: int i): bool =
  if i >= m then true
  else let
    val c = char2int0(lit.[i])
    val want = (if c < 0 then c + 256 else c): int
  in
    if byte2int0($A.read<byte>(src, p + i)) = want then lit_cmp(src, p, lit, m, i + 1)
    else false
  end

implement lit_at(src, pos, max, lit, m) =
  if pos < 0 then false
  else if pos + m > max then false
  else lit_cmp(src, pos, lit, m, 0)

#pub fn has_bats_ext {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement has_bats_ext(ent, len, max) = let
  var c = @[char][5]('.', 'b', 'a', 't', 's')
in ent_has_suffix(ent, len, max, c, 5) end

#pub fn has_dats_ext {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement has_dats_ext(ent, len, max) = let
  var c = @[char][5]('.', 'd', 'a', 't', 's')
in ent_has_suffix(ent, len, max, c, 5) end

#pub fn has_dats_c_ext {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement has_dats_c_ext(ent, len, max) = let
  var c = @[char][7]('_', 'd', 'a', 't', 's', '.', 'c')
in ent_has_suffix(ent, len, max, c, 7) end

#pub fn has_dats_o_ext {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement has_dats_o_ext(ent, len, max) = let
  var c = @[char][7]('_', 'd', 'a', 't', 's', '.', 'o')
in ent_has_suffix(ent, len, max, c, 7) end

#pub fn has_sha256_ext {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement has_sha256_ext(ent, len, max) = let
  var c = @[char][7]('.', 's', 'h', 'a', '2', '5', '6')
in ent_has_suffix(ent, len, max, c, 7) end

#pub fn has_lib_dats_c_sfx {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement has_lib_dats_c_sfx(ent, len, max) = let
  var c = @[char][10]('l', 'i', 'b', '_', 'd', 'a', 't', 's', '.', 'c')
in ent_has_suffix(ent, len, max, c, 10) end

#pub fn has_lib_dats_o_sfx {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement has_lib_dats_o_sfx(ent, len, max) = let
  var c = @[char][10]('l', 'i', 'b', '_', 'd', 'a', 't', 's', '.', 'o')
in ent_has_suffix(ent, len, max, c, 10) end

#pub fn is_lib_bats {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement is_lib_bats(ent, len, max) = let
  var c = @[char][8]('l', 'i', 'b', '.', 'b', 'a', 't', 's')
in ent_name_eq(ent, len, max, c, 8) end

#pub fn is_lib_dats {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement is_lib_dats(ent, len, max) = let
  var c = @[char][8]('l', 'i', 'b', '.', 'd', 'a', 't', 's')
in ent_name_eq(ent, len, max, c, 8) end

#pub fn is_lib_dats_c {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement is_lib_dats_c(ent, len, max) = let
  var c = @[char][10]('l', 'i', 'b', '_', 'd', 'a', 't', 's', '.', 'c')
in ent_name_eq(ent, len, max, c, 10) end

#pub fn is_lib_dats_o {l:agz}{n:pos}{k:nat | k <= n}
  (ent: !$A.arr(byte, l, n), len: int k, max: int n): bool

implement is_lib_dats_o(ent, len, max) = let
  var c = @[char][10]('l', 'i', 'b', '_', 'd', 'a', 't', 's', '.', 'o')
in ent_name_eq(ent, len, max, c, 10) end

(* Keyword and literal matchers: whether src[pos, pos + len) spells it. *)

#pub fn lit_as {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_as(src, pos, max) = let
  var c = @[char][2]('a', 's')
in lit_at(src, pos, max, c, 2) end

#pub fn lit_begin {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_begin(src, pos, max) = let
  var c = @[char][5]('b', 'e', 'g', 'i', 'n')
in lit_at(src, pos, max, c, 5) end

#pub fn lit_binary {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_binary(src, pos, max) = let
  var c = @[char][6]('b', 'i', 'n', 'a', 'r', 'y')
in lit_at(src, pos, max, c, 6) end

#pub fn lit_dollar_UNITTEST {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_dollar_UNITTEST(src, pos, max) = let
  var c = @[char][9]('$', 'U', 'N', 'I', 'T', 'T', 'E', 'S', 'T')
in lit_at(src, pos, max, c, 9) end

#pub fn lit_dollar_UNSAFE {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_dollar_UNSAFE(src, pos, max) = let
  var c = @[char][7]('$', 'U', 'N', 'S', 'A', 'F', 'E')
in lit_at(src, pos, max, c, 7) end

#pub fn lit_dot_slash {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_dot_slash(src, pos, max) = let
  var c = @[char][2]('.', '/')
in lit_at(src, pos, max, c, 2) end

#pub fn lit_end {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_end(src, pos, max) = let
  var c = @[char][3]('e', 'n', 'd')
in lit_at(src, pos, max, c, 3) end

#pub fn lit_exthash {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_exthash(src, pos, max) = let
  var c = @[char][4]('e', 'x', 't', '#')
in lit_at(src, pos, max, c, 4) end

#pub fn lit_fun {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_fun(src, pos, max) = let
  var c = @[char][3]('f', 'u', 'n')
in lit_at(src, pos, max, c, 3) end

#pub fn lit_hash_pub {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_hash_pub(src, pos, max) = let
  var c = @[char][4]('#', 'p', 'u', 'b')
in lit_at(src, pos, max, c, 4) end

#pub fn lit_hash_target {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_hash_target(src, pos, max) = let
  var c = @[char][7]('#', 't', 'a', 'r', 'g', 'e', 't')
in lit_at(src, pos, max, c, 7) end

#pub fn lit_hash_use {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_hash_use(src, pos, max) = let
  var c = @[char][4]('#', 'u', 's', 'e')
in lit_at(src, pos, max, c, 4) end

#pub fn lit_let {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_let(src, pos, max) = let
  var c = @[char][3]('l', 'e', 't')
in lit_at(src, pos, max, c, 3) end

#pub fn lit_local {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_local(src, pos, max) = let
  var c = @[char][5]('l', 'o', 'c', 'a', 'l')
in lit_at(src, pos, max, c, 5) end

#pub fn lit_machash {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_machash(src, pos, max) = let
  var c = @[char][4]('m', 'a', 'c', '#')
in lit_at(src, pos, max, c, 4) end

#pub fn lit_no_mangle {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_no_mangle(src, pos, max) = let
  var c = @[char][9]('n', 'o', '_', 'm', 'a', 'n', 'g', 'l', 'e')
in lit_at(src, pos, max, c, 9) end

#pub fn lit_prfn {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_prfn(src, pos, max) = let
  var c = @[char][4]('p', 'r', 'f', 'n')
in lit_at(src, pos, max, c, 4) end

#pub fn lit_prfun {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_prfun(src, pos, max) = let
  var c = @[char][5]('p', 'r', 'f', 'u', 'n')
in lit_at(src, pos, max, c, 5) end

#pub fn lit_primplement {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_primplement(src, pos, max) = let
  var c = @[char][11]('p', 'r', 'i', 'm', 'p', 'l', 'e', 'm', 'e', 'n', 't')
in lit_at(src, pos, max, c, 11) end

#pub fn lit_slash_srcslash_libdot_dats {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_slash_srcslash_libdot_dats(src, pos, max) = let
  var c = @[char][13]('/', 's', 'r', 'c', '/', 'l', 'i', 'b', '.', 'd', 'a', 't', 's')
in lit_at(src, pos, max, c, 13) end

#pub fn lit_staload_dq {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_staload_dq(src, pos, max) = let
  var c = @[char][9]('s', 't', 'a', 'l', 'o', 'a', 'd', ' ', '\042')
in lit_at(src, pos, max, c, 9) end

#pub fn lit_while {l:agz}{n:pos}
  (src: !$A.borrow(byte, l, n), pos: pos_t, max: int n): bool

implement lit_while(src, pos, max) = let
  var c = @[char][5]('w', 'h', 'i', 'l', 'e')
in lit_at(src, pos, max, c, 5) end

(* ============================================================
   Byte-level helpers
   ============================================================ *)


(* b[i, len) to stdout (err = false) or stderr, stopping at the end of b *)
fn put_seg {l:agz}{n:pos}{m:nat | m <= n}
  (b: !$A.borrow(byte, l, n), i: pos_t, len: int, m: int m, err: bool): void = let
  fun loop {j:nat | j <= m} .<m - j>.
    (b: !$A.borrow(byte, l, n), j: int j, len: int, m: int m, err: bool): void =
    if j >= m then ()
    else if j >= len then ()
    else let
      val c = int2char0(byte2int0($A.read<byte>(b, j)))
      val () = (if err then prerr_char(c) else print_char(c))
    in loop(b, j + 1, len, m, err) end
in
  if i < 0 then loop(b, 0, len, m, err)
  else if i > m then ()
  else loop(b, i, len, m, err)
end

(* b[i, len) to stderr. *)
#pub fn prerr_seg {l:agz}{n:pos}{m:nat | m <= n}
  (b: !$A.borrow(byte, l, n), i: pos_t, len: int, m: int m): void

implement prerr_seg(b, i, len, m) = put_seg(b, i, len, m, true)

(* buf[i, len) to stdout. *)
#pub fn print_borrow {l:agz}{n:pos}{m:nat | m <= n}  (buf: !$A.borrow(byte, l, n), i: pos_t, len: int, max: int m): void

implement print_borrow(buf, i, len, max) = put_seg(buf, i, len, max, false)

(* ============================================================
   Build pipeline helpers
   ============================================================ *)

(* src[start, stop) appended to dst, stopping at the end of src *)
#pub fn copy_to_builder {l:agz}{n:pos}{bn:nat | bn + n <= $B.BUILDER_CAP}  (src: !$A.borrow(byte, l, n), start: pos_t, stop: int, max: int n,
   dst: !$B.builder(bn) >> [m:nat | bn <= m; m <= bn + n] $B.builder(m)): void

implement copy_to_builder(src, start, stop, max, dst) = let
  fun loop {l:agz}{n:pos}{j:nat | j <= n}{bm:nat | bm + n - j <= $B.BUILDER_CAP} .<n - j>.
    (src: !$A.borrow(byte, l, n), j: int j, stop: int, max: int n,
     dst: !$B.builder(bm) >> [m:nat | bm <= m; m <= bm + n - j] $B.builder(m)): void =
    if j >= max then ()
    else if j >= stop then ()
    else let
      val () = $B.put_char(dst, $AR.low_byte(byte2int0($A.read<byte>(src, j))))
    in loop(src, j + 1, stop, max, dst) end
in
  if start < 0 then loop(src, 0, stop, max, dst)
  else if start > max then ()
  else loop(src, start, stop, max, dst)
end

(* Builder_v writers: a byte that does not fit is dropped, which leaves
   the builder full; write_file_from_builder refuses a full builder *)

#pub fn put_char_v(out: !$B.builder_v >> $B.builder_v, v: int): void

implement put_char_v(out, v) =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(v)) else ()

#pub fn bput_v {sn:nat}
  (out: !$B.builder_v >> $B.builder_v, s: string sn): void

implement bput_v(out, s) = let
  fun loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
    (out: !$B.builder_v >> $B.builder_v, s: string sl, slen: int sl, i: int i): void =
    if i >= slen then ()
    else let
      val () = put_char_v(out, char2int0(string_get_at(s, i)))
    in loop(out, s, slen, i + 1) end
in loop(out, s, g1u2i(string1_length(s)), 0) end

(* v in decimal appended to out, as much of it as there is room for, as
   the other builder_v writers do: a builder_v that drops a byte ends up
   full, which write_file_from_builder refuses *)
#pub fn put_int_v(out: !$B.builder_v >> $B.builder_v, v: int): void

#pub fn put_newline_v(out: !$B.builder_v >> $B.builder_v): void

implement put_newline_v(out) = put_char_v(out, 10)

(* src[start, stop) appended to dst, stopping at the end of src or of
   the builder's capacity *)
#pub fn copy_to_builder_v {l:agz}{n:pos}{m:nat | m <= n}
  (src: !$A.borrow(byte, l, n), start: pos_t, stop: int, max: int m,
   dst: !$B.builder_v >> $B.builder_v): void

implement copy_to_builder_v(src, start, stop, max, dst) = let
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{j:nat | j <= m}{bm:nat | bm <= $B.BUILDER_CAP} .<m - j>.
    (src: !$A.borrow(byte, l, n), j: int j, stop: int, max: int m,
     dst: !$B.builder(bm) >> $B.builder_v): void =
    if j >= max then ()
    else if j >= stop then ()
    else if $B.length(dst) >= 524288 then ()
    else let
      val () = $B.put_char(dst, $AR.low_byte(byte2int0($A.read<byte>(src, j))))
    in loop(src, j + 1, stop, max, dst) end
in
  if start < 0 then loop(src, 0, stop, max, dst)
  else if start > max then ()
  else loop(src, start, stop, max, dst)
end

(* One past the last '/' in bv before the NUL at or after pos (last + 1
   when there is none) *)
(* b's bytes appended to out; consumes b *)
#pub fn append_builder (out: !$B.builder_v >> $B.builder_v, b: $B.builder_v): void

implement put_int_v(out, v) =
  if $B.length(out) + 11 <= 524288 then $B.put_int(out, v)
  else let
    var t : $B.builder_v = $B.create()
    val () = $B.put_int(t, v)
  in append_builder(out, t) end

implement append_builder (out, b) = let
  val @(ba, bl) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(ba)
  val () = copy_to_builder_v(bv, 0, bl, bl, out)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

#pub fn find_basename_start {l:agz}{n:pos}{mx:nat | mx <= n}  (bv: !$A.borrow(byte, l, n), pos: pos_t, max: int mx,
   last: pos_t): pos_t

implement find_basename_start(bv, pos, max, last) = let
  fun loop {l:agz}{n:pos}{mx:nat | mx <= n}{j:nat | j <= mx} .<mx - j>.
    (bv: !$A.borrow(byte, l, n), j: int j, max: int mx, last: pos_t): pos_t =
    if j >= max then last + 1
    else let
      val b = byte2int0($A.read<byte>(bv, j))
    in
      if $AR.eq_int_int(b, 0) then last + 1
      else if $AR.eq_int_int(b, 47) then loop(bv, j + 1, max, j)
      else loop(bv, j + 1, max, last)
    end
in
  if pos < 0 then last + 1
  else if pos > max then last + 1
  else loop(bv, pos, max, last)
end

(* b's bytes to stderr; consumes b *)
#pub fn prerr_builder (b: $B.builder_v): void

implement prerr_builder (b) = let
  val @(ba, bl) = $B.into_arr(b)
  fun loop {lb:agz}{cap:pos}{i,n:nat | i <= n; n <= cap} .<n - i>.
    (a: !$A.arr(byte, lb, cap), i: int i, n: int n): void =
    if i >= n then ()
    else let
      val () = prerr_char(int2char0(byte2int0($A.get<byte>(a, i))))
    in loop(a, i + 1, n) end
  val () = loop(ba, 0, bl)
in $A.free<byte>(ba) end

(* ============================================================
   What a write came to (bats-lang/bats#359)
   ============================================================ *)

(* A file written: every byte handed to the file system, the buffer
   flushed, the file closed, or why not. A write that fails part way
   leaves the file cut short, so the result is the first error and
   nothing is written after it. It is linear: a caller matches it, or
   hands it to write_settled, which says it, so a failed write is never
   dropped and a file cut short is never taken for whole. The file
   package's richer answer (a full, partial, empty or failed write,
   bats-lang/file#60) will refine NotWritten; its present answer is
   a result whose error is the first failure, and a write that returns
   writes every byte (_file_write is Rust's write_all). *)
#pub datavtype write_result =
  | Wrote of ()
  | NotWritten of ($F.io_error)
  | WriteTooLarge of ()   (* more than a builder holds: nothing was written *)

(* bv[i, lim) to bw, the first error stopping it (a failed write empties
   the writer's buffer, so going on would write the bytes after the
   gap) *)
#pub fn wbw_loop {l:agz}{n:pos}{m:nat | m <= n}
  (bw: !$F.buf_writer, bv: !$A.borrow(byte, l, n), i: pos_t, lim: int, m: int m): write_result

(* bv[i, lim) to bw, of the first m bytes of bv *)
fn wbw_range {l:agz}{n:pos}{m:nat | m <= n}
  (bw: !$F.buf_writer, bv: !$A.borrow(byte, l, n), i: pos_t, lim: int, m: int m): write_result = let
  fun loop {l:agz}{j:nat | j <= m} .<m - j>.
    (bw: !$F.buf_writer, bv: !$A.borrow(byte, l, n), j: int j, lim: int, m: int m): write_result =
    if j >= m then Wrote()
    else if j >= lim then Wrote()
    else (case+ $F.buf_write_byte(bw, byte2int0($A.read<byte>(bv, j))) of
      | ~$R.ok(_) => loop(bw, bv, j + 1, lim, m)
      | ~$R.err(e) => NotWritten(e))
in
  if i < 0 then loop(bw, bv, 0, lim, m)
  else if i > m then Wrote()
  else loop(bw, bv, i, lim, m)
end

implement wbw_loop(bw, bv, i, lim, m) = wbw_range(bw, bv, i, lim, m)

(* The writer closed after r, the result of what was written to it: r
   when that failed, else the final flush's error, else the close's. The
   file package's buf_writer_close_checked answers each of the flush and
   the close (keyword: write-errors); the writer is closed in every case.
   Consumes bw and r. *)
#pub fn writer_close (bw: $F.buf_writer, r: write_result): write_result

implement writer_close (bw, r) = let
  val closed = $F.buf_writer_close_checked(bw)
in
  case+ r of
  | ~Wrote() =>
    (case+ closed of
     | ~$F.Closed() => Wrote()
     | ~$F.FlushFailed(flush_e) => NotWritten(flush_e)
     | ~$F.CloseFailed(close_e) => NotWritten(close_e)
     (* the flush's error is the answer; the close's is the lesser one *)
     | ~$F.FlushAndCloseFailed(flush_e, _) => NotWritten(flush_e))
  | ~NotWritten(e) => let
      (* r is the first error; the close is for the descriptor *)
      val () = (case+ closed of
        | ~$F.Closed() => ()
        | ~$F.FlushFailed(_) => ()
        | ~$F.CloseFailed(_) => ()
        | ~$F.FlushAndCloseFailed(_, _) => ())
    in NotWritten(e) end
  | ~WriteTooLarge() => let
      val () = (case+ closed of
        | ~$F.Closed() => ()
        | ~$F.FlushFailed(_) => ()
        | ~$F.CloseFailed(_) => ()
        | ~$F.FlushAndCloseFailed(_, _) => ())
    in WriteTooLarge() end
end

(* What became of a file that is written only when it differs from what
   it holds: it held these bytes already, it was written, or it could not
   be (said, with the reason, and the build failed) *)
#pub datatype file_changed =
  | FileSame
  | FileWritten
  | FileNotWritten

(* The errno a failure is reported with, as the Rust bats reported the
   io::Error ("<text> (os error <errno>)"): file's io_error keeps the
   kind, not the number, so each kind has its Linux errno; Unrecognized
   is EIO's *)
#pub fn io_error_errno (e: $F.io_error): int

implement io_error_errno (e) =
  case+ e of
  | $F.NotFound() => 2 | $F.PermissionDenied() => 13 | $F.AlreadyExists() => 17
  | $F.NotADirectory() => 20 | $F.IsADirectory() => 21 | $F.DirectoryNotEmpty() => 39
  | $F.ReadOnlyFilesystem() => 30 | $F.FilesystemLoop() => 40 | $F.InvalidFilename() => 36
  | $F.InvalidInput() => 22 | $F.FileTooLarge() => 27 | $F.StorageFull() => 28
  | $F.TooManyOpenFiles() => 24 | $F.OutOfMemory() => 12 | $F.ResourceBusy() => 16
  | $F.BrokenPipe() => 32 | $F.WouldBlock() => 11 | $F.BadDescriptor() => 9
  | $F.DeviceError() => 5 | $F.Unsupported() => 95 | $F.CrossesDevices() => 18
  | $F.Unrecognized() => 5

(* The system's words for an io_error, as Rust's io::Error says them:
   "<text> (os error <errno>)" *)
fn put_os_error (e: $F.io_error, b: !$B.builder_v >> $B.builder_v): void = let
  val errno = io_error_errno(e)
  val buf = $A.alloc<byte>(256)
  val k = $P.os_error_text(errno, buf, 256)
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val () = copy_to_builder_v(bv_b, 0, k, 256, b)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
  val () = bput_v(b, " (os error ")
  val () = put_int_v(b, errno)
in bput_v(b, ")") end

(* What a settled write came to (bats-lang/bats#367). It is linear, so a
   caller matches it: dropping it is a type error, and a caller whose next
   step needs the file (or whose next writes would only pile on a failed
   one) takes the Failed arm and goes no further. The flag that fails the
   build (set_build_err) is still set, but nothing rests on it being read
   later. *)
#pub datavtype settled =
  | Settled of ()   (* the file was written whole *)
  | Failed of ()    (* said, with the reason, and the build failed *)

(* Says why path_bv[0, m) was not written, and fails the build: "error:
   cannot write 'path': <the system's reason> (os error n)", and for a
   disk with no room (bats-lang/bats#314) the free space of build/ as a
   fact, as a patsopt that fails and prints nothing says it. Settled when
   it was written, else Failed. Consumes r. *)
#pub fn write_settled {lp:agz}{n:pos}{m:nat | m <= n}
  (path_bv: !$A.borrow(byte, lp, n), m: int m, r: write_result): settled

(* deprecated (write-errors): kept one version beside write_settled; removed by bats-lang/bats#518 *)
#pub fn write_settle {lp:agz}{n:pos}{m:nat | m <= n}
  (path_bv: !$A.borrow(byte, lp, n), m: int m, r: write_result): int

(* build/.sats_changed is written whenever an emitted .sats changes, with
   new bytes each time: the sha256 of what it held (a chain, so no content
   comes back). No key names it (bats#716, keyword: build-module-keys): a
   module's C is fresh when the key recorded beside it (<C>.key, cache.bats's
   memo_record: the files patsopt read for the module) is the one its inputs
   give now, in a build as in a check, so a changed .sats makes again the
   modules that read it and no other. The stamp's write also says the names
   of the project's .sats are to be listed again (names_set_fresh) *)
fn sats_stamp_path (): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "build/.sats_changed")
  val () = put_char_v(b, 0)
in b end

(* 0 when the stamp was written, else ~1 after saying why *)
#pub fn touch_sats_stamp (): int

implement touch_sats_stamp () = let
  val () = names_set_fresh(false)
  val @(pa, pal) = $B.into_arr(sats_stamp_path())
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  var nb : $B.builder_v = $B.create()
  val had = put_file_sha256_m(bv_p, pal, nb)
  val () = (if had then () else bput_v(nb, "1"))
  val rc = (case+ write_settled(bv_p, pal, write_file_from_builder_m(bv_p, pal, nb)) of
    | ~Settled() => 0
    | ~Failed() => ~1): int
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in rc end

(* ... for a path in the first pm bytes of an array of np, and the bytes in
   the first len of an array of nb (a builder's own array, bats#327). The
   file is read into len + 1 bytes: it is the same when it fills len of them
   and no more, so the buffer is the size of what is compared, not 512 KiB. *)
#pub fn file_has_bytes_m {lp:agz}{lb:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}{nb:pos}{len:nat | len <= nb; len <= 524288}
  (path_bv: !$A.borrow(byte, lp, np), pm: int pm, bv: !$A.borrow(byte, lb, nb), len: int len): bool

fun same_bytes {la,lb:agz}{na,nb:pos}{m:nat | m <= na; m <= nb}{j:nat | j <= m} .<m - j>.
  (a: !$A.borrow(byte, la, na), bv: !$A.borrow(byte, lb, nb), m: int m, j: int j): bool =
  if j >= m then true
  else if $AR.eq_int_int(byte2int0($A.read<byte>(a, j)), byte2int0($A.read<byte>(bv, j)))
  then same_bytes(a, bv, m, j + 1)
  else false

implement file_has_bytes_m {lp}{lb}{np}{pm}{nb}{len} (path_bv, pm, bv, len) =
  case+ file_open_m(path_bv, pm, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(fd) => let
      val buf = $A.alloc<byte>(len + 1)
      val rr = $F.file_read(fd, buf, len + 1)
      val k = (case+ rr of | ~$R.ok(n) => n | ~$R.err(_) => 0): [k:nat | k <= len + 1] int k
      val cr = $F.file_close(fd)
      val () = $R.discard<int><$F.io_error>(cr)
      val @(fz_f, bv_f) = $A.freeze<byte>(buf)
      val eq = (if $AR.eq_int_int(k, len) then same_bytes(bv_f, bv, len, 0) else false): bool
      val () = $A.drop<byte>(fz_f, bv_f)
      val () = $A.free<byte>($A.thaw<byte>(fz_f))
    in eq end
  | ~$R.err(_) => false

(* The profile a build makes: debug (-g -O0, into dist/debug) or release
   (-O2, into dist/release) *)
#pub datatype profile = Debug | Release

#pub fn is_release (p: profile): bool

implement is_release (p) = case+ p of Release() => true | Debug() => false

(* How far a run of the build goes: a check stops after patsopt and bats's own checks, with no preprocess, object
   or link; a build goes on to them (bats#812, keyword: check compiles nothing) *)
#pub datatype extent = CheckOnly | ThroughLink

(* ============================================================
   Content keys: when an output is fresh (bats#254)
   ============================================================ *)

(* The kind of output a key is for. A native object's bytes depend on the
   profile (its cc flags: -g -O0 or -O2), so its key names the profile
   (bats-lang/bats#320); a wasm object's are fixed (run_wasm_cc passes
   -O2 always), so it does not. Every key is written and checked by
   key_fresh and key_record alone. A module's C has no kind of its own: its
   key is the check memo's, of the files patsopt read for it, in a build
   too (bats#323; cache.bats's memo_record). *)
#pub datatype key_of = KeyOfWasmObject | KeyOfDebugObject | KeyOfReleaseObject

#pub fn object_key (rel: profile): key_of

implement object_key (rel) = case+ rel of
  | Release() => KeyOfReleaseObject()
  | Debug() => KeyOfDebugObject()

(* The first line of the sizes part for a native object's profile; none
   for the others, so their keys keep their text *)
fn key_profile_line (kind: key_of, b: !$B.builder_v >> $B.builder_v): void =
  case+ kind of
  | KeyOfWasmObject() => ()
  | KeyOfDebugObject() => let
      val () = bput_v(b, "debug")
      val () = put_char_v(b, 10)
    in end
  | KeyOfReleaseObject() => let
      val () = bput_v(b, "release")
      val () = put_char_v(b, 10)
    in end

(* An output (a module's C, an object) is fresh when the key recorded
   beside it, <output>.key, equals the one its inputs give now, and the
   output is there. The key of an object is the sha256 of its C (the flags, the target and the
   mode are in build/.bats_stamp, which drops a build/ that differs). No
   time is read: a build and its inputs made in one second, a stash moved
   with its mtimes, a file touched or replaced with an old mtime, all give
   the answer their bytes give. A key that is missing, short or garbled
   is not equal, so the output is made again. The key is removed before
   the tool runs and written after it passed, so an output a killed run
   left half written has none. *)

(* <out>.key for the NUL-terminated path out *)
fn key_file_path {lo:agz}{n:pos}{m:nat | m <= n} (out_bv: !$A.borrow(byte, lo, n), m: int m): $B.builder_v = let
  var kb : $B.builder_v = $B.create()
  val z = find_null_bv_from(out_bv, 0, m)
  val () = copy_to_builder_v(out_bv, 0, z, m, kb)
  val () = bput_v(kb, ".key")
  val () = put_char_v(kb, 0)
in kb end

(* The size of the file at the NUL-terminated path, or ~1 *)
fn size_of_file {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288} (p: !$A.borrow(byte, lp, n), m: int m): int =
  case+ file_open_m(p, m, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(fd) => let
      val z = (case+ $F.fd_size(fd) of
        | ~$R.ok(z) => z | ~$R.err(_) => ~1): int
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in z end
  | ~$R.err(_) => ~1

(* Whether the file at path_bv begins with bv[0, len): the file is read
   into len bytes only *)
fn file_has_prefix {lp:agz}{lb:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}{nb:pos}{len:nat | len <= nb; len <= 524288}
  (path_bv: !$A.borrow(byte, lp, np), pm: int pm, bv: !$A.borrow(byte, lb, nb), len: int len): bool =
  if len <= 0 then
    (case+ file_open_m(path_bv, pm, $F.ReadOnly(), $F.OpenExisting(), 0) of
     | ~$R.ok(fd) => let val () = $R.discard<int><$F.io_error>($F.file_close(fd)) in true end
     | ~$R.err(_) => false)
  else
  (case+ file_open_m(path_bv, pm, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(fd) => let
      val buf = $A.alloc<byte>(len)
      val rr = $F.file_read(fd, buf, len)
      val k = (case+ rr of | ~$R.ok(n) => n | ~$R.err(_) => 0): [k:nat | k <= len] int k
      val cr = $F.file_close(fd)
      val () = $R.discard<int><$F.io_error>(cr)
      val @(fz_f, bv_f) = $A.freeze<byte>(buf)
      val ok = (if $AR.eq_int_int(k, len) then same_bytes(bv_f, bv, len, 0) else false): bool
      val () = $A.drop<byte>(fz_f, bv_f)
      val () = $A.free<byte>($A.thaw<byte>(fz_f))
    in ok end
  | ~$R.err(_) => false)

(* The size of the file named by the NUL-terminated builder, or ~1 *)
fn size_of_built (pb: $B.builder_v): int = let
  val @(sa, sl) = $B.into_arr(pb)
  val @(fz_s, bv_s) = $A.freeze<byte>(sa)
  val z = size_of_file(bv_s, sl)
  val () = $A.drop<byte>(fz_s, bv_s)
  val () = $A.free<byte>($A.thaw<byte>(fz_s))
in z end

(* Appends the sha256 of the file named by the NUL-terminated builder, or
   "-" when it is not there *)
fn hash_of_built (pb: $B.builder_v, b: !$B.builder_v >> $B.builder_v): void = let
  val @(sa, sl) = $B.into_arr(pb)
  val @(fz_s, bv_s) = $A.freeze<byte>(sa)
  val has = put_file_sha256_m(bv_s, sl, b)
  val () = (if has then () else bput_v(b, "-"))
  val () = $A.drop<byte>(fz_s, bv_s)
  val () = $A.free<byte>($A.thaw<byte>(fz_s))
in end

fn bats_stamp_path (): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "build/.bats_stamp")
  val () = put_char_v(b, 0)
in b end

(* ---- The input digest (bats#254, for #267's memos) ----

   What a build step was made from, as text: the part that is sizes, one
   per line, then the part that is sha256s (64 hex digits, or "-" for a
   file that is not there), one per line, the same files in the same order:
     1. the step's input: for an object its C (a module's C has its own
        key, the check memo's: cache.bats, bats#323);
     2. for an object, the listing of the headers its compile read, each
        with the sha256 of its bytes, one size and one hash (preprocess
        keyword, bats#477, bats#550);
     3. build/.bats_stamp: the digest of this bats, patsopt, cc, the
        libraries patsopt loads, the link, the flag templates and the
        target and mode that made build/ (bats#273, bats#394).
   A size is a negative only: equal sizes say nothing until the hashes
   agree. No time is read. The record of a step is this text in
   <output>.key, written after the step passed and removed before it
   runs. A caller that wants a digest of its own (a memo of a check, of a
   fixture) calls input_digest_sizes and input_digest_hashes on its
   input, or input_digest for both: false when the input cannot be read,
   and then nothing it appended is a digest. *)
(* The size line and the hash line of build/.bats_stamp, the last of every
   digest: the part of a key that is the same for all of build/ *)
#pub fn stamp_digest_sizes (b: !$B.builder_v >> $B.builder_v): void

implement stamp_digest_sizes(b) = let
  val () = put_int_v(b, size_of_built(bats_stamp_path()))
in put_char_v(b, 10) end

#pub fn stamp_digest_hashes (b: !$B.builder_v >> $B.builder_v): void

implement stamp_digest_hashes(b) = let
  val () = hash_of_built(bats_stamp_path(), b)
in put_char_v(b, 10) end

(* <out>.i for the NUL-terminated path out (preprocess keyword) *)
fn pre_file_path {lo:agz}{n:pos}{m:nat | m <= n}
  (out_bv: !$A.borrow(byte, lo, n), m: int m): $B.builder_v = let
  var kb : $B.builder_v = $B.create()
  val z = find_null_bv_from(out_bv, 0, m)
  val () = copy_to_builder_v(out_bv, 0, z, m, kb)
  val () = bput_v(kb, ".i")
  val () = put_char_v(kb, 0)
in kb end

(* <C>.pre.c (the file the preprocess
   reads, which includes the C) for the NUL-terminated path (preprocess keyword) *)
fn suffixed_path {lo:agz}{n:pos}{m:nat | m <= n}{sn:nat}
  (path_bv: !$A.borrow(byte, lo, n), m: int m, s: string sn): $B.builder_v = let
  var kb : $B.builder_v = $B.create()
  val z = find_null_bv_from(path_bv, 0, m)
  val () = copy_to_builder_v(path_bv, 0, z, m, kb)
  val () = bput_v(kb, s)
  val () = put_char_v(kb, 0)
in kb end

(* Removes the preprocessed text of the object out (preprocess keyword) *)
fn pre_remove {lo:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (out_bv: !$A.borrow(byte, lo, n), m: int m): void = let
  val @(pa, pl) = $B.into_arr(pre_file_path(out_bv, m))
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val () = remove_output_m(bv_p, pl, pl)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in end

#pub fn input_digest_sizes {li:agz}{lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  {np:pos}{pm:nat | pm <= np; pm <= 524288}
  (kind: key_of, in_bv: !$A.borrow(byte, li, n), m: int m,
   pre_bv: !$A.borrow(byte, lp, np), pm: int pm, b: !$B.builder_v >> $B.builder_v): bool

implement input_digest_sizes(kind, in_bv, m, pre_bv, pm, b) = let
  val () = key_profile_line(kind, b)
  val c_ok = kept_size(in_bv, m, b)
  val z = size_of_file(pre_bv, pm)
  val () = put_int_v(b, z)
  val () = put_char_v(b, 10)
  val () = stamp_digest_sizes(b)
in c_ok && z >= 0 end

#pub fn input_digest_hashes {li:agz}{lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  {np:pos}{pm:nat | pm <= np; pm <= 524288}
  (kind: key_of, in_bv: !$A.borrow(byte, li, n), m: int m,
   pre_bv: !$A.borrow(byte, lp, np), pm: int pm, b: !$B.builder_v >> $B.builder_v): bool

implement input_digest_hashes(kind, in_bv, m, pre_bv, pm, b) = let
  val c_ok = kept_hash(in_bv, m, b)
  val pre_ok = put_file_sha256_m(pre_bv, pm, b)
  val () = (if pre_ok then () else bput_v(b, "-"))
  val () = put_char_v(b, 10)
  val () = stamp_digest_hashes(b)
in c_ok && pre_ok end

(* Sizes and then hashes, for a caller that has no use for the sizes alone *)
#pub fn input_digest {li:agz}{lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  {np:pos}{pm:nat | pm <= np; pm <= 524288}
  (kind: key_of, in_bv: !$A.borrow(byte, li, n), m: int m,
   pre_bv: !$A.borrow(byte, lp, np), pm: int pm, b: !$B.builder_v >> $B.builder_v): bool

implement input_digest(kind, in_bv, m, pre_bv, pm, b) = let
  val sized = input_digest_sizes(kind, in_bv, m, pre_bv, pm, b)
in if sized then input_digest_hashes(kind, in_bv, m, pre_bv, pm, b) else false end

(* The one reader of an output's key: fresh when <output>.key is the key
   the input gives now (see the comment above). Every object kind comes
   through here with its own key_of. *)
#pub fn key_fresh {lph:agz}
  (kind: key_of, ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_b: $B.builder_v, in_b: $B.builder_v): bool

implement key_fresh(kind, ph, phlen, out_b, in_b) = let
  val @(oa, ol) = $B.into_arr(out_b)
  val @(ia, il) = $B.into_arr(in_b)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val @(fz_i, bv_i) = $A.freeze<byte>(ia)
  val there = file_exists_m(bv_o, ol)
  val @(ka, kl) = $B.into_arr(key_file_path(bv_o, ol))
  val @(fz_k, bv_k) = $A.freeze<byte>(ka)
  (* the text the compile would read now, so a shadowing header is in it (preprocess keyword) *)
  val _ = (if there then (case+ kind of
    | KeyOfWasmObject() => preprocess_wasm(ph, phlen, bv_i, il, bv_o, ol)
    | KeyOfDebugObject() => preprocess_native(ph, phlen, bv_o, ol, bv_i, il, Debug())
    | KeyOfReleaseObject() => preprocess_native(ph, phlen, bv_o, ol, bv_i, il, Release()))
    else 0): int
  val @(pa, pl) = $B.into_arr(pre_file_path(bv_o, ol))
  val @(fz_pre, bv_pre) = $A.freeze<byte>(pa)
  (* sizes first: a different size is a changed file, with no hashing *)
  var sb : $B.builder_v = $B.create()
  val sized = (if there then input_digest_sizes(kind, bv_i, il, bv_pre, pl, sb) else false): bool
  val @(sa2, slen) = $B.into_arr(sb)
  val @(fz_sz, bv_sz) = $A.freeze<byte>(sa2)
  val same_sizes = (if there && sized then file_has_prefix(bv_k, kl, bv_sz, slen) else false): bool
  var hb : $B.builder_v = $B.create()
  val () = (if same_sizes then copy_to_builder_v(bv_sz, 0, slen, slen, hb) else ())
  val hashed = (if same_sizes
    then input_digest_hashes(kind, bv_i, il, bv_pre, pl, hb) else false): bool
  val @(ha2, hlen) = $B.into_arr(hb)
  val @(fz_h, bv_h) = $A.freeze<byte>(ha2)
  val result = (if hashed then file_has_bytes_m(bv_k, kl, bv_h, hlen) else false): bool
  val () = $A.drop<byte>(fz_h, bv_h)
  val () = $A.free<byte>($A.thaw<byte>(fz_h))
  val () = $A.drop<byte>(fz_sz, bv_sz)
  val () = $A.free<byte>($A.thaw<byte>(fz_sz))
  val () = remove_output_m(bv_pre, pl, pl)
  val () = $A.drop<byte>(fz_pre, bv_pre)
  val () = $A.free<byte>($A.thaw<byte>(fz_pre))
  val () = $A.drop<byte>(fz_k, bv_k)
  val () = $A.free<byte>($A.thaw<byte>(fz_k))
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
  val () = $A.drop<byte>(fz_i, bv_i)
  val () = $A.free<byte>($A.thaw<byte>(fz_i))
in result end

(* Writes <out>.key from the input now (after the tool passed) *)
#pub fn key_record {lo:agz}{li:agz}{no,ni:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}
  (kind: key_of, out_bv: !$A.borrow(byte, lo, no), om: int om, in_bv: !$A.borrow(byte, li, ni), im: int im): void

implement key_record(kind, out_bv, om, in_bv, im) = let
  val @(pa, pl) = $B.into_arr(pre_file_path(out_bv, om))
  val @(fz_pre, bv_pre) = $A.freeze<byte>(pa)
  var tb : $B.builder_v = $B.create()
  val ok = input_digest(kind, in_bv, im, bv_pre, pl, tb)
  val () = remove_output_m(bv_pre, pl, pl)
  val () = $A.drop<byte>(fz_pre, bv_pre)
  val () = $A.free<byte>($A.thaw<byte>(fz_pre))
  val tbv = tb
  val @(ka, kl) = $B.into_arr(key_file_path(out_bv, om))
  val @(fz_k, bv_k) = $A.freeze<byte>(ka)
  (* a key that cannot be written is said, and the build fails; none is
     kept as a whole one: a key cut short is not the inputs' (it makes the
     output again) *)
  val () = (if ok then (case+ write_settled(bv_k, kl, write_file_from_builder_m(bv_k, kl, tbv)) of
      | ~Settled() => ()
      (* nothing follows the key, and no key is the output made again *)
      | ~Failed() => ())
    else $B.builder_free(tbv))
  val () = $A.drop<byte>(fz_k, bv_k)
  val () = $A.free<byte>($A.thaw<byte>(fz_k))
in end

(* The keys of the objects: a native object's names its profile, a wasm
   object's does not (bats-lang/bats#320). Written and read by key_record
   and key_fresh alone. *)
#pub fn native_object_fresh {lph:agz}
  (rel: profile, ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_b: $B.builder_v, in_b: $B.builder_v): bool

implement native_object_fresh(rel, ph, phlen, out_b, in_b) =
  key_fresh(object_key(rel), ph, phlen, out_b, in_b)

(* A wasm object's key (preprocess keyword): ph holds the roots, a wasm compile takes no PATSHOME *)
#pub fn wasm_object_fresh {lph:agz}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_b: $B.builder_v, in_b: $B.builder_v): bool

implement wasm_object_fresh(ph, phlen, out_b, in_b) =
  key_fresh(KeyOfWasmObject(), ph, phlen, out_b, in_b)

#pub fn native_object_record {lo:agz}{li:agz}{no,ni:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}
  (rel: profile, out_bv: !$A.borrow(byte, lo, no), om: int om, in_bv: !$A.borrow(byte, li, ni), im: int im): void

implement native_object_record(rel, out_bv, om, in_bv, im) = key_record(object_key(rel), out_bv, om, in_bv, im)

(* ... of the paths in the first om bytes of out_bv and im of in_bv *)
#pub fn wasm_object_record {lo:agz}{li:agz}{no,ni:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}
  (out_bv: !$A.borrow(byte, lo, no), om: int om, in_bv: !$A.borrow(byte, li, ni), im: int im): void

implement wasm_object_record(out_bv, om, in_bv, im) = key_record(KeyOfWasmObject(), out_bv, om, in_bv, im)

(* Removes <out>.key (before the tool that makes out runs) *)
#pub fn key_drop {lo:agz}{no:pos}{om:nat | om <= no; om <= 524288} (out_bv: !$A.borrow(byte, lo, no), om: int om): void

implement key_drop(out_bv, om) = let
  val @(ka, kl) = $B.into_arr(key_file_path(out_bv, om))
  val @(fz_k, bv_k) = $A.freeze<byte>(ka)
  val () = remove_output_m(bv_k, kl, kl)
  val () = $A.drop<byte>(fz_k, bv_k)
in $A.free<byte>($A.thaw<byte>(fz_k)) end

(* src[i, lim) appended to dst, stopping at the end of src or of the
   builder's capacity *)
#pub fn arr_range_to_builder_v {l:agz}
  (src: !$A.arr(byte, l, 4096), i: pos_t, lim: int,
   dst: !$B.builder_v >> $B.builder_v): void

implement arr_range_to_builder_v(src, i, lim, dst) = let
  fun loop {l:agz}{j:nat | j <= 4096}{bm:nat | bm <= $B.BUILDER_CAP} .<4096 - j>.
    (src: !$A.arr(byte, l, 4096), j: int j, lim: int,
     dst: !$B.builder(bm) >> $B.builder_v): void =
    if j >= 4096 then ()
    else if j >= lim then ()
    else if $B.length(dst) >= 524288 then ()
    else let
      val () = $B.put_char(dst, $AR.low_byte(byte2int0($A.get<byte>(src, j))))
    in loop(src, j + 1, lim, dst) end
in
  if i < 0 then ()
  else if i > 4096 then ()
  else loop(src, i, lim, dst)
end

(* s in a NUL-terminated 4096-byte array (cut at 4095 bytes) *)
#pub fn str_to_arr4096 {sn:nat} (s: string sn): [ls:agz] $A.arr(byte, ls, 4096)

implement str_to_arr4096(s) = let
  fun fill {lb:agz}{sn:nat}{i:nat | i <= sn} .<sn - i>.
    (b: !$A.arr(byte, lb, 4096), s: string sn, slen: int sn, i: int i): void =
    if i >= slen then ()
    else if i >= 4095 then ()
    else let
      val () = $A.set<byte>(b, i, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
    in fill(b, s, slen, i + 1) end
  val b = $A.alloc<byte>(4096)
  val slen = g1u2i(string1_length(s))
  val () = fill(b, s, slen, 0)
in b end

(* ============================================================
   Process execution
   ============================================================ *)

(* A filled builder as a process arg_entry: the builder's own array, as big as its text *)
#pub fn mk_arg(b: $B.builder_v): $P.arg_entry

implement mk_arg(b) = let
  val @(arr, len) = $B.into_arr(b)
in @(arr, len) end

fun _rev_arg_list {n:nat} .<n>.
  (xs: $L.list_vt($P.arg_entry, n), acc: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  case+ xs of
  | ~$L.list_vt_nil() => acc
  | ~$L.list_vt_cons(x, tl) => _rev_arg_list(tl, $L.list_vt_cons(x, acc))

(* xs reversed onto acc *)
#pub fn rev_arg_list
  (xs: $L.listv($P.arg_entry), acc: $L.listv($P.arg_entry)): $L.listv($P.arg_entry)

implement rev_arg_list (xs, acc) = _rev_arg_list(xs, acc)

(* Split a null-separated builder into a list of arg_entries *)
#pub fn split_null_to_list(b: $B.builder_v): $L.listv($P.arg_entry)

(* The first position of bv[p, t) holding c, or t *)
fun find_byte {lb:agz}{n:pos}{p,t:nat | p <= t; t <= n} .<t - p>.
  (bv: !$A.borrow(byte, lb, n), p: int p, t: int t, c: int): [r:nat | p <= r; r <= t] int r =
  if p >= t then p
  else if byte2int0($A.read<byte>(bv, p)) = c then p
  else find_byte(bv, p + 1, t, c)

(* The first position of bv[p, t) not holding c, or t *)
fun skip_byte {lb:agz}{n:pos}{p,t:nat | p <= t; t <= n} .<t - p>.
  (bv: !$A.borrow(byte, lb, n), p: int p, t: int t, c: int): [r:nat | p <= r; r <= t] int r =
  if p >= t then p
  else if byte2int0($A.read<byte>(bv, p)) <> c then p
  else skip_byte(bv, p + 1, t, c)

(* The words of bv[p, t) separated by sep (runs of sep when skip),
   onto acc, last first *)
fun split_words {lb:agz}{n:pos}{p,t:nat | p <= t; t <= n} .<t - p>.
  (bv: !$A.borrow(byte, lb, n), p: int p, t: int t, sep: int, skip: bool,
   acc: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  if p >= t then acc
  else let
    val s0 = (if skip then skip_byte(bv, p, t, sep) else p): [r:nat | p <= r; r <= t] int r
    val we = find_byte(bv, s0, t, sep)
    val acc2 = (if we > s0 then let
        var wb = $B.create()
        val () = copy_to_builder_v(bv, s0, we, t, wb)
      in $L.list_vt_cons(mk_arg(wb), acc) end
      else acc): $L.listv($P.arg_entry)
  in
    if we >= t then acc2 else split_words(bv, we + 1, t, sep, skip, acc2)
  end

implement split_null_to_list(b) = let
  val @(arr, total_len) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val result = split_words(bv, 0, total_len, 0, false, $L.list_vt_nil())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in rev_arg_list(result, $L.list_vt_nil()) end

(* Split a space-separated builder into a list of arg_entries *)
#pub fn split_spaces_to_list(b: $B.builder_v): $L.listv($P.arg_entry)

implement split_spaces_to_list(b) = let
  val @(arr, total_len) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val result = split_words(bv, 0, total_len, 32, true, $L.list_vt_nil())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in rev_arg_list(result, $L.list_vt_nil()) end

(* Run mkdir -p <path>. path_b is consumed. Returns exit code. *)
#pub fn run_mkdir
  (path_b: $B.builder_v): int

implement run_mkdir(path_b) = let
  val (nul_exec | exec) = $P.path_of_string_proved("mkdir")
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "mkdir")
  val a1 = mk_arg(b1)
  var b2 = $B.create()
  val () = bput_v(b2, "-p")
  val a2 = mk_arg(b2)
  val a3 = mk_arg(path_b)
  val argv = $L.list_vt_cons(a1, $L.list_vt_cons(a2,
    $L.list_vt_cons(a3, $L.list_vt_nil())))
  val rc = run_cmd(nul_exec | bv_exec, argv)
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
in rc end

(* ============================================================
   The machine's slots (bats-lang/bats#252): names and paths
   ============================================================ *)

(* The environment variable name appended to out; false when it is not
   set or is empty *)
(* s and the NUL after it, in an array of exactly that size *)
#pub fn str_to_exact_arr {sn:nat | sn < $B.BUILDER_CAP} (s: string sn): [l:agz] $A.arr(byte, l, sn + 1)

implement str_to_exact_arr(s) = let
  fun fill {lb:agz}{sn:nat}{i:nat | i <= sn} .<sn - i>.
    (b: !$A.arr(byte, lb, sn + 1), s: string sn, slen: int sn, i: int i): void =
    if i >= slen then ()
    else let
      val () = $A.set<byte>(b, i, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
    in fill(b, s, slen, i + 1) end
  val slen = g1u2i(string1_length(s))
  val b = $A.alloc<byte>(slen + 1)
  val () = fill(b, s, slen, 0)
in b end

#pub fn env_value {sn:nat | sn < $B.BUILDER_CAP}
  (name: string sn, out: !$B.builder_v >> $B.builder_v): bool

implement env_value (name, out) = let
  val na = str_to_exact_arr(name)
  val buf = $A.alloc<byte>(4096)
  val got = $E.get_cstr(na, g1u2i(string1_length(name)) + 1, buf, 4096)
  val () = $A.free<byte>(na)
  val k = (case+ got of | ~$R.some(n) => n | ~$R.none() => 0): int
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val () = (if k > 0 then copy_to_builder_v(bv_b, 0, k, 4096, out) else ())
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in k > 0 end

(* The slots' directory appended to out: BATS_LOCK_DIR, else
   ~/.cache/bats (as gen-pwa test's PWA_TEST_LOCK_DIR, else
   ~/.cache/pwa-test) *)
#pub fn slot_dir (out: !$B.builder_v >> $B.builder_v): void

implement slot_dir (out) =
  if env_value("BATS_LOCK_DIR", out) then ()
  else let
    val _ = env_value("HOME", out)
  in bput_v(out, "/.cache/bats") end

(* The file of slot i appended to out: <dir>/slot-<i>.lock, the name
   gen-pwa test gives its slots, so one directory is one pool *)
#pub fn slot_path (i: int, out: !$B.builder_v >> $B.builder_v): void

implement slot_path (i, out) = let
  val () = slot_dir(out)
  val () = bput_v(out, "/slot-")
  val () = put_int_v(out, i)
in bput_v(out, ".lock") end

(* What bats starts (patsopt, cc, a test runner) gets this process's
   environment, and, while this bats holds a machine slot
   (bats-lang/bats#252), BATS_SLOT_HELD naming it: a bats started by it
   runs in that slot instead of waiting for another, as a command make
   starts runs in the job slot make reserved for it. Holding none, the
   environment is this process's alone. extra's NAME=VALUE entries are
   added too, each replacing that variable. *)
#pub fn spawn_child_with
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: $P.NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv($P.arg_entry),
   extra: $L.listv($P.arg_entry),
   stdin_cfg: $P.stream_config(sin),
   stdout_cfg: $P.stream_config(sout),
   stderr_cfg: $P.stream_config(serr))
  : $R.result($P.spawn_pipes(sin, sout, serr), int)

implement spawn_child_with (nul | path, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg) = let
  val held = !g_slot_held
  val extra = (if held > 0 then let
      var e : $B.builder_v = $B.create()
      val () = bput_v(e, "BATS_SLOT_HELD=")
      val () = slot_path(held - 1, e)
    in $L.list_vt_cons(mk_arg(e), extra) end
    else extra): $L.listv($P.arg_entry)
in
  case+ extra of
  | ~$L.list_vt_nil() => $P.spawn_inherit_env_proved(nul | path, argv, stdin_cfg, stdout_cfg, stderr_cfg)
  | $L.list_vt_cons(_, _) => $P.spawn_inherit_env_with_proved(nul | path, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg)
end

(* As spawn_child_with, with no extra entries *)
#pub fn spawn_child
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: $P.NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv($P.arg_entry),
   stdin_cfg: $P.stream_config(sin),
   stdout_cfg: $P.stream_config(sout),
   stderr_cfg: $P.stream_config(serr))
  : $R.result($P.spawn_pipes(sin, sout, serr), int)

implement spawn_child (nul | path, argv, stdin_cfg, stdout_cfg, stderr_cfg) =
  spawn_child_with(nul | path, argv, $L.list_vt_nil(), stdin_cfg, stdout_cfg, stderr_cfg)

(* The exit status of a waited child, as the callers that only want a number use it
   (keyword: capture, bats#544): the status of one that exited; ~1 for one a signal ended,
   a failed wait and a status that is neither, each its own arm so none is folded by accident.
   Callers that must tell them apart match child_wait_outcome themselves. *)
#pub fn wait_exit_status (c: $P.child): int

implement wait_exit_status (c) =
  case+ $P.child_wait_outcome(c) of
  | ~$P.child_exited(n) => n
  | ~$P.child_signaled(_) => ~1
  | ~$P.child_wait_failed(_) => ~1
  | ~$P.child_wait_unexpected(_) => ~1

(* A waited child's outcome given up, for a path that has no use for how it ended *)
fn wait_outcome_drop (o: $P.child_outcome): void =
  case+ o of
  | ~$P.child_exited(_) => ()
  | ~$P.child_signaled(_) => ()
  | ~$P.child_wait_failed(_) => ()
  | ~$P.child_wait_unexpected(_) => ()

(* How running a program went: it exited with a status (1 if it did not
   exit normally), or it could not be started *)
#pub datavtype program_run = Exited of int | NotStarted

(* Runs exec with argv, sharing this process's stdin, stdout, stderr and
   environment, as the Rust bats's Command::status did *)
#pub fn run_program {le:agz}{ne:pos}{cs:$A.cells}{k:nat | k < ne}
  (nul: $P.NUL_AT(cs, ne, k) | exec_bv: !$A.cborrow(le, ne, cs), argv: $L.listv($P.arg_entry)): program_run

implement run_program (nul | exec_bv, argv) = let
  val spawned = spawn_child(nul | exec_bv, argv, $P.inherit(), $P.inherit(), $P.inherit())
in
  case+ spawned of
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
      val () = $P.pipe_end_close(sin_p)
      val () = $P.pipe_end_close(sout_p)
      val () = $P.pipe_end_close(serr_p)
      val ec = wait_exit_status(child)
    in Exited(if ec >= 0 then ec else 1) end
  | ~$R.err(_) => NotStarted()
end

#pub fn run_cmd {le:agz}{ne:pos}{cs:$A.cells}{k:nat | k < ne}
  (nul: $P.NUL_AT(cs, ne, k) | exec_bv: !$A.cborrow(le, ne, cs),
   argv: $L.listv($P.arg_entry)): int

implement run_cmd (nul | exec_bv, argv) = let
  val sr = spawn_child(nul | exec_bv, argv,
    $P.dev_null(), $P.dev_null(), $P.pipe_new())
in
  case+ sr of
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
      val () = $P.pipe_end_close(sin_p)
      val () = $P.pipe_end_close(sout_p)
      val+ ~$P.pipe_fd(err_fd) = serr_p
      val eb = $A.alloc<byte>(65536)
      val err_r = $F.file_read(err_fd, eb, 65536)
      val elen = (case+ err_r of
        | ~$R.ok(n) => n | ~$R.err(_) => 0): int
      val ecr = $F.file_close(err_fd)
      val () = $R.discard<int><$F.io_error>(ecr)
      val ec = wait_exit_status(child)
    in
      if ec <> 0 then let
        val @(fz_eb2, bv_eb2) = $A.freeze<byte>(eb)
        val () = print_borrow(bv_eb2, 0, elen, 65536)
        val () = $A.drop<byte>(fz_eb2, bv_eb2)
        val () = $A.free<byte>($A.thaw<byte>(fz_eb2))
      in ec end
      else let
        val () = $A.free<byte>(eb)
      in 0 end
    end
  | ~$R.err(_) => ~1
end

(* Parse a decimal integer from a byte buffer *)
#pub fn parse_decimal {l:agz}{n:pos}
  (buf: !$A.arr(byte, l, n), len: int, max: int n): int

implement parse_decimal (buf, len, max) = let
  fun loop {l:agz}{n:pos}{p:nat | p <= n} .<n - p>.
    (buf: !$A.arr(byte, l, n), max: int n, pos: int p, len: int, acc: int): int =
    if pos >= max then acc
    else if pos >= len then acc
    else let
      val b = byte2int0($A.get<byte>(buf, pos))
    in
      if b >= 48 then
        if b <= 57 then loop(buf, max, pos + 1, len, acc * 10 + (b - 48))
        else acc
      else acc
    end
in loop(buf, max, 0, len, 0) end

(* Convert unix timestamp to calendar version: @(year, month, day, secs_of_day) *)
(* Hinnant's civil_from_days algorithm *)
#pub fn timestamp_to_calver(ts: int): @(int, int, int, int)

implement timestamp_to_calver(ts) = let
  val day_secs = 86400
  val days = ts / day_secs
  val secs_of_day = ts - days * day_secs
  val z = days + 719468
  val zz = (if z >= 0 then z else z - 146096): int
  val era = $AR.div_int_int(zz, 146097)
  val doe = z - $AR.mul_int_int(era, 146097)
  val yoe = $AR.div_int_int(doe - $AR.div_int_int(doe, 1460) + $AR.div_int_int(doe, 36524) - $AR.div_int_int(doe, 146096), 365)
  val y = yoe + $AR.mul_int_int(era, 400)
  val doy = doe - ($AR.mul_int_int(365, yoe) + $AR.div_int_int(yoe, 4) - $AR.div_int_int(yoe, 100))
  val mp = $AR.div_int_int($AR.mul_int_int(5, doy) + 2, 153)
  val d = doy - $AR.div_int_int($AR.mul_int_int(153, mp) + 2, 5) + 1
  val m = (if mp < 10 then $AR.add_int_int(mp, 3) else $AR.sub_int_int(mp, 9)): int
  val y2 = (if m <= 2 then $AR.add_int_int(y, 1) else y): int
in @(y2, m, d, secs_of_day) end

(* How a captured run went (capture area: bats#444). The child's stdout is
   read to its end, so bats never closes the pipe under a writer (no
   SIGPIPE, no race on the exit status); the first 4096 bytes are kept.
   CaptureFits: exit 0, the output fits (its length). CaptureFailed: a
   non-zero status, the output fits. CaptureLonger: more than the buffer,
   the child's own status and the exact number of bytes it wrote, as
   mebibytes and a remainder (bytes = mebibytes * 1048576 + remainder, the
   remainder under 1048576). CaptureReadFailed: a read failed, with what was
   kept (the status is not told: a child whose output could not be read to
   its end is not known to have ended). CaptureWaitFailed: the output was
   read to its end but child_wait_outcome gave no exit status (a failed wait,
   a status that is neither an exit nor a signal, or a child ended by a signal),
   with the length kept and the bytes written as in CaptureLonger.
   CaptureNotRun: the errno of the failure to run it. No constructor holds
   a status of -1. Linear: a caller matches every constructor. *)
#pub datavtype capture_outcome =
  | CaptureFits of ([k:nat | k <= 4096] int k)
  | CaptureFailed of (int, [k:nat | k <= 4096] int k)
  | CaptureLonger of (int, int, int)
  | CaptureReadFailed of ([k:nat | k <= 4096] int k, $F.io_error)
  | CaptureWaitFailed of ([k:nat | k <= 4096] int k, int, int)
  | CaptureNotRun of (int)

(* Where a read of the child's output ended (capture area) *)
datavtype capture_end =
  | CaptureEnded of ()
  | CaptureEndFailed of ($F.io_error)

(* chunk[i, m) put at out[filled + i] (capture area) *)
fun capture_put {lo:agz}{lc:agz}{cap:pos}{f:nat}{m:nat | m <= 4096; f + m <= cap}{i:nat | i <= m} .<m - i>.
  (out: !$A.arr(byte, lo, cap), filled: int f,
   chunk: !$A.arr(byte, lc, 4096), m: int m, i: int i): int(f + m) =
  if i >= m then filled + m
  else let
    val () = $A.set<byte>(out, filled + i, $A.get<byte>(chunk, i))
  in capture_put(out, filled, chunk, m, i + 1) end

(* The count of bytes read is mebibytes (at most 67108863, 64 TiB) and a
   remainder under 1048576, so it is exact for any stream and its lexicographic
   growth is the loop's metric (capture area) *)
fn capture_add {g,r:nat | r < 1048576; g < 67108864}{k:pos | k <= 4096}
  (mebi: int g, rest: int r, k: int k)
  : [g2,r2:nat | r2 < 1048576; g2 <= 67108864; g2 > g || (g2 == g && r2 > r)] @(int g2, int r2) =
  if rest + k >= 1048576 then @(mebi + 1, rest + k - 1048576)
  else @(mebi, rest + k)

(* Reads fd to its end, keeping the first cap bytes in out (cap is out's size) and
   counting every byte exactly; a stream of 64 TiB or more is a failed read,
   FileTooLarge (capture area) *)
fun capture_read {lo:agz}{lc:agz}{cap:pos}{f:nat | f <= cap}{g,r:nat | r < 1048576; g <= 67108864}
  .<67108864 - g, 1048576 - r>.
  (fd: !$F.fd, out: !$A.arr(byte, lo, cap), cap: int cap, chunk: !$A.arr(byte, lc, 4096),
   filled: int f, mebi: int g, rest: int r)
  : @([h:nat | h <= cap] int h, [u:nat] int u, [v:nat] int v, capture_end) =
  if mebi >= 67108864 then @(filled, mebi, rest, CaptureEndFailed($F.FileTooLarge()))
  else case+ $F.file_read(fd, chunk, 4096) of
  | ~$R.err(e) => @(filled, mebi, rest, CaptureEndFailed(e))
  | ~$R.ok(k) =>
    if k <= 0 then @(filled, mebi, rest, CaptureEnded())
    else let
      val kept = (if filled + k <= cap then capture_put(out, filled, chunk, k, 0)
                  else capture_put(out, filled, chunk, cap - filled, 0)): [h:nat | h <= cap] int h
      val @(mebi2, rest2) = capture_add(mebi, rest, k)
    in capture_read(fd, out, cap, chunk, kept, mebi2, rest2) end

(* As run_cmd_capture, with the outcome a type: stdout is read to its end,
   stderr goes to /dev/null, and a longer output is its own constructor *)
#pub fn run_cmd_capture_outcome {le:agz}{lo:agz}{ne:pos}{cs:$A.cells}{k:nat | k < ne}
  (nul: $P.NUL_AT(cs, ne, k) | exec_bv: !$A.cborrow(le, ne, cs),
   argv: $L.listv($P.arg_entry),
   outbuf: !$A.arr(byte, lo, 4096)): capture_outcome

implement run_cmd_capture_outcome (nul | exec_bv, argv, outbuf) = let
  val sr = spawn_child(nul | exec_bv, argv,
    $P.dev_null(), $P.pipe_new(), $P.dev_null())
in
  case+ sr of
  | ~$R.err(e) => CaptureNotRun(e)
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
      val () = $P.pipe_end_close(sin_p)
      val () = $P.pipe_end_close(serr_p)
      val+ ~$P.pipe_fd(out_fd) = sout_p
      val chunk = $A.alloc<byte>(4096)
      val @(kept, mebi, rest, ended) = capture_read(out_fd, outbuf, 4096, chunk, 0, 0, 0)
      val () = $A.free<byte>(chunk)
      val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
      val waited = $P.child_wait_outcome(child)
    in
      case+ ended of
      | ~CaptureEndFailed(e) => let
          val () = wait_outcome_drop(waited)
        in CaptureReadFailed(kept, e) end
      | ~CaptureEnded() =>
        (case+ waited of
        | ~$P.child_signaled(_) => CaptureWaitFailed(kept, mebi, rest)
        | ~$P.child_wait_failed(_) => CaptureWaitFailed(kept, mebi, rest)
        | ~$P.child_wait_unexpected(_) => CaptureWaitFailed(kept, mebi, rest)
        | ~$P.child_exited(status) =>
          if mebi > 0 || rest > 4096 then CaptureLonger(status, mebi, rest)
          else if status = 0 then CaptureFits(kept)
          else CaptureFailed(status, kept))
    end
end

(* How a run whose stderr is this process's went (capture area, bats#582): its stdout is read to
   its end as run_cmd_capture_outcome reads it, the first cap bytes kept in the caller's buffer,
   and the child says its own reason for a failure where the user reads it. ShownFits: exit 0,
   the length kept. ShownFailed: a non-zero status. ShownLonger: more than cap bytes, its status.
   ShownReadFailed: a read failed. ShownWaitFailed: no exit status (a failed wait, or a signal).
   ShownNotRun: the errno of the failure to run it. Linear: a caller matches every constructor. *)
#pub datavtype capture_shown(int) =
  | {cap:int}{k:nat | k <= cap} ShownFits(cap) of int k
  | {cap:int} ShownFailed(cap) of int
  | {cap:int} ShownLonger(cap) of int
  | {cap:int} ShownReadFailed(cap) of $F.io_error
  | {cap:int} ShownWaitFailed(cap) of ()
  | {cap:int} ShownNotRun(cap) of int

(* Runs exec with argv, stdin /dev/null, stderr this process's, and keeps the first cap bytes of
   its stdout in outbuf (capture area, bats#582: bats fixtures --changed-since runs git so) *)
#pub fn run_cmd_capture_shown {le:agz}{lo:agz}{ne:pos}{cs:$A.cells}{k:nat | k < ne}{cap:pos}
  (nul: $P.NUL_AT(cs, ne, k) | exec_bv: !$A.cborrow(le, ne, cs),
   argv: $L.listv($P.arg_entry),
   outbuf: !$A.arr(byte, lo, cap), cap: int cap): capture_shown(cap)

implement run_cmd_capture_shown (nul | exec_bv, argv, outbuf, cap) = let
  val sr = spawn_child(nul | exec_bv, argv,
    $P.dev_null(), $P.pipe_new(), $P.inherit())
in
  case+ sr of
  | ~$R.err(e) => ShownNotRun(e)
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
      val () = $P.pipe_end_close(sin_p)
      val () = $P.pipe_end_close(serr_p)
      val+ ~$P.pipe_fd(out_fd) = sout_p
      val chunk = $A.alloc<byte>(4096)
      val @(kept, mebi, rest, ended) = capture_read(out_fd, outbuf, cap, chunk, 0, 0, 0)
      val () = $A.free<byte>(chunk)
      val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
      val waited = $P.child_wait_outcome(child)
    in
      case+ ended of
      | ~CaptureEndFailed(e) => let
          val () = wait_outcome_drop(waited)
        in ShownReadFailed(e) end
      | ~CaptureEnded() =>
        (case+ waited of
        | ~$P.child_signaled(_) => ShownWaitFailed()
        | ~$P.child_wait_failed(_) => ShownWaitFailed()
        | ~$P.child_wait_unexpected(_) => ShownWaitFailed()
        | ~$P.child_exited(status) =>
          if mebi > 0 || rest > cap then ShownLonger(status)
          else if status = 0 then ShownFits(kept)
          else ShownFailed(status))
    end
end

(* Runs the tool `name` of PATH (argv[0] is `name`, `rest` follows) and keeps what its stdout fits
   in out: its exit status (-1 when it did not run or its output could not be read) and the length
   kept (public: bats check-push and the built-commit module run git so) *)
#pub fn tool_output {lo:agz}{sn:nat | sn < $B.BUILDER_CAP}
  (name: string sn, rest: $L.listv($P.arg_entry), out: !$A.arr(byte, lo, 4096))
  : @(int, [k:nat | k <= 4096] int k)

implement tool_output (name, rest, out) = let
  val (nul_tool | tool_exec) = $P.path_of_string_proved(name)
  val @(fz_tool, bv_tool) = $A.barr_freeze(tool_exec)
  var name_builder : $B.builder_v = $B.create()
  val () = bput_v(name_builder, name)
  val argv = $L.list_vt_cons(mk_arg(name_builder), rest)
  val outcome = run_cmd_capture_outcome(nul_tool | bv_tool, argv, out)
  val result = (case+ outcome of
    | ~CaptureFits(n) => @(0, n)
    | ~CaptureFailed(status, n) => @(status, n)
    | ~CaptureLonger(status, _, _) => @(status, 4096)
    | ~CaptureReadFailed(_, _) => @(~1, 0)
    | ~CaptureWaitFailed(_, _, _) => @(~1, 0)
    | ~CaptureNotRun(_) => @(~1, 0)): @(int, [k:nat | k <= 4096] int k)
  val () = $A.cborrow_drop(fz_tool, bv_tool)
  val () = $A.barr_free($A.barr_thaw(fz_tool))
in result end

(* As tool_output with a buffer of 65536 bytes: the status (-1 when it did not run or its output could not be read),
   the length kept and whether the output was longer than the buffer (keyword: pins-check; public: bats pins-check reads
   a diff so) *)
#pub fn tool_output_wide {lo:agz}{sn:nat | sn < $B.BUILDER_CAP}
  (name: string sn, rest: $L.listv($P.arg_entry), out: !$A.arr(byte, lo, 65536))
  : @(int, [k:nat | k <= 65536] int k, bool)

implement tool_output_wide (name, rest, out) = let
  val (nul_tool | tool_exec) = $P.path_of_string_proved(name)
  val @(fz_tool, bv_tool) = $A.barr_freeze(tool_exec)
  var name_builder : $B.builder_v = $B.create()
  val () = bput_v(name_builder, name)
  val argv = $L.list_vt_cons(mk_arg(name_builder), rest)
  val sr = spawn_child(nul_tool | bv_tool, argv, $P.dev_null(), $P.pipe_new(), $P.dev_null())
  val result = (case+ sr of
    | ~$R.err(_) => @(~1, 0, false)
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
        val () = $P.pipe_end_close(sin_p)
        val () = $P.pipe_end_close(serr_p)
        val+ ~$P.pipe_fd(out_fd) = sout_p
        val chunk = $A.alloc<byte>(4096)
        val @(kept, mebi, rest, ended) = capture_read(out_fd, out, 65536, chunk, 0, 0, 0)
        val () = $A.free<byte>(chunk)
        val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
        val status = wait_exit_status(child)
      in
        case+ ended of
        | ~CaptureEndFailed(_) => @(~1, 0, false)
        | ~CaptureEnded() => @(status, kept, mebi > 0 || rest > 65536)
      end): @(int, [k:nat | k <= 65536] int k, bool)
  val () = $A.cborrow_drop(fz_tool, bv_tool)
  val () = $A.barr_free($A.barr_thaw(fz_tool))
in result end

(* The prelude line count in <in>.pre, written next to the .dats
   in[0, il) by preprocess_one; 0 when there is none *)
fun digits_val {lb:agz}{i,k:nat | i <= k; k <= 16} .<k - i>.
  (b: !$A.borrow(byte, lb, 16), i: int i, k: int k, v: int): int =
  if i >= k then v
  else let val c = byte2int0($A.read<byte>(b, i)) in
    if c < 48 then v else if c > 57 then v
    else digits_val(b, i + 1, k, v * 10 + (c - 48))
  end

fn read_prelude {li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288} (in_bv: !$A.borrow(byte, li, ni), in_len: int im): int = let
  var pb : $B.builder_v = $B.create()
  val () = copy_to_builder_v(in_bv, 0, in_len - 1, in_len, pb)
  val () = bput_v(pb, ".pre")
  val () = put_char_v(pb, 0)
  val @(pa, pal) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val n = (case+ file_open_m(bv_p, pal, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => 0
    | ~$R.ok(fd) => let
        val buf = $A.alloc<byte>(16)
        val k = (case+ $F.file_read(fd, buf, 16) of
          | ~$R.ok(k) => k | ~$R.err(_) => 0): [k:nat | k <= 16] int k
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        val @(fz_b, bv_b) = $A.freeze<byte>(buf)
        val v = digits_val(bv_b, 0, k, 0)
        val () = $A.drop<byte>(fz_b, bv_b)
        val () = $A.free<byte>($A.thaw<byte>(fz_b))
      in v end): int
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in n end

(* Everything left to read from fd, read and dropped (bats-lang/bats#524):
   a child whose pipe is closed while it still writes dies of SIGPIPE, and
   a run so ended was taken for the memory cap's. At most fuel reads of 4096
   bytes (64 GiB for the fuel drain_fd gives), so the loop is total. *)
fun discard_fd {f:nat} .<f>.
  (fd: !$F.fd, fuel: int f): void =
  if fuel <= 0 then () else let
    val buf = $A.alloc<byte>(4096)
    val k = (case+ $F.file_read(fd, buf, 4096) of
      | ~$R.ok(k) => k | ~$R.err(_) => 0): [k:nat | k <= 4096] int k
    val () = $A.free<byte>(buf)
  in
    if k <= 0 then () else discard_fd(fd, fuel - 1)
  end

(* Everything left to read from fd appended to out, up to about 500000
   bytes (Rust reads patsopt's whole stderr), the rest read to the end and
   dropped so the child never writes to a closed pipe; total bytes read so
   far *)
fun drain_fd {t:nat | t <= 500000} .<500000 - t>.
  (fd: !$F.fd, out: !$B.builder_v >> $B.builder_v, total: int t): void = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $F.file_read(fd, buf, 4096) of
    | ~$R.ok(k) => k | ~$R.err(_) => 0): [k:nat | k <= 4096] int k
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val () = copy_to_builder_v(bv_b, 0, k, 4096, out)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in
  if k <= 0 then ()
  else if total + k > 500000 then discard_fd(fd, 16777216)
  else drain_fd(fd, out, total + k)
end

(* The end of the line holding e[i] (its newline, or n) *)
fun line_end_at {le:agz}{ne:pos}{i,n:nat | i <= n; n <= ne} .<n - i>.
  (e: !$A.borrow(byte, le, ne), i: int i, n: int n): [j:nat | i <= j; j <= n] int j =
  if i >= n then i
  else if byte2int0($A.read<byte>(e, i)) = 10 then i
  else line_end_at(e, i + 1, n)

(* Whether e[i, j) holds the k bytes of lit somewhere *)
fun has_lit {le:agz}{ne:pos}{m:pos | m <= 16}{i,j:nat | i <= j; j <= ne} .<j - i>.
  (e: !$A.borrow(byte, le, ne), i: int i, j: int j, lit: &(@[char][m]), k: int m): bool =
  if i + k > j then false
  else if lit_at(e, i, j, lit, k) then true
  else has_lit(e, i + 1, j, lit, k)

(* The digits at e[i, j): their end, and their value *)
fun num_at {le:agz}{ne:pos}{i,j:nat | i <= j; j <= ne} .<j - i>.
  (e: !$A.borrow(byte, le, ne), i: int i, j: int j, v: int): @([r:nat | i <= r; r <= j] int r, int) =
  if i >= j then @(i, v)
  else let val c = byte2int0($A.read<byte>(e, i)) in
    if c < 48 then @(i, v) else if c > 57 then @(i, v)
    else num_at(e, i + 1, j, v * 10 + (c - 48))
  end

(* v - off (at least 0) when there were digits *)
fn put_line_num (out: !$B.builder_v >> $B.builder_v, has: bool, v: int, off: int): void =
  if ~has then bput_v(out, "")
  else if v > off then put_int_v(out, v - off)
  else put_int_v(out, 0)

(* i + k, but at most j *)
fn adv_to {i,j:nat | i < j}{k:pos} (i: int i, k: int k, j: int j): [r:int | i < r; r <= j] int r =
  if i + k <= j then i + k else j

(* The end of the quoted text from t[i]: its closing '"', or n at a
   newline or the end *)
fun quote_close {lt:agz}{nt:pos}{i,n:nat | i <= n; n <= nt} .<n - i>.
  (t: !$A.borrow(byte, lt, nt), i: int i, n: int n): [r:nat | i <= r; r <= n] int r =
  if i >= n then n
  else let val c = byte2int0($A.read<byte>(t, i)) in
    if c = 34 then i else if c = 10 then n else quote_close(t, i + 1, n)
  end

(* The length of the staload bats wrote at t[p] beside the source's text,
   ` staload _ = "<dir>bats_instances/<name>.dats"`, else 0 (keyword:
   share-instance offsets) *)
fn inserted_at {lt:agz}{nt:pos}{p,n:nat | p <= n; n <= nt}
  (t: !$A.borrow(byte, lt, nt), p: int p, n: int n): int = let
  var s_c = @[char][14](' ', 's', 't', 'a', 'l', 'o', 'a', 'd', ' ', '_', ' ', '=', ' ', '"')
  var i_c = @[char][15]('b', 'a', 't', 's', '_', 'i', 'n', 's', 't', 'a', 'n', 'c', 'e', 's', '/')
  var d_c = @[char][5]('.', 'd', 'a', 't', 's')
in
  if p + 14 > n then 0
  else if ~lit_at(t, p, n, s_c, 14) then 0
  else let
    val q = quote_close(t, p + 14, n)
  in
    if q >= n then 0
    else if q < p + 14 + 20 then 0
    else if ~lit_at(t, q - 5, n, d_c, 5) then 0
    else if ~has_lit(t, p + 14, q, i_c, 15) then 0
    else q + 1 - p
  end
end

(* acc and the bytes of the staloads bats wrote (inserted_at) on t[i, n)
   before the line `line`, t[i] on the line cur (keyword: share-instance
   offsets) *)
fun inserted_before {lt:agz}{nt:pos}{i,n:nat | i <= n; n <= nt} .<n - i>.
  (t: !$A.borrow(byte, lt, nt), i: int i, n: int n, cur: int, line: int, acc: int): int =
  if i >= n then acc
  else if cur >= line then acc
  else if byte2int0($A.read<byte>(t, i)) = 10 then inserted_before(t, i + 1, n, cur + 1, line, acc)
  else inserted_before(t, i + 1, n, cur, line, acc + inserted_at(t, i, n))

(* e[i, j) with .sats and .dats as .bats and build/ and bats_instances/
   dropped (a module's shared implements are line for line with its .bats,
   keyword: share-instance), and, when adj, each line=N as line=N-off (at
   least 0) and each byte offset B(line=N as B less the bytes bats wrote
   on the lines of the file's text t[0, tk) before N, the offset of the
   text Rust emitted (keyword: share-instance offsets) *)
fun remap_line {le:agz}{ne:pos}{i,j:nat | i <= j; j <= ne}{lt:agz}{nt:pos}{tk:nat | tk <= nt} .<j - i>.
  (e: !$A.borrow(byte, le, ne), i: int i, j: int j, adj: bool, off: int,
   t: !$A.borrow(byte, lt, nt), tk: int tk,
   out: !$B.builder_v >> $B.builder_v): void =
  if i >= j then ()
  else let
    var s_c = @[char][5]('.', 's', 'a', 't', 's')
    var d_c = @[char][5]('.', 'd', 'a', 't', 's')
    var b_c = @[char][6]('b', 'u', 'i', 'l', 'd', '/')
    var l_c = @[char][5]('l', 'i', 'n', 'e', '=')
    var i_c = @[char][15]('b', 'a', 't', 's', '_', 'i', 'n', 's', 't', 'a', 'n', 'c', 'e', 's', '/')
    val ext = (if i + 5 > j then false
               else if lit_at(e, i, j, s_c, 5) then true
               else lit_at(e, i, j, d_c, 5)): bool
    val bld = (if i + 6 > j then false else lit_at(e, i, j, b_c, 6)): bool
    val shared = (if i + 15 > j then false else lit_at(e, i, j, i_c, 15)): bool
    val lin = (if ~adj then false else if i + 5 > j then false
               else lit_at(e, i, j, l_c, 5)): bool
    var o_c = @[char][6]('\(', 'l', 'i', 'n', 'e', '=')
    val c0 = byte2int0($A.read<byte>(e, i))
    val @(be, bv) = (if ~adj then @(i, 0) else if c0 < 48 then @(i, 0) else if c0 > 57 then @(i, 0)
      else if i = 0 then @(i, 0) else if byte2int0($A.read<byte>(e, i - 1)) <> 32 then @(i, 0)
      else num_at(e, i, j, 0)): @([r:nat | i <= r; r <= j] int r, int)
    val byt = (if be <= i then false else if be + 6 > j then false
               else lit_at(e, be, j, o_c, 6)): bool
  in
    if ext then let
      val () = bput_v(out, ".bats")
    in remap_line(e, adv_to(i, 5, j), j, adj, off, t, tk, out) end
    else if bld then let
      val () = bput_v(out, "")
    in remap_line(e, adv_to(i, 6, j), j, adj, off, t, tk, out) end
    else if shared then remap_line(e, adv_to(i, 15, j), j, adj, off, t, tk, out)
    else if byt then let
      val line = (if be + 6 <= j then let val @(_, l) = num_at(e, be + 6, j, 0) in l end else 0): int
      val back = bv - inserted_before(t, 0, tk, 1, line, 0)
      val () = put_int_v(out, (if back > 0 then back else 0))
    in
      if be > i then remap_line(e, be, j, adj, off, t, tk, out)
      else remap_line(e, i + 1, j, adj, off, t, tk, out)
    end
    else if lin then let
      val () = bput_v(out, "line=")
      val ds = adv_to(i, 5, j)
      val @(ne, v) = num_at(e, ds, j, 0)
      val () = put_line_num(out, ne > ds, v, off)
    in remap_line(e, ne, j, adj, off, t, tk, out) end
    else let
      val () = put_char_v(out, byte2int0($A.read<byte>(e, i)))
    in remap_line(e, i + 1, j, adj, off, t, tk, out) end
  end

(* The end of the path e[i, r) that a location starts with: the ": "
   after it, or j *)
fun path_end {le:agz}{ne:pos}{i,j:nat | i <= j; j <= ne} .<j - i>.
  (e: !$A.borrow(byte, le, ne), i: int i, j: int j): [r:nat | i <= r; r <= j] int r =
  if i + 1 >= j then j
  else if byte2int0($A.read<byte>(e, i)) = 58 && byte2int0($A.read<byte>(e, i + 1)) = 32 then i
  else path_end(e, i + 1, j)

(* e[i, j) remapped (remap_line) with no file's text: its byte offsets as
   they are *)
fn remap_textless {le:agz}{ne:pos}{i,j:nat | i <= j; j <= ne}
  (e: !$A.borrow(byte, le, ne), i: int i, j: int j, adj: bool, off: int,
   out: !$B.builder_v >> $B.builder_v): void = let
  val none = $A.alloc<byte>(1)
  val @(fz_n, bv_n) = $A.freeze<byte>(none)
  val () = remap_line(e, i, j, adj, off, bv_n, 0, out)
  val () = $A.drop<byte>(fz_n, bv_n)
in $A.free<byte>($A.thaw<byte>(fz_n)) end

(* e[i, j) remapped (remap_line) for the .dats at the path e[i, pe): its
   lines less that file's own prelude (none for a module's shared
   implements), its byte offsets read against that file's text, or as they
   are when it cannot be read (keyword: share-instance offsets) *)
fn remap_against {le:agz}{ne:pos}{i,pe,j:nat | i < pe; pe <= j; j <= ne}
  (e: !$A.borrow(byte, le, ne), i: int i, pe: int pe, j: int j,
   out: !$B.builder_v >> $B.builder_v): void = let
  var pb : $B.builder_v = $B.create()
  val () = copy_to_builder_v(e, i, pe, j, pb)
  val () = put_char_v(pb, 0)
  val @(pa, pal) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val off = read_prelude(bv_p, pal)
  val () = (case+ read_whole_m(bv_p, pal) of
    | ~whole_err(_) => remap_textless(e, i, j, true, off, out)
    | ~whole_ok(ar, piece, size, n) => let
        val @(fz_t, bv_t) = $A.freeze<byte>(piece)
        val () = remap_line(e, i, j, true, off, bv_t, n, out)
        val () = $A.drop<byte>(fz_t, bv_t)
      in whole_free(ar, $A.thaw<byte>(fz_t)) end): void
  val () = $A.drop<byte>(fz_p, bv_p)
in $A.free<byte>($A.thaw<byte>(fz_p)) end

(* e[i, j) remapped. A location names its file, which need not be the one
   patsopt compiled (a template's body in another module's .dats): that
   file's prelude and text are used. Any other line that names a .dats is
   given off, the prelude of the compiled one (keyword: share-instance
   offsets) *)
fn remap_located {le:agz}{ne:pos}{i,j:nat | i <= j; j <= ne}
  (e: !$A.borrow(byte, le, ne), i: int i, j: int j, off: int,
   out: !$B.builder_v >> $B.builder_v): void = let
  val pe = path_end(e, i, j)
  var d_c = @[char][5]('.', 'd', 'a', 't', 's')
in
  if pe <= i then remap_textless(e, i, j, has_lit(e, i, j, d_c, 5), off, out)
  else if has_lit(e, i, pe, d_c, 5) && pe < j then remap_against(e, i, pe, j, out)
  else remap_textless(e, i, j, has_lit(e, i, j, d_c, 5), off, out)
end

(* The line e[i, j): as is when keep, else remapped *)
fn emit_line {le:agz}{ne:pos}{i,j:nat | i <= j; j <= ne}
  (e: !$A.borrow(byte, le, ne), i: int i, j: int j, keep: bool, off: int,
   out: !$B.builder_v >> $B.builder_v): void =
  if keep then copy_to_builder_v(e, i, j, j, out)
  else remap_located(e, i, j, off, out)

(* Rust's remap_errors of patsopt's stderr e[i, n), line by line *)
fun remap_errors {le:agz}{ne:pos}{i,n:nat | i <= n; n <= ne} .<n - i>.
  (e: !$A.borrow(byte, le, ne), i: int i, n: int n, off: int,
   out: !$B.builder_v >> $B.builder_v): void =
  if i >= n then ()
  else let
    val j = line_end_at(e, i, n)
    var t_c = @[char][11]('_', 'b', 'a', 't', 's', '_', 'e', 'n', 't', 'r', 'y')
    val keep = has_lit(e, i, j, t_c, 11)
    val () = emit_line(e, i, j, keep, off, out)
    val () = put_char_v(out, 10)
  in if j >= n then () else remap_errors(e, j + 1, n, off, out) end

(* A failed patsopt of in[0, il): its stderr as Rust prints it,
   "error: patsopt error:" and the lines remapped to the .bats *)
fn report_patsopt {li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (in_bv: !$A.borrow(byte, li, ni), in_len: int im, err: $B.builder_v): void = let
  val off = read_prelude(in_bv, in_len)
  val @(ea, en) = $B.into_arr(err)
  val @(fz_e, bv_e) = $A.freeze<byte>(ea)
  var out : $B.builder_v = $B.create()
  val () = bput_v(out, "error: patsopt error:\n")
  val () = remap_errors(bv_e, 0, en, off, out)
  val () = put_char_v(out, 10)
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
in prerr_builder(out) end

(* ============================================================
   What patsopt emits but only cc rejects: a template instance with no
   implementation, a function that captures its environment
   ============================================================ *)

(* What in patsopt's C only cc would reject *)
datatype emitted_flaw =
  | UnresolvedTemplate   (* PMVtmpltcstmat: an instance with no implementation *)
  | CapturingFunction    (* ATSERRORnotenvless: a plain function that captures *)

(* Whether "PMVtmpltcstmat" is at c[i]: patsopt's mark for a template
   instance it found no implementation for, which only cc rejects *)
fn is_unresolved_at {l:agz}{m:pos}
  (c: !$A.borrow(byte, l, m), i: pos_t, max: int m): bool = let
  var mark = @[char][14]('P', 'M', 'V', 't', 'm', 'p', 'l', 't', 'c', 's', 't', 'm', 'a', 't')
in lit_at(c, i, max, mark, 14) end

(* Whether "ATSERRORnotenvless" is at c[i]: patsopt's mark for a lambda
   whose kind is a plain function (FUN) but which captures a variable, so
   it has an environment a plain function cannot carry *)
fn is_capturing_at {l:agz}{m:pos}
  (c: !$A.borrow(byte, l, m), i: pos_t, max: int m): bool = let
  var mark = @[char][18]('A', 'T', 'S', 'E', 'R', 'R', 'O', 'R', 'n', 'o', 't', 'e', 'n', 'v', 'l', 'e', 's', 's')
in lit_at(c, i, max, mark, 18) end

(* Whether "loc0 = " is at c[i]: an instruction's source location
   follows it, in the comment patsopt writes before the instruction *)
fn is_location_at {l:agz}{m:pos}
  (c: !$A.borrow(byte, l, m), i: pos_t, max: int m): bool = let
  var mark = @[char][7]('l', 'o', 'c', '0', ' ', '=', ' ')
in lit_at(c, i, max, mark, 7) end

(* The first flaw in c[i, n), or n when there is none, and which it is;
   whether a source location comes before it, and where the last one
   before it starts (seen and location say so for c[0, i)) *)
fun find_flaw {l:agz}{m:pos}{i,n:nat | i <= n; n < m}{k:nat | k <= n} .<n - i>.
  (c: !$A.borrow(byte, l, m), i: int i, n: int n, max: int m, seen: bool, location: int k)
  : [r,q:nat | r <= n; q <= n] @(int r, emitted_flaw, bool, int q) =
  if i >= n then @(n, UnresolvedTemplate(), seen, location)
  else let
    val b = byte2int0($A.read<byte>(c, i))
  in
    if b = 80 && is_unresolved_at(c, i, max) then @(i, UnresolvedTemplate(), seen, location)
    else if b = 65 && is_capturing_at(c, i, max) then @(i, CapturingFunction(), seen, location)
    else if b = 108 && is_location_at(c, i, max) then
      find_flaw(c, i + 1, n, max, true, (if i + 7 <= n then i + 7 else n): [q:nat | q <= n] int q)
    else find_flaw(c, i + 1, n, max, seen, location)
  end

(* The first index in c[i, n) holding byte b, or n *)
fun index_of_byte {l:agz}{m:pos}{i,n:nat | i <= n; n < m} .<n - i>.
  (c: !$A.borrow(byte, l, m), i: int i, n: int n, b: int): [r:nat | i <= r; r <= n] int r =
  if i >= n then n
  else if byte2int0($A.read<byte>(c, i)) = b then i
  else index_of_byte(c, i + 1, n, b)

(* The end of the template name at c[i, n): its first '<', '(' or ')',
   or n *)
fun template_name_end {l:agz}{m:pos}{i,n:nat | i <= n; n < m} .<n - i>.
  (c: !$A.borrow(byte, l, m), i: int i, n: int n): [r:nat | i <= r; r <= n] int r =
  if i >= n then n
  else let
    val b = byte2int0($A.read<byte>(c, i))
  in
    if b = 60 || b = 40 || b = 41 then i
    else template_name_end(c, i + 1, n)
  end

(* The end of the instance at c[i, n): the ')' that closes the "(" it
   follows (depth counts the '(' opened since), or n *)
fun instance_end {l:agz}{m:pos}{i,n:nat | i <= n; n < m} .<n - i>.
  (c: !$A.borrow(byte, l, m), i: int i, n: int n, depth: int): [r:nat | i <= r; r <= n] int r =
  if i >= n then n
  else let
    val b = byte2int0($A.read<byte>(c, i))
  in
    if b = 40 then instance_end(c, i + 1, n, depth + 1)
    else if b = 41 then (if depth <= 0 then i else instance_end(c, i + 1, n, depth - 1))
    else instance_end(c, i + 1, n, depth)
  end

(* " --> " and the location c[s, e) (patsopt's "<path>.dats: <offset>
   (line=L, offs=O) -- ..."), as the .bats location: the path's .dats
   as .bats and build/ dropped, each line=L past the prelude of the file
   it names (remap_located, as patsopt's errors are reported) *)
fn put_location {l:agz}{m:pos}{s:nat}
  (c: !$A.borrow(byte, l, m), s: int s, e: int, max: int m, off: int,
   out: !$B.builder_v >> $B.builder_v): void = let
  var text : $B.builder_v = $B.create()
  val () = copy_to_builder_v(c, s, e, max, text)
  val @(text_array, text_len) = $B.into_arr(text)
  val @(fz_text, bv_text) = $A.freeze<byte>(text_array)
  val () = bput_v(out, " --> ")
  val () = remap_located(bv_text, 0, text_len, off, out)
  val () = put_char_v(out, 10)
  val () = $A.drop<byte>(fz_text, bv_text)
in $A.free<byte>($A.thaw<byte>(fz_text)) end

(* The error for the unresolved instance at c[at, n): the template's
   name, the instance as patsopt wrote it (at most 400 bytes of it),
   and, when seen, the .bats location of the instruction that uses it,
   whose text starts at c[location] *)
fn report_unresolved {l:agz}{m:pos}{at,n:nat | at <= n; n < m}{q:nat | q <= n}
  (c: !$A.borrow(byte, l, m), at: int at, n: int n, max: int m,
   seen: bool, location: int q, off: int): void = let
  val open_paren = index_of_byte(c, at, n, 40)
  val name_start = (if open_paren < n then open_paren + 1 else n): [s:nat | s <= n] int s
  val name_end = template_name_end(c, name_start, n)
  val whole_end = instance_end(c, name_start, n, 0)
  val shown_end = (if whole_end - name_start > 400 then name_start + 400 else whole_end): int
  var out : $B.builder_v = $B.create()
  val () = bput_v(out, "error: template '")
  val () = copy_to_builder_v(c, name_start, name_end, max, out)
  val () = bput_v(out, "' has no implementation for the instance ")
  val () = copy_to_builder_v(c, name_start, shown_end, max, out)
  val () = bput_v(out, "; implement it for that type where the instance can see it\n")
  val () = (if seen then put_location(c, location, index_of_byte(c, location, n, 10), max, off, out)
            else ()): void
in prerr_builder(out) end

(* The error for a capturing function at c[at, n): what it is, and, when
   seen, the .bats location of the lambda, whose text starts at
   c[location] *)
fn report_capturing {l:agz}{m:pos}{n:nat | n < m}{q:nat | q <= n}
  (c: !$A.borrow(byte, l, m), n: int n, max: int m, seen: bool, location: int q, off: int): void = let
  var out : $B.builder_v = $B.create()
  val () = bput_v(out, "error: a lambda whose kind is a plain function (=<fun1>, or a context that makes it one) captures a variable, which a plain function cannot carry; pass what it captures as an argument, or make it a linear closure (llam)\n")
  val () = (if seen then put_location(c, location, index_of_byte(c, location, n, 10), max, off, out)
            else ()): void
in prerr_builder(out) end

(* After patsopt made the C out[0, ol) of in[0, il) (paths), whether it
   holds what only cc would reject (a template instance with no
   implementation, a plain function that captures): the first one is
   reported, and the build fails, at check as at build (check runs no
   cc). 0 when there is none, else 1 *)
#pub fn check_emitted_flaws {lo,li:agz}{no:pos}{om:nat | om <= no; om <= 524288}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (out_bv: !$A.borrow(byte, lo, no), out_len: int om, in_bv: !$A.borrow(byte, li, ni), in_len: int im): int

implement check_emitted_flaws {lo,li}{no}{om}{ni}{im} (out_bv, out_len, in_bv, in_len) =
  case+ read_whole_m(out_bv, out_len) of
  | ~whole_err(_) => 0
  | ~whole_ok(ar, piece, size, n) => let
      val @(fz_c, bv_c) = $A.freeze<byte>(piece)
      val @(at, flaw, seen, location) = find_flaw(bv_c, 0, n, size, false, 0)
      val rc = (if at >= n then 0 else let
          val off = read_prelude(in_bv, in_len)
          val () = (case+ flaw of
            | UnresolvedTemplate() => report_unresolved(bv_c, at, n, size, seen, location, off)
            | CapturingFunction() => report_capturing(bv_c, n, size, seen, location, off)): void
          val () = set_build_err()
        in 1 end): int
      val () = $A.drop<byte>(fz_c, bv_c)
      val () = whole_free(ar, $A.thaw<byte>(fz_c))
    in rc end

(* ============================================================
   An optional cap on every patsopt run (BATS_PATSOPT_TIMEOUT_S,
   BATS_PATSOPT_MEM_MB)
   ============================================================ *)

(* The GMP build of ATS2's constraint solver can run away in time and in
   memory on a proof the machine-integer solver answers at once (one
   function of quire's library.bats grew past 6.4 GB in 14 minutes, an
   earlier run was killed by the system at 9.9 GB without a module being
   named: bats-lang/quire#594). With BATS_PATSOPT_TIMEOUT_S set to a
   number of seconds (wall clock) and/or BATS_PATSOPT_MEM_MB set to a
   number of megabytes (the address space), every patsopt run
   (patsopt_only, the one place patsopt is started) is held to it, and a
   run the cap ends fails the build naming its module, the cap and how to
   raise it, with its own exit status: 124 for the time, 125 for the
   memory. Unset or empty, nothing is read, made or said, as for
   BATS_SLOTS; anything else is said and ignored.

   This is a resource cap on an external process, not a runtime check of
   the program's safety: the types prove nothing about how long or how
   large patsopt's solver gets, so bats bounds the process (patsopt caps).

   How, with what is portable (sh and kill, which POSIX has; there is no
   timeout(1) on macOS, and the process package has no setrlimit or kill):
   a capped patsopt is started by sh -c, which lowers its own address
   space limit (ulimit -v, in KiB) and runs patsopt under it, and, for the
   time, keeps patsopt as its child and ends it with SIGALRM after the
   seconds (a sleep, killed when patsopt ends first), which it tells from
   any other death by the status 128 + 14 that wait gives (POSIX gives
   SIGALRM the number 14). The memory cap has no such sign, since
   RLIMIT_AS only makes allocations fail: a patsopt that fails with a
   signal under it, or whose stderr says its allocator or GMP's failed
   ("ats_malloc_gc", "Cannot allocate memory"), is the memory
   cap's. Where sh cannot lower the limit (ulimit -v is refused, as on
   systems that do not enforce RLIMIT_AS), that is said once and patsopt
   runs without the memory cap. *)

(* The count the environment variable name holds: 0 when it is not set
   or empty, -1 when it is not a number from 1 up (or has over 9 digits),
   else the number *)
fn env_count {sn:nat | sn < $B.BUILDER_CAP} (name: string sn): int = let
  var b : $B.builder_v = $B.create()
  val set = env_value(name, b)
  val @(a, k) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  fun digits {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
    (bv: !$A.borrow(byte, l, n), i: int i, k: int k, acc: int): int =
    if i >= k then acc
    else let
      val c = byte2int0($A.read<byte>(bv, i))
    in
      if c < 48 then ~1
      else if c > 57 then ~1
      else if acc > 99999999 then ~1
      else digits(bv, i + 1, k, acc * 10 + (c - 48))
    end
  val n = (if set then digits(bv, 0, k, 0) else 0): int
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if ~set then 0
  else if n < 1 then ~1
  else n
end

(* Whether this system's sh can limit its address space to mb megabytes *)
fn memory_limitable (mb: int): bool = let
  val (nul_x | exec) = $P.path_of_string_proved("sh")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 : $B.builder_v = $B.create()
  val () = bput_v(b1, "sh")
  var b2 : $B.builder_v = $B.create()
  val () = bput_v(b2, "-c")
  var b3 : $B.builder_v = $B.create()
  val () = bput_v(b3, "ulimit -v $(($1 * 1024)) 2>/dev/null")
  var b4 : $B.builder_v = $B.create()
  val () = bput_v(b4, "sh")
  var b5 : $B.builder_v = $B.create()
  val () = put_int_v(b5, mb)
  val rc = run_cmd(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_cons(mk_arg(b4),
    $L.list_vt_cons(mk_arg(b5), $L.list_vt_nil()))))))
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in rc = 0 end

(* Reads the two variables, once per process, into g_cap_secs and
   g_cap_mb (0: no cap) *)
fn caps_read (): void =
  if !g_cap_read then () else let
    val () = !g_cap_read := true
    val t = env_count("BATS_PATSOPT_TIMEOUT_S")
    val m = env_count("BATS_PATSOPT_MEM_MB")
    val () = (if t < 0 then
        prerr! ("warning: BATS_PATSOPT_TIMEOUT_S is not a number of seconds from 1 up, so patsopt runs without a time cap\n")
      else !g_cap_secs := t): void
    val () = (if m < 0 then
        prerr! ("warning: BATS_PATSOPT_MEM_MB is not a number of megabytes from 1 up, so patsopt runs without a memory cap\n")
      else if m = 0 then ()
      else if memory_limitable(m) then !g_cap_mb := m
      else
        prerr! ("warning: BATS_PATSOPT_MEM_MB is set, but this system's sh cannot limit memory (ulimit -v), so patsopt runs without a memory cap\n")): void
  in end

(* Whether e[i] starts what ATS's allocator says when memory runs out *)
fn is_ats_malloc_at {l:agz}{n:pos}{mx:nat | mx <= n}
  (e: !$A.borrow(byte, l, n), i: pos_t, max: int mx): bool = let
  var mark = @[char][13]('a', 't', 's', '_', 'm', 'a', 'l', 'l', 'o', 'c', '_', 'g', 'c')
in lit_at(e, i, max, mark, 13) end

(* Whether e[i] starts what GMP says when memory runs out *)
fn is_gmp_alloc_at {l:agz}{n:pos}{mx:nat | mx <= n}
  (e: !$A.borrow(byte, l, n), i: pos_t, max: int mx): bool = let
  var mark = @[char][22]('C', 'a', 'n', 'n', 'o', 't', ' ', 'a', 'l', 'l', 'o', 'c', 'a', 't', 'e', ' ', 'm', 'e', 'm', 'o', 'r', 'y')
in lit_at(e, i, max, mark, 22) end

(* Whether patsopt's stderr err says its allocator or GMP's failed (only
   looked for when wanted), and the same stderr again *)
fn memory_said (wanted: bool, err: $B.builder_v): @(bool, $B.builder_v) =
  if ~wanted then @(false, err) else let
  val @(ea, en) = $B.into_arr(err)
  val @(fz, bv) = $A.freeze<byte>(ea)
  fun scan {l:agz}{sn:pos}{n:nat | n <= sn}{i:nat | i <= n} .<n - i>.
    (bv: !$A.borrow(byte, l, sn), i: int i, n: int n): bool =
    if i >= n then false
    else if is_ats_malloc_at(bv, i, n) then true
    else if is_gmp_alloc_at(bv, i, n) then true
    else scan(bv, i + 1, n)
  val said = scan(bv, 0, en)
  var again : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, 0, en, en, again)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in @(said, again) end

(* The module whose .dats is in[0, in_len - 1) (build/src/m.dats) as its
   source is named, src/m.bats, appended to out *)
fn module_put {li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   out: !$B.builder_v >> $B.builder_v): void = let
  val stop = in_len - 1
  val built = (peek(in_bv, 0, in_len) = 98 && peek(in_bv, 1, in_len) = 117
    && peek(in_bv, 2, in_len) = 105 && peek(in_bv, 3, in_len) = 108
    && peek(in_bv, 4, in_len) = 100 && peek(in_bv, 5, in_len) = 47): bool
  val start = (if built then 6 else 0): [s:nat | s <= 6] int s
  val dats = (stop >= start + 5 && peek(in_bv, stop - 5, in_len) = 46
    && peek(in_bv, stop - 4, in_len) = 100 && peek(in_bv, stop - 3, in_len) = 97
    && peek(in_bv, stop - 2, in_len) = 116 && peek(in_bv, stop - 1, in_len) = 115): bool
  val () = copy_to_builder_v(in_bv, start, (if dats then stop - 5 else stop), in_len, out)
in (if dats then bput_v(out, ".bats") else ()) end

(* A run the cap ended, reported (the time cap's when time is true, else
   the memory cap's), and the build failed with the cap's own status *)
fn cap_report {li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (time: bool, in_bv: !$A.borrow(byte, li, ni), in_len: int im): void = let
  var m : $B.builder_v = $B.create()
  val () = bput_v(m, "error: patsopt on ")
  val () = module_put(in_bv, in_len, m)
  val () = (if time then let
      val () = bput_v(m, " was stopped by the time cap: it did not finish within BATS_PATSOPT_TIMEOUT_S=")
      val () = put_int_v(m, !g_cap_secs)
    in bput_v(m, " seconds. Raise BATS_PATSOPT_TIMEOUT_S, or unset it for no time cap.\n") end
    else let
      val () = bput_v(m, " was stopped by the memory cap: it ran out of memory under BATS_PATSOPT_MEM_MB=")
      val () = put_int_v(m, !g_cap_mb)
    in bput_v(m, " megabytes of address space. Raise BATS_PATSOPT_MEM_MB, or unset it for no memory cap.\n") end)
  val () = prerr_builder(m)
  val () = !g_cap_exit := (if time then 124 else 125)
in set_build_err() end

(* ============================================================
   A patsopt that fails and prints nothing (bats-lang/bats#301): on a full
   disk its own messages fail with ENOSPC, so its stderr is empty, and
   "error: patsopt error:" with no text used to be all that was said.
   What bats says then: the module, the status, and what patsopt wrote to
   stdout (its first 4096 bytes), and, as a fact and not a verdict, the free
   space of the build's file system: "(N MB free in build; if that is near
   0 the disk is full)". No threshold decides that the disk is full: cargo,
   rustc and ld report the failed write's OS error, and apt and dpkg compare
   an estimate of the space needed, none a fixed number of megabytes
   (research in the comment of bats#313). Without df's answer the clause is
   left out.
   patsopt's stdout is a file in build/ (truncated by each run, so it is
   not removed): a pipe would block patsopt once it wrote more than a
   pipe holds, while bats was still reading its stderr. Nothing else of
   the platform says free space (the file package has no statvfs), so
   the free space is df -Pk's Available column, found from the Capacity
   column after it (df runs only on this failure, never on a build that
   succeeds).
   ============================================================ *)

(* The path of the stdout file of the run in slot k (patsopt jobs, bats#563): build/.patsopt_stdout<k> for slot k (0 for the serial build's), NUL-terminated; a job of
   slot k ends before the next job of slot k starts (patsopt_slot, cache.bats), so no two runs share a file *)
fn stdout_path (slot: int)
  : [n:nat | n <= $B.BUILDER_CAP][cap:pos | n <= cap; cap <= $B.BUILDER_CAP][l:agz] @($A.arr(byte, l, cap), int n) = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "build/.patsopt_stdout")
  val () = put_int_v(b, slot)
  val () = put_char_v(b, 0)
  val @(a, k) = $B.into_arr(b)
in @(a, k) end

(* The stdout file for a run, truncated, as a stream for the child: the
   flag says whether it could be made (else patsopt's stdout is /dev/null) *)
fn stdout_config(slot: int): @(bool, $P.stream_config(false)) = let
  val @(a, a_len) = stdout_path(slot)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = file_open_m(bv, a_len, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ r of
  | ~$R.ok(fd) => @(true, $P.inherit_fd(fd))
  | ~$R.err(_) => @(false, $P.dev_null())
end

(* The first 4096 bytes of the open file fd appended to out; whether the
   file is longer (consumes r) *)
fn stdout_fd_read (r: $R.result($F.fd, $F.io_error), out: !$B.builder_v >> $B.builder_v): bool =
  case+ r of
  | ~$R.err(_) => false
  | ~$R.ok(fd) => let
      val size = (case+ $F.fd_size(fd) of
        | ~$R.ok(s) => s | ~$R.err(_) => 0): int
      val buf = $A.alloc<byte>(4096)
      val k = (case+ $F.file_read(fd, buf, 4096) of
        | ~$R.ok(k) => k | ~$R.err(_) => 0): [k:nat | k <= 4096] int k
      val @(fz, bv) = $A.freeze<byte>(buf)
      val () = copy_to_builder_v(bv, 0, k, 4096, out)
      val () = $A.drop<byte>(fz, bv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in size > 4096 end

(* The stdout file of a slot above 0 removed (a job's own file; slot 0 is the serial build's and stays) *)
fn stdout_remove (slot: int): void =
  if slot > 0 then let
    val @(a, a_len) = stdout_path(slot)
    val @(fz, bv) = $A.freeze<byte>(a)
    val () = remove_output_m(bv, a_len, a_len)
    val () = $A.drop<byte>(fz, bv)
  in $A.free<byte>($A.thaw<byte>(fz)) end
  else ()

(* patsopt's stdout of the run (its first 4096 bytes, and whether it wrote
   more), when the stdout file could be made (ok) *)
fn stdout_take (ok: bool, slot: int): @(bool, $B.builder_v) = let
  var ob : $B.builder_v = $B.create()
  val @(a, a_len) = stdout_path(slot)
  val @(fz, bv) = $A.freeze<byte>(a)
  val cut = (if ok then stdout_fd_read(file_open_m(bv, a_len, $F.ReadOnly(), $F.OpenExisting(), 0), ob)
    else false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  (* a slot above 0 is a job's file: gone once read, so build/ is the same for every --jobs (build-jobs same_tree) *)
  val () = stdout_remove(slot)
in @(cut, ob) end

(* Whether e[i] is a space or a tab *)
fn is_blank_byte (c: int): bool = (c = 32) || (c = 9)

(* The position after the blanks from i, at most n *)
fun blanks_end {l:agz}{i,n:nat | i <= n; n <= 4096} .<n - i>.
  (e: !$A.borrow(byte, l, 4096), i: int i, n: int n): [r:nat | i <= r; r <= n] int r =
  if i >= n then i
  else if is_blank_byte(byte2int0($A.read<byte>(e, i))) then blanks_end(e, i + 1, n)
  else i

(* The position of the first blank, newline or n from i *)
fun token_end {l:agz}{i,n:nat | i <= n; n <= 4096} .<n - i>.
  (e: !$A.borrow(byte, l, 4096), i: int i, n: int n): [r:nat | i <= r; r <= n] int r =
  if i >= n then i
  else let val c = byte2int0($A.read<byte>(e, i)) in
    if is_blank_byte(c) || (c = 10) then i else token_end(e, i + 1, n)
  end

(* The position of the first newline from i, or n *)
fun newline_at {l:agz}{i,n:nat | i <= n; n <= 4096} .<n - i>.
  (e: !$A.borrow(byte, l, 4096), i: int i, n: int n): [r:nat | i <= r; r <= n] int r =
  if i >= n then i
  else if byte2int0($A.read<byte>(e, i)) = 10 then i
  else newline_at(e, i + 1, n)

(* The decimal number of e[i, j); -1 when it holds a byte that is no digit,
   or when it has more than 9 digits (it would not fit an int: it is no
   number here, never a smaller one) *)
fun digits_at {l:agz}{i,j:nat | i <= j; j <= 4096} .<j - i>.
  (e: !$A.borrow(byte, l, 4096), i: int i, j: int j, v: int): int =
  if i >= j then v
  else let val c = byte2int0($A.read<byte>(e, i)) in
    if c < 48 then ~1
    else if c > 57 then ~1
    else if v >= 100000000 then ~1
    else digits_at(e, i + 1, j, v * 10 + (c - 48))
  end

(* The end of e[0, n) without the blanks and newlines at its end *)
fun trimmed_end {l:agz}{n:nat | n <= 4096} .<n>.
  (e: !$A.borrow(byte, l, 4096), n: int n): [r:nat | r <= n] int r =
  if n <= 0 then 0
  else let val c = byte2int0($A.read<byte>(e, n - 1)) in
    if is_blank_byte(c) || (c = 10) then trimmed_end(e, n - 1) else n
  end

(* The start of the last line of e[0, n): the position after the last
   newline from i on (s is the start so far) *)
fun last_line_from {l:agz}{i,n:nat | i <= n; n <= 4096}{s:nat | s <= n} .<n - i>.
  (e: !$A.borrow(byte, l, 4096), i: int i, n: int n, s: int s): [r:nat | r <= n] int r =
  if i >= n then s
  else if byte2int0($A.read<byte>(e, i)) = 10 then last_line_from(e, i + 1, n, i + 1)
  else last_line_from(e, i + 1, n, s)

(* The number just before the first token of e[i, n) that is digits and a
   percent sign; the previous token is e[ps, pe). -1 when there is no such
   token, or what comes before it is no number *)
fun number_before_percent {l:agz}{i,n,ps,pe:nat | i <= n; n <= 4096; ps <= pe; pe <= n} .<n - i>.
  (e: !$A.borrow(byte, l, 4096), i: int i, n: int n, ps: int ps, pe: int pe): int = let
  val a = blanks_end(e, i, n)
in
  if a >= n then ~1
  else let
    val b = token_end(e, a, n)
  in
    if b <= a then ~1
    else if b - a >= 2 && byte2int0($A.read<byte>(e, b - 1)) = 37 && digits_at(e, a, b - 1, 0) >= 0 then
      (if pe > ps then digits_at(e, ps, pe, 0) else ~1)
    else number_before_percent(e, b, n, a, b)
  end
end

(* The free space (1024-byte blocks) in df -Pk's output e[0, n): the
   number immediately before the first token of its last line that is
   digits followed by a percent sign (the Capacity column), so that a
   blank in the file system's name, which shifts the columns from the
   left, does not matter (POSIX: Filesystem, 1024-blocks, Used, Available,
   Capacity, Mounted on). -1 when there is no such token *)
fn df_available {l:agz}{n:nat | n <= 4096} (e: !$A.borrow(byte, l, 4096), n: int n): int = let
  val m = trimmed_end(e, n)
  val s = last_line_from(e, 0, m, 0)
in number_before_percent(e, s, m, s, s) end

(* The free space in KiB of build/ (df -Pk build's Available column), or
   -1 when df gave none *)
fn disk_free_kib (): int = let
  val (nul_x | exec) = $P.path_of_string_proved("df")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 : $B.builder_v = $B.create()
  val () = bput_v(b1, "df")
  var b2 : $B.builder_v = $B.create()
  val () = bput_v(b2, "-Pk")
  var b3 : $B.builder_v = $B.create()
  val () = bput_v(b3, "build")
  val out = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1),
    $L.list_vt_cons(mk_arg(b2), $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil()))), out)
  val @(fz_o, bv_o) = $A.freeze<byte>(out)
  (* df's one table that fits: any other outcome gives none (capture area) *)
  val v = (case+ outcome of
    | ~CaptureFits(k) => df_available(bv_o, k)
    | ~CaptureFailed(_, _) => ~1
    | ~CaptureLonger(_, _, _) => ~1
    | ~CaptureReadFailed(_, _) => ~1
    | ~CaptureWaitFailed(_, _, _) => ~1
    | ~CaptureNotRun(_) => ~1): int
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in v end

implement write_settle (path_bv, m, r) =
  (case+ write_settled(path_bv, m, r) of
   | ~Settled() => 0
   | ~Failed() => ~1)

implement write_settled (path_bv, m, r) =
  case+ r of
  | ~Wrote() => Settled()
  | ~NotWritten(e) => let
      var msg : $B.builder_v = $B.create()
      val () = bput_v(msg, "error: cannot write '")
      val () = copy_to_builder_v(path_bv, 0, find_null_bv_from(path_bv, 0, m), m, msg)
      val () = bput_v(msg, "': ")
      val () = put_os_error(e, msg)
      val () = (case+ e of
        | $F.StorageFull() => let
            val free_kib = disk_free_kib()
          in
            if free_kib >= 0 then let
                val () = bput_v(msg, "; ")
                val () = put_int_v(msg, free_kib / 1024)
              in bput_v(msg, " MB free in build") end
            else ()
          end
        | _ => ())
      val () = bput_v(msg, "\n")
      val () = prerr_builder(msg)
      val () = set_build_err()
    in Failed() end
  | ~WriteTooLarge() => let
      var msg : $B.builder_v = $B.create()
      val () = bput_v(msg, "error: the output for '")
      val () = copy_to_builder_v(path_bv, 0, find_null_bv_from(path_bv, 0, m), m, msg)
      val () = bput_v(msg, "' is larger than 524288 bytes, the most bats can write\n")
      val () = prerr_builder(msg)
      val () = set_build_err()
    in Failed() end

(* A patsopt run that failed and printed nothing on stderr: the module,
   the status, the free space of build/ when df said it, and stdout
   (consumes out) *)
fn report_silent {li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (ec: int, in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   out: $B.builder_v, out_cut: bool): void = let
  val free_kib = disk_free_kib()
  var m : $B.builder_v = $B.create()
  val () = bput_v(m, "error: ")
  val () = bput_v(m, "patsopt on ")
  val () = module_put(in_bv, in_len, m)
  val () = bput_v(m, " failed with ")
  val () = (if ec >= 0 then let
      val () = bput_v(m, "status ")
    in put_int_v(m, ec) end
    else bput_v(m, "an unknown status"))
  val () = bput_v(m, " and printed nothing")
  val () = (if free_kib >= 0 then let
      val () = bput_v(m, " (")
      val () = put_int_v(m, free_kib / 1024)
    in bput_v(m, " MB free in build; if that is near 0 the disk is full)") end
    else ())
  val () = (if $B.length(out) > 0 then let
      val () = bput_v(m, "; stdout was: ")
      val () = append_builder(m, out)
      val () = (if out_cut then bput_v(m, " [cut]") else ())
      val () = put_newline_v(m)
    in () end
    else let
      val () = $B.builder_free(out)
      val () = bput_v(m, ".")
    in put_newline_v(m) end)
in prerr_builder(m) end

(* patsopt's exit code ec, reported as Rust reports a failure. Its stderr
   err is consumed, and out (its stdout, with whether it was cut) too.
   A failure that printed nothing is said as such, never as a patsopt
   error with no text *)
fn finish_patsopt {li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (ec: int, in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   err: $B.builder_v, out: $B.builder_v, out_cut: bool): int =
  if ec <> 0 then let
    val silent = ($B.length(err) = 0): bool
  in
    if silent then let
      val () = $B.builder_free(err)
      val () = report_silent(ec, in_bv, in_len, out, out_cut)
      val () = set_build_err()
    in ec end
    else let
      val () = $B.builder_free(out)
      val () = report_patsopt(in_bv, in_len, err)
      val () = set_build_err()
    in ec end
  end
  else let
    val () = $B.builder_free(err)
    val () = $B.builder_free(out)
  in 0 end

(* The caps, read from the environment once: seconds (0: none) and
   megabytes (0: none) *)
#pub fn cap_secs_now (): int

implement cap_secs_now () = let val () = caps_read() in !g_cap_secs end

#pub fn cap_mb_now (): int

implement cap_mb_now () = let val () = caps_read() in !g_cap_mb end

(* A patsopt run (the check memo's --depgen too) the time cap (true) or
   the memory cap ended: said, and the build fails with the cap's status *)
#pub fn cap_stopped {li:agz}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (time: bool, in_bv: !$A.borrow(byte, li, ni), in_len: int im): void

implement cap_stopped (time, in_bv, in_len) = cap_report(time, in_bv, in_len)

(* A patsopt run begun and not yet ended (bats#563, keyword: patsopt jobs): the child, the read end of its
   stderr, whether its stdout file could be made and the slot of that file; or the reason it was not begun, the
   status patsopt_only gives for it (1 after an earlier failure, ~1 when the spawn failed) *)
#pub datavtype patsopt_started =
  | PatsoptStarted of ($P.child, $F.fd, bool, int)
  | PatsoptNotStarted of (int)

(* patsopt begun on the .dats in[0, in_len) (a NUL-terminated path), to write its C to out[0, out_len), its
   stdout going to the file of slot k (stdout_path): nothing is waited for, so another run may begin;
   say prints the verbose line now (the serial run) or leaves it to the caller (patsopt jobs print it
   when the job ends, in order) *)
#pub fn patsopt_start {lph:agz}{lo:agz}{li:agz}{no:pos}{om:nat | om <= no; om <= 524288}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im, slot: int, say: bool): patsopt_started

(* The run ended, as patsopt_only does: 0, or patsopt's failure, reported, its output removed *)
#pub fn patsopt_end {lo:agz}{li:agz}{no:pos}{om:nat | om <= no; om <= 524288}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (st: patsopt_started, in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om): int

(* The run ended and said nothing (a build that had failed already, patsopt jobs): its stderr read to the end,
   the child waited for, its output removed *)
#pub fn patsopt_drop {lo:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  (st: patsopt_started, out_bv: !$A.borrow(byte, lo, no), out_len: int om): void

(* patsopt run on the .dats in[0, in_len) (a NUL-terminated path),
   writing its C to out[0, out_len): 0, or patsopt's failure, reported,
   its output removed. What only cc would reject in the C is not looked
   for here (check_emitted_flaws): run_patsopt, in cache.bats, runs both. *)
#pub fn patsopt_only {lph:agz}{lo:agz}{li:agz}{no:pos}{om:nat | om <= no; om <= 524288}{ni:pos}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im): int

(* rm -f the NUL-terminated path out[0, len - 1), of the first m bytes of an
   array of n *)
#pub fn remove_output_m {lo:agz}{n:pos}{m:nat | m <= n}
  (out_bv: !$A.borrow(byte, lo, n), out_len: int, m: int m): void

implement remove_output_m {lo}{n}{m} (out_bv, out_len, m) = let
  val (nul_x | exec) = $P.path_of_string_proved("rm")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "rm")
  var b2 = $B.create()
  val () = bput_v(b2, "-f")
  var b3 = $B.create()
  val () = copy_to_builder_v(out_bv, 0, out_len - 1, m, b3)
  val _ = run_cmd(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil()))))
  val () = $A.cborrow_drop(fz_x, bv_x)
in $A.barr_free($A.barr_thaw(fz_x)) end

(* After a failure, as Rust's build stops at its first error, nothing
   more runs. A failed run's output (patsopt writes its #error line
   there) is removed, so it is not taken for fresh next time: the Rust
   bats records a module in its build cache only when patsopt succeeds *)
implement patsopt_start(ph, phlen, out_bv, out_len, in_bv, in_len, slot, say) =
  if has_build_err() then PatsoptNotStarted(1) else let
  val () = caps_read()
  val secs = !g_cap_secs
  val mb = !g_cap_mb
  val capped = (secs > 0 || mb > 0): bool
  (* uncapped, patsopt itself is started; capped, sh is, with patsopt as
     its first argument (see the cap's comment above) *)
  var exec_b : $B.builder_v = $B.create()
  val () = (if capped then bput_v(exec_b, "sh") else let
      val () = copy_to_builder_v(ph, 0, phlen, 12288, exec_b)
    in bput_v(exec_b, "/bin/patsopt") end)
  val (nul_exec | exec_a, _) = $P.path_of_builder_proved(exec_b)
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec_a)
  var b2 = $B.create()
  val () = bput_v(b2, "-IATS")
  var b3 = $B.create()
  val () = bput_v(b3, "build")
  var b4 = $B.create()
  val () = bput_v(b4, "-IATS")
  var b5 = $B.create()
  val () = bput_v(b5, "build/src")
  var b6 = $B.create()
  val () = bput_v(b6, "-IATS")
  var b7 = $B.create()
  val () = bput_v(b7, "build/bats_modules")
  var b8 = $B.create()
  val () = bput_v(b8, "-o")
  var b9 = $B.create()
  val out_clen = out_len - 1
  val () = copy_to_builder_v(out_bv, 0, out_clen, out_len, b9)
  var b10 = $B.create()
  val () = bput_v(b10, "-d")
  var b11 = $B.create()
  val in_clen = in_len - 1
  val () = copy_to_builder_v(in_bv, 0, in_clen, in_len, b11)
  val rest = $L.list_vt_cons(mk_arg(b2), $L.list_vt_cons(mk_arg(b3),
    $L.list_vt_cons(mk_arg(b4), $L.list_vt_cons(mk_arg(b5),
    $L.list_vt_cons(mk_arg(b6), $L.list_vt_cons(mk_arg(b7),
    $L.list_vt_cons(mk_arg(b8), $L.list_vt_cons(mk_arg(b9),
    $L.list_vt_cons(mk_arg(b10), $L.list_vt_cons(mk_arg(b11),
    $L.list_vt_nil())))))))))): $L.listv($P.arg_entry)
  val argv = (if capped then let
      (* sh -c <script> sh <MB or 0> <seconds or 0> <patsopt> <its arguments> *)
      var w1 : $B.builder_v = $B.create()
      val () = bput_v(w1, "sh")
      var w2 : $B.builder_v = $B.create()
      val () = bput_v(w2, "-c")
      var w3 : $B.builder_v = $B.create()
      val () = bput_v(w3, "mb=$1; secs=$2; shift 2\n[ \"$mb\" = 0 ] || ulimit -v $((mb * 1024)) 2>/dev/null\n[ \"$secs\" = 0 ] && exec \"$@\"\n\"$@\" &\npid=$!\n( trap 'kill $sp 2>/dev/null; exit 0' TERM; sleep \"$secs\" & sp=$!; wait $sp; kill -s ALRM $pid 2>/dev/null ) >/dev/null 2>&1 &\nwd=$!\nwait $pid\nrc=$?\nkill $wd 2>/dev/null\nwait $wd 2>/dev/null\n[ $rc -eq 142 ] && exit 124\n[ $rc -eq 124 ] && exit 1\nexit $rc\n")
      var w4 : $B.builder_v = $B.create()
      val () = bput_v(w4, "sh")
      var w5 : $B.builder_v = $B.create()
      val () = put_int_v(w5, mb)
      var w6 : $B.builder_v = $B.create()
      val () = put_int_v(w6, secs)
      var w7 : $B.builder_v = $B.create()
      val () = copy_to_builder_v(ph, 0, phlen, 12288, w7)
      val () = bput_v(w7, "/bin/patsopt")
    in $L.list_vt_cons(mk_arg(w1), $L.list_vt_cons(mk_arg(w2),
        $L.list_vt_cons(mk_arg(w3), $L.list_vt_cons(mk_arg(w4),
        $L.list_vt_cons(mk_arg(w5), $L.list_vt_cons(mk_arg(w6),
        $L.list_vt_cons(mk_arg(w7), rest))))))) end
    else let
      var b1 : $B.builder_v = $B.create()
      val () = bput_v(b1, "patsopt")
    in $L.list_vt_cons(mk_arg(b1), rest) end): $L.listv($P.arg_entry)
  var envp_b = $B.create()
  val () = bput_v(envp_b, "PATSHOME=")
  val () = copy_to_builder_v(ph, 0, phlen, 12288, envp_b)
  val envp = $L.list_vt_cons(mk_arg(envp_b), $L.list_vt_nil())
  val _verbose = if is_verbose() then 1 else 0
  val () = (if say && $AR.gt_int_int(_verbose, 0) then let
    val () = print! ("  + patsopt -o ")
    val () = print_borrow(out_bv, 0, out_len, out_len)
    val () = print! (" -d ")
    val () = print_borrow(in_bv, 0, in_len, in_len)
  in print_newline() end else ())
  val @(out_ok, out_cfg) = stdout_config(slot)
  val sr = spawn_child_with(nul_exec | bv_exec, argv, envp,
    $P.dev_null(), out_cfg, $P.pipe_new())
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
in
  case+ sr of
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
      val () = $P.pipe_end_close(sin_p)
      val () = $P.pipe_end_close(sout_p)
      val+ ~$P.pipe_fd(err_fd) = serr_p
    in PatsoptStarted(child, err_fd, out_ok, slot) end
  | ~$R.err(_) => PatsoptNotStarted(~1)
end

implement patsopt_end(st, in_bv, in_len, out_bv, out_len) =
  case+ st of
  | ~PatsoptNotStarted(rc) => rc
  | ~PatsoptStarted(child, err_fd, out_ok, slot) => let
      val () = caps_read()
      val secs = !g_cap_secs
      val mb = !g_cap_mb
      (* Read stderr BEFORE waiting — prevents deadlock if child
         writes more than PIPE_BUF (64KB) to stderr *)
      var eb : $B.builder_v = $B.create()
      val () = drain_fd(err_fd, eb, 0)
      val ecr = $F.file_close(err_fd)
      val () = $R.discard<int><$F.io_error>(ecr)
      val ec = wait_exit_status(child)
      (* the time cap ended it: sh's status 124 (a patsopt that exits 124
         itself is made 1 there); the memory cap: it failed with a signal
         (ec < 0 direct, over 128 through sh) or said its allocator failed *)
      val @(out_cut, ob) = stdout_take(out_ok, slot)
      val time_hit = (secs > 0 && ec = 124): bool
      val signalled = (ec < 0 || ec > 128): bool
      val @(said, eb2) = memory_said(mb > 0 && ec <> 0 && ~time_hit && ~signalled, eb)
      val mem_hit = (mb > 0 && ec <> 0 && ~time_hit && (signalled || said)): bool
      val rc = (if time_hit then let
          val () = $B.builder_free(eb2)
          val () = $B.builder_free(ob)
          val () = cap_report(true, in_bv, in_len)
        in 1 end
        else if mem_hit then let
          val () = $B.builder_free(eb2)
          val () = $B.builder_free(ob)
          val () = cap_report(false, in_bv, in_len)
        in 1 end
        else finish_patsopt(ec, in_bv, in_len, eb2, ob, out_cut)): int
      val () = (if rc <> 0 then remove_output_m(out_bv, out_len, out_len) else ())
    in rc end

implement patsopt_drop(st, out_bv, out_len) =
  case+ st of
  | ~PatsoptNotStarted(_) => ()
  | ~PatsoptStarted(child, err_fd, _, slot) => let
      var eb : $B.builder_v = $B.create()
      val () = drain_fd(err_fd, eb, 0)
      val () = $R.discard<int><$F.io_error>($F.file_close(err_fd))
      val () = wait_outcome_drop($P.child_wait_outcome(child))
      val () = $B.builder_free(eb)
      (* a dropped job never reaches stdout_take: its slot's file (above 0) goes here, so build/ does not depend on --jobs *)
      val () = stdout_remove(slot)
    in remove_output_m(out_bv, out_len, out_len) end

implement patsopt_only(ph, phlen, out_bv, out_len, in_bv, in_len) =
  patsopt_end(patsopt_start(ph, phlen, out_bv, out_len, in_bv, in_len, 0, true), in_bv, in_len, out_bv, out_len)

(* ---- The listing of where each header was found (preprocess keyword, bats#477) ----

   The preprocess of an object reads a one-line file that includes its C, with clang's -H: one line
   on stderr for each header entered, dots for the depth, one space and the path as clang records
   it. The listing the key digests names the ATS2 home and the compiler's resource directory by a
   letter and the rest of the path and every other path as found, so the toolchain moving is not a
   change and a header found at another path is. Each line ends with the sha256 of the header's
   bytes, from the run's table (digest keyword), so a header is hashed once in a run and not once
   in the text of every object that includes it (bats#550). ph is the run's array: [0, 4096) the ATS2 home,
   [4096, 8192) the resource directory of the native compiler and [8192, 12288) of the wasm one,
   each a NUL-terminated absolute path without a trailing slash (a first byte of NUL: none). *)

(* The byte at j of bv[0, m), or ~1 (preprocess keyword) *)
fn byte_at {l:agz}{n:pos}{m:nat | m <= n}{j:int}
  (bv: !$A.borrow(byte, l, n), m: int m, j: int j): int =
  if j < 0 then ~1
  else if j >= m then ~1
  else byte2int0($A.read<byte>(bv, j))

(* The number of dots that start bv[0, m) (preprocess keyword) *)
fn dots_in {l:agz}{n:pos}{m:nat | m <= n}
  (bv: !$A.borrow(byte, l, n), m: int m): [r:nat | r <= m] int r = let
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
    (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [r:nat | p <= r; r <= m] int r =
    if p >= m then p
    else if byte2int0($A.read<byte>(bv, p)) = 46 then loop(bv, m, p + 1)
    else p
in loop(bv, m, 0) end

(* Whether bv[a, a + len) and cv[b, b + len) are the same bytes, len > 0 (preprocess keyword) *)
fn same_run {l:agz}{n:pos}{m:nat | m <= n}{k:agz}{p:pos}{q:nat | q <= p}{a:int}{b:int}{len:int}
  (bv: !$A.borrow(byte, l, n), m: int m, a: int a,
   cv: !$A.borrow(byte, k, p), q: int q, b: int b, len: int len): bool = let
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{k:agz}{p:pos}{q:nat | q <= p}{a:int}{b:int}
    {len:nat}{i:nat | i <= len} .<len - i>.
    (bv: !$A.borrow(byte, l, n), m: int m, a: int a,
     cv: !$A.borrow(byte, k, p), q: int q, b: int b, len: int len, i: int i): bool =
    if i >= len then true
    else let
      val x = byte_at(bv, m, a + i)
    in if x < 0 then false
       else if x <> byte_at(cv, q, b + i) then false
       else loop(bv, m, a, cv, q, b, len, i + 1) end
in if len <= 0 then false else loop(bv, m, a, cv, q, b, len, 0) end

(* The length of the root at [at, at + 4096) of ph, 0 when it has none (preprocess keyword) *)
fn root_len {l:agz}{at:nat | at + 4096 <= 12288}
  (ph: !$A.borrow(byte, l, 12288), at: int at): [r:nat | r <= 4096] int r = let
  fun loop {l:agz}{at:nat | at + 4096 <= 12288}{k:nat | k <= 4096} .<4096 - k>.
    (ph: !$A.borrow(byte, l, 12288), at: int at, k: int k): [r:nat | r <= 4096] int r =
    if k >= 4096 then 0
    else if byte2int0($A.read<byte>(ph, at + k)) = 0 then k
    else loop(ph, at, k + 1)
in loop(ph, at, 0) end

(* The ATS2 home ph[0, phlen) less its trailing slashes, 0 if none (preprocess keyword) *)
fn home_len {l:agz}(ph: !$A.borrow(byte, l, 12288), phlen: int): [r:nat | r <= 4096] int r = let
  fun loop {l:agz}{i:nat | i <= 4096}{e:nat | e <= i} .<4096 - i>.
    (ph: !$A.borrow(byte, l, 12288), phlen: int, i: int i, e: int e): [r:nat | r <= 4096] int r =
    if i >= 4096 then e
    else if i >= phlen then e
    else if byte2int0($A.read<byte>(ph, i)) = 47 then loop(ph, phlen, i + 1, e)
    else loop(ph, phlen, i + 1, i + 1)
in loop(ph, phlen, 0, 0) end

(* Whether line[ps, m) begins with the root at [at, ...) of ph and a slash (preprocess keyword) *)
fn under_root {l:agz}{n:pos}{m:nat | m <= n}{k:agz}{ps:int}{at:int}{rl:int}
  (line: !$A.borrow(byte, l, n), m: int m, ps: int ps,
   ph: !$A.borrow(byte, k, 12288), at: int at, rl: int rl): bool =
  if rl <= 0 then false
  else if m - ps <= rl then false
  else if byte_at(line, m, ps + rl) <> 47 then false
  else same_run(line, m, ps, ph, 12288, at, rl)

(* The sha256 of the header at line[ps, m) from the run's table (digest keyword), 64 hex digits
   and a line feed, appended to ob: false when the header cannot be read *)
fn header_digest {l:agz}{n:pos}{m:nat | m <= n}
  (line: !$A.borrow(byte, l, n), m: int m, ps: pos_t, ob: !$B.builder_v >> $B.builder_v): bool = let
  var pb : $B.builder_v = $B.create()
  val () = copy_to_builder_v(line, ps, m, m, pb)
  val () = put_char_v(pb, 0)
  val @(pa, pl) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val ok = kept_hash(bv_p, pl, ob)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in ok end

(* The failure (0 none) is st[0]: 1 a line of dots, 2 a dotted line with a space and no path, 3 a
   first header line that is not the C, 4 a line over 512 KiB, 5 the listing could not be written, 6 a
   header that could not be read;
   st[1] is 1 once a header line was seen (preprocess keyword) *)

(* One line of clang's stderr, line[0, m): a header line is a line of listp (preprocess keyword) *)
fn handle_line {l:agz}{n:pos}{m:nat | m <= n}{k:agz}{c:agz}{nc:pos}{cm:nat | cm <= nc}
  {q:agz}{nq:pos}{qm:nat | qm <= nq; qm <= 524288}{s:agz}
  (line: !$A.borrow(byte, l, n), m: int m,
   ph: !$A.borrow(byte, k, 12288), phlen: int, which: int,
   cpath: !$A.borrow(byte, c, nc), cplen: int cm,
   listp: !$A.borrow(byte, q, nq), listlen: int qm,
   st: !$A.arr(byte, s, 4)): void =
  if byte2int0($A.get<byte>(st, 0)) <> 0 then ()
  else if byte_at(line, m, 0) <> 46 then ()
  else let
    val d = dots_in(line, m)
  in
    if d >= m then poke_arr(st, 0, 4, 1)
    else if byte_at(line, m, d) <> 32 then ()
    else if d + 1 >= m then poke_arr(st, 0, 4, 2)
    else let
      val ps = d + 1
      val first = (byte2int0($A.get<byte>(st, 1)) = 0): bool
      val () = (if first then
        (if d = 1 && m - ps = cplen && same_run(line, m, ps, cpath, cplen, 0, cplen)
         then poke_arr(st, 1, 4, 1) else poke_arr(st, 0, 4, 3))
        else ())
    in
      if byte2int0($A.get<byte>(st, 0)) <> 0 then ()
      else let
        val ra = (if phlen > 4096 then 0 else home_len(ph, phlen)): [r:nat] int r
        val a_hit = (ra > 0 && under_root(line, m, ps, ph, 0, ra)): bool
        val rc = (if phlen > 4096 then 0 else if which = 0 then root_len(ph, 4096)
          else root_len(ph, 8192)): [r:nat] int r
        val c_hit = (rc > 0 && (if which = 0 then under_root(line, m, ps, ph, 4096, rc)
          else under_root(line, m, ps, ph, 8192, rc))): bool
        var ob : $B.builder_v = $B.create()
        val () = copy_to_builder_v(line, 0, d, m, ob)
        val () = put_char_v(ob, 32)
        val () = (if a_hit && (~c_hit || ra >= rc) then let
            val () = put_char_v(ob, 65)
            val () = put_char_v(ob, 32)
          in copy_to_builder_v(line, ps + ra + 1, m, m, ob) end
          else if c_hit then let
            val () = put_char_v(ob, 67)
            val () = put_char_v(ob, 32)
          in copy_to_builder_v(line, ps + rc + 1, m, m, ob) end
          else let
            val () = put_char_v(ob, 45)
            val () = put_char_v(ob, 32)
          in copy_to_builder_v(line, ps, m, m, ob) end)
        (* the digest of the header as found: the key holds it, in place of the text of the
           header (preprocess keyword) *)
        val () = put_char_v(ob, 32)
        val digested = header_digest(line, m, ps, ob)
        val obv = ob
      in
        if digested then
          (case+ write_settled(listp, listlen, append_file_from_builder_m(listp, listlen, obv)) of
           | ~Settled() => ()
           | ~Failed() => poke_arr(st, 0, 4, 5))
        else let
          val () = $B.builder_free(obv)
        in poke_arr(st, 0, 4, 6) end
      end
    end
  end

(* The bytes of the chunk[i, m) of stderr: a line is held in lb until its newline, at most
   512 KiB (preprocess keyword) *)
fun feed {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m}{k:agz}{c:agz}{nc:pos}{cm:nat | cm <= nc}
  {q:agz}{nq:pos}{qm:nat | qm <= nq; qm <= 524288}{s:agz} .<m - i>.
  (chunk: !$A.borrow(byte, l, n), m: int m, i: int i,
   ph: !$A.borrow(byte, k, 12288), phlen: int, which: int,
   cpath: !$A.borrow(byte, c, nc), cplen: int cm,
   listp: !$A.borrow(byte, q, nq), listlen: int qm,
   st: !$A.arr(byte, s, 4), lb: $B.builder_v): $B.builder_v =
  if i >= m then lb
  else let
    val b = byte2int0($A.read<byte>(chunk, i))
  in
    if b = 10 then let
      val @(la, ll) = $B.into_arr(lb)
      val @(fz_l, bv_l) = $A.freeze<byte>(la)
      val () = handle_line(bv_l, ll, ph, phlen, which, cpath, cplen, listp, listlen, st)
      val () = $A.drop<byte>(fz_l, bv_l)
      val () = $A.free<byte>($A.thaw<byte>(fz_l))
    in feed(chunk, m, i + 1, ph, phlen, which, cpath, cplen, listp, listlen, st, $B.create()) end
    else let
      var lb2 : $B.builder_v = lb
      val () = (if $B.length(lb2) >= 524288 then poke_arr(st, 0, 4, 4) else put_char_v(lb2, b))
      val lb3 = lb2
    in feed(chunk, m, i + 1, ph, phlen, which, cpath, cplen, listp, listlen, st, lb3) end
  end

(* All of clang's stderr, 64 KiB at a time, up to 1 GiB (16384 reads); the last line needs no
   newline (preprocess keyword) *)
fun read_listing {f:nat}{k:agz}{c:agz}{nc:pos}{cm:nat | cm <= nc}
  {q:agz}{nq:pos}{qm:nat | qm <= nq; qm <= 524288}{s:agz} .<f>.
  (fd: !$F.fd, f: int f,
   ph: !$A.borrow(byte, k, 12288), phlen: int, which: int,
   cpath: !$A.borrow(byte, c, nc), cplen: int cm,
   listp: !$A.borrow(byte, q, nq), listlen: int qm,
   st: !$A.arr(byte, s, 4), lb: $B.builder_v): $B.builder_v =
  if f <= 0 then lb
  else let
    val chunk = $A.alloc<byte>(65536)
    val rr = $F.file_read(fd, chunk, 65536)
    val n = (case+ rr of | ~$R.ok(n) => n | ~$R.err(_) => 0): [k:nat | k <= 65536] int k
    val @(fz_c, bv_c) = $A.freeze<byte>(chunk)
    val lb2 = (if n <= 0 then lb
      else feed(bv_c, n, 0, ph, phlen, which, cpath, cplen, listp, listlen, st, lb)): $B.builder_v
    val () = $A.drop<byte>(fz_c, bv_c)
    val () = $A.free<byte>($A.thaw<byte>(fz_c))
  in if n <= 0 then lb2
     else read_listing(fd, f - 1, ph, phlen, which, cpath, cplen, listp, listlen, st, lb2) end

(* Says why the listing of the object whose C is in_bv[0, in_len) is unusable (preprocess
   keyword) *)
fn say_unusable {l:agz}{n:pos}{m:nat | m <= n}{sn:nat}
  (in_bv: !$A.borrow(byte, l, n), in_len: int m, what: string sn): void = let
  val () = prerr! ("bats: ")
  val () = prerr_seg(in_bv, 0, in_len - 1, in_len)
  val () = prerr! (": clang's header listing could not be used (")
  val () = prerr! (what)
  val () = prerr! ("): the object is made again\n")
in end

(* Runs the preprocess of the object out (argv), reads clang's stderr as the listing of where each
   header was found, each with the sha256 of the header, in <out>.i; 0 when it is there. Any failure removes <out>.i
   and says why (R7). which is 0 for a native object, 1 for a wasm one. (preprocess keyword) *)
fn run_preprocess {le:agz}{ne:pos}{cs:$A.cells}{k:nat | k < ne}
  {lph:agz}{lo:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  {li:agz}{ni:pos}{im:nat | 2 <= im; im <= ni; im <= 524288}
  (nul: $P.NUL_AT(cs, ne, k) | exec_bv: !$A.cborrow(le, ne, cs), argv: $L.listv($P.arg_entry),
   ph: !$A.borrow(byte, lph, 12288), phlen: int, which: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im): int = let
  val @(la, ll) = $B.into_arr(pre_file_path(out_bv, out_len))
  val @(fz_l, bv_l) = $A.freeze<byte>(la)
  val made = (case+ write_settled(bv_l, ll, write_file_from_builder_m(bv_l, ll, $B.create())) of
    | ~Settled() => true
    | ~Failed() => false): bool
  val sr = spawn_child(nul | exec_bv, argv, $P.dev_null(), $P.dev_null(), $P.pipe_new())
  val rc = (case+ sr of
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
        val () = $P.pipe_end_close(sin_p)
        val () = $P.pipe_end_close(sout_p)
        val+ ~$P.pipe_fd(err_fd) = serr_p
        val st = $A.alloc<byte>(4)
        val () = poke_arr(st, 0, 4, 0)
        val () = poke_arr(st, 1, 4, 0)
        val lb = read_listing(err_fd, 16384, ph, phlen, which, in_bv, in_len - 1, bv_l, ll, st,
          $B.create())
        val @(ta, tl) = $B.into_arr(lb)
        val @(fz_t, bv_t) = $A.freeze<byte>(ta)
        val () = handle_line(bv_t, tl, ph, phlen, which, in_bv, in_len - 1, bv_l, ll, st)
        val () = $A.drop<byte>(fz_t, bv_t)
        val () = $A.free<byte>($A.thaw<byte>(fz_t))
        val ecr = $F.file_close(err_fd)
        val () = $R.discard<int><$F.io_error>(ecr)
        val ec = wait_exit_status(child)
        val bad = byte2int0($A.get<byte>(st, 0))
        val seen = byte2int0($A.get<byte>(st, 1))
        val () = $A.free<byte>(st)
        val () = (if ec <> 0 then say_unusable(in_bv, in_len, "clang failed")
          else if bad = 1 then say_unusable(in_bv, in_len, "a line of dots")
          else if bad = 2 then say_unusable(in_bv, in_len, "dots and a space with no path")
          else if bad = 3 then say_unusable(in_bv, in_len, "the first header line is not the C")
          else if bad = 4 then say_unusable(in_bv, in_len, "a line over 512 KiB")
          else if bad = 5 then say_unusable(in_bv, in_len, "the listing could not be written")
          else if bad = 6 then say_unusable(in_bv, in_len, "a header could not be read")
          else if seen = 0 then say_unusable(in_bv, in_len, "no header line")
          else ())
      in if ec <> 0 then ec
         else if bad <> 0 then 1
         else if seen = 0 then 1
         else 0 end
    | ~$R.err(_) => ~1): int
  val () = $A.drop<byte>(fz_l, bv_l)
  val () = $A.free<byte>($A.thaw<byte>(fz_l))
  val () = (if rc <> 0 then pre_remove(out_bv, out_len) else ())
in (if ~made then 1 else rc) end

(* <C>.pre.c, the file the preprocess reads: one line that includes the C by its name, in the C's
   directory (R1). 0 when it was written. (preprocess keyword) *)
fn write_wrapper {l:agz}{n:pos}{m:nat | 2 <= m; m <= n; m <= 524288}
  {w:agz}{nw:pos}{wm:nat | wm <= nw; wm <= 524288}
  (in_bv: !$A.borrow(byte, l, n), in_len: int m, wp: !$A.borrow(byte, w, nw), wl: int wm): bool = let
  fun last_slash {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m}{r:nat | r <= m} .<i>.
    (bv: !$A.borrow(byte, l, n), m: int m, i: int i, r: int r): [q:nat | q <= m] int q =
    if i <= 0 then r
    else if byte2int0($A.read<byte>(bv, i - 1)) = 47 then i
    else last_slash(bv, m, i - 1, r)
  val base = last_slash(in_bv, in_len - 1, in_len - 1, 0)
  var cb : $B.builder_v = $B.create()
  val () = bput_v(cb, "#include \"")
  val () = copy_to_builder_v(in_bv, base, in_len - 1, in_len - 1, cb)
  val () = bput_v(cb, "\"\n")
  val cbv = cb
in
  case+ write_settled(wp, wl, write_file_from_builder_m(wp, wl, cbv)) of
  | ~Settled() => true
  | ~Failed() => false
end


(* The preprocess says where each header was found (-H, preprocess keyword); its text goes to
   /dev/null, since the key holds the listing and the headers' digests and not the text (bats#550) *)
fn pre_flags (pre: bool): $L.listv($P.arg_entry) =
  if pre then let
    var bp = $B.create()
    val () = bput_v(bp, "-P")
    var br = $B.create()
    val () = bput_v(br, "-frewrite-includes")
    var bh = $B.create()
    val () = bput_v(bh, "-H")
  in $L.list_vt_cons(mk_arg(bp), $L.list_vt_cons(mk_arg(br),
       $L.list_vt_cons(mk_arg(bh), $L.list_vt_nil()))) end
  else $L.list_vt_nil()

(* The argument after -o: /dev/null for the preprocess, whose text the key does not hold, else
   the object's path without its NUL (preprocess keyword, bats#550) *)
fn output_arg {lo:agz}{no:pos}{om:nat | om <= no}
  (out_bv: !$A.borrow(byte, lo, no), out_len: int om, pre: bool): $B.builder_v =
  if pre then let
    var b = $B.create()
    val () = bput_v(b, "/dev/null")
  in b end
  else let
    var b = $B.create()
    val () = copy_to_builder_v(out_bv, 0, out_len - 1, out_len, b)
  in b end

fn native_cc_argv {lph:agz}{lo:agz}{li:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  {ni:pos}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   rel: profile, pre: bool): $L.listv($P.arg_entry) = let
  var b1 = $B.create()
  val () = bput_v(b1, "clang")
  var b2 = $B.create()
  val () = bput_v(b2, (if pre then "-E" else "-c"))
  var b3 = $B.create()
  val () = bput_v(b3, "-o")
  val b4 = output_arg(out_bv, out_len, pre)
  var b5 = $B.create()
  val cc_in_clen = in_len - 1
  val () = copy_to_builder_v(in_bv, 0, cc_in_clen, in_len, b5)
  val opt_args: $L.listv($P.arg_entry) = (if is_release(rel) then let
      var bo = $B.create()
      val () = bput_v(bo, "-O2")
      (* lto: the release object is ThinLTO bitcode, and the link below optimizes across modules *)
      var lto_flag = $B.create()
      val () = bput_v(lto_flag, "-flto=thin")
    in $L.list_vt_cons(mk_arg(bo), $L.list_vt_cons(mk_arg(lto_flag), $L.list_vt_nil())) end
    else let
      var bg = $B.create()
      val () = bput_v(bg, "-g")
      var bo0 = $B.create()
      val () = bput_v(bo0, "-O0")
    in $L.list_vt_cons(mk_arg(bg),
         $L.list_vt_cons(mk_arg(bo0), $L.list_vt_nil())) end): $L.listv($P.arg_entry)
  var b6 = $B.create()
  val () = bput_v(b6, "-I")
  val () = copy_to_builder_v(ph, 0, phlen, 12288, b6)
  var b7 = $B.create()
  val () = bput_v(b7, "-I")
  val () = copy_to_builder_v(ph, 0, phlen, 12288, b7)
  val () = bput_v(b7, "/ccomp/runtime")
  (* argv: clang -c -o <out> <in> [opt_flags] -I<ph>; the preprocess: -E -P -frewrite-includes *)
  val tail = $L.list_vt_cons(mk_arg(b6), $L.list_vt_cons(mk_arg(b7), $L.list_vt_nil()))
  fun append_vt {m:nat} .<m>.
    (xs: $L.list_vt($P.arg_entry, m),
     ys: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
    case+ xs of
    | ~$L.list_vt_nil() => ys
    | ~$L.list_vt_cons(x, tl) => $L.list_vt_cons(x, append_vt(tl, ys))
in $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_cons(mk_arg(b4),
    $L.list_vt_cons(mk_arg(b5), append_vt(pre_flags(pre), append_vt(opt_args, tail))))))) end

#pub fn wasm_cc_argv {li:agz}{lo:agz}{ni:pos}{no:pos}{im:nat | im <= ni}{om:nat | om <= no}
  (in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om, pre: bool): $L.listv($P.arg_entry)

fun append_args {m:nat} .<m>.
  (xs: $L.list_vt($P.arg_entry, m), ys: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  case+ xs of
  | ~$L.list_vt_nil() => ys
  | ~$L.list_vt_cons(x, tl) => $L.list_vt_cons(x, append_args(tl, ys))

(* clang and the flags of a wasm compile, before -c or -E; the resource directory is asked with
   them (preprocess keyword) *)
fn wasm_flag_args (): $L.listv($P.arg_entry) = let
  var wc1 = $B.create() val () = bput_v(wc1, "clang")
  var wc2 = $B.create() val () = bput_v(wc2, "--target=wasm32")
  var wc3 = $B.create() val () = bput_v(wc3, "-O2")
  var wc4 = $B.create() val () = bput_v(wc4, "-nostdlib")
  var wc5 = $B.create() val () = bput_v(wc5, "-ffreestanding")
  var wc6 = $B.create() val () = bput_v(wc6, "-fvisibility=default")
  var wc7 = $B.create() val () = bput_v(wc7, "-D_ATS_CCOMP_HEADER_NONE_")
  var wc8 = $B.create() val () = bput_v(wc8, "-D_ATS_CCOMP_EXCEPTION_NONE_")
  var wc9 = $B.create() val () = bput_v(wc9, "-D_ATS_CCOMP_PRELUDE_NONE_")
  var wc10 = $B.create() val () = bput_v(wc10, "-D_ATS_CCOMP_RUNTIME_NONE_")
  var wc11 = $B.create() val () = bput_v(wc11, "-include")
  var wc12 = $B.create() val () = bput_v(wc12, "build/_bats_wasm_runtime.h")
  var wc13 = $B.create() val () = bput_v(wc13, "-I")
  var wc14 = $B.create() val () = bput_v(wc14, "build/_bats_wasm_stubs")
  var wc15 = $B.create() val () = bput_v(wc15, "-Wno-implicit-function-declaration")
  var wc16 = $B.create() val () = bput_v(wc16, "-Wno-int-conversion")
  in $L.list_vt_cons(mk_arg(wc1), $L.list_vt_cons(mk_arg(wc2),
    $L.list_vt_cons(mk_arg(wc3), $L.list_vt_cons(mk_arg(wc4),
    $L.list_vt_cons(mk_arg(wc5), $L.list_vt_cons(mk_arg(wc6),
    $L.list_vt_cons(mk_arg(wc7), $L.list_vt_cons(mk_arg(wc8),
    $L.list_vt_cons(mk_arg(wc9), $L.list_vt_cons(mk_arg(wc10),
    $L.list_vt_cons(mk_arg(wc11), $L.list_vt_cons(mk_arg(wc12),
    $L.list_vt_cons(mk_arg(wc13), $L.list_vt_cons(mk_arg(wc14),
    $L.list_vt_cons(mk_arg(wc15), $L.list_vt_cons(mk_arg(wc16),
    $L.list_vt_nil())))))))))))))))) end

implement wasm_cc_argv(in_bv, in_len, out_bv, out_len, pre) = let
  var wc17 = $B.create() val () = bput_v(wc17, (if pre then "-E" else "-c"))
  var wc18 = $B.create() val () = bput_v(wc18, "-o")
  val wc19 = output_arg(out_bv, out_len, pre)
  var wc20 = $B.create()
  val ic = in_len - 1
  val () = copy_to_builder_v(in_bv, 0, ic, in_len, wc20)
  (* argv: clang --target=wasm32 ... -c -o <out> <in>; the preprocess: -E, then pre_flags *)
  in append_args(wasm_flag_args(), $L.list_vt_cons(mk_arg(wc17), $L.list_vt_cons(mk_arg(wc18),
    $L.list_vt_cons(mk_arg(wc19), $L.list_vt_cons(mk_arg(wc20),
    pre_flags(pre)))))) end

(* The resource directory of the compiler a kind of object is made with (R4): the answer of
   `clang <that kind's flags> -print-resource-dir`, one absolute line, trailing slashes stripped, in
   ph at 4096 (native) or 8192 (wasm). 0 when it was kept, else why not: 1 clang failed, 2 an
   answer longer than 4096 bytes, 3 an answer cut short, 4 clang did not run, 5 an empty answer,
   6 more than one line, 7 a relative path, 8 the path /, 9 a path of 4096 bytes or more
   (preprocess keyword) *)
fn take_root {lo:agz}{l:agz}{k:nat | k <= 4096}{at:int}
  (out: !$A.arr(byte, lo, 4096), len: int k, ph: !$A.arr(byte, l, 12288), at: int at): int =
  if len <= 1 then 5
  else if byte2int0($A.get<byte>(out, len - 1)) <> 10 then 3
  else let
    fun one_line {lo:agz}{n:nat | n <= 4096}{i:nat | i <= n} .<n - i>.
      (out: !$A.arr(byte, lo, 4096), n: int n, i: int i): bool =
      if i >= n then true
      else if byte2int0($A.get<byte>(out, i)) = 10 then false
      else if byte2int0($A.get<byte>(out, i)) = 0 then false
      else one_line(out, n, i + 1)
    fun trim {lo:agz}{r:nat | r <= 4096} .<r>.
      (out: !$A.arr(byte, lo, 4096), r: int r): [q:nat | q <= r] int q =
      if r <= 0 then 0
      else if byte2int0($A.get<byte>(out, r - 1)) = 47 then trim(out, r - 1)
      else r
    fun copy {lo:agz}{l:agz}{r:nat | r <= 4096}{j:nat | j <= r}{at:int} .<r - j>.
      (out: !$A.arr(byte, lo, 4096), ph: !$A.arr(byte, l, 12288), at: int at, r: int r,
       j: int j): void =
      if j >= r then ()
      else let
        val () = poke_arr(ph, at + j, 12288, byte2int0($A.get<byte>(out, j)))
      in copy(out, ph, at, r, j + 1) end
  in
    if ~one_line(out, len - 1, 0) then 6
    else if byte2int0($A.get<byte>(out, 0)) <> 47 then 7
    else let
      val r = trim(out, len - 1)
    in
      if r <= 0 then 8
      else if r >= 4096 then 9
      else let
        val () = copy(out, ph, at, r, 0)
        val () = poke_arr(ph, at + r, 12288, 0)
      in 0 end
    end
  end

fn judge_root {lo:agz}{l:agz}
  (oc: capture_outcome, out: !$A.arr(byte, lo, 4096), ph: !$A.arr(byte, l, 12288),
   which: int): int =
  case+ oc of
  | ~CaptureFits(n) =>
    (if which = 0 then take_root(out, n, ph, 4096) else take_root(out, n, ph, 8192))
  | ~CaptureFailed(_, _) => 1
  | ~CaptureLonger(_, _, _) => 2
  | ~CaptureReadFailed(_, _) => 3
  | ~CaptureWaitFailed(_, _, _) => 3
  | ~CaptureNotRun(_) => 4

fn ask_one {l:agz}(ph: !$A.arr(byte, l, 12288), which: int): void = let
  val flags = (if which = 0 then let
      var b1 = $B.create()
      val () = bput_v(b1, "clang")
    in $L.list_vt_cons(mk_arg(b1), $L.list_vt_nil()) end
    else wasm_flag_args()): $L.listv($P.arg_entry)
  var bq = $B.create()
  val () = bput_v(bq, "-print-resource-dir")
  val argv = append_args(flags, $L.list_vt_cons(mk_arg(bq), $L.list_vt_nil()))
  val (nul_exec | exec) = $P.path_of_string_proved("clang")
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  val out = $A.alloc<byte>(4096)
  val oc = run_cmd_capture_outcome(nul_exec | bv_exec, argv, out)
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
  val why = judge_root(oc, out, ph, which)
  val () = $A.free<byte>(out)
  val () = (if why = 0 then () else let
      val () = prerr! ("bats: clang's resource directory for ")
      val () = (if which = 0 then prerr! ("native") else prerr! ("wasm"))
      val () = prerr! (" objects could not be asked (")
      val () = (if why = 1 then prerr! ("clang failed")
        else if why = 2 then prerr! ("an answer over 4096 bytes")
        else if why = 3 then prerr! ("an answer cut short")
        else if why = 4 then prerr! ("clang did not run")
        else if why = 5 then prerr! ("an empty answer")
        else if why = 6 then prerr! ("more than one line")
        else if why = 7 then prerr! ("a relative path")
        else if why = 8 then prerr! ("the path /")
        else prerr! ("a path of 4096 bytes or more"))
    in prerr! ("): those objects are made again\n") end)
in end

(* Asks both compilers' resource directories, once per run (R5), into ph; a root that cannot be
   asked stays empty, and every object of its kind is then made again (preprocess keyword) *)
#pub fn ask_roots {l:agz}(ph: !$A.arr(byte, l, 12288), phlen: int): void

implement ask_roots(ph, phlen) =
  if phlen <= 0 then ()
  else if phlen > 4096 then ()
  else let
    val () = poke_arr(ph, 4096, 12288, 0)
    val () = poke_arr(ph, 8192, 12288, 0)
    val () = ask_one(ph, 0)
    val () = ask_one(ph, 1)
  in end

#pub fn preprocess_wasm {lph:agz}{li:agz}{lo:agz}{ni:pos}{no:pos}{im:nat | im <= ni; im <= 524288}
  {om:nat | om <= no; om <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om): int

implement preprocess_wasm(ph, phlen, in_bv, in_len, out_bv, out_len) = let
  val () = pre_remove(out_bv, out_len)
in
  if in_len < 2 then 1
  else let
    val @(wa, wl) = $B.into_arr(suffixed_path(in_bv, in_len, ".pre.c"))
    val @(fz_w, bv_w) = $A.freeze<byte>(wa)
    val wrote = write_wrapper(in_bv, in_len, bv_w, wl)
    val root_ok = (phlen <= 4096 && root_len(ph, 8192) > 0): bool
    val () = (if root_ok then ()
      else say_unusable(in_bv, in_len, "the compiler's resource directory is not known"))
    val rc = (if ~wrote then ~1 else if ~root_ok then 1 else let
        val (nul_exec | exec) = $P.path_of_string_proved("clang")
        val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
        val argv = wasm_cc_argv(bv_w, wl, out_bv, out_len, true)
        val r = run_preprocess(nul_exec | bv_exec, argv, ph, phlen, 1, out_bv, out_len,
          in_bv, in_len)
        val () = $A.cborrow_drop(fz_exec, bv_exec)
        val () = $A.barr_free($A.barr_thaw(fz_exec))
      in r end): int
    val () = remove_output_m(bv_w, wl, wl)
    val () = $A.drop<byte>(fz_w, bv_w)
    val () = $A.free<byte>($A.thaw<byte>(fz_w))
  in rc end
end

(* build-jobs: the compile is queued (cc_pool_drain ends the queue), so 0 means started, not made; ~1 when it could not be started *)
#pub fn run_cc {lph:agz}{lo:agz}{li:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  {ni:pos}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   rel: profile): int

(* build-jobs: run_cc, with the note (note_bv[0, note_len)) printed after the compiler's messages if the compile fails *)
#pub fn run_cc_noted {lph:agz}{lo:agz}{li:agz}{ln:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  {ni:pos}{im:nat | im <= ni; im <= 524288}{nn:pos}{nm:nat | nm <= nn; nm <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   rel: profile,
   note_bv: !$A.borrow(byte, ln, nn), note_len: int nm): int

(* build-jobs: the wasm compile of in_bv to out_bv, queued like run_cc's; its key is written when it ends well *)
#pub fn run_wasm_cc {li:agz}{lo:agz}{ni:pos}{no:pos}{im:nat | im <= ni; im <= 524288}{om:nat | om <= no; om <= 524288}
  (in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om): int

(* The listing of the headers of an object's C, each with its digest, in <out>.i, digested in its key (preprocess keyword) *)
#pub fn preprocess_native {lph:agz}{lo:agz}{li:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  {ni:pos}{im:nat | im <= ni; im <= 524288}
  (ph: !$A.borrow(byte, lph, 12288), phlen: int,
   out_bv: !$A.borrow(byte, lo, no), out_len: int om,
   in_bv: !$A.borrow(byte, li, ni), in_len: int im,
   rel: profile): int

implement preprocess_native(ph, phlen, out_bv, out_len, in_bv, in_len, rel) = let
  val () = pre_remove(out_bv, out_len)
in
  if in_len < 2 then 1
  else let
    val @(wa, wl) = $B.into_arr(suffixed_path(in_bv, in_len, ".pre.c"))
    val @(fz_w, bv_w) = $A.freeze<byte>(wa)
    val wrote = write_wrapper(in_bv, in_len, bv_w, wl)
    val root_ok = (phlen <= 4096 && root_len(ph, 4096) > 0): bool
    val () = (if root_ok then ()
      else say_unusable(in_bv, in_len, "the compiler's resource directory is not known"))
    val rc = (if ~wrote then ~1 else if ~root_ok then 1 else let
        val (nul_exec | exec) = $P.path_of_string_proved("clang")
        val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
        val argv = native_cc_argv(ph, phlen, out_bv, out_len, bv_w, wl, rel, true)
        val r = run_preprocess(nul_exec | bv_exec, argv, ph, phlen, 0, out_bv, out_len,
          in_bv, in_len)
        val () = $A.cborrow_drop(fz_exec, bv_exec)
        val () = $A.barr_free($A.barr_thaw(fz_exec))
      in r end): int
    val () = remove_output_m(bv_w, wl, wl)
    val () = $A.drop<byte>(fz_w, bv_w)
    val () = $A.free<byte>($A.thaw<byte>(fz_w))
  in rc end
end

(* ============================================================
   Parallel compiles (keyword: build-jobs; .claude/rules/build-jobs.md)
   ============================================================ *)

(* BATS_SLOTS: 0 when it is not set or empty, -1 when it is not a number
   from 1 up, else the number, at most 64 *)
fn slots_wanted (): [r:int | ~1 <= r; r <= 64] int r = let
  var b : $B.builder_v = $B.create()
  val set = env_value("BATS_SLOTS", b)
  val @(a, k) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  fun digits {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{a:nat | a <= 649} .<k - i>.
    (bv: !$A.borrow(byte, l, n), i: int i, k: int k, acc: int a): [r:int | ~1 <= r; r <= 649] int r =
    if i >= k then acc
    else let
      val c = $AR.low_byte(byte2int0($A.read<byte>(bv, i)))
    in
      if c < 48 then ~1
      else if c > 57 then ~1
      else digits(bv, i + 1, k, (if acc > 64 then 65 else acc * 10 + (c - 48)): [x:nat | x <= 649] int x)
    end
  val n = (if set then digits(bv, 0, k, 0) else 0): [r:int | ~1 <= r; r <= 649] int r
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if ~set then 0
  else if n < 1 then ~1
  else if n > 64 then 64
  else n
end

(* build-jobs: v as an index, at most 256 *)
fun jobs_clamp {i:nat | i <= 256} .<256 - i>. (i: int i, v: int): [r:nat | r <= 256] int r =
  if i >= 256 then 256
  else if i >= v then i
  else jobs_clamp(i + 1, v)

(* build-jobs: v as an index from 1 to 256 *)
fn jobs_pos (v: int): [r:pos | r <= 256] int r = let
  val c = jobs_clamp(0, v)
in if c >= 1 then c else 1 end

(* build-jobs: buf[p, len) read as a decimal number, ~1 when a byte is not a digit; more than 100000 stays 100000 *)
fun jobs_digits {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, len: int, acc: int): int =
  if p >= len then acc
  else if p >= 4096 then acc
  else let
    val c = byte2int0($A.get<byte>(buf, p))
  in
    if c < 48 then ~1
    else if c > 57 then ~1
    else jobs_digits(buf, p + 1, len, (if acc > 100000 then 100000 else acc * 10 + (c - 48)))
  end

(* build-jobs: whether buf[0, len) is the word cores *)
fn jobs_is_cores {l:agz} (buf: !$A.arr(byte, l, 4096), len: int): bool =
  len = 5 && peek_arr(buf, 0, 4096) = 99 && peek_arr(buf, 1, 4096) = 111
  && peek_arr(buf, 2, 4096) = 114 && peek_arr(buf, 3, 4096) = 101 && peek_arr(buf, 4, 4096) = 115

(* build-jobs: the value of --jobs: ~1 when it is refused, 0 for the word cores, else the number, at most 256 *)
fn jobs_parse {l:agz} (buf: !$A.arr(byte, l, 4096), len: int): [r:int | ~1 <= r; r <= 256] int r =
  if jobs_is_cores(buf, len) then 0
  else if len < 1 then ~1
  else let
    val v = jobs_digits(buf, 0, len, 0)
  in if v < 1 then ~1 else jobs_clamp(0, v) end

(* build-jobs: what --jobs asked (0: cores) and the cores counted (0: not asked yet) *)
val g_jobs_asked = ref<int>(0)
val g_jobs_cores = ref<int>(0)

(* build-jobs: takes the value of --jobs; false (nothing taken) when it is not a number from 1 or the word cores *)
#pub fn jobs_option {l:agz} (buf: !$A.arr(byte, l, 4096), len: int): bool

implement jobs_option (buf, len) = let
  val r = jobs_parse(buf, len)
in
  if r < 0 then false
  else let val () = !g_jobs_asked := r in true end
end

(* build-jobs: the online processors, asked of getconf once per run; 1 (said once) when it gives no number from 1 up *)
fn jobs_cores_ask (): int = let
  val (nul_exec | exec) = $P.path_of_string_proved("getconf")
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  var b1 : $B.builder_v = $B.create()
  val () = bput_v(b1, "getconf")
  var b2 : $B.builder_v = $B.create()
  val () = bput_v(b2, "_NPROCESSORS_ONLN")
  val argv = $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2), $L.list_vt_nil()))
  val out = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_exec | bv_exec, argv, out)
  val len = (case+ outcome of
    | ~CaptureFits(len) => len
    | ~CaptureFailed(_, _) => 0
    | ~CaptureLonger(_, _, _) => 0
    | ~CaptureReadFailed(_, _) => 0
    | ~CaptureWaitFailed(_, _, _) => 0
    | ~CaptureNotRun(_) => 0): [k:nat | k <= 4096] int k
  val last = peek_arr(out, len - 1, 4096)
  val stop = (if len >= 1 && last = 10 then len - 1 else len): int
  val n = jobs_digits(out, 0, stop, 0)
  val () = $A.free<byte>(out)
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
  val () = (if n < 1 then prerr! ("warning: getconf _NPROCESSORS_ONLN gave no number from 1 up, so --jobs cores is 1\n") else ())
in (if n < 1 then 1 else n) end

fn jobs_cores (): [r:pos | r <= 256] int r = let
  val known = !g_jobs_cores
in
  if known >= 1 then jobs_pos(known)
  else let
    val n = jobs_cores_ask()
    val () = !g_jobs_cores := n
  in jobs_pos(n) end
end

(* build-jobs: the quotient of r by s, at least 1 (q is what is already counted) *)
fun jobs_div {r:nat | r <= 256}{s:pos}{q:nat | q + r <= 256} .<r>.
  (r: int r, s: int s, q: int q): [j:pos | j <= 256] int j =
  if r < s then (if q >= 1 then q else 1)
  else jobs_div(r - s, s, q + 1)

(* build-jobs: how many compiles run at once: what --jobs asked (else the cores)
   divided by the machine slots BATS_SLOTS names, at least 1, at most 256 *)
#pub fn jobs_effective (): [j:pos | j <= 256] int j

implement jobs_effective () = let
  val asked = !g_jobs_asked
  val req = (if asked >= 1 then jobs_pos(asked) else jobs_cores()): [r:pos | r <= 256] int r
  val slots = jobs_pos(slots_wanted())
in jobs_div(req, slots, 0) end

(* build-jobs: the kind of a compile; its constructor says which step runs after it succeeded; CcEmit is a module's emit run by a child bats (keyword: emit jobs), holding the read end of its stdout *)
datavtype cc_kind =
  | CcNative of (profile)
  | CcWasm of ()
  | CcEmit of ($F.fd)

(* build-jobs: what a clang job is told to make, a native or a wasm object *)
datavtype compile_kind =
  | CompileNative of (profile)
  | CompileWasm of ()

(* build-jobs: a spawned compile, its stderr pipe's read end, its object's and C's paths and the note printed when it fails *)
datavtype cc_job =
  | {lo,li,ln:agz}{no,ni,nn:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}{nm:nat | nm <= nn; nm <= 524288}
    cc_job_mk of (cc_kind, $P.child, $F.fd, $A.arr(byte, lo, no), int om, $A.arr(byte, li, ni), int im, $A.arr(byte, ln, nn), int nm)

(* build-jobs: the queue, oldest first; the count is in the type, at most 256 *)
datavtype cc_pool =
  | {n:nat | n <= 256} cc_pool_mk of (int n, $L.list_vt(cc_job, n))

val g_pool = ref<cc_pool>(cc_pool_mk(0, $L.list_vt_nil()))

(* emit jobs: the bytes chunk[j, k) to stdout (err = false) or stderr *)
fun relay_bytes {lc:agz}{k:nat | k <= 4096}{j:nat | j <= k} .<k - j>.
  (chunk: !$A.arr(byte, lc, 4096), k: int k, j: int j, err: bool): void =
  if j >= k then ()
  else let
    val c = int2char0(byte2int0($A.get<byte>(chunk, j)))
    val () = (if err then prerr_char(c) else print_char(c))
  in relay_bytes(chunk, k, j + 1, err) end

(* emit jobs: fd read to its end, every byte written to stdout (err = false) or stderr as it comes, so no text
   is cut at a buffer's size; false when a read failed, or at 64 TiB (capture_read's metric) *)
fun relay_read {lc:agz}{g,r:nat | r < 1048576; g <= 67108864} .<67108864 - g, 1048576 - r>.
  (fd: !$F.fd, chunk: !$A.arr(byte, lc, 4096), err: bool, mebi: int g, rest: int r): bool =
  if mebi >= 67108864 then false
  else case+ $F.file_read(fd, chunk, 4096) of
  | ~$R.err(_) => false
  | ~$R.ok(k) =>
    if k <= 0 then true
    else let
      val () = relay_bytes(chunk, k, 0, err)
      val @(mebi2, rest2) = capture_add(mebi, rest, k)
    in relay_read(fd, chunk, err, mebi2, rest2) end

(* emit jobs: "error: the emit of '<src>' <what>" on stderr, and the build fails *)
fn emit_said {li:agz}{ni:pos}{im:nat | im <= ni}{sn:nat}
  (src_bv: !$A.borrow(byte, li, ni), im: int im, what: string sn): void = let
  var msg : $B.builder_v = $B.create()
  val () = bput_v(msg, "error: the emit of '")
  val () = copy_to_builder_v(src_bv, 0, im, im, msg)
  val () = bput_v(msg, "' ")
  val () = bput_v(msg, what)
  val () = bput_v(msg, "\n")
  val () = prerr_builder(msg)
in set_build_err() end

(* emit jobs: whether a child emit had the emit lock, its exit status's bit 8 *)
datatype emit_lock_seen =
  | EmitLockTaken of ()
  | EmitLockRefused of ()

(* emit jobs: a child emit's exit status, decoded once: its bits 1 the emit failed, 2 the build failed, 4 the
   stamp moved, 8 the lock was refused; any other code is one an emit never gives *)
datavtype emit_status =
  | EmitEnded of (bool, bool, bool, emit_lock_seen)
  | EmitStatusUnexpected of (int)

fn emit_status_of (st: int): emit_status =
  if st >= 0 && st <= 15 then
    EmitEnded(st mod 2 = 1, (st / 2) mod 2 = 1, (st / 4) mod 2 = 1,
      (if st >= 8 then EmitLockRefused() else EmitLockTaken()))
  else EmitStatusUnexpected(st)

(* emit jobs: an emit job ends: its stdout, then its stderr, relayed to their ends (the child writes its
   stderr only after its stdout's text, and little of it: a failed write's line), the child waited for, then
   what its status says (emit_status_of): the stamp moved, the build failed, the note printed *)
fn emit_job_end {li,ln:agz}{ni,nn:pos}{im:nat | im <= ni}{nm:nat | nm <= nn}
  (out_fd: $F.fd, child: $P.child, err_fd: $F.fd,
   src_bv: !$A.borrow(byte, li, ni), im: int im,
   note_bv: !$A.borrow(byte, ln, nn), nm: int nm): void = let
  val chunk = $A.alloc<byte>(4096)
  val out_read = relay_read(out_fd, chunk, false, 0, 0)
  val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
  val err_read = relay_read(err_fd, chunk, true, 0, 0)
  val () = $R.discard<int><$F.io_error>($F.file_close(err_fd))
  val () = $A.free<byte>(chunk)
  val () = (if out_read && err_read then () else emit_said(src_bv, im, "wrote output that could not be read"))
  val failed = (case+ $P.child_wait_outcome(child) of
    | ~$P.child_exited(st) =>
      (case+ emit_status_of(st) of
      | ~EmitEnded(failed, broke, moved, lock) => let
          val () = (if moved then names_set_fresh(false) else ())
          val () = (if broke then set_build_err() else ())
        in
          case+ lock of
          | EmitLockTaken() => failed
          (* said once, here: the child said nothing of it (emit_lock_take); its .src stays empty *)
          | EmitLockRefused() => let
              val () = emit_said(src_bv, im, "could not lock 'build'")
            in false end
        end
      | ~EmitStatusUnexpected(code) => let
          var msg : $B.builder_v = $B.create()
          val () = bput_v(msg, "error: the emit of '")
          val () = copy_to_builder_v(src_bv, 0, im, im, msg)
          val () = bput_v(msg, "' exited with ")
          val () = put_int_v(msg, code)
          val () = bput_v(msg, ", which an emit never gives\n")
          val () = prerr_builder(msg)
          val () = set_build_err()
        in true end)
    | ~$P.child_signaled(_) => let
        val () = emit_said(src_bv, im, "was ended by a signal")
      in true end
    | ~$P.child_wait_failed(_) => let
        val () = emit_said(src_bv, im, "could not be waited for")
      in true end
    | ~$P.child_wait_unexpected(_) => let
        val () = emit_said(src_bv, im, "ended neither by an exit nor by a signal")
      in true end): bool
in
  if failed && nm > 0 then let
    val () = set_build_err()
  in print_borrow(note_bv, 0, nm, nm) end
  else ()
end

(* build-jobs: a compile ends, as cc_job_end says *)
fn cc_compile_end {lo,li,ln:agz}{no,ni,nn:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}{nm:nat | nm <= nn; nm <= 524288}
  (kind: compile_kind, child: $P.child, fd: $F.fd, oa: $A.arr(byte, lo, no), om: int om,
   ia: $A.arr(byte, li, ni), im: int im, na: $A.arr(byte, ln, nn), nm: int nm): void = let
  val eb = $A.alloc<byte>(65536)
  val chunk = $A.alloc<byte>(4096)
  val @(elen, _mebi, _rest, ended) = capture_read(fd, eb, 65536, chunk, 0, 0, 0)
  val () = $A.free<byte>(chunk)
  val () = (case+ ended of
    | ~CaptureEnded() => ()
    | ~CaptureEndFailed(_) => ())
  val () = $R.discard<int><$F.io_error>($F.file_close(fd))
  val ec = wait_exit_status(child)
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val @(fz_i, bv_i) = $A.freeze<byte>(ia)
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  val @(fz_e, bv_e) = $A.freeze<byte>(eb)
  val () = (case+ kind of
    | ~CompileNative(rel) => let
        val () = (if is_verbose() then let
          val () = print! ("  + cc -c -o ")
          val () = print_borrow(bv_o, 0, om, om)
          val () = print! (" ")
          val () = print_borrow(bv_i, 0, im, im)
        in print_newline() end else ())
      in
        if ec <> 0 then let
          val () = print_borrow(bv_e, 0, elen, 65536)
        in (if nm > 0 then let
              val () = set_build_err()
            in print_borrow(bv_n, 0, nm, nm) end
            else ()) end
        else native_object_record(rel, bv_o, om, bv_i, im)
      end
    | ~CompileWasm() =>
      if ec <> 0 then let
        val () = print_borrow(bv_e, 0, elen, 65536)
      in set_build_err() end
      else wasm_object_record(bv_o, om, bv_i, im))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  val () = $A.drop<byte>(fz_i, bv_i)
  val () = $A.free<byte>($A.thaw<byte>(fz_i))
  val () = $A.drop<byte>(fz_o, bv_o)
in $A.free<byte>($A.thaw<byte>(fz_o)) end

(* build-jobs: a job ends: stderr read to its end (the first 65536 bytes kept), the child waited for, then in order the verbose line, the stderr text, the note and the build error, or the key of its object *)
fn cc_job_end (job: cc_job): void = let
  val+ ~cc_job_mk(kind, child, fd, oa, om, ia, im, na, nm) = job
in
  case+ kind of
  | ~CcEmit(out_fd) => let
      val @(fz_i, bv_i) = $A.freeze<byte>(ia)
      val @(fz_n, bv_n) = $A.freeze<byte>(na)
      val () = emit_job_end(out_fd, child, fd, bv_i, im, bv_n, nm)
      val () = $A.drop<byte>(fz_n, bv_n)
      val () = $A.free<byte>($A.thaw<byte>(fz_n))
      val () = $A.drop<byte>(fz_i, bv_i)
      val () = $A.free<byte>($A.thaw<byte>(fz_i))
    in $A.free<byte>(oa) end
  | ~CcNative(rel) => cc_compile_end(CompileNative(rel), child, fd, oa, om, ia, im, na, nm)
  | ~CcWasm() => cc_compile_end(CompileWasm(), child, fd, oa, om, ia, im, na, nm)
end

(* build-jobs: ends the oldest jobs until fewer than j are left; the count left and the jobs, oldest first *)
fun cc_make_room {n:nat | n <= 256}{j:pos | j <= 256} .<n>.
  (xs: $L.list_vt(cc_job, n), n: int n, j: int j): [m:nat | m < j] @(int m, $L.list_vt(cc_job, m)) =
  if n < j then @(n, xs)
  else (case+ xs of
    | ~$L.list_vt_nil() => @(0, $L.list_vt_nil())
    | ~$L.list_vt_cons(job, rest) => let
        val () = cc_job_end(job)
      in cc_make_room(rest, n - 1, j) end)

(* build-jobs: the job after the newest *)
fun cc_push_last {n:nat} .<n>. (xs: $L.list_vt(cc_job, n), job: cc_job): $L.list_vt(cc_job, n + 1) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_cons(job, $L.list_vt_nil())
  | ~$L.list_vt_cons(x, tl) => $L.list_vt_cons(x, cc_push_last(tl, job))

(* build-jobs: every job ended, oldest first *)
fun cc_drain_list {n:nat} .<n>. (xs: $L.list_vt(cc_job, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(job, tl) => let
      val () = cc_job_end(job)
    in cc_drain_list(tl) end

fn cc_pool_take (): cc_pool = let
  var taken : cc_pool = cc_pool_mk(0, $L.list_vt_nil())
  val () = ref_exch_elt<cc_pool>(g_pool, taken)
in taken end

fn cc_pool_put (pool: cc_pool): void = let
  var back : cc_pool = pool
  val () = ref_exch_elt<cc_pool>(g_pool, back)
in
  case+ back of
  | ~cc_pool_mk(_, xs) => cc_drain_list(xs)
end

(* build-jobs: the job joins the queue after the oldest jobs ended that left no room for it *)
fn cc_pool_submit (job: cc_job): void = let
  val j = jobs_effective()
  val+ ~cc_pool_mk(n, xs) = cc_pool_take()
  val @(m, ys) = cc_make_room(xs, n, j)
in cc_pool_put(cc_pool_mk(m + 1, cc_push_last(ys, job))) end

(* build-jobs: room for one more child: the oldest jobs end until fewer than j are running, before the next one is started *)
fn cc_pool_room (): void = let
  val j = jobs_effective()
  val+ ~cc_pool_mk(n, xs) = cc_pool_take()
  val @(m, ys) = cc_make_room(xs, n, j)
in cc_pool_put(cc_pool_mk(m, ys)) end

(* build-jobs: whether the job writes the object out_bv[0, om); the job is given back as it was *)
fn cc_job_writes {lo:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  (job: cc_job, out_bv: !$A.borrow(byte, lo, no), om: int om): @(bool, cc_job) = let
  val+ ~cc_job_mk(kind, child, fd, oa, jm, ia, im, na, nm) = job
  val @(fz_o, bv_o) = $A.freeze<byte>(oa)
  val same = (if jm = om then same_bytes(bv_o, out_bv, om, 0) else false): bool
  val () = $A.drop<byte>(fz_o, bv_o)
in @(same, cc_job_mk(kind, child, fd, $A.thaw<byte>(fz_o), jm, ia, im, na, nm)) end

(* build-jobs: the place after the newest job of the object, counted from the job before k: k + 1 past a later one, 1 when that job writes it, else 0 *)
fn cc_through_next {k:nat} (k: int k, same: bool): [r:nat | r <= k + 1] int r =
  if k > 0 then k + 1 else if same then 1 else 0

(* build-jobs: how many of the oldest jobs end so that none left writes out_bv[0, om): the place after the newest that does, 0 when none does *)
fun cc_through_same {lo:agz}{no:pos}{om:nat | om <= no; om <= 524288}{n:nat} .<n>.
  (xs: $L.list_vt(cc_job, n), out_bv: !$A.borrow(byte, lo, no), om: int om)
  : [k:nat | k <= n] @(int k, $L.list_vt(cc_job, n)) =
  case+ xs of
  | ~$L.list_vt_nil() => @(0, $L.list_vt_nil())
  | ~$L.list_vt_cons(job, tl) => let
      val @(same, job2) = cc_job_writes(job, out_bv, om)
      val [k:int] @(later, tl2) = cc_through_same(tl, out_bv, om)
      val through = cc_through_next(later, same)
    in @(through, $L.list_vt_cons(job2, tl2)) end

(* build-jobs: the k oldest jobs ended, oldest first *)
fun cc_end_oldest {n:nat}{k:nat | k <= n} .<k>.
  (xs: $L.list_vt(cc_job, n), n: int n, k: int k): @(int (n - k), $L.list_vt(cc_job, n - k)) =
  if k <= 0 then @(n, xs)
  else (case+ xs of
    | ~$L.list_vt_nil() => @(0, $L.list_vt_nil())
    | ~$L.list_vt_cons(job, rest) => let
        val () = cc_job_end(job)
      in cc_end_oldest(rest, n - 1, k - 1) end)

(* build-jobs: a second submission of one object waits for the first: the oldest jobs end, in order, through the newest that writes out_bv[0, om), so no two jobs write one file *)
#pub fn cc_pool_wait {lo:agz}{no:pos}{om:nat | om <= no; om <= 524288}
  (out_bv: !$A.borrow(byte, lo, no), om: int om): void

implement cc_pool_wait(out_bv, om) = let
  val+ ~cc_pool_mk(n, xs) = cc_pool_take()
  val @(k, ys) = cc_through_same(xs, out_bv, om)
  val @(m, zs) = cc_end_oldest(ys, n, k)
in cc_pool_put(cc_pool_mk(m, zs)) end

(* build-jobs: the barrier; every job ended, so every object is there and its key written *)
#pub fn cc_pool_drain (): void

implement cc_pool_drain () = let
  val+ ~cc_pool_mk(_, xs) = cc_pool_take()
in cc_drain_list(xs) end

(* build-jobs: starts clang with argv and queues the job; 0, or ~1 when it cannot be started (the queue is ended first, so the messages stay in order) *)
fn cc_start {lo,li,ln:agz}{no,ni,nn:pos}{om:nat | om <= no; om <= 524288}{im:nat | im <= ni; im <= 524288}{nm:nat | nm <= nn; nm <= 524288}
  (kind: compile_kind, argv: $L.listv($P.arg_entry),
   out_bv: !$A.borrow(byte, lo, no), om: int om,
   in_bv: !$A.borrow(byte, li, ni), im: int im,
   note_bv: !$A.borrow(byte, ln, nn), nm: int nm): int = let
  val (nul_exec | exec) = $P.path_of_string_proved("clang")
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  (* no job in flight writes this object, then the oldest jobs end first, so no more than j children run (the job queued below is the j-th) *)
  val () = cc_pool_wait(out_bv, om)
  val () = cc_pool_room()
  val sr = spawn_child(nul_exec | bv_exec, argv,
    $P.dev_null(), $P.dev_null(), $P.pipe_new())
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
in
  case+ sr of
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
      val () = $P.pipe_end_close(sin_p)
      val () = $P.pipe_end_close(sout_p)
      val+ ~$P.pipe_fd(err_fd) = serr_p
      (* the job owns copies of the paths and the note, so no borrow of the caller outlives its call *)
      var ob : $B.builder_v = $B.create()
      val () = copy_to_builder_v(out_bv, 0, om, om, ob)
      val @(oa, ol) = $B.into_arr(ob)
      var ib : $B.builder_v = $B.create()
      val () = copy_to_builder_v(in_bv, 0, im, im, ib)
      val @(ia, il) = $B.into_arr(ib)
      var nb : $B.builder_v = $B.create()
      val () = copy_to_builder_v(note_bv, 0, nm, nm, nb)
      val @(na, nl) = $B.into_arr(nb)
      val job_kind = (case+ kind of
        | ~CompileNative(rel) => CcNative(rel)
        | ~CompileWasm() => CcWasm()): cc_kind
      val () = cc_pool_submit(cc_job_mk(job_kind, child, err_fd, oa, ol, ia, il, na, nl))
    in 0 end
  | ~$R.err(_) => let
      val () = (case+ kind of ~CompileNative(_) => () | ~CompileWasm() => ())
      val () = cc_pool_drain()
    in ~1 end
end

(* emit jobs: the path this bats was started by, argv[0], that a child emit runs; made absolute when it names a
   directory and is relative, since a build may run after a chdir (bats test's build/_bats_test); a bare name is
   looked up on PATH again, as the shell found it. Unknown when there is none. *)
datavtype self_exe =
  | {l:agz}{n:pos}{m:nat | m <= n; m <= 524288} SelfAt of ($A.arr(byte, l, n), int m)
  | SelfUnknown of ()

val g_self_exe = ref<self_exe>(SelfUnknown())

(* emit jobs: whether build/ takes the emit lock, tested once before the first child emit; Serial runs every emit in bats itself *)
datavtype emit_mode =
  | EmitModeUntested of ()
  | EmitModeLocks of ()
  | EmitModeSerial of ()

val g_emit_mode = ref<emit_mode>(EmitModeUntested())

(* emit jobs: the first NUL of buf[p, k), else k *)
fun self_nul {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else self_nul(buf, k, p + 1)

(* emit jobs: whether buf[p, e) holds a '/' *)
fun self_slash {l:agz}{e:nat | e <= 4096}{p:nat | p <= e} .<e - p>.
  (buf: !$A.arr(byte, l, 4096), e: int e, p: int p): bool =
  if p >= e then false
  else if byte2int0($A.get<byte>(buf, p)) = 47 then true
  else self_slash(buf, e, p + 1)

fn self_exe_keep (b: $B.builder_v): void = let
  val @(a, m) = $B.into_arr(b)
  var kept : self_exe = SelfAt(a, m)
  val () = ref_exch_elt<self_exe>(g_self_exe, kept)
in
  case+ kept of
  | ~SelfAt(old, _) => $A.free<byte>(old)
  | ~SelfUnknown() => ()
end

(* emit jobs: notes argv[0] and the directory it is relative to, before anything changes the directory *)
#pub fn self_exe_note (): void

implement self_exe_note () = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val e = self_nul(buf, k, 0)
  val first = peek_arr(buf, 0, 4096)
  val slash = self_slash(buf, e, 0)
  val relative_dir = (e > 0 && first <> 47 && slash): bool
  val cwd = $A.alloc<byte>(4096)
  val read = (case+ $E.cwd_read(cwd, 4096) of | ~$R.some(c) => c | ~$R.none() => 0): [c:nat | c <= 4096] int c
  val c = (if relative_dir then read else 0): [c:nat | c <= 4096] int c
  val @(fz_c, bv_c) = $A.freeze<byte>(cwd)
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  var b : $B.builder_v = $B.create()
  val () = (if c > 0 then let
      val () = copy_to_builder_v(bv_c, 0, c, 4096, b)
    in bput_v(b, "/") end else ())
  val () = copy_to_builder_v(bv_b, 0, e, 4096, b)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
  val () = $A.drop<byte>(fz_c, bv_c)
  val () = $A.free<byte>($A.thaw<byte>(fz_c))
  val path = b
in
  (* a relative path whose directory cannot be named is not kept: a child could not find it after a chdir *)
  if e > 0 && (c > 0 || ~relative_dir) then self_exe_keep(path) else $B.builder_free(path)
end

(* emit jobs: the noted path appended to out; false when none is known *)
fn self_exe_put (out: !$B.builder_v >> $B.builder_v): bool = let
  var taken : self_exe = SelfUnknown()
  val () = ref_exch_elt<self_exe>(g_self_exe, taken)
in
  case+ taken of
  | ~SelfUnknown() => false
  | ~SelfAt(a, m) => let
      val @(fz, bv) = $A.freeze<byte>(a)
      val () = copy_to_builder_v(bv, 0, m, m, out)
      val () = $A.drop<byte>(fz, bv)
      var back : self_exe = SelfAt($A.thaw<byte>(fz), m)
      val () = ref_exch_elt<self_exe>(g_self_exe, back)
      val () = (case+ back of
        | ~SelfAt(old, _) => $A.free<byte>(old)
        | ~SelfUnknown() => ())
    in true end
end

(* emit jobs: the lock a child emit holds while it writes the stamp and its .sats (flock(2) on the directory
   build, so no file is added to build/), so two children never read and rewrite the stamp at once; held until
   emit_lock_give or the child's end *)
#pub datavtype emit_lock =
  | EmitLocked of ($F.fd)
  | EmitNotNeeded of ()   (* an emit in bats itself: no child runs beside it *)
  | EmitUnlocked of ()   (* refused: the child exits with bit 8, said by its parent *)

(* emit jobs: whether this child's emit lock was refused, for its exit status's bit 8 *)
val g_emit_lock_refused = ref<bool>(false)

#pub fn emit_lock_refused (): bool

implement emit_lock_refused () = !g_emit_lock_refused

(* emit jobs: whether build/ refuses a lock: opened and locked at once, before any child emit; busy proves that locks work *)
fn emit_locks_refused (): bool = let
  val @(pa, pl) = str_into_arr("build")
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val opened = file_open_m(bv_p, pl, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in
  case+ opened of
  | ~$R.err(_) => true
  | ~$R.ok(fd) => let
      val refused = (case+ $F.fd_lock(fd, $F.LockExclusive(), $F.LockFailsAtOnce()) of
        | ~$R.ok(_) => false
        | ~$R.err(e) => (case+ e of $F.WouldBlock() => false | _ => true)): bool
      (* the close releases the lock *)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in refused end
end

(* emit jobs: whether emits run in bats itself, the lock tested the first time it is asked *)
fn emit_serial (): bool = let
  var taken : emit_mode = EmitModeUntested()
  val () = ref_exch_elt<emit_mode>(g_emit_mode, taken)
  val serial = (case+ taken of
    | ~EmitModeUntested() => emit_locks_refused()
    | ~EmitModeLocks() => false
    | ~EmitModeSerial() => true): bool
  var back : emit_mode = (if serial then EmitModeSerial() else EmitModeLocks()): emit_mode
  val () = ref_exch_elt<emit_mode>(g_emit_mode, back)
in
  case+ back of
  | ~EmitModeUntested() => serial
  | ~EmitModeLocks() => serial
  | ~EmitModeSerial() => serial
end

(* emit jobs: whether the stamp may be written: false only when the lock was refused *)
#pub fn emit_lock_held (lk: !emit_lock): bool

implement emit_lock_held (lk) =
  case+ lk of
  | EmitLocked(_) => true
  | EmitNotNeeded() => true
  | EmitUnlocked() => false

#pub fn emit_lock_take (): emit_lock

implement emit_lock_take () = let
  val @(pa, pl) = str_into_arr("build")
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val opened = file_open_m(bv_p, pl, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  (* nothing said here: the parent says it once, from the exit status's bit 8 (emit_job_end) *)
  fn refused (): emit_lock = let
    val () = !g_emit_lock_refused := true
  in EmitUnlocked() end
in
  case+ opened of
  | ~$R.err(_) => refused()
  | ~$R.ok(fd) =>
    (case+ $F.fd_lock(fd, $F.LockExclusive(), $F.LockWaits()) of
    | ~$R.ok(_) => EmitLocked(fd)
    | ~$R.err(_) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in refused() end)
end

#pub fn emit_lock_give (lk: emit_lock): void

implement emit_lock_give (lk) =
  case+ lk of
  | ~EmitLocked(fd) => $R.discard<int><$F.io_error>($F.file_close(fd))
  | ~EmitNotNeeded() => ()
  | ~EmitUnlocked() => ()

(* emit jobs: starts this bats as `<self> _emit <rest...>` (rest: the words after argv[0], each ended by a NUL) and queues the job, its stdout and stderr piped back
   and relayed in order when it ends; the note is printed when the emit fails. false, with nothing started and
   every earlier job ended (so the caller's own emit keeps the order), when no path is known, the words are
   longer than the child's 8191 bytes (emit_main), build/ refuses a lock (emit_serial) or the spawn fails. *)
#pub fn emit_start {ls,ln:agz}{ns,nn:pos}{ms:nat | ms <= ns; ms <= 524288}{nm:nat | nm <= nn; nm <= 524288}
  (rest: $B.builder_v, src_bv: !$A.borrow(byte, ls, ns), ms: int ms,
   note_bv: !$A.borrow(byte, ln, nn), nm: int nm): bool

implement emit_start (rest, src_bv, ms, note_bv, nm) = let
  var eb0 : $B.builder_v = $B.create()
  val known = self_exe_put(eb0)
  val eb = eb0
  (* argv[0], its NUL and the rest, as the child's args_read sees them *)
  val fits = ($B.length(eb) + 1 + $B.length(rest) <= 8191): bool
in
  if ~known || ~fits || emit_serial() then let
    val () = $B.builder_free(eb)
    val () = $B.builder_free(rest)
    val () = cc_pool_drain()
  in false end
  else let
    var a0 : $B.builder_v = $B.create()
    val _ = self_exe_put(a0)
    val argv = $L.list_vt_cons(mk_arg(a0), split_null_to_list(rest))
    val (nul_exec | exec, _) = $P.path_of_builder_proved(eb)
    val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
    (* the oldest jobs end first, so no more than j children run (build-jobs) *)
    val () = cc_pool_room()
    val sr = spawn_child(nul_exec | bv_exec, argv, $P.dev_null(), $P.pipe_new(), $P.pipe_new())
    val () = $A.cborrow_drop(fz_exec, bv_exec)
    val () = $A.barr_free($A.barr_thaw(fz_exec))
  in
    case+ sr of
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
        val () = $P.pipe_end_close(sin_p)
        val+ ~$P.pipe_fd(out_fd) = sout_p
        val+ ~$P.pipe_fd(err_fd) = serr_p
        val @(oa, ol) = $B.into_arr($B.create())
        var ib : $B.builder_v = $B.create()
        val () = copy_to_builder_v(src_bv, 0, find_null_bv_from(src_bv, 0, ms), ms, ib)
        val @(ia, il) = $B.into_arr(ib)
        var nb : $B.builder_v = $B.create()
        val () = copy_to_builder_v(note_bv, 0, nm, nm, nb)
        val @(na, nl) = $B.into_arr(nb)
        val () = cc_pool_submit(cc_job_mk(CcEmit(out_fd), child, err_fd, oa, ol, ia, il, na, nl))
      in true end
    | ~$R.err(_) => let
        val () = cc_pool_drain()
      in false end
  end
end

(* build-jobs: the division of the count by the slots and the value of --jobs *)
$UNITTEST.run begin
fn parse_text {sn:nat | sn <= 4096} (s: string sn): int = let
  val a = $A.alloc<byte>(4096)
  fun fill {l:agz}{sn:nat | sn <= 4096}{i:nat | i <= sn} .<sn - i>.
    (a: !$A.arr(byte, l, 4096), s: string sn, n: int sn, i: int i): void =
    if i >= n then ()
    else let
      val () = $A.set<byte>(a, i, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
    in fill(a, s, n, i + 1) end
  val n = g1u2i(string1_length(s))
  val () = fill(a, s, n, 0)
  val r = jobs_parse(a, n)
  val () = $A.free<byte>(a)
in r end
fn test_jobs_number (): bool = parse_text("4") = 4
fn test_jobs_leading_zeros (): bool = parse_text("007") = 7
fn test_jobs_word_cores (): bool = parse_text("cores") = 0
fn test_jobs_over_256_is_256 (): bool = parse_text("300") = 256
fn test_jobs_huge_is_256 (): bool = parse_text("99999999999999999999") = 256
fn test_jobs_zero_is_refused (): bool = parse_text("0") = ~1
fn test_jobs_empty_is_refused (): bool = parse_text("") = ~1
fn test_jobs_word_is_refused (): bool = parse_text("many") = ~1
fn test_jobs_digits_then_letter_is_refused (): bool = parse_text("2x") = ~1
fn test_jobs_negative_is_refused (): bool = parse_text("-1") = ~1
fn test_jobs_cores_in_capitals_is_refused (): bool = parse_text("CORES") = ~1
fn test_jobs_div_rounds_down (): bool = jobs_div(7, 2, 0) = 3
fn test_jobs_div_of_a_multiple (): bool = jobs_div(8, 2, 0) = 4
fn test_jobs_div_is_at_least_one (): bool = jobs_div(1, 4, 0) = 1
fn test_jobs_div_by_one (): bool = jobs_div(256, 1, 0) = 256
fn test_jobs_div_by_more_than_the_count (): bool = jobs_div(3, 64, 0) = 1
end

implement run_cc_noted(ph, phlen, out_bv, out_len, in_bv, in_len, rel, note_bv, note_len) = let
  (* build-jobs: a job in flight of this object ends before its key and its .i are touched *)
  val () = cc_pool_wait(out_bv, out_len)
  val argv = native_cc_argv(ph, phlen, out_bv, out_len, in_bv, in_len, rel, false)
  val () = key_drop(out_bv, out_len)
  (* the text the object is made from, before cc reads the headers (preprocess keyword) *)
  val _ = preprocess_native(ph, phlen, out_bv, out_len, in_bv, in_len, rel)
in cc_start(CompileNative(rel), argv, out_bv, out_len, in_bv, in_len, note_bv, note_len) end

implement run_cc(ph, phlen, out_bv, out_len, in_bv, in_len, rel) = let
  val none = $A.alloc<byte>(1)
  val @(fz_none, bv_none) = $A.freeze<byte>(none)
  val rc = run_cc_noted(ph, phlen, out_bv, out_len, in_bv, in_len, rel, bv_none, 0)
  val () = $A.drop<byte>(fz_none, bv_none)
  val () = $A.free<byte>($A.thaw<byte>(fz_none))
in rc end

implement run_wasm_cc(in_bv, in_len, out_bv, out_len) = let
  val argv = wasm_cc_argv(in_bv, in_len, out_bv, out_len, false)
  val none = $A.alloc<byte>(1)
  val @(fz_none, bv_none) = $A.freeze<byte>(none)
  val rc = cc_start(CompileWasm(), argv, out_bv, out_len, in_bv, in_len, bv_none, 0)
  val () = $A.drop<byte>(fz_none, bv_none)
  val () = $A.free<byte>($A.thaw<byte>(fz_none))
in rc end

(* ============================================================
   The machine's slots (bats-lang/bats#252)
   ============================================================ *)

(* A limit on heavy bats work across the machine, for a machine shared
   by several checkouts or agents (two worktrees are two projects, so
   the project's lock does not keep their builds apart). Opt-in: with
   BATS_SLOTS set to a number from 1 to 64, check, build, test and run's
   build each hold one of that many slots, flock(2) on
   <dir>/slot-<i>.lock in BATS_LOCK_DIR (else ~/.cache/bats), as gen-pwa
   test holds PWA_TEST_SLOTS of PWA_TEST_LOCK_DIR: pointing both at one
   directory makes one pool, so a build and an e2e run take turns too.
   The kernel releases a slot when bats ends however it ends, so none is
   left held by a bats that is gone. Unset or empty, nothing is read or
   written and nothing is said. *)

(* The commands that take a slot, and the word each is noted by *)
#pub datatype heavy_command =
  | HeavyCheck | HeavyBuild | HeavyTest | HeavyRun | NotHeavy

(* machine-slots: held, the parent's, none (unset or not a number) or refused (set, not takeable: nothing is run, bats#464) *)
#pub datavtype machine_slot =
  | SlotHeld of ($F.fd, int)
  | SlotOfParent
  | SlotNone
  | SlotRefused

#pub fn machine_slot_take (heavy: heavy_command): machine_slot

#pub fn machine_slot_release (slot: machine_slot): void

#pub fn machine_slot_refused (slot: !machine_slot): bool

(* Opens the file at the path b holds (b is consumed) *)
fn open_built (b: $B.builder_v, acc: $F.access, how: $F.opening): $R.result($F.fd, $F.io_error) = let
  var p = b
  val () = put_char_v(p, 0)
  val @(pa, pal) = $B.into_arr(p)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val r = file_open_m(bv_p, pal, acc, how, 420)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in r end

(* What trying slot i found *)
datavtype slot_found =
  | SlotTaken of $F.fd
  | SlotBusy
  | SlotUnopenable   (* its file cannot be opened *)
  | SlotUnlockable   (* it opens, but its file system has no locks *)

fn slot_try (i: int, wait: $F.lock_wait): slot_found = let
  var p : $B.builder_v = $B.create()
  val () = slot_path(i, p)
in
  case+ open_built(p, $F.ReadWrite(), $F.CreateOrOpen()) of
  | ~$R.err(_) => SlotUnopenable()
  | ~$R.ok(fd) =>
    (case+ $F.fd_lock(fd, $F.LockExclusive(), wait) of
    | ~$R.ok(_) => SlotTaken(fd)
    | ~$R.err(e) => let
        val busy = (case+ e of $F.WouldBlock() => true | _ => false): bool
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in if busy then SlotBusy() else SlotUnlockable() end)
end

(* The first free slot of i to n - 1, without waiting, and its number *)
fun slot_free {i,n:nat} .<max(n - i, 0)>. (i: int i, n: int n): @(slot_found, int) =
  if i >= n then @(SlotBusy(), 0)
  else (case+ slot_try(i, $F.LockFailsAtOnce()) of
    | ~SlotBusy() => slot_free(i + 1, n)
    | ~SlotTaken(fd) => @(SlotTaken(fd), i)
    | ~SlotUnopenable() => @(SlotUnopenable(), i)
    | ~SlotUnlockable() => @(SlotUnlockable(), i))

(* Writes the bytes b holds (b is consumed) at the start of the file at
   the path p holds (p is consumed), over what was there. A failure is
   matched and left unsaid on purpose: the note is a hint to a bats that
   waits for the slot, which names who holds it; without it that bats
   says the slot is taken and not by whom, and no file bats trusts is
   written. *)
fn note_write (p: $B.builder_v, b: $B.builder_v): void =
  case+ open_built(p, $F.WriteOnly(), $F.OpenExisting()) of
  | ~$R.err(_) => $B.builder_free(b)
  | ~$R.ok(fd) => let
      val bw = $F.buf_writer_create(fd)
      val @(ba, bl) = $B.into_arr(b)
      val @(fz_b, bv_b) = $A.freeze<byte>(ba)
      val r = wbw_loop(bw, bv_b, 0, bl, bl)
      val () = $A.drop<byte>(fz_b, bv_b)
      val () = $A.free<byte>($A.thaw<byte>(fz_b))
    in
      (case+ writer_close(bw, r) of
       | ~Wrote() => ()
       | ~NotWritten(_) => ()
       | ~WriteTooLarge() => ())
    end

(* Notes in slot i's file who took it, "bats check in <directory>", its
   first line, for a bats that waits for it to name. A slot's file is
   never emptied (only a holder may write it, and an empty file could
   not be told from one being written): its first line is the note,
   what follows a shorter note's line is not read. *)
fn note_holder (i: int, heavy: heavy_command): void = let
  var p : $B.builder_v = $B.create()
  val () = slot_path(i, p)
  var b : $B.builder_v = $B.create()
  val () = (case+ heavy of
    | HeavyCheck() => bput_v(b, "bats check")
    | HeavyBuild() => bput_v(b, "bats build")
    | HeavyTest() => bput_v(b, "bats test")
    | HeavyRun() => bput_v(b, "bats run")
    | NotHeavy() => bput_v(b, "bats"))
  val cwd = $A.alloc<byte>(4096)
  val k = (case+ $E.cwd_read(cwd, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): int
  val @(fz_c, bv_c) = $A.freeze<byte>(cwd)
  val () = (if k > 0 then bput_v(b, " in ") else ())
  val () = copy_to_builder_v(bv_c, 0, k, 4096, b)
  val () = $A.drop<byte>(fz_c, bv_c)
  val () = $A.free<byte>($A.thaw<byte>(fz_c))
  val () = put_char_v(b, 10)
in note_write(p, b) end

(* Slot i's note appended to out: the first line of its file; false
   when it has none (a free slot's file, or one gen-pwa test holds) *)
fn note_read (i: int, out: !$B.builder_v >> $B.builder_v): bool = let
  var p : $B.builder_v = $B.create()
  val () = slot_path(i, p)
in
  case+ open_built(p, $F.ReadOnly(), $F.OpenExisting()) of
  | ~$R.err(_) => false
  | ~$R.ok(fd) => let
      val buf = $A.alloc<byte>(4096)
      val k = (case+ $F.file_read(fd, buf, 4096) of | ~$R.ok(k) => k | ~$R.err(_) => 0): int
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      val @(fz_b, bv_b) = $A.freeze<byte>(buf)
      fun line_end {l:agz}{i:nat | i <= 4096} .<4096 - i>.
        (bv: !$A.borrow(byte, l, 4096), i: int i, k: int): int =
        if i >= 4096 then i
        else if i >= k then i
        else if byte2int0($A.read<byte>(bv, i)) = 10 then i
        else line_end(bv, i + 1, k)
      val line = line_end(bv_b, 0, k)
      val () = copy_to_builder_v(bv_b, 0, line, 4096, out)
      val () = $A.drop<byte>(fz_b, bv_b)
      val () = $A.free<byte>($A.thaw<byte>(fz_b))
    in line > 0 end
end

(* A slot's note says who last took it; the holder clears it as it
   releases the slot, so a note left is a bats that was killed, or one
   that holds the slot now *)
fn note_clear (i: int): void = let
  var p : $B.builder_v = $B.create()
  val () = slot_path(i, p)
  var b : $B.builder_v = $B.create()
  val () = put_char_v(b, 10)
in note_write(p, b) end

(* Whether the slot BATS_SLOT_HELD names is held by another open of its
   file: this bats's parent's, which started it while holding it. A
   variable left set with no holder (exported by hand, or by a bats
   that is gone) is not trusted: its slot is free, and this bats takes
   a slot as any other *)
fn parent_holds (): bool = let
  var p : $B.builder_v = $B.create()
  val set = env_value("BATS_SLOT_HELD", p)
  val path = p
in
  if ~set then let
    val () = $B.builder_free(path)
  in false end
  else (case+ open_built(path, $F.ReadOnly(), $F.OpenExisting()) of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val held = (case+ $F.fd_lock(fd, $F.LockShared(), $F.LockFailsAtOnce()) of
          | ~$R.ok(_) => false
          | ~$R.err(e) => (case+ e of $F.WouldBlock() => true | _ => false)): bool
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in held end)
end

fn slot_warn {what_len,why_len:nat} (what: string what_len, i: int, why: string why_len): void = let
  var m : $B.builder_v = $B.create()
  val () = bput_v(m, "error: ")
  val () = bput_v(m, what)
  val () = (if i >= 0 then slot_path(i, m) else slot_dir(m))
  val () = bput_v(m, why)
  val () = bput_v(m, ", so bats refuses to run without a machine slot (BATS_SLOTS): nothing is run\n")
in prerr_builder(m) end

(* machine-slots: a slot that cannot be taken is SlotRefused, never SlotNone, which runs without the cap (bats#464) *)
fn slot_refuse {what_len,why_len:nat} (what: string what_len, i: int, why: string why_len): machine_slot = let
  val () = slot_warn(what, i, why)
in SlotRefused() end

fn slot_held (fd: $F.fd, i: int, heavy: heavy_command): machine_slot = let
  val () = note_holder(i, heavy)
  val () = !g_slot_held := i + 1
in SlotHeld(fd, i) end

(* machine-slots: what trying a slot found becomes a slot; a busy slot after the wait, an unopenable or an unlockable one is refused (bats#464) *)
fn slot_of_found (found: slot_found, i: int, heavy: heavy_command): machine_slot =
  case+ found of
  | ~SlotTaken(fd) => slot_held(fd, i, heavy)
  | ~SlotBusy() => slot_refuse("cannot take ", i, " (its lock was not granted)")
  | ~SlotUnopenable() => slot_refuse("cannot open ", i, "")
  | ~SlotUnlockable() => slot_refuse("cannot lock ", i, " (its file system has no locks)")

implement machine_slot_take (heavy) = let
  val n0 = (case+ heavy of NotHeavy() => 0 | _ => slots_wanted()): [r:int | ~1 <= r; r <= 64] int r
in
  if n0 = 0 then SlotNone()
  else if n0 < 0 then let
    val () = prerr! ("warning: BATS_SLOTS is not a number from 1 to 64, so this bats runs without a machine slot\n")
  in SlotNone() end
  else if parent_holds() then SlotOfParent()
  else let
    var d : $B.builder_v = $B.create()
    val () = slot_dir(d)
    val made = run_mkdir(d)
    val n = n0
  in
    if made <> 0 then slot_refuse("cannot make the slots' directory ", ~1, "")
    else if n < 1 then SlotNone()
    else let
      val @(found, i) = slot_free(0, n)
    in
      case+ found of
      | ~SlotTaken(fd) => slot_of_found(SlotTaken(fd), i, heavy)
      | ~SlotUnopenable() => slot_of_found(SlotUnopenable(), i, heavy)
      | ~SlotUnlockable() => slot_of_found(SlotUnlockable(), i, heavy)
      | ~SlotBusy() => let
          (* With more than one slot, a bats that waits waits for slot
             0, though another may be freed first, as gen-pwa test does.
             machine-slots: said under --quiet too, as a wait of minutes with no output looks hung (bats#740) *)
          val () = let
              var m : $B.builder_v = $B.create()
              val () = bput_v(m, "waiting for another bats on this machine (")
              val () = put_int_v(m, n)
              val () = bput_v(m, " at once, BATS_SLOTS; ")
              val () = slot_path(0, m)
              var note : $B.builder_v = $B.create()
              val noted = note_read(0, note)
              val holder = note
              val () = (if noted then let
                  val () = bput_v(m, " was last taken by ")
                in append_builder(m, holder) end
                else let
                  val () = $B.builder_free(holder)
                in bput_v(m, " names no holder") end)
              val () = bput_v(m, ")\n")
            in prerr_builder(m) end
        in
          slot_of_found(slot_try(0, $F.LockWaits()), 0, heavy)
        end
    end
  end
end

implement machine_slot_release (slot) =
  case+ slot of
  | ~SlotHeld(fd, i) => let
      val () = note_clear(i)
      val () = !g_slot_held := 0
    in $R.discard<int><$F.io_error>($F.file_close(fd)) end
  | ~SlotOfParent() => ()
  | ~SlotNone() => ()
  | ~SlotRefused() => ()

implement machine_slot_refused (slot) =
  case+ slot of
  | SlotRefused() => true
  | SlotHeld(_, _) => false
  | SlotOfParent() => false
  | SlotNone() => false

(* ============================================================
   The project's lock (bats-lang/bats#250)
   ============================================================ *)

(* The lock a command that writes build/, dist/ or bats_modules/ holds,
   so two bats never write one project's at once. It is flock(2) on
   bats.toml opened read-only (file's fd_lock): bats.toml is always
   there and bats clean leaves it, where a lock file in build/ would be
   deleted while another bats waits on it, and the kernel releases the
   lock when bats ends however it ends, so it is never left stale.
   Where the file system has no locks (an error other than WouldBlock),
   bats runs unlocked, as Cargo does. *)
#pub datavtype project_lock =
  | ProjectLocked of ($F.fd, machine_slot)
  | ProjectUnlocked of machine_slot

(* Takes the project's lock, saying on stderr when another bats holds it
   and waiting until it is free; then, for a heavy command, a slot of
   the machine's (below) *)
#pub fn project_lock_take (heavy: heavy_command): project_lock

(* Releases the project's lock and the machine slot *)
#pub fn project_lock_release (lk: project_lock): void

implement project_lock_take (heavy) = let
  val @(p, p_len) = str_into_arr("bats.toml")
  val @(fz_p, bv_p) = $A.freeze<byte>(p)
  val opened = file_open_m(bv_p, p_len, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  val project = (case+ opened of
  | ~$R.err(_) => $R.none()
  | ~$R.ok(fd) =>
    (case+ $F.fd_lock(fd, $F.LockExclusive(), $F.LockFailsAtOnce()) of
    | ~$R.ok(_) => $R.some(fd)
    | ~$R.err(e) =>
      (case+ e of
      | $F.WouldBlock() => let
          val () = (if is_quiet() then ()
            else prerr! ("waiting for another bats running in this project (it holds the lock on bats.toml)\n"))
        in
          case+ $F.fd_lock(fd, $F.LockExclusive(), $F.LockWaits()) of
          | ~$R.ok(_) => $R.some(fd)
          | ~$R.err(_) => let
              val () = $R.discard<int><$F.io_error>($F.file_close(fd))
            in $R.none() end
        end
      | _ => let
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in $R.none() end))): $R.option($F.fd)
  (* The slot after the project's lock, so a bats waiting for its project
     holds no slot, and no two bats wait on each other: one that holds a
     slot holds its project's lock already *)
  val slot = machine_slot_take(heavy)
in
  case+ project of
  | ~$R.some(fd) => ProjectLocked(fd, slot)
  | ~$R.none() => ProjectUnlocked(slot)
end

implement project_lock_release (lk) =
  case+ lk of
  | ~ProjectLocked(fd, slot) => let
      val () = machine_slot_release(slot)
    in $R.discard<int><$F.io_error>($F.file_close(fd)) end
  | ~ProjectUnlocked(slot) => machine_slot_release(slot)

(* machine-slots: whether lk's slot was refused; the command is not run and bats exits 1 (bats#464) *)
#pub fn project_lock_refused (lk: !project_lock): bool

implement project_lock_refused (lk) =
  case+ lk of
  | ProjectLocked(_, slot) => machine_slot_refused(slot)
  | ProjectUnlocked(slot) => machine_slot_refused(slot)

(* machine-slots: each way a slot is not taken is refused through slot_of_found, the mapping bats#464 tests *)
$UNITTEST.run begin
fn slot_found_is_refused (found: slot_found): bool = let
  val slot = slot_of_found(found, 0, HeavyCheck())
  val refused = machine_slot_refused(slot)
  val () = machine_slot_release(slot)
in refused end
fn test_unlockable_slot_is_refused (): bool = slot_found_is_refused(SlotUnlockable())
fn test_unopenable_slot_is_refused (): bool = slot_found_is_refused(SlotUnopenable())
fn test_busy_slot_after_the_wait_is_refused (): bool = slot_found_is_refused(SlotBusy())
fn test_no_slot_is_not_refused (): bool = let
  val slot = SlotNone()
  val refused = machine_slot_refused(slot)
  val () = machine_slot_release(slot)
in (if refused then false else true) end
end

(* A write that came to Wrote is Settled by the new form and 0 by the old
   form, which stays beside it for one version (bats#367) *)
$UNITTEST.run begin
fn test_wrote_is_settled (): bool = let
  val @(pa, pl) = str_into_arr("x")
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val ok = (case+ write_settled(bv_p, pl, Wrote()) of
    | ~Settled() => true
    | ~Failed() => false): bool
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in ok end
fn test_wrote_is_zero_by_the_old_form (): bool = let
  val @(pa, pl) = str_into_arr("x")
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val rc = write_settle(bv_p, pl, Wrote())
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in rc = 0 end
end

(* ============================================================
   File I/O
   ============================================================ *)

#pub fn write_file_from_builder {lp:agz}{np:pos | np < 1048576}
  (path_bv: !$A.borrow(byte, lp, np), path_len: int np,
   content_b: $B.builder_v): write_result

(* ... to the path in the first pm bytes of an array of np *)
#pub fn write_file_from_builder_m {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}
  (path_bv: !$A.borrow(byte, lp, np), pm: int pm, content_b: $B.builder_v): write_result

fn write_opened {l:agz}{n:pos}{k:nat | k <= n}
  (fd_r: $R.result($F.fd, $F.io_error), content_arr: $A.arr(byte, l, n), content_len: int k): write_result =
  case+ fd_r of
  | ~$R.ok(fd) => let
      val bw = $F.buf_writer_create(fd)
      val @(fz_c, bv_c) = $A.freeze<byte>(content_arr)
      val r = wbw_range(bw, bv_c, 0, content_len, content_len)
      val () = $A.drop<byte>(fz_c, bv_c)
      val () = $A.free<byte>($A.thaw<byte>(fz_c))
    in writer_close(bw, r) end
  | ~$R.err(e) => let val () = $A.free<byte>(content_arr) in NotWritten(e) end

implement write_file_from_builder(path_bv, path_len, content_b) = let
  val @(content_arr, content_len) = $B.into_arr(content_b)
in
  (* A builder_v drops what does not fit and is then full: its text is
     cut short, so it is not written *)
  if content_len >= 524288 then let
    val () = $A.free<byte>(content_arr)
  in WriteTooLarge() end
  else write_opened(file_open_n(path_bv, path_len, $F.WriteOnly(), $F.CreateOrTruncate(), 420),
                    content_arr, content_len)
end

implement write_file_from_builder_m(path_bv, pm, content_b) = let
  val @(content_arr, content_len) = $B.into_arr(content_b)
in
  if content_len >= 524288 then let
    val () = $A.free<byte>(content_arr)
  in WriteTooLarge() end
  else write_opened(file_open_m(path_bv, pm, $F.WriteOnly(), $F.CreateOrTruncate(), 420),
                    content_arr, content_len)
end

(* Appends to an existing file and never reads it back (manifest) *)
#pub fn append_file_from_builder_m {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}
  (path_bv: !$A.borrow(byte, lp, np), pm: int pm, content_b: $B.builder_v): write_result

implement append_file_from_builder_m(path_bv, pm, content_b) = let
  val @(content_arr, content_len) = $B.into_arr(content_b)
in
  if content_len >= 524288 then let
    val () = $A.free<byte>(content_arr)
  in WriteTooLarge() end
  else write_opened(file_open_m(path_bv, pm, $F.WriteOnly(), $F.AppendExisting(), 420),
                    content_arr, content_len)
end

(* ============================================================
   Ropes: text of any length (a module's .sats and .dats)
   ============================================================ *)

(* text-chunks (bats#368): a rope's text in arrays of the size it needs, not the builder's 524288 *)
#pub datavtype text_list(int) =
  | text_nil(0)
  | {k:nat}{lb:agz}{cap:pos}{n:nat | n <= cap; cap <= 524288}
    text_cons(k + 1) of ($A.arr(byte, lb, cap), int n, text_list(k))

(* The chunks of r, oldest first: the last is the builder's own array *)
#pub fn rope_text(r: $B.sized_rope): [k:nat] text_list(k)

implement rope_text(r) = let
  fun rev {a,b:nat} .<a>. (cs: $B.rope_sized_list(a), acc: text_list(b)): text_list(a + b) =
    case+ cs of
    | ~$B.rope_sized_nil() => acc
    | ~$B.rope_sized_cons(x, n, tl) => rev(tl, text_cons(x, n, acc))
in
  case+ r of
  | ~$B.SizedRope(cs, b) => let
      val @(last, last_len) = $B.into_arr(b)
    in rev(cs, text_cons(last, last_len, text_nil())) end
end

(* Frees the chunks *)
#pub fn text_list_free {k:nat} (cs: text_list(k)): void

implement text_list_free(cs) = let
  fun loop {k:nat} .<k>. (cs: text_list(k)): void =
    case+ cs of
    | ~text_nil() => ()
    | ~text_cons(x, _, tl) => let val () = $A.free<byte>(x) in loop(tl) end
in loop(cs) end

#pub fn rput(r: !$B.sized_rope, v: int): void

implement rput(r, v) = $B.sized_rope_put(r, $AR.low_byte(v))

#pub fn rbput {sn:nat} (r: !$B.sized_rope, s: string sn): void

implement rbput(r, s) = $B.sized_rope_bput(r, s)

(* v in decimal *)
#pub fn rput_int(r: !$B.sized_rope, v: int): void

implement rput_int(r, v) = let
  var b : $B.builder_v = $B.create()
  val () = put_int_v(b, v)
in $B.sized_rope_append(r, b) end

(* Whether a[0, m) and b[0, m) hold the same bytes, from j on *)
fun same_bytes {la,lb:agz}{na,nb:pos}{m:nat | m <= na; m <= nb}{j:nat | j <= m} .<m - j>.
  (a: !$A.borrow(byte, la, na), b: !$A.borrow(byte, lb, nb), m: int m, j: int j): bool =
  if j >= m then true
  else if $AR.eq_int_int(byte2int0($A.read<byte>(a, j)), byte2int0($A.read<byte>(b, j)))
  then same_bytes(a, b, m, j + 1)
  else false

(* Whether the next bytes of fd are the texts of cs, in order *)
fun fd_has_chunks {k:nat} .<k>. (fd: !$F.fd, cs: !text_list(k)): bool =
  case+ cs of
  | text_nil() => true
  | @text_cons(a, n, tl) =>
    if n <= 0 then let
      val r = fd_has_chunks(fd, tl)
      prval () = fold@(cs)
    in r end
    else let
      val buf = $A.alloc<byte>(n)
      val k = (case+ $F.file_read(fd, buf, n) of
        | ~$R.ok(k) => k | ~$R.err(_) => 0)
      val @(fz_f, bv_f) = $A.freeze<byte>(buf)
      val @(fz_a, bv_a) = $A.freeze<byte>(a)
      val eq = (if $AR.eq_int_int(k, n) then same_bytes(bv_f, bv_a, n, 0) else false): bool
      val () = $A.drop<byte>(fz_a, bv_a)
      val () = a := $A.thaw<byte>(fz_a)
      val () = $A.drop<byte>(fz_f, bv_f)
      val () = $A.free<byte>($A.thaw<byte>(fz_f))
      val r = (if eq then fd_has_chunks(fd, tl) else false): bool
      prval () = fold@(cs)
    in r end

(* Whether the file at path holds exactly the text of cs *)
#pub fn file_has_rope {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}{k:nat}
  (path_bv: !$A.borrow(byte, lp, np), pm: int pm, cs: !text_list(k)): bool

implement file_has_rope (path_bv, pm, cs) =
  case+ file_open_m(path_bv, pm, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(fd) => let
      val same = fd_has_chunks(fd, cs)
      (* and nothing after them *)
      val one = $A.alloc<byte>(1)
      val more = (case+ $F.file_read(fd, one, 1) of
        | ~$R.ok(k) => k > 0 | ~$R.err(_) => true): bool
      val () = $A.free<byte>(one)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in if same then ~more else false end
  | ~$R.err(_) => false

(* The texts of cs to fd, in order, the first error stopping it *)
fun fd_write_chunks {k:nat} .<k>. (fd: !$F.fd, cs: !text_list(k)): write_result =
  case+ cs of
  | text_nil() => Wrote()
  | @text_cons(a, n, tl) => let
      val w = (if n <= 0 then Wrote() else let
          val @(fz, bv) = $A.freeze<byte>(a)
          val @(left, right) = $A.borrow_split<byte>(fz, bv, n)
          val ok = (case+ $F.file_write(fd, left, n) of
            | ~$R.ok(_) => Wrote() | ~$R.err(e) => NotWritten(e)): write_result
          val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, left, right))
          val () = a := $A.thaw<byte>(fz)
        in ok end): write_result
      val r = (case+ w of
        | ~Wrote() => fd_write_chunks(fd, tl)
        | ~NotWritten(e) => NotWritten(e)
        | ~WriteTooLarge() => WriteTooLarge()): write_result
      prval () = fold@(cs)
    in r end

(* The text of cs written to the file at path (created, or truncated):
   written and closed, or why not (a file that cannot be opened, written
   or closed) *)
#pub fn write_file_from_rope {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}{k:nat}
  (path_bv: !$A.borrow(byte, lp, np), pm: int pm, cs: !text_list(k)): write_result

implement write_file_from_rope (path_bv, pm, cs) = let
  (* a .sats or .dats is written: what is kept of the names and digests of
     the files of build/ is no longer the files' *)
  val () = names_set_fresh(false)
in
  case+ file_open_m(path_bv, pm, $F.WriteOnly(), $F.CreateOrTruncate(), 420) of
  | ~$R.ok(fd) => let
      val w = fd_write_chunks(fd, cs)
      val c = $F.file_close(fd)
    in
      (case+ w of
       | ~Wrote() => (case+ c of | ~$R.ok(_) => Wrote() | ~$R.err(e) => NotWritten(e))
       | ~NotWritten(e) => let val () = $R.discard<int><$F.io_error>(c) in NotWritten(e) end
       | ~WriteTooLarge() => let val () = $R.discard<int><$F.io_error>(c) in WriteTooLarge() end)
    end
  | ~$R.err(e) => NotWritten(e)
end

(* ============================================================
   A file read whole (a module of any size)
   ============================================================ *)

(* The n bytes of a file, then a NUL (m = n + 1), in the one piece of an
   arena of its own; or what failed *)
#pub datavtype whole_file =
  | {la,l:agz}{m:pos}{n:nat | n < m}
    whole_ok of ($A.arena(byte, la, m, m, 1), $A.arrx(byte, l, m, la), int m, int n)
  | whole_err of $F.io_error

(* The file at the NUL-terminated path read whole: sized first, then
   read into a piece that holds it (a file that changes size meanwhile
   is EIO, one too large for an arena EFBIG) *)
#pub fn read_whole {lp:agz}{np:pos | np < 1048576}
  (path: !$A.borrow(byte, lp, np), plen: int np): whole_file

fn whole_of_open (opened: $R.result($F.fd, $F.io_error)): whole_file =
  case+ opened of
  | ~$R.err(e) => whole_err(e)
  | ~$R.ok(fd) =>
    (case+ $F.fd_size(fd) of
    | ~$R.err(e) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err(e) end
    | ~$R.ok(z) =>
      if z >= 268435455 then let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err($F.FileTooLarge()) end
      else (case+ $A.arena_create<byte>(z + 1) of
      | ~$A.arena_none() => let
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in whole_err($F.OutOfMemory()) end
      | ~$A.arena_some(ar) => let
          val p = $A.arena_alloc<byte>(ar, z + 1)
          val read_result = $F.file_read(fd, p, z + 1)
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in
          (* a failed read and a short read are distinct errors (manifest) *)
          case+ read_result of
          | ~$R.ok(k) =>
            if k = z then whole_ok(ar, p, z + 1, z)
            else let
              val () = $A.arena_return<byte>(ar, p)
              val () = $A.arena_destroy<byte>(ar)
            in whole_err($F.DeviceError()) end
          | ~$R.err(e) => let
              val () = $A.arena_return<byte>(ar, p)
              val () = $A.arena_destroy<byte>(ar)
            in whole_err(e) end
        end))

implement read_whole (path, plen) =
  whole_of_open(file_open_n(path, plen, $F.ReadOnly(), $F.OpenExisting(), 0))

#pub fn read_whole_m {lp:agz}{np:pos}{m:nat | m <= np; m <= 524288}
  (path: !$A.borrow(byte, lp, np), m: int m): whole_file

implement read_whole_m (path, m) =
  whole_of_open(file_open_m(path, m, $F.ReadOnly(), $F.OpenExisting(), 0))

(* Frees what read_whole read *)
#pub fn whole_free {la,l:agz}{m:pos}
  (ar: $A.arena(byte, la, m, m, 1), p: $A.arrx(byte, l, m, la)): void

implement whole_free (ar, p) = let
  val () = $A.arena_return<byte>(ar, p)
in $A.arena_destroy<byte>(ar) end

(* Why a TOML file did not give a document (manifest, toml-parse-whole): the file could not be read, or
   toml's parse_whole said the text does not fit (more than TOML_MAX_BUF bytes, or more than TOML_MAX_ENTRIES
   entries), each its own case, never a cut copy. Linear: matched with case+ and freed by toml_failure_free *)
#pub datavtype toml_failure =
  | Toml_unreadable of ($F.io_error)
  | Toml_too_many_bytes of ()
  | Toml_too_many_entries of ()

#pub fn toml_failure_free (f: toml_failure): void

implement toml_failure_free (f) =
  case+ f of
  | ~Toml_unreadable(_) => ()
  | ~Toml_too_many_bytes() => ()
  | ~Toml_too_many_entries() => ()

(* Reads a TOML file whole and parses it with parse_whole, a text over the parser's limits is its own failure (manifest) *)
#pub fn read_toml {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288} (pa: $A.arr(byte, lp, n), m: int m)
  : $R.result($T.toml_doc, toml_failure)

implement read_toml (pa, m) = let
  val @(fz_path, bv_path) = $A.freeze<byte>(pa)
  val whole = read_whole_m(bv_path, m)
  val () = $A.drop<byte>(fz_path, bv_path)
  val () = $A.free<byte>($A.thaw<byte>(fz_path))
in
  case+ whole of
  | ~whole_err(e) => $R.err(Toml_unreadable(e))
  | ~whole_ok(ar, piece, size, length) => let
      val @(fz_text, bv_text) = $A.freeze<byte>(piece)
      val parsed = $T.parse_whole(bv_text, length)
      val () = $A.drop<byte>(fz_text, bv_text)
      val () = whole_free(ar, $A.thaw<byte>(fz_text))
    in
      case+ parsed of
      | ~$T.Whole(doc) => $R.ok(doc)
      | ~$T.Too_many_bytes() => $R.err(Toml_too_many_bytes())
      | ~$T.Too_many_entries() => $R.err(Toml_too_many_entries())
    end
end

(* The ./bats.toml, read whole and parsed (manifest) *)
#pub fn read_manifest (): $R.result($T.toml_doc, toml_failure)

implement read_manifest () = let
  val @(manifest_path, manifest_path_len) = str_into_arr("bats.toml")
in read_toml(manifest_path, manifest_path_len) end

(* build/.sats_changed is touched BEFORE a .sats is written, so a bats
   killed between the two leaves the stamp ahead (every C is made again),
   never behind (a C built from the older .sats kept fresh). Where a .sats
   turns out to have only moved (check and test mode), the stamp is put
   back as it was: sats_stamp_save before the touch, and sats_stamp_end
   after the write, with back = true to restore it, false to keep the
   touched one. *)
#pub fn sats_stamp_save (): whole_file

implement sats_stamp_save () = let
  val @(pa, pal) = $B.into_arr(sats_stamp_path())
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val w = read_whole_m(bv_p, pal)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in w end

#pub fn sats_stamp_end (saved: whole_file, back: bool): void

implement sats_stamp_end (saved, back) =
  case+ saved of
  | ~whole_ok(ar, piece, m, n) => let
      val @(fz_c, bv_c) = $A.freeze<byte>(piece)
      val () = (if back then let
          var cb : $B.builder_v = $B.create()
          val () = copy_to_builder_v(bv_c, 0, n, m, cb)
          val @(pa, pal) = $B.into_arr(sats_stamp_path())
          val @(fz_p, bv_p) = $A.freeze<byte>(pa)
          (* said, and the build fails, if it cannot: the stamp then holds
             what it held or less, which no key's file names *)
          val () = (case+ write_settled(bv_p, pal, write_file_from_builder_m(bv_p, pal, cb)) of
            | ~Settled() => ()
            (* the stamp is left as it was or less, and nothing follows it *)
            | ~Failed() => ())
          val () = $A.drop<byte>(fz_p, bv_p)
        in $A.free<byte>($A.thaw<byte>(fz_p)) end else ())
      val () = $A.drop<byte>(fz_c, bv_c)
    in whole_free(ar, $A.thaw<byte>(fz_c)) end
  | ~whole_err(_) => (if back then let
        val @(pa, pl) = $B.into_arr(sats_stamp_path())
        val @(fz_p, bv_p) = $A.freeze<byte>(pa)
        val () = remove_output_m(bv_p, pl, pl)
        val () = $A.drop<byte>(fz_p, bv_p)
      in $A.free<byte>($A.thaw<byte>(fz_p)) end else ())


(* bv[0, n) as a builder *)
fn builder_of {l:agz}{nb:pos}{n:nat | n <= nb} (bv: !$A.borrow(byte, l, nb), n: int n): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, 0, n, n, b)
in b end

(* Writes b to the path when it differs, the .sats stamp first when stamp is set (stamp, write errors); b is consumed *)
fn write_changed_gen {sn:nat | sn < $B.BUILDER_CAP} (stamp: bool, path: string sn, b: $B.builder_v): file_changed = let
  val @(p, pl) = str_into_arr(path)
  val @(fz_p, bv_p) = $A.freeze<byte>(p)
  val @(ba, bl) = $B.into_arr(b)
  val @(fz_b, bv_b) = $A.freeze<byte>(ba)
  val same = file_has_bytes_m(bv_p, pl, bv_b, bl)
  val again = builder_of(bv_b, bl)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
  val wrote = (if same then let
      val () = $B.builder_free(again)
    in FileSame() end
    else (if (if stamp then touch_sats_stamp() = 0 else true) then
      (case+ write_settled(bv_p, pl, write_file_from_builder_m(bv_p, pl, again)) of
        | ~Settled() => FileWritten()
        | ~Failed() => FileNotWritten())
      else let
        val () = $B.builder_free(again)
      in FileNotWritten() end)): file_changed
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in wrote end

#pub fn write_changed {sn:nat | sn < $B.BUILDER_CAP} (path: string sn, b: $B.builder_v): file_changed

implement write_changed (path, b) = write_changed_gen(false, path, b)

(* write_changed for a .sats: the stamp first, like build.bats (stamp, write errors) *)
#pub fn write_sats_changed {sn:nat | sn < $B.BUILDER_CAP} (path: string sn, b: $B.builder_v): file_changed

implement write_sats_changed (path, b) = write_changed_gen(true, path, b)

(* The .dats of the .sats just written: written when that .sats is in place
   (sats_ok), else b is given back, so nothing follows a failed write *)
#pub fn dats_when {sn:nat | sn < $B.BUILDER_CAP} (sats_ok: bool, path: string sn, b: $B.builder_v): void

implement dats_when (sats_ok, path, b) =
  if sats_ok then let
    val _ = write_changed(path, b)
  in end
  else $B.builder_free(b)

(* The text of the shared implements of a module that has none: the same
   wherever its lines are, so a module that only moved is no change to the
   modules that staload it (keyword: share-instance) *)
#pub fn instances_none_text (): $B.builder_v

implement instances_none_text () = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "(* written by bats: no shared implements *)\n")
in b end

(* The shared implements of a module bats writes itself, at path under
   build/src/bats_instances: none, but there to staload (keyword:
   share-instance); written when its .sats is in place (sats_ok) *)
#pub fn instances_none {sn:nat | sn < $B.BUILDER_CAP} (sats_ok: bool, path: string sn): void

implement instances_none (sats_ok, path) =
  if ~sats_ok then ()
  else let
    var db : $B.builder_v = $B.create()
    val () = bput_v(db, "build/src/bats_instances")
    val () = put_char_v(db, 0)
    val @(da, dl) = $B.into_arr(db)
    val @(fz_d, bv_d) = $A.freeze<byte>(da)
    val () = $R.discard<int><$F.io_error>(file_mkdir_m(bv_d, dl, 493))
    val () = $A.drop<byte>(fz_d, bv_d)
    val () = $A.free<byte>($A.thaw<byte>(fz_d))
    val _ = write_changed(path, instances_none_text())
  in end


(* ============================================================
   A .sats that only moved: its declarations the same, at other lines
   ============================================================ *)

(* The byte of b at i, or ~1 outside b[0, n) *)
fn byte_at {l:agz}{m:pos}{n:nat | n < m}{i:int}
  (b: !$A.borrow(byte, l, m), n: int n, i: int i): int =
  if i < 0 then ~1
  else if i >= n then ~1
  else byte2int0($A.read<byte>(b, i))

(* i + k, at most n: k bytes on from i (k at least 1) *)
fn ahead {n:nat}{i:nat | i < n}{k:int | k >= 1}
  (n: int n, i: int i, k: int k): [j:int | i < j; j <= n] int j =
  if i + k <= n then i + k else n

(* Past the newlines of b from i *)
fun past_newlines {l:agz}{m:pos}{n:nat | n < m}{i:nat | i <= n} .<n - i>.
  (b: !$A.borrow(byte, l, m), n: int n, i: int i): [j:int | i <= j; j <= n] int j =
  if i >= n then i
  else if byte2int0($A.read<byte>(b, i)) = 10 then past_newlines(b, n, i + 1)
  else i

(* Whether a[i, an) and b[j, bn) are the same text once each run of
   newlines, in either, is taken as one newline *)
fun same_but_newline_runs
  {la,lb:agz}{ma,mb:pos}{an:nat | an < ma}{bn:nat | bn < mb}
  {i:nat | i <= an}{j:nat | j <= bn} .<an - i + bn - j>.
  (a: !$A.borrow(byte, la, ma), an: int an, i: int i,
   b: !$A.borrow(byte, lb, mb), bn: int bn, j: int j): bool =
  if i >= an then j >= bn
  else if j >= bn then false
  else let
    val x = byte2int0($A.read<byte>(a, i))
    val y = byte2int0($A.read<byte>(b, j))
  in
    if x <> y then false
    else if x = 10 then
      same_but_newline_runs(a, an, past_newlines(a, an, i + 1),
                            b, bn, past_newlines(b, bn, j + 1))
    else same_but_newline_runs(a, an, i + 1, b, bn, j + 1)
  end

(* Whether no newline of b[i, n) is part of a literal: none in a string
   literal (whose length it is part of) or a char literal, no C code
   (%{, whose text is not read here), and no literal or block comment
   left open at the end. A newline in a comment or between tokens is
   only where the next line starts. state: 0 in code, 1 in a line
   comment, 2 in ML comments depth deep, 3 in a string literal, 4 in a
   C comment. Where it cannot tell, it says no. *)
fun newlines_between_tokens {l:agz}{m:pos}{n:nat | n < m}{i:nat | i <= n} .<n - i>.
  (b: !$A.borrow(byte, l, m), n: int n, i: int i, state: int, depth: int): bool =
  if i >= n then (state = 0 || state = 1)
  else let
    val c = byte2int0($A.read<byte>(b, i))
    val d = byte_at(b, n, i + 1)
  in
    if state = 1 then
      newlines_between_tokens(b, n, i + 1, (if c = 10 then 0 else 1), 0)
    else if state = 2 then
      (if c = 40 && d = 42 then newlines_between_tokens(b, n, ahead(n, i, 2), 2, depth + 1)
       else if c = 42 && d = 41 then
         newlines_between_tokens(b, n, ahead(n, i, 2), (if depth <= 1 then 0 else 2), depth - 1)
       else newlines_between_tokens(b, n, i + 1, 2, depth))
    else if state = 3 then
      (if c = 10 then false
       else if c = 92 then (if d = 10 then false else if d < 0 then false
         else newlines_between_tokens(b, n, ahead(n, i, 2), 3, 0))
       else if c = 34 then newlines_between_tokens(b, n, i + 1, 0, 0)
       else newlines_between_tokens(b, n, i + 1, 3, 0))
    else if state = 4 then
      (if c = 42 && d = 47 then newlines_between_tokens(b, n, ahead(n, i, 2), 0, 0)
       else newlines_between_tokens(b, n, i + 1, 4, 0))
    else if c = 34 then newlines_between_tokens(b, n, i + 1, 3, 0)
    else if c = 47 && d = 47 then newlines_between_tokens(b, n, ahead(n, i, 2), 1, 0)
    else if c = 47 && d = 42 then newlines_between_tokens(b, n, ahead(n, i, 2), 4, 0)
    else if c = 40 && d = 42 then newlines_between_tokens(b, n, ahead(n, i, 2), 2, 1)
    else if c = 37 && d = 123 then false
    else if c = 39 then let
      val e = byte_at(b, n, i + 2)
      val f = byte_at(b, n, i + 3)
    in
      if d = 10 || e = 10 || f = 10 then false
      (* '\x': an escape, closed at once, or not read here *)
      else if d = 92 then (if f = 39 then newlines_between_tokens(b, n, ahead(n, i, 4), 0, 0)
                           else false)
      (* 'x' *)
      else if e = 39 then newlines_between_tokens(b, n, ahead(n, i, 3), 0, 0)
      (* a quote before a tuple, record or list: '( '{ '[ *)
      else newlines_between_tokens(b, n, i + 1, 0, 0)
    end
    else newlines_between_tokens(b, n, i + 1, 0, 0)
  end

(* Whether a module's .sats, before (as it was read before it was
   written again) and now at path, has only moved: the same text but
   for how many newlines are in each run of them, none of them in a
   literal. A private declaration added, removed or changed moves the
   #pub ones after it to other lines (its lines are kept blank, so
   patsopt's line numbers stay those of the .bats), and that changes
   nothing a module that staloads the .sats is checked against. *)
#pub fn sats_moved {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}
  (before: whole_file, path: !$A.borrow(byte, lp, np), pm: int pm): bool

implement sats_moved (before, path, pm) =
  case+ before of
  | ~whole_err(_) => false
  | ~whole_ok(ar0, p0, m0, n0) =>
    (case+ read_whole_m(path, pm) of
    | ~whole_err(_) => let
        val () = whole_free(ar0, p0)
      in false end
    | ~whole_ok(ar1, p1, m1, n1) => let
        val @(fz0, bv0) = $A.freeze<byte>(p0)
        val @(fz1, bv1) = $A.freeze<byte>(p1)
        val moved = (if ~same_but_newline_runs(bv0, n0, 0, bv1, n1, 0) then false
          else if ~newlines_between_tokens(bv0, n0, 0, 0, 0) then false
          else newlines_between_tokens(bv1, n1, 0, 0, 0)): bool
        val () = $A.drop<byte>(fz0, bv0)
        val () = whole_free(ar0, $A.thaw<byte>(fz0))
        val () = $A.drop<byte>(fz1, bv1)
        val () = whole_free(ar1, $A.thaw<byte>(fz1))
      in moved end)

(* ---- The check memo's entries (bats#267, item 3) ----

   In check and test mode a module's C is the record that it type-checked,
   and what that rests on is every file patsopt read for it (cache.bats
   lists them, from patsopt --depgen). Each is digested here as the other
   digests are, a size and then a sha256, never a time, except that a
   .sats is digested as its interface: its bytes with each run of line
   feeds taken as one line feed, the equivalence sats_moved uses for a
   .sats that only moved, so a declaration added before a module's #pub
   ones (a static test's snippet) changes no module that staloads it. A
   .sats's "size" is the length of that text, so it is still a negative
   only: a different length is a different interface. *)

(* Whether the NUL-terminated path ends in ".sats" *)
fn is_sats_path {lp:agz}{n:pos}{m:nat | m <= n} (p: !$A.borrow(byte, lp, n), m: int m): bool = let
  val z = find_null_bv_from(p, 0, m)
in
  z >= 5 && peek(p, z - 5, m) = 46 && peek(p, z - 4, m) = 115
  && peek(p, z - 3, m) = 97 && peek(p, z - 2, m) = 116
  && peek(p, z - 1, m) = 115
end

(* Whether the NUL-terminated path is a module's shared implements
   (bats_instances/<name>.dats). They are bodies, instantiated in the C of
   each module that staloads them with their lines ($mylocation), so they
   are digested by their bytes, as any .dats (keyword: share-instance) *)
fn is_instances_path {lp:agz}{n:pos}{m:nat | m <= n} (p: !$A.borrow(byte, lp, n), m: int m): bool = let
  val bs = find_basename_start(p, 0, m, ~1)
  var c = @[char][15]('b', 'a', 't', 's', '_', 'i', 'n', 's', 't', 'a', 'n', 'c', 'e', 's', '/')
in if bs < 15 then false else lit_at(p, bs - 15, m, c, 15) end

(* src[i, k) written to dst from j without the line feeds that follow a
   line feed (prev is the byte before src[i], 0 at the start of a file);
   how many bytes were written *)
fun _collapse_lines {la,lb:agz}{k:nat | k <= 65536}{i:nat | i <= k}{j:nat | j <= i} .<k - i>.
  (src: !$A.arr(byte, la, 65536), dst: !$A.arr(byte, lb, 65536),
   k: int k, i: int i, j: int j, prev: int, squeeze: bool): [r:nat | r <= k] int r =
  if i >= k then j
  else let
    val b = peek_arr(src, i, 65536)
  in
    if squeeze && b = 10 && prev = 10 then _collapse_lines(src, dst, k, i + 1, j, b, squeeze)
    else let
      val () = poke_arr(dst, j, 65536, b)
    in _collapse_lines(src, dst, k, i + 1, j + 1, b, squeeze) end
  end

(* The interface of the r bytes left of fd, a chunk at a time, fed to c;
   len is the length so far, and the length of all of it is the answer *)
fun _interface_chunks {lb,lc:agz}{r:int} .<max(r, 0)>.
  (fd: !$F.fd, buf: !$A.arr(byte, lb, 65536), out: !$A.arr(byte, lc, 65536),
   c: !$SHA.proved_ctx, r: int r, prev: int, len: int, squeeze: bool): int =
  if r <= 0 then len
  else let
    val k = (case+ $F.file_read(fd, buf, 65536) of
      | ~$R.ok(k) => k | ~$R.err(_) => 0): [k:nat | k <= 65536] int k
    val m = _collapse_lines(buf, out, k, 0, 0, prev, squeeze)
    val () = $SHA.proved_update(c, out, m)
    val last = (if k > 0 then peek_arr(buf, k - 1, 65536) else prev): int
  in
    if k <= 0 then len else _interface_chunks(fd, buf, out, c, r - k, last, len + m, squeeze)
  end

(* The length of the interface of the file at p, or its sha256, appended
   to b (the length when want_hash is false); false when it cannot be
   opened. squeeze: each run of line feeds is taken as one. *)
fn interface_digest {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, b: !$B.builder_v >> $B.builder_v, want_hash: bool,
   squeeze: bool): bool =
  case+ file_open_m(p, m, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(fd) => let
      val buf = $A.alloc<byte>(65536)
      val out = $A.alloc<byte>(65536)
      val c = $SHA.proved_init()
      val size = (case+ $F.fd_size(fd) of
        | ~$R.ok(s) => s | ~$R.err(_) => 0): [s:nat] int s
      (* a tag first: the text was squeezed (C) or is as it is (R), so
         the digest of one is never that of the other *)
      val () = poke_arr(out, 0, 65536, (if squeeze then 67 else 82))
      val () = $SHA.proved_update(c, out, 1)
      val len = _interface_chunks(fd, buf, out, c, size, 0, 1, squeeze)
      val () = $A.free<byte>(buf)
      val () = $A.free<byte>(out)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      val hex = $A.alloc<byte>(64)
      val () = $SHA.proved_finish(c, hex)
      val @(fh, bh) = $A.freeze<byte>(hex)
      val () = (if want_hash then copy_to_builder_v(bh, 0, 64, 64, b) else put_int_v(b, len))
      val () = $A.drop<byte>(fh, bh)
      val () = $A.free<byte>($A.thaw<byte>(fh))
    in true end
  | ~$R.err(_) => false

(* Whether the .sats at p only has line feeds that may be squeezed (none
   in a literal, as sats_moved asks), so that a run of them more or fewer
   is no change; false when it cannot be read *)
fn squeezable {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288} (p: !$A.borrow(byte, lp, n), m: int m): bool =
  case+ read_whole_m(p, m) of
  | ~whole_err(_) => false
  | ~whole_ok(ar, piece, m, n) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val ok = newlines_between_tokens(bv, n, 0, 0, 0)
      val () = $A.drop<byte>(fz, bv)
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in ok end

(* The interface of the .sats at p: squeezed when sats_moved would take
   a run of line feeds more or fewer for a move, else as it is *)
fn interface_scan {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, b: !$B.builder_v >> $B.builder_v, want_hash: bool): bool = let
  val squeeze = squeezable(p, m)
in interface_digest(p, m, b, want_hash, squeeze) end

(* The size line of one file of a closure: its size, or a .sats's
   interface length; false when it cannot be read *)
fn memo_size_raw {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, out: !$B.builder_v >> $B.builder_v): bool = let
  val ok = (if is_sats_path(p, m) then interface_scan(p, m, out, false)
    else let
      val z = size_of_file(p, m)
      val () = put_int_v(out, z)
    in z >= 0 end): bool
  val () = put_char_v(out, 10)
in ok end

(* The hash line of one file of a closure: its sha256, or a .sats's
   interface's *)
fn memo_hash_raw {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, out: !$B.builder_v >> $B.builder_v): bool = let
  val ok = (if is_sats_path(p, m) then interface_scan(p, m, out, true)
    else put_file_sha256_m(p, m, out)): bool
  val () = put_char_v(out, 10)
in ok end


(* ---- Digests kept for a pass ----

   A staloaded dependency's .dats and the .sats of the project are in the
   closure of many modules, and digesting one (a sha256 of a few hundred
   kilobytes, or a scan for its interface) for each of them was most of
   what a no-change check cost over main's. The digest of such a file is
   kept in memory for the pass, in one table of this process, not in a file
   each (an unchanged check of a project of quire's size read about 5,000
   small files for them, an open each: bats#311). Only a .sats, a module's
   shared implements and the files under build/bats_modules are kept; a
   module's own .dats is hashed where it is needed.

   The table is one array of 1 MiB of entries and one of 16384 ints, the
   slots of an open-addressing index. An entry is the file's path, a line
   feed, the size line and the hash line (each ends with its line feed, the
   hash line is 64 hex digits and its line feed), the text memo_size_raw and
   memo_hash_raw make; a slot holds an entry's offset plus one, 0 being
   empty. A file is looked up by the full path, compared byte for byte, so
   a slot that holds another path is passed over. The table is emptied
   (digests_forget) wherever the names are listed again (names_digest in
   cache.bats), which is after anything that writes a .sats or a .dats of
   the project (names_fresh is made false by touch_sats_stamp,
   write_file_from_rope, cache_swap and prune_orphans), so an entry is never
   older than the file it digests within a run, and it lives in the memory
   of one process, so none outlives a run. A table that is full keeps no
   more: those files are digested each time, as before.

   What is proved is every read and write of the two arrays by its index
   (an entry is read only inside the first u bytes, which are the bytes
   written, and u is at most the array's size), that every slot is within
   [0, u] (the slots are array's iarr, bounded by ALLIN: dg_insert widens
   the bound to the new u before it writes u + 1), and the termination of
   every loop. *)

(* Whether p begins with "build/bats_modules/" *)
fn in_modules {lp:agz}{n:pos}{m:nat | m <= n} (p: !$A.borrow(byte, lp, n), m: int m): bool = let
  fun same {lp:agz}{n:pos | 19 <= n}{i:nat | i <= 19} .<19 - i>.
    (p: !$A.borrow(byte, lp, n), s: string 19, i: int i): bool =
    if i >= 19 then true
    else if byte2int0($A.read<byte>(p, i)) = char2int0(string_get_at(s, i)) then same(p, s, i + 1)
    else false
in if m >= 19 then same(p, "build/bats_modules/", 0) else false end

fn digest_kept {lp:agz}{n:pos}{m:nat | m <= n} (p: !$A.borrow(byte, lp, n), m: int m): bool =
  if is_sats_path(p, m) then true
  else if is_instances_path(p, m) then true
  else in_modules(p, m)

datavtype digest_table =
  | table_none of ()
  | {li,lt:agz}{u:nat | u <= 1048576}{cs:$A.cells}
    table_some of ($A.CLEN(cs, 16384), $A.ALLIN(cs, 0, u) | $A.iarr(li, 16384, cs), $A.arr(byte, lt, 1048576), int u)

val g_digests = ref<digest_table>(table_none())

fn table_free (t: digest_table): void =
  case+ t of
  | ~table_none() => ()
  | ~table_some(_, _ | ix, tx, _) => let
      val () = $A.iarr_free(ix)
    in $A.free<byte>(tx) end

(* Forgets every digest kept: the next ones are made from the files *)
#pub fn digests_forget (): void

implement digests_forget () = let
  var taken : digest_table = table_none()
  val () = ref_exch_elt<digest_table>(g_digests, taken)
in table_free(taken) end

(* The length of the NUL-terminated path in p, at most 524272 *)
fn path_length {lp:agz}{n:pos}{m:nat | m <= n} (p: !$A.borrow(byte, lp, n), m: int m): [k:nat | k <= 524272; k <= m] int k = let
  val z = nul_within(p, 0, m)
in (if z <= 524272 then z else 524272) end

(* The slot at which the path p[0, stop) starts being looked for: its hash,
   below 16384, h being the hash so far *)
fun dg_hash {lp:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m}{h:nat | h < 16384} .<m - i>.
  (p: !$A.borrow(byte, lp, n), i: int i, stop: int, h: int h, m: int m): [r:nat | r < 16384] int r =
  if i >= m then h
  else if i >= stop then h
  else dg_hash(p, i + 1, stop, nmod(h * 31 + $AR.low_byte(byte2int0($A.read<byte>(p, i))), 16384), m)

(* The offset kept in slot s: an entry's offset plus one, or 0 for an empty
   slot *)
fn slot_read {li:agz}{s:nat | s < 16384}{u:nat | u <= 1048576}{cs:$A.cells}
  (pf: $A.ALLIN(cs, 0, u) | ix: !$A.iarr(li, 16384, cs), s: int s): [r:nat | r <= u] int r =
  $A.iarr_get_in(pf | ix, s)

(* A fresh table's slots, all 0, are within [0, 0] *)
prfn slots_zero {cs:$A.cells}{n:nat} (zeros: $A.ZEROS(cs, n)): $A.ALLIN(cs, 0, 0) =
  $A.allin_zeros{cs}{0,0}{n}(zeros)

(* Whether p[i, k) is tx[off + i, off + k) *)
fun bytes_equal {lp,lt:agz}{n:pos}{k:nat | k <= 524272; k <= n}{u:nat | u <= 1048576}{off:nat | off + k < u}{i:nat | i <= k} .<k - i>.
  (p: !$A.borrow(byte, lp, n), tx: !$A.borrow(byte, lt, 1048576),
   off: int off, i: int i, k: int k, u: int u): bool =
  if i >= k then true
  else if byte2int0($A.read<byte>(p, i)) = byte2int0($A.read<byte>(tx, off + i))
  then bytes_equal(p, tx, off, i + 1, k, u)
  else false

(* Whether the entry at off, in the first u bytes of tx, is the path p[0, k) *)
fn entry_is {lp,lt:agz}{n:pos}{k:nat | k <= 524272; k <= n}{u:nat | u <= 1048576}{off:nat | off <= u}
  (p: !$A.borrow(byte, lp, n), k: int k, tx: !$A.borrow(byte, lt, 1048576),
   off: int off, u: int u): bool =
  if off + k + 1 > u then false
  else if bytes_equal(p, tx, off, 0, k, u) then byte2int0($A.read<byte>(tx, off + k)) = 10
  else false

(* The offset of the entry for p[0, k), or ~1 when there is none, looking
   from slot s and at most fuel slots on; an empty slot ends the look *)
fun dg_find {lp,li,lt:agz}{n:pos}{k:nat | k <= 524272; k <= n}{u:nat | u <= 1048576}{cs:$A.cells}{s:nat | s < 16384}{f:nat} .<f>.
  (pf: $A.ALLIN(cs, 0, u) | p: !$A.borrow(byte, lp, n), k: int k, ix: !$A.iarr(li, 16384, cs),
   tx: !$A.borrow(byte, lt, 1048576), u: int u, s: int s, fuel: int f)
  : [r:int | ~1 <= r; r <= u] int r =
  if fuel <= 0 then ~1
  else let
    val v = slot_read(pf | ix, s)
  in
    if v <= 0 then ~1
    else if entry_is(p, k, tx, v - 1, u) then v - 1
    else dg_find(pf | p, k, ix, tx, u, nmod(s + 1, 16384), fuel - 1)
  end

(* The first empty slot from s on, or ~1 when fuel slots are all taken *)
fun dg_empty {li:agz}{u:nat | u <= 1048576}{cs:$A.cells}{s:nat | s < 16384}{f:nat} .<f>.
  (pf: $A.ALLIN(cs, 0, u) | ix: !$A.iarr(li, 16384, cs), s: int s, fuel: int f): [r:int | ~1 <= r; r < 16384] int r =
  if fuel <= 0 then ~1
  else if slot_read(pf | ix, s) <= 0 then s
  else dg_empty(pf | ix, nmod(s + 1, 16384), fuel - 1)

(* The first line feed of tx[i, u), or u *)
fun lf_from {lt:agz}{u:nat | u <= 1048576}{i:nat | i <= u} .<u - i>.
  (tx: !$A.borrow(byte, lt, 1048576), i: int i, u: int u): [r:nat | i <= r; r <= u] int r =
  if i >= u then i
  else if byte2int0($A.read<byte>(tx, i)) = 10 then i
  else lf_from(tx, i + 1, u)

(* Where the size line (hashes false) or the hash line of the entry at off,
   whose path has k bytes, lies in tx: true and its first byte and the one
   after its line feed; false when the entry is not whole *)
fn dg_span {lt:agz}{k:nat | k <= 524272}{u:nat | u <= 1048576}{off:nat | off <= u}
  (tx: !$A.borrow(byte, lt, 1048576), off: int off, k: int k, u: int u, hashes: bool)
  : [a,b:int] @(bool, int a, int b) = let
  val s = off + k + 1
in
  if s > u then @(false, 0, 0)
  else let
    val e = lf_from(tx, s, u)
  in
    if e + 66 > u then @(false, 0, 0)
    else if hashes then @(true, e + 1, e + 66)
    else @(true, s, e + 1)
  end
end

(* src[base + i, base + k) written to tx from u + i on *)
fun blit {lt,ls:agz}{n:pos}{m:nat | m <= n}{u:nat}{base:int}{k:nat | u + k <= 1048576}{i:nat | i <= k} .<k - i>.
  (tx: !$A.arr(byte, lt, 1048576), u: int u, src: !$A.borrow(byte, ls, n), n: int m,
   base: int base, i: int i, k: int k): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(tx, u + i, int2byte0(peek(src, base + i, n)))
  in blit(tx, u, src, n, base, i + 1, k) end

(* Whether sb[i, sl) is digits and then the line feed that ends it: a size line *)
fun size_line_shaped {ls:agz}{ns:pos}{sl:nat | sl <= ns}{i:nat | i <= sl} .<sl - i>.
  (sb: !$A.borrow(byte, ls, ns), sl: int sl, i: int i): bool =
  if i >= sl then false
  else if i + 1 = sl then byte2int0($A.read<byte>(sb, i)) = 10
  else let
    val c = byte2int0($A.read<byte>(sb, i))
  in
    if c >= 48 then (if c <= 57 then size_line_shaped(sb, sl, i + 1) else false) else false
  end

(* The entry p[0, k), a line feed, sb[0, sl) and hb[0, hl) put in the table
   that holds u bytes and indexes from slot s: the slots and the bytes it
   holds then. Not put (u again) when both is false, when the lines are not
   a size line and a hash line, when the entry does not fit or when no slot
   is free. *)
fn dg_insert {lp,li,lt,ls,lh:agz}{n,ns,nh:pos}{k:nat | k <= 524272; k <= n}{u:nat | u <= 1048576}{cs:$A.cells}{s:nat | s < 16384}
  {sl,hl:nat | sl <= ns; hl <= nh; sl <= 524288; hl <= 524288}
  (pl: $A.CLEN(cs, 16384), pa: $A.ALLIN(cs, 0, u) |
   both: bool, p: !$A.borrow(byte, lp, n), k: int k, ix: $A.iarr(li, 16384, cs),
   tx: !$A.arr(byte, lt, 1048576), u: int u, s: int s,
   sb: !$A.borrow(byte, ls, ns), sl: int sl, hb: !$A.borrow(byte, lh, nh), hl: int hl)
  : [u2:nat | u2 <= 1048576][cs2:$A.cells]
    ($A.CLEN(cs2, 16384), $A.ALLIN(cs2, 0, u2) | @($A.iarr(li, 16384, cs2), int u2)) =
  if ~both then (pl, pa | @(ix, u))
  else if hl <> 65 then (pl, pa | @(ix, u))
  else if sl > 24 then (pl, pa | @(ix, u))
  else if ~size_line_shaped(sb, sl, 0) then (pl, pa | @(ix, u))
  else if u + k + 1 + sl + hl > 1048576 then (pl, pa | @(ix, u))
  else let
    val slot = dg_empty(pa | ix, s, 16384)
  in
    if slot < 0 then (pl, pa | @(ix, u))
    else let
      val () = blit(tx, u, p, k, 0, 0, k)
      val () = $A.set<byte>(tx, u + k, int2byte0(10))
      val () = blit(tx, u + k + 1, sb, sl, 0, 0, sl)
      val () = blit(tx, u + k + 1 + sl, hb, hl, 0, 0, hl)
      prval wide = $A.allin_widen{cs}{0,u,0,u + k + 1 + sl + hl}{16384}(pa, pl)
      val (set | ix2) = $A.iarr_set(ix, slot, u + 1)
      prval pa2 = $A.allin_setc(wide, set)
      prval pl2 = $A.setc_len(set, pl)
    in (pl2, pa2 | @(ix2, u + k + 1 + sl + hl)) end
  end

(* Digests p, appends the line asked for to out and, when both lines could
   be made, puts them in the table: false when p cannot be read; the bytes
   the table holds then *)
fn digest_miss {lp,li,lt:agz}{n:pos}{m:nat | m <= n; m <= 524288}{k:nat | k <= 524272; k <= n}{u:nat | u <= 1048576}{cs:$A.cells}{s:nat | s < 16384}
  (pl: $A.CLEN(cs, 16384), pa: $A.ALLIN(cs, 0, u) |
   p: !$A.borrow(byte, lp, n), m: int m, k: int k, ix: $A.iarr(li, 16384, cs),
   tx: !$A.arr(byte, lt, 1048576), u: int u, s: int s, hashes: bool,
   out: !$B.builder_v >> $B.builder_v)
  : [u2:nat | u2 <= 1048576][cs2:$A.cells]
    ($A.CLEN(cs2, 16384), $A.ALLIN(cs2, 0, u2) | @(bool, $A.iarr(li, 16384, cs2), int u2)) = let
  var sb : $B.builder_v = $B.create()
  var hb : $B.builder_v = $B.create()
  (* -v says each file really hashed (digest keyword) *)
  val () = (if is_verbose() then let
      val () = print! ("  ~ digested ")
      val () = print_borrow(p, 0, k, m)
    in print_newline() end else ())
  val a = memo_size_raw(p, m, sb)
  val b = memo_hash_raw(p, m, hb)
  val both = (a && b): bool
  val @(sa, sl) = $B.into_arr(sb)
  val @(fz_s, bv_s) = $A.freeze<byte>(sa)
  val @(ha, hl) = $B.into_arr(hb)
  val @(fz_h, bv_h) = $A.freeze<byte>(ha)
  val (pl2, pa2 | @(ix2, u2)) = dg_insert(pl, pa | both, p, k, ix, tx, u, s, bv_s, sl, bv_h, hl)
  val () = (if hashes then copy_to_builder_v(bv_h, 0, hl, hl, out)
            else copy_to_builder_v(bv_s, 0, sl, sl, out))
  val () = $A.drop<byte>(fz_h, bv_h)
  val () = $A.free<byte>($A.thaw<byte>(fz_h))
  val () = $A.drop<byte>(fz_s, bv_s)
  val () = $A.free<byte>($A.thaw<byte>(fz_s))
in (pl2, pa2 | @(both, ix2, u2)) end

(* The kept size line (hashes false) or hash line of p, appended to out,
   each with its line feed: made and kept when none is kept; false when p
   cannot be read *)
fn digest_entry {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, hashes: bool, out: !$B.builder_v >> $B.builder_v): bool = let
  var taken : digest_table = table_none()
  val () = ref_exch_elt<digest_table>(g_digests, taken)
  val (pl, pa | @(ix, tx, u)) = (case+ taken of
    | ~table_none() => let
        val (len, zeros | fresh_ix) = $A.iarr_alloc(16384)
        val fresh_tx = $A.alloc<byte>(1048576)
      in (len, slots_zero(zeros) | @(fresh_ix, fresh_tx, 0)) end
    | ~table_some(pl, pa | ix, tx, u) => (pl, pa | @(ix, tx, u)))
    : [li,lt:agz][u:nat | u <= 1048576][cs:$A.cells]
      ($A.CLEN(cs, 16384), $A.ALLIN(cs, 0, u) | @($A.iarr(li, 16384, cs), $A.arr(byte, lt, 1048576), int u))
  val k = path_length(p, m)
  val start = dg_hash(p, 0, k, 0, m)
  val @(fz_x, bv_x) = $A.freeze<byte>(tx)
  val off = dg_find(pa | p, k, ix, bv_x, u, start, 16384)
  val span = (if off >= 0 then dg_span(bv_x, off, k, u, hashes) else @(false, 0, 0)): [a,b:int] @(bool, int a, int b)
  val @(hit, first, past) = span
  val () = (if hit then copy_to_builder_v(bv_x, first, past, 1048576, out) else ())
  val () = $A.drop<byte>(fz_x, bv_x)
  val tx1 = $A.thaw<byte>(fz_x)
  val (pl2, pa2 | @(ok, ix2, u2)) = (if hit then (pl, pa | @(true, ix, u))
    else digest_miss(pl, pa | p, m, k, ix, tx1, u, start, hashes, out))
    : [li2:agz][u2:nat | u2 <= 1048576][cs2:$A.cells]
      ($A.CLEN(cs2, 16384), $A.ALLIN(cs2, 0, u2) | @(bool, $A.iarr(li2, 16384, cs2), int u2))
  var back : digest_table = table_some(pl2, pa2 | ix2, tx1, u2)
  val () = ref_exch_elt<digest_table>(g_digests, back)
  val () = table_free(back)
in ok end

(* The size line of one file of a closure: its size, or a .sats's
   interface length; false when it cannot be read *)
#pub fn memo_entry_size {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, out: !$B.builder_v >> $B.builder_v): bool

implement memo_entry_size(p, m, out) =
  if ~digest_kept(p, m) then memo_size_raw(p, m, out)
  else digest_entry(p, m, false, out)

(* The hash line of one file of a closure: its sha256, or a .sats's
   interface's *)
#pub fn memo_entry_hash {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, out: !$B.builder_v >> $B.builder_v): bool

implement memo_entry_hash(p, m, out) =
  if ~digest_kept(p, m) then memo_hash_raw(p, m, out)
  else digest_entry(p, m, true, out)

(* Size and hash line of a file kept in the run's table whatever its name, a C or a header (digest keyword, bats#398) *)
#pub fn kept_size {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, out: !$B.builder_v >> $B.builder_v): bool

implement kept_size(p, m, out) = digest_entry(p, m, false, out)

#pub fn kept_hash {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, out: !$B.builder_v >> $B.builder_v): bool

implement kept_hash(p, m, out) = digest_entry(p, m, true, out)

(* Whether the file at path_bv begins with bv[0, len) *)
#pub fn file_starts_with {lp:agz}{lb:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}{nb:pos}{len:nat | len <= nb; len <= 524288}
  (path_bv: !$A.borrow(byte, lp, np), pm: int pm, bv: !$A.borrow(byte, lb, nb), len: int len): bool

implement file_starts_with(path_bv, pm, bv, len) = file_has_prefix(path_bv, pm, bv, len)

(* Whether the environment variable name is set to anything but "0" *)
fn env_flag_on {sn:nat | sn < $B.BUILDER_CAP} (name: string sn): bool = let
  var b : $B.builder_v = $B.create()
  val set = env_value(name, b)
  val @(a, k) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val zero = (k = 1 && peek(bv, 0, k) = 48): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in set && ~zero end

(* BATS_COLD: set to anything but "0", or --cold: the check memo is
   ignored (and written again) *)
#pub fn is_cold (): bool

implement is_cold () = if !g_cold then true else env_flag_on("BATS_COLD")

(* BATS_ORPHAN_ERROR: set to anything but "0": an implement of another package's template that the
   orphan rule refuses is an error, as it is a warning without it (overrides.md, bats#565) *)
#pub fn is_orphan_error (): bool

implement is_orphan_error () = env_flag_on("BATS_ORPHAN_ERROR")


(* s and its NUL in the builder's own array, and their number: a path to open, test or hash (the *_m functions) *)
#pub fn str_into_arr {sn:nat} (s: string sn)
  : [n:nat | n <= $B.BUILDER_CAP][cap:pos | n <= cap; cap <= $B.BUILDER_CAP][l:agz] @($A.arr(byte, l, cap), int n)

implement str_into_arr(s) = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, s)
  val () = put_char_v(b, 0)
  val @(a, k) = $B.into_arr(b)
in @(a, k) end

(* ============================================================
   String constant builders
   ============================================================ *)

#pub fn make_bats_toml {l:agz}{n:pos | n >= 9}
  (buf: !$A.arr(byte, l, n)): void

implement make_bats_toml(buf) =
  let
    val () = $A.write_byte(buf, 0, 98)
    val () = $A.write_byte(buf, 1, 97)
    val () = $A.write_byte(buf, 2, 116)
    val () = $A.write_byte(buf, 3, 115)
    val () = $A.write_byte(buf, 4, 46)
    val () = $A.write_byte(buf, 5, 116)
    val () = $A.write_byte(buf, 6, 111)
    val () = $A.write_byte(buf, 7, 109)
    val () = $A.write_byte(buf, 8, 108)
  in end

#pub fn make_src_bin {l:agz}{n:pos | n >= 7}
  (buf: !$A.arr(byte, l, n)): void

implement make_src_bin(buf) =
  let
    val () = $A.write_byte(buf, 0, 115)
    val () = $A.write_byte(buf, 1, 114)
    val () = $A.write_byte(buf, 2, 99)
    val () = $A.write_byte(buf, 3, 47)
    val () = $A.write_byte(buf, 4, 98)
    val () = $A.write_byte(buf, 5, 105)
    val () = $A.write_byte(buf, 6, 110)
  in end

#pub fn make_package {l:agz}{n:pos | n >= 7}
  (buf: !$A.arr(byte, l, n)): void

implement make_package(buf) =
  let
    val () = $A.write_byte(buf, 0, 112)
    val () = $A.write_byte(buf, 1, 97)
    val () = $A.write_byte(buf, 2, 99)
    val () = $A.write_byte(buf, 3, 107)
    val () = $A.write_byte(buf, 4, 97)
    val () = $A.write_byte(buf, 5, 103)
    val () = $A.write_byte(buf, 6, 101)
  in end

#pub fn make_name {l:agz}{n:pos | n >= 4}
  (buf: !$A.arr(byte, l, n)): void

implement make_name(buf) =
  let
    val () = $A.write_byte(buf, 0, 110)
    val () = $A.write_byte(buf, 1, 97)
    val () = $A.write_byte(buf, 2, 109)
    val () = $A.write_byte(buf, 3, 101)
  in end

#pub fn make_kind {l:agz}{n:pos | n >= 4}
  (buf: !$A.arr(byte, l, n)): void

implement make_kind(buf) =
  let
    val () = $A.write_byte(buf, 0, 107)
    val () = $A.write_byte(buf, 1, 105)
    val () = $A.write_byte(buf, 2, 110)
    val () = $A.write_byte(buf, 3, 100)
  in end

(* ============================================================
   Argparse helpers
   ============================================================ *)

(* The number of NULs in buf[0, len) *)
#pub fn count_argc {l:agz}
  (buf: !$A.arr(byte, l, 4096), len: int): int

implement count_argc(buf, len) = let
  fun loop {l:agz}{j:nat | j <= 4096} .<4096 - j>.
    (buf: !$A.arr(byte, l, 4096), j: int j, len: int, count: int): int =
    if j >= 4096 then count
    else if j >= len then count
    else if $AR.eq_int_int(byte2int0($A.get<byte>(buf, j)), 0) then loop(buf, j + 1, len, count + 1)
    else loop(buf, j + 1, len, count)
in loop(buf, 0, len, 0) end


#pub fn ap_flag {tp:nat}{ac:nat | ac < 64}{nn,nh:pos | tp + nn + nh <= 8192; nn <= 1048576; nh <= 1048576}
  (p: $AP.parser(tp, ac), name: &(@[char][nn]), nn: int nn, sc: $R.option(int), help: &(@[char][nh]), nh: int nh
  ): @($AP.parser(tp + nn + nh, ac + 1), $AP.arg($AP.bool_val))

implement ap_flag(p, name, nn, sc, help, nh) = let
  val @(fzn, bvn) = $A.freeze<byte>($S.from_char_array(name, nn))
  val @(fzh, bvh) = $A.freeze<byte>($S.from_char_array(help, nh))
  val @(p2, h) = $AP.add_flag(p, bvn, nn, sc, bvh, nh)
  val () = $A.drop<byte>(fzn, bvn)
  val () = $A.free<byte>($A.thaw<byte>(fzn))
  val () = $A.drop<byte>(fzh, bvh)
  val () = $A.free<byte>($A.thaw<byte>(fzh))
in @(p2, h) end

#pub fn ap_string_opt {tp:nat}{ac:nat | ac < 64}{nn,nh:pos | tp + nn + nh <= 8192; nn <= 1048576; nh <= 1048576}
  (p: $AP.parser(tp, ac), name: &(@[char][nn]), nn: int nn, sc: $R.option(int), help: &(@[char][nh]), nh: int nh
  ): @($AP.parser(tp + nn + nh, ac + 1), $AP.arg($AP.string_val))

implement ap_string_opt(p, name, nn, sc, help, nh) = let
  val @(fzn, bvn) = $A.freeze<byte>($S.from_char_array(name, nn))
  val @(fzh, bvh) = $A.freeze<byte>($S.from_char_array(help, nh))
  val @(p2, h) = $AP.add_string(p, bvn, nn, sc, bvh, nh, false)
  val () = $A.drop<byte>(fzn, bvn)
  val () = $A.free<byte>($A.thaw<byte>(fzn))
  val () = $A.drop<byte>(fzh, bvh)
  val () = $A.free<byte>($A.thaw<byte>(fzh))
in @(p2, h) end

#pub fn ap_string_pos {tp:nat}{ac:nat | ac < 64}{nn,nh:pos | tp + nn + nh <= 8192; nn <= 1048576; nh <= 1048576}
  (p: $AP.parser(tp, ac), name: &(@[char][nn]), nn: int nn, help: &(@[char][nh]), nh: int nh
  ): @($AP.parser(tp + nn + nh, ac + 1), $AP.arg($AP.string_val))

implement ap_string_pos(p, name, nn, help, nh) = let
  val @(fzn, bvn) = $A.freeze<byte>($S.from_char_array(name, nn))
  val @(fzh, bvh) = $A.freeze<byte>($S.from_char_array(help, nh))
  val @(p2, h) = $AP.add_string(p, bvn, nn, $R.none(), bvh, nh, true)
  val () = $A.drop<byte>(fzn, bvn)
  val () = $A.free<byte>($A.thaw<byte>(fzn))
  val () = $A.drop<byte>(fzh, bvh)
  val () = $A.free<byte>($A.thaw<byte>(fzh))
in @(p2, h) end

(* Feeds the r bytes left of the file fd to c, a chunk at a time, until
   they are read or the file ends first *)
fun _hash_chunks {lb:agz}{r:int} .<max(r, 0)>.
  (fd: !$F.fd, buf: !$A.arr(byte, lb, 65536), c: !$SHA.proved_ctx, r: int r): void =
  if r <= 0 then ()
  else let
    val k = (case+ $F.file_read(fd, buf, 65536) of
      | ~$R.ok(k) => k | ~$R.err(_) => 0): [k:nat | k <= 65536] int k
    val () = $SHA.proved_update(c, buf, k)
  in if k <= 0 then () else _hash_chunks(fd, buf, c, r - k) end

(* Appends the sha256 of the file at the NUL-terminated path p to out,
   as 64 hex digits (Rust: sha256::sha256_hex), reading it in chunks so
   any size hashes; false when it cannot be opened *)
(* ... of the path in the first m bytes of an array of n (bats#327) *)
#pub fn put_file_sha256_m {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288}
  (p: !$A.borrow(byte, lp, n), m: int m, out: !$B.builder_v >> $B.builder_v): bool

implement put_file_sha256_m {lp}{n}{m} (p, m, out) =
  case+ file_open_m(p, m, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(afd) => let
      val buf = $A.alloc<byte>(65536)
      val c = $SHA.proved_init()
      val size = (case+ $F.fd_size(afd) of
        | ~$R.ok(s) => s | ~$R.err(_) => 0): [s:nat] int s
      val () = _hash_chunks(afd, buf, c, size)
      val () = $A.free<byte>(buf)
      val () = $R.discard<int><$F.io_error>($F.file_close(afd))
      val hex = $A.alloc<byte>(64)
      val () = $SHA.proved_finish(c, hex)
      val @(fh, bh) = $A.freeze<byte>(hex)
      val () = copy_to_builder_v(bh, 0, 64, 64, out)
      val () = $A.drop<byte>(fh, bh)
      val () = $A.free<byte>($A.thaw<byte>(fh))
    in true end
  | ~$R.err(_) => false

(* ============================================================
   Versions (Rust: version::Version)
   ============================================================ *)

(* The first '.' in [i, e), or e *)
fun find_dot {l:agz}{nb:pos}{n:nat | n <= nb}{i,e:int} .<max(e - i, 0)>.
  (b: !$A.borrow(byte, l, nb), i: int i, e: int e, n: int n)
  : [r:int | min(i, e) <= r; r <= max(i, e)] int r =
  if i >= e then e
  else if $AR.eq_int_int(peek(b, i, n), 46) then i
  else find_dot(b, i + 1, e, n)

(* Whether [i, e) is all ASCII digits *)
fun all_digits {l:agz}{nb:pos}{n:nat | n <= nb}{i,e:int} .<max(e - i, 0)>.
  (b: !$A.borrow(byte, l, nb), i: int i, e: int e, n: int n): bool =
  if i >= e then true
  else let val c = peek(b, i, n)
  in if c >= 48 && c <= 57 then all_digits(b, i + 1, e, n) else false end

(* The first position in [i, e) that is not '0', or e *)
fun first_nonzero {l:agz}{nb:pos}{n:nat | n <= nb}{i,e:int} .<max(e - i, 0)>.
  (b: !$A.borrow(byte, l, nb), i: int i, e: int e, n: int n): pos_t =
  if i >= e then e
  else if $AR.eq_int_int(peek(b, i, n), 48) then first_nonzero(b, i + 1, e, n)
  else i

(* Whether the digits b[z, z + 10) are at most m[0, 10) *)
fun digits_le {l:agz}{nb:pos}{n:nat | n <= nb}{lm:agz}{j:nat | j <= 10} .<10 - j>.
  (b: !$A.borrow(byte, l, nb), z: pos_t, n: int n,
   m: !$A.borrow(byte, lm, 10), j: int j): bool =
  if j >= 10 then true
  else let
    val x = peek(b, z + j, n)
    val y = byte2int0($A.read<byte>(m, j))
  in
    if x < y then true
    else if x > y then false
    else digits_le(b, z, n, m, j + 1)
  end

(* The digits of a u32 part without leading zeros: [z, e), or z = ~1
   when [s, e) is not one (Rust: u32::from_str after an optional '+') *)
fn u32_digits {l:agz}{nb:pos}{n:nat | n <= nb}
  (b: !$A.borrow(byte, l, nb), s: pos_t, e: pos_t, n: int n): pos_t = let
  val d = (if s < e then
    (if $AR.eq_int_int(peek(b, s, n), 43) then s + 1 else s) else s): pos_t
  var max_c = @[char][10]('4', '2', '9', '4', '9', '6', '7', '2', '9', '5')
  val @(fz_m, bv_m) = $A.freeze<byte>($S.from_char_array(max_c, 10))
  val z0 = first_nonzero(b, d, e, n)
  val z = (if z0 >= e then e - 1 else z0): pos_t
  val fits = (if e - z < 10 then true
    else if e - z > 10 then false
    else digits_le(b, z, n, bv_m, 0)): bool
  val () = $A.drop<byte>(fz_m, bv_m)
  val () = $A.free<byte>($A.thaw<byte>(fz_m))
in
  if e - d < 1 then ~1
  else if ~all_digits(b, d, e, n) then ~1
  else if fits then z
  else ~1
end

(* Rust's Version::parse over the parts of b[i, be), rendered into out:
   @(~1, ~1), or the invalid part's [start, end) *)
fun version_parts {l:agz}{nb:pos}{n:nat | n <= nb}{i,be:int} .<max(be - i, 0)>.
  (b: !$A.borrow(byte, l, nb), i: int i, be: int be, n: int n,
   out: !$B.builder_v >> $B.builder_v): @(pos_t, pos_t) = let
    val pe = find_dot(b, i, be, n)
    val z = u32_digits(b, i, pe, n)
  in
    if z < 0 then @(i, pe)
    else let
      val () = copy_to_builder_v(b, z, pe, n, out)
    in
      if pe >= be then @(~1, ~1)
      else let
        val () = put_char_v(out, 46)
      in version_parts(b, pe + 1, be, n, out) end
    end
  end

(* "dev1" when dev *)
#pub fn put_dev1 (out: !$B.builder_v >> $B.builder_v, dev: bool): void

implement put_dev1 (out, dev) =
  if dev then bput_v(out, "dev1") else ()


(* Rust's Version::parse over the parts of b[i, be), rendered into out
   (each part a u32 without '+' or leading zeros): @(~1, ~1), or the
   invalid part's [start, end) *)
#pub fn parse_version_parts {l:agz}{nb:pos}{n:nat | n <= nb}
  (b: !$A.borrow(byte, l, nb), i: pos_t, be: pos_t, n: int n,
   out: !$B.builder_v >> $B.builder_v): @(pos_t, pos_t)

implement parse_version_parts (b, i, be, n, out) = version_parts(b, i, be, n, out)

(* The first '.' in b[i, e), or e *)
#pub fn next_dot {l:agz}{n:pos}
  (b: !$A.borrow(byte, l, n), i: pos_t, e: pos_t, n: int n): pos_t

implement next_dot (b, i, e, n) = find_dot(b, i, e, n)
