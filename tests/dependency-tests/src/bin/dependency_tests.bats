(* dependency-tests -- bats check emits no $UNITTEST block of a dependency's module, in either pass (bats#726;
   keyword: dependency tests). fixture/dep is utdep, a library whose $UNITTEST.run(native) block uses file, a
   native-only package, as is its second module extra; fixture/named is utnamed, the same library under a namespace
   (ns.example/utnamed); fixture/app is utapp, a wasm binary that depends on both by path; fixture/block-lines holds
   lines that only the block (and the test dispatch it makes) emits. Each case is said on its own:
     own: utdep's own check keeps its block: a line of it is in its emitted lib.dats of both passes;
     serial: utapp's check with --jobs 1 passes, and no module of utdep or utnamed, in either pass, holds a line of
       the block;
     jobs: the same with --jobs 2, whose emits run in child bats processes (emit jobs).
   The wasm pass is build/ and the native pass build/.stash/2 (target_mark), as check leaves them. Written in bats:
   the programs it runs are the bats under test, rm, cp and grep, third-party tools used as they are.
   usage, from tests/dependency-tests: dependency_tests <absolute path of the bats under test> <repository directory> *)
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
   How a command ended, and what failed: each its own constructor
   ============================================================ *)

(* How a command ended: an exit, a signal, a wait that failed or answered neither, a start that failed, a
   directory the child could not enter (child_outcome and spawn_outcome, each kept) *)
datavtype ending =
  | Exited of (int)
  | Signaled of (int)
  | WaitFailed of (int)
  | WaitUnexpected of (int)
  | NotStarted of (int)
  | DirectoryRefused of (int)

(* The pass whose emitted lib.dats is read *)
datatype pass = NativePass | WasmPass

(* What failed: the arguments; the working directory, which is not tests/dependency-tests (whose work/ is
   removed); a step that must exit 0 (its words, how it ended); a dependency's block
   emitted (the case, the file, the pass); the project's own block not emitted (the pass); a search that answered
   neither found nor absent (the file, how grep ended) *)
datavtype failure =
  | UsageWrong of ()
  | NotInTestDirectory of ()
  | StepFailed of (string, ending)
  | DependencyBlockEmitted of (string, string, pass)
  | OwnBlockMissing of (pass)
  | SearchFailed of (string, ending)

(* How e ended, said; the next step for it *)
fn say_ending (e: ending): string =
  case+ e of
  | ~Exited(status) => let
      val () = println! ("exited with status ", status)
    in "read its output above; the work directory is kept" end
  | ~Signaled(signal) => let
      val () = println! ("was ended by signal ", signal)
    in "run the step by hand in the kept work directory to see what ended it" end
  | ~WaitFailed(errno) => let
      val () = println! ("could not be waited for (errno ", errno, ")")
    in "run the test again: the wait itself failed, not the step" end
  | ~WaitUnexpected(raw) => let
      val () = println! ("ended with the wait status ", raw, ", neither an exit nor a signal")
    in "run the step by hand in the kept work directory: its wait status is not one waitpid documents" end
  | ~NotStarted(errno) => let
      val () = println! ("could not start (errno ", errno, ")")
    in "check the program: the bats under test is the first argument, rm, cp and grep are found on PATH" end
  | ~DirectoryRefused(errno) => let
      val () = println! ("could not enter its directory (errno ", errno, ")")
    in "check the setup steps above: the fixture's copy under work/ is missing" end

fn pass_name (p: pass): string =
  case+ p of
  | NativePass() => "the native pass (build/.stash/2)"
  | WasmPass() => "the wasm pass (build/)"

