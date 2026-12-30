(* check-compiles-nothing -- the counting stand-in for clang and wasm-ld (bats#812; keyword: check compiles nothing).
   It is linked as `clang` and as `wasm-ld` in a directory that is first in PATH. Each call appends its command line,
   its words joined by spaces, as one line to the file CALLS_LOG names, and then becomes the real program with the
   very arguments: `env PATH=<PATH without its first directory> <argv>`, env being the third-party tool. A call that
   cannot be logged exits 1, so a count is never short. *)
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

#define LINE_MAX 65536

(* Where the byte c is in buf[p, k), else k *)
fun find_byte {l:agz}{k:nat | k <= LINE_MAX}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, LINE_MAX), k: int k, p: int p, c: int): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = c then p
  else find_byte(buf, k, p + 1, c)

(* The bytes buf[p, e) put on out *)
fun put_range {l:agz}{e:nat | e <= LINE_MAX}{p:nat | p <= e}{m:nat | m + e - p <= $B.BUILDER_CAP} .<e - p>.
  (out: !$B.builder(m) >> $B.builder(m + e - p), buf: !$A.arr(byte, l, LINE_MAX), p: int p, e: int e): void =
  if p >= e then ()
  else let
    val () = $B.put_byte(out, $AR.low_byte(byte2int0($A.get<byte>(buf, p))))
  in put_range(out, buf, p + 1, e) end

fn entry (b: $B.builder_v): $P.arg_entry = let
  val @(a, n) = $B.into_arr(b)
in @(a, n) end

(* The words of buf[p, k), each ended by a NUL, as arguments *)
fun words_of {l:agz}{k:nat | k <= LINE_MAX}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, LINE_MAX), k: int k, p: int p): $L.listv($P.arg_entry) =
  if p >= k then $L.list_vt_nil()
  else let
    val e = find_byte(buf, k, p, 0)
    var b = $B.create()
    val () = put_range(b, buf, p, e)
    val rest = (if e >= k then $L.list_vt_nil() else words_of(buf, k, e + 1)): $L.listv($P.arg_entry)
  in $L.list_vt_cons(entry(b), rest) end

(* Every NUL of buf[p, k) made the byte c *)
fun join_words {l:agz}{k:nat | k <= LINE_MAX}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, LINE_MAX), k: int k, p: int p, c: byte): void =
  if p >= k then ()
  else let
    val () = (if byte2int0($A.get<byte>(buf, p)) = 0 then $A.set<byte>(buf, p, c) else ())
  in join_words(buf, k, p + 1, c) end

(* The value of the environment variable name, a NUL-terminated array, in buf[0, k) *)
fn variable {ln,l:agz}{n:pos | n < 1048576}
  (name: $A.arr(byte, ln, n), n: int n, buf: !$A.arr(byte, l, LINE_MAX)): [k:nat | k <= LINE_MAX] int k = let
  val got = $E.get_cstr(name, n, buf, LINE_MAX)
  val () = $A.free<byte>(name)
in case+ got of ~$R.some(k) => k | ~$R.none() => 0 end

(* The line buf[0, k) and a newline appended to the file CALLS_LOG names; whether all of it went, in one write *)
fn logged {l:agz}{k:nat | k <= LINE_MAX} (buf: !$A.arr(byte, l, LINE_MAX), k: int k): bool = let
  val path = $A.alloc<byte>(LINE_MAX)
  val name = $A.alloc<byte>(10)
  val () = $A.write_text(name, 0, $A.text_lit("CALLS_LOG"), 9)
  val _ = variable(name, 10, path)
  (* the path ends with a NUL whatever the variable's length *)
  val () = $A.set<byte>(path, LINE_MAX - 1, $A.int2byte(0))
  val @(fz_path, bv_path) = $A.freeze<byte>(path)
  val opened = $F.file_open(bv_path, LINE_MAX, $F.WriteOnly(), $F.CreateOrAppend(), 420)
  val () = $A.drop<byte>(fz_path, bv_path)
  val () = $A.free<byte>($A.thaw<byte>(fz_path))
  var line = $B.create()
  val () = put_range(line, buf, 0, k)
  val () = $B.bput(line, "\n")
  val @(text, n) = $B.into_arr(line)
  val @(fz, bv) = $A.freeze<byte>(text)
  val @(left, right) = $A.borrow_split<byte>(fz, bv, n)
  val whole = (case+ opened of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val wrote = (case+ $F.file_write_outcome(fd, left, n) of
          | ~$F.FullWrite(_) => true
          | ~$F.PartialWrite(_, _) => false
          | ~$F.EmptyWrite() => false
          | ~$F.FailedWrite(_) => false): bool
      in
        case+ $F.file_close(fd) of
        | ~$R.ok(_) => wrote
        | ~$R.err(_) => false
      end): bool
  val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, left, right))
  val () = $A.free<byte>($A.thaw<byte>(fz))
in whole end

(* PATH=<the value of PATH after its first directory> *)
fn path_after_first (): $P.arg_entry = let
  val value = $A.alloc<byte>(LINE_MAX)
  val name = $A.alloc<byte>(5)
  val () = $A.write_text(name, 0, $A.text_lit("PATH"), 4)
  val [k:int] k = variable(name, 5, value)
  val first = find_byte(value, k, 0, 58)
  var b = $B.create()
  val () = $B.bput(b, "PATH=")
  val start = (if first < k then first + 1 else k): [s:nat | s <= k] int s
  val () = put_range(b, value, start, k)
  val () = $A.free<byte>(value)
in entry(b) end

fun free_words {n:nat} .<n>. (words: $L.list_vt($P.arg_entry, n)): void =
  case+ words of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(@(a, _), rest) => let val () = $A.free<byte>(a) in free_words(rest) end

implement main0 () = let
  val line = $A.alloc<byte>(LINE_MAX)
  val k = (case+ $E.args_read(line, LINE_MAX) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= LINE_MAX] int k
  val words = words_of(line, k, 0)
  val () = join_words(line, k, 0, $A.int2byte(32))
  val kept = logged(line, k)
  val () = $A.free<byte>(line)
  var env_word = $B.create()
  val () = $B.bput(env_word, "env")
  val argv = $L.list_vt_cons(entry(env_word), $L.list_vt_cons(path_after_first(), words))
  val (nul | program) = $P.path_of_string_proved("env")
  val @(fz, bv) = $A.barr_freeze(program)
in
  if ~kept then let
    val () = free_words(argv)
    val () = $A.cborrow_drop(fz, bv)
    val () = $A.barr_free($A.barr_thaw(fz))
    val () = prerr! ("stand-in: the call could not be written to CALLS_LOG\n")
  in exit_void(1) end
  else let
    val errno = $P.exec_inherit_env_with(nul | bv, argv, $L.list_vt_nil())
    val () = $A.cborrow_drop(fz, bv)
    val () = $A.barr_free($A.barr_thaw(fz))
    val () = prerr! ("stand-in: env could not be run (errno ", errno, ")\n")
  in exit_void(127) end
end
