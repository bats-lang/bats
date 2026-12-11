(* merge-group-run test -- bats merge-group-run, run with a stand-in gh that is this binary (bats#706; keyword: merge-group-run) *)
#target native
#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R

(* ============================================================
   Text: a builder_v holds the bytes of a command, a path or a file
   ============================================================ *)

fn put_byte_v (out: !$B.builder_v >> $B.builder_v, v: int): void =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(v)) else ()

fn put {sn:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn): void = let
  fun loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
    (out: !$B.builder_v >> $B.builder_v, s: string sl, slen: int sl, i: int i): void =
    if i >= slen then ()
    else let
      val () = put_byte_v(out, char2int0(string_get_at(s, i)))
    in loop(out, s, slen, i + 1) end
in loop(out, s, g1u2i(string1_length(s)), 0) end

(* s repeated count times *)
fn put_times {sn:nat}{repeats:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn, count: int repeats): void = let
  fun loop {k:nat} .<k>. (out: !$B.builder_v >> $B.builder_v, s: string sn, k: int k): void =
    if k <= 0 then () else let val () = put(out, s) in loop(out, s, k - 1) end
in loop(out, s, count) end

(* The bytes of b appended to out; b is consumed *)
fn put_builder (out: !$B.builder_v >> $B.builder_v, b: $B.builder_v): void = let
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{j:nat | j <= m} .<m - j>.
    (out: !$B.builder_v >> $B.builder_v, src: !$A.borrow(byte, l, n), j: int j, m: int m): void =
    if j >= m then ()
    else let
      val () = put_byte_v(out, byte2int0($A.read<byte>(src, j)))
    in loop(out, src, j + 1, m) end
  val @(ba, bl) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(ba)
  val () = loop(out, bv, 0, bl)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

fn builder_of {sn:nat} (s: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put(b, s)
in b end

(* A word of a command: the words are the lines of the command's text *)
fn word {sn:nat} (command: !$B.builder_v >> $B.builder_v, s: string sn): void = let
  val () = put(command, s)
in put_byte_v(command, 10) end

(* The path of a file or directory below the work directory: dir, then rest *)
fn join {sd,sr:nat} (dir: string sd, rest: string sr): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put(b, dir)
  val () = put(b, rest)
in b end

(* ============================================================
   Failure: the message, the work directory kept (keep-on-fail), status 1
   ============================================================ *)

(* The exact copy of b followed by a NUL, in an array of its size *)
fn exact_path (b: $B.builder_v): [l:agz][n:pos | n <= 524289] @($A.arr(byte, l, n), int n) = let
  val @(small, len) = $B.into_arr(b)
  val grown = $A.alloc<byte>(len + 1)
  val @(fz, bv) = $A.freeze<byte>(small)
  val @(text, rest) = $A.borrow_split<byte>(fz, bv, len)
  val () = $A.write_borrow(grown, 0, text, len)
  val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, text, rest))
  val () = $A.free<byte>($A.thaw<byte>(fz))
in @(grown, len + 1) end

(* The builder's text as a NUL-terminated path for spawn: the NUL is the byte after the text *)
fn spawn_path (b: $B.builder_v)
  : [l:agz][n:pos][cs:$A.cells][k:nat | k < n] ($P.NUL_AT(cs, n, k) | $A.barr(l, n, cs), int k) = let
  val @(small, len) = $B.into_arr(b)
  val grown = $A.alloc<byte>(len + 1)
  val @(fz, bv) = $A.freeze<byte>(small)
  val @(text, rest) = $A.borrow_split<byte>(fz, bv, len)
  val () = $A.write_borrow(grown, 0, text, len)
  val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, text, rest))
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val (cells | a) = $A.barr_of_arr(grown)
  val (set | a) = $A.barr_set(a, len, 0)
  prval len_ok = $A.setc_len(set, cells)
  prval nul_ok = $A.setc_nth_same(set)
  prval nul = $P.NUL_mk(len_ok, nul_ok)
in (nul | a, len) end

(* ============================================================
   Files: the process package has no working directory, so this process
   enters the directory and the children inherit it
   ============================================================ *)

fn chdir_to (path: $B.builder_v): bool = let
  val @(pa, pn) = exact_path(path)
  val @(fz, bv) = $A.freeze<byte>(pa)
  val r = $F.file_chdir(bv, pn)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ r of
  | ~$R.ok(_) => true
  | ~$R.err(_) => false
end

fn path_exists (path: $B.builder_v): bool = let
  val @(pa, pn) = exact_path(path)
  val @(fz, bv) = $A.freeze<byte>(pa)
  val r = $F.file_exists(bv, pn)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* The size of the file in bytes, ~1 when it cannot be had *)
fn size_of (path: $B.builder_v): int = let
  val @(pa, pn) = exact_path(path)
  val @(fz, bv) = $A.freeze<byte>(pa)
  val r = $F.file_size(bv, pn)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ r of
  | ~$R.ok(n) => n
  | ~$R.err(_) => ~1
end

(* Back to the work directory from dir below it: one level for the directory and one for each '/' *)
fn leave_dir {sd:nat} (dir: string sd): void = let
  fun loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
    (s: string sl, slen: int sl, i: int i): void =
    if i >= slen then ()
    else let
      val () = (if char2int0(string_get_at(s, i)) = 47 then let val _ = chdir_to(builder_of("..")) in end else ())
    in loop(s, slen, i + 1) end
  val _ = chdir_to(builder_of(".."))
in loop(dir, g1u2i(string1_length(dir)), 0) end

