(* wide-literals (bats#800, keyword: wide literal): bats check accepts an integer literal of 2 to the 29 or more
   wherever it is, and the solver of the toolchain bats makes (the GMP build, bats#264) decides the statements
   that hold one. bats#781 refused such a literal in a static position, a guard of the -int build's 32-bit
   arithmetic; bats runs patsopt only from a toolchain it made, so the guard protected nothing and refused the
   proofs of sha256, zip, process and bridge. A test written in bats on the test driver (bats#760), run with the
   bats under test as its argument.

    * every place #781 refused (a constraint, a dataprop, a prfun, a stadef, an existential, a hexadecimal
      literal, a #define used in a constraint, a datatype, a datavtype, a typedef, a vtypedef, two in one file)
      is accepted, as are 2 to the 29 minus 1 there, a run-time value, a comment and a string;
    * the solver decides: a false statement with a literal of 2 to the 31, 2 to the 32 or 2 to the 60 is
      refused as an unsolved constraint, and its true twin is accepted. *)
#include "share/atspre_staload.hats"

#use driver as D
#use result as R

(* A library package in <test directory>/<name>, its src/lib.bats the prelude and body *)
fn package {sn,bn:nat | sn <= 524288; bn <= 524288} (t: !$D.test, name: string sn, body: string bn): $D.bytes = let
  val dir = $D.test_path(t, name)
  val src = $D.join_string(t, dir, "/src")
  val _ = $D.expect_step(t, "package", $D.make_directories(src))
  val manifest = $D.join_string(t, dir, "/bats.toml")
  val text = $D.bytes_of_string("[package]\nname = \"wl\"\nkind = \"lib\"\nunsafe = false\n")
  val _ = $D.expect_step(t, "package", $D.write_file(manifest, text, 420))
  val () = $D.bytes_free(text)
  val () = $D.bytes_free(manifest)
  val lib = $D.join_string(t, src, "/lib.bats")
  val prelude = $D.bytes_of_string("#include \"share/atspre_staload.hats\"\n")
  val code = $D.join_string(t, prelude, body)
  val () = $D.bytes_free(prelude)
  val _ = $D.expect_step(t, "package", $D.write_file(lib, code, 420))
  val () = $D.bytes_free(code)
  val () = $D.bytes_free(lib)
  val () = $D.bytes_free(src)
in dir end

(* bats check in the package, with exactly the driver's PATH and HOME (the toolchain at ~/.bats/ats2) *)
fn check_run {sn,bn:nat | sn <= 524288; bn <= 524288} (t: !$D.test, name: string sn, body: string bn): $D.run_result = let
  val dir = package(t, name, body)
  val e = $D.environment_pass(t, $D.environment_pass(t, $D.environment_empty(), "PATH"), "HOME")
  val c = $D.command_argument_string($D.command_new(t, $D.test_argument(t, 1), e), "check")
in $D.run(t, $D.command_directory(c, dir)) end

(* Accepted: the check passes and says nothing of a literal *)
fn accept {sn,bn:nat | sn <= 524288; bn <= 524288} (t: !$D.test, name: string sn, body: string bn): void = let
  val r = check_run(t, name, body)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_lacks($D.bytes_of_string("integer literal")))
  val () = $D.run_result_free(r)
in $D.case_ok(t, name) end

(* Refused by the solver: an unsolved constraint at line 2 of lib.bats, and no word of a literal *)
fn unsolved {sn,bn:nat | sn <= 524288; bn <= 524288} (t: !$D.test, name: string sn, body: string bn): void = let
  val r = check_run(t, name, body)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_not_zero())
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string("(line=2, ")))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string("unsolved constraint")))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_lacks($D.bytes_of_string("integer literal")))
  val () = $D.run_result_free(r)
in $D.case_ok(t, name) end

