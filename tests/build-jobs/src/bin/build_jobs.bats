(* build-jobs -- bats build --jobs: the compiles run J at once and are waited for before the link, every message comes in the order of the serial build, and what is written does not depend on J (bats#554; keyword: build-jobs; .claude/rules/build-jobs.md) *)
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

staload "overlap.sats"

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
fn put_times {sn:nat}{c:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn, count: int c): void = let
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
   The bats under test, and the steps of a case
   ============================================================ *)

datavtype tool = {l:agz}{n:pos} tool_mk of ($A.arr(byte, l, n), int n)

fn put_bats (command: !$B.builder_v >> $B.builder_v, t: !tool): void = let
  fun loop {l:agz}{n:nat}{i:nat | i <= n} .<n - i>.
    (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, n), n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = put_byte_v(out, byte2int0($A.get<byte>(a, i)))
    in loop(out, a, n, i + 1) end
  val+ @tool_mk(a, n) = t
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
  val () = println! ("kept: tests/build-jobs/work (build-jobs)")
in exit_void(1) end

fn die {sa,sb:nat} (what: string sa, detail: string sb): void = let
  val () = println! ("FAIL: ", what, detail)
  val () = println! ("kept: tests/build-jobs/work (build-jobs)")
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


(* ============================================================
   The stand-ins and the projects
   ============================================================ *)

(* The value of the environment variable name appended to out *)
fn put_env {sn:nat} (out: !$B.builder_v >> $B.builder_v, name: string sn): void = let
  val @(na, nn) = exact_path(builder_of(name))
  val buf = $A.alloc<byte>(4096)
  val got = $E.get_cstr(na, nn, buf, 4096)
  fun loop {l:agz}{k:nat | k <= 4096}{j:nat | j <= k} .<k - j>.
    (out: !$B.builder_v >> $B.builder_v, buf: !$A.arr(byte, l, 4096), k: int k, j: int j): void =
    if j >= k then ()
    else let
      val () = put_byte_v(out, byte2int0($A.get<byte>(buf, j)))
    in loop(out, buf, k, j + 1) end
  val k = (case+ got of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val () = loop(out, buf, k, 0)
  val () = $A.free<byte>(buf)
in $A.free<byte>(na) end

(* bats runs with the stand-in clang and getconf first in PATH (dist/debug of this project, seen from work/<project>),
   BATS_CACHE_DIR empty, BATS_SLOTS and BATS_LOCK_DIR unset; env is NAME=VALUE lines, then the bats words *)
fn bats_cmd {se,sw:nat} (t: !tool, env: string se, words: string sw): $B.builder_v = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "env\n-u\nBATS_SLOTS\n-u\nBATS_LOCK_DIR\nBATS_CACHE_DIR=\nPATH=../../dist/debug:")
  val () = put_env(c, "PATH")
  val () = put(c, "\nSTANDIN_DIR=../../dist/debug\n")
  val () = put(c, env)
  val () = put_bats(c, t)
  val () = put(c, words)
in c end

(* bats in the project dir, its stdout and stderr in two files; the status *)
fn bats_split {sd,se,sw,so,sr:nat} (t: !tool, dir: string sd, env: string se, words: string sw, out: string so, err: string sr): int =
  run_split(dir, bats_cmd(t, env, words), out, err)

#define BUILD "build\n--only\ndebug\n--only\nnative"

(* The log of the stand-in clang has had most n compiles at once and none is running at its end *)
fn overlap_is {sn,sl:nat} (log: string sn, expected: int, label: string sl): void = let
  val @(best, running) = log_overlap(builder_of(log))
in
  if best = expected && running = 0 then ()
  else let
    val () = println! ("FAIL: ", label, ": ", best, " compiles at once (expected ", expected, "), ", running, " still running at the end")
  in die_file(label, ": the log of the compiles ", log) end
end

fn text_is {sf,sx,sl:nat} (file: string sf, expected: string sx, label: string sl): void = let
  val _ = write_text(builder_of("expected.txt"), builder_of(expected))
  var c : $B.builder_v = $B.create()
  val () = put(c, "cmp\n-s\n")
  val () = put(c, file)
  val () = put(c, "\nexpected.txt")
in if run_log("", c, "cmp.log") = 0 then () else die_file(label, ": the content of ", file) end

(* The two files hold the same bytes *)
fn same_file {sa,sb,sl:nat} (a: string sa, b: string sb, label: string sl): void = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "cmp\n")
  val () = put(c, a)
  val () = put(c, "\n")
  val () = put(c, b)
in if run_log("", c, "cmp.log") = 0 then () else die_file(label, ": the files differ: ", "cmp.log") end

