(* tool-dispatch -- bats <word>, for a word the core does not know, replaces itself with bats-<word> from beside its
   own executable, else from PATH, with the arguments after the word and the environment unchanged; with neither it
   prints the usage error with status 0, as at 9676871 (bats#755, step 1 of bats#501; keyword: tool dispatch).
   work/beside holds a copy of the bats under test and the stand-in tool_beside as bats-probe; work/onpath, put first
   on PATH, holds the stand-in tool_on_path as bats-probe and as bats-pathonly. Each stand-in prints who it is, its
   arguments and TOOL_DISPATCH_MARK, and exits 3, so its status is bats's only when bats was replaced. Cases:
     beside: bats probe one 'two words' --help runs work/beside/bats-probe, not the one on PATH;
     path: bats pathonly a -- b runs work/onpath/bats-pathonly;
     none: bats nosuchtool x prints expected/none.txt and exits 0.
   Written in bats: the programs it runs are the bats under test, rm, mkdir, cp and diff, third-party tools used as
   they are. usage, from tests/tool-dispatch: dist/debug/tool_dispatch <path of the bats under test> *)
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
   The arguments: argv as NUL-terminated words in a buffer
   ============================================================ *)

datavtype arguments = {l:agz}{k:nat | k <= 4096} arguments_mk of ($A.arr(byte, l, 4096), int k)

(* The end of the word that starts at p *)
fun word_end {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else word_end(buf, k, p + 1)

(* The bytes buf[p, e) put on out *)
fun copy_bytes {l:agz}{e:nat | e <= 4096}{p:nat | p <= e} .<e - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e, out: !$B.builder_v >> $B.builder_v): void =
  if p >= e then ()
  else let
    val () = (if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(byte2int0($A.get<byte>(buf, p)))) else ())
  in copy_bytes(buf, p + 1, e, out) end

(* Word 1, the bats under test; empty when there is none *)
fn bats_under_test (given: !arguments): $B.builder_v = let
  val+ @arguments_mk(buf, k) = given
  val first = word_end(buf, k, 0)
  var b : $B.builder_v = $B.create()
  val start = min(first + 1, k)
  val stop = word_end(buf, k, start)
  val () = copy_bytes(buf, start, stop, b)
  prval () = fold@(given)
in b end

fn arguments_read (): arguments = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
in arguments_mk(buf, k) end

fn arguments_free (given: arguments): void = let
  val+ ~arguments_mk(buf, _) = given
in $A.free<byte>(buf) end

(* expected/none.txt is here, so the working directory is tests/tool-dispatch *)
fn in_test_directory (): bool = let
  val path = $A.alloc<byte>(18)
  val () = $A.write_text(path, 0, $A.text_lit("expected/none.txt"), 17)
  val @(frozen, borrowed) = $A.freeze<byte>(path)
  val found = $F.file_exists(borrowed, 18)
  val () = $A.drop<byte>(frozen, borrowed)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in found end

(* ============================================================
   Running a program
   ============================================================ *)

(* A program's path with its NUL proved (process's NUL_AT) *)
datavtype program =
  | {l:agz}{n:pos}{cs:$A.cells}{k:nat | k < n} program_mk of ($P.NUL_AT(cs, n, k) | $A.barr(l, n, cs))

(* A tool found on PATH, or a path with a '/' *)
fn tool {sn:nat | sn < $B.BUILDER_CAP} (name: string sn): program = let
  val (nul | path) = $P.path_of_string_proved(name)
in program_mk(nul | path) end

fn entry (b: $B.builder_v): $P.arg_entry = let
  val @(a, n) = $B.into_arr(b)
in @(a, n) end

(* The text s appended to out *)
fn put_text {sn:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn): void = let
  fun loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
    (out: !$B.builder_v >> $B.builder_v, s: string sl, slen: int sl, i: int i): void =
    if i >= slen then ()
    else let
      val () = (if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(char2int0(string_get_at(s, i)))) else ())
    in loop(out, s, slen, i + 1) end
in loop(out, s, g1u2i(string1_length(s)), 0) end

(* A word of a command *)
fn text {sn:nat} (s: string sn): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = put_text(b, s)
  val kept = b
in entry(kept) end

(* How a run ended: an exit with its status, or anything else, said *)
datavtype ending = Exited of (int) | Ended of (string, int)

fn ending_of (outcome: $P.child_outcome): ending =
  case+ outcome of
  | ~$P.child_exited(status) => Exited(status)
  | ~$P.child_signaled(signal) => Ended("was ended by signal", signal)
  | ~$P.child_wait_failed(errno) => Ended("could not be waited for, errno", errno)
  | ~$P.child_wait_unexpected(raw) => Ended("ended with a wait status that is neither an exit nor a signal", raw)