fn play (t: !$D.test): void = let
  (* where #781 refused 2 to the 29 *)
  val () = accept(t, "constraint", "fn narrow {n:int | n <= 536870912} (x: int n): int n = x\n")
  val () = accept(t, "dataprop", "dataprop below_p(n:int) =\n  | below_mk(536870912)\n")
  val () = accept(t, "prfun", "prfun widen {n:nat | n <= 536870912} .<n>. (): void = ()\n")
  val () = accept(t, "stadef", "stadef wide_n = 536870912\n")
  val () = accept(t, "existential", "fn zero (): [n:int | n <= 536870912] int n = 0\n")
  val () = accept(t, "hexadecimal", "fn narrow {n:int | n <= 0x20000000} (x: int n): int n = x\n")
  val () = accept(t, "named", "#define WIDE_MAX 536870912\nfn narrow {n:int | n <= WIDE_MAX} (x: int n): int n = x\n")
  val () = accept(t, "datatype", "datatype big_t(int) = | big_mk(536870912) of ()\n")
  val () = accept(t, "datavtype", "datavtype big_v(int) = | big_vk(536870912) of ()\n")
  val () = accept(t, "typedef", "typedef big = int(536870912)\n")
  val () = accept(t, "vtypedef", "vtypedef big_v = @(int(536870912), int)\n")
  val () = accept(t, "several",
    "fn first {n:int | n <= 1073741824} (x: int n): int n = x\nfn second {n:int | n <= 2147483647} (x: int n): int n = x\n")
  (* 2 to the 29 minus 1 in the same places *)
  val () = accept(t, "constraint-below", "fn narrow {n:int | n <= 536870911} (x: int n): int n = x\n")
  val () = accept(t, "dataprop-below", "dataprop below_p(n:int) =\n  | below_mk(536870911)\n")
  val () = accept(t, "prfun-below", "prfun widen {n:nat | n <= 536870911} .<n>. (): void = ()\n")
  val () = accept(t, "stadef-below", "stadef wide_n = 536870911\n")
  val () = accept(t, "existential-below", "fn zero (): [n:int | n <= 536870911] int n = 0\n")
  val () = accept(t, "hexadecimal-below", "fn narrow {n:int | n <= 0x1fffffff} (x: int n): int n = x\n")
  val () = accept(t, "named-below", "#define WIDE_MAX 536870911\nfn narrow {n:int | n <= WIDE_MAX} (x: int n): int n = x\n")
  val () = accept(t, "datatype-below", "datatype big_t(int) = | big_mk(536870911) of ()\n")
  val () = accept(t, "datavtype-below", "datavtype big_v(int) = | big_vk(536870911) of ()\n")
  val () = accept(t, "typedef-below", "typedef big = int(536870911)\n")
  val () = accept(t, "vtypedef-below", "vtypedef big_v = @(int(536870911), int)\n")
  (* the number at run time, in a comment and in a string *)
  val () = accept(t, "run-time",
    "fn limit (): int = 1073741824\nfn over (n: int): bool = n >= 2147483647\n#define WIDE_RUN 1073741824\nfn cap (): int = WIDE_RUN\n")
  val () = accept(t, "comment-and-string",
    "(* n <= 1073741824 *)\nfn narrow {n:int (* 1073741824 *) | n <= 5} (x: int n): int n = x\nfn text (): string = \"{n:int | n <= 1073741824}\"\n")
  (* the GMP solver decides: false statements refused, their true twins accepted (quire#594's cases) *)
  val () = unsolved(t, "false-2e31", "fn wrong {n:int | n == 2147483648} (x: int n): [m:int | m < 0] int m = x\n")
  val () = accept(t, "true-2e31", "fn same {n:int | n == 2147483648} (x: int n): [m:int | m == 32768 * 65536] int m = x\n")
  val () = unsolved(t, "false-2e32", "fn wrong {n:int | n == 4294967296} (x: int n): [m:int | m < 0] int m = x\n")
  val () = accept(t, "true-2e32", "fn same {n:int | n == 4294967296} (x: int n): [m:int | m == 65536 * 65536] int m = x\n")
  (* floor(sqrt(2) * 2^30) is 1518500249, as sha256's SHA1_K guard states it *)
  val () = unsolved(t, "false-2e60",
    "prfn root (): [1518500250 * 1518500250 <= 2 * 1152921504606846976] void = ()\n")
  val () = accept(t, "true-2e60",
    "prfn root (): [1518500249 * 1518500249 <= 2 * 1152921504606846976] void = ()\n")
in end

implement main0 () =
  case+ $D.test_start("wide-literals") of
  | ~$R.err(f) => let val () = $D.start_failure_say(f) in exit_void(1) end
  | ~$R.ok(t) => let
      val () = play(t)
      val status = $D.test_end(t)
    in exit_void(status) end