(* A line of the file matches pattern (grep -a, basic expressions) *)
fn has {sf,sp,sl:nat} (file: string sf, pattern: string sp, label: string sl): void = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "grep\n-aq\n--\n")
  val () = put(c, pattern)
  val () = put(c, "\n")
  val () = put(c, file)
in if run_log("", c, "grep.log") = 0 then () else die_file(label, ": no line matches ", file) end

(* The two build/ trees hold the same files with the same bytes, without the records and the objects (their debug info names their directory) *)
fn same_tree {sa,sb,sl:nat} (a: string sa, b: string sb, label: string sl): void = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "diff\n-r\n-x\n.bats_valid\n-x\n.stash\n-x\n.bats_graph\n-x\n*.o\n")
  val () = put(c, a)
  val () = put(c, "\n")
  val () = put(c, b)
in if run_split("", c, "tree.diff", "tree.err") = 0 then () else die_file(label, ": the trees differ", "tree.diff") end

(* The program of dir prints expected *)
fn prints {sd,sx,sl:nat} (dir: string sd, expected: string sx, label: string sl): void = let
  val status = run_split(dir, builder_of("./dist/debug/tf"), "program.out", "program.err")
  val () = (if status = 0 then () else die_file(label, ": the program failed", "program.err"))
in text_is("program.out", expected, label) end

(* A project of six modules and a binary, the program prints 21: eight compiles of C files of the project, which a build makes *)
fn module {sd,sn:nat} (dir: string sd, n: string sn): void = let
  var path : $B.builder_v = $B.create()
  val () = put(path, dir)
  val () = put(path, "/src/m")
  val () = put(path, n)
  val () = put(path, ".bats")
  var text : $B.builder_v = $B.create()
  val () = put(text, "#include \"share/atspre_staload.hats\"\n\n#pub fn f_")
  val () = put(text, n)
  val () = put(text, " (): int\n\nimplement f_")
  val () = put(text, n)
  val () = put(text, " () = ")
  val () = put(text, n)
  val () = put(text, "\n")
in (if write_text(path, text) then () else die("cannot write a module of ", dir)) end

fn project {sd:nat} (dir: string sd): void = let
  val () = setup(dir_command("rm\n-rf\n", dir, ""), "rm project")
  val () = setup(dir_command("mkdir\n-p\n", dir, "/src/bin"), "mkdir project")
  val () = put_file(dir, "/bats.toml", builder_of("[package]\nname = \"tf\"\nkind = \"bin\"\n"))
  val () = module(dir, "1")
  val () = module(dir, "2")
  val () = module(dir, "3")
  val () = module(dir, "4")
  val () = module(dir, "5")
  val () = module(dir, "6")
in put_file(dir, "/src/bin/tf.bats", builder_of("#include \"share/atspre_staload.hats\"\nstaload \"m1.sats\"\nstaload \"m2.sats\"\nstaload \"m3.sats\"\nstaload \"m4.sats\"\nstaload \"m5.sats\"\nstaload \"m6.sats\"\nimplement main0 () = println! (f_1 () + f_2 () + f_3 () + f_4 () + f_5 () + f_6 ())\n")) end

(* A build of a new project in dir that must pass: the compiles overlap as the log shows, the program prints 21 *)
fn overlaps {sd,se,sw,sg,sl:nat} (t: !tool, dir: string sd, env: string se, words: string sw, log: string sg, expected: int, label: string sl): void = let
  val () = project(dir)
  val status = bats_split(t, dir, env, words, "build.out", "build.err")
  val () = (if status = 0 then () else die_file(label, ": the build failed", "build.out"))
  val () = overlap_is(log, expected, label)
in prints(dir, "21\n", label) end

(* ============================================================
   The cases
   ============================================================ *)

(* jobs-count: --jobs 2 runs two compiles at once, and never three *)
fn case_jobs_count (t: !tool): void =
  overlaps(t, "jobs_two", "CC_LOG=../jobs_two.log\nCC_WAIT_FOR=2\n", "build\n--only\ndebug\n--only\nnative\n--jobs\n2", "jobs_two.log", 2, "--jobs 2")

(* jobs-short: -j is --jobs, and a count over what there is to compile runs them all *)
fn case_jobs_short (t: !tool): void = let
  val () = overlaps(t, "jobs_short", "CC_LOG=../jobs_short.log\nCC_WAIT_FOR=3\n", "build\n--only\ndebug\n--only\nnative\n-j\n3", "jobs_short.log", 3, "-j 3")
in overlaps(t, "jobs_one", "CC_LOG=../jobs_one.log\n", "build\n--only\ndebug\n--only\nnative\n--jobs\n1", "jobs_one.log", 1, "--jobs 1") end