(* The one report of a failure: what failed, then the next step *)
fn say_failure (f: failure): void = let
  val () = print! ("FAIL: ")
  val step = (case+ f of
    | ~UsageWrong() => let
        val () = println! ("the arguments are not an absolute path of a bats and a repository directory")
      in "run dependency_tests <absolute path of the bats under test> <repository directory>" end
    | ~NotInTestDirectory() => let
        val () = println! ("the working directory has no fixture/block-lines, so it is not tests/dependency-tests")
      in "run dependency_tests from tests/dependency-tests, whose work/ it removes and makes again" end
    | ~StepFailed(words, e) => let
        val () = print! (words, " ")
      in say_ending(e) end
    | ~DependencyBlockEmitted(name, file, p) => let
        val () = println! (name, ": ", file, " of ", pass_name(p), " holds a line of fixture/block-lines")
      in "a dependency's module is emitted with its $UNITTEST blocks: see keeps_unittest in src/emitter.bats (keyword: dependency tests)" end
    | ~OwnBlockMissing(p) => let
        val () = println! ("own: utdep's own lib.dats of ", pass_name(p), " holds no line of fixture/block-lines")
      in "the project's own $UNITTEST blocks are blanked in check: see keeps_unittest in src/emitter.bats (keyword: dependency tests)" end
    | ~SearchFailed(file, e) => let
        val () = print! ("grep of ", file, " ")
      in say_ending(e) end): string
in println! ("next step: ", step) end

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

(* Word n of the arguments *)
fn word_at (given: !arguments, n: int): $B.builder_v = let
  val+ @arguments_mk(buf, k) = given
  val start = word_start(buf, k, 0, n)
  val stop = word_end(buf, k, start)
  var b = $B.create()
  val () = copy_bytes(buf, start, stop, b)
  prval () = fold@(given)
in b end

(* Word 1 starts with '/' and word 2 is not empty *)
fn arguments_usable (given: !arguments): bool = let
  val+ @arguments_mk(buf, k) = given
  val first = word_start(buf, k, 0, 1)
  val second = word_start(buf, k, 0, 2)
  val usable = first < k && byte2int0($A.get<byte>(buf, first)) = 47
    && second < k && word_end(buf, k, second) > second
  prval () = fold@(given)
in usable end

fn arguments_read (): arguments = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
in arguments_mk(buf, k) end

(* fixture/block-lines is here, so the working directory is tests/dependency-tests *)
fn in_test_directory (): bool = let
  val path = $A.alloc<byte>(20)
  val () = $A.write_text(path, 0, $A.text_lit("fixture/block-lines"), 19)
  val @(frozen, borrowed) = $A.freeze<byte>(path)
  val found = $F.file_exists(borrowed, 20)
  val () = $A.drop<byte>(frozen, borrowed)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in found end

fn arguments_free (given: arguments): void = let
  val+ ~arguments_mk(buf, _) = given
in $A.free<byte>(buf) end

(* ============================================================
   Running a command in a directory below this one
   ============================================================ *)

(* A program's path with its NUL proved (process's NUL_AT) *)
datavtype program =
  | {l:agz}{n:pos}{cs:$A.cells}{k:nat | k < n} program_mk of ($P.NUL_AT(cs, n, k) | $A.barr(l, n, cs))

(* A tool found on PATH *)
fn tool {sn:nat | sn < $B.BUILDER_CAP} (name: string sn): program = let
  val (nul | path) = $P.path_of_string_proved(name)
in program_mk(nul | path) end

(* The bytes of b and a NUL after them, as a program *)
fn program_of (b: $B.builder_v): program = let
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

fn entry (b: $B.builder_v): $P.arg_entry = let
  val @(a, n) = $B.into_arr(b)
in @(a, n) end

(* A word of a command *)
fn text {sn:nat | sn <= $B.BUILDER_CAP} (s: string sn): $P.arg_entry = let
  var b = $B.create()
  val () = $B.bput(b, s)
  val kept = b
in entry(kept) end

fn ending_of (outcome: $P.child_outcome): ending =
  case+ outcome of
  | ~$P.child_exited(status) => Exited(status)
  | ~$P.child_signaled(signal) => Signaled(signal)
  | ~$P.child_wait_failed(errno) => WaitFailed(errno)
  | ~$P.child_wait_unexpected(raw) => WaitUnexpected(raw)

