(* run-fixtures -- runs the fixture groups (tests/<group>/check.sh) and prints how long each group and each ok case
   took, live, and ends with the ten slowest groups (bats-lang/bats#595, keyword: fixture-times; the program
   replaced tests/run-fixtures.sh, bats-lang/bats#775). The clock is process's monotonic_now.
   usage: run_fixtures <bats binary> <repository directory> <check.sh>...
   Each group is run with the bats binary and the repository as its two arguments, its standard input /dev/null and
   its standard error this process's. Its standard output is streamed: a line is printed when it ends, and an ok line
   (the line "ok", or one that starts "ok ") is followed by " in N s", the whole seconds since the group's previous ok
   line, or since its start. A line of more than 4096 bytes is printed as lines of 4096 bytes. The command line is read
   into a buffer of 65536 bytes. A failed group ends the run with its status, after the summary. *)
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
   The clock: milliseconds of the monotonic clock, so that whole seconds are floors
   ============================================================ *)

fn now_ms (): llint =
  case+ $P.monotonic_now() of
  | ~$P.monotonic_at(seconds, nanoseconds) =>
    seconds * 1000LL + g0int2int_int_llint(nanoseconds) / 1000000LL
  | ~$P.monotonic_failed(errno) => let
      val () = println! ("run-fixtures: the monotonic clock failed (errno ", errno, ")")
      val () = exit_void(1)
    in 0LL end
  | ~$P.monotonic_unexpected(_, _) => let
      val () = println! ("run-fixtures: the monotonic clock answered nanoseconds outside a second")
      val () = exit_void(1)
    in 0LL end

(* The whole seconds from one reading to a later one (a llint: the prelude has no llint to int) *)
fn whole_seconds (from: llint, later: llint): llint =
  (later - from) / 1000LL

(* ============================================================
   Printing bytes
   ============================================================ *)

fun print_range {l:agz}{n:pos}{p,e:nat | p <= e; e <= n} .<e - p>.
  (buf: !$A.arr(byte, l, n), p: int p, e: int e): void =
  if p >= e then ()
  else let
    val () = print_char(int2char0(byte2int0($A.get<byte>(buf, p))))
  in print_range(buf, p + 1, e) end

(* The index of the last '/' of buf[lo, i], or lo - 1 when there is none *)
fun slash_before {l:agz}{lo:nat}{i:int | lo - 1 <= i; i < 65536} .<i - lo + 1>.
  (buf: !$A.arr(byte, l, 65536), lo: int lo, i: int i): [r:int | lo - 1 <= r; r <= i] int r =
  if i < lo then lo - 1
  else if byte2int0($A.get<byte>(buf, i)) = 47 then i
  else slash_before(buf, lo, i - 1)

(* The name of the group whose script is the word args[p, e): the directory of the script, as its last component *)
fn print_name {l:agz}{p,e:nat | p <= e; e <= 65536} (args: !$A.arr(byte, l, 65536), p: int p, e: int e): void = let
  val a = slash_before(args, p, e - 1)
  val b = (if a >= p then slash_before(args, p, a - 1) else p - 1): [r:int | p - 1 <= r; r <= e] int r
in
  if a > b + 1 then print_range(args, b + 1, a) else ()
end

(* The seconds in a column of 6 *)
fn print_padded (s: llint): void = let
  val () = (if s < 10LL then print! ("     ")
    else if s < 100LL then print! ("    ")
    else if s < 1000LL then print! ("   ")
    else if s < 10000LL then print! ("  ")
    else if s < 100000LL then print! (" ")
    else ())
in print! (s) end

(* ============================================================
   The lines of a group: an ok line is stamped as it passes
   ============================================================ *)

(* The line is "ok", or starts with "ok " *)
fn is_ok_line {l:agz}{n:nat | n <= 4096} (line: !$A.arr(byte, l, 4096), n: int n): bool =
  if n < 2 then false
  else if ~(byte2int0($A.get<byte>(line, 0)) = 111) then false
  else if ~(byte2int0($A.get<byte>(line, 1)) = 107) then false
  else if n = 2 then true
  else byte2int0($A.get<byte>(line, 2)) = 32

(* line[0, n) is printed as a line; an ok line gets the seconds since last, and the answer is the time of the line
   (the new last); any other line leaves last as it is *)
fn emit {l:agz}{n:nat | n <= 4096} (line: !$A.arr(byte, l, 4096), n: int n, last: llint): llint = let
  val () = print_range(line, 0, n)
in
  if is_ok_line(line, n) then let
    val at = now_ms()
    val () = print! (" in ", whole_seconds(last, at), " s")
    val () = print_newline()
  in at end
  else let
    val () = print_newline()
  in last end
end

(* The bytes chunk[i, k) are put on the line, which is emitted at each newline, or when it has 4096 bytes: the length
   of the line kept, and the time of the last ok line *)
