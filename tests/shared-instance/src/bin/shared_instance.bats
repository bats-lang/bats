(* A module shares one implement of another package's template for its own type with the modules that staload it
   (bats-lang/bats#660, keyword: share-instance): patsopt finds an implement only in the
   file it compiles or in a .dats that file staloads itself, so a module that called $P.ret<settled> for a type of
   another module needed its own implement $P.dispose<settled>, which the orphan rule's "an instance is implemented
   in one module only" refuses (bats#565, bats#568). `#pub implement` puts the implement in
   build/.../bats_instances/<module>.dats, which the module and every module that staloads its .sats staload. A test
   written in bats on the test driver (bats#760), run by tests/foreign-implement/check.sh with the bats under test
   and the repository, both absolute. Each case is a project of its own with the real promise package, locked from
   the repository:

    * shared: module a declares settled and shares $P.dispose<settled>; it and the binary call $P.ret<settled>; the
      binary builds and runs, both disposes print, and build/src/bats_instances/a.dats is there;
    * unshared: the same with a plain implement in a: the binary's instance has no implementation (the control:
      what the feature changes);
    * twice: a shares it and the binary implements it again: refused under BATS_ORPHAN_ERROR=1 before patsopt runs,
      as an instance implemented more than once by the package;
    * private: a shared implement that names a function a does not export is an error at its .bats line;
    * unsafe: a $extfcall in a shared implement is refused as anywhere else;
    * function: a shared implement of a function that is no template is refused at its own line before patsopt runs, and
      so is one of a function another module declares, staloaded (reached) or by its alias (qualified), and of main0
      (entry): its body would be in no object file, and the link would fail;
    * own: a shared implement of a template a itself declares, for one type and for every type, is accepted;
    * unresolved: a shared implement calls a template instance only a.dats implements, so the binary's C has none: the
      error is at the call's own line of a.bats;
    * capturing: a plain function in a shared implement captures: the error is at the lambda's own line of a.bats;
    * dependency: the body of a dependency's template calls an instance nothing implements: the error is at the call's
      own line of the dependency's lib.bats, whose .dats has fewer lines before its text than the binary's;
    * moved: a shared implement prints its own location; after two blank lines are added at the top of a.bats, the
      build that finds the first one's build/ makes the binary's C again: the binary prints the new line, and its C
      and its output are a cold build's. *)
#include "share/atspre_staload.hats"

#use driver as D
#use result as R

(* src/a.bats: these lines, then the line of the case (line 10), then the rest *)
#define A_HEAD "#include \"share/atspre_staload.hats\"\n#use promise as P\n\n#pub datatype settled = Undone | Final\n\n#pub fn settled_name (s: settled): string\n\nimplement settled_name (s) = case+ s of Undone() => \"undone\" | Final() => \"final\"\n\n"
#define A_TAIL "\n\n#pub fn finish (): void\n\nimplement finish () = $P.discard<settled>($P.ret<settled>(Final()))\n"
#define M_SOURCE "#include \"share/atspre_staload.hats\"\n#use promise as P\nstaload \"a.sats\"\n\nimplement main0 () = let\n  val () = $P.discard<settled>($P.ret<settled>(Undone()))\nin finish () end\n"
#define M_TWICE "\nimplement $P.dispose<settled> (_) = ()\n"
#define TOML "[package]\nname = \"shared\"\nkind = \"bin\"\n\n[dependencies]\npromise = \"\"\n"
#define SHARED "#pub implement $P.dispose<settled> (s) = println! (\"disposed \", settled_name(s))"
#define PLAIN "implement $P.dispose<settled> (s) = println! (\"disposed \", settled_name(s))"
#define PRIVATE "fn private_name (s: settled): string = \"p\"\n#pub implement $P.dispose<settled> (s) = println! (\"disposed \", private_name(s))"
#define LOCATED "#pub implement $P.dispose<settled> (_) = println! ($mylocation)"
#define FUNCTION "#pub implement $P.dispose<settled> (_) = ()\n\n#pub fn answer (): int\n\n#pub implement answer () = 1"
#define REACHED "#pub implement $P.dispose<settled> (_) = ()\n\nstaload \"./c.sats\"\n\n#pub implement answer () = 1"
#define QUALIFIED "#pub implement $P.dispose<settled> (_) = ()\n\nstaload C = \"./c.sats\"\n\n#pub implement $C.answer () = 1"
#define C_SOURCE "#pub fn answer (): int\n"
#define OWN "#pub implement $P.dispose<settled> (_) = ()\n\n#pub fn{a:t@ype} rank (x: a): int\n\n#pub implement rank<settled> (_) = 1\n\n#pub fn{a:t@ype} width (x: a): int\n\n#pub implement{a} width (_) = 2"
#define UNRESOLVED "#pub fn{a:t@ype} rank (x: a): int\n\nimplement rank<settled> (_) = 1\n\n#pub implement $P.dispose<settled> (s) =\n  println! (\"rank \", rank<settled>(s))"
#define CAPTURING "#pub implement $P.dispose<settled> (s) = let\n    val f = lam (x: int): int =<fun1> (case+ s of Undone() => x | Final() => x + 1)\n  in println! (f(1)) end"
#define DEP_TOML "[package]\nname = \"dep\"\nkind = \"lib\"\n"
#define DEP_SOURCE "#include \"share/atspre_staload.hats\"\n\n#pub fn{a:t@ype} need (x: a): void\n\n#pub fn{a:t@ype} call (x: a): void\n\nimplement{a} call (x) =\n  need<a>(x)\n"
#define USER_TOML "[package]\nname = \"user\"\nkind = \"bin\"\n\n[dependencies]\ndep = \"\"\n"
#define USER_SOURCE "#include \"share/atspre_staload.hats\"\n#use dep as E\n\nimplement main0 () = $E.call<int>(1)\n"
#define RANK_MISSING "error: template 'rank' has no implementation for the instance rank<"
#define NEED_MISSING "error: template 'need' has no implementation for the instance need<"
#define CAPTURES "captures a variable, which a plain function cannot carry"
#define ANSWER_REFUSED "error: '#pub implement answer' shares the body of a template, and answer is a function"
#define ENTRY_REFUSED "error: '#pub implement main0' shares the body of a template, and main0 is a function"
#define M_ENTRY "#pub implement main0 () = ()\n"
#define UNSAFE_LINE "#pub implement $P.dispose<settled> (s) = $extfcall(void, \"puts\", \"x\")"

(* ============================================================
   The project of a case
   ============================================================ *)

(* text written to <root><rel> *)
fn plant {rn:nat | rn <= 524288} (t: !$D.test, root: !$D.bytes, rel: string rn, text: !$D.bytes): void = let
  val path = $D.join_string(t, root, rel)
  val _ = $D.expect_step(t, rel, $D.write_file(path, text, 420))
in $D.bytes_free(path) end

fn plant_string {rn,tn:nat | rn <= 524288; tn <= 524288} (t: !$D.test, root: !$D.bytes, rel: string rn, text: string tn): void = let
  val contents = $D.bytes_of_string(text)
  val () = plant(t, root, rel, contents)
in $D.bytes_free(contents) end

(* The environment of the bats under test: exactly the driver's PATH, HOME and PATSHOME, NO_COLOR=1 and TMPDIR in
   the test's directory (no BATS_CACHE_DIR, BATS_COLD or BATS_ORPHAN_ERROR, which check.sh unset) *)
fn bats_environment (t: !$D.test): $D.environment = let
  val e = $D.environment_pass(t, $D.environment_empty(), "PATH")
  val e = $D.environment_pass(t, e, "HOME")
  val e = $D.environment_pass(t, e, "PATSHOME")
  val one = $D.bytes_of_string("1")
  val e = $D.environment_set(t, e, "NO_COLOR", one)
  val () = $D.bytes_free(one)
  val tmp = $D.test_path(t, "tmp")
  val e = $D.environment_set(t, e, "TMPDIR", tmp)
  val () = $D.bytes_free(tmp)
in e end

fn word {sn:nat | sn <= 524288} (c: $D.command, s: string sn): $D.command = $D.command_argument_string(c, s)

(* The bats under test in dir, with the environment e *)
fn bats_with (t: !$D.test, dir: !$D.bytes, e: $D.environment): $D.command =
  $D.command_directory($D.command_new(t, $D.test_argument(t, 1), e), $D.bytes_copy(dir))

fn bats_in (t: !$D.test, dir: !$D.bytes): $D.command = bats_with(t, dir, bats_environment(t))

(* --repository <the repository> *)
fn repository (t: !$D.test, c: $D.command): $D.command = $D.command_argument(word(c, "--repository"), $D.test_argument(t, 2))

(* a's source in the project at d1: before, then the lines of A_HEAD, line and A_TAIL *)
fn plant_a {bn,ln:nat | bn <= 524288; ln <= 524288} (t: !$D.test, d1: !$D.bytes, before: string bn, line: string ln): void = let
  val top = $D.bytes_of_string(before)
  val head = $D.join_string(t, top, A_HEAD)
  val with_line = $D.join_string(t, head, line)
  val a = $D.join_string(t, with_line, A_TAIL)
  val () = plant(t, d1, "/src/a.bats", a)
  val () = $D.bytes_free(top)
  val () = $D.bytes_free(head)
  val () = $D.bytes_free(with_line)
in $D.bytes_free(a) end

(* The project of the case in <test directory>/<name>: its module a, whose line 10 is line, its binary m (with m's
   own implement too when twice), and its lock; the answer is its directory *)
fn project {nn,ln:nat | nn <= 524288; ln <= 524288} (t: !$D.test, name: string nn, line: string ln, twice: bool): $D.bytes = let
  val d1 = $D.test_path(t, name)
  val src = $D.join_string(t, d1, "/src/bin")
  val _ = $D.expect_step(t, name, $D.make_directories(src))
  val () = $D.bytes_free(src)
  val () = plant_string(t, d1, "/bats.toml", TOML)
  val () = plant_a(t, d1, "", line)
  val () = (if twice then let
      val m = $D.bytes_of_string(M_SOURCE)
      val m2 = $D.join_string(t, m, M_TWICE)
      val () = plant(t, d1, "/src/bin/m.bats", m2)
      val () = $D.bytes_free(m)
    in $D.bytes_free(m2) end
    else plant_string(t, d1, "/src/bin/m.bats", M_SOURCE))
  val r = $D.run(t, repository(t, word(bats_in(t, d1), "lock")))
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(0))
  val () = $D.run_result_free(r)
in d1 end

(* bats build --only debug --only native --repository <the repository> in dir *)
fn build (t: !$D.test, dir: !$D.bytes): $D.command =
  repository(t, word(word(word(word(word(bats_in(t, dir), "build"), "--only"), "debug"), "--only"), "native"))

(* bats check --repository <the repository> in dir, with e *)
fn check_with (t: !$D.test, dir: !$D.bytes, e: $D.environment): $D.command = repository(t, word(bats_with(t, dir, e), "check"))

fn has {sn:nat}{xn:nat | xn <= 524288} (t: !$D.test, name: string sn, r: !$D.run_result, text: string xn): void = let
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string(text)))
in end

(* ============================================================
   The cases
   ============================================================ *)

(* shared: the binary builds and runs, and both disposes print *)
fn play_shared (t: !$D.test): void = let
  val d = project(t, "shared", SHARED, false)
  val r = $D.run(t, build(t, d))
  val built = $D.expect_ending(t, "shared", r, $D.ending_exit_is(0))
  val () = $D.run_result_free(r)
  val () = (if built then let
      val m = $D.join_string(t, d, "/dist/debug/m")
      val run = $D.run(t, $D.command_new(t, m, $D.environment_empty()))
      val _ = $D.expect_ending(t, "shared", run, $D.ending_exit_is(0))
      val _ = $D.expect_stream(t, "shared", run, $D.stream_stdout(), $D.text_equal($D.bytes_of_string("disposed undone\ndisposed final\n")))
    in $D.run_result_free(run) end
    else ())
  val instances = $D.join_string(t, d, "/build/src/bats_instances/a.dats")
  val _ = $D.expect_path(t, "shared", instances, $D.path_file())
  val () = $D.bytes_free(instances)
  val () = $D.bytes_free(d)
in $D.case_ok(t, "shared") end

(* unshared: a plain implement in a leaves the binary's instance with no implementation *)
fn play_unshared (t: !$D.test): void = let
  val d = project(t, "unshared", PLAIN, false)
  val r = $D.run(t, build(t, d))
  val _ = $D.expect_ending(t, "unshared", r, $D.ending_exit_not_zero())
  val () = has(t, "unshared", r, "error: template 'dispose' has no implementation for the instance dispose<")
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(d)
in $D.case_ok(t, "unshared") end

(* twice: shared by a and implemented again by the binary, refused before patsopt runs *)
fn play_twice (t: !$D.test): void = let
  val d = project(t, "twice", SHARED, true)
  val one = $D.bytes_of_string("1")
  val e = $D.environment_set(t, bats_environment(t), "BATS_ORPHAN_ERROR", one)
  val () = $D.bytes_free(one)
  val r = $D.run(t, check_with(t, d, e))
  val _ = $D.expect_ending(t, "twice", r, $D.ending_exit_not_zero())
  val () = has(t, "twice", r, "is implemented more than once by this package")
  val () = $D.run_result_free(r)
  val built = $D.join_string(t, d, "/build/src")
  val _ = $D.expect_path(t, "twice: patsopt ran", built, $D.path_absent())
  val () = $D.bytes_free(built)
  val () = $D.bytes_free(d)
in $D.case_ok(t, "twice") end

(* private: a shared implement that names a function a does not export is an error at a.bats line 11 *)
fn play_private (t: !$D.test): void = let
  val d = project(t, "private", PRIVATE, false)
  val r = $D.run(t, check_with(t, d, bats_environment(t)))
  val _ = $D.expect_ending(t, "private", r, $D.ending_exit_not_zero())
  val () = has(t, "private", r, "src/a.bats: ")
  val () = has(t, "private", r, "(line=11, ")
  val () = has(t, "private", r, "[private_name] is unrecognized")
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(d)
in $D.case_ok(t, "private") end

(* unsafe: a $extfcall in a shared implement is refused as anywhere else *)
fn play_unsafe (t: !$D.test): void = let
  val d = project(t, "unsafe", UNSAFE_LINE, false)
  val r = $D.run(t, check_with(t, d, bats_environment(t)))
  val _ = $D.expect_ending(t, "unsafe", r, $D.ending_exit_not_zero())
  val () = has(t, "unsafe", r, "'$extfcall' is not allowed outside of $UNSAFE begin...end block")
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(d)
in $D.case_ok(t, "unsafe") end

(* The project at d, whose shared implement of the function name is at place (line:column): refused, before patsopt *)
fn refused_function {cn,wn,pn:nat | cn <= 524288; wn <= 524288; pn <= 524288}
  (t: !$D.test, d: $D.bytes, name: string cn, message: string wn, place: string pn): void = let
  val r = $D.run(t, check_with(t, d, bats_environment(t)))
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(1))
  val () = has(t, name, r, message)
  val () = has(t, name, r, place)
  val () = $D.run_result_free(r)
  val built = $D.join_string(t, d, "/build/src")
  val _ = $D.expect_path(t, name, built, $D.path_absent())
  val () = $D.bytes_free(built)
  val () = $D.bytes_free(d)
in $D.case_ok(t, name) end

(* function, reached, qualified, entry: a shared implement of what is no template *)
fn play_functions (t: !$D.test): void = let
  val () = refused_function(t, project(t, "function", FUNCTION, false), "function", ANSWER_REFUSED, "a.bats:14:1\n")
  val d = project(t, "reached", REACHED, false)
  val () = plant_string(t, d, "/src/c.bats", C_SOURCE)
  val () = refused_function(t, d, "reached", ANSWER_REFUSED, "a.bats:14:1\n")
  val d = project(t, "qualified", QUALIFIED, false)
  val () = plant_string(t, d, "/src/c.bats", C_SOURCE)
  val () = refused_function(t, d, "qualified", ANSWER_REFUSED, "a.bats:14:1\n")
  val d = project(t, "entry", SHARED, false)
  val () = plant_string(t, d, "/src/bin/m.bats", M_ENTRY)
in refused_function(t, d, "entry", ENTRY_REFUSED, "m.bats:1:1\n") end

(* own: a template a itself declares is shared for one type and for every type *)
fn play_own (t: !$D.test): void = let
  val d = project(t, "own", OWN, false)
  val r = $D.run(t, build(t, d))
  val _ = $D.expect_ending(t, "own", r, $D.ending_exit_is(0))
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(d)
in $D.case_ok(t, "own") end

(* bats check of the project at d fails with message, in the file at (" --> ", its path and ": "), at place *)
fn refused_at {cn,wn,an,pn:nat | cn <= 524288; wn <= 524288; an <= 524288; pn <= 524288}
  (t: !$D.test, d: $D.bytes, name: string cn, message: string wn, at: string an, place: string pn): void = let
  val r = $D.run(t, check_with(t, d, bats_environment(t)))
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(1))
  val () = has(t, name, r, message)
  val () = has(t, name, r, at)
  val () = has(t, name, r, place)
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(d)
in $D.case_ok(t, name) end

