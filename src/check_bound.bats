(* check_bound -- a mutant's check run within a time bound and an output bound, each way it can end its own
   constructor (bats#818, from quire#1361; keyword: check bound) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F
#use list as L
#use process as P
#use result as R

staload "helpers.sats"

(* How a bounded check ended (keyword: check bound). A stopped check says nothing of its mutants, so neither
   bound is a status. CheckEnded: it ended within both, with that status (128 + n for signal n).
   CheckPastTime, CheckPastOutput: past that bound (its seconds, its bytes), signalled signal_kill and reaped.
   CheckNotStarted: nothing ran. CheckLost: the clock's wait, the log's size or the wait for it failed, so
   nothing is known of it. *)
#pub datavtype check_outcome =
  | CheckEnded of (int)
  | CheckPastTime of (int)
  | CheckPastOutput of (int)
  | CheckNotStarted of ()
  | CheckLost of ()

(* What a wait for the check said (keyword: check bound) *)
fn ended_of (o: $P.child_outcome): check_outcome =
  case+ o of
  | ~$P.child_exited(n) => CheckEnded(n)
  | ~$P.child_signaled(n) => CheckEnded(128 + n)
  | ~$P.child_wait_failed(_) => CheckLost()
  | ~$P.child_wait_unexpected(_) => CheckLost()

(* The file name opened (keyword: check bound) *)
fn log_open {sn:nat} (name: string sn, access: $F.access, opening: $F.opening): $R.result($F.fd, $F.io_error) = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, name)
  val () = put_char_v(b, 0)
  val @(a, n) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(a)
  val r = file_open_m(bv, n, access, opening, 420)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* The log emptied, then opened to append (keyword: check bound) *)
fn log_fresh {sn:nat} (name: string sn): $R.result($F.fd, $F.io_error) =
  case+ log_open(name, $F.WriteOnly(), $F.CreateOrTruncate()) of
  | ~$R.err(e) => $R.err(e)
  | ~$R.ok(fd) => let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in log_open(name, $F.WriteOnly(), $F.AppendExisting()) end

(* The words of a command that is not run (keyword: check bound) *)
fun args_free {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(x, rest) => let
      val @(a, _) = x
      val () = $A.free<byte>(a)
    in args_free(rest) end

(* The log could not be opened: said, and nothing ran (keyword: check bound) *)
fn log_unopened {sn:nat} (name: string sn): check_outcome = let
  val () = prerr! ("error: bats mutate: the log ", name, " could not be opened\n")
in CheckNotStarted() end

(* Runs the program at path with argv, its output in the file log; neither bound is held yet
   (keyword: check bound). mutate holds no machine slot, so there is no
   BATS_SLOT_HELD entry to add. *)
#pub fn check_bounded
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}{sn:nat}{s:nat | s <= 86400}{b:nat}
  (nul: $P.NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs), argv: $L.listv($P.arg_entry),
   log: string sn, seconds: int s, output_bytes: int b): check_outcome

implement check_bounded (nul | path, argv, log, seconds, output_bytes) =
  case+ log_fresh(log) of
  | ~$R.err(_) => let val () = args_free(argv) in log_unopened(log) end
  | ~$R.ok(out_fd) =>
    (case+ log_open(log, $F.WriteOnly(), $F.AppendExisting()) of
    | ~$R.err(_) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
        val () = args_free(argv)
      in log_unopened(log) end
    | ~$R.ok(err_fd) =>
      let
        val spawned = $P.spawn_inherit_env_unreaped(nul | path, argv, $P.dev_null(), $P.inherit_fd(out_fd), $P.inherit_fd(err_fd))
      in
        case+ spawned of
        | ~$R.err(_) => CheckNotStarted()
        | ~$R.ok(sp) => let
            val+ ~$P.spawned_mk(child, sin_p, sout_p, serr_p) = sp
            val () = $P.pipe_end_close(sin_p)
            val () = $P.pipe_end_close(sout_p)
            val () = $P.pipe_end_close(serr_p)
          in ended_of($P.unreaped_wait(child)) end
      end)

(* ---- The fixture of bats test (keyword: check bound) ---- *)

(* How `sh -c script` ends under the bounds, its output in build/.check-bound.log (keyword: check bound) *)
#pub fn check_bound_fixture {n:nat}{s:nat | s <= 86400}{b:nat}
  (script: string n, seconds: int s, output_bytes: int b): check_outcome

implement check_bound_fixture (script, seconds, output_bytes) = let
  fn word {sn:nat} (s: string sn): $P.arg_entry = let
    var b : $B.builder_v = $B.create()
    val () = bput_v(b, s)
  in mk_arg(b) end
  val argv = $L.list_vt_cons(word("sh"), $L.list_vt_cons(word("-c"), $L.list_vt_cons(word(script), $L.list_vt_nil())))
  val (nul | pa) = $P.path_of_string_proved("/bin/sh")
  val @(fz, bv) = $A.barr_freeze(pa)
  val r = check_bounded(nul | bv, argv, "build/.check-bound.log", seconds, output_bytes)
  val () = $A.cborrow_drop(fz, bv)
  val () = $A.barr_free($A.barr_thaw(fz))
in r end

(* The status of `sh -c script` within 60 seconds and 10 bytes, ~1 when it did not end so (keyword: check bound) *)
#pub fn check_bound_status {n:nat} (script: string n): int

implement check_bound_status (script) =
  case+ check_bound_fixture(script, 60, 10) of
  | ~CheckEnded(code) => code
  | ~CheckPastTime(_) => ~1
  | ~CheckPastOutput(_) => ~1
  | ~CheckNotStarted() => ~1
  | ~CheckLost() => ~1
