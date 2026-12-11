(* driver -- the test driver of the tests of bats written in bats (bats#284, keyword: test driver). A test is a
   bin package under tests/ that depends on this one by path ({ path = "../driver" }), is built by the seed and is
   run with the bats under test as its first argument, as tests/toml-fields is. It replaces what a check.sh does
   with the shell: a temporary directory kept on failure (tests/keep-on-fail.sh), a run of the bats under test (or
   of a tool used as it is) with an environment and a working directory, its stdout, stderr and how it ended, and the
   comparisons of those and of the files it left. Design check: the declarations alone; the bodies follow. *)
#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use list as L
#use process as P
#use result as R

(* ============================================================
   The test: its arguments, its directory, its verdict
   ============================================================ *)

(* A running test: its name, its arguments, its temporary directory (absolute) and whether a case failed. Made
   by test_start, consumed by test_end, so a test that started always ends with its directory removed or kept *)
#pub absvtype test

(* Why a test could not start, each its own constructor: the arguments did not fit the line the driver reads
   (65536 bytes); the first argument (the bats under test) is not an absolute path; the base directory for the
   temporary one (BATS_KEPT_DIR, else TMPDIR, else /tmp) could not be made, with the errno; the temporary
   directory could not be made in it, with the errno *)
#pub datavtype start_failure =
  | start_arguments_too_long of ()
  | start_bats_not_absolute of ()
  | start_base_not_made of (int)
  | start_directory_not_made of (int)

(* Starts the test called name: reads the arguments and makes the temporary directory bats-tmp.XXXXXX in the
   base (the name carries no word of the test's, as keep-on-fail.sh's does not) *)
#pub fn test_start {sn:nat | sn < $B.BUILDER_CAP} (name: string sn): $R.result(test, start_failure)

(* The message of a start that failed, with its next step *)
#pub fn start_failure_message (f: start_failure): $B.builder_v

(* Argument n of the test (0 is the test's own program, 1 the bats under test); empty when there is none *)
#pub fn test_argument (t: !test, n: int): $B.builder_v

(* The path of relative inside the test's temporary directory: <directory>/<relative> *)
#pub fn test_path {sn:nat | sn < $B.BUILDER_CAP} (t: !test, relative: string sn): $B.builder_v

(* How the test ended: every case passed, or one failed *)
#pub datatype verdict =
  | verdict_passed of ()
  | verdict_failed of ()

(* Ends the test. Passed: the directory is removed and "all passed" printed. Failed: the directory is kept and
   stderr ends with "kept: <directory> (<name>)". The exit status for main0 to return: 0 passed, 1 failed *)
#pub fn test_end (t: test): [s:nat | s <= 1] int s

(* The verdict so far, for a test that stops at its first failure as check.sh's set -e did *)
#pub fn test_verdict (t: !test): verdict

(* "ok   <case>" on stdout, as check.sh's ok, when no case failed since the last ok; nothing otherwise *)
#pub fn case_ok {sn:nat | sn < $B.BUILDER_CAP} (t: !test, case_name: string sn): void

(* ============================================================
   A command: the program, its arguments, its environment, its directory
   ============================================================ *)

(* The environment a command runs with: exactly the NAME=VALUE entries put in it, nothing of the driver's own
   unless passed, so no variable of the runner (BATS_SLOTS, BATS_COMMIT) reaches the bats under test by
   accident (check.sh's unset lines) *)
#pub absvtype environment

#pub fn environment_empty (): environment

(* NAME=VALUE added, or replacing an entry of that name *)
#pub fn environment_set {nn:nat | nn < $B.BUILDER_CAP}
  (e: environment, name: string nn, value: $B.builder_v): environment

(* The driver's own value of name, if it has one (PATH, HOME); nothing when it has none *)
#pub fn environment_pass {nn:nat | nn < $B.BUILDER_CAP} (e: environment, name: string nn): environment

(* The NAME=VALUE entries without name; the others unchanged *)
#pub fn environment_remove {nn:nat | nn < $B.BUILDER_CAP} (e: environment, name: string nn): environment

(* A copy, for two commands that share an environment *)
#pub fn environment_copy (e: !environment): environment

(* A command: a program (a path, or a name without '/' looked up on the PATH of its environment), its arguments,
   its environment and its working directory (the test's directory unless set). stdin is /dev/null *)
#pub absvtype command

#pub fn command_new (program: $B.builder_v, e: environment): command

#pub fn command_argument (c: command, argument: $B.builder_v): command

#pub fn command_argument_string {sn:nat | sn < $B.BUILDER_CAP} (c: command, argument: string sn): command

(* The working directory, absolute or taken from the test's directory *)
#pub fn command_directory (c: command, directory: $B.builder_v): command

(* ============================================================
   A run: what it wrote and how it ended
   ============================================================ *)

(* The most bytes of a stream the driver reads into one value (the array package's bound on one allocation) *)
#pub stadef STREAM_MAX = 1048576

(* What a run wrote to one of its streams, each kind its own constructor: the bytes, all of them; more than
   STREAM_MAX bytes (none kept); the file the driver sent the stream to could not be read, with the errno *)
#pub datavtype stream =
  | {l:agz}{n:nat | n <= STREAM_MAX} stream_bytes of ($A.arr(byte, l, STREAM_MAX), int n)
  | stream_too_long of ()
  | stream_unreadable of (int)

(* How a run ended, each its own constructor: an exit with its status; a signal with its number; the program
   could not be started (spawn's errno: ENOENT for one found nowhere); the working directory could not be entered
   (chdir's errno); the wait failed (its errno); the wait answered a status that is neither an exit nor a signal *)
#pub datavtype ending =
  | ending_exited of (int)
  | ending_signaled of (int)
  | ending_not_started of (int)
  | ending_directory_refused of (int)
  | ending_wait_failed of (int)
  | ending_wait_unexpected of (int)

(* A run that ended: stdout, stderr, how it ended, and the command line as it is said in a failure *)
#pub datavtype run_result =
  | run_result_mk of (stream, stream, ending, $B.builder_v)

(* Runs the command and waits for it. Its stdout and stderr go to files of the test's directory, so a child
   that fills one stream while the other is unread never blocks, and are read when it has ended *)
#pub fn run (t: !test, c: command): run_result

#pub fn run_result_free (r: run_result): void

(* A run in the background: started, signalled, waited for *)
#pub absvtype running

(* A start in the background, each its own constructor: it runs; it ended before it could run (not started, or
   its directory refused) *)
#pub datavtype started =
  | started_running of (running)
  | started_ended of (run_result)

#pub fn start (t: !test, c: command): started

(* The signal sent to the background run (its pid, which the run keeps until it is waited for) *)
#pub fn running_signal (r: !running, s: $P.signal_name): $P.signal_outcome

(* The pid of the background run, for a test that signals the processes it started *)
#pub fn running_pid (r: !running): [p:pos] int p

(* Waits for the background run and reads its streams *)
#pub fn running_wait (t: !test, r: running): run_result

(* ============================================================
   The comparisons: each says the case, what was expected and what came
   ============================================================ *)

#pub datatype stream_name =
  | stream_stdout of ()
  | stream_stderr of ()

(* What a text (a stream, or a file's contents) is expected to be *)
#pub datavtype text_expected =
  | text_equal of ($B.builder_v)
  | text_has of ($B.builder_v)
  | text_lacks of ($B.builder_v)
  | text_empty of ()
  | text_not_empty of ()

(* What a run is expected to have ended with: an exit of that status; an exit of any status but 0; a signal of
   that name *)
#pub datavtype ending_expected =
  | ending_exit_is of (int)
  | ending_exit_not_zero of ()
  | ending_signal_is of ($P.signal_name)

(* What is expected at a path: nothing (not even a dangling link); a file; a directory; an empty directory; a
   symbolic link with that target, not followed *)
#pub datavtype path_expected =
  | path_absent of ()
  | path_file of ()
  | path_directory of ()
  | path_empty_directory of ()
  | path_link_to of ($B.builder_v)

(* Each compares, and when the comparison fails marks the test failed and prints on stdout
   "FAIL: <case>: <what>: expected <expected>, came <what came>" and, for a stream, the run's command line and
   both streams. The answer is whether it held, for a test that stops at its first failure *)
#pub fn expect_stream {sn:nat | sn < $B.BUILDER_CAP}
  (t: !test, case_name: string sn, r: !run_result, which: stream_name, e: text_expected): bool

#pub fn expect_ending {sn:nat | sn < $B.BUILDER_CAP}
  (t: !test, case_name: string sn, r: !run_result, e: ending_expected): bool

#pub fn expect_path {sn:nat | sn < $B.BUILDER_CAP}
  (t: !test, case_name: string sn, path: !$B.builder_v, e: path_expected): bool

(* The contents of the file at path (at most STREAM_MAX bytes) *)
#pub fn expect_file {sn:nat | sn < $B.BUILDER_CAP}
  (t: !test, case_name: string sn, path: !$B.builder_v, e: text_expected): bool

(* The permission bits of path, setgid and sticky included (stat's %a: 2755 is 1517) *)
#pub fn expect_mode {sn:nat | sn < $B.BUILDER_CAP}{m:nat | m <= 4095}
  (t: !test, case_name: string sn, path: !$B.builder_v, mode: int m): bool

(* The listing of a directory, recursively, each path and the sha256 of each file's contents, sorted; compared
   before and after a run, as check.sh's snapshot did ("nothing that this run did not make is changed"). Names
   under skip (git's .git/objects, FETCH_HEAD) are left out *)
#pub absvtype snapshot

#pub fn snapshot_take {k:nat} (path: !$B.builder_v, skip: $L.list_vt($B.builder_v, k)): snapshot

#pub fn expect_snapshot_same {sn:nat | sn < $B.BUILDER_CAP}
  (t: !test, case_name: string sn, before: snapshot, after: snapshot): bool

(* ============================================================
   The test's own files
   ============================================================ *)

(* What making a file or directory, or reading one, answered, each its own constructor *)
#pub datavtype file_step =
  | file_step_done of ()
  | file_step_failed of (int)

(* text written to the file at path, created or replaced *)
#pub fn write_file (path: !$B.builder_v, text: $B.builder_v): file_step

(* The directory at path and its parents *)
#pub fn make_directories (path: !$B.builder_v): file_step

(* The permission bits of path set to mode *)
#pub fn set_mode {m:nat | m <= 4095} (path: !$B.builder_v, mode: int m): file_step

(* A symbolic link at path to target *)
#pub fn make_link (path: !$B.builder_v, target: !$B.builder_v): file_step

(* The file at path, or the directory and everything in it, removed; a path that is not there is done *)
#pub fn remove_tree (path: !$B.builder_v): file_step

(* A setup step that failed marks the test failed and says the case and the errno; the answer is whether it was
   done *)
#pub fn expect_step {sn:nat | sn < $B.BUILDER_CAP}
  (t: !test, case_name: string sn, step: file_step): bool

(* The first line of the stream, without its newline: a sha that git rev-parse printed *)
#pub fn stream_line (r: !run_result, which: stream_name): $B.builder_v