(* unresolved, capturing: what only cc would reject, in a shared implement that starts at line 14 and at line 10 *)
fn play_flaws (t: !$D.test): void = let
  val () = refused_at(t, project(t, "unresolved", UNRESOLVED, false), "unresolved", RANK_MISSING, " --> src/a.bats: ", "(line=15, ")
in refused_at(t, project(t, "capturing", CAPTURING, false), "capturing", CAPTURES, " --> src/a.bats: ", "(line=11, ") end

(* dependency: planted in bats_modules/, with no lock *)
fn play_dependency (t: !$D.test): void = let
  val d = $D.test_path(t, "dependency")
  val src = $D.join_string(t, d, "/src/bin")
  val _ = $D.expect_step(t, "dependency", $D.make_directories(src))
  val () = $D.bytes_free(src)
  val dep = $D.join_string(t, d, "/bats_modules/dep/src")
  val _ = $D.expect_step(t, "dependency", $D.make_directories(dep))
  val () = $D.bytes_free(dep)
  val () = plant_string(t, d, "/bats.toml", USER_TOML)
  val () = plant_string(t, d, "/src/bin/m.bats", USER_SOURCE)
  val () = plant_string(t, d, "/bats_modules/dep/bats.toml", DEP_TOML)
  val () = plant_string(t, d, "/bats_modules/dep/src/lib.bats", DEP_SOURCE)
