(* seed-reach -- bats build --to-c of a seed = true project writes the modules its seed bin (src/bin/bats.bats) reaches and no others: a change to a module only another bin reaches changes no byte of what --to-c writes, and a change to one the seed bin reaches does (bats#756; keyword: runtime-header) *)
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

fn builder_of {sn:nat} (s: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put(b, s)
in b end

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

(* The program run with the given streams and environment entries added; its exit status, 127 when it did not start *)
fn spawn_wait (command: $B.builder_v, out_cfg: $P.stream_config(false), err_cfg: $P.stream_config(false),
  extra: $L.listv($P.arg_entry)): int = let
  val @(program, argv) = command_parts(command)
  val (nul | exec, _) = spawn_path(program)
  val @(fz, bv) = $A.barr_freeze(exec)
  val spawned = (case+ extra of
    | ~$L.list_vt_nil() =>
      $P.spawn_inherit_env_proved(nul | bv, argv, $P.dev_null(), out_cfg, err_cfg)
    | $L.list_vt_cons(_, _) =>
      $P.spawn_inherit_env_with_proved(nul | bv, argv, extra, $P.dev_null(), out_cfg, err_cfg))
    : $R.result($P.spawn_pipes(false, false, false), int)
  val status = (case+ spawned of
    | ~$R.err(_) => 127
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, in_end, out_end, err_end) = sp
        val () = $P.pipe_end_close(in_end)
        val () = $P.pipe_end_close(out_end)
        val () = $P.pipe_end_close(err_end)
      in
        case+ $P.child_wait_outcome(child) of
        | ~$P.child_exited(n) => n
        | ~$P.child_signaled(_) => ~1
        | ~$P.child_wait_failed(_) => ~1
        | ~$P.child_wait_unexpected(_) => ~1
      end): int
  val () = $A.cborrow_drop(fz, bv)
  val () = $A.barr_free($A.barr_thaw(fz))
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
   The bats under test, and the steps of the case
   ============================================================ *)

datavtype tool = {l:agz}{n:pos} tool_mk of ($A.arr(byte, l, n), int n)

(* The bats under test, as given: an absolute path, or a path from tests/seed-reach, which is two levels above the
   project directories (work/<project>) bats runs in *)
fn put_bats (command: !$B.builder_v >> $B.builder_v, t: !tool): void = let
  fun loop {l:agz}{n:nat}{i:nat | i <= n} .<n - i>.
    (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, n), n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = put_byte_v(out, byte2int0($A.get<byte>(a, i)))
    in loop(out, a, n, i + 1) end
  val+ @tool_mk(a, n) = t
  val () = (if byte2int0($A.get<byte>(a, 0)) = 47 then () else put(command, "../../"))
  val () = loop(command, a, n, 0)
  prval () = fold@(t)
in put_byte_v(command, 10) end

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

fn show_file {sn:nat} (file: string sn): void = let
  val () = fileref_flush(stdout_ref)
  var c : $B.builder_v = $B.create()
  val () = put(c, "cat\n")
  val () = put(c, file)
  val _ = run_show(c)
in end

(* The failure: the message, the file that explains it, the work directory kept (keep-on-fail), status 1 *)
fn die_file {sa,sb,sf:nat} (what: string sa, detail: string sb, file: string sf): void = let
  val () = println! ("FAIL: ", what, detail, " [", file, "]")
  val () = show_file(file)
  val () = println! ("kept: tests/seed-reach/work (seed reach)")
in exit_void(1) end

fn die {sa,sb:nat} (what: string sa, detail: string sb): void = let
  val () = println! ("FAIL: ", what, detail)
  val () = println! ("kept: tests/seed-reach/work (seed reach)")
in exit_void(1) end

(* A step of setup that must succeed: rm, mkdir, cp, git *)
fn setup {sc:nat} (command: $B.builder_v, what: string sc): void =
  if run_log("", command, "setup.log") = 0 then () else die_file("setup: ", what, "setup.log")

fn put_file {sd,sr:nat} (dir: string sd, rest: string sr, text: $B.builder_v): void =
  if write_text(join(dir, rest), text) then () else die("cannot write ", rest)

fn dir_command {sp,sd,ss:nat} (front: string sp, dir: string sd, suffix: string ss): $B.builder_v = let
  var c : $B.builder_v = $B.create()
  val () = put(c, front)
  val () = put(c, dir)
  val () = put(c, suffix)
in c end

fun find_nul {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else find_nul(buf, k, p + 1)

datavtype given = given_none | given_some of tool

(* Where the word after the next NUL from p starts, k when there is none *)
fn after_nul {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [s:nat | s <= k] int s = let
  val zero = find_nul(buf, k, p)
in (if zero < k then zero + 1 else k) end

(* The word of the arguments in buf[0, k) that starts at start, copied *)
fn tool_of_buf {l:agz}{k:nat | k <= 4096}{s:nat | s <= k} (buf: !$A.arr(byte, l, 4096), k: int k, start: int s): given = let
  val stop = find_nul(buf, k, start)
  fun copy {l:agz}{la:agz}{n:pos}{s,e:nat | s <= e; e <= 4096}{j:nat | j <= n} .<n - j>.
    (src: !$A.arr(byte, l, 4096), dst: !$A.arr(byte, la, n), s: int s, e: int e, j: int j, n: int n): void =
    if j >= n then ()
    else if s + j >= e then ()
    else let
      val () = $A.set<byte>(dst, j, $A.int2byte($AR.low_byte(byte2int0($A.get<byte>(src, s + j)))))
    in copy(src, dst, s, e, j + 1, n) end
  val width = stop - start
in
  if width > 0 then let
    val dst = $A.alloc<byte>(width)
    val () = copy(buf, dst, start, stop, 0, width)
  in given_some(tool_mk(dst, width)) end
  else given_none()
end

(* The bats under test: the second word of the arguments *)
fn tool_of_args (): given = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val result = tool_of_buf(buf, k, after_nul(buf, k, 0))
  val () = $A.free<byte>(buf)
in result end

(* ============================================================
   The project and the case
   ============================================================ *)

(* bats in the project dir, as `bats` followed by words (lines), its output in log *)
fn bats_cmd {sw:nat} (t: !tool, words: string sw): $B.builder_v = let
  var c : $B.builder_v = $B.create()
  val () = put_bats(c, t)
  val () = put(c, words)
in c end

(* The file in the work directory is there *)
fn present {sf,sl:nat} (file: string sf, label: string sl): void =
  if path_exists(builder_of(file)) then () else die(label, ": no file ")

(* The file in the work directory is not there *)
fn absent {sf,sl:nat} (file: string sf, label: string sl): void =
  if path_exists(builder_of(file)) then die(label, ": a file is there") else ()

(* The program run in the work directory ends with status want *)
fn ends_with {sx,sl:nat} (command: string sx, want: int, label: string sl): void = let
  val status = run_log("", builder_of(command), "check.log")
in if status = want then () else die_file(label, ": unexpected status of ", "check.log") end

(* The two directories hold the same files with the same bytes, without what bootstrap-c.sh removes from the tree
   before it is checked in: the records of the build (its stamp, its names, its digests, its keys) and the objects *)
fn diff_command {sa,sb:nat} (a: string sa, b: string sb): $B.builder_v = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "diff\n-r\n-x\n.sats_changed\n-x\n.bats_toolchain\n-x\n.bats_depgen\n-x\n.bats_names\n")
  val () = put(c, "-x\n.bats_graph\n-x\n.bats_dg\n-x\n.patsopt_stdout*\n-x\n.bats_stamp\n-x\n.bats_stamp.new\n")
  val () = put(c, "-x\n.bats_cc\n-x\n.bats_libs\n-x\n.bats_link\n-x\n.bats_valid\n-x\n*.key\n-x\n*.o\n-x\n*.o.d\n-x\n.stash\n")
  val () = put(c, a)
  val () = put(c, "\n")
  val () = put(c, b)
in c end

fn same_output {sa,sb,sl:nat} (a: string sa, b: string sb, label: string sl): void =
  if run_split("", diff_command(a, b), "diff.out", "diff.err") = 0 then ()
  else die_file(label, ": the outputs differ", "diff.out")

fn differing_output {sa,sb,sl:nat} (a: string sa, b: string sb, label: string sl): void =
  if run_split("", diff_command(a, b), "diff.out", "diff.err") = 1 then ()
  else die_file(label, ": the outputs are the same, or diff failed", "diff.err")

(* src/<name>.bats: it staloads load (a line, or nothing) and f_<name> is expr *)
fn write_module {sd,sn,sl,se:nat} (dir: string sd, name: string sn, load: string sl, expr: string se): void = let
  var path : $B.builder_v = $B.create()
  val () = put(path, dir)
  val () = put(path, "/src/")
  val () = put(path, name)
  val () = put(path, ".bats")
  var text : $B.builder_v = $B.create()
  val () = put(text, "#include \"share/atspre_staload.hats\"\n")
  val () = put(text, load)
  val () = put(text, "\n#pub fn f_")
  val () = put(text, name)
  val () = put(text, " (): int\n\nimplement f_")
  val () = put(text, name)
  val () = put(text, " () = ")
  val () = put(text, expr)
  val () = put(text, "\n")
in (if write_text(path, text) then () else die("cannot write a module of ", dir)) end

(* src/bin/<name>.bats: it staloads load, and its program prints expr *)
fn write_bin {sd,sn,sl,se:nat} (dir: string sd, name: string sn, load: string sl, expr: string se): void = let
  var path : $B.builder_v = $B.create()
  val () = put(path, dir)
  val () = put(path, "/src/bin/")
  val () = put(path, name)
  val () = put(path, ".bats")
  var text : $B.builder_v = $B.create()
  val () = put(text, "#include \"share/atspre_staload.hats\"\n")
  val () = put(text, load)
  val () = put(text, "\nimplement main0 () = println! (")
  val () = put(text, expr)
  val () = put(text, ")\n")
in (if write_text(path, text) then () else die("cannot write a bin of ", dir)) end

(* A seed project of two bins: bats staloads kept, which staloads inner; other staloads dropped. inner and dropped are
   the modules the case changes, to the values given *)
fn write_project {sd,sx,sy:nat} (dir: string sd, inner: string sx, dropped: string sy): void = let
  val () = write_module(dir, "inner", "", inner)
  val () = write_module(dir, "kept", "staload \"inner.sats\"\n", "f_inner () + 1")
  val () = write_module(dir, "dropped", "", dropped)
  val () = write_bin(dir, "bats", "staload \"kept.sats\"\n", "f_kept ()")
in write_bin(dir, "other", "staload \"dropped.sats\"\n", "f_dropped ()") end

fn new_project {sd:nat} (dir: string sd): void = let
  val () = setup(dir_command("rm\n-rf\n", dir, ""), "rm project")
  val () = setup(dir_command("mkdir\n-p\n", dir, "/src/bin"), "mkdir project")
in put_file(dir, "/bats.toml", builder_of("[package]\nname = \"reach\"\nkind = \"bin\"\nseed = true\n")) end

(* bats build --to-c into out, a directory beside the project, from the project dir *)
fn built_into {sd,sw,sl:nat} (t: !tool, dir: string sd, words: string sw, log: string sl): void =
  if run_log(dir, bats_cmd(t, words), log) = 0 then () else die_file("bats build --to-c failed", "", log)

(* seed-reach: the seed is the modules the seed bin reaches (bats#756) *)
fn case_seed_reach (t: !tool): void = let
  val () = new_project("reach")
  val () = write_project("reach", "1", "1")
  val () = built_into(t, "reach", "build\n--to-c\n../first", "first.log")
  (* what the seed bin reaches, directly and through a module, is written, with the seed bin and its entry *)
  val () = present("first/src/kept.sats", "a module the seed bin staloads")
  val () = present("first/src/kept_dats.c", "the C of a module the seed bin staloads")
  val () = present("first/src/inner.sats", "a module the seed bin reaches through another")
  val () = present("first/src/inner_dats.c", "the C of a module the seed bin reaches through another")
  val () = present("first/src/bin/bats_dats.c", "the C of the seed bin")
  val () = present("first/_bats_entry_bats_dats.c", "the C of the seed bin's entry")
  (* what only the other bin reaches is not, nor is the other bin *)
  val () = absent("first/src/dropped.sats", "a module only the other bin staloads")
  val () = absent("first/src/dropped.dats", "a module only the other bin staloads")
  val () = absent("first/src/dropped_dats.c", "the C of a module only the other bin staloads")
  val () = absent("first/src/bin/other.sats", "the other bin")
  val () = absent("first/src/bin/other_dats.c", "the C of the other bin")
  val () = absent("first/_bats_entry_other.dats", "the entry of the other bin")
  val () = absent("first/_bats_entry_other_dats.c", "the C of the entry of the other bin")
  (* the seed's entry dynloads the modules written, and not the others *)
  val () = ends_with("grep\n-aq\n--\nkept.dats\nfirst/_bats_entry_bats.dats", 0, "the seed entry dynloads kept")
  val () = ends_with("grep\n-aq\n--\ndropped\nfirst/_bats_entry_bats.dats", 1, "the seed entry dynloads no module only the other bin reaches")
  (* a change to a module only the other bin reaches changes no byte of what --to-c writes *)
  val () = write_project("reach", "1", "2")
  val () = built_into(t, "reach", "build\n--to-c\n../second", "second.log")
  val () = same_output("first", "second", "a change to a module only the other bin reaches")
  (* a change to a module the seed bin reaches does *)
  val () = write_project("reach", "2", "2")
  val () = built_into(t, "reach", "build\n--to-c\n../third", "third.log")
in differing_output("second", "third", "a change to a module the seed bin reaches") end

fn run_all (t: !tool): void = case_seed_reach(t)

implement main0 () = let
  val given = tool_of_args()
in
  case+ given of
  | ~given_none() => let
      val () = println! ("usage: seed_reach <the bats under test: an absolute path, or a path from tests/seed-reach>")
    in exit_void(2) end
  | ~given_some(t) => let
      val _ = run_show(builder_of("rm\n-rf\nwork"))
      val _ = run_show(builder_of("mkdir\nwork"))
      val inside = chdir_to(builder_of("work"))
      val () = (if inside then () else exit_void(1))
      val () = run_all(t)
      val _ = chdir_to(builder_of(".."))
      val _ = run_show(builder_of("rm\n-rf\nwork"))
      val () = println! ("seed-reach: ok")
      val+ ~tool_mk(a, _) = t
    in $A.free<byte>(a) end
end