(* jobs-cores: the default is the cores, which the stand-in getconf says are 3; the word cores is the same *)
fn case_jobs_cores (t: !tool): void = let
  val () = overlaps(t, "cores_default", "CC_LOG=../cores_default.log\nCC_WAIT_FOR=3\nGETCONF_ANSWER=3\n", BUILD, "cores_default.log", 3, "no --jobs")
in overlaps(t, "cores_word", "CC_LOG=../cores_word.log\nCC_WAIT_FOR=3\nGETCONF_ANSWER=3\n", "build\n--only\ndebug\n--only\nnative\n--jobs\ncores", "cores_word.log", 3, "--jobs cores") end

(* jobs-slots: BATS_SLOTS divides the count, rounded down, at least 1 *)
fn case_jobs_slots (t: !tool): void = let
  val () = overlaps(t, "slots_four", "CC_LOG=../slots_four.log\nCC_WAIT_FOR=2\nBATS_SLOTS=2\nBATS_LOCK_DIR=../slots\n", "build\n--only\ndebug\n--only\nnative\n--jobs\n4", "slots_four.log", 2, "BATS_SLOTS=2 --jobs 4")
in overlaps(t, "slots_cores", "CC_LOG=../slots_cores.log\nGETCONF_ANSWER=3\nBATS_SLOTS=2\nBATS_LOCK_DIR=../slots\n", BUILD, "slots_cores.log", 1, "BATS_SLOTS=2 and 3 cores") end

(* jobs-getconf: a getconf that gives no number from 1 up is said once and is 1 core *)
fn case_jobs_getconf (t: !tool): void = let
  val () = overlaps(t, "getconf_word", "CC_LOG=../getconf_word.log\nGETCONF_ANSWER=many\n", BUILD, "getconf_word.log", 1, "getconf says a word")
  val () = has("build.err", "^warning: getconf _NPROCESSORS_ONLN gave no number from 1 up, so --jobs cores is 1$", "getconf says a word, said")
  val () = overlaps(t, "getconf_fails", "CC_LOG=../getconf_fails.log\n", BUILD, "getconf_fails.log", 1, "getconf fails")
  var c : $B.builder_v = $B.create()
  val () = put(c, "grep\n-ac\n^warning: getconf\nbuild.err")
  val _ = run_split("", c, "warnings.out", "warnings.err")
in text_is("warnings.out", "1\n", "getconf fails, said once") end

(* jobs-same: the files of build/ and what bats printed are the same for --jobs 1, 2 and cores *)
fn case_jobs_same (t: !tool): void = let
  val env = "GETCONF_ANSWER=3\n"
  val () = project("same_one")
  val s1 = bats_split(t, "same_one", env, "build\n--only\ndebug\n--only\nnative\n--jobs\n1", "same_one.out", "same_one.err")
  val () = project("same_two")
  val s2 = bats_split(t, "same_two", env, "build\n--only\ndebug\n--only\nnative\n--jobs\n2", "same_two.out", "same_two.err")
  val () = project("same_cores")
  val s3 = bats_split(t, "same_cores", env, "build\n--only\ndebug\n--only\nnative\n--jobs\ncores", "same_cores.out", "same_cores.err")
  val () = (if s1 = 0 && s2 = 0 && s3 = 0 then () else die_file("a build failed", "", "same_one.err"))
  val () = same_file("same_one.out", "same_two.out", "stdout of --jobs 1 and 2")
  val () = same_file("same_one.out", "same_cores.out", "stdout of --jobs 1 and cores")
  val () = same_file("same_one.err", "same_two.err", "stderr of --jobs 1 and 2")
  val () = same_file("same_one.err", "same_cores.err", "stderr of --jobs 1 and cores")
  val () = same_tree("same_one/build", "same_two/build", "build/ of --jobs 1 and 2")
in same_tree("same_one/build", "same_cores/build", "build/ of --jobs 1 and cores") end

(* jobs-invalid: a value that is not a number from 1 or the word cores is refused before anything is run *)
fn refused {sd,sw,sl:nat} (t: !tool, dir: string sd, words: string sw, label: string sl): void = let
  val () = project(dir)
  val status = bats_split(t, dir, "", words, "refused.out", "refused.err")
  val () = (if status = 1 then () else die_file(label, ": the status is not 1", "refused.err"))
  val () = text_is("refused.err", "error: --jobs takes a number from 1 or the word cores\n", label)
in (if path_exists(join(dir, "/build")) then die(label, ": a build/ was made") else ()) end

fn case_jobs_invalid (t: !tool): void = let
  val () = refused(t, "refused_zero", "build\n--jobs\n0", "--jobs 0")
  val () = refused(t, "refused_word", "build\n--jobs\nmany", "--jobs many")
  val () = refused(t, "refused_digits", "build\n--jobs\n2x", "--jobs 2x")
  val () = refused(t, "refused_empty", "build\n--jobs\n\n--only\ndebug", "--jobs with an empty value")
  val () = refused(t, "refused_check", "check\n-j\n0", "check -j 0")
  val () = project("check_jobs")
  val status = bats_split(t, "check_jobs", "", "check\n--jobs\n2", "check_jobs.out", "check_jobs.err")