(* The stream a run's stdout goes to: the file out, created afresh, else this process's *)
fn stdout_to {sn:nat} (out: string sn): $P.stream_config(false) =
  if string1_length(out) = 0 then $P.inherit()
  else let
    var b : $B.builder_v = $B.create()
    val () = put_text(b, out)
    val @(small, len) = $B.into_arr(b)
    val path = $A.alloc<byte>(len + 1)
    val @(fz_s, bv_s) = $A.freeze<byte>(small)
    val @(head, rest) = $A.borrow_split<byte>(fz_s, bv_s, len)
    val () = $A.write_borrow(path, 0, head, len)
    val () = $A.drop<byte>(fz_s, $A.borrow_join<byte>(fz_s, head, rest))
    val () = $A.free<byte>($A.thaw<byte>(fz_s))
    val @(fz, bv) = $A.freeze<byte>(path)
    val opened = $F.file_open(bv, len + 1, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ opened of
    | ~$R.ok(fd) => $P.inherit_fd(fd)
    | ~$R.err(_) => $P.dev_null()
  end

(* argv run by program with this process's environment plus extra, its stdout to out ("" for this process's) *)
fn run {so:nat}
  (program: program, argv: $L.listv($P.arg_entry), extra: $L.listv($P.arg_entry), out: string so): ending = let
  val () = fileref_flush(stdout_ref)
  val+ ~program_mk(nul | exec) = program
  val @(fz, bv) = $A.barr_freeze(exec)
  val spawned = $P.spawn_inherit_env_with_proved(nul | bv, argv, extra, $P.dev_null(), stdout_to(out), $P.inherit())
  val ended = (case+ spawned of
    | ~$R.ok(pipes) => let
        val+ ~$P.spawn_pipes_mk(child, in_end, out_end, err_end) = pipes
        val () = $P.pipe_end_close(in_end)
        val () = $P.pipe_end_close(out_end)
        val () = $P.pipe_end_close(err_end)
      in ending_of($P.child_wait_outcome(child)) end
    | ~$R.err(errno) => Ended("could not start, errno", errno)): ending
  val () = $A.cborrow_drop(fz, bv)
  val () = $A.barr_free($A.barr_thaw(fz))
in ended end

fn no_extra (): $L.listv($P.arg_entry) = $L.list_vt_nil()

(* 0 when the run exited with status; else 1, the step said *)
fn exits_with (words: string, status: int, e: ending): int =
  case+ e of
  | ~Exited(n) => if n = status then 0 else let
      val () = println! ("FAIL: ", words, " exited with status ", n, ", not ", status)
    in 1 end
  | ~Ended(how, n) => let
      val () = println! ("FAIL: ", words, " ", how, " ", n)
    in 1 end

(* ============================================================
   The setup and the cases
   ============================================================ *)

fn step {sa,sb:nat | sa < $B.BUILDER_CAP} (words: string, name: string sa, a: string sb, b: $P.arg_entry): int =
  exits_with(words, 0, run(tool(name), $L.list_vt_cons(text(name), $L.list_vt_cons(text(a), $L.list_vt_cons(b, $L.list_vt_nil()))), no_extra(), ""))

fn copy {sf,st:nat} (words: string, from: string sf, to: string st): int =
  exits_with(words, 0, run(tool("cp"), $L.list_vt_cons(text("cp"), $L.list_vt_cons(text(from), $L.list_vt_cons(text(to), $L.list_vt_nil()))), no_extra(), ""))

(* work/ afresh: the bats under test and bats-probe in work/beside, bats-probe and bats-pathonly in work/onpath *)
fn setup (given: !arguments): int =
  if step("rm -rf work", "rm", "-rf", text("work")) > 0 then 1
  else if step("mkdir -p work/beside", "mkdir", "-p", text("work/beside")) > 0 then 1
  else if step("mkdir -p work/onpath", "mkdir", "-p", text("work/onpath")) > 0 then 1
  else if exits_with("cp <bats under test> work/beside/bats", 0, run(tool("cp"), $L.list_vt_cons(text("cp"),
    $L.list_vt_cons(entry(bats_under_test(given)), $L.list_vt_cons(text("work/beside/bats"), $L.list_vt_nil()))), no_extra(), "")) > 0 then 1
  else if copy("cp dist/debug/tool_beside work/beside/bats-probe", "dist/debug/tool_beside", "work/beside/bats-probe") > 0 then 1
  else if copy("cp dist/debug/tool_on_path work/onpath/bats-probe", "dist/debug/tool_on_path", "work/onpath/bats-probe") > 0 then 1
  else copy("cp dist/debug/tool_on_path work/onpath/bats-pathonly", "dist/debug/tool_on_path", "work/onpath/bats-pathonly")

