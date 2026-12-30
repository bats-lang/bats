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

(* An outcome not used (keyword: check bound) *)
fn outcome_free (o: check_outcome): void =
  case+ o of
  | ~CheckEnded(_) => ()
  | ~CheckPastTime(_) => ()
  | ~CheckPastOutput(_) => ()
  | ~CheckNotStarted() => ()
  | ~CheckLost() => ()

(* What a wait for the check said (keyword: check bound) *)
fn ended_of (o: $P.child_outcome): check_outcome =
  case+ o of
  | ~$P.child_exited(n) => CheckEnded(n)
  | ~$P.child_signaled(n) => CheckEnded(128 + n)
  | ~$P.child_wait_failed(_) => CheckLost()
  | ~$P.child_wait_unexpected(_) => CheckLost()

(* What a look at a bound says: past it, within it, or it could not be read (keyword: check bound) *)
datatype look = LookPast | LookWithin | LookFailed

(* The bytes of the log against the output bound (keyword: check bound) *)
fn log_look (watch: !$F.fd, output_bytes: int): look =
  case+ $F.fd_size(watch) of
  | ~$R.ok(size) => if size > output_bytes then LookPast() else LookWithin()
  | ~$R.err(e) => (case+ e of
    | $F.FileTooLarge() => LookPast()
    | _ => LookFailed())

(* The check signalled signal_kill and reaped; what it had started is left to the setup action's cap on a
   patsopt run and to the end of the job (keyword: check bound) *)
fn stopped (child: $P.unreaped_child, why: check_outcome): check_outcome = let
  val () = (case+ $P.child_signal(child, $P.signal_kill()) of
    | ~$P.signal_sent() => ()
    | ~$P.signal_no_process() => ()
    | ~$P.signal_not_permitted() => ()
    | ~$P.signal_unexpected(_) => ())
  val () = (case+ $P.unreaped_wait(child) of
    | ~$P.child_exited(_) => ()
    | ~$P.child_signaled(_) => ()
    | ~$P.child_wait_failed(_) => ()
    | ~$P.child_wait_unexpected(_) => ())
in why end

(* A look every tenth of a second until the check ends or is past a bound; one that ended over the output bound
   between two looks is past it too. The time bound is the looks left, ten a second, each after a clock_wait of
   a tenth of a second at least: never early, and the metric (keyword: check bound) *)
fun watched {f:nat} .<f>.
  (child: $P.unreaped_child, watch: !$F.fd, seconds: int, output_bytes: int, looks: int f): check_outcome =
  case+ $P.unreaped_try_wait(child) of
  | ~$P.unreaped_ended(o) =>
    (case+ log_look(watch, output_bytes) of
    | LookWithin() => ended_of(o)
    | LookPast() => let val () = outcome_free(ended_of(o)) in CheckPastOutput(output_bytes) end
    | LookFailed() => let val () = outcome_free(ended_of(o)) in CheckLost() end)
  | ~$P.unreaped_running(running) =>
    (case+ log_look(watch, output_bytes) of
    | LookPast() => stopped(running, CheckPastOutput(output_bytes))
    | LookFailed() => stopped(running, CheckLost())
    | LookWithin() =>
      if looks <= 0 then stopped(running, CheckPastTime(seconds))
      else (case+ $P.clock_wait(0, 100000000) of
        | ~$P.clock_waited() => watched(running, watch, seconds, output_bytes, looks - 1)
        | ~$P.clock_wait_failed(_) => stopped(running, CheckLost())))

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

(* Runs the program at path with argv, its output in the file log, for at most seconds and
   output_bytes of output (keyword: check bound). mutate holds no machine slot, so there is no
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
      (case+ log_open(log, $F.ReadOnly(), $F.OpenExisting()) of
      | ~$R.err(_) => let
          val () = $R.discard<int><$F.io_error>($F.file_close(out_fd))
          val () = $R.discard<int><$F.io_error>($F.file_close(err_fd))
          val () = args_free(argv)
        in log_unopened(log) end
      | ~$R.ok(watch) => let
          val spawned = $P.spawn_inherit_env_unreaped(nul | path, argv, $P.dev_null(), $P.inherit_fd(out_fd), $P.inherit_fd(err_fd))
          val ended = (case+ spawned of
            | ~$R.err(_) => CheckNotStarted()
            | ~$R.ok(sp) => let
                val+ ~$P.spawned_mk(child, sin_p, sout_p, serr_p) = sp
                val () = $P.pipe_end_close(sin_p)
                val () = $P.pipe_end_close(sout_p)
                val () = $P.pipe_end_close(serr_p)
              in watched(child, watch, seconds, output_bytes, seconds * 10) end): check_outcome
          val () = $R.discard<int><$F.io_error>($F.file_close(watch))
        in ended end))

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