in (if status = 0 then () else die_file("check --jobs 2 failed", "", "check_jobs.err")) end

(* A project of two modules, both of which the stand-in fails to compile *)
fn small_project {sd:nat} (dir: string sd): void = let
  val () = setup(dir_command("rm\n-rf\n", dir, ""), "rm project")
  val () = setup(dir_command("mkdir\n-p\n", dir, "/src/bin"), "mkdir project")
  val () = put_file(dir, "/bats.toml", builder_of("[package]\nname = \"tf\"\nkind = \"bin\"\n"))
  val () = module(dir, "1")
  val () = module(dir, "2")
in put_file(dir, "/src/bin/tf.bats", builder_of("#include \"share/atspre_staload.hats\"\nstaload \"m1.sats\"\nstaload \"m2.sats\"\nimplement main0 () = println! (f_1 () + f_2 ())\n")) end

(* The messages of a build with failing compiles: the compiler's and the notes, not the linker's (which names the directory) *)
fn messages_of {sf,so:nat} (out: string sf, messages: string so): void = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "grep\n-a\n-e\n^stand-in\n-e\n^error: cc failed\n")
  val () = put(c, out)
  val s = run_split("", c, messages, "messages.err")
in (if s = 0 then () else die_file("no message of a failing compile in ", out, out)) end

(* jobs-failure: two compiles fail, the second finishing first: both messages, in the order of --jobs 1, and no compile is left running *)
fn case_jobs_failure (t: !tool): void = let
  val () = small_project("fail_one")
  val s1 = bats_split(t, "fail_one", "CC_LOG=../fail_one.log\nCC_FAIL_A=m1_dats.c\nCC_FAIL_B=m2_dats.c\n", "build\n--only\ndebug\n--only\nnative\n--jobs\n1", "fail_one.out", "fail_one.err")
  val () = (if s1 = 1 then () else die_file("--jobs 1 with two failing compiles did not fail with 1", "", "fail_one.out"))
  val () = messages_of("fail_one.out", "fail_one.msgs")
  val () = has("fail_one.msgs", "^error: cc failed for src module m1_dats.c", "the first failing module is said")
  val () = has("fail_one.msgs", "^error: cc failed for src module m2_dats.c", "the second failing module is said")
  val () = overlap_is("fail_one.log", 1, "--jobs 1 with failures")
  (* the module whose compile starts first is the slow one, so the second failure comes first and is not the one said first *)
  val _ = run_split("", builder_of("grep\n-a\n-m1\n-e\nm1_dats.c\n-e\nm2_dats.c\nfail_one.log"), "first.txt", "first.err")
  val m1_first = (run_split("", builder_of("grep\n-aq\nm1_dats.c\nfirst.txt"), "first.out", "first.err") = 0): bool
  val () = small_project("fail_two")
  val s2 = bats_split(t, "fail_two", (if m1_first then "CC_LOG=../fail_two.log\nCC_WAIT_FOR=2\nCC_SLOW=m1_dats.c\nCC_FAIL_A=m1_dats.c\nCC_FAIL_B=m2_dats.c\n" else "CC_LOG=../fail_two.log\nCC_WAIT_FOR=2\nCC_SLOW=m2_dats.c\nCC_FAIL_A=m1_dats.c\nCC_FAIL_B=m2_dats.c\n"), "build\n--only\ndebug\n--only\nnative\n--jobs\n2", "fail_two.out", "fail_two.err")
  val () = (if s2 = 1 then () else die_file("--jobs 2 with two failing compiles did not fail with 1", "", "fail_two.out"))
  val () = overlap_is("fail_two.log", 2, "--jobs 2 with failures")
  val () = messages_of("fail_two.out", "fail_two.msgs")
in same_file("fail_one.msgs", "fail_two.msgs", "the messages of --jobs 1 and 2") end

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

(* The word of the arguments in buf[0, k) that starts at start, copied; it must be an absolute path *)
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
    val first = byte2int0($A.get<byte>(dst, 0))
  in
    if first = 47 then given_some(tool_mk(dst, width))
    else let val () = $A.free<byte>(dst) in given_none() end
  end
  else given_none()
end

(* The bats under test: the second word of the arguments *)
fn tool_of_args (): given = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val result = tool_of_buf(buf, k, after_nul(buf, k, 0))
  val () = $A.free<byte>(buf)
in result end