in refused_at(t, d, "dependency", NEED_MISSING, " --> bats_modules/dep/src/lib.bats: ", "(line=8, ") end

(* The project at d built, its binary run and its output holding text: the first line of that output *)
fn build_located {xn:nat | xn <= 524288} (t: !$D.test, d: !$D.bytes, text: string xn): $D.bytes = let
  val r = $D.run(t, build(t, d))
  val _ = $D.expect_ending(t, "moved", r, $D.ending_exit_is(0))
  val () = $D.run_result_free(r)
  val run = $D.run(t, $D.command_new(t, $D.join_string(t, d, "/dist/debug/m"), $D.environment_empty()))
  val _ = $D.expect_ending(t, "moved", run, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, "moved", run, $D.stream_stdout(), $D.text_has($D.bytes_of_string(text)))
  val line = $D.stream_line(run, $D.stream_stdout())
  val () = $D.run_result_free(run)
in line end

(* program first second, in the project at d, exits 0 *)
fn exits_0 {pn,fn1,sn:nat | pn <= 524288; fn1 <= 524288; sn <= 524288}
  (t: !$D.test, d: !$D.bytes, program: string pn, first: string fn1, second: string sn): void = let
  val c = $D.command_new(t, $D.bytes_of_string(program), bats_environment(t))
  val c = $D.command_directory(word(word(c, first), second), $D.bytes_copy(d))
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, "moved", r, $D.ending_exit_is(0))
in $D.run_result_free(r) end