fun feed {lc:agz}{ll:agz}{k:nat | k <= 4096}{i:nat | i <= k}{n:nat | n <= 4096} .<k - i>.
  (chunk: !$A.arr(byte, lc, 4096), k: int k, i: int i, line: !$A.arr(byte, ll, 4096), n: int n, last: llint)
  : [m:nat | m <= 4096] @(int m, llint) =
  if i >= k then @(n, last)
  else let
    val c = $A.get<byte>(chunk, i)
  in
    if byte2int0(c) = 10 then let
      val last2 = emit(line, n, last)
    in feed(chunk, k, i + 1, line, 0, last2) end
    else if n >= 4096 then let
      val last2 = emit(line, n, last)
      val () = $A.set<byte>(line, 0, c)
    in feed(chunk, k, i + 1, line, 1, last2) end
    else let
      val () = $A.set<byte>(line, n, c)
    in feed(chunk, k, i + 1, line, n + 1, last) end
  end

(* A last line that has no newline is a line too *)
fn finish {l:agz}{n:nat | n <= 4096} (line: !$A.arr(byte, l, 4096), n: int n, last: llint): void =
  if n > 0 then let
    val last2 = emit(line, n, last)
  in () end
  else ()

(* Reads fd to its end (or until fuel reads are made: 4096 * 2^30 bytes) and prints its lines *)
fun pump {lc:agz}{ll:agz}{n:nat | n <= 4096}{f:nat} .<f>.
  (fd: !$F.fd, chunk: !$A.arr(byte, lc, 4096), line: !$A.arr(byte, ll, 4096), n: int n, last: llint, fuel: int f): void =
  if fuel <= 0 then finish(line, n, last)
  else (case+ $F.file_read(fd, chunk, 4096) of
    | ~$R.err(_) => finish(line, n, last)
    | ~$R.ok(k) =>
      if k = 0 then finish(line, n, last)
      else let
        val @(m, last2) = feed(chunk, k, 0, line, n, last)
      in pump(fd, chunk, line, m, last2, fuel - 1) end)

fn copy_lines (fd: !$F.fd): void = let
  val chunk = $A.alloc<byte>(4096)
  val line = $A.alloc<byte>(4096)
  val () = pump(fd, chunk, line, 0, now_ms(), 1073741824)
  val () = $A.free<byte>(chunk)
  val () = $A.free<byte>(line)
in () end

(* ============================================================
   The arguments: argv as NUL-terminated words in a buffer of 65536 bytes
   ============================================================ *)

(* The end of the word that starts at p *)
fun word_end {l:agz}{k:nat | k <= 65536}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 65536), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else word_end(buf, k, p + 1)

(* The start of word n (argv[0] is word 0) *)
fun word_start {l:agz}{k:nat | k <= 65536}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 65536), k: int k, p: int p, n: int): [r:nat | r <= k] int r =
  if n <= 0 then p
  else let
    val e = word_end(buf, k, p)
  in if e >= k then e else word_start(buf, k, e + 1, n - 1) end