(* jobs-stderr: a failing compile that writes far more than a pipe holds ends, and its first 65536 bytes are printed, then the note *)
fn case_jobs_stderr (t: !tool): void = let
  val () = small_project("stderr_big")
  val s = bats_split(t, "stderr_big", "CC_FAIL_A=m1_dats.c\nCC_BIG=m1_dats.c\n", "build\n--only\ndebug\n--only\nnative\n--jobs\n2", "stderr_big.out", "stderr_big.err")
  val () = (if s = 1 then () else die_file("a failing compile of 200000 bytes did not fail with 1", "", "stderr_big.out"))
  val found = run_split("", builder_of("grep\n-aq\n--\n^x\\{32767\\}x\\{32726\\}error: cc failed for src module m1_dats.c$\nstderr_big.out"), "grep.out", "grep.err")
in (if found = 0 then () else die("the first 65536 bytes of the compiler's messages, then the note, are not in stderr_big.out", "")) end

(* jobs-noisy: a compile that succeeds and writes far more than a pipe holds to stderr is a success (the pipe is read to its end, not closed under the writer) *)
fn case_jobs_noisy (t: !tool): void =
  overlaps(t, "noisy", "CC_LOG=../noisy.log\nCC_NOISY=m1_dats.c\nCC_WAIT_FOR=2\n", "build\n--only\ndebug\n--only\nnative\n--jobs\n2", "noisy.log", 2, "a successful compile with 200000 bytes on stderr")

(* A project whose binary is a wasm one: two compiles of C files of the project (the entry and the binary), then wasm-ld *)
fn wasm_project {sd:nat} (dir: string sd): void = let
  val () = setup(dir_command("rm\n-rf\n", dir, ""), "rm project")
  val () = setup(dir_command("mkdir\n-p\n", dir, "/src/bin"), "mkdir project")
  val () = put_file(dir, "/bats.toml", builder_of("[package]\nname = \"wz\"\nkind = \"bin\"\n"))
in put_file(dir, "/src/bin/web.bats", builder_of("#target wasm binary\n\nimplement main0 () = ()\n")) end

(* jobs-wasm: the two wasm compiles run at once and have ended before wasm-ld reads their objects (the drain before wasm-ld) *)
fn case_jobs_wasm (t: !tool): void = let
  val () = wasm_project("wasm_two")
  val status = bats_split(t, "wasm_two", "CC_LOG=../wasm_two.log\nCC_WAIT_FOR=2\n", "build\n--only\ndebug\n--only\nwasm\n--jobs\n2", "wasm_two.out", "wasm_two.err")
  val () = (if status = 0 then () else die_file("--only wasm --jobs 2: the build failed", "", "wasm_two.out"))
  val () = overlap_is("wasm_two.log", 2, "--only wasm --jobs 2")
in (if path_exists(join("wasm_two", "/dist/debug/web.wasm")) then () else die("--only wasm --jobs 2: no dist/debug/web.wasm", "")) end

(* The words of a command for the bats under test, run with the real clang: tool and words *)
fn plain_bats {sw:nat} (t: !tool, words: string sw): $B.builder_v = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "env\n-u\nBATS_CACHE_DIR\n-u\nBATS_SLOTS\n-u\nBATS_LOCK_DIR\n")
  val () = put_bats(c, t)
  val () = put(c, words)
in c end

(* The driver run with the stand-in clang, which fails both compiles; how many compiles of the log ran at once *)
fn twice_run {sw,sg,sl:nat} (which: string sw, env: string sg, log: string sl, expected: int): void = let
  var c : $B.builder_v = $B.create()
  val () = put(c, "env\nPATH=../../dist/debug:")
  val () = put_env(c, "PATH")
  val () = put(c, "\nSTANDIN_DIR=../../dist/debug\nCC_WAIT_FOR=2\nCC_FAIL_A=one_dats.c\nCC_FAIL_B=two_dats.c\n")
  val () = put(c, env)
  val () = put(c, "./dist/debug/twice\n")
  val () = put(c, which)
  val _ = run_split("twice", c, "twice.out", "twice.err")
in overlap_is(log, expected, which) end