(* argv run by program in directory, with this process's environment and streams but stdin *)
fn run {sd:nat | sd < $B.BUILDER_CAP}
  (program: program, directory: string sd, argv: $L.listv($P.arg_entry)): ending = let
  val () = fileref_flush(stdout_ref)
  val+ ~program_mk(nul | exec) = program
  val (directory_nul | place) = $P.path_of_string_proved(directory)
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  val @(fz_place, bv_place) = $A.barr_freeze(place)
  val outcome = $P.spawn_in_directory_proved(nul, directory_nul | bv_exec, bv_place, argv,
    $L.list_vt_nil(), $P.dev_null(), $P.inherit(), $P.inherit())
  val ended = (case+ outcome of
    | ~$P.spawn_started(pipes) => let
        val+ ~$P.spawn_pipes_mk(child, in_end, out_end, err_end) = pipes
        val () = $P.pipe_end_close(in_end)
        val () = $P.pipe_end_close(out_end)
        val () = $P.pipe_end_close(err_end)
      in ending_of($P.child_wait_outcome(child)) end
    | ~$P.spawn_failed(errno) => NotStarted(errno)
    | ~$P.spawn_directory_failed(errno) => DirectoryRefused(errno)): ending
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
  val () = $A.cborrow_drop(fz_place, bv_place)
  val () = $A.barr_free($A.barr_thaw(fz_place))
in ended end

(* ============================================================
   The steps of a case
   ============================================================ *)

(* What a step answered: it passed, or the failure to report *)
datavtype answer = Passed | Failed of (failure)

(* A step that must exit 0; words names it in a report *)
fn must_pass (words: string, e: ending): answer =
  case+ e of
  | ~Exited(status) => if status = 0 then Passed() else Failed(StepFailed(words, Exited(status)))
  | ~Signaled(signal) => Failed(StepFailed(words, Signaled(signal)))
  | ~WaitFailed(errno) => Failed(StepFailed(words, WaitFailed(errno)))
  | ~WaitUnexpected(raw) => Failed(StepFailed(words, WaitUnexpected(raw)))
  | ~NotStarted(errno) => Failed(StepFailed(words, NotStarted(errno)))
  | ~DirectoryRefused(errno) => Failed(StepFailed(words, DirectoryRefused(errno)))

(* bats <command> --repository <repository> [--jobs <jobs>] in directory *)
fn run_bats {sd,sc,sj:nat | sd < $B.BUILDER_CAP; sc <= $B.BUILDER_CAP; sj <= $B.BUILDER_CAP}
  (given: !arguments, directory: string sd, command: string sc, jobs: string sj): ending = let
  val tail = (if string1_length(jobs) = 0 then $L.list_vt_nil()
    else $L.list_vt_cons(text("--jobs"), $L.list_vt_cons(text(jobs), $L.list_vt_nil()))): $L.listv($P.arg_entry)
  val argv = $L.list_vt_cons(entry(word_at(given, 1)), $L.list_vt_cons(text(command),
    $L.list_vt_cons(text("--repository"), $L.list_vt_cons(entry(word_at(given, 2)), tail))))
in run(program_of(word_at(given, 1)), directory, argv) end

(* Whether a line of fixture/block-lines is in a file: grep answers 0 found, 1 absent, anything else failed *)
datavtype search = Found | Absent | SearchEnded of (ending)

fn search_of (e: ending): search =
  case+ e of
  | ~Exited(status) => if status = 0 then Found() else if status = 1 then Absent() else SearchEnded(Exited(status))
  | ~Signaled(signal) => SearchEnded(Signaled(signal))
  | ~WaitFailed(errno) => SearchEnded(WaitFailed(errno))
  | ~WaitUnexpected(raw) => SearchEnded(WaitUnexpected(raw))
  | ~NotStarted(errno) => SearchEnded(NotStarted(errno))
  | ~DirectoryRefused(errno) => SearchEnded(DirectoryRefused(errno))

fn search_block {sf:nat | sf <= $B.BUILDER_CAP} (file: string sf): search =
  search_of(run(tool("grep"), ".", $L.list_vt_cons(text("grep"), $L.list_vt_cons(text("-F"),
    $L.list_vt_cons(text("-q"), $L.list_vt_cons(text("-f"), $L.list_vt_cons(text("fixture/block-lines"),
    $L.list_vt_cons(text(file), $L.list_vt_nil()))))))))

(* A dependency's module's .dats of pass holds no line of the block *)
fn block_absent {sf:nat | sf <= $B.BUILDER_CAP} (name: string, file: string sf, p: pass): answer =
  case+ search_block(file) of
  | ~Found() => Failed(DependencyBlockEmitted(name, file, p))
  | ~Absent() => Passed()
  | ~SearchEnded(e) => Failed(SearchFailed(file, e))

(* The project's own lib.dats of pass holds a line of the block *)
fn block_present {sf:nat | sf <= $B.BUILDER_CAP} (file: string sf, p: pass): answer =
  case+ search_block(file) of
  | ~Found() => Passed()
  | ~Absent() => Failed(OwnBlockMissing(p))
  | ~SearchEnded(e) => Failed(SearchFailed(file, e))

(* 0 when the case passed; 1 after its failure is said *)
fn said (a: answer): int =
  case+ a of
  | ~Passed() => 0
  | ~Failed(f) => let val () = say_failure(f) in 1 end

(* ============================================================
   The cases
   ============================================================ *)

(* rm -rf work *)
fn remove_work (): ending =
  run(tool("rm"), ".", $L.list_vt_cons(text("rm"), $L.list_vt_cons(text("-rf"),
    $L.list_vt_cons(text("work"), $L.list_vt_nil()))))

(* cp -R from to *)
fn copy_tree {sf,st:nat | sf <= $B.BUILDER_CAP; st <= $B.BUILDER_CAP} (from: string sf, to: string st): ending =
  run(tool("cp"), ".", $L.list_vt_cons(text("cp"), $L.list_vt_cons(text("-R"),
    $L.list_vt_cons(text(from), $L.list_vt_cons(text(to), $L.list_vt_nil())))))

(* work/ afresh: the fixture, and a second copy of utapp for the jobs case *)
fn setup (): answer =
  case+ must_pass("rm -rf work", remove_work()) of
  | ~Failed(f) => Failed(f)
  | ~Passed() => (case+ must_pass("cp -R fixture work", copy_tree("fixture", "work")) of
    | ~Failed(f) => Failed(f)
    | ~Passed() => must_pass("cp -R fixture/app work/app-jobs", copy_tree("fixture/app", "work/app-jobs")))

(* own: utdep's own check keeps its block, in both passes *)
fn case_own (given: !arguments): answer =
  case+ must_pass("own: bats lock in work/dep", run_bats(given, "work/dep", "lock", "")) of
  | ~Failed(f) => Failed(f)
  | ~Passed() => (case+ must_pass("own: bats check in work/dep", run_bats(given, "work/dep", "check", "")) of
    | ~Failed(f) => Failed(f)
    | ~Passed() => (case+ block_present("work/dep/build/src/lib.dats", WasmPass()) of
      | ~Failed(f) => Failed(f)
      | ~Passed() => block_present("work/dep/build/.stash/2/src/lib.dats", NativePass())))

(* A dependency's module holds no line of the block in either pass *)
fn module_clean {sw,sn:nat | sw <= $B.BUILDER_CAP; sn <= $B.BUILDER_CAP}
  (name: string, wasm_dats: string sw, native_dats: string sn): answer =
  case+ block_absent(name, wasm_dats, WasmPass()) of
  | ~Failed(f) => Failed(f)
  | ~Passed() => block_absent(name, native_dats, NativePass())

(* serial and jobs: utapp's check passes, and no module of its dependencies, in either pass, holds a line of the
   block: utdep's lib and extra (bats_modules/<name>) and utnamed's (bats_modules/<namespace>/<name>), so each of
   the four places that emit a dependency's module is read *)
fn case_dependent {sd,sj:nat | sd < $B.BUILDER_CAP; sj <= $B.BUILDER_CAP}
  {s1,s2,s3,s4,s5,s6,s7,s8:nat | s1 <= $B.BUILDER_CAP; s2 <= $B.BUILDER_CAP; s3 <= $B.BUILDER_CAP;
   s4 <= $B.BUILDER_CAP; s5 <= $B.BUILDER_CAP; s6 <= $B.BUILDER_CAP; s7 <= $B.BUILDER_CAP; s8 <= $B.BUILDER_CAP}
  (given: !arguments, name: string, directory: string sd, jobs: string sj, lock_words: string, check_words: string,
   lib_wasm: string s1, lib_native: string s2, extra_wasm: string s3, extra_native: string s4,
   named_lib_wasm: string s5, named_lib_native: string s6, named_extra_wasm: string s7, named_extra_native: string s8)
  : answer =
  case+ must_pass(lock_words, run_bats(given, directory, "lock", "")) of
  | ~Failed(f) => Failed(f)
  | ~Passed() => (case+ must_pass(check_words, run_bats(given, directory, "check", jobs)) of
    | ~Failed(f) => Failed(f)
    | ~Passed() => (case+ module_clean(name, lib_wasm, lib_native) of
      | ~Failed(f) => Failed(f)
      | ~Passed() => (case+ module_clean(name, extra_wasm, extra_native) of
        | ~Failed(f) => Failed(f)
        | ~Passed() => (case+ module_clean(name, named_lib_wasm, named_lib_native) of
          | ~Failed(f) => Failed(f)
          | ~Passed() => module_clean(name, named_extra_wasm, named_extra_native)))))

implement main0 () = let
  val given = arguments_read()
in
  if ~arguments_usable(given) then let
    val () = arguments_free(given)
    val () = say_failure(UsageWrong())
  in exit_void(2) end
  else if ~in_test_directory() then let
    val () = arguments_free(given)
    val () = say_failure(NotInTestDirectory())
  in exit_void(2) end
  else let
    val ready = said(setup())
    val failed = (if ready > 0 then ready
      else said(case_own(given))
        + said(case_dependent(given, "serial", "work/app", "1",
            "serial: bats lock in work/app", "serial: bats check --jobs 1 in work/app",
            "work/app/build/bats_modules/utdep/src/lib.dats",
            "work/app/build/.stash/2/bats_modules/utdep/src/lib.dats",
            "work/app/build/bats_modules/utdep/src/extra.dats",
            "work/app/build/.stash/2/bats_modules/utdep/src/extra.dats",
            "work/app/build/bats_modules/ns.example/utnamed/src/lib.dats",
            "work/app/build/.stash/2/bats_modules/ns.example/utnamed/src/lib.dats",
            "work/app/build/bats_modules/ns.example/utnamed/src/extra.dats",
            "work/app/build/.stash/2/bats_modules/ns.example/utnamed/src/extra.dats"))
        + said(case_dependent(given, "jobs", "work/app-jobs", "2",
            "jobs: bats lock in work/app-jobs", "jobs: bats check --jobs 2 in work/app-jobs",
            "work/app-jobs/build/bats_modules/utdep/src/lib.dats",
            "work/app-jobs/build/.stash/2/bats_modules/utdep/src/lib.dats",
            "work/app-jobs/build/bats_modules/utdep/src/extra.dats",
            "work/app-jobs/build/.stash/2/bats_modules/utdep/src/extra.dats",
            "work/app-jobs/build/bats_modules/ns.example/utnamed/src/lib.dats",
            "work/app-jobs/build/.stash/2/bats_modules/ns.example/utnamed/src/lib.dats",
            "work/app-jobs/build/bats_modules/ns.example/utnamed/src/extra.dats",
            "work/app-jobs/build/.stash/2/bats_modules/ns.example/utnamed/src/extra.dats"))): int
    val () = arguments_free(given)
  in
    if failed > 0 then let
      val () = println! ("kept: tests/dependency-tests/work (dependency-tests)")
    in exit_void(1) end
    else if said(must_pass("rm -rf work", remove_work())) > 0 then exit_void(1)
    else println! ("dependency-tests: ok")
  end
end