(* A byte put on out (a word is at most 65536 bytes, under the builder's capacity) *)
fn put_byte_v (out: !$B.builder_v >> $B.builder_v, v: int): void =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(v)) else ()

(* The bytes buf[p, e) put on out *)
fun copy_bytes {l:agz}{e:nat | e <= 65536}{p:nat | p <= e} .<e - p>.
  (buf: !$A.arr(byte, l, 65536), p: int p, e: int e, out: !$B.builder_v >> $B.builder_v): void =
  if p >= e then ()
  else let
    val () = put_byte_v(out, byte2int0($A.get<byte>(buf, p)))
  in copy_bytes(buf, p + 1, e, out) end

fn word_range {l:agz}{p,e:nat | p <= e; e <= 65536} (buf: !$A.arr(byte, l, 65536), p: int p, e: int e): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_bytes(buf, p, e, b)
in b end

(* Word n of the arguments *)
fn word_at {l:agz}{k:nat | k <= 65536} (buf: !$A.arr(byte, l, 65536), k: int k, n: int): $B.builder_v = let
  val start = word_start(buf, k, 0, n)
  val stop = word_end(buf, k, start)
in word_range(buf, start, stop) end

(* ============================================================
   Running a group
   ============================================================ *)

(* The bytes of b and a NUL after them, with the proof of the NUL (process's NUL_AT) *)
fn program_of (b: $B.builder_v)
  : [l:agz][n:pos][cs:$A.cells][k:nat | k < n] ($P.NUL_AT(cs, n, k) | $A.barr(l, n, cs)) = let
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
in (nul | a) end

fn entry (b: $B.builder_v): $P.arg_entry = let
  val @(a, n) = $B.into_arr(b)
in @(a, n) end

(* The script args[p, e) run with the bats binary and the repository: its status (127 when it did not start, ~1 when
   it ended by a signal or could not be waited for) *)
fn run_group {l:agz}{k:nat | k <= 65536}{p,e:nat | p <= e; e <= k}
  (args: !$A.arr(byte, l, 65536), k: int k, p: int p, e: int e): int = let
  val (nul | exec) = program_of(word_range(args, p, e))
  val argv = $L.list_vt_cons(entry(word_range(args, p, e)), $L.list_vt_cons(entry(word_at(args, k, 1)),
    $L.list_vt_cons(entry(word_at(args, k, 2)), $L.list_vt_nil())))
  val @(fz, bv) = $A.barr_freeze(exec)
  val spawned = ($P.spawn_inherit_env_proved(nul | bv, argv, $P.dev_null(), $P.pipe_new(), $P.inherit()))
    : $R.result($P.spawn_pipes(false, true, false), int)
  val status = (case+ spawned of
    | ~$R.err(_) => 127
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, in_end, out_end, err_end) = sp
        val () = $P.pipe_end_close(in_end)
        val () = $P.pipe_end_close(err_end)
        val+ ~$P.pipe_fd(out_fd) = out_end
        val () = copy_lines(out_fd)
        val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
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

(* ============================================================
   The summary: the ten slowest groups, the slowest first, groups of the same seconds in the order they ran
   ============================================================ *)

(* The groups run so far: seconds, and the word of the script *)
datavtype timed(int) =
  | timed_nil(0) of ()
  | {n:nat}{p,e:nat | p <= e; e <= 65536} timed_cons(n + 1) of (llint, int p, int e, timed(n))

fun free_timed {n:nat} .<n>. (xs: timed(n)): void =
  case+ xs of
  | ~timed_nil() => ()
  | ~timed_cons(_, _, _, rest) => free_timed(rest)

fun reverse {a,b:nat} .<a>. (xs: timed(a), acc: timed(b)): timed(a + b) =
  case+ xs of
  | ~timed_nil() => acc
  | ~timed_cons(s, p, e, rest) => reverse(rest, timed_cons(s, p, e, acc))

(* The most seconds of any group, or best when there is none *)
fun best_seconds {n:nat} .<n>. (xs: !timed(n), best: llint): llint =
  case+ xs of
  | timed_nil() => best
  | timed_cons(s, _, _, rest) => best_seconds(rest, if s > best then s else best)

(* The first group of that many seconds is printed and left out of the answer *)
fun take_first {l:agz}{n:nat} .<n>.
  (args: !$A.arr(byte, l, 65536), xs: timed(n), seconds: llint): [m:nat | m <= n] timed(m) =
  case+ xs of
  | ~timed_nil() => timed_nil()
  | ~timed_cons(s, p, e, rest) =>
    if s = seconds then let
      val () = print_padded(s)
      val () = print! (" s  ")
      val () = print_name(args, p, e)
      val () = print_newline()
    in rest end
    else timed_cons(s, p, e, take_first(args, rest, seconds))

fun print_slowest {l:agz}{n:nat}{c:nat} .<c>.
  (args: !$A.arr(byte, l, 65536), xs: timed(n), c: int c): void =
  if c <= 0 then free_timed(xs)
  else let
    val best = best_seconds(xs, ~1LL)
  in
    if best < 0LL then free_timed(xs)
    else print_slowest(args, take_first(args, xs, best), c - 1)
  end

(* The summary is printed after the last group, the failed one included *)
fn summarize {l:agz}{n:nat} (args: !$A.arr(byte, l, 65536), results: timed(n), started: llint): void = let
  val () = println! ("slowest groups:")
  val () = print_slowest(args, reverse(results, timed_nil()), 10)
in println! ("total: ", whole_seconds(started, now_ms()), " s") end

(* ============================================================
   The groups, in the order given
   ============================================================ *)

fun run_groups {l:agz}{k:nat | k <= 65536}{p:nat | p <= k}{n:nat} .<k - p>.
  (args: !$A.arr(byte, l, 65536), k: int k, p: int p, started: llint, results: timed(n)): void =
  if p >= k then summarize(args, results, started)
  else let
    val e = word_end(args, k, p)
    val group_started = now_ms()
    val status = run_group(args, k, p, e)
    val seconds = whole_seconds(group_started, now_ms())
    val results2 = timed_cons(seconds, p, e, results)
    val () = print! ("group ")
    val () = print_name(args, p, e)
    val () = (if status = 0 then println! (": ok in ", seconds, " s")
      else println! (": FAILED with status ", status, " in ", seconds, " s"))
    val next = (if e >= k then k else e + 1): [r:nat | p < r; r <= k] int r
  in
    if status = 0 then run_groups(args, k, next, started, results2)
    else let
      val () = summarize(args, results2, started)
    in exit_void(status) end
  end

implement main0 () = let
  val args = $A.alloc<byte>(65536)
  val k = (case+ $E.args_read(args, 65536) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 65536] int k
  val first = word_start(args, k, 0, 3)
  val () = run_groups(args, k, first, now_ms(), timed_nil())
  val () = $A.free<byte>(args)
in () end
