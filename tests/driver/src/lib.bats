(* testdrive -- the driver of the command-level tests of bats (bats#748; keyword: test driver). A test is a bats
   binary project under tests/<name>/ that depends on this library by path ("testdrive" = { path = "../driver" })
   and runs the bats under test as a child: in a directory, with extra environment entries, its standard output
   captured, and how it ended told as the constructor of its outcome (an exit with its status, a signal, a wait
   that failed). What it asks of the process package is spawn_in_directory_proved (the NUL of both paths proved,
   the directory, the extras, the pipes) and child_wait_outcome; the package has no part missing for it.

   The bounds: argv is read into a buffer of 4096 bytes (ARGUMENTS_MAX); the standard output of a child is read
   until it ends, and the first read, at most 4096 bytes (CAPTURE_MAX), is what the driver keeps: one write of a
   child of fewer than 4096 bytes is one read of a pipe, so a child that writes its answer once is kept whole,
   and the bytes after the first read are read and dropped, so the child never blocks on a full pipe. At most
   4096 * 262144 bytes (1 GiB) are drained; a child that writes more ends the capture as unreadable. *)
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

#pub stadef ARGUMENTS_MAX = 4096
#pub stadef CAPTURE_MAX = 4096

(* How a command ended: an exit, a signal, a wait that failed or answered neither, a start that failed, a
   directory the child could not enter, a standard output that could not be read to its end *)
#pub datavtype ending =
  | Exited of (int)
  | Signaled of (int)
  | WaitFailed of (int)
  | WaitUnexpected of (int)
  | NotStarted of (int)
  | DirectoryRefused of (int)
  | OutputUnreadable of ()

(* The status of an exit; ~1 for any other ending, after a line that says how it ended *)
#pub fn ending_status (e: ending): int

(* How the command ended, and the first read of its standard output: buf[0, n) *)
#pub datavtype captured =
  | {l:agz}{n:nat | n <= 4096} captured_mk of (ending, $A.arr(byte, l, 4096), int n)

(* A program: its path with the NUL proved (process's NUL_AT) *)
#pub datavtype program =
  | {l:agz}{n:pos}{cs:$A.cells}{k:nat | k < n} program_mk of ($P.NUL_AT(cs, n, k) | $A.barr(l, n, cs))

(* A tool found on PATH *)
#pub fn tool {sn:nat | sn < $B.BUILDER_CAP} (name: string sn): program

(* The bytes of b and a NUL after them, as a program *)
#pub fn program_of (b: $B.builder_v): program

(* A word of a command: an entry of argv or of the extras *)
#pub fn word {sn:nat | sn <= $B.BUILDER_CAP} (s: string sn): $P.arg_entry

(* The bytes of b as a word *)
#pub fn word_of (b: $B.builder_v): $P.arg_entry

(* The arguments of this process, as NUL-terminated words in a buffer *)
#pub datavtype arguments = {l:agz}{k:nat | k <= 4096} arguments_mk of ($A.arr(byte, l, 4096), int k)

#pub fn arguments_read (): arguments

(* Word n of the arguments (argv[0] is word 0) *)
#pub fn arguments_word (given: !arguments, n: int): $B.builder_v

(* Word 1 starts with '/' and word 2 is not empty: the bats under test and the package repository *)
#pub fn arguments_usable (given: !arguments): bool

#pub fn arguments_free (given: arguments): void

(* program run in directory (relative to this process's) with argv and, besides this process's environment, the
   extra NAME=VALUE entries; stdin is /dev/null, stderr is this process's; the standard output is captured *)
#pub fn run_captured {sd:nat | sd < $B.BUILDER_CAP}
  (program: program, directory: string sd, argv: $L.listv($P.arg_entry), extra: $L.listv($P.arg_entry)): captured

(* buf[0, n) is exactly the text expected *)
#pub fn text_is {l:agz}{n:nat | n <= 4096}{sn:nat}
  (buf: !$A.arr(byte, l, 4096), n: int n, expected: string sn): bool

(* ============================================================
   How a command ended
   ============================================================ *)

implement ending_status (e) =
  case+ e of
  | ~Exited(status) => status
  | ~Signaled(signal) => let val () = println! ("not an exit: ended by signal ", signal) in ~1 end
  | ~WaitFailed(errno) => let val () = println! ("not an exit: could not be waited for (errno ", errno, ")") in ~1 end
  | ~WaitUnexpected(raw) => let val () = println! ("not an exit: ended with the wait status ", raw, ", neither an exit nor a signal") in ~1 end
  | ~NotStarted(errno) => let val () = println! ("not an exit: could not start (errno ", errno, ")") in ~1 end
  | ~DirectoryRefused(errno) => let val () = println! ("not an exit: could not enter its directory (errno ", errno, ")") in ~1 end
  | ~OutputUnreadable() => let val () = println! ("not an exit: wrote a standard output that could not be read to its end") in ~1 end

fn ending_of (outcome: $P.child_outcome): ending =
  case+ outcome of
  | ~$P.child_exited(status) => Exited(status)
  | ~$P.child_signaled(signal) => Signaled(signal)
  | ~$P.child_wait_failed(errno) => WaitFailed(errno)
  | ~$P.child_wait_unexpected(raw) => WaitUnexpected(raw)

(* ============================================================
   The arguments: argv as NUL-terminated words in a buffer
   ============================================================ *)

(* The end of the word that starts at p *)
fun word_end {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else word_end(buf, k, p + 1)

(* The start of word n (argv[0] is word 0) *)
fun word_start {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p, n: int): [r:nat | r <= k] int r =
  if n <= 0 then p
  else let
    val e = word_end(buf, k, p)
  in if e >= k then e else word_start(buf, k, e + 1, n - 1) end

(* The bytes buf[p, e) put on out *)
fun copy_bytes {l:agz}{e:nat | e <= 4096}{p:nat | p <= e}{m:nat | m + e - p <= 4096} .<e - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e, out: !$B.builder(m) >> $B.builder(m + e - p)): void =
  if p >= e then ()
  else let
    val () = $B.put_byte(out, $AR.low_byte(byte2int0($A.get<byte>(buf, p))))
  in copy_bytes(buf, p + 1, e, out) end

implement arguments_word (given, n) = let
  val+ @arguments_mk(buf, k) = given
  val start = word_start(buf, k, 0, n)
  val stop = word_end(buf, k, start)
  var b = $B.create()
  val () = copy_bytes(buf, start, stop, b)
  prval () = fold@(given)
in b end

implement arguments_usable (given) = let
  val+ @arguments_mk(buf, k) = given
  val first = word_start(buf, k, 0, 1)
  val second = word_start(buf, k, 0, 2)
  val usable = first < k && byte2int0($A.get<byte>(buf, first)) = 47
    && second < k && word_end(buf, k, second) > second
  prval () = fold@(given)
in usable end

implement arguments_read () = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
in arguments_mk(buf, k) end

implement arguments_free (given) = let
  val+ ~arguments_mk(buf, _) = given
in $A.free<byte>(buf) end

(* ============================================================
   Programs and words
   ============================================================ *)

implement tool (name) = let
  val (nul | path) = $P.path_of_string_proved(name)
in program_mk(nul | path) end

implement program_of (b) = let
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
in program_mk($P.NUL_mk(len_ok, nul_ok) | a) end

implement word_of (b) = let
  val @(a, n) = $B.into_arr(b)
in @(a, n) end

implement word (s) = let
  var b = $B.create()
  val () = $B.bput(b, s)
  val kept = b
in word_of(kept) end

(* ============================================================
   Running a command and capturing its standard output
   ============================================================ *)

(* Reads fd until it ends or fuel reads are made, into scratch: true when it ended *)
fun drain {l:agz}{f:nat} .<f>.
  (fd: !$F.fd, scratch: !$A.arr(byte, l, 4096), fuel: int f): bool =
  if fuel <= 0 then false
  else (case+ $F.file_read(fd, scratch, 4096) of
    | ~$R.err(_) => false
    | ~$R.ok(k) => if k = 0 then true else drain(fd, scratch, fuel - 1))

(* The first read of fd into kept: the bytes it gave, and whether the rest was read to its end *)
fn read_standard_output {l:agz} (fd: !$F.fd, kept: !$A.arr(byte, l, 4096)): [n:nat | n <= 4096] @(int n, bool) =
  case+ $F.file_read(fd, kept, 4096) of
  | ~$R.err(_) => @(0, false)
  | ~$R.ok(k) => let
      val scratch = $A.alloc<byte>(4096)
      val ended = drain(fd, scratch, 262144)
      val () = $A.free<byte>(scratch)
    in @(k, ended) end

fn ending_dropped (e: ending): void =
  case+ e of
  | ~Exited(_) => ()
  | ~Signaled(_) => ()
  | ~WaitFailed(_) => ()
  | ~WaitUnexpected(_) => ()
  | ~NotStarted(_) => ()
  | ~DirectoryRefused(_) => ()
  | ~OutputUnreadable() => ()

fn nothing_captured (e: ending): captured =
  captured_mk(e, $A.alloc<byte>(4096), 0)

implement run_captured (program, directory, argv, extra) = let
  val () = fileref_flush(stdout_ref)
  val+ ~program_mk(nul | exec) = program
  val (directory_nul | place) = $P.path_of_string_proved(directory)
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  val @(fz_place, bv_place) = $A.barr_freeze(place)
  val outcome = $P.spawn_in_directory_proved(nul, directory_nul | bv_exec, bv_place, argv, extra,
    $P.dev_null(), $P.pipe_new(), $P.inherit())
  val got = (case+ outcome of
    | ~$P.spawn_started(pipes) => let
        val+ ~$P.spawn_pipes_mk(child, in_end, out_end, err_end) = pipes
        val () = $P.pipe_end_close(in_end)
        val () = $P.pipe_end_close(err_end)
        val+ ~$P.pipe_fd(out_fd) = out_end
        val kept = $A.alloc<byte>(4096)
        val @(n, complete) = read_standard_output(out_fd, kept)
        val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
        val ended = ending_of($P.child_wait_outcome(child))
      in
        if complete then captured_mk(ended, kept, n)
        else let val () = ending_dropped(ended) in captured_mk(OutputUnreadable(), kept, n) end
      end
    | ~$P.spawn_failed(errno) => nothing_captured(NotStarted(errno))
    | ~$P.spawn_directory_failed(errno) => nothing_captured(DirectoryRefused(errno))): captured
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
  val () = $A.cborrow_drop(fz_place, bv_place)
  val () = $A.barr_free($A.barr_thaw(fz_place))
in got end

(* buf[i, n) is the text from i on *)
fun same_from {l:agz}{sn:nat}{n:nat | n <= 4096; n == sn}{i:nat | i <= n} .<n - i>.
  (buf: !$A.arr(byte, l, 4096), n: int n, expected: string sn, i: int i): bool =
  if i >= n then true
  else if byte2int0($A.get<byte>(buf, i)) = char2int0(string_get_at(expected, i)) then same_from(buf, n, expected, i + 1)
  else false

implement text_is (buf, n, expected) = let
  val m = g1u2i(string1_length(expected))
in
  if n < m then false
  else if n > m then false
  else same_from(buf, n, expected, 0)
end
