(* run-stdio -- bats run shares its stdout and environment with the program and exits with its status, as the
   Rust bats's Command::status did (bats#748, moved from tests/run-stdio/check.sh). The program used to run
   with stdout on /dev/null and only PATH in its environment. fixture/ is the program: it prints a line and
   exits 7 when BATS_RUN_PROBE is in its environment, 8 when it is not. Each case says its line when it passes:
     the program's stdout reached ours: the bats under test's own stdout is exactly the program's line (its
       "built" line is on stderr);
     exit 7 with BATS_RUN_PROBE set: the extra NAME=VALUE entry of the child reached the program;
     exit 8 without BATS_RUN_PROBE: this process's environment has none, so the program's has none.
   Written with the driver of the command-level tests (tests/driver, testdrive): the programs it runs are the
   bats under test, rm and cp, third-party tools used as they are.
   usage, from tests/run-stdio: run_stdio <absolute path of the bats under test> <repository directory> *)
#target native
#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use list as L
#use process as P
#use testdrive as D

(* The line the program prints *)
#define PROGRAM_LINE "hello from the program\n"

(* 0 when the step exited 0; else 1 after saying which step failed *)
fn must_pass (words: string, c: $D.captured): int = let
  val+ ~$D.captured_mk(e, buf, _) = c
  val () = $A.free<byte>(buf)
  val status = $D.ending_status(e)
in
  if status = 0 then 0
  else let val () = println! ("FAIL: ", words, " did not exit 0") in 1 end
end

(* rm -rf work, then cp -R fixture work *)
fn setup (): int = let
  val removed = must_pass("rm -rf work", $D.run_captured($D.tool("rm"), ".",
    $L.list_vt_cons($D.word("rm"), $L.list_vt_cons($D.word("-rf"), $L.list_vt_cons($D.word("work"), $L.list_vt_nil()))),
    $L.list_vt_nil()))
in
  if removed > 0 then removed
  else must_pass("cp -R fixture work", $D.run_captured($D.tool("cp"), ".",
    $L.list_vt_cons($D.word("cp"), $L.list_vt_cons($D.word("-R"), $L.list_vt_cons($D.word("fixture"),
      $L.list_vt_cons($D.word("work"), $L.list_vt_nil())))),
    $L.list_vt_nil()))
end

(* bats <command> --repository <repository> in work, with the extra entries *)
fn run_bats {sc:nat | sc <= $B.BUILDER_CAP}
  (given: !$D.arguments, command: string sc, extra: $L.listv($P.arg_entry)): $D.captured =
  $D.run_captured($D.program_of($D.arguments_word(given, 1)), "work",
    $L.list_vt_cons($D.word_of($D.arguments_word(given, 1)), $L.list_vt_cons($D.word(command),
      $L.list_vt_cons($D.word("--repository"), $L.list_vt_cons($D.word_of($D.arguments_word(given, 2)), $L.list_vt_nil())))),
    extra)

(* bats lock in work *)
fn lock (given: !$D.arguments): int =
  must_pass("bats lock", run_bats(given, "lock", $L.list_vt_nil()))

(* bats run in work with the extra entries: 0 when it printed the program's line and exited want, else 1 *)
fn run_case (given: !$D.arguments, extra: $L.listv($P.arg_entry), want: int): int = let
  val+ ~$D.captured_mk(e, buf, n) = run_bats(given, "run", extra)
  val status = $D.ending_status(e)
  val printed = $D.text_is(buf, n, PROGRAM_LINE)
  val () = $A.free<byte>(buf)
in
  if ~printed then let val () = println! ("FAIL: the program's stdout did not reach ours") in 1 end
  else if status != want then let val () = println! ("FAIL: exited ", status, ", want ", want) in 1 end
  else 0
end

implement main0 () = let
  val given = $D.arguments_read()
in
  if ~$D.arguments_usable(given) then let
    val () = $D.arguments_free(given)
    val () = println! ("FAIL: the arguments are not an absolute path of a bats and a repository directory")
    val () = println! ("next step: run run_stdio <absolute path of the bats under test> <repository directory> from tests/run-stdio")
  in exit_void(2) end
  else let
    val ready = setup() + lock(given)
    val with_variable = (if ready > 0 then ready
      else run_case(given, $L.list_vt_cons($D.word("BATS_RUN_PROBE=1"), $L.list_vt_nil()), 7)): int
    val () = (if with_variable = 0 then println! ("run-stdio: the program's stdout reached ours") else ())
    val () = (if with_variable = 0 then println! ("run-stdio: exit 7 with BATS_RUN_PROBE set") else ())
    val without_variable = (if ready > 0 then ready
      else run_case(given, $L.list_vt_nil(), 8)): int
    val () = (if without_variable = 0 then println! ("run-stdio: exit 8 without BATS_RUN_PROBE") else ())
    val () = $D.arguments_free(given)
  in
    if ready + with_variable + without_variable > 0 then let
      val () = println! ("kept: tests/run-stdio/work (run-stdio)")
    in exit_void(1) end
    else println! ("run-stdio: ok")
  end
end