(* The value of the environment variable PATH appended to out *)
fn put_path (out: !$B.builder_v >> $B.builder_v): void = let
  val name = $A.alloc<byte>(5)
  val () = $A.write_text(name, 0, $A.text_lit("PATH"), 4)
  val value = $A.alloc<byte>(4096)
  val got = $E.get_cstr(name, 5, value, 4096)
  val () = $A.free<byte>(name)
  val n = (case+ got of
    | ~$R.some(n) => n
    | ~$R.none() => 0): [n:nat | n <= 4096] int n
  val () = copy_bytes(value, 0, n, out)
in $A.free<byte>(value) end

(* The environment of every case: work/onpath, as an absolute path, first on PATH, and TOOL_DISPATCH_MARK=marked *)
fn case_environment (): $L.listv($P.arg_entry) = let
  val cwd = $A.alloc<byte>(4096)
  val c = (case+ $E.cwd_read(cwd, 4096) of | ~$R.some(c) => c | ~$R.none() => 0): [c:nat | c <= 4096] int c
  var path : $B.builder_v = $B.create()
  val () = put_text(path, "PATH=")
  val () = copy_bytes(cwd, 0, c, path)
  val () = $A.free<byte>(cwd)
  val () = put_text(path, "/work/onpath:")
  val () = put_path(path)
  val kept = path
in $L.list_vt_cons(entry(kept), $L.list_vt_cons(text("TOOL_DISPATCH_MARK=marked"), $L.list_vt_nil())) end

(* The output of a case is the expected file: diff shows the difference *)
fn same_text {se,so:nat} (label: string, expected: string se, out: string so): int =
  exits_with(label, 0, run(tool("diff"), $L.list_vt_cons(text("diff"), $L.list_vt_cons(text("-u"),
    $L.list_vt_cons(text(expected), $L.list_vt_cons(text(out), $L.list_vt_nil())))), no_extra(), ""))

(* work/beside/bats with the words, in the case environment; its status, then its stdout against expected *)
fn bats_case {se,so:nat}
  (label: string, words: $L.listv($P.arg_entry), status: int, expected: string se, out: string so): int =
  if exits_with(label, status, run(tool("work/beside/bats"), $L.list_vt_cons(text("work/beside/bats"), words),
    case_environment(), out)) > 0 then 1
  else same_text(label, expected, out)

(* beside: bats-probe beside the executable is run, not the one on PATH, with the arguments after the word (--help
   is the tool's, not bats's) and the environment *)
fn case_beside (): int =
  bats_case("beside: bats probe one 'two words' --help",
    $L.list_vt_cons(text("probe"), $L.list_vt_cons(text("one"), $L.list_vt_cons(text("two words"),
      $L.list_vt_cons(text("--help"), $L.list_vt_nil())))),
    3, "expected/beside.txt", "work/beside.out")

(* path: with none beside the executable, bats-pathonly on PATH is run *)
fn case_path (): int =
  bats_case("path: bats pathonly a -- b",
    $L.list_vt_cons(text("pathonly"), $L.list_vt_cons(text("a"), $L.list_vt_cons(text("--"),
      $L.list_vt_cons(text("b"), $L.list_vt_nil())))),
    3, "expected/path.txt", "work/path.out")

(* none: with no bats-nosuchtool anywhere, the usage error and status 0, as at 9676871 *)
fn case_none (): int =
  bats_case("none: bats nosuchtool x",
    $L.list_vt_cons(text("nosuchtool"), $L.list_vt_cons(text("x"), $L.list_vt_nil())),
    0, "expected/none.txt", "work/none.out")

implement main0 () = let
  val given = arguments_read()
  val named = bats_under_test(given)
  val usable = $B.length(named) > 0
  val () = $B.builder_free(named)
in
  if ~usable then let
    val () = arguments_free(given)
    val () = println! ("usage, from tests/tool-dispatch: dist/debug/tool_dispatch <path of the bats under test>")
  in exit_void(2) end
  else if ~in_test_directory() then let
    val () = arguments_free(given)
    val () = println! ("FAIL: the working directory has no expected/none.txt; run tool_dispatch from tests/tool-dispatch")
  in exit_void(2) end
  else let
    val ready = setup(given)
    val () = arguments_free(given)
    val failed = (if ready > 0 then ready else case_beside() + case_path() + case_none()): int
  in
    if failed > 0 then let
      val () = println! ("kept: tests/tool-dispatch/work (tool dispatch)")
    in exit_void(1) end
    else if step("rm -rf work", "rm", "-rf", text("work")) > 0 then exit_void(1)
    else println! ("tool-dispatch: ok")
  end
end
