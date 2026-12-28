(* check-compiles-nothing -- bats check stops after patsopt and bats's own checks: no preprocess, no object, no link
   (bats#812; keyword: check compiles nothing). Before it, a check of a project with binaries ran `clang -E` and
   `clang -c` on every module and linked. clang and wasm-ld are the counting stand-in of stand_in.bats, first in
   PATH, which logs each call and becomes the real program, so what a check starts is counted and still works. The
   project has a native binary, a wasm binary, a module of its own and a dependency of two modules.

    * both: a check from nothing, and the next one with nothing changed, pass with 0 preprocesses, 0 compiles and
      0 links, and leave no object, no preprocessed text and no binary in build/ and dist/;
    * control: a build after them starts all three and makes both binaries, so the counts see what they count;
    * after-build: a check beside those binaries and objects starts none of them either;
    * library: a check of a library starts none (it compiled the native runtime);
    * seed: a check of a seed = true project makes no object; the C is still read by `clang -fsyntax-only` against
      the seed's header (tests/seed-header refuses what that must refuse);
    * type-error-native, type-error-wasm, type-error-module, template-instance: still refused, twice.

   Written in bats on the test driver (bats#760); it runs the bats under test, cp, find and grep, used as they are.
   usage, from tests/check-compiles-nothing: dist/debug/check_compiles_nothing <bats under test> *)
#target native
#include "share/atspre_staload.hats"

#use array as A
#use driver as D
#use env as E
#use list as L
#use result as R

(* ============================================================
   The projects
   ============================================================ *)

(* text in the file at dir/relative, dir's directories made *)
fn put {st,sr:nat | st <= 524288; sr <= 524288} (t: !$D.test, dir: !$D.bytes, relative: string sr, text: string st): void = let
  val path = $D.join_string(t, dir, relative)
  val body = $D.bytes_of_string(text)
  val _ = $D.expect_step(t, "setup", $D.write_file(path, body, 420))
  val () = $D.bytes_free(body)
in $D.bytes_free(path) end

(* The directory <test directory>/<name>/<below> *)
fn directory {sn,sb:nat | sn <= 524288; sb <= 524288} (t: !$D.test, name: string sn, below: string sb): $D.bytes = let
  val dir = $D.test_path(t, name)
  val whole = $D.join_string(t, dir, below)
  val _ = $D.expect_step(t, "setup", $D.make_directories(whole))
  val () = $D.bytes_free(whole)
in dir end

(* The dependency all the projects with binaries have, in <test directory>/part: two modules *)
fn put_dependency (t: !$D.test): void = let
  val dir = directory(t, "part", "/src")
  val () = put(t, dir, "/bats.toml", "[package]\nname = \"part\"\nkind = \"lib\"\n")
  val () = put(t, dir, "/src/lib.bats", "#pub fun seven (): int\n\nimplement seven () = 7\n")
  val () = put(t, dir, "/src/more.bats", "#pub fun eight (): int\n\nimplement eight () = 8\n")
in $D.bytes_free(dir) end

(* A project with a native binary (tool), a wasm binary (web) and a module (own), whose bodies are given *)
fn put_project {sn,s1,s2,s3:nat | sn <= 524288; s1 <= 524288; s2 <= 524288; s3 <= 524288}
  (t: !$D.test, name: string sn, own: string s1, tool: string s2, web: string s3): void = let
  val dir = directory(t, name, "/src/bin")
  val () = put(t, dir, "/bats.toml",
    "[package]\nname = \"app\"\nkind = \"bin\"\n\n[dependencies]\n\"part\" = { path = \"../part\" }\n")
  val () = put(t, dir, "/src/own.bats", own)
  val () = put(t, dir, "/src/bin/tool.bats", tool)
  val () = put(t, dir, "/src/bin/web.bats", web)
in $D.bytes_free(dir) end

#define OWN "#pub fun one (): int\n\nimplement one () = 1\n"
#define TOOL "#target native\n#include \"share/atspre_staload.hats\"\n#use part as P\n\nimplement main0 () = println! (\"got \", $P.seven ())\n"
#define WEB "#target wasm binary\n#include \"share/atspre_staload.hats\"\n#use part as P\n\nimplement main0 () = let val _ = $P.seven () in () end\n"

(* A library of one module, or a native binary of a seed = true project *)
fn put_library (t: !$D.test): void = let
  val dir = directory(t, "library", "/src")
  val () = put(t, dir, "/bats.toml", "[package]\nname = \"library\"\nkind = \"lib\"\n")
  val () = put(t, dir, "/src/lib.bats", OWN)
in $D.bytes_free(dir) end

fn put_seed (t: !$D.test): void = let
  val dir = directory(t, "seed", "/src/bin")
  val () = put(t, dir, "/bats.toml", "[package]\nname = \"seed\"\nkind = \"bin\"\nseed = true\n")
  val () = put(t, dir, "/src/bin/seed.bats", "implement main0 () = println! (\"hello\")\n")
in $D.bytes_free(dir) end

(* ============================================================
   The stand-ins, and bats run with them
   ============================================================ *)

(* A program found on PATH, with the driver's own PATH and HOME *)
fn tool {sn:nat | sn <= 524288} (t: !$D.test, name: string sn): $D.command =
  $D.command_new(t, $D.bytes_of_string(name),
    $D.environment_pass(t, $D.environment_pass(t, $D.environment_empty(), "PATH"), "HOME"))

(* <test directory>/tools/<name>, a copy of the stand-in built beside this test *)
fn put_tool {sn:nat | sn <= 524288} (t: !$D.test, name: string sn): void = let
  val c = $D.command_argument_string(tool(t, "cp"), "dist/debug/stand_in")
  val r = $D.run(t, $D.command_directory($D.command_argument(c, $D.test_path(t, name)), $D.bytes_of_string(".")))
  val _ = $D.expect_ending(t, "setup", r, $D.ending_exit_is(0))
in $D.run_result_free(r) end

fn put_tools (t: !$D.test): void = let
  val () = $D.bytes_free(directory(t, "tools", ""))
  val () = put_tool(t, "tools/clang")
in put_tool(t, "tools/wasm-ld") end

(* The driver's own PATH; empty when there is none *)
fn own_path (): $D.bytes = let
  val name = $A.alloc<byte>(5)
  val () = $A.write_text(name, 0, $A.text_lit("PATH"), 4)
  val value = $A.alloc<byte>(65536)
  val k = (case+ $E.get_cstr(name, 5, value, 65536) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 65536] int k
  val () = $A.free<byte>(name)
in $D.bytes_mk(value, k) end

(* PATH: the stand-ins' directory, then the driver's own *)
fn tools_path (t: !$D.test): $D.bytes = let
  val tools = $D.test_path(t, "tools:")
  val own = own_path()
  val path = $D.join(t, tools, own)
  val () = $D.bytes_free(tools)
  val () = $D.bytes_free(own)
in path end

(* bats <command> in the project, the log of the calls empty before it *)
fn bats {sn:nat | sn <= 524288} (t: !$D.test, name: string sn): $D.command = let
  val log = $D.test_path(t, "calls.log")
  val none = $D.bytes_of_string("")
  val _ = $D.expect_step(t, "setup", $D.write_file(log, none, 420))
  val () = $D.bytes_free(none)
  val path = tools_path(t)
  val e = $D.environment_set(t, $D.environment_pass(t, $D.environment_empty(), "HOME"), "PATH", path)
  val () = $D.bytes_free(path)
  val e = $D.environment_set(t, e, "CALLS_LOG", log)
  val () = $D.bytes_free(log)
in $D.command_directory($D.command_new(t, $D.test_argument(t, 1), e), $D.test_path(t, name)) end

(* ============================================================
   What was called, and what was left
   ============================================================ *)

(* What the calls of a run are counted as: clang's preprocesses (-E), its compiles (-c) and the links of a binary in
   dist/, clang's and wasm-ld's. The stamp's questions are none of these: a version, a directory, and which linker
   clang runs, which it asks with a probe of its own (build/.bats_link_probe.c, removed after; keyword: stamp) *)
datatype calls = Preprocesses | Compiles | Links

(* The extended regular expression of the lines of the log that are one *)
fn pattern_of (c: calls): $D.bytes =
  case+ c of
  | Preprocesses() => $D.bytes_of_string("^clang .*-E ")
  | Compiles() => $D.bytes_of_string("^clang .*-c -o build/[^.]")
  | Links() => $D.bytes_of_string("^(wasm-ld .* -o |clang -o )dist/")

(* The number of such calls since the last bats is what grep -c prints *)
fn expect_count {sn:nat} (t: !$D.test, case_name: string sn, c: calls, count: $D.text_expected): void = let
  val g = $D.command_argument_string($D.command_argument_string(tool(t, "grep"), "-c"), "-E")
  val r = $D.run(t, $D.command_argument($D.command_argument(g, pattern_of(c)), $D.test_path(t, "calls.log")))
  val _ = $D.expect_stream(t, case_name, r, $D.stream_stdout(), count)
in $D.run_result_free(r) end

fn none (): $D.text_expected = $D.text_equal($D.bytes_of_string("0\n"))

fn expect_no_calls {sn:nat} (t: !$D.test, case_name: string sn): void = let
  val () = expect_count(t, case_name, Preprocesses(), none())
  val () = expect_count(t, case_name, Compiles(), none())
in expect_count(t, case_name, Links(), none()) end

(* No object, no preprocessed text (.i) and no key of an object under build/, and no file under dist/ *)
fn expect_no_objects {sn,sp:nat | sp <= 524288} (t: !$D.test, case_name: string sn, project: string sp): void = let
  fun words {n:nat} .<n>. (c: $D.command, xs: $L.list_vt($D.bytes, n)): $D.command =
    case+ xs of
    | ~$L.list_vt_nil() => c
    | ~$L.list_vt_cons(x, rest) => words($D.command_argument(c, x), rest)
  fn w {k:nat | k <= 524288} (s: string k): $D.bytes = $D.bytes_of_string(s)
  val c = words(tool(t, "find"), $L.list_vt_cons(w("build"), $L.list_vt_cons(w("dist"), $L.list_vt_cons(w("-type"),
    $L.list_vt_cons(w("f"), $L.list_vt_cons(w("("), $L.list_vt_cons(w("-name"), $L.list_vt_cons(w("*.o"),
    $L.list_vt_cons(w("-o"), $L.list_vt_cons(w("-name"), $L.list_vt_cons(w("*.o.key"), $L.list_vt_cons(w("-o"),
    $L.list_vt_cons(w("-name"), $L.list_vt_cons(w("*.i"), $L.list_vt_cons(w("-o"), $L.list_vt_cons(w("-path"),
    $L.list_vt_cons(w("dist/*"), $L.list_vt_cons(w(")"), $L.list_vt_nil()))))))))))))))))))
  val r = $D.run(t, $D.command_directory(c, $D.test_path(t, project)))
  val _ = $D.expect_ending(t, case_name, r, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, case_name, r, $D.stream_stdout(), $D.text_empty())
in $D.run_result_free(r) end

(* ============================================================
   The cases
   ============================================================ *)

(* A check of the project that passes, says so, and calls nothing *)
fn accepted {sn,sp,sm:nat | sp <= 524288; sm <= 524288}
  (t: !$D.test, case_name: string sn, project: string sp, message: string sm): void = let
  val r = $D.run(t, $D.command_argument_string(bats(t, project), "check"))
  val _ = $D.expect_ending(t, case_name, r, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, case_name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string(message)))
  val _ = $D.expect_stream(t, case_name, r, $D.stream_stderr(), $D.text_lacks($D.bytes_of_string("built ")))
  val () = $D.run_result_free(r)
in expect_no_calls(t, case_name) end

(* A check of the project that is refused with the message, and calls nothing *)
fn refused {sn,sp,sm:nat | sp <= 524288; sm <= 524288}
  (t: !$D.test, case_name: string sn, project: string sp, message: string sm): void = let
  val r = $D.run(t, $D.command_argument_string(bats(t, project), "check"))
  val _ = $D.expect_ending(t, case_name, r, $D.ending_exit_not_zero())
  val _ = $D.expect_stream(t, case_name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string(message)))
  val () = $D.run_result_free(r)
in expect_no_calls(t, case_name) end

(* A project whose check is refused with the message, twice: what failed is not taken for checked *)
fn refused_twice {sn,s1,s2,s3,sm:nat | sn <= 524288; s1 <= 524288; s2 <= 524288; s3 <= 524288; sm <= 524288}
  (t: !$D.test, name: string sn, own: string s1, native: string s2, web: string s3, message: string sm): void = let
  val () = put_project(t, name, own, native, web)
  val () = refused(t, name, name, message)
  val () = refused(t, name, name, message)
  val () = expect_no_objects(t, name, name)
in $D.case_ok(t, name) end

fn play (t: !$D.test): void = let
  val () = put_tools(t)
  val () = put_dependency(t)
  (* both, from nothing and unchanged *)
  val () = put_project(t, "both", OWN, TOOL, WEB)
  val () = accepted(t, "both, from nothing", "both", "check passed (binary)\n")
  val () = expect_no_objects(t, "both, from nothing", "both")
  val () = $D.case_ok(t, "both, from nothing")
  val () = accepted(t, "both, unchanged", "both", "check passed (binary)\n")
  val () = expect_no_objects(t, "both, unchanged", "both")
  val () = $D.case_ok(t, "both, unchanged")
  (* control: the same stand-ins see a build's calls *)
  val r = $D.run(t, $D.command_argument_string($D.command_argument_string($D.command_argument_string(
    bats(t, "both"), "build"), "--only"), "debug"))
  val _ = $D.expect_ending(t, "control", r, $D.ending_exit_is(0))
  val () = $D.run_result_free(r)
  val log = $D.test_path(t, "calls.log")
  val _ = $D.expect_file(t, "control", log, $D.text_has($D.bytes_of_string("clang -E -o build/src/own_dats.o.i ")))
  val _ = $D.expect_file(t, "control", log, $D.text_has($D.bytes_of_string("clang -c -o build/src/own_dats.o ")))
  val _ = $D.expect_file(t, "control", log, $D.text_has($D.bytes_of_string(" -c -o build/src/own_dats.wasm.o ")))
  val () = $D.bytes_free(log)
  val () = expect_count(t, "control", Links(), $D.text_equal($D.bytes_of_string("2\n")))
  val native = $D.test_path(t, "both/dist/debug/tool")
  val _ = $D.expect_path(t, "control", native, $D.path_file())
  val () = $D.bytes_free(native)
  val web = $D.test_path(t, "both/dist/debug/web.wasm")
  val _ = $D.expect_path(t, "control", web, $D.path_file())
  val () = $D.bytes_free(web)
  val () = $D.case_ok(t, "control")
  val () = accepted(t, "after-build", "both", "check passed (binary)\n")
  val () = $D.case_ok(t, "after-build")
  val () = put_library(t)
  val () = accepted(t, "library", "library", "check passed (library)\n")
  val () = expect_no_objects(t, "library", "library")
  val () = $D.case_ok(t, "library")
  val () = put_seed(t)
  val () = accepted(t, "seed", "seed", "check passed (binary)\n")
  val () = expect_no_objects(t, "seed", "seed")
  val log = $D.test_path(t, "calls.log")
  val _ = $D.expect_file(t, "seed", log, $D.text_has($D.bytes_of_string("clang -fsyntax-only ")))
  val () = $D.bytes_free(log)
  val () = $D.case_ok(t, "seed")
  (* what check refuses, it refuses still *)
  val () = refused_twice(t, "type-error-native", OWN,
    "#target native\n#include \"share/atspre_staload.hats\"\n\nimplement main0 () = let val x: int = \"one\" in println! (x) end\n",
    WEB, "src/bin/tool.bats: ")
  val () = refused_twice(t, "type-error-wasm", OWN, TOOL,
    "#target wasm binary\n#include \"share/atspre_staload.hats\"\n\nimplement main0 () = let val x: int = \"one\" in () end\n",
    "src/bin/web.bats: ")
  val () = refused_twice(t, "type-error-module", "#pub fun one (): int\n\nimplement one () = \"one\"\n", TOOL, WEB,
    "src/own.bats: ")
in refused_twice(t, "template-instance",
    "#include \"share/atspre_staload.hats\"\n#pub fn{a:t@ype} dispose (x: a): void\n\n#pub fn use_dispose (x: int): void\n\nimplement use_dispose (x) = dispose<int>(x)\n",
    TOOL, WEB, "error: template 'dispose' has no implementation for the instance dispose<") end

implement main0 () =
  case+ $D.test_start("check-compiles-nothing") of
  | ~$R.err(f) => let val () = $D.start_failure_say(f) in exit_void(1) end
  | ~$R.ok(t) => let
      val () = play(t)
      val status = $D.test_end(t)
    in exit_void(status) end
