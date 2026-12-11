(* driver -- the test driver of the tests of bats written in bats (bats#284, keyword: test driver). A test is a
   bin package under tests/ that depends on this one by path ({ path = "../driver" }), is built by the seed and is
   run with the bats under test as its first argument, as tests/toml-fields is. It does what a check.sh did with
   the shell: a temporary directory kept on failure (as tests/keep-on-fail.sh), a run of the bats under test or of
   a tool used as it is, with an environment and a working directory, its stdout, stderr and how it ended, and the
   comparisons of those and of the files it left. Its own tests are the $UNITTEST block at the end (bats test). *)
#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R

(* ============================================================
   Bytes: the one text of the driver
   ============================================================ *)

(* The most bytes of a text: a builder's cap and process's ARG_ENTRY_MAX, so a text is an argument as it is; a
   stream or a file longer than this is said too long, never cut *)
#pub stadef TEXT_MAX = 524288
#define TEXT_MAX_BYTES 524288

(* A text: an array of cap bytes whose first n are the text *)
#pub datavtype bytes =
  | {l:agz}{cap:pos}{n:nat | n <= cap; cap <= TEXT_MAX} bytes_mk of ($A.arr(byte, l, cap), int n)

#pub fn bytes_of_string {sn:nat | sn <= TEXT_MAX} (s: string sn): bytes

#pub fn bytes_free (b: bytes): void

#pub fn bytes_length (b: !bytes): [n:nat | n <= TEXT_MAX] int n

#pub fn bytes_copy (b: !bytes): bytes

(* Whether a and b hold the same bytes *)
#pub fn bytes_equal (a: !bytes, b: !bytes): bool

(* Whether needle is in hay (the empty text is in every text) *)
#pub fn bytes_has (hay: !bytes, needle: !bytes): bool

(* The bytes on stdout *)
#pub fn bytes_print (b: !bytes): void

(* The bytes on stderr *)
#pub fn bytes_prerr (b: !bytes): void

(* ============================================================
   The test: its arguments, its directory, its verdict
   ============================================================ *)

(* A running test: its name, its arguments (NUL-separated, as the system gave them), its temporary directory
   (absolute), the working directory it started in, the number of runs so far (each run's streams are files of
   its own), whether a case failed, and whether one failed since the last case_ok *)
#pub datavtype test =
  | test_mk of (bytes, bytes, bytes, bytes, int, bool, bool)

(* Why a test could not start, each its own constructor: the arguments filled the line the driver reads (65536
   bytes); the working directory could not be read; the base directory (BATS_KEPT_DIR, else TMPDIR, else /tmp)
   could not be made, with the error; the temporary directory could not be made in it, with the error; a path
   longer than a text *)
#pub datavtype start_failure =
  | start_arguments_too_long of ()
  | start_directory_unknown of ()
  | start_base_not_made of ($F.io_error)
  | start_directory_not_made of ($F.io_error)
  | start_path_too_long of ()

(* Starts the test called name: reads the arguments and makes the temporary directory bats-tmp.XXXXXX in the
   base (the name carries no word of the test's, as keep-on-fail.sh's does not) *)
#pub fn test_start {sn:nat | sn <= TEXT_MAX} (name: string sn): $R.result(test, start_failure)

(* The message of a start that failed, with its next step, on stderr *)
#pub fn start_failure_say (f: start_failure): void

(* Argument n of the test (0 is the test's own program, 1 the bats under test); empty when there is none *)
#pub fn test_argument (t: !test, n: int): bytes

(* The test's temporary directory *)
#pub fn test_directory (t: !test): bytes

(* <directory>/<relative> of the test's temporary directory *)
#pub fn test_path {sn:nat | sn <= TEXT_MAX} (t: !test, relative: string sn): bytes

(* a, then b; a text longer than TEXT_MAX marks the test failed, is said, and is empty *)
#pub fn join (t: !test, a: !bytes, b: !bytes): bytes

(* a, then s *)
#pub fn join_string {sn:nat | sn <= TEXT_MAX} (t: !test, a: !bytes, s: string sn): bytes

(* How the test is going: every case passed so far, or one failed *)
#pub datatype verdict =
  | verdict_passed of ()
  | verdict_failed of ()

(* The verdict so far, for a test that stops at its first failure as check.sh's set -e did *)
#pub fn test_verdict (t: !test): verdict

(* Marks the test failed and says why on stdout: "FAIL: <case>: <what>" *)
#pub fn test_fail {sc,sw:nat} (t: !test, case_name: string sc, what: string sw): void

(* "ok   <case>" on stdout, as check.sh's ok, when no case failed since the last ok; nothing otherwise *)
#pub fn case_ok {sn:nat} (t: !test, case_name: string sn): void

(* Ends the test. Passed: the directory is removed and "all passed" printed. Failed: the directory is kept and
   stderr ends with "kept: <directory> (<name>)". The exit status for main0: 0 passed, 1 failed *)
#pub fn test_end (t: test): [s:nat | s <= 1] int s

(* ============================================================
   The environment of a command
   ============================================================ *)

(* The environment a command runs with: exactly the NAME=VALUE entries put in it, nothing of the driver's own
   unless passed, so no variable of the runner (BATS_SLOTS, BATS_COMMIT) reaches the bats under test by
   accident (check.sh's unset lines) *)
#pub datavtype environment =
  | environment_mk of ($L.listv(bytes))

#pub fn environment_empty (): environment

#pub fn environment_free (e: environment): void

(* NAME=VALUE added, or replacing an entry of that name *)
#pub fn environment_set {nn:nat | nn <= TEXT_MAX}
  (t: !test, e: environment, name: string nn, value: !bytes): environment

(* The driver's own value of name, when it has one (PATH, HOME); unchanged when it has none *)
#pub fn environment_pass {nn:pos | nn < TEXT_MAX} (t: !test, e: environment, name: string nn): environment

(* The entries without one of that name *)
#pub fn environment_remove {nn:nat | nn <= TEXT_MAX} (e: environment, name: string nn): environment

#pub fn environment_copy (e: !environment): environment

(* ============================================================
   A command: the program, its arguments, its environment, its directory
   ============================================================ *)

(* A command: a program (a path, or a name without '/' looked up on the driver's PATH), its arguments (argv[0]
   is the program as given), its environment and its working directory (the test's directory unless set). stdin
   is /dev/null *)
#pub datavtype command =
  | command_mk of (bytes, $L.listv(bytes), environment, bytes)

#pub fn command_new (t: !test, program: bytes, e: environment): command

#pub fn command_argument (c: command, argument: bytes): command

#pub fn command_argument_string {sn:nat | sn <= TEXT_MAX} (c: command, argument: string sn): command

(* The working directory: absolute, or taken from the directory the test started in *)
#pub fn command_directory (c: command, directory: bytes): command

(* ============================================================
   A run: what it wrote and how it ended
   ============================================================ *)

(* What a run wrote to one of its streams, each kind its own constructor: the bytes, all of them; more than
   TEXT_MAX bytes (none kept); the file the driver sent the stream to could not be read, with the error *)
#pub datavtype stream =
  | stream_bytes of (bytes)
  | stream_too_long of ()
  | stream_unreadable of ($F.io_error)

(* How a run ended, each its own constructor: an exit with its status; a signal with its number; the program
   could not be started (spawn's errno: ENOENT, 2, for one found nowhere); the working directory could not be
   entered; the files for its streams could not be made; the wait failed (its errno); the wait answered a status
   that is neither an exit nor a signal *)
#pub datavtype ending =
  | ending_exited of (int)
  | ending_signaled of (int)
  | ending_not_started of (int)
  | ending_directory_refused of ($F.io_error)
  | ending_streams_not_made of ($F.io_error)
  | ending_wait_failed of (int)
  | ending_wait_unexpected of (int)

(* A run that ended: stdout, stderr, how it ended, and its command line, words joined by spaces *)
#pub datavtype run_result =
  | run_result_mk of (stream, stream, ending, bytes)

(* Runs the command and waits for it. Its stdout and stderr go to files of the test's directory
   (run-<k>.stdout, run-<k>.stderr), so a child that fills one while the other is unread never blocks, and are
   read when it has ended *)
#pub fn run (t: !test, c: command): run_result

#pub fn run_result_free (r: run_result): void

#pub datatype stream_name =
  | stream_stdout of ()
  | stream_stderr of ()

(* The first line of a stream, without its newline (a sha that git rev-parse printed); empty for a stream that
   is not bytes *)
#pub fn stream_line (r: !run_result, which: stream_name): bytes

(* A run started and not yet waited for: its child, its command line and the paths of its stream files *)
#pub datavtype running =
  | running_mk of ($P.unreaped_child, bytes, bytes, bytes)

(* A start without a wait: it runs; or it ended before it could run *)
#pub datavtype started =
  | started_running of (running)
  | started_ended of (run_result)

#pub fn start_background (t: !test, c: command): started

(* The signal sent to the background run *)
#pub fn running_signal (r: !running, s: $P.signal_name): $P.signal_outcome

(* The pid of the background run, for a test that signals the processes it started *)
#pub fn running_pid (r: !running): [p:pos] int p

(* Waits for the background run and reads its streams *)
#pub fn running_wait (r: running): run_result

(* ============================================================
   The comparisons: each says the case, what was expected and what came
   ============================================================ *)

(* What a text (a stream, or a file's contents) is expected to be *)
#pub datavtype text_expected =
  | text_equal of (bytes)
  | text_has of (bytes)
  | text_lacks of (bytes)
  | text_empty of ()
  | text_not_empty of ()

(* What a run is expected to have ended with: an exit of that status; an exit of any status but 0; a signal of
   that number (SIGKILL is 9 and SIGTERM 15 on every platform bats runs on) *)
#pub datavtype ending_expected =
  | ending_exit_is of (int)
  | ending_exit_not_zero of ()
  | ending_signal_is of (int)

(* What is expected at a path, not following a link: nothing (not even a dangling link); a file; a directory; an
   empty directory; a symbolic link with that target *)
#pub datavtype path_expected =
  | path_absent of ()
  | path_file of ()
  | path_directory of ()
  | path_empty_directory of ()
  | path_link_to of (bytes)

(* Each compares, and when the comparison fails marks the test failed and prints on stdout
   "FAIL: <case>: ..." with what was expected and what came; for a run, its command line, how it ended and both
   streams. The answer is whether it held *)
#pub fn expect_stream {sn:nat}
  (t: !test, case_name: string sn, r: !run_result, which: stream_name, e: text_expected): bool

#pub fn expect_ending {sn:nat} (t: !test, case_name: string sn, r: !run_result, e: ending_expected): bool

#pub fn expect_path {sn:nat} (t: !test, case_name: string sn, path: !bytes, e: path_expected): bool

(* The contents of the file at path *)
#pub fn expect_file {sn:nat} (t: !test, case_name: string sn, path: !bytes, e: text_expected): bool

(* The permission bits of path, setgid and sticky included (2755 is 1517) *)
#pub fn expect_mode {sn:nat}{m:nat | m <= 4095} (t: !test, case_name: string sn, path: !bytes, mode: int m): bool

(* One path under a directory (relative to it), each kind its own constructor: a file and its contents; a file
   longer than TEXT_MAX; a directory; a symbolic link and its target; another kind (a pipe, a device); a path
   that could not be read, with the error; a directory 64 levels down, not read further *)
#pub datavtype entry =
  | entry_file of (bytes, bytes)
  | entry_file_too_long of (bytes)
  | entry_directory of (bytes)
  | entry_link of (bytes, bytes)
  | entry_other of (bytes)
  | entry_unreadable of (bytes, $F.io_error)
  | entry_too_deep of (bytes)

(* A directory as it is: each path under it, sorted by its bytes, the paths in skip (relative: .git/objects,
   .git/FETCH_HEAD) and what is under them left out; compared before and after a run, as check.sh's snapshot was
   ("nothing that this run did not make is changed") *)
#pub datavtype snapshot =
  | snapshot_mk of ($L.listv(entry))

#pub fn snapshot_take (path: !bytes, skip: !$L.listv(bytes)): snapshot

#pub fn snapshot_free (s: snapshot): void

#pub fn expect_snapshot_same {sn:nat} (t: !test, case_name: string sn, before: !snapshot, after: !snapshot): bool

(* ============================================================
   The test's own files
   ============================================================ *)

(* What making or removing a file or directory answered *)
#pub datavtype file_step =
  | file_step_done of ()
  | file_step_failed of ($F.io_error)

(* text written to the file at path, created or replaced, with the permission bits mode *)
#pub fn write_file {m:nat | m <= 4095} (path: !bytes, text: !bytes, mode: int m): file_step

(* The directory at path and its parents *)
#pub fn make_directories (path: !bytes): file_step

#pub fn set_mode {m:nat | m <= 4095} (path: !bytes, mode: int m): file_step

(* A symbolic link at path to target *)
#pub fn make_link (path: !bytes, target: !bytes): file_step

(* The file at path, or the directory and everything in it, removed; a path that is not there is done *)
#pub fn remove_tree (path: !bytes): file_step

(* A setup step that failed marks the test failed and says the case and the error; the answer is whether it was
   done *)
#pub fn expect_step {sn:nat} (t: !test, case_name: string sn, step: file_step): bool

(* ============================================================
   Bytes
   ============================================================ *)

(* dst[off + i, off + n) := src[i, n) *)
fun copy_range {ld,ls:agz}{m,c:nat}{off,i,n:nat | i <= n; n <= c; off + n <= m} .<n - i>.
  (dst: !$A.arr(byte, ld, m), off: int off, src: !$A.arr(byte, ls, c), i: int i, n: int n): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(dst, off + i, $A.get<byte>(src, i))
  in copy_range(dst, off, src, i + 1, n) end

(* dst[i, k) := src[from + i, from + k) *)
fun copy_from {ld,ls:agz}{m,c:nat}{from,i,k:nat | i <= k; k <= m; from + k <= c} .<k - i>.
  (dst: !$A.arr(byte, ld, m), src: !$A.arr(byte, ls, c), from: int from, i: int i, k: int k): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(dst, i, $A.get<byte>(src, from + i))
  in copy_from(dst, src, from, i + 1, k) end

(* The size of an array for n bytes: n, and 1 for none *)
fn at_least_one {n:nat | n <= TEXT_MAX} (n: int n): [c:pos | n <= c; c <= TEXT_MAX] int c =
  if n > 0 then n else 1

implement bytes_of_string {sn} (s) = let
  var b = $B.create()
  val () = $B.bput(b, s)
  val kept = b
  val @(a, n) = $B.into_arr(kept)
in bytes_mk(a, n) end

implement bytes_free (b) = let
  val+ ~bytes_mk(a, _) = b
in $A.free<byte>(a) end

implement bytes_length (b) = let
  val+ @bytes_mk(_, n) = b
  val k = n
  prval () = fold@(b)
in k end

implement bytes_copy (b) = let
  val+ @bytes_mk(a, n) = b
  val c = $A.alloc<byte>(at_least_one(n))
  val () = copy_range(c, 0, a, 0, n)
  val k = n
  prval () = fold@(b)
in bytes_mk(c, k) end

(* a[ai, ai + k) = b[bi, bi + k) *)
fun same_range {la,lb:agz}{ca,cb:nat}{ai,bi,k:nat | ai + k <= ca; bi + k <= cb} .<k>.
  (a: !$A.arr(byte, la, ca), ai: int ai, b: !$A.arr(byte, lb, cb), bi: int bi, k: int k): bool =
  if k = 0 then true
  else if byte2int0($A.get<byte>(a, ai)) != byte2int0($A.get<byte>(b, bi)) then false
  else same_range(a, ai + 1, b, bi + 1, k - 1)

implement bytes_equal (a, b) = let
  val+ @bytes_mk(aa, an) = a
  val+ @bytes_mk(ba, bn) = b
  val same = (if an = bn then same_range(aa, 0, ba, 0, an) else false): bool
  prval () = fold@(b)
  prval () = fold@(a)
in same end

(* Whether needle[0, nn) is at a position p or later of hay[0, hn) *)
fun has_from {lh,ln:agz}{ch,cn:nat}{hn,nn,p:nat | hn <= ch; nn <= cn; p <= hn} .<hn - p>.
  (hay: !$A.arr(byte, lh, ch), hn: int hn, needle: !$A.arr(byte, ln, cn), nn: int nn, p: int p): bool =
  if p + nn > hn then false
  else if same_range(hay, p, needle, 0, nn) then true
  else if p >= hn then false
  else has_from(hay, hn, needle, nn, p + 1)

implement bytes_has (hay, needle) = let
  val+ @bytes_mk(ha, hn) = hay
  val+ @bytes_mk(na, nn) = needle
  val found = has_from(ha, hn, na, nn, 0)
  prval () = fold@(needle)
  prval () = fold@(hay)
in found end

(* Whether a sorts before b, byte by byte, a leading first *)
fun less_from {la,lb:agz}{ca,cb:nat}{an,bn,i:nat | an <= ca; bn <= cb; i <= an; i <= bn} .<an - i>.
  (a: !$A.arr(byte, la, ca), an: int an, b: !$A.arr(byte, lb, cb), bn: int bn, i: int i): bool =
  if i >= an then i < bn
  else if i >= bn then false
  else let
    val x = byte2int0($A.get<byte>(a, i))
    val y = byte2int0($A.get<byte>(b, i))
  in if x < y then true else if x > y then false else less_from(a, an, b, bn, i + 1) end

fn bytes_less (a: !bytes, b: !bytes): bool = let
  val+ @bytes_mk(aa, an) = a
  val+ @bytes_mk(ba, bn) = b
  val less = less_from(aa, an, ba, bn, 0)
  prval () = fold@(b)
  prval () = fold@(a)
in less end

fun print_range {l:agz}{c:nat}{i,n:nat | i <= n; n <= c} .<n - i>.
  (a: !$A.arr(byte, l, c), i: int i, n: int n, to_stderr: bool): void =
  if i >= n then ()
  else let
    val ch = int2char0(byte2int0($A.get<byte>(a, i)))
    val () = (if to_stderr then prerr_char(ch) else print_char(ch))
  in print_range(a, i + 1, n, to_stderr) end

implement bytes_print (b) = let
  val+ @bytes_mk(a, n) = b
  val () = print_range(a, 0, n, false)
  prval () = fold@(b)
in end

implement bytes_prerr (b) = let
  val+ @bytes_mk(a, n) = b
  val () = print_range(a, 0, n, true)
  prval () = fold@(b)
in end

(* a, then b, or none when that is longer than TEXT_MAX *)
fn bytes_join (a: !bytes, b: !bytes): $R.option(bytes) = let
  val+ @bytes_mk(aa, an) = a
  val+ @bytes_mk(ba, bn) = b
  val joined = (if an + bn > TEXT_MAX_BYTES then $R.none()
    else let
      val c = $A.alloc<byte>(at_least_one(an + bn))
      val () = copy_range(c, 0, aa, 0, an)
      val () = copy_range(c, an, ba, 0, bn)
    in $R.some(bytes_mk(c, an + bn)) end): $R.option(bytes)
  prval () = fold@(b)
  prval () = fold@(a)
in joined end

(* The byte at i, or ~1 when i is not in the text *)
fn byte_at (b: !bytes, i: int): int = let
  val+ @bytes_mk(a, n) = b
  val i1 = g1ofg0(i)
  val v = (if i1 >= 0 then (if i1 < n then byte2int0($A.get<byte>(a, i1)) else ~1) else ~1): int
  prval () = fold@(b)
in v end

(* The bytes [f, e) of the array a *)
fn slice_in {l:agz}{c:nat}{f,e:nat | f <= e; e <= c; e - f <= TEXT_MAX}
  (a: !$A.arr(byte, l, c), f: int f, e: int e): bytes = let
  val k = e - f
  val d = $A.alloc<byte>(at_least_one(k))
  val () = copy_from(d, a, f, 0, k)
in bytes_mk(d, k) end

(* The bytes [from, to) of b, the range taken inside the text *)
fn bytes_slice {from,to:nat | from <= to} (b: !bytes, from: int from, to: int to): bytes = let
  val+ @bytes_mk(a, n) = b
  val sliced = (if to <= n then slice_in(a, from, to)
    else if from <= n then slice_in(a, from, n)
    else slice_in(a, n, n)): bytes
  prval () = fold@(b)
in sliced end

(* The text as an exact array for the file package, which adds the NUL; the empty text is one zero byte, the
   empty path *)
fn path_array (b: !bytes): [l:agz][n:pos | n <= TEXT_MAX] @($A.arr(byte, l, n), int n) = let
  val+ @bytes_mk(a, n) = b
  val size = at_least_one(n)
  val c = $A.alloc<byte>(size)
  val () = copy_range(c, 0, a, 0, n)
  prval () = fold@(b)
in @(c, size) end

(* A program's path with its NUL proved (process's NUL_AT) *)
datavtype program =
  | {l:agz}{n:pos}{cs:$A.cells}{k:nat | k < n} program_mk of ($P.NUL_AT(cs, n, k) | $A.barr(l, n, cs))

fn program_of (b: !bytes): program = let
  val+ @bytes_mk(a, n) = b
  val grown = $A.alloc<byte>(n + 1)
  val () = copy_range(grown, 0, a, 0, n)
  val k = n
  prval () = fold@(b)
  val (cells | barr) = $A.barr_of_arr(grown)
  val (set | barr) = $A.barr_set(barr, k, 0)
  prval len_ok = $A.setc_len(set, cells)
  prval nul_ok = $A.setc_nth_same(set)
in program_mk($P.NUL_mk(len_ok, nul_ok) | barr) end

fn entry_of (b: bytes): $P.arg_entry = let
  val+ ~bytes_mk(a, n) = b
in @(a, n) end

(* The decimal digits of a count *)
fn bytes_of_int (k: int): bytes = let
  var b = $B.create()
  val () = $B.put_int(b, k)
  val kept = b
  val @(a, n) = $B.into_arr(kept)
in bytes_mk(a, n) end

(* ============================================================
   The test
   ============================================================ *)

#define LINE_MAX 65536

(* The word that starts at p ends at the first NUL at or after it, or at k *)
fun word_end {l:agz}{c:nat}{k,p:nat | p <= k; k <= c} .<k - p>.
  (buf: !$A.arr(byte, l, c), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else word_end(buf, k, p + 1)

(* The start of word n (argv[0] is word 0), or k when there is none *)
fun word_start {l:agz}{c:nat}{k,p:nat | p <= k; k <= c} .<k - p>.
  (buf: !$A.arr(byte, l, c), k: int k, p: int p, n: int): [r:nat | r <= k] int r =
  if n <= 0 then p
  else let
    val e = word_end(buf, k, p)
  in if e >= k then k else word_start(buf, k, e + 1, n - 1) end

(* Word n of a NUL-separated line *)
fn word_of (line: !bytes, n: int): bytes = let
  val+ @bytes_mk(a, k) = line
  val s = word_start(a, k, 0, n)
  val e = word_end(a, k, s)
  prval () = fold@(line)
in bytes_slice(line, s, e) end

(* A buffer of LINE_MAX bytes, k of them read, as a text; none when they filled it (the line may be cut) *)
fn line_bytes {l:agz}{k:nat | k <= LINE_MAX} (buf: $A.arr(byte, l, LINE_MAX), k: int k): $R.option(bytes) =
  if k >= LINE_MAX then let
    val () = $A.free<byte>(buf)
  in $R.none() end
  else let
    val c = $A.alloc<byte>(at_least_one(k))
    val () = copy_range(c, 0, buf, 0, k)
    val () = $A.free<byte>(buf)
  in $R.some(bytes_mk(c, k)) end

(* The arguments, NUL-separated; none when they fill LINE_MAX bytes *)
fn arguments_line (): $R.option(bytes) = let
  val buf = $A.alloc<byte>(LINE_MAX)
in
  case+ $E.args_read(buf, LINE_MAX) of
  | ~$R.some(k) => line_bytes(buf, k)
  | ~$R.none() => let val () = $A.free<byte>(buf) in $R.some(bytes_of_string("")) end
end

(* The working directory; none when it cannot be read or fills LINE_MAX bytes *)
fn directory_line (): $R.option(bytes) = let
  val buf = $A.alloc<byte>(LINE_MAX)
in
  case+ $E.cwd_read(buf, LINE_MAX) of
  | ~$R.some(k) => line_bytes(buf, k)
  | ~$R.none() => let val () = $A.free<byte>(buf) in $R.none() end
end

(* The driver's own value of a variable, each case its own constructor *)
datavtype variable =
  | variable_set of (bytes)
  | variable_unset of ()
  | variable_too_long of ()

fn variable_get {nn:pos | nn < TEXT_MAX} (name: string nn): variable = let
  val nb = bytes_of_string(name)
  val @(na, nl) = path_array(nb)
  val () = bytes_free(nb)
  val @(fz, bw) = $A.freeze<byte>(na)
  val buf = $A.alloc<byte>(TEXT_MAX_BYTES + 1)
  val got = $E.get(bw, nl, buf, TEXT_MAX_BYTES + 1)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ got of
  | ~$R.none() => let val () = $A.free<byte>(buf) in variable_unset() end
  | ~$R.some(k) =>
    if k > TEXT_MAX_BYTES then let val () = $A.free<byte>(buf) in variable_too_long() end
    else let
      val c = $A.alloc<byte>(at_least_one(k))
      val () = copy_range(c, 0, buf, 0, k)
      val () = $A.free<byte>(buf)
    in variable_set(bytes_mk(c, k)) end
end

(* The value of a variable that is set and not empty, as ${X:-y} takes it, else the fallback *)
fn variable_or {nn:pos | nn < TEXT_MAX} (name: string nn, fallback: bytes): bytes =
  case+ variable_get(name) of
  | ~variable_set(v) =>
    if bytes_length(v) > 0 then let val () = bytes_free(fallback) in v end
    else let val () = bytes_free(v) in fallback end
  | ~variable_unset() => fallback
  | ~variable_too_long() => fallback

(* The base of the temporary directory: BATS_KEPT_DIR, else TMPDIR, else /tmp, as keep-on-fail.sh's *)
fn base_directory (): bytes =
  variable_or("BATS_KEPT_DIR", variable_or("TMPDIR", bytes_of_string("/tmp")))

fn make_directories_raw (path: !bytes): $R.result(int, $F.io_error) = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val made = $F.file_make_directories(bw, pn, 493)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ made of
  | ~$F.DirectoriesCreated(_) => $R.ok(0)
  | ~$F.DirectoryExisted() => $R.ok(0)
  | ~$F.MakeDirectoriesFailed(e) => $R.err(e)
end

(* <base>/bats-tmp.XXXXXX made *)
fn make_temp (base: !bytes): $R.result(bytes, start_failure) = let
  val suffix = bytes_of_string("/bats-tmp.")
  val leading = bytes_join(base, suffix)
  val () = bytes_free(suffix)
in
  case+ leading of
  | ~$R.none() => $R.err(start_path_too_long())
  | ~$R.some(p) => let
      val @(pa, pn) = path_array(p)
      val () = bytes_free(p)
      val out = $A.alloc<byte>(pn + 6)
      val @(fz, bw) = $A.freeze<byte>(pa)
      val made = $F.file_make_temp_directory(bw, pn, out, pn + 6)
      val () = $A.drop<byte>(fz, bw)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in
      case+ made of
      | ~$F.TempDirectoryMade() =>
        if pn + 6 <= TEXT_MAX_BYTES then $R.ok(bytes_mk(out, pn + 6))
        else let val () = $A.free<byte>(out) in $R.err(start_path_too_long()) end
      | ~$F.TempDirectoryFailed(e) => let
          val () = $A.free<byte>(out)
        in $R.err(start_directory_not_made(e)) end
    end
end

(* path, absolute: taken from start when it is relative, as keep-on-fail.sh's cd and pwd *)
fn absolute (start: !bytes, path: bytes): $R.option(bytes) =
  if byte_at(path, 0) = 47 then $R.some(path)
  else let
    val slash = bytes_of_string("/")
    val with_slash = bytes_join(start, slash)
    val () = bytes_free(slash)
  in
    case+ with_slash of
    | ~$R.none() => let val () = bytes_free(path) in $R.none() end
    | ~$R.some(w) => let
        val joined = bytes_join(w, path)
        val () = bytes_free(w)
        val () = bytes_free(path)
      in joined end
  end

(* The test, from its name, its arguments and the directory it started in *)
fn test_open (name: bytes, arguments: bytes, start: bytes): $R.result(test, start_failure) =
  case+ absolute(start, base_directory()) of
  | ~$R.none() => let
      val () = bytes_free(name)
      val () = bytes_free(arguments)
      val () = bytes_free(start)
    in $R.err(start_path_too_long()) end
  | ~$R.some(base) => (case+ make_directories_raw(base) of
    | ~$R.err(e) => let
        val () = bytes_free(base)
        val () = bytes_free(name)
        val () = bytes_free(arguments)
        val () = bytes_free(start)
      in $R.err(start_base_not_made(e)) end
    | ~$R.ok(_) => let
        val made = make_temp(base)
        val () = bytes_free(base)
      in
        case+ made of
        | ~$R.ok(directory) => $R.ok(test_mk(name, arguments, directory, start, 0, false, false))
        | ~$R.err(f) => let
            val () = bytes_free(name)
            val () = bytes_free(arguments)
            val () = bytes_free(start)
          in $R.err(f) end
      end)

implement test_start {sn} (name) =
  case+ arguments_line() of
  | ~$R.none() => $R.err(start_arguments_too_long())
  | ~$R.some(arguments) => (case+ directory_line() of
    | ~$R.none() => let val () = bytes_free(arguments) in $R.err(start_directory_unknown()) end
    | ~$R.some(start) => test_open(bytes_of_string(name), arguments, start))

implement start_failure_say (f) = let
  val () = prerr! ("FAIL: the test could not start: ")
in
  case+ f of
  | ~start_arguments_too_long() =>
    prerrln! ("its arguments fill 65536 bytes; next step: give it shorter paths")
  | ~start_directory_unknown() =>
    prerrln! ("its working directory could not be read; next step: run it from a directory that exists")
  | ~start_base_not_made(e) =>
    prerrln! ("the base directory (BATS_KEPT_DIR, else TMPDIR, else /tmp) could not be made: ",
      $F.io_error_text(e), "; next step: set BATS_KEPT_DIR to a directory that can be written")
  | ~start_directory_not_made(e) =>
    prerrln! ("its temporary directory could not be made: ", $F.io_error_text(e),
      "; next step: free space in, or allow writing to, the base directory")
  | ~start_path_too_long() =>
    prerrln! ("the path of its directory is longer than 524288 bytes; next step: set BATS_KEPT_DIR to a short path")
end

implement test_argument (t, n) = let
  val+ @test_mk(_, arguments, _, _, _, _, _) = t
  val w = word_of(arguments, n)
  prval () = fold@(t)
in w end

implement test_directory (t) = let
  val+ @test_mk(_, _, directory, _, _, _, _) = t
  val d = bytes_copy(directory)
  prval () = fold@(t)
in d end

(* The directory the test started in *)
fn test_start_directory (t: !test): bytes = let
  val+ @test_mk(_, _, _, start, _, _, _) = t
  val d = bytes_copy(start)
  prval () = fold@(t)
in d end

(* The number of the next run *)
fn test_next_run (t: !test): int = let
  val+ @test_mk(_, _, _, _, runs, _, _) = t
  val k = runs + 1
  val () = runs := k
  prval () = fold@(t)
in k end

implement test_verdict (t) = let
  val+ @test_mk(_, _, _, _, _, failed, _) = t
  val v = (if failed then verdict_failed() else verdict_passed()): verdict
  prval () = fold@(t)
in v end

fn mark_failed (t: !test): void = let
  val+ @test_mk(_, _, _, _, _, failed, since) = t
  val () = failed := true
  val () = since := true
  prval () = fold@(t)
in end

implement test_fail {sc,sw} (t, case_name, what) = let
  val () = mark_failed(t)
in println! ("FAIL: ", case_name, ": ", what) end

implement case_ok {sn} (t, case_name) = let
  val+ @test_mk(_, _, _, _, _, _, since) = t
  val failed_since = since
  val () = since := false
  prval () = fold@(t)
in if failed_since then () else println! ("ok   ", case_name) end

implement join (t, a, b) =
  case+ bytes_join(a, b) of
  | ~$R.some(j) => j
  | ~$R.none() => let
      val () = test_fail(t, "join", "a text is longer than 524288 bytes")
    in bytes_of_string("") end

implement join_string {sn} (t, a, s) = let
  val b = bytes_of_string(s)
  val j = join(t, a, b)
  val () = bytes_free(b)
in j end

implement test_path {sn} (t, relative) = let
  val d = test_directory(t)
  val slash = join_string(t, d, "/")
  val p = join_string(t, slash, relative)
  val () = bytes_free(d)
  val () = bytes_free(slash)
in p end

(* "kept: <directory> (<name>)" on stderr *)
fn say_kept (directory: !bytes, name: !bytes): void = let
  val () = prerr! ("kept: ")
  val () = bytes_prerr(directory)
  val () = prerr! (" (")
  val () = bytes_prerr(name)
in prerrln! (")") end

implement test_end (t) = let
  val+ ~test_mk(name, arguments, directory, start, _, failed, _) = t
  val () = bytes_free(arguments)
  val () = bytes_free(start)
  val status = (if failed then let
      val () = say_kept(directory, name)
    in 1 end
    else (case+ remove_tree(directory) of
      | ~file_step_done() => let val () = println! ("all passed") in 0 end
      | ~file_step_failed(e) => let
          val () = println! ("FAIL: the temporary directory could not be removed: ", $F.io_error_text(e))
          val () = say_kept(directory, name)
        in 1 end)): [s:nat | s <= 1] int s
  val () = bytes_free(name)
  val () = bytes_free(directory)
in status end

(* ============================================================
   The environment
   ============================================================ *)

implement environment_empty () = environment_mk($L.list_vt_nil())

fun bytes_list_free {n:nat} .<n>. (xs: $L.list_vt(bytes, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(x, rest) => let val () = bytes_free(x) in bytes_list_free(rest) end

fun bytes_list_copy {n:nat} .<n>. (xs: !$L.list_vt(bytes, n)): $L.list_vt(bytes, n) =
  case+ xs of
  | $L.list_vt_nil() => $L.list_vt_nil()
  | @$L.list_vt_cons(x, rest) => let
      val c = bytes_copy(x)
      val r = bytes_list_copy(rest)
      prval () = fold@(xs)
    in $L.list_vt_cons(c, r) end

implement environment_free (e) = let
  val+ ~environment_mk(xs) = e
in bytes_list_free(xs) end

implement environment_copy (e) = let
  val+ @environment_mk(xs) = e
  val c = bytes_list_copy(xs)
  prval () = fold@(e)
in environment_mk(c) end

(* Whether text starts with leading *)
fn starts_with (text: !bytes, leading: !bytes): bool = let
  val+ @bytes_mk(ta, tn) = text
  val+ @bytes_mk(pa, pn) = leading
  val yes = (if pn <= tn then same_range(ta, 0, pa, 0, pn) else false): bool
  prval () = fold@(leading)
  prval () = fold@(text)
in yes end

fun without_prefix {n:nat} .<n>. (xs: $L.list_vt(bytes, n), leading: !bytes): $L.listv(bytes) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_nil()
  | ~$L.list_vt_cons(x, rest) =>
    if starts_with(x, leading) then let
      val () = bytes_free(x)
    in without_prefix(rest, leading) end
    else $L.list_vt_cons(x, without_prefix(rest, leading))

implement environment_remove {nn} (e, name) = let
  val+ ~environment_mk(xs) = e
  val n = bytes_of_string(name)
  val eq = bytes_of_string("=")
  val leading = bytes_join(n, eq)
  val () = bytes_free(n)
  val () = bytes_free(eq)
in
  case+ leading of
  | ~$R.some(p) => let
      val kept = without_prefix(xs, p)
      val () = bytes_free(p)
    in environment_mk(kept) end
  | ~$R.none() => environment_mk(xs)
end

implement environment_set {nn} (t, e, name, value) = let
  val+ ~environment_mk(xs) = environment_remove(e, name)
  val n = bytes_of_string(name)
  val leading = join_string(t, n, "=")
  val entry = join(t, leading, value)
  val () = bytes_free(n)
  val () = bytes_free(leading)
in environment_mk($L.list_vt_cons(entry, xs)) end

implement environment_pass {nn} (t, e, name) =
  case+ variable_get(name) of
  | ~variable_set(v) => let
      val e = environment_set(t, e, name, v)
      val () = bytes_free(v)
    in e end
  | ~variable_unset() => e
  | ~variable_too_long() => let
      val () = test_fail(t, "environment", "a variable to pass is longer than 524288 bytes")
    in e end

(* ============================================================
   Commands and runs
   ============================================================ *)

implement command_new (t, program, e) = let
  val d = test_directory(t)
  val words = $L.list_vt_cons(bytes_copy(program), $L.list_vt_nil())
in command_mk(program, words, e, d) end

fun append_last {n:nat} .<n>. (xs: $L.list_vt(bytes, n), x: bytes): $L.list_vt(bytes, n + 1) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_cons(x, $L.list_vt_nil())
  | ~$L.list_vt_cons(y, rest) => $L.list_vt_cons(y, append_last(rest, x))

implement command_argument (c, argument) = let
  val+ ~command_mk(program, words, e, d) = c
in command_mk(program, append_last(words, argument), e, d) end

implement command_argument_string {sn} (c, argument) = command_argument(c, bytes_of_string(argument))

implement command_directory (c, directory) = let
  val+ ~command_mk(program, words, e, d) = c
  val () = bytes_free(d)
in command_mk(program, words, e, directory) end

fun entries_of {n:nat} .<n>. (xs: $L.list_vt(bytes, n)): $L.list_vt($P.arg_entry, n) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_nil()
  | ~$L.list_vt_cons(x, rest) => $L.list_vt_cons(entry_of(x), entries_of(rest))

(* shown, then a space and each word; a word that would make it longer than TEXT_MAX is left out *)
fun words_shown {n:nat} .<n>. (xs: !$L.list_vt(bytes, n), shown: bytes): bytes =
  case+ xs of
  | $L.list_vt_nil() => shown
  | @$L.list_vt_cons(x, rest) => let
      val sep = (if bytes_length(shown) > 0 then bytes_of_string(" ") else bytes_of_string("")): bytes
      val spaced = bytes_join(shown, sep)
      val () = bytes_free(sep)
      val next = (case+ spaced of
        | ~$R.none() => shown
        | ~$R.some(s) => (case+ bytes_join(s, x) of
          | ~$R.some(j) => let
              val () = bytes_free(s)
              val () = bytes_free(shown)
            in j end
          | ~$R.none() => let val () = bytes_free(s) in shown end)): bytes
      val r = words_shown(rest, next)
      prval () = fold@(xs)
    in r end

fn ending_of (outcome: $P.child_outcome): ending =
  case+ outcome of
  | ~$P.child_exited(status) => ending_exited(status)
  | ~$P.child_signaled(signal) => ending_signaled(signal)
  | ~$P.child_wait_failed(errno) => ending_wait_failed(errno)
  | ~$P.child_wait_unexpected(raw) => ending_wait_unexpected(raw)

(* The file at path opened for writing, created or truncated, with the permission bits mode *)
fn open_for_writing {m:nat | m <= 4095} (path: !bytes, mode: int m): $R.result($F.fd, $F.io_error) = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val opened = $F.file_open(bw, pn, $F.WriteOnly(), $F.CreateOrTruncate(), mode)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in opened end

(* This process's working directory changed to path *)
fn change_directory (path: !bytes): $R.result(int, $F.io_error) = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val changed = $F.file_chdir(bw, pn)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in changed end

#define CHUNK 65536

(* Why a file could not be read whole: a read failed; it held more than its size said when it was opened *)
datavtype short_read =
  | short_read_failed of ($F.io_error)
  | short_read_grew of ()

(* At the size the file had: one more read must find its end *)
fn read_end {lc:agz}{m:nat}{pos:nat | pos <= m}
  (f: !$F.fd, chunk: !$A.arr(byte, lc, CHUNK), pos: int pos): $R.result([k:nat | k <= m] int k, short_read) =
  case+ $F.file_read(f, chunk, CHUNK) of
  | ~$R.err(e) => $R.err(short_read_failed(e))
  | ~$R.ok(k) => if k = 0 then $R.ok(pos) else $R.err(short_read_grew())

(* The file's bytes from pos on, put in dst a chunk at a time until the end *)
fun read_rest {ld,lc:agz}{m:nat}{pos:nat | pos <= m} .<m - pos>.
  (f: !$F.fd, chunk: !$A.arr(byte, lc, CHUNK), dst: !$A.arr(byte, ld, m), m: int m, pos: int pos)
  : $R.result([k:nat | k <= m] int k, short_read) =
  case+ $F.file_read(f, chunk, CHUNK) of
  | ~$R.err(e) => $R.err(short_read_failed(e))
  | ~$R.ok(k) =>
    if k = 0 then $R.ok(pos)
    else if pos + k > m then $R.err(short_read_grew())
    else let
      val () = copy_range(dst, pos, chunk, 0, k)
    in
      if pos + k = m then read_end{lc}{m}(f, chunk, pos + k)
      else read_rest(f, chunk, dst, m, pos + k)
    end

(* The open file f, of s bytes, read whole and closed *)
fn read_open {s:nat | s <= TEXT_MAX} (f: $F.fd, s: int s): stream = let
  val cap = at_least_one(s)
  val dst = $A.alloc<byte>(cap)
  val chunk = $A.alloc<byte>(CHUNK)
  val got = read_rest(f, chunk, dst, cap, 0)
  val () = $A.free<byte>(chunk)
  val closed = $F.file_close(f)
  val () = (case+ closed of ~$R.ok(_) => () | ~$R.err(_) => ())
in
  case+ got of
  | ~$R.ok(k) => stream_bytes(bytes_mk(dst, k))
  | ~$R.err(short) => let
      val () = $A.free<byte>(dst)
    in
      case+ short of
      | ~short_read_failed(e) => stream_unreadable(e)
      | ~short_read_grew() => stream_too_long()
    end
end

(* The file at path read whole, when it holds at most TEXT_MAX bytes *)
fn read_file (path: !bytes): stream = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val read = (case+ $F.file_size(bw, pn) of
    | ~$R.err(e) => stream_unreadable(e)
    | ~$R.ok(s) =>
      if s > TEXT_MAX_BYTES then stream_too_long()
      else (case+ $F.file_open(bw, pn, $F.ReadOnly(), $F.OpenExisting(), 0) of
        | ~$R.err(e) => stream_unreadable(e)
        | ~$R.ok(f) => read_open(f, s))): stream
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in read end

fn stream_free (s: stream): void =
  case+ s of
  | ~stream_bytes(b) => bytes_free(b)
  | ~stream_too_long() => ()
  | ~stream_unreadable(_) => ()

(* The paths of the stream files of run k: <directory>/run-<k>.stdout and .stderr *)
fn stream_paths (t: !test): @(bytes, bytes) = let
  val k = bytes_of_int(test_next_run(t))
  val run_dir = test_path(t, "run-")
  val base = join(t, run_dir, k)
  val out = join_string(t, base, ".stdout")
  val err = join_string(t, base, ".stderr")
  val () = bytes_free(k)
  val () = bytes_free(run_dir)
  val () = bytes_free(base)
in @(out, err) end

(* A run that ended before it ran: no stream, the ending *)
fn ended_before (shown: bytes, e: ending): run_result =
  run_result_mk(stream_bytes(bytes_of_string("")), stream_bytes(bytes_of_string("")), e, shown)


fn fd_close (f: $F.fd): void =
  case+ $F.file_close(f) of
  | ~$R.ok(_) => ()
  | ~$R.err(_) => ()

(* The parts of a command that a start which did not run frees *)
fn command_parts_free (program: bytes, words: $L.listv(bytes), e: environment, directory: bytes): void = let
  val () = bytes_free(program)
  val () = bytes_list_free(words)
  val () = environment_free(e)
in bytes_free(directory) end

implement start_background (t, c) = let
  val+ ~command_mk(program, words, e, directory) = c
  val shown = words_shown(words, bytes_of_string(""))
  val @(out_path, err_path) = stream_paths(t)
in
  case+ open_for_writing(out_path, 420) of
  | ~$R.err(error) => let
      val () = command_parts_free(program, words, e, directory)
      val () = bytes_free(out_path)
      val () = bytes_free(err_path)
    in started_ended(ended_before(shown, ending_streams_not_made(error))) end
  | ~$R.ok(out_fd) => (case+ open_for_writing(err_path, 420) of
    | ~$R.err(error) => let
        val () = fd_close(out_fd)
        val () = command_parts_free(program, words, e, directory)
        val () = bytes_free(out_path)
        val () = bytes_free(err_path)
      in started_ended(ended_before(shown, ending_streams_not_made(error))) end
    | ~$R.ok(err_fd) => (case+ change_directory(directory) of
      | ~$R.err(error) => let
          val () = fd_close(out_fd)
          val () = fd_close(err_fd)
          val () = command_parts_free(program, words, e, directory)
          val () = bytes_free(out_path)
          val () = bytes_free(err_path)
        in started_ended(ended_before(shown, ending_directory_refused(error))) end
      | ~$R.ok(_) => let
          (* test driver: this process enters the command's directory, spawns, and goes back to where the test
             started; process's spawn_in_directory_proved takes no environment of its own *)
          val+ ~program_mk(nul | path) = program_of(program)
          val () = bytes_free(program)
          val () = bytes_free(directory)
          val+ ~environment_mk(variables) = e
          val @(fz, bv) = $A.barr_freeze(path)
          val spawned = $P.spawn_unreaped(nul | bv, entries_of(words), entries_of(variables), $P.dev_null(),
            $P.inherit_fd(out_fd), $P.inherit_fd(err_fd))
          val () = $A.cborrow_drop(fz, bv)
          val () = $A.barr_free($A.barr_thaw(fz))
          val back = test_start_directory(t)
          val () = (case+ change_directory(back) of
            | ~$R.ok(_) => ()
            | ~$R.err(_) => test_fail(t, "run", "the driver could not go back to the directory the test started in"))
          val () = bytes_free(back)
        in
          case+ spawned of
          | ~$R.ok(child) => let
              val+ ~$P.spawned_mk(handle, stdin_end, stdout_end, stderr_end) = child
              val () = $P.pipe_end_close(stdin_end)
              val () = $P.pipe_end_close(stdout_end)
              val () = $P.pipe_end_close(stderr_end)
            in started_running(running_mk(handle, shown, out_path, err_path)) end
          | ~$R.err(errno) => let
              val r = run_result_mk(read_file(out_path), read_file(err_path), ending_not_started(errno), shown)
              val () = bytes_free(out_path)
              val () = bytes_free(err_path)
            in started_ended(r) end
        end))
end

implement running_signal (r, s) = let
  val+ @running_mk(child, _, _, _) = r
  val sent = $P.child_signal(child, s)
  prval () = fold@(r)
in sent end

implement running_pid (r) = let
  val+ @running_mk(child, _, _, _) = r
  val pid = $P.unreaped_pid(child)
  prval () = fold@(r)
in pid end

implement running_wait (r) = let
  val+ ~running_mk(child, shown, out_path, err_path) = r
  val e = ending_of($P.unreaped_wait(child))
  val result = run_result_mk(read_file(out_path), read_file(err_path), e, shown)
  val () = bytes_free(out_path)
  val () = bytes_free(err_path)
in result end

implement run (t, c) =
  case+ start_background(t, c) of
  | ~started_running(r) => running_wait(r)
  | ~started_ended(r) => r

fn ending_free (e: ending): void =
  case+ e of
  | ~ending_exited(_) => ()
  | ~ending_signaled(_) => ()
  | ~ending_not_started(_) => ()
  | ~ending_directory_refused(_) => ()
  | ~ending_streams_not_made(_) => ()
  | ~ending_wait_failed(_) => ()
  | ~ending_wait_unexpected(_) => ()

implement run_result_free (r) = let
  val+ ~run_result_mk(out, err, e, shown) = r
  val () = stream_free(out)
  val () = stream_free(err)
  val () = ending_free(e)
in bytes_free(shown) end

(* The bytes up to the first newline, or all of them *)
fun line_end {l:agz}{c:nat}{n,i:nat | i <= n; n <= c} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i): [r:nat | r <= n] int r =
  if i >= n then n
  else if byte2int0($A.get<byte>(a, i)) = 10 then i
  else line_end(a, n, i + 1)

fn first_line (b: !bytes): bytes = let
  val+ @bytes_mk(a, n) = b
  val e = line_end(a, n, 0)
  prval () = fold@(b)
in bytes_slice(b, 0, e) end

fn stream_first_line (s: !stream): bytes =
  case+ s of
  | stream_bytes(b) => first_line(b)
  | stream_too_long() => bytes_of_string("")
  | stream_unreadable(_) => bytes_of_string("")

implement stream_line (r, which) = let
  val+ @run_result_mk(out, err, _, _) = r
  val line = (case+ which of
    | stream_stdout() => stream_first_line(out)
    | stream_stderr() => stream_first_line(err)): bytes
  prval () = fold@(r)
in line end

(* ============================================================
   The comparisons
   ============================================================ *)

fn text_holds (b: !bytes, e: !text_expected): bool =
  case+ e of
  | text_equal(x) => bytes_equal(b, x)
  | text_has(x) => bytes_has(b, x)
  | text_lacks(x) => ~bytes_has(b, x)
  | text_empty() => bytes_length(b) = 0
  | text_not_empty() => bytes_length(b) > 0

fn text_expected_say (e: !text_expected): void =
  case+ e of
  | text_equal(x) => let val () = print! ("exactly [") val () = bytes_print(x) in print! ("]") end
  | text_has(x) => let val () = print! ("holding [") val () = bytes_print(x) in print! ("]") end
  | text_lacks(x) => let val () = print! ("without [") val () = bytes_print(x) in print! ("]") end
  | text_empty() => print! ("empty")
  | text_not_empty() => print! ("not empty")

fn text_expected_free (e: text_expected): void =
  case+ e of
  | ~text_equal(x) => bytes_free(x)
  | ~text_has(x) => bytes_free(x)
  | ~text_lacks(x) => bytes_free(x)
  | ~text_empty() => ()
  | ~text_not_empty() => ()

fn stream_say (s: !stream): void =
  case+ s of
  | stream_bytes(b) => let val () = print! ("[") val () = bytes_print(b) in println! ("]") end
  | stream_too_long() => println! ("(longer than 524288 bytes)")
  | stream_unreadable(e) => println! ("(its file could not be read: ", $F.io_error_text(e), ")")

fn ending_say (e: !ending): void =
  case+ e of
  | ending_exited(status) => print! ("exited with status ", status)
  | ending_signaled(signal) => print! ("was ended by signal ", signal)
  | ending_not_started(errno) => print! ("could not start (errno ", errno, ")")
  | ending_directory_refused(error) => print! ("could not enter its directory (", $F.io_error_text(error), ")")
  | ending_streams_not_made(error) => print! ("had no files for its streams (", $F.io_error_text(error), ")")
  | ending_wait_failed(errno) => print! ("could not be waited for (errno ", errno, ")")
  | ending_wait_unexpected(raw) => print! ("ended with the wait status ", raw, ", neither an exit nor a signal")

(* The run, said after a failure: its command line, how it ended and both streams *)
fn run_say (r: !run_result): void = let
  val+ @run_result_mk(out, err, e, shown) = r
  val () = print! ("  the run: ")
  val () = bytes_print(shown)
  val () = print! ("\n  it ")
  val () = ending_say(e)
  val () = print! ("\n  its stdout: ")
  val () = stream_say(out)
  val () = print! ("  its stderr: ")
  val () = stream_say(err)
  prval () = fold@(r)
in end

fn stream_holds (s: !stream, e: !text_expected): bool =
  case+ s of
  | stream_bytes(b) => text_holds(b, e)
  | stream_too_long() => false
  | stream_unreadable(_) => false

implement expect_stream {sn} (t, case_name, r, which, e) = let
  val+ @run_result_mk(out, err, _, _) = r
  val held = (case+ which of
    | stream_stdout() => stream_holds(out, e)
    | stream_stderr() => stream_holds(err, e)): bool
  prval () = fold@(r)
  val () = (if held then () else let
      val () = mark_failed(t)
      val () = print! ("FAIL: ", case_name, ": ")
      val () = (case+ which of stream_stdout() => print! ("stdout") | stream_stderr() => print! ("stderr"))
      val () = print! (" is not ")
      val () = text_expected_say(e)
      val () = print_newline()
    in run_say(r) end)
  val () = text_expected_free(e)
in held end

fn ending_holds (e: !ending, x: !ending_expected): bool =
  case+ e of
  | ending_exited(status) => (case+ x of
    | ending_exit_is(wanted) => status = wanted
    | ending_exit_not_zero() => status != 0
    | ending_signal_is(_) => false)
  | ending_signaled(signal) => (case+ x of
    | ending_exit_is(_) => false
    | ending_exit_not_zero() => false
    | ending_signal_is(wanted) => signal = wanted)
  | ending_not_started(_) => false
  | ending_directory_refused(_) => false
  | ending_streams_not_made(_) => false
  | ending_wait_failed(_) => false
  | ending_wait_unexpected(_) => false

fn ending_expected_say (x: !ending_expected): void =
  case+ x of
  | ending_exit_is(status) => print! ("an exit with status ", status)
  | ending_exit_not_zero() => print! ("an exit with a status other than 0")
  | ending_signal_is(signal) => print! ("an end by signal ", signal)

implement expect_ending {sn} (t, case_name, r, x) = let
  val+ @run_result_mk(_, _, e, _) = r
  val held = ending_holds(e, x)
  prval () = fold@(r)
  val () = (if held then () else let
      val () = mark_failed(t)
      val () = print! ("FAIL: ", case_name, ": the run did not end with ")
      val () = ending_expected_say(x)
      val () = print_newline()
    in run_say(r) end)
  val () = (case+ x of ~ending_exit_is(_) => () | ~ending_exit_not_zero() => () | ~ending_signal_is(_) => ())
in held end

(* What is at a path, not following a link, each its own constructor *)
datavtype found =
  | found_nothing of ()
  | found_file of ()
  | found_directory of ()
  | found_link of (bytes)
  | found_other of ()
  | found_unreadable of ($F.io_error)


(* A link's target, read without following it, each answer its own constructor *)
datavtype link_answer =
  | link_is of (bytes)
  | link_not of ()
  | link_failed of ($F.io_error)

(* The first k bytes of a link's target buffer *)
fn target_bytes {l:agz}{k:nat | k < 4096} (buffer: !$A.arr(byte, l, 4096), k: int k): bytes = let
  val c = $A.alloc<byte>(at_least_one(k))
  val () = copy_range(c, 0, buffer, 0, k)
in bytes_mk(c, k) end

fn link_answer_of {l:agz} (outcome: $F.read_link_outcome(4096), buffer: !$A.arr(byte, l, 4096)): link_answer =
  case+ outcome of
  | ~$F.LinkTarget(k) => link_is(target_bytes(buffer, k))
  | ~$F.LinkTargetTooLong() => link_is(bytes_of_string("(a target of 4096 bytes or more)"))
  | ~$F.NotASymlink() => link_not()
  | ~$F.ReadLinkFailed(e) => link_failed(e)

fn link_target (path: !bytes): link_answer = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val buffer = $A.alloc<byte>(4096)
  val outcome = $F.file_read_link(bw, pn, buffer, 4096)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val answer = link_answer_of(outcome, buffer)
  val () = $A.free<byte>(buffer)
in answer end

fn found_at (path: !bytes): found = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val what = (case+ link_target(path) of
    | ~link_is(b) => found_link(b)
    | ~link_not() => (case+ $F.file_info(bw, pn) of
      | ~$F.FileInfo(kind, _, _, _) => (case+ kind of
        | $F.RegularFile() => found_file()
        | $F.Directory() => found_directory()
        | $F.Symlink() => found_other()
        | $F.OtherFile() => found_other())
      | ~$F.FileInfoFailed(e) => found_unreadable(e))
    | ~link_failed(e) => (case+ e of
      | $F.NotFound() => found_nothing()
      | _ => found_unreadable(e))): found
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in what end

fn found_free (f: found): void =
  case+ f of
  | ~found_nothing() => ()
  | ~found_file() => ()
  | ~found_directory() => ()
  | ~found_link(b) => bytes_free(b)
  | ~found_other() => ()
  | ~found_unreadable(_) => ()

fn found_say (f: !found): void =
  case+ f of
  | found_nothing() => print! ("nothing")
  | found_file() => print! ("a file")
  | found_directory() => print! ("a directory")
  | found_link(b) => let val () = print! ("a link to [") val () = bytes_print(b) in print! ("]") end
  | found_other() => print! ("neither a file, a directory nor a link")
  | found_unreadable(e) => print! ("a path that could not be read (", $F.io_error_text(e), ")")

fn directory_is_empty (path: !bytes): bool = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val empty = (case+ $F.directory_emptiness(bw, pn) of
    | ~$F.DirectoryIsEmpty() => true
    | ~$F.DirectoryHasEntries() => false
    | ~$F.PathIsNotADirectory() => false
    | ~$F.EmptinessFailed(_) => false): bool
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in empty end

fn path_holds (path: !bytes, f: !found, e: !path_expected): bool =
  case+ e of
  | path_absent() => (case+ f of found_nothing() => true | _ => false)
  | path_file() => (case+ f of found_file() => true | _ => false)
  | path_directory() => (case+ f of found_directory() => true | _ => false)
  | path_empty_directory() => (case+ f of found_directory() => directory_is_empty(path) | _ => false)
  | path_link_to(target) => (case+ f of found_link(b) => bytes_equal(b, target) | _ => false)

fn path_expected_say (e: !path_expected): void =
  case+ e of
  | path_absent() => print! ("nothing")
  | path_file() => print! ("a file")
  | path_directory() => print! ("a directory")
  | path_empty_directory() => print! ("an empty directory")
  | path_link_to(b) => let val () = print! ("a link to [") val () = bytes_print(b) in print! ("]") end

fn path_expected_free (e: path_expected): void =
  case+ e of
  | ~path_absent() => ()
  | ~path_file() => ()
  | ~path_directory() => ()
  | ~path_empty_directory() => ()
  | ~path_link_to(b) => bytes_free(b)

implement expect_path {sn} (t, case_name, path, e) = let
  val f = found_at(path)
  val held = path_holds(path, f, e)
  val () = (if held then () else let
      val () = mark_failed(t)
      val () = print! ("FAIL: ", case_name, ": at [")
      val () = bytes_print(path)
      val () = print! ("] the test expected ")
      val () = path_expected_say(e)
      val () = print! (", and found ")
      val () = found_say(f)
    in print_newline() end)
  val () = found_free(f)
  val () = path_expected_free(e)
in held end

implement expect_file {sn} (t, case_name, path, e) = let
  val s = read_file(path)
  val held = stream_holds(s, e)
  val () = (if held then () else let
      val () = mark_failed(t)
      val () = print! ("FAIL: ", case_name, ": the file [")
      val () = bytes_print(path)
      val () = print! ("] is not ")
      val () = text_expected_say(e)
      val () = print! ("; it holds ")
    in stream_say(s) end)
  val () = stream_free(s)
  val () = text_expected_free(e)
in held end

implement expect_mode {sn}{m} (t, case_name, path, mode) = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val got = $F.file_mode(bw, pn)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ got of
  | ~$R.ok(m) =>
    if m = mode then true
    else let
      val () = mark_failed(t)
      val () = print! ("FAIL: ", case_name, ": the mode of [")
      val () = bytes_print(path)
      val () = println! ("] is ", m, " (decimal), not ", mode)
    in false end
  | ~$R.err(e) => let
      val () = mark_failed(t)
      val () = print! ("FAIL: ", case_name, ": the mode of [")
      val () = bytes_print(path)
      val () = println! ("] could not be read: ", $F.io_error_text(e))
    in false end
end

(* ============================================================
   Snapshots
   ============================================================ *)

fn entry_path (e: !entry): bytes =
  case+ e of
  | entry_file(p, _) => bytes_copy(p)
  | entry_file_too_long(p) => bytes_copy(p)
  | entry_directory(p) => bytes_copy(p)
  | entry_link(p, _) => bytes_copy(p)
  | entry_other(p) => bytes_copy(p)
  | entry_unreadable(p, _) => bytes_copy(p)
  | entry_too_deep(p) => bytes_copy(p)

fn entry_free (e: entry): void =
  case+ e of
  | ~entry_file(p, c) => let val () = bytes_free(p) in bytes_free(c) end
  | ~entry_file_too_long(p) => bytes_free(p)
  | ~entry_directory(p) => bytes_free(p)
  | ~entry_link(p, c) => let val () = bytes_free(p) in bytes_free(c) end
  | ~entry_other(p) => bytes_free(p)
  | ~entry_unreadable(p, _) => bytes_free(p)
  | ~entry_too_deep(p) => bytes_free(p)

fun entries_free {n:nat} .<n>. (xs: $L.list_vt(entry, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(x, rest) => let val () = entry_free(x) in entries_free(rest) end

implement snapshot_free (s) = let
  val+ ~snapshot_mk(xs) = s
in entries_free(xs) end

fn entry_same (a: !entry, b: !entry): bool =
  case+ a of
  | entry_file(p, c) => (case+ b of entry_file(q, d) => bytes_equal(p, q) && bytes_equal(c, d) | _ => false)
  | entry_file_too_long(p) => (case+ b of entry_file_too_long(q) => bytes_equal(p, q) | _ => false)
  | entry_directory(p) => (case+ b of entry_directory(q) => bytes_equal(p, q) | _ => false)
  | entry_link(p, c) => (case+ b of entry_link(q, d) => bytes_equal(p, q) && bytes_equal(c, d) | _ => false)
  | entry_other(p) => (case+ b of entry_other(q) => bytes_equal(p, q) | _ => false)
  | entry_unreadable(p, _) => (case+ b of entry_unreadable(q, _) => bytes_equal(p, q) | _ => false)
  | entry_too_deep(p) => (case+ b of entry_too_deep(q) => bytes_equal(p, q) | _ => false)

fn entry_say (e: !entry): void =
  case+ e of
  | entry_file(p, _) => let val () = print! ("the file [") val () = bytes_print(p) in print! ("]") end
  | entry_file_too_long(p) => let val () = print! ("the long file [") val () = bytes_print(p) in print! ("]") end
  | entry_directory(p) => let val () = print! ("the directory [") val () = bytes_print(p) in print! ("]") end
  | entry_link(p, _) => let val () = print! ("the link [") val () = bytes_print(p) in print! ("]") end
  | entry_other(p) => let val () = print! ("the path [") val () = bytes_print(p) in print! ("]") end
  | entry_unreadable(p, _) => let val () = print! ("the unreadable [") val () = bytes_print(p) in print! ("]") end
  | entry_too_deep(p) => let val () = print! ("the deep [") val () = bytes_print(p) in print! ("]") end

(* The first difference of two lists of entries, said; whether there is none *)
fun entries_same {m,n:nat} .<m>. (xs: !$L.list_vt(entry, m), ys: !$L.list_vt(entry, n)): bool =
  case+ xs of
  | $L.list_vt_nil() => (case+ ys of
    | $L.list_vt_nil() => true
    | $L.list_vt_cons(y, _) => let
        val () = print! ("  after it there is ")
        val () = entry_say(y)
        val () = println! (", which was not there before")
      in false end)
  | @$L.list_vt_cons(x, xrest) => (case+ ys of
    | $L.list_vt_nil() => let
        val () = print! ("  ")
        val () = entry_say(x)
        val () = println! (" is gone")
        prval () = fold@(xs)
      in false end
    | @$L.list_vt_cons(y, yrest) =>
      if entry_same(x, y) then let
        val same = entries_same(xrest, yrest)
        prval () = fold@(ys)
        prval () = fold@(xs)
      in same end
      else let
        val () = print! ("  before: ")
        val () = entry_say(x)
        val () = print! ("; after: ")
        val () = entry_say(y)
        val () = println! (" (or its contents changed)")
        prval () = fold@(ys)
        prval () = fold@(xs)
      in false end)

implement expect_snapshot_same {sn} (t, case_name, before, after) = let
  val+ @snapshot_mk(xs) = before
  val+ @snapshot_mk(ys) = after
  val same = entries_same(xs, ys)
  prval () = fold@(after)
  prval () = fold@(before)
in
  if same then true
  else let
    val () = mark_failed(t)
    val () = println! ("FAIL: ", case_name, ": the directory changed (the difference is above)")
  in false end
end

fun bytes_in {n:nat} .<n>. (xs: !$L.list_vt(bytes, n), x: !bytes): bool =
  case+ xs of
  | $L.list_vt_nil() => false
  | @$L.list_vt_cons(y, rest) => let
      val found = (if bytes_equal(x, y) then true else bytes_in(rest, x)): bool
      prval () = fold@(xs)
    in found end

(* x put in the list sorted by path *)
fun entry_insert {n:nat} .<n>. (xs: $L.list_vt(entry, n), x: entry): $L.list_vt(entry, n + 1) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_cons(x, $L.list_vt_nil())
  | ~$L.list_vt_cons(y, rest) => let
      val px = entry_path(x)
      val py = entry_path(y)
      val before = bytes_less(px, py)
      val () = bytes_free(px)
      val () = bytes_free(py)
    in
      if before then $L.list_vt_cons(x, $L.list_vt_cons(y, rest))
      else $L.list_vt_cons(y, entry_insert(rest, x))
    end

fun entries_sorted {m,n:nat} .<m>. (xs: $L.list_vt(entry, m), sorted: $L.list_vt(entry, n)): $L.listv(entry) =
  case+ xs of
  | ~$L.list_vt_nil() => sorted
  | ~$L.list_vt_cons(x, rest) => entries_sorted(rest, entry_insert(sorted, x))

#define DEPTH_MAX 64

(* file's ENTRY_NAME_MAX: the buffer entries_name fills *)
#define ENTRY_NAME_BYTES 1024

(* The entries under root/relative (relative empty at the top), depth levels left, put on acc *)
fun entries_under {d:nat} .<d, 1, 0>.
  (root: !bytes, relative: !bytes, skip: !$L.listv(bytes), depth: int d, acc: $L.listv(entry)): $L.listv(entry) = let
  val slash = bytes_of_string("/")
  val with_slash = bytes_join(root, slash)
  val () = bytes_free(slash)
  val full = (case+ with_slash of
    | ~$R.some(w) => let
        val j = bytes_join(w, relative)
        val () = bytes_free(w)
      in j end
    | ~$R.none() => $R.none()): $R.option(bytes)
in
  case+ full of
  | ~$R.none() => acc
  | ~$R.some(directory) => let
      val @(pa, pn) = path_array(directory)
      val () = bytes_free(directory)
      val @(fz, bw) = $A.freeze<byte>(pa)
      val listed = $F.dir_read(bw, pn)
      val () = $A.drop<byte>(fz, bw)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in
      case+ listed of
      | ~$R.err(e) => $L.list_vt_cons(entry_unreadable(bytes_copy(relative), e), acc)
      | ~$R.ok(es) => let
          val acc = names_under(root, relative, skip, depth, es, 0, acc)
          val () = $F.entries_free(es)
        in acc end
    end
end

(* The entries of the names i.. of es, each with what is under it *)
and names_under {d:nat}{n:nat}{i:nat | i <= n} .<d, 0, n - i>.
  (root: !bytes, relative: !bytes, skip: !$L.listv(bytes), depth: int d, es: !$F.entries(n), i: int i,
   acc: $L.listv(entry)): $L.listv(entry) =
  if i >= $F.entries_count(es) then acc
  else let
    val buf = $A.alloc<byte>(ENTRY_NAME_BYTES)
    val k = $F.entries_name(es, i, buf, ENTRY_NAME_BYTES)
    val c = $A.alloc<byte>(at_least_one(k))
    val () = copy_range(c, 0, buf, 0, k)
    val () = $A.free<byte>(buf)
    val name = bytes_mk(c, k)
    val dot = bytes_of_string(".")
    val dotdot = bytes_of_string("..")
    val is_dot = bytes_equal(name, dot) || bytes_equal(name, dotdot)
    val () = bytes_free(dot)
    val () = bytes_free(dotdot)
  in
    if is_dot then let
      val () = bytes_free(name)
    in names_under(root, relative, skip, depth, es, i + 1, acc) end
    else let
      val sep = (if bytes_length(relative) > 0 then bytes_of_string("/") else bytes_of_string("")): bytes
      val prefixed = bytes_join(relative, sep)
      val () = bytes_free(sep)
      val path = (case+ prefixed of
        | ~$R.some(p) => let
            val j = bytes_join(p, name)
            val () = bytes_free(p)
          in j end
        | ~$R.none() => $R.none()): $R.option(bytes)
      val () = bytes_free(name)
    in
      case+ path of
      | ~$R.none() => names_under(root, relative, skip, depth, es, i + 1, acc)
      | ~$R.some(p) =>
        if bytes_in(skip, p) then let
          val () = bytes_free(p)
        in names_under(root, relative, skip, depth, es, i + 1, acc) end
        else let
          val acc = entry_with_under(root, p, skip, depth, acc)
        in names_under(root, relative, skip, depth, es, i + 1, acc) end
    end
  end

(* The entry of relative, and, for a directory, what is under it *)
and entry_with_under {d:nat} .<d, 0, 0>.
  (root: !bytes, relative: bytes, skip: !$L.listv(bytes), depth: int d, acc: $L.listv(entry)): $L.listv(entry) = let
  val slash = bytes_of_string("/")
  val with_slash = bytes_join(root, slash)
  val () = bytes_free(slash)
  val full = (case+ with_slash of
    | ~$R.some(w) => let
        val j = bytes_join(w, relative)
        val () = bytes_free(w)
      in j end
    | ~$R.none() => $R.none()): $R.option(bytes)
in
  case+ full of
  | ~$R.none() => $L.list_vt_cons(entry_too_deep(relative), acc)
  | ~$R.some(path) => let
      val f = found_at(path)
    in
      case+ f of
      | ~found_nothing() => let val () = bytes_free(path) in $L.list_vt_cons(entry_other(relative), acc) end
      | ~found_file() => let
          val s = read_file(path)
          val () = bytes_free(path)
        in
          case+ s of
          | ~stream_bytes(b) => $L.list_vt_cons(entry_file(relative, b), acc)
          | ~stream_too_long() => $L.list_vt_cons(entry_file_too_long(relative), acc)
          | ~stream_unreadable(e) => $L.list_vt_cons(entry_unreadable(relative, e), acc)
        end
      | ~found_directory() => let
          val () = bytes_free(path)
        in
          if depth > 0 then let
            val copy = bytes_copy(relative)
            val acc = $L.list_vt_cons(entry_directory(relative), acc)
            val acc = entries_under(root, copy, skip, depth - 1, acc)
            val () = bytes_free(copy)
          in acc end
          else $L.list_vt_cons(entry_too_deep(relative), acc)
        end
      | ~found_link(target) => let val () = bytes_free(path) in $L.list_vt_cons(entry_link(relative, target), acc) end
      | ~found_other() => let val () = bytes_free(path) in $L.list_vt_cons(entry_other(relative), acc) end
      | ~found_unreadable(e) => let val () = bytes_free(path) in $L.list_vt_cons(entry_unreadable(relative, e), acc) end
    end
end

implement snapshot_take (path, skip) = let
  val top = bytes_of_string("")
  val listed = entries_under(path, top, skip, DEPTH_MAX, $L.list_vt_nil())
  val () = bytes_free(top)
in snapshot_mk(entries_sorted(listed, $L.list_vt_nil())) end

(* ============================================================
   The test's own files
   ============================================================ *)

implement write_file {m} (path, text, mode) =
  case+ open_for_writing(path, mode) of
  | ~$R.err(e) => file_step_failed(e)
  | ~$R.ok(f) => let
      val n = bytes_length(text)
      val written = (if n > 0 then let
          val @(ta, tn) = path_array(text)
          val @(fz, bw) = $A.freeze<byte>(ta)
          val w = $F.file_write(f, bw, tn)
          val () = $A.drop<byte>(fz, bw)
          val () = $A.free<byte>($A.thaw<byte>(fz))
        in
          case+ w of
          | ~$R.ok(_) => file_step_done()
          | ~$R.err(e) => file_step_failed(e)
        end
        else file_step_done()): file_step
    in
      case+ $F.file_close(f) of
      | ~$R.err(e) => let
          val () = (case+ written of ~file_step_done() => () | ~file_step_failed(_) => ())
        in file_step_failed(e) end
      | ~$R.ok(_) => (case+ written of
        | ~file_step_done() => set_mode(path, mode)
        | ~file_step_failed(e) => file_step_failed(e))
    end

implement make_directories (path) =
  case+ make_directories_raw(path) of
  | ~$R.ok(_) => file_step_done()
  | ~$R.err(e) => file_step_failed(e)

implement set_mode {m} (path, mode) = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val changed = $F.file_chmod(bw, pn, mode)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ changed of
  | ~$R.ok(_) => file_step_done()
  | ~$R.err(e) => file_step_failed(e)
end

implement make_link (path, target) = let
  val @(pa, pn) = path_array(path)
  val @(ta, tn) = path_array(target)
  val @(pfz, pbw) = $A.freeze<byte>(pa)
  val @(tfz, tbw) = $A.freeze<byte>(ta)
  val made = $F.file_symlink(tbw, tn, pbw, pn)
  val () = $A.drop<byte>(tfz, tbw)
  val () = $A.free<byte>($A.thaw<byte>(tfz))
  val () = $A.drop<byte>(pfz, pbw)
  val () = $A.free<byte>($A.thaw<byte>(pfz))
in
  case+ made of
  | ~$F.SymlinkMade() => file_step_done()
  | ~$F.SymlinkFailed(e) => file_step_failed(e)
end

implement remove_tree (path) = let
  val @(pa, pn) = path_array(path)
  val @(fz, bw) = $A.freeze<byte>(pa)
  val removed = $F.file_remove_tree(bw, pn)
  val () = $A.drop<byte>(fz, bw)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ removed of
  | ~$F.TreeRemoved(_) => file_step_done()
  | ~$F.TreeAbsent() => file_step_done()
  | ~$F.TreeRefused(_) => file_step_failed($F.InvalidInput())
  | ~$F.TreeFailed(e) => file_step_failed(e)
  | ~$F.TreeLeftMounts(_, _) => file_step_failed($F.ResourceBusy())
  | ~$F.TreeLeftSome(_, _, _, e) => file_step_failed(e)
end

implement expect_step {sn} (t, case_name, step) =
  case+ step of
  | ~file_step_done() => true
  | ~file_step_failed(e) => let
      val () = mark_failed(t)
      val () = println! ("FAIL: ", case_name, ": a step of the setup failed: ", $F.io_error_text(e))
    in false end

(* ============================================================
   The driver's own tests (bats test; keyword: test driver)
   ============================================================ *)

$UNITTEST.run(native) begin

(* A test of the driver's own, in a directory of its own under the base, started where bats test runs *)
fn scratch {sn:nat | sn <= TEXT_MAX} (name: string sn): test = let
  val start = (case+ directory_line() of
    | ~$R.some(d) => d
    | ~$R.none() => bytes_of_string("/")): bytes
  val arguments = bytes_of_string(name)
in
  case+ test_open(bytes_of_string(name), arguments, start) of
  | ~$R.ok(t) => t
  | ~$R.err(f) => let
      val () = start_failure_say(f)
      val () = exit_void(1)
    in test_mk(bytes_of_string(""), bytes_of_string(""), bytes_of_string(""), bytes_of_string(""), 0, true, true) end
end

(* A scratch test ended whatever its verdict: its directory removed *)
fn scratch_end (t: test): void = let
  val+ ~test_mk(name, arguments, directory, start, _, _, _) = t
  val () = (case+ remove_tree(directory) of ~file_step_done() => () | ~file_step_failed(_) => ())
  val () = bytes_free(name)
  val () = bytes_free(arguments)
  val () = bytes_free(directory)
in bytes_free(start) end

fn has_failed (t: !test): bool = case+ test_verdict(t) of verdict_failed() => true | verdict_passed() => false

(* sh -c script, in the environment e *)
fn shell {sn:nat | sn <= TEXT_MAX} (t: !test, script: string sn, e: environment): command =
  command_argument_string(command_argument_string(command_new(t, bytes_of_string("sh"), e), "-c"), script)

(* The environment with the driver's PATH, so sh finds its tools *)
fn with_path (t: !test): environment = environment_pass(t, environment_empty(), "PATH")

fn has_string {sn:nat | sn <= TEXT_MAX} (b: !bytes, s: string sn): bool = let
  val x = bytes_of_string(s)
  val yes = bytes_has(b, x)
  val () = bytes_free(x)
in yes end

fn equals_string {sn:nat | sn <= TEXT_MAX} (b: !bytes, s: string sn): bool = let
  val x = bytes_of_string(s)
  val yes = bytes_equal(b, x)
  val () = bytes_free(x)
in yes end

fn stdout_is {sn:nat | sn <= TEXT_MAX} (t: !test, r: !run_result, s: string sn): bool =
  expect_stream(t, "stdout", r, stream_stdout(), text_equal(bytes_of_string(s)))

fn test_bytes_equal_and_has (): bool = let
  val a = bytes_of_string("abcdef")
  val b = bytes_of_string("cde")
  val ok = bytes_has(a, b) && ~bytes_has(b, a) && ~bytes_equal(a, b) && equals_string(a, "abcdef")
    && has_string(a, "") && ~has_string(a, "efg") && has_string(a, "f") && has_string(a, "a")
  val () = bytes_free(a)
  val () = bytes_free(b)
in ok end

fn test_bytes_join_and_slice (): bool = let
  val a = bytes_of_string("one")
  val b = bytes_of_string(" two")
  val ok = (case+ bytes_join(a, b) of
    | ~$R.some(j) => let
        val s = bytes_slice(j, 1, 5)
        val past = bytes_slice(j, 5, 100)
        val yes = equals_string(j, "one two") && equals_string(s, "ne t") && equals_string(past, "wo")
        val () = bytes_free(s)
        val () = bytes_free(past)
        val () = bytes_free(j)
      in yes end
    | ~$R.none() => false): bool
  val () = bytes_free(a)
  val () = bytes_free(b)
in ok end

fn test_bytes_join_too_long (): bool = let
  val half = bytes_of_string("x")
  val big = bytes_slice(half, 0, 1)
  val c = $A.alloc<byte>(TEXT_MAX_BYTES)
  val full = bytes_mk(c, TEXT_MAX_BYTES)
  val ok = (case+ bytes_join(full, big) of
    | ~$R.none() => true
    | ~$R.some(j) => let val () = bytes_free(j) in false end): bool
  val () = bytes_free(half)
  val () = bytes_free(big)
  val () = bytes_free(full)
in ok end

fn test_words_of_arguments (): bool = let
  val c = $A.alloc<byte>(7)
  val () = $A.set<byte>(c, 0, int2byte0(97))
  val () = $A.set<byte>(c, 2, int2byte0(98))
  val () = $A.set<byte>(c, 3, int2byte0(98))
  val () = $A.set<byte>(c, 5, int2byte0(99))
  val () = $A.set<byte>(c, 6, int2byte0(0))
  val line = bytes_mk(c, 6)
  val w0 = word_of(line, 0)
  val w1 = word_of(line, 1)
  val w2 = word_of(line, 2)
  val w3 = word_of(line, 3)
  val ok = equals_string(w0, "a") && equals_string(w1, "bb") && equals_string(w2, "c") && equals_string(w3, "")
  val () = bytes_free(w0)
  val () = bytes_free(w1)
  val () = bytes_free(w2)
  val () = bytes_free(w3)
  val () = bytes_free(line)
in ok end

fn test_first_line (): bool = let
  val a = bytes_of_string("abc\ndef\n")
  val b = bytes_of_string("no newline")
  val la = first_line(a)
  val lb = first_line(b)
  val ok = equals_string(la, "abc") && equals_string(lb, "no newline")
  val () = bytes_free(la)
  val () = bytes_free(lb)
  val () = bytes_free(a)
  val () = bytes_free(b)
in ok end

fn test_variable_fallback (): bool = let
  val unset = variable_or("BATS_DRIVER_NO_SUCH_VARIABLE", bytes_of_string("fallback"))
  val ok = equals_string(unset, "fallback")
  val () = bytes_free(unset)
  val path = variable_or("PATH", bytes_of_string(""))
  val ok2 = bytes_length(path) > 0
  val () = bytes_free(path)
in ok && ok2 end

fn test_directory_made_under_base (): bool = let
  val t = scratch("driver")
  val d = test_directory(t)
  val base = base_directory()
  val ok = has_string(d, "/bats-tmp.") && byte_at(d, 0) = 47 && starts_with(d, base)
    && expect_path(t, "made", d, path_empty_directory())
  val () = bytes_free(base)
  val () = bytes_free(d)
  val () = scratch_end(t)
in ok end

fn test_end_passed_removes (): bool = let
  val t = scratch("driver")
  val d = test_directory(t)
  val status = test_end(t)
  val t2 = scratch("driver")
  val ok = status = 0 && expect_path(t2, "removed", d, path_absent())
  val () = scratch_end(t2)
  val () = bytes_free(d)
in ok end

fn test_end_failed_keeps (): bool = let
  val t = scratch("driver")
  val d = test_directory(t)
  val () = test_fail(t, "on purpose", "the driver's test of a kept directory")
  val status = test_end(t)
  val t2 = scratch("driver")
  val ok = status = 1 && expect_path(t2, "kept", d, path_directory())
  val () = (case+ remove_tree(d) of ~file_step_done() => () | ~file_step_failed(_) => ())
  val () = scratch_end(t2)
  val () = bytes_free(d)
in ok end

fn test_verdict_and_case_ok (): bool = let
  val t = scratch("driver")
  val before = ~has_failed(t)
  val () = case_ok(t, "nothing failed yet")
  val () = test_fail(t, "on purpose", "the driver's test of the verdict")
  val after = has_failed(t)
  val () = scratch_end(t)
in before && after end

fn test_exit_status (): bool = let
  val t = scratch("driver")
  val r = run(t, shell(t, "exit 3", with_path(t)))
  val ok = expect_ending(t, "exit", r, ending_exit_is(3)) && expect_ending(t, "not zero", r, ending_exit_not_zero())
  val () = run_result_free(r)
  val ok = ok && ~has_failed(t)
  val () = scratch_end(t)
in ok end

fn test_exit_mismatch_fails (): bool = let
  val t = scratch("driver")
  val r = run(t, shell(t, "exit 0", with_path(t)))
  val wrong = expect_ending(t, "on purpose", r, ending_exit_is(3))
  val () = run_result_free(r)
  val ok = ~wrong && has_failed(t)
  val () = scratch_end(t)
in ok end

fn test_streams_apart (): bool = let
  val t = scratch("driver")
  val r = run(t, shell(t, "printf out; printf err >&2", with_path(t)))
  val ok = stdout_is(t, r, "out")
    && expect_stream(t, "stderr", r, stream_stderr(), text_equal(bytes_of_string("err")))
  val () = run_result_free(r)
  val () = scratch_end(t)
in ok end

fn test_stream_mismatch_fails (): bool = let
  val t = scratch("driver")
  val r = run(t, shell(t, "printf out", with_path(t)))
  val a = expect_stream(t, "on purpose", r, stream_stdout(), text_equal(bytes_of_string("other")))
  val b = expect_stream(t, "on purpose", r, stream_stdout(), text_empty())
  val c = expect_stream(t, "on purpose", r, stream_stdout(), text_lacks(bytes_of_string("ou")))
  val d = expect_stream(t, "on purpose", r, stream_stderr(), text_not_empty())
  val e = expect_stream(t, "on purpose", r, stream_stdout(), text_has(bytes_of_string("x")))
  val () = run_result_free(r)
  val ok = ~a && ~b && ~c && ~d && ~e && has_failed(t)
  val () = scratch_end(t)
in ok end

fn test_both_streams_full (): bool = let
  val t = scratch("driver")
  val r = run(t, shell(t, "head -c 300000 /dev/zero >&2; head -c 300000 /dev/zero | tr '\\0' a", with_path(t)))
  val line = stream_line(r, stream_stdout())
  val ok = expect_ending(t, "exit", r, ending_exit_is(0)) && bytes_length(line) = 300000
  val () = bytes_free(line)
  val () = run_result_free(r)
  val () = scratch_end(t)
in ok end

fn test_stream_too_long (): bool = let
  val t = scratch("driver")
  val r = run(t, shell(t, "head -c 600000 /dev/zero", with_path(t)))
  val+ @run_result_mk(out, _, _, _) = r
  val ok = (case+ out of stream_too_long() => true | _ => false): bool
  prval () = fold@(r)
  val () = run_result_free(r)
  val () = scratch_end(t)
in ok end

fn test_not_started (): bool = let
  val t = scratch("driver")
  val r = run(t, command_new(t, bytes_of_string("/no/such/program"), environment_empty()))
  val+ @run_result_mk(_, _, e, _) = r
  val ok = (case+ e of ending_not_started(errno) => errno = 2 | _ => false): bool
  prval () = fold@(r)
  val () = run_result_free(r)
  val () = scratch_end(t)
in ok end

fn test_directory_of_run (): bool = let
  val t = scratch("driver")
  val inner = test_path(t, "inner")
  val made = make_directories(inner)
  val ok0 = expect_step(t, "made", made)
  val r = run(t, command_directory(shell(t, "pwd -P", with_path(t)), bytes_copy(inner)))
  val line = stream_line(r, stream_stdout())
  val ok = ok0 && has_string(line, "/inner")
  val () = bytes_free(line)
  val () = run_result_free(r)
  val r2 = run(t, shell(t, "pwd -P", with_path(t)))
  val line2 = stream_line(r2, stream_stdout())
  val ok2 = has_string(line2, "/bats-tmp.") && ~has_string(line2, "/inner")
  val () = bytes_free(line2)
  val () = run_result_free(r2)
  val start = test_start_directory(t)
  val here = (case+ directory_line() of ~$R.some(d) => d | ~$R.none() => bytes_of_string("")): bytes
  val ok3 = bytes_equal(start, here)
  val () = bytes_free(start)
  val () = bytes_free(here)
  val () = bytes_free(inner)
  val () = scratch_end(t)
in ok && ok2 && ok3 end

fn test_directory_refused (): bool = let
  val t = scratch("driver")
  val missing = test_path(t, "missing")
  val r = run(t, command_directory(shell(t, "exit 0", with_path(t)), missing))
  val+ @run_result_mk(_, _, e, _) = r
  val ok = (case+ e of ending_directory_refused(_) => true | _ => false): bool
  prval () = fold@(r)
  val () = run_result_free(r)
  val () = scratch_end(t)
in ok end

fn test_environment_exact (): bool = let
  val t = scratch("driver")
  val one = bytes_of_string("1")
  val two = bytes_of_string("2")
  val three = bytes_of_string("3")
  val e = environment_set(t, environment_empty(), "DRIVER_A", one)
  val e = environment_set(t, e, "DRIVER_A", two)
  val e = environment_set(t, e, "DRIVER_B", three)
  val r = run(t, command_new(t, bytes_of_string("/usr/bin/env"), e))
  val ok = stdout_is(t, r, "DRIVER_B=3\nDRIVER_A=2\n")
  val () = run_result_free(r)
  val () = bytes_free(one)
  val () = bytes_free(two)
  val () = bytes_free(three)
  val () = scratch_end(t)
in ok end

fn test_environment_remove_and_pass (): bool = let
  val t = scratch("driver")
  val one = bytes_of_string("1")
  val e = environment_set(t, with_path(t), "DRIVER_A", one)
  val e = environment_remove(e, "DRIVER_A")
  val kept = environment_copy(e)
  val r = run(t, command_new(t, bytes_of_string("/usr/bin/env"), e))
  val ok = expect_stream(t, "path", r, stream_stdout(), text_has(bytes_of_string("PATH=")))
    && expect_stream(t, "removed", r, stream_stdout(), text_lacks(bytes_of_string("DRIVER_A=")))
    && expect_stream(t, "not passed", r, stream_stdout(), text_lacks(bytes_of_string("HOME=")))
  val () = run_result_free(r)
  val () = environment_free(kept)
  val () = bytes_free(one)
  val () = scratch_end(t)
in ok end

fn test_background_signal (): bool = let
  val t = scratch("driver")
  val ok = (case+ start_background(t, shell(t, "exec tail -f /dev/null", with_path(t))) of
    | ~started_running(r) => let
        val pid = running_pid(r)
        val sent = (case+ running_signal(r, $P.signal_kill()) of
          | ~$P.signal_sent() => true
          | ~$P.signal_no_process() => false
          | ~$P.signal_not_permitted() => false
          | ~$P.signal_unexpected(_) => false): bool
        val result = running_wait(r)
        val ended = expect_ending(t, "killed", result, ending_signal_is(9))
        val () = run_result_free(result)
      in pid > 0 && sent && ended end
    | ~started_ended(result) => let val () = run_result_free(result) in false end): bool
  val () = scratch_end(t)
in ok end

fn test_paths (): bool = let
  val t = scratch("driver")
  val file = test_path(t, "f")
  val text = bytes_of_string("contents")
  val dir = test_path(t, "d")
  val link = test_path(t, "l")
  val target = bytes_of_string("f")
  val nothing = test_path(t, "none")
  val dangling = test_path(t, "dangling")
  val nowhere = bytes_of_string("nowhere")
  val made = expect_step(t, "file", write_file(file, text, 420))
    && expect_step(t, "dir", make_directories(dir))
    && expect_step(t, "link", make_link(link, target))
    && expect_step(t, "dangling", make_link(dangling, nowhere))
  val ok = made
    && expect_path(t, "file", file, path_file())
    && expect_path(t, "dir", dir, path_directory())
    && expect_path(t, "empty", dir, path_empty_directory())
    && expect_path(t, "link", link, path_link_to(bytes_of_string("f")))
    && expect_path(t, "none", nothing, path_absent())
    && expect_path(t, "dangling", dangling, path_link_to(bytes_of_string("nowhere")))
    && expect_file(t, "contents", file, text_equal(bytes_of_string("contents")))
    && expect_mode(t, "mode", file, 420)
  val wrong = expect_path(t, "on purpose", dangling, path_absent())
    || expect_path(t, "on purpose", file, path_directory())
    || expect_path(t, "on purpose", nothing, path_file())
    || expect_mode(t, "on purpose", file, 448)
    || expect_file(t, "on purpose", file, text_empty())
  val () = bytes_free(file)
  val () = bytes_free(text)
  val () = bytes_free(dir)
  val () = bytes_free(link)
  val () = bytes_free(target)
  val () = bytes_free(nothing)
  val () = bytes_free(dangling)
  val () = bytes_free(nowhere)
  val () = scratch_end(t)
in ok && ~wrong end

fn test_modes_kept (): bool = let
  val t = scratch("driver")
  val dir = test_path(t, "m")
  val ok = expect_step(t, "dir", make_directories(dir)) && expect_step(t, "mode", set_mode(dir, 1517))
    && expect_mode(t, "setgid", dir, 1517)
  val () = bytes_free(dir)
  val () = scratch_end(t)
in ok end

fn test_remove_tree (): bool = let
  val t = scratch("driver")
  val dir = test_path(t, "tree/a/b")
  val top = test_path(t, "tree")
  val file = test_path(t, "tree/a/b/f")
  val text = bytes_of_string("x")
  val ok = expect_step(t, "dirs", make_directories(dir)) && expect_step(t, "file", write_file(file, text, 420))
    && expect_step(t, "remove", remove_tree(top)) && expect_path(t, "gone", top, path_absent())
    && expect_step(t, "absent", remove_tree(top))
  val () = bytes_free(dir)
  val () = bytes_free(top)
  val () = bytes_free(file)
  val () = bytes_free(text)
  val () = scratch_end(t)
in ok end

fn test_snapshot (): bool = let
  val t = scratch("driver")
  val root = test_path(t, "s")
  val inner = test_path(t, "s/a/.git/objects")
  val file = test_path(t, "s/a/f")
  val skipped = test_path(t, "s/a/.git/objects/o")
  val text = bytes_of_string("one")
  val other = bytes_of_string("two")
  val skip = $L.list_vt_cons(bytes_of_string("a/.git/objects"), $L.list_vt_nil())
  val made = expect_step(t, "dirs", make_directories(inner)) && expect_step(t, "file", write_file(file, text, 420))
  val before = snapshot_take(root, skip)
  val again = snapshot_take(root, skip)
  val same = expect_snapshot_same(t, "same", before, again)
  val () = snapshot_free(again)
  val skipped_written = expect_step(t, "skipped", write_file(skipped, other, 420))
  val after_skipped = snapshot_take(root, skip)
  val same_skipped = expect_snapshot_same(t, "skipped", before, after_skipped)
  val () = snapshot_free(after_skipped)
  val changed_written = expect_step(t, "changed", write_file(file, other, 420))
  val after = snapshot_take(root, skip)
  val differs = ~expect_snapshot_same(t, "on purpose", before, after)
  val () = snapshot_free(after)
  val () = snapshot_free(before)
  val () = bytes_list_free(skip)
  val () = bytes_free(root)
  val () = bytes_free(inner)
  val () = bytes_free(file)
  val () = bytes_free(skipped)
  val () = bytes_free(text)
  val () = bytes_free(other)
  val () = scratch_end(t)
in made && same && skipped_written && same_skipped && changed_written && differs end

fn test_snapshot_new_and_gone (): bool = let
  val t = scratch("driver")
  val root = test_path(t, "s")
  val file = test_path(t, "s/f")
  val text = bytes_of_string("one")
  val skip = $L.list_vt_nil()
  val made = expect_step(t, "dirs", make_directories(root))
  val empty = snapshot_take(root, skip)
  val written = expect_step(t, "file", write_file(file, text, 420))
  val full = snapshot_take(root, skip)
  val added = ~expect_snapshot_same(t, "on purpose", empty, full)
  val removed = ~expect_snapshot_same(t, "on purpose", full, empty)
  val () = snapshot_free(empty)
  val () = snapshot_free(full)
  val () = bytes_list_free(skip)
  val () = bytes_free(root)
  val () = bytes_free(file)
  val () = bytes_free(text)
  val () = scratch_end(t)
in made && written && added && removed end

end