(* The file at path holds exactly text *)
fn write_text (path: $B.builder_v, text: $B.builder_v): bool = let
  val @(pa, pn) = exact_path(path)
  val @(pfz, pbv) = $A.freeze<byte>(pa)
  val opened = $F.file_open(pbv, pn, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
  val () = $A.drop<byte>(pfz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(pfz))
in
  case+ opened of
  | ~$R.err(_) => let val () = $B.builder_free(text) in false end
  | ~$R.ok(fd) => let
      val @(ta, tn) = exact_path(text)
      val @(tfz, tbv) = $A.freeze<byte>(ta)
      val k = tn - 1
      val @(left, right) = $A.borrow_split<byte>(tfz, tbv, k)
      val wrote = (if k > 0 then (case+ $F.file_write(fd, left, k) of
        | ~$R.ok(_) => true
        | ~$R.err(_) => false) else true): bool
      val () = $A.drop<byte>(tfz, $A.borrow_join<byte>(tfz, left, right))
      val () = $A.free<byte>($A.thaw<byte>(tfz))
      val closed = (case+ $F.file_close(fd) of
        | ~$R.ok(_) => true
        | ~$R.err(_) => false): bool
    in wrote && closed end
end

(* ============================================================
   Running a command: words are lines; the first is the program.
   Its output goes to files, opened here before the directory is entered.
   ============================================================ *)

fun find_newline {lb:agz}{n:pos}{p,t:nat | p <= t; t <= n} .<t - p>.
  (bv: !$A.borrow(byte, lb, n), p: int p, t: int t): [r:nat | p <= r; r <= t] int r =
  if p >= t then p
  else if byte2int0($A.read<byte>(bv, p)) = 10 then p
  else find_newline(bv, p + 1, t)

fn arg_of (b: $B.builder_v): $P.arg_entry = let
  val @(arr, len) = $B.into_arr(b)
in @(arr, len) end

(* bv[s, e) as a builder *)
fn slice_of {lb:agz}{n:pos}{s,e:nat | s <= e; e <= n}
  (bv: !$A.borrow(byte, lb, n), s: int s, e: int e): $B.builder_v = let
  fun loop {j:nat | j <= e} .<e - j>.
    (out: !$B.builder_v >> $B.builder_v, src: !$A.borrow(byte, lb, n), j: int j, e: int e): void =
    if j >= e then ()
    else let
      val () = put_byte_v(out, byte2int0($A.read<byte>(src, j)))
    in loop(out, src, j + 1, e) end
  var b : $B.builder_v = $B.create()
  val () = (if s <= e then loop(b, bv, s, e) else ())
in b end

fun split_lines {lb:agz}{n:pos}{p,t:nat | p <= t; t <= n} .<t - p>.
  (bv: !$A.borrow(byte, lb, n), p: int p, t: int t, acc: $L.listv($P.arg_entry))
  : $L.listv($P.arg_entry) =
  if p >= t then acc
  else let
    val we = find_newline(bv, p, t)
    val acc2 = (if we > p then $L.list_vt_cons(arg_of(slice_of(bv, p, we)), acc) else acc)
      : $L.listv($P.arg_entry)
  in
    if we >= t then acc2 else split_lines(bv, we + 1, t, acc2)
  end

fun reverse_args {n:nat} .<n>.
  (xs: $L.list_vt($P.arg_entry, n), acc: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  case+ xs of
  | ~$L.list_vt_nil() => acc
  | ~$L.list_vt_cons(x, tl) => reverse_args(tl, $L.list_vt_cons(x, acc))

fun free_args {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(@(arr, _), tl) => let val () = $A.free<byte>(arr) in free_args(tl) end

(* The first word of the command (the program) and all its words *)
fn command_parts (command: $B.builder_v): @($B.builder_v, $L.listv($P.arg_entry)) = let
  val @(arr, total) = $B.into_arr(command)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val first_end = find_newline(bv, 0, total)
  val program = slice_of(bv, 0, first_end)
  val reversed = split_lines(bv, 0, total, $L.list_vt_nil())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in @(program, reverse_args(reversed, $L.list_vt_nil())) end

fn open_stream (path: $B.builder_v, opening: $F.opening): $P.stream_config(false) = let
  val @(pa, pn) = exact_path(path)
  val @(fz, bv) = $A.freeze<byte>(pa)
  val opened = $F.file_open(bv, pn, $F.WriteOnly(), opening, 420)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.ok(fd) => $P.inherit_fd(fd)
  | ~$R.err(_) => $P.dev_null()
end

(* The program as a NUL-terminated path for spawn, copied from bv[0, len) *)
fn spawn_path_from {l:agz}{n:pos}{m:nat | m <= n; m <= 524288} (bv: !$A.borrow(byte, l, n), len: int m)
  : [lg:agz][ng:pos][cs:$A.cells][k:nat | k < ng] ($P.NUL_AT(cs, ng, k) | $A.barr(lg, ng, cs), int k) = let
  fun fill {l:agz}{n:pos}{m:nat | m <= n}{lg:agz}{ng:pos | m < ng}{j:nat | j <= m} .<m - j>.
    (src: !$A.borrow(byte, l, n), dst: !$A.arr(byte, lg, ng), len: int m, j: int j): void =
    if j >= len then ()
    else let
      val () = $A.set<byte>(dst, j, $A.int2byte($AR.low_byte(byte2int0($A.read<byte>(src, j)))))
    in fill(src, dst, len, j + 1) end
  val grown = $A.alloc<byte>(len + 1)
  val () = fill(bv, grown, len, 0)
  val (cells | a) = $A.barr_of_arr(grown)
  val (set | a) = $A.barr_set(a, len, 0)
  prval len_ok = $A.setc_len(set, cells)
  prval nul_ok = $A.setc_nth_same(set)
  prval nul = $P.NUL_mk(len_ok, nul_ok)
in (nul | a, len) end

fn prerr_bytes {l:agz}{n:pos}{m:nat | m <= n} (bv: !$A.borrow(byte, l, n), len: int m): void = let
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
    (bv: !$A.borrow(byte, l, n), len: int m, i: int i): void =
    if i >= len then ()
    else let
      val () = prerr_char(int2char0(byte2int0($A.read<byte>(bv, i))))
    in loop(bv, len, i + 1) end
in loop(bv, len, 0) end

(* The program run with the given streams and environment entries added; its exit status. A program that does not start, and a child
   ended by a signal, a wait that failed or a status that is neither, are said on stderr and end this program with status 1 *)
fn spawn_wait (command: $B.builder_v, out_cfg: $P.stream_config(false), err_cfg: $P.stream_config(false),
  extra: $L.listv($P.arg_entry)): int = let
  val @(program, argv) = command_parts(command)
  val @(small, program_len) = $B.into_arr(program)
  val @(fz_name, bv_name) = $A.freeze<byte>(small)
  val (nul | exec, _) = spawn_path_from(bv_name, program_len)
  val @(fz, bv) = $A.barr_freeze(exec)
  val spawned = (case+ extra of
    | ~$L.list_vt_nil() =>
      $P.spawn_inherit_env_proved(nul | bv, argv, $P.dev_null(), out_cfg, err_cfg)
    | $L.list_vt_cons(_, _) =>
      $P.spawn_inherit_env_with_proved(nul | bv, argv, extra, $P.dev_null(), out_cfg, err_cfg))
    : $R.result($P.spawn_pipes(false, false, false), int)
  val status = (case+ spawned of
    | ~$R.err(errno) => let
        val () = prerr! ("could not start ")
        val () = prerr_bytes(bv_name, program_len)
        val () = prerr! (" (errno ", errno, ")\n")
      in ~1 end
    | ~$R.ok(pipes) => let
        val+ ~$P.spawn_pipes_mk(child, in_end, out_end, err_end) = pipes
        val () = $P.pipe_end_close(in_end)
        val () = $P.pipe_end_close(out_end)
        val () = $P.pipe_end_close(err_end)
      in
        case+ $P.child_wait_outcome(child) of
        | ~$P.child_exited(code) => code
        | ~$P.child_signaled(signal) => let
            val () = prerr_bytes(bv_name, program_len)
            val () = prerr! (" ended by signal ", signal, "\n")
          in ~1 end
        | ~$P.child_wait_failed(errno) => let
            val () = prerr! ("could not wait for ")
            val () = prerr_bytes(bv_name, program_len)
            val () = prerr! (" (errno ", errno, ")\n")
          in ~1 end
        | ~$P.child_wait_unexpected(raw) => let
            val () = prerr_bytes(bv_name, program_len)
            val () = prerr! (": wait status ", raw, " is neither an exit nor a signal\n")
          in ~1 end
      end): int
  val () = $A.cborrow_drop(fz, bv)
  val () = $A.barr_free($A.barr_thaw(fz))
  val () = $A.drop<byte>(fz_name, bv_name)
  val () = $A.free<byte>($A.thaw<byte>(fz_name))
  val () = (if status < 0 then exit_void(1) else ())
in status end

(* The command run in dir (below the work directory; "" for the work directory itself) *)
fn run_in {sd:nat} (dir: string sd, command: $B.builder_v, out_cfg: $P.stream_config(false),
  err_cfg: $P.stream_config(false), extra: $L.listv($P.arg_entry)): int = let
  val inside = (if string1_length(dir) = 0 then true else chdir_to(builder_of(dir))): bool
  val status = (if inside then spawn_wait(command, out_cfg, err_cfg, extra) else let
      val () = $B.builder_free(command)
      val () = (case+ out_cfg of
        | ~$P.inherit_fd(f) => $R.discard<int><$F.io_error>($F.file_close(f))
        | ~$P.dev_null() => ()
        | ~$P.inherit() => ())
      val () = (case+ err_cfg of
        | ~$P.inherit_fd(f) => $R.discard<int><$F.io_error>($F.file_close(f))
        | ~$P.dev_null() => ()
        | ~$P.inherit() => ())
      val () = free_args(extra)
    in 126 end): int
  val () = (if inside then (if string1_length(dir) = 0 then () else leave_dir(dir)) else ())
in status end

(* ============================================================
   The bats under test, and the steps of a case
   ============================================================ *)

datavtype tool = {l:agz}{n:pos} tool_mk of ($A.arr(byte, l, n), int n)

fn put_bats (command: !$B.builder_v >> $B.builder_v, bats_binary: !tool): void = let
  fun loop {l:agz}{n:nat}{i:nat | i <= n} .<n - i>.
    (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, n), n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = put_byte_v(out, byte2int0($A.get<byte>(a, i)))
    in loop(out, a, n, i + 1) end
  val+ @tool_mk(a, n) = bats_binary
  val () = loop(command, a, n, 0)
  prval () = fold@(bats_binary)
in put_byte_v(command, 10) end

(* bats runs with BATS_CACHE_DIR empty (no cache; unset is the default cache, bats#742), as the cases need a build/ of their own; tail is the words after it *)
fn bats_cmd {sn:nat} (bats_binary: !tool, tail: string sn): $B.builder_v = let
  var command : $B.builder_v = $B.create()
  val () = put(command, "env\nBATS_CACHE_DIR=\n")
  val () = put_bats(command, bats_binary)
  val () = put(command, tail)
in command end

fn nil_env (): $L.listv($P.arg_entry) = $L.list_vt_nil()

fn run_log {sd:nat}{sl:nat} (dir: string sd, command: $B.builder_v, log: string sl): int = let
  val out_cfg = open_stream(builder_of(log), $F.CreateOrTruncate())
  val err_cfg = open_stream(builder_of(log), $F.AppendExisting())
in run_in(dir, command, out_cfg, err_cfg, nil_env()) end

fn run_split {sd:nat}{so:nat}{se:nat} (dir: string sd, command: $B.builder_v, out: string so, err: string se): int = let
  val out_cfg = open_stream(builder_of(out), $F.CreateOrTruncate())
  val err_cfg = open_stream(builder_of(err), $F.CreateOrTruncate())
in run_in(dir, command, out_cfg, err_cfg, nil_env()) end

fn run_show (command: $B.builder_v): int =
  run_in("", command, $P.inherit(), $P.inherit(), nil_env())

(* ============================================================
   Checks on files, and the failure (the shim keeps its temporary directory when this exits 1)
   ============================================================ *)

fn put_tool_text (out: !$B.builder_v >> $B.builder_v, bats_binary: !tool): void = let
  fun loop {l:agz}{n:nat}{i:nat | i <= n} .<n - i>.
    (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, n), n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = put_byte_v(out, byte2int0($A.get<byte>(a, i)))
    in loop(out, a, n, i + 1) end
  val+ @tool_mk(a, n) = bats_binary
  val () = loop(out, a, n, 0)
  prval () = fold@(bats_binary)
in () end

fn show_file {sn:nat} (file: string sn): void = let
  val () = fileref_flush(stdout_ref)
  var command : $B.builder_v = $B.create()
  val () = put(command, "cat\n")
  val () = put(command, file)
  val _ = run_in("", command, $P.inherit(), $P.inherit(), nil_env())
in end

fn die_file {sa,sb,sf:nat} (what: string sa, detail: string sb, file: string sf): void = let
  val () = println! ("FAIL: ", what, detail, " [", file, "]")
  val () = show_file(file)
in exit_void(1) end

fn die {sa,sb:nat} (what: string sa, detail: string sb): void = let
  val () = println! ("FAIL: ", what, detail)
in exit_void(1) end

fn setup {sc:nat} (command: $B.builder_v, what: string sc): void =
  if run_log("", command, "setup.log") = 0 then () else die_file("setup: ", what, "setup.log")

(* The file holds exactly expected *)
fn text_is {sf,sx,sl:nat} (file: string sf, expected: string sx, label: string sl): void = let
  val () = (if write_text(builder_of("expected.txt"), builder_of(expected)) then () else die("could not write expected.txt for ", label))
  var command : $B.builder_v = $B.create()
  val () = put(command, "cmp\n-s\n")
  val () = put(command, file)
  val () = put(command, "\nexpected.txt")
in if run_log("", command, "cmp.log") = 0 then () else die_file(label, ": the content differs in ", file) end

(* A line of the file holds the text (grep -F) *)
fn has {sf,sp,sl:nat} (file: string sf, text: string sp, label: string sl): void = let
  var command : $B.builder_v = $B.create()
  val () = put(command, "grep\n-aqF\n--\n")
  val () = put(command, text)
  val () = put(command, "\n")
  val () = put(command, file)
in if run_log("", command, "grep.log") = 0 then () else die_file(label, ": no line holds the text in ", file) end

(* The file holds the bytes of the builder *)
fn append_text (path: $B.builder_v, text: $B.builder_v): bool = let
  val @(pa, pn) = exact_path(path)
  val @(pfz, pbv) = $A.freeze<byte>(pa)
  val opened = $F.file_open(pbv, pn, $F.WriteOnly(), $F.CreateOrAppend(), 420)
  val () = $A.drop<byte>(pfz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(pfz))
in
  case+ opened of
  | ~$R.err(_) => let val () = $B.builder_free(text) in false end
  | ~$R.ok(fd) => let
      val @(ta, tn) = exact_path(text)
      val @(tfz, tbv) = $A.freeze<byte>(ta)
      val k = tn - 1
      val @(left, right) = $A.borrow_split<byte>(tfz, tbv, k)
      val wrote = (if k > 0 then (case+ $F.file_write(fd, left, k) of
        | ~$R.ok(_) => true
        | ~$R.err(_) => false) else true): bool
      val () = $A.drop<byte>(tfz, $A.borrow_join<byte>(tfz, left, right))
      val () = $A.free<byte>($A.thaw<byte>(tfz))
      val closed = (case+ $F.file_close(fd) of
        | ~$R.ok(_) => true
        | ~$R.err(_) => false): bool
    in wrote && closed end
end

(* ============================================================
   The stand-in gh: this binary run as `gh api <path> --jq <program>`. The answer of a call is the file of answers/ named by the
   path (pulls-<number>.json, runs.json, artifacts.json); no such file is gh failing (exit 1). The jq program is applied to
   the file by the real jq, and every path asked is appended to gh.log.
   ============================================================ *)

fun zero_at {l:agz}{n:pos}{k:nat | k <= n}{p:nat | p <= k} .<k - p>.
  (bv: !$A.borrow(byte, l, n), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.read<byte>(bv, p)) = 0 then p
  else zero_at(bv, k, p + 1)

(* The position of the first NUL at or after p, or k when p is out of [0, k] *)
fn zero_from {l:agz}{n:pos}{k:nat | k <= n}{p:int} (bv: !$A.borrow(byte, l, n), k: int k, p: int p): [r:nat | r <= k] int r =
  if p < 0 then k
  else if p > k then k
  else zero_at(bv, k, p)

fun starts_with {l:agz}{n:pos}{at:int}{e:nat | e <= n}{sn:nat}{i:nat | i <= sn} .<sn - i>.
  (bv: !$A.borrow(byte, l, n), at: int at, e: int e, text: string sn, sn: int sn, i: int i): bool =
  if i >= sn then true
  else if at + i < 0 then false
  else if at + i >= e then false
  else if byte2int0($A.read<byte>(bv, at + i)) = char2int0(string_get_at(text, i)) then starts_with(bv, at, e, text, sn, i + 1)
  else false

(* The first position of bv[from, upto) where text starts, or ~1 *)
fun find_text {l:agz}{n:pos}{e:nat | e <= n}{from:nat | from <= e}{sn:nat} .<e - from>.
  (bv: !$A.borrow(byte, l, n), from: int from, e: int e, text: string sn, sn: int sn): [r:int] int r =
  if from >= e then ~1
  else if starts_with(bv, from, e, text, sn, 0) then from
  else find_text(bv, from + 1, e, text, sn)

fun digits_to {l:agz}{n:pos}{e:nat | e <= n}{from:nat | from <= e} .<e - from>.
  (bv: !$A.borrow(byte, l, n), from: int from, e: int e): [r:nat | from <= r; r <= e] int r =
  if from >= e then from
  else let val b = byte2int0($A.read<byte>(bv, from)) in
    if b >= 48 && b <= 57 then digits_to(bv, from + 1, e) else from
  end

(* bv[from, upto) as a builder, empty when the range is not one *)
fn piece {l:agz}{n:pos}{k:nat | k <= n}{from,upto:int} (bv: !$A.borrow(byte, l, n), k: int k, from: int from, upto: int upto): $B.builder_v =
  if from < 0 then builder_of("")
  else if from > upto then builder_of("")
  else if upto > k then builder_of("")
  else slice_of(bv, from, upto)

(* The file of answers/ for the call: pulls-<number>.json, runs.json, artifacts.json, else unknown.json *)
fn answer_of {l:agz}{n:pos}{k:nat | k <= n}{from,upto:int}
  (bv: !$A.borrow(byte, l, n), k: int k, pulls: int, runs: int, artifacts: int, digits_at: int from, digits_end: int upto): $B.builder_v = let
  var answer : $B.builder_v = $B.create()
  val () = put(answer, "answers/")
  val () = (if pulls >= 0 then let
      val () = put(answer, "pulls-")
      val () = put_builder(answer, piece(bv, k, digits_at, digits_end))
    in put(answer, ".json") end
    else if runs >= 0 then put(answer, "runs.json")
    else if artifacts >= 0 then put(answer, "artifacts.json")
    else put(answer, "unknown.json"))
in answer end

(* The jq run on the answer, or gh failing when the call has none *)
fn finish_call (found: bool, command: $B.builder_v): void =
  if found then exit_void(spawn_wait(command, $P.inherit(), $P.inherit(), nil_env()))
  else let
    val () = $B.builder_free(command)
    val () = prerr! ("gh: no answer for this call\n")
  in exit_void(1) end

fn stand_in {l:agz}{k:nat | k <= 4096} (buf: $A.arr(byte, l, 4096), k: int k): void = let
  val @(fz, bv) = $A.freeze<byte>(buf)
  val program_name_end = zero_from(bv, k, 0)
  val api_end = zero_from(bv, k, program_name_end + 1)
  val path_end = zero_from(bv, k, api_end + 1)
  val jq_flag_end = zero_from(bv, k, path_end + 1)
  val jq_program_end = zero_from(bv, k, jq_flag_end + 1)
  (* argv: gh, api, <path>, --jq, <program> *)
  val path_at = api_end + 1
  val program_at = jq_flag_end + 1
  val () = (if path_at > path_end then let
      val () = prerr! ("gh stand-in: the call has no path\n")
    in exit_void(1) end else ())
  var line : $B.builder_v = piece(bv, k, path_at, path_end)
  val () = put_byte_v(line, 10)
  val _ = append_text(builder_of("gh.log"), line)
  val pulls = (if path_at <= path_end then find_text(bv, path_at, path_end, "/pulls/", 7) else ~1): [f:int] int f
  val runs = (if path_at <= path_end then find_text(bv, path_at, path_end, "/runs?", 6) else ~1): [f:int] int f
  val artifacts = (if path_at <= path_end then find_text(bv, path_at, path_end, "/artifacts?", 11) else ~1): [f:int] int f
  val digits_at = (if pulls >= 0 then pulls + 7 else 0): [a:nat] int a
  val digits_end = (if digits_at <= path_end then digits_to(bv, digits_at, path_end) else path_end): [digits_stop:nat] int digits_stop
  val found = path_exists(answer_of(bv, k, pulls, runs, artifacts, digits_at, digits_end))
  var command : $B.builder_v = $B.create()
  val () = put(command, "jq\n-r\n")
  val () = put_builder(command, piece(bv, k, program_at, jq_program_end))
  val () = put_byte_v(command, 10)
  val () = put_builder(command, answer_of(bv, k, pulls, runs, artifacts, digits_at, digits_end))
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in finish_call(found, command) end

(* ============================================================
   The test: bats merge-group-run run with this binary as its gh
   ============================================================ *)

#define PULL "{\"head\":{\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"repo\":{\"full_name\":\"O/R\"}}}"
#define RUNS "{\"workflow_runs\":[{\"id\":4242}]}"
#define ARTIFACTS "{\"artifacts\":[{\"name\":\"build-0123456789abcdef0123456789abcdef01234567\",\"expired\":true},{\"name\":\"build-0123456789abcdef0123456789abcdef01234567\",\"expired\":false}]}"
#define NOTHING_OUT "BUILD_RUN_ID=\nBUILD_ARTIFACT=\n"

(* The answers of the stand-in: an empty text is no file (gh failing on that question) *)
fn answers {sp,sq,sr,ss:nat} (number: string sp, pull: string sq, runs: string sr, artifacts: string ss): void = let
  val () = setup(builder_of("rm\n-rf\nanswers\ngh.log"), "rm answers")
  val () = setup(builder_of("mkdir\nanswers"), "mkdir answers")
  val () = (if string1_length(pull) > 0 then let
      var name : $B.builder_v = $B.create()
      val () = put(name, "answers/pulls-")
      val () = put(name, number)
      val () = put(name, ".json")
    in if write_text(name, builder_of(pull)) then () else die("cannot write the pull request answer", "") end else ())
  val () = (if string1_length(runs) > 0 then (if write_text(builder_of("answers/runs.json"), builder_of(runs)) then () else die("cannot write the runs answer", "")) else ())
in if string1_length(artifacts) > 0 then (if write_text(builder_of("answers/artifacts.json"), builder_of(artifacts)) then () else die("cannot write the artifacts answer", "")) else () end

(* bats merge-group-run <words> with the stand-in directory first on PATH; the status *)
fn go (bats_binary: !tool, standin: !tool, words: $B.builder_v): int = let
  var command : $B.builder_v = $B.create()
  val () = put(command, "env\nPATH=")
  val () = put_tool_text(command, standin)
  val () = put(command, ":/usr/bin:/bin\n")
  val () = put_bats(command, bats_binary)
  val () = put_builder(command, words)
in run_split("", command, "case.out", "case.err") end

fn words_of {sa,sb:nat} (ref: string sa, tail: string sb): $B.builder_v = let
  var words : $B.builder_v = $B.create()
  val () = put(words, "merge-group-run\no/r\n")
  val () = put(words, ref)
  val () = put(words, "\n")
  val () = put(words, tail)
in words end

fn status_is {sl:nat} (got: int, want: int, label: string sl): void =
  if got = want then () else let
    val () = println! ("FAIL: ", label, ": exit status ", got, ", wanted ", want)
  in show_file("case.err"); exit_void(1) end

fn no_log {sl:nat} (label: string sl): void =
  if path_exists(builder_of("gh.log")) then die(label, ": gh was called") else ()

fn ok {sl:nat} (what: string sl): void = println! ("ok   ", what)

#define WORKFLOW "check.yml\nbuild-"

fn case_success (bats_binary: !tool, standin_directory: !tool): void = let
  fn each {sa:nat} (bats_binary: !tool, standin_directory: !tool, ref: string sa): void = let
    val () = answers("7", PULL, RUNS, ARTIFACTS)
    val status = go(bats_binary, standin_directory, words_of(ref, WORKFLOW))
    val () = status_is(status, 0, "a merge group's ref")
    val () = text_is("case.out", "BUILD_RUN_ID=4242\nBUILD_ARTIFACT=build-0123456789abcdef0123456789abcdef01234567\n", ref)
    val () = text_is("gh.log", "repos/o/r/pulls/7\nrepos/o/r/actions/workflows/check.yml/runs?event=pull_request&status=success&per_page=1&head_sha=0123456789abcdef0123456789abcdef01234567\nrepos/o/r/actions/runs/4242/artifacts?name=build-0123456789abcdef0123456789abcdef01234567\n", ref)
  in end
  val () = each(bats_binary, standin_directory, "gh-readonly-queue/main/pr-7-1111111111111111111111111111111111111111")
  val () = each(bats_binary, standin_directory, "refs/heads/gh-readonly-queue/main/pr-7-1111111111111111111111111111111111111111")
in each(bats_binary, standin_directory, "gh-readonly-queue/release/1.0/pr-7-1111111111111111111111111111111111111111") end

fn case_not_refs (bats_binary: !tool, standin_directory: !tool): void = let
  fn each {sa:nat} (bats_binary: !tool, standin_directory: !tool, ref: string sa): void = let
    val () = answers("7", PULL, RUNS, ARTIFACTS)
    val status = go(bats_binary, standin_directory, words_of(ref, WORKFLOW))
    val () = status_is(status, 2, ref)
    val () = text_is("case.out", "", ref)
    val () = has("case.err", "is not a merge group's ref", ref)
  in no_log(ref) end
  val () = each(bats_binary, standin_directory, "main")
  val () = each(bats_binary, standin_directory, "refs/heads/main")
  val () = each(bats_binary, standin_directory, "gh-readonly-queue/main/pr--1111111111111111111111111111111111111111")
  val () = each(bats_binary, standin_directory, "gh-readonly-queue/main/pr-7")
  val () = each(bats_binary, standin_directory, "gh-readonly-queue/main/pr-7-11111111111111111111111111111111111111110")
  val () = each(bats_binary, standin_directory, "gh-readonly-queue/main/pr-7-GGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG")
  val () = each(bats_binary, standin_directory, "gh-readonly-queue/main/pr-12345678-1111111111111111111111111111111111111111")
  val () = each(bats_binary, standin_directory, "queue/main/pr-7-1111111111111111111111111111111111111111")
in each(bats_binary, standin_directory, "gh-readonly-queue/main/x-7-1111111111111111111111111111111111111111") end

fn case_usage (bats_binary: !tool, standin_directory: !tool): void = let
  fn each {sa:nat} (bats_binary: !tool, standin_directory: !tool, args: string sa): void = let
    val () = answers("7", PULL, RUNS, ARTIFACTS)
    var words : $B.builder_v = $B.create()
    val () = put(words, "merge-group-run\n")
    val () = put(words, args)
    val status = go(bats_binary, standin_directory, words)
    val () = status_is(status, 2, args)
    val () = text_is("case.out", "", args)
    val () = has("case.err", "usage: bats merge-group-run", args)
  in no_log(args) end
  val () = each(bats_binary, standin_directory, "o/r")
  val () = each(bats_binary, standin_directory, "o/r\nref")
  val () = each(bats_binary, standin_directory, "o/r\nref\ncheck.yml")
  val () = each(bats_binary, standin_directory, "o\nr")
  val () = each(bats_binary, standin_directory, "o/r/x\nref\ncheck.yml\nbuild-")
  val () = each(bats_binary, standin_directory, "o/r\nref\ncheck.yml?x\nbuild-")
  val () = each(bats_binary, standin_directory, "o/r\nref\ncheck.yml\nbuild-&x")
in each(bats_binary, standin_directory, "o/r\ngh-readonly-queue/main/pr-7-1111111111111111111111111111111111111111\ncheck.yml\nbuild-\nextra") end

fn case_long (bats_binary: !tool, standin_directory: !tool): void = let
  val () = answers("7", PULL, RUNS, ARTIFACTS)
  var words : $B.builder_v = $B.create()
  val () = put(words, "merge-group-run\no/r\ngh-readonly-queue/main/pr-7-1111111111111111111111111111111111111111\ncheck.yml\n")
  val () = put_times(words, "aaaaaaaaaa", 410)
  val status = go(bats_binary, standin_directory, words)
  val () = status_is(status, 2, "a command line of 4096 bytes or more")
  val () = text_is("case.out", "", "a command line of 4096 bytes or more")
  val () = has("case.err", "longer than 4095 bytes", "a command line of 4096 bytes or more")
in no_log("a command line of 4096 bytes or more") end

(* exit 1: nothing on stdout, a message of its own *)
fn fails {sa,sn,sp,sq,sr,ss,st:nat} (bats_binary: !tool, standin_directory: !tool, label: string sa, number: string sn, pull: string sp, runs: string sq,
  artifacts: string sr, message: string ss, ref: string st): void = let
  val () = answers(number, pull, runs, artifacts)
  val status = go(bats_binary, standin_directory, words_of(ref, WORKFLOW))
  val () = status_is(status, 1, label)
  val () = text_is("case.out", "", label)
in has("case.err", message, label) end

fn case_exit_one (bats_binary: !tool, standin_directory: !tool): void = let
  val () = fails(bats_binary, standin_directory, "a pull request gh does not find", "8", "", "", "", "could not read pull request 8 (status 1)", "gh-readonly-queue/main/pr-8-1111111111111111111111111111111111111111")
  val () = fails(bats_binary, standin_directory, "a head that is not a sha", "9", "{\"head\":{\"sha\":\"not-a-sha\",\"repo\":{\"full_name\":\"o/r\"}}}", "", "",
    "did not answer a head of 40 lowercase hex digits for pull request 9", "gh-readonly-queue/main/pr-9-1111111111111111111111111111111111111111")
  val () = fails(bats_binary, standin_directory, "a run id that is not a number", "10", PULL, "{\"workflow_runs\":[{\"id\":\"12ab\"}]}", "",
    "run id that is not a number", "gh-readonly-queue/main/pr-10-1111111111111111111111111111111111111111")
  val () = fails(bats_binary, standin_directory, "gh failing on the runs question", "10", PULL, "", "",
    "could not list the runs of the workflow (status 1)", "gh-readonly-queue/main/pr-10-1111111111111111111111111111111111111111")
in fails(bats_binary, standin_directory, "gh failing on the artifacts question", "10", PULL, RUNS, "",
    "could not list the artifacts of run 4242 (status 1)", "gh-readonly-queue/main/pr-10-1111111111111111111111111111111111111111") end

(* exit 0, both values empty, a reason of its own *)
fn nothing {sa,sn,sp,sq,sr,ss,st:nat} (bats_binary: !tool, standin_directory: !tool, label: string sa, number: string sn, pull: string sp, runs: string sq,
  artifacts: string sr, message: string ss, ref: string st): void = let
  val () = answers(number, pull, runs, artifacts)
  val status = go(bats_binary, standin_directory, words_of(ref, WORKFLOW))
  val () = status_is(status, 0, label)
  val () = text_is("case.out", NOTHING_OUT, label)
in has("case.err", message, label) end

fn case_exit_zero (bats_binary: !tool, standin_directory: !tool): void = let
  val () = nothing(bats_binary, standin_directory, "a pull request with no run", "14", PULL, "{\"workflow_runs\":[]}", "",
    "no build to restore: pull request 14 has no successful pull_request run of check.yml on its head 0123456789abcdef0123456789abcdef01234567", "gh-readonly-queue/main/pr-14-1111111111111111111111111111111111111111")
  val () = nothing(bats_binary, standin_directory, "a run with no artifact", "11", PULL, RUNS, "{\"artifacts\":[]}",
    "no build to restore: run 4242 of pull request 11 kept no artifact build-0123456789abcdef0123456789abcdef01234567 that has not expired", "gh-readonly-queue/main/pr-11-1111111111111111111111111111111111111111")
  val () = nothing(bats_binary, standin_directory, "a run whose artifact expired", "15", PULL, RUNS,
    "{\"artifacts\":[{\"name\":\"build-0123456789abcdef0123456789abcdef01234567\",\"expired\":true}]}",
    "no build to restore: run 4242 of pull request 15 kept no artifact", "gh-readonly-queue/main/pr-15-1111111111111111111111111111111111111111")
  val () = nothing(bats_binary, standin_directory, "a pull request from a fork", "12",
    "{\"head\":{\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"repo\":{\"full_name\":\"evil/r\"}}}", "", "",
    "no build to restore: pull request 12 is from another repository", "gh-readonly-queue/main/pr-12-1111111111111111111111111111111111111111")
  val () = text_is("gh.log", "repos/o/r/pulls/12\n", "a pull request from a fork asked gh for more than the pull request")
  val () = nothing(bats_binary, standin_directory, "a pull request from a fork that is gone", "13",
    "{\"head\":{\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"repo\":null}}", "", "",
    "no build to restore: pull request 13 is from another repository", "gh-readonly-queue/main/pr-13-1111111111111111111111111111111111111111")
in text_is("gh.log", "repos/o/r/pulls/13\n", "a pull request from a gone fork asked gh for more than the pull request") end

fn case_near_miss (bats_binary: !tool, standin_directory: !tool): void = let
  val () = answers("7", PULL, RUNS, ARTIFACTS)
  var words : $B.builder_v = $B.create()
  val () = put(words, "rXn-group-merge\no/r\ngh-readonly-queue/main/pr-7-1111111111111111111111111111111111111111\ncheck.yml\nbuild-")
  val _ = go(bats_binary, standin_directory, words)
in no_log("a near miss of the command word") end

fn run_all (bats_binary: !tool, standin_directory: !tool): void = let
  val () = case_success(bats_binary, standin_directory)
  val () = ok("a merge group's ref gives the run and the artifact of its pull request (the repository compared without case, an expired artifact skipped)")
  val () = case_not_refs(bats_binary, standin_directory)
  val () = ok("a ref that is not a merge group's is exit 2, before gh is called")
  val () = case_usage(bats_binary, standin_directory)
  val () = ok("arguments that are not four names are exit 2 and a usage line")
  val () = case_long(bats_binary, standin_directory)
  val () = ok("a command line of 4096 bytes or more is exit 2 and says the bound")
  val () = case_exit_one(bats_binary, standin_directory)
  val () = ok("a question gh fails or answers wrongly is exit 1 and an error of its own, with nothing on stdout")
  val () = case_exit_zero(bats_binary, standin_directory)
  val () = ok("no run, no unexpired artifact and a pull request from another repository are exit 0 with empty values and each its own reason")
  val () = case_near_miss(bats_binary, standin_directory)
in ok("the command word must match") end

(* ============================================================
   The program: as gh when its first word ends in gh, else the test of the bats at the second word with the stand-in
   directory at the third (both absolute paths)
   ============================================================ *)

fun find_nul {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else find_nul(buf, k, p + 1)

datavtype given = given_none | given_some of tool

(* The word of buf[0, k) that starts at start, copied; it must be an absolute path *)
fn word_at {l:agz}{k:nat | k <= 4096}{start:int} (buf: !$A.arr(byte, l, 4096), k: int k, start: int start): given = let
  val from = (if start < 0 then k else if start > k then k else start): [s:nat | s <= k] int s
  val stop = find_nul(buf, k, from)
  fun copy {l:agz}{la:agz}{n:pos}{s,e:nat | s <= e; e <= 4096}{j:nat | j <= n} .<n - j>.
    (src: !$A.arr(byte, l, 4096), dst: !$A.arr(byte, la, n), s: int s, e: int e, j: int j, n: int n): void =
    if j >= n then ()
    else if s + j >= e then ()
    else let
      val () = $A.set<byte>(dst, j, $A.int2byte($AR.low_byte(byte2int0($A.get<byte>(src, s + j)))))
    in copy(src, dst, s, e, j + 1, n) end
  val width = stop - from
in
  if width > 0 then let
    val dst = $A.alloc<byte>(width)
    val () = copy(buf, dst, from, stop, 0, width)
    val first = byte2int0($A.get<byte>(dst, 0))
  in
    if first = 47 then given_some(tool_mk(dst, width))
    else let val () = $A.free<byte>(dst) in given_none() end
  end
  else given_none()
end

(* Whether the first word of buf[0, k) is gh or ends in /gh *)
fn is_gh {l:agz}{k:nat | k <= 4096} (buf: !$A.arr(byte, l, 4096), k: int k): bool = let
  val zero = find_nul(buf, k, 0)
in
  if zero = 2 then (byte2int0($A.get<byte>(buf, 0)) = 103 && byte2int0($A.get<byte>(buf, 1)) = 104)
  else if zero >= 3 then (byte2int0($A.get<byte>(buf, zero - 3)) = 47 && byte2int0($A.get<byte>(buf, zero - 2)) = 103
    && byte2int0($A.get<byte>(buf, zero - 1)) = 104)
  else false
end

(* The text of the tool to stderr *)
fn prerr_tool (directory: !tool): void = let
  fun loop {l:agz}{n:nat}{i:nat | i <= n} .<n - i>.
    (a: !$A.arr(byte, l, n), n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = prerr_char(int2char0(byte2int0($A.get<byte>(a, i))))
    in loop(a, n, i + 1) end
  val+ @tool_mk(a, n) = directory
  val () = loop(a, n, 0)
  prval () = fold@(directory)
in () end

(* ln -s <this program> <stand-in directory>/gh: the command under test asks `gh`, and this program answers as gh *)
fn link_command (argv0: $B.builder_v, standin_directory: !tool): $B.builder_v = let
  var command : $B.builder_v = $B.create()
  val () = put(command, "ln\n-s\n")
  val () = put_builder(command, argv0)
  val () = put(command, "\n")
  val () = put_tool_text(command, standin_directory)
  val () = put(command, "/gh")
in command end

fn usage_exit (): void = let
  val () = prerr! ("usage: merge_group_run_test <bats binary> <stand-in directory>, both absolute paths\n")
in exit_void(2) end

implement main0 () = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): [k:nat | k <= 4096] int k
in
  if is_gh(buf, k) then let
  in stand_in(buf, k) end
  else let
    val zero = find_nul(buf, k, 0)
    val first = word_at(buf, k, zero + 1)
    val second_at = (case+ first of
      | given_some(tool_mk(_, width)) => zero + 1 + width + 1
      | given_none() => k): [s:int] int s
    val second = word_at(buf, k, second_at)
    val @(fz_args, bv_args) = $A.freeze<byte>(buf)
    val argv0 = slice_of(bv_args, 0, zero)
    val () = $A.drop<byte>(fz_args, bv_args)
    val () = $A.free<byte>($A.thaw<byte>(fz_args))
  in
    case+ (first, second) of
    | (~given_some(bats_binary), ~given_some(standin_directory)) => let
        val linked = run_in("", link_command(argv0, standin_directory), $P.inherit(), $P.inherit(), nil_env())
        val () = (if linked = 0 then () else let
            val () = prerr! ("cannot link the stand-in gh into ")
            val () = prerr_tool(standin_directory)
            val () = prerr! ("\n")
          in exit_void(1) end)
        val _ = run_show(builder_of("rm\n-rf\nwork"))
        val made = run_show(builder_of("mkdir\nwork"))
        val () = (if made = 0 then () else let
            val () = prerr! ("cannot make the work directory work\n")
          in exit_void(1) end)
        val inside = chdir_to(builder_of("work"))
        val () = (if inside then () else let
            val () = prerr! ("cannot enter the work directory work\n")
          in exit_void(1) end)
        val () = run_all(bats_binary, standin_directory)
        val _ = chdir_to(builder_of(".."))
        val _ = run_show(builder_of("rm\n-rf\nwork"))
        val () = println! ("merge-group-run: ok")
        val+ ~tool_mk(a, _) = bats_binary
        val () = $A.free<byte>(a)
        val+ ~tool_mk(b, _) = standin_directory
      in $A.free<byte>(b) end
    | (~given_none(), ~given_none()) => let val () = $B.builder_free(argv0) in usage_exit() end
    | (~given_none(), ~given_some(x)) => let
        val+ ~tool_mk(a, _) = x
        val () = $A.free<byte>(a)
        val () = $B.builder_free(argv0)
      in usage_exit() end
    | (~given_some(x), ~given_none()) => let
        val+ ~tool_mk(a, _) = x
        val () = $A.free<byte>(a)
        val () = $B.builder_free(argv0)
      in usage_exit() end
  end
end