(* jobs-twice: a second submission of one object waits for the first (bats#567): the driver, built with a copy of
   bats's helpers module and the checkout's lock and locked bats_modules (so no repository is fetched), submits one
   object twice with --jobs 2 and the two compiles never run at once; two objects do, so the wait is of the object,
   not of the pool *)
fn case_jobs_twice (t: !tool): void = let
  val () = setup(builder_of("rm\n-rf\ntwice"), "rm twice")
  val () = setup(builder_of("mkdir\n-p\ntwice/src/bin"), "mkdir twice")
  val () = setup(builder_of("cp\n../../../src/helpers.bats\ntwice/src/helpers.bats"), "copy the helpers module")
  val () = setup(builder_of("cp\n../../../bats.lock\ntwice/bats.lock"), "copy the lock")
  val () = setup(builder_of("cp\n-R\n../../../bats_modules\ntwice/bats_modules"), "copy the locked packages")
  val () = setup(builder_of("cp\n../driver/twice.bats\ntwice/src/bin/twice.bats"), "copy the driver")
  val () = put_file("twice", "/bats.toml", builder_of("[package]\nname = \"twice\"\nkind = \"bin\"\n\n[dependencies]\n\"argparse\" = \"\"\n\"arith\" = \"\"\n\"array\" = \"\"\n\"builder\" = \"\"\n\"env\" = \"\"\n\"file\" = \"\"\n\"list\" = \"\"\n\"path\" = \"\"\n\"process\" = \"\"\n\"result\" = \"\"\n\"sha256\" = \"\"\n\"str\" = \"\"\n\"toml\" = \"\"\n"))
  val c = plain_bats(t, "build\n--only\ndebug\n--only\nnative")
  val status = run_split("twice", c, "twice_build.out", "twice_build.err")
  val () = (if status = 0 then () else die_file("the driver of jobs-twice did not build", "", "twice_build.out"))
  val () = twice_run("same", "CC_LOG=../twice_same.log\n", "twice_same.log", 1)
  val () = has("twice.out", "^stand-in clang: one_dats.c failed$", "same: the compiler's message")
in twice_run("apart", "CC_LOG=../twice_apart.log\n", "twice_apart.log", 2) end

(* The project of six modules, the .dats of m2 and m5 a directory each, so their emits fail at the write (keyword: emit jobs) *)
fn emit_failing_project {sd:nat} (dir: string sd): void = let
  val () = project(dir)
  val () = setup(dir_command("mkdir\n-p\n", dir, "/build/src/m2.dats"), "mkdir m2.dats")
in setup(dir_command("mkdir\n-p\n", dir, "/build/src/m5.dats"), "mkdir m5.dats") end

(* jobs-emit: a check whose emits run as children (--jobs 3) says the two failed emits, each write's error and
   its note, in module order, exactly as --jobs 1 does in bats itself, fails with 1, and leaves the same build/ *)
fn case_jobs_emit (t: !tool): void = let
  val () = emit_failing_project("emit_one")
  val s1 = bats_split(t, "emit_one", "", "check\n--jobs\n1", "emit_one.out", "emit_one.err")
  val () = emit_failing_project("emit_three")
  val s3 = bats_split(t, "emit_three", "", "check\n--jobs\n3", "emit_three.out", "emit_three.err")
  val () = (if s1 = 1 && s3 = 1 then () else die_file("a check with two failing emits did not fail with 1", "", "emit_three.out"))
  val () = text_is("emit_three.out", "warning: preprocess failed for src/m2.bats\nwarning: preprocess failed for src/m5.bats\n", "the notes of --jobs 3, in module order")
  val () = text_is("emit_three.err", "error: cannot write 'build/src/m2.dats': Is a directory (os error 21)\nerror: cannot write 'build/src/m5.dats': Is a directory (os error 21)\n", "the write errors of --jobs 3, in module order")
  val () = same_file("emit_one.out", "emit_three.out", "stdout of failing emits, --jobs 1 and 3")
  val () = same_file("emit_one.err", "emit_three.err", "stderr of failing emits, --jobs 1 and 3")
in same_tree("emit_one/build", "emit_three/build", "build/ of failing emits, --jobs 1 and 3") end

(* Module n of dir changed so that its .sats changes: a second public function (keyword: emit jobs) *)
fn changed_module {sd,sn:nat} (dir: string sd, n: string sn): void = let
  var path : $B.builder_v = $B.create()
  val () = put(path, dir)
  val () = put(path, "/src/m")
  val () = put(path, n)
  val () = put(path, ".bats")
  var text : $B.builder_v = $B.create()
  val () = put(text, "#include \"share/atspre_staload.hats\"\n\n#pub fn f_")
  val () = put(text, n)
  val () = put(text, " (): int\n\n#pub fn g_")
  val () = put(text, n)
  val () = put(text, " (): int\n\nimplement f_")
  val () = put(text, n)
  val () = put(text, " () = ")
  val () = put(text, n)
  val () = put(text, "\n\nimplement g_")
  val () = put(text, n)
  val () = put(text, " () = 0\n")
in (if write_text(path, text) then () else die("cannot write a module of ", dir)) end

(* The project in dir, checked once with --jobs 1, so its build/ and stamp are there for the next check *)
fn checked_project {sd:nat} (t: !tool, dir: string sd): void = let
  val () = project(dir)
  val s = bats_split(t, dir, "", "check\n--jobs\n1", "first.out", "first.err")
in (if s = 0 then () else die_file("the first check of ", dir, "first.err")) end

(* The mode of dir/build set; false when it cannot be *)
fn build_mode {sd:nat} (dir: string sd, mode: int): bool = let
  val @(pa, pn) = exact_path(join(dir, "/build"))
  val @(fz, bv) = $A.freeze<byte>(pa)
  val r = $F.file_chmod(bv, pn, mode)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ r of
  | ~$R.ok(_) => true
  | ~$R.err(_) => false
end

(* Whether dir/build can be opened for reading, as bats's lock test opens it (emit_locks_refused) *)
fn build_opens {sd:nat} (dir: string sd): bool = let
  val @(pa, pn) = exact_path(join(dir, "/build"))
  val @(fz, bv) = $A.freeze<byte>(pa)
  val opened = $F.file_open(bv, pn, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.ok(fd) => let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in true end
  | ~$R.err(_) => false
end

(* jobs-locks-refused: a build/ that cannot be opened, so not locked (EACCES, the arm ENOLCK takes): a --jobs 3
   check runs every emit in bats itself and says, writes and answers exactly what --jobs 1 does *)
fn case_jobs_locks_refused (t: !tool): void = let
  val () = checked_project(t, "locks_one")
  val () = checked_project(t, "locks_three")
  val () = (if build_mode("locks_one", 192) && build_mode("locks_three", 192) then ()
    else die("cannot set the mode of build/ to 0300", ""))
in
  if build_opens("locks_three") then let
    val _ = build_mode("locks_one", 448)
    val _ = build_mode("locks_three", 448)
  in println! ("SKIP locks-refused (build/ was opened: run as a user without CAP_DAC_READ_SEARCH)") end
  else let
    val () = changed_module("locks_one", "2")
    val () = changed_module("locks_one", "5")
    val () = changed_module("locks_three", "2")
    val () = changed_module("locks_three", "5")
    val s1 = bats_split(t, "locks_one", "", "check\n--jobs\n1", "locks_one.out", "locks_one.err")
    val s3 = bats_split(t, "locks_three", "", "check\n--jobs\n3", "locks_three.out", "locks_three.err")
    val () = (if build_mode("locks_one", 448) && build_mode("locks_three", 448) then ()
      else die("cannot set the mode of build/ back to 0700", ""))
    val () = (if s1 = 0 then () else die_file("--jobs 1 with a build/ that refuses its lock failed", "", "locks_one.err"))
    val () = (if s3 = 0 then () else die_file("--jobs 3 with a build/ that refuses its lock failed", "", "locks_three.err"))
    val () = same_file("locks_one.out", "locks_three.out", "stdout of a build/ that refuses its lock, --jobs 1 and 3")
    val () = same_file("locks_one.err", "locks_three.err", "stderr of a build/ that refuses its lock, --jobs 1 and 3")
  in same_tree("locks_one/build", "locks_three/build", "build/ that refuses its lock, --jobs 1 and 3") end
end

(* jobs-stamp: five .sats change in one --jobs 3 check, so the children take the emit lock in turn: the stamp,
   build/ and what is said are those of --jobs 1 *)
fn case_jobs_stamp (t: !tool): void = let
  val () = checked_project(t, "stamp_one")
  val () = checked_project(t, "stamp_three")
  val () = changed_module("stamp_one", "1")
  val () = changed_module("stamp_one", "2")
  val () = changed_module("stamp_one", "3")
  val () = changed_module("stamp_one", "4")
  val () = changed_module("stamp_one", "5")
  val () = changed_module("stamp_three", "1")
  val () = changed_module("stamp_three", "2")
  val () = changed_module("stamp_three", "3")
  val () = changed_module("stamp_three", "4")
  val () = changed_module("stamp_three", "5")
  val s1 = bats_split(t, "stamp_one", "", "check\n--jobs\n1", "stamp_one.out", "stamp_one.err")
  val s3 = bats_split(t, "stamp_three", "", "check\n--jobs\n3", "stamp_three.out", "stamp_three.err")
  val () = (if s1 = 0 && s3 = 0 then () else die_file("a check of five changed .sats failed", "", "stamp_three.err"))
  val () = same_file("stamp_one/build/.sats_changed", "stamp_three/build/.sats_changed", "the stamp of five changed .sats, --jobs 1 and 3")
  val () = same_file("stamp_one.out", "stamp_three.out", "stdout of five changed .sats, --jobs 1 and 3")
  val () = same_file("stamp_one.err", "stamp_three.err", "stderr of five changed .sats, --jobs 1 and 3")
in same_tree("stamp_one/build", "stamp_three/build", "build/ of five changed .sats, --jobs 1 and 3") end

(* A module whose implement has the wrong type, so patsopt fails on it *)
fn bad_module {sd,sn:nat} (dir: string sd, n: string sn): void = let
  var path : $B.builder_v = $B.create()
  val () = put(path, dir)
  val () = put(path, "/src/m")
  val () = put(path, n)
  val () = put(path, ".bats")
  var text : $B.builder_v = $B.create()
  val () = put(text, "#include \"share/atspre_staload.hats\"\n\n#pub fn f_")
  val () = put(text, n)
  val () = put(text, " (): int\n\nimplement f_")
  val () = put(text, n)
  val () = put(text, " () = \"not an int\"\n")
in (if write_text(path, text) then () else die("cannot write a module of ", dir)) end

fn failing_project {sd:nat} (dir: string sd): void = let
  val () = setup(dir_command("rm\n-rf\n", dir, ""), "rm project")
  val () = setup(dir_command("mkdir\n-p\n", dir, "/src/bin"), "mkdir project")
  val () = put_file(dir, "/bats.toml", builder_of("[package]\nname = \"tf\"\nkind = \"bin\"\n"))
  val () = module(dir, "1")
  val () = bad_module(dir, "2")
  val () = bad_module(dir, "3")
  val () = module(dir, "4")
  val () = bad_module(dir, "5")
in put_file(dir, "/src/bin/tf.bats", builder_of("#include \"share/atspre_staload.hats\"\nstaload \"m1.sats\"\nstaload \"m2.sats\"\nstaload \"m3.sats\"\nstaload \"m4.sats\"\nstaload \"m5.sats\"\nimplement main0 () = println! (f_1 () + f_2 () + f_3 () + f_4 () + f_5 ())\n")) end

(* jobs-patsopt-failure (bats#563): three of five modules fail in patsopt, run with --jobs 4: the build fails with 1, the first failure
   in module order is said once and mapped to its .bats file, and what is said and what is written are those of --jobs 1 *)
fn case_jobs_patsopt_failure (t: !tool): void = let
  val () = failing_project("pf")
  val s1 = bats_split(t, "pf", "", "build\n--only\ndebug\n--only\nnative\n--jobs\n1", "pf_one.out", "pf_one.err")
  (* the same directory again, with no build/ (a message names the directory); the first run's build/ is kept to be compared *)
  val () = setup(builder_of("rm\n-rf\npf_one_build"), "rm pf_one_build")
  val () = setup(builder_of("mv\npf/build\npf_one_build"), "mv pf/build")
  val s4 = bats_split(t, "pf", "", "build\n--only\ndebug\n--only\nnative\n--jobs\n4", "pf_four.out", "pf_four.err")
  val () = (if s1 = 1 then () else die_file("--jobs 1 with failing modules did not fail with 1", "", "pf_one.err"))
  val () = (if s4 = 1 then () else die_file("--jobs 4 with failing modules did not fail with 1", "", "pf_four.err"))
  val () = has("pf_four.err", "m2.bats", "the first failing module is said, mapped to its .bats file")
  val () = same_file("pf_one.out", "pf_four.out", "stdout of failing patsopt runs, --jobs 1 and 4")
  val () = same_file("pf_one.err", "pf_four.err", "stderr of failing patsopt runs, --jobs 1 and 4")
in same_tree("pf_one_build", "pf/build", "build/ of failing patsopt runs, --jobs 1 and 4") end

fn run_all (t: !tool): void = let
  val () = case_jobs_count(t)
  val () = case_jobs_short(t)
  val () = case_jobs_cores(t)
  val () = case_jobs_slots(t)
  val () = case_jobs_getconf(t)
  val () = case_jobs_same(t)
  val () = case_jobs_invalid(t)
  val () = case_jobs_failure(t)
  val () = case_jobs_patsopt_failure(t)
  val () = case_jobs_stderr(t)
  val () = case_jobs_noisy(t)
  val () = case_jobs_emit(t)
  val () = case_jobs_locks_refused(t)
  val () = case_jobs_stamp(t)
  val () = case_jobs_wasm(t)
in case_jobs_twice(t) end

implement main0 () = let
  val given = tool_of_args()
in
  case+ given of
  | ~given_none() => let
      val () = println! ("usage: build_jobs <absolute path of the bats under test>")
    in exit_void(2) end
  | ~given_some(t) => let
      val _ = run_show(builder_of("rm\n-rf\nwork"))
      val _ = run_show(builder_of("mkdir\nwork"))
      val inside = chdir_to(builder_of("work"))
      val () = (if inside then () else exit_void(1))
      val () = run_all(t)
      val _ = chdir_to(builder_of(".."))
      val _ = run_show(builder_of("rm\n-rf\nwork"))
      val () = println! ("build-jobs: ok")
      val+ ~tool_mk(a, _) = t
    in $A.free<byte>(a) end
end