(* moved: the first line printed is the binary's own instance, whose C is made from a's shared implement *)
fn play_moved (t: !$D.test): void = let
  val d = project(t, "moved", LOCATED, false)
  val () = $D.bytes_free(build_located(t, d, "(line=10, "))
  val () = plant_a(t, d, "\n\n", LOCATED)
  val again = build_located(t, d, "(line=12, ")
  val () = exits_0(t, d, "mv", "build", "kept")
  val cold = build_located(t, d, "(line=12, ")
  val () = (if $D.bytes_equal(again, cold) then ()
    else $D.test_fail(t, "moved", "the binary built again does not print what a cold build's does"))
  val () = exits_0(t, d, "cmp", "kept/src/bin/m_dats.c", "build/src/bin/m_dats.c")
  val () = $D.bytes_free(again)
  val () = $D.bytes_free(cold)
  val () = $D.bytes_free(d)
in $D.case_ok(t, "moved") end

implement main0 () =
  case+ $D.test_start("shared-instance") of
  | ~$R.err(f) => let val () = $D.start_failure_say(f) in exit_void(1) end
  | ~$R.ok(t) => let
      val tmp = $D.test_path(t, "tmp")
      val _ = $D.expect_step(t, "tmp", $D.make_directories(tmp))
      val () = $D.bytes_free(tmp)
      val () = play_shared(t)
      val () = play_unshared(t)
      val () = play_twice(t)
      val () = play_private(t)
      val () = play_unsafe(t)
      val () = play_functions(t)
      val () = play_own(t)
      val () = play_flaws(t)
      val () = play_dependency(t)
      val () = play_moved(t)
      val status = $D.test_end(t)
    in exit_void(status) end
