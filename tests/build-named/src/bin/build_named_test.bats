(* bats build-named [--only debug|release] [--repository <dir>] (bats-lang/bats#669, keyword: build-named): in a
   checkout of bats at a commit P, one call leaves a compiler that the two compiler checks of a push accept for pin P:
   check-push's check 2 (the binary knows P: built with BATS_COMMIT=P, src/built.bats) and quire's pre-push check 3
   (bats.pin beside the binary reads "<P> <sha256 of the binary>"); it refuses a working tree that differs from P, a
   directory git names no commit in, and unknown arguments. build-named runs argv[0]: bats has no portable way to name
   its own binary (no /proc/self/exe). A test written in bats on the test driver (bats#760), run by
   tests/check-push/check.sh with the bats under test, the repository and the checkout of bats, all absolute:

    * arguments: an unknown profile is status 2 with the usage on stderr; a flag without its value is status 2;
    * a directory git names no commit in is status 1, said;
    * an untracked source is status 1, said, the file named; a changed tracked file is status 1; no bats.pin is left;
    * the seed made in the checkout, as check-push's fix line says (make -C bootstrap/c debug/bats), leaves git status
      empty under the checkout's own .gitignore; the build below then runs in that tree;
    * one call is status 0, stdout names the commit and the record, and --only debug records no release binary;
    * pre-push check 3: dist/debug/bats.pin is one line, "<P> <sha256 of dist/debug/bats>";
    * check-push check 2: the built binary passes check-push in an app pinned to P, and the bats under test (unnamed,
      or named for another commit) fails its check 2 there;
    * a second call is status 0 and leaves the same record and the same binary. *)
#include "share/atspre_staload.hats"

#use driver as D
#use result as R

#define USAGE "usage: bats build-named [--only debug|release] [--repository <dir>]"
#define CHECK_PUSH_OK "bats check-push: ok (locks, compiler, memory)\n"

fn word {sn:nat | sn <= 524288} (c: $D.command, s: string sn): $D.command = $D.command_argument_string(c, s)

(* The environment of a tool: exactly the driver's PATH and HOME *)
fn tool_environment (t: !$D.test): $D.environment =
  $D.environment_pass(t, $D.environment_pass(t, $D.environment_empty(), "PATH"), "HOME")

(* The environment of a bats: PATH, HOME, PATSHOME and TMPDIR, so no BATS_COMMIT, BATS_REPOSITORY,
   BATS_PATSOPT_MEM_MB or slot variable of the runner reaches it (check.sh's unset line) *)
fn bats_environment (t: !$D.test): $D.environment =
  $D.environment_pass(t, $D.environment_pass(t, tool_environment(t), "PATSHOME"), "TMPDIR")

fn tool {sn:nat | sn <= 524288} (t: !$D.test, name: string sn): $D.command =
  $D.command_new(t, $D.bytes_of_string(name), tool_environment(t))

(* git -c user.name=t -c user.email=t@example.com -C dir *)
fn git_in (t: !$D.test, dir: !$D.bytes): $D.command = let
  val c = word(word(word(word(tool(t, "git"), "-c"), "user.name=t"), "-c"), "user.email=t@example.com")
in $D.command_argument(word(c, "-C"), $D.bytes_copy(dir)) end

(* A setup command, which must exit 0 *)
fn step {sn:nat} (t: !$D.test, name: string sn, c: $D.command): void = let
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(0))
in $D.run_result_free(r) end

fn ending_zero (e: !$D.ending): bool =
  case+ e of
  | $D.ending_exited(status) => status = 0
  | $D.ending_signaled(_) => false
  | $D.ending_not_started(_) => false
  | $D.ending_directory_refused(_) => false
  | $D.ending_streams_not_made(_) => false
  | $D.ending_wait_failed(_) => false
  | $D.ending_wait_unexpected(_) => false

(* Whether the run exited 0 (a question, not a case: test -d) *)
fn exited_zero (r: !$D.run_result): bool = let
  val+ @$D.run_result_mk(_, _, e, _) = r
  val zero = ending_zero(e)
  prval () = fold@(r)
in zero end

fn stream_all (s: !$D.stream): $D.bytes =
  case+ s of
  | $D.stream_bytes(b) => $D.bytes_copy(b)
  | $D.stream_too_long() => $D.bytes_of_string("")
  | $D.stream_unreadable(_) => $D.bytes_of_string("")

(* All of the run's stdout *)
fn stdout_all (r: !$D.run_result): $D.bytes = let
  val+ @$D.run_result_mk(out, _, _, _) = r
  val all = stream_all(out)
  prval () = fold@(r)
in all end

(* The first line of the tool's stdout (git rev-parse HEAD), or empty when it did not exit 0 *)
fn tool_line {sn:nat} (t: !$D.test, name: string sn, c: $D.command): $D.bytes = let
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(0))
  val line = $D.stream_line(r, $D.stream_stdout())
  val () = $D.run_result_free(r)
in line end

(* The stream holds line as a whole line (grep -qxF) *)
fn has_line {sn:nat} (t: !$D.test, name: string sn, r: !$D.run_result, which: $D.stream_name, line: !$D.bytes): void = let
  val newline = $D.bytes_of_string("\n")
  val all = (case+ which of
    | $D.stream_stdout() => stdout_all(r)
    | $D.stream_stderr() => let
        val+ @$D.run_result_mk(_, err, _, _) = r
        val a = stream_all(err)
        prval () = fold@(r)
      in a end): $D.bytes
  val marked = $D.join(t, newline, all)
  val start = $D.join(t, newline, line)
  val needle = $D.join(t, start, newline)
  val () = (if $D.bytes_has(marked, needle) then () else let
      val () = $D.test_fail(t, name, "a whole line is not in the stream:")
      val () = $D.bytes_print(line)
    in print_newline() end)
  val () = $D.bytes_free(needle)
  val () = $D.bytes_free(start)
  val () = $D.bytes_free(marked)
  val () = $D.bytes_free(all)
in $D.bytes_free(newline) end

fn has {sn:nat}{xn:nat | xn <= 524288} (t: !$D.test, name: string sn, r: !$D.run_result, which: $D.stream_name, text: string xn): void = let
  val _ = $D.expect_stream(t, name, r, which, $D.text_has($D.bytes_of_string(text)))
in end

(* bats build-named in dir *)
fn named (t: !$D.test, dir: !$D.bytes): $D.command =
  word($D.command_directory($D.command_new(t, $D.test_argument(t, 1), bats_environment(t)), $D.bytes_copy(dir)), "build-named")

(* --repository <the repository> *)
fn repository (t: !$D.test, c: $D.command): $D.command = $D.command_argument(word(c, "--repository"), $D.test_argument(t, 2))

(* bats build-named --only debug --repository <the repository> in dir *)
fn named_debug (t: !$D.test, dir: !$D.bytes): $D.command = repository(t, word(word(named(t, dir), "--only"), "debug"))

fn passing (t: !$D.test): bool = case+ $D.test_verdict(t) of
  | $D.verdict_passed() => true
  | $D.verdict_failed() => false

(* sha256sum <path>: "<sha256>  <path>\n" *)
fn sha256_of (t: !$D.test, path: !$D.bytes): $D.bytes = let
  val r = $D.run(t, $D.command_argument(tool(t, "sha256sum"), $D.bytes_copy(path)))
  val _ = $D.expect_ending(t, "sha256sum", r, $D.ending_exit_is(0))
  val all = stdout_all(r)
  val () = $D.run_result_free(r)
in all end

(* ============================================================
   The checkout of bats at a commit P
   ============================================================ *)

(* <the checkout>/<rel> copied into dir with cp -R (a tool used as it is) *)
fn copy_in {rn:nat | rn <= 524288} (t: !$D.test, rel: string rn, dir: !$D.bytes): void = let
  val project = $D.test_argument(t, 3)
  val from = $D.join_string(t, project, rel)
  val () = step(t, rel, $D.command_argument($D.command_argument(word(tool(t, "cp"), "-R"), from), $D.bytes_copy(dir)))
in $D.bytes_free(project) end

(* The same, only when the checkout has that directory (build/ and bats_modules/, which make the build warm) *)
fn copy_if_there {rn:nat | rn <= 524288} (t: !$D.test, rel: string rn, dir: !$D.bytes): void = let
  val project = $D.test_argument(t, 3)
  val from = $D.join_string(t, project, rel)
  val r = $D.run(t, $D.command_argument(word(tool(t, "test"), "-d"), $D.bytes_copy(from)))
  val there = exited_zero(r)
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(project)
in
  if there then step(t, rel, $D.command_argument($D.command_argument(word(tool(t, "cp"), "-R"), from), $D.bytes_copy(dir)))
  else $D.bytes_free(from)
end

(* A file of the checkout: src/<rel> holds text *)
fn plant {rn:nat | rn <= 524288}{xn:nat | xn <= 524288} (t: !$D.test, src: !$D.bytes, rel: string rn, text: string xn): void = let
  val path = $D.join_string(t, src, rel)
  val held = $D.bytes_of_string(text)
  val _ = $D.expect_step(t, rel, $D.write_file(path, held, 420))
  val () = $D.bytes_free(held)
in $D.bytes_free(path) end

(* bootstrap/c of the checkout: its own Makefile over four one-line C files, one in each place the seed has them (the
   entry, the runtime, a module, a package's module), so make writes the names it writes for the seed, in no time *)
fn plant_seed (t: !$D.test, src: !$D.bytes): void = let
  val modules = $D.join_string(t, src, "/bootstrap/c/bats_modules/pkg/src")
  val _ = $D.expect_step(t, "bootstrap/c", $D.make_directories(modules))
  val () = $D.bytes_free(modules)
  val own = $D.join_string(t, src, "/bootstrap/c/src")
  val _ = $D.expect_step(t, "bootstrap/c", $D.make_directories(own))
  val () = $D.bytes_free(own)
  val seed = $D.join_string(t, src, "/bootstrap/c")
  val () = copy_in(t, "/bootstrap/c/Makefile", seed)
  val () = $D.bytes_free(seed)
  val () = plant(t, src, "/bootstrap/c/_bats_native_runtime.h", "extern int runtime_part;\n")
  val () = plant(t, src, "/bootstrap/c/_bats_native_runtime.c", "int runtime_part;\n")
  val () = plant(t, src, "/bootstrap/c/_bats_entry_bats_dats.c", "int main(void) { return 0; }\n")
  val () = plant(t, src, "/bootstrap/c/src/own_dats.c", "int own_part;\n")
in plant(t, src, "/bootstrap/c/bats_modules/pkg/src/lib_dats.c", "int package_part;\n") end

(* The commit P of the checkout made in src, with the .gitignore of the checkout of bats under test *)
fn checkout (t: !$D.test, src: !$D.bytes): $D.bytes = let
  val _ = $D.expect_step(t, "checkout", $D.make_directories(src))
  val () = copy_in(t, "/bats.toml", src)
  val () = copy_in(t, "/bats.lock", src)
  val () = copy_in(t, "/src", src)
  val () = copy_if_there(t, "/build", src)
  val () = copy_if_there(t, "/bats_modules", src)
  val () = copy_in(t, "/.gitignore", src)
  val () = plant_seed(t, src)
  val () = step(t, "git init", word(word(word(word(git_in(t, src), "init"), "-q"), "-b"), "main"))
  val () = step(t, "git add", word(word(git_in(t, src), "add"), "-A"))
  val () = step(t, "git commit", word(word(word(word(git_in(t, src), "commit"), "-q"), "-m"), "source"))
in tool_line(t, "git rev-parse", word(word(git_in(t, src), "rev-parse"), "HEAD")) end

(* ============================================================
   The cases
   ============================================================ *)

(* Refusals, before anything is built *)
fn play_refusals (t: !$D.test, src: !$D.bytes): void = let
  val r = $D.run(t, repository(t, word(word(named(t, src), "--only"), "nightly")))
  val _ = $D.expect_ending(t, "an unknown profile", r, $D.ending_exit_is(2))
  val () = has(t, "an unknown profile", r, $D.stream_stderr(), USAGE)
  val () = $D.run_result_free(r)
  val r = $D.run(t, word(named(t, src), "--repository"))
  val _ = $D.expect_ending(t, "a flag without its value", r, $D.ending_exit_is(2))
  val () = $D.run_result_free(r)
  val () = $D.case_ok(t, "arguments")

  val no_git = $D.test_path(t, "no-git")
  val _ = $D.expect_step(t, "no-git", $D.make_directories(no_git))
  val r = $D.run(t, named_debug(t, no_git))
  val _ = $D.expect_ending(t, "no git checkout", r, $D.ending_exit_is(1))
  val () = has(t, "no git checkout", r, $D.stream_stderr(), "git names no checked-out commit here")
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(no_git)
  val () = $D.case_ok(t, "a directory git names no commit in is refused")

  val stray = $D.join_string(t, src, "/src/stray.bats")
  val text = $D.bytes_of_string("(* not committed *)\n")
  val _ = $D.expect_step(t, "an untracked source", $D.write_file(stray, text, 420))
  val () = $D.bytes_free(text)
  val r = $D.run(t, named_debug(t, src))
  val _ = $D.expect_ending(t, "an untracked source", r, $D.ending_exit_is(1))
  val () = has(t, "an untracked source", r, $D.stream_stderr(), "the working tree differs from the checked-out commit")
  val () = has(t, "an untracked source", r, $D.stream_stderr(), "src/stray.bats")
  val () = $D.run_result_free(r)
  val _ = $D.expect_step(t, "an untracked source", $D.remove_tree(stray))
  val () = $D.bytes_free(stray)

  (* bats.toml with a newline more *)
  val toml = $D.join_string(t, src, "/bats.toml")
  val r = $D.run(t, $D.command_argument(tool(t, "cat"), $D.bytes_copy(toml)))
  val _ = $D.expect_ending(t, "a changed tracked file", r, $D.ending_exit_is(0))
  val before = stdout_all(r)
  val () = $D.run_result_free(r)
  val changed = $D.join_string(t, before, "\n")
  val _ = $D.expect_step(t, "a changed tracked file", $D.write_file(toml, changed, 420))
  val () = $D.bytes_free(changed)
  val () = $D.bytes_free(before)
  val () = $D.bytes_free(toml)
  val r = $D.run(t, named_debug(t, src))
  val _ = $D.expect_ending(t, "a changed tracked file", r, $D.ending_exit_is(1))
  val () = $D.run_result_free(r)
  val () = step(t, "git checkout", word(word(word(word(git_in(t, src), "checkout"), "-q"), "--"), "bats.toml"))
  val record = $D.join_string(t, src, "/dist/debug/bats.pin")
  val _ = $D.expect_path(t, "a refused build left a record", record, $D.path_absent())
  val () = $D.bytes_free(record)
in $D.case_ok(t, "a working tree that differs from the commit is refused, and nothing is recorded") end

(* The seed made in the checkout, the step check-push's fix line puts before build-named (and make's release build):
   git status lists nothing, so build-named takes the tree as the commit's (keyword: build-named) *)
fn play_seed (t: !$D.test, src: !$D.bytes): void = let
  val seed = $D.join_string(t, src, "/bootstrap/c")
  val () = step(t, "make -C bootstrap/c debug/bats", word($D.command_argument(word(tool(t, "make"), "-C"), $D.bytes_copy(seed)), "debug/bats"))
  val () = step(t, "make -C bootstrap/c release/bats", word($D.command_argument(word(tool(t, "make"), "-C"), $D.bytes_copy(seed)), "release/bats"))
  val made = $D.join_string(t, seed, "/debug/bats")
  val _ = $D.expect_path(t, "make left no bootstrap/c/debug/bats", made, $D.path_file())
  val () = $D.bytes_free(made)
  val made = $D.join_string(t, seed, "/bats_modules/pkg/src/lib_dats_debug.o")
  val _ = $D.expect_path(t, "make left no object of a package's module", made, $D.path_file())
  val () = $D.bytes_free(made)
  val () = $D.bytes_free(seed)
  val r = $D.run(t, word(word(git_in(t, src), "status"), "--porcelain"))
  val _ = $D.expect_ending(t, "git status after make", r, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, "git status lists what make wrote in bootstrap/c", r, $D.stream_stdout(), $D.text_empty())
  val () = $D.run_result_free(r)
in $D.case_ok(t, "the seed made in bootstrap/c leaves the working tree the commit's") end

(* The build: one call *)
fn play_build (t: !$D.test, src: !$D.bytes, commit: !$D.bytes): void = let
  val r = $D.run(t, named_debug(t, src))
  val _ = $D.expect_ending(t, "build-named", r, $D.ending_exit_is(0))
  val built = $D.bytes_of_string("bats build-named: built from ")
  val line = $D.join(t, built, commit)
  val () = has_line(t, "stdout does not name the commit", r, $D.stream_stdout(), line)
  val () = $D.bytes_free(line)
  val () = $D.bytes_free(built)
  val line = $D.bytes_of_string("bats build-named: dist/debug/bats.pin records the build")
  val () = has_line(t, "stdout does not name the record", r, $D.stream_stdout(), line)
  val () = $D.bytes_free(line)
  val () = $D.run_result_free(r)
  val release = $D.join_string(t, src, "/dist/release/bats.pin")
  val _ = $D.expect_path(t, "--only debug recorded a release binary", release, $D.path_absent())
  val () = $D.bytes_free(release)
in $D.case_ok(t, "one call builds the compiler of the commit") end

(* quire's pre-push check 3 (tests/static/lints/src/bin/pre_push.bats): bats.pin beside the binary is one line, "<commit>
   <sha256>", the sha256 the binary's and the commit the pin. It is compared through sha256sum's line "<sha256>
   <path>": "<commit> " then that line is "<the record's line>  <path>" exactly when the record names both *)
fn play_record (t: !$D.test, binary: !$D.bytes, record: !$D.bytes, commit: !$D.bytes): void = let
  val _ = $D.expect_path(t, "no bats.pin beside the binary", record, $D.path_file())
  val r = $D.run(t, $D.command_argument(tool(t, "cat"), $D.bytes_copy(record)))
  val _ = $D.expect_ending(t, "bats.pin", r, $D.ending_exit_is(0))
  val line = $D.stream_line(r, $D.stream_stdout())
  val () = $D.run_result_free(r)
  val one = $D.join_string(t, line, "\n")
  val _ = $D.expect_file(t, "bats.pin is not one line", record, $D.text_equal(one))
  val summed = sha256_of(t, binary)
  val head = $D.join_string(t, commit, " ")
  val wanted = $D.join(t, head, summed)
  val kept = $D.join_string(t, line, "  ")
  val path = $D.join(t, kept, binary)
  val said = $D.join_string(t, path, "\n")
  val () = (if $D.bytes_equal(wanted, said) then () else let
      val () = $D.test_fail(t, "bats.pin", "is not \"<the pin> <sha256 of the binary>\": it is")
      val () = $D.bytes_print(line)
      val () = print! ("\nand the pin and sha256sum are\n")
    in $D.bytes_print(wanted) end)
  val () = $D.bytes_free(said)
  val () = $D.bytes_free(path)
  val () = $D.bytes_free(kept)
  val () = $D.bytes_free(wanted)
  val () = $D.bytes_free(head)
  val () = $D.bytes_free(summed)
  val () = $D.bytes_free(line)
in $D.case_ok(t, "pre-push check 3: bats.pin beside the binary names the commit and its sha256") end

(* bats check-push --repository <pkg> in app, run by the program, with BATS_PATSOPT_MEM_MB=4096 *)
fn check_push (t: !$D.test, program: $D.bytes, app: !$D.bytes, pkg: !$D.bytes): $D.run_result = let
  val memory = $D.bytes_of_string("4096")
  val e = $D.environment_set(t, bats_environment(t), "BATS_PATSOPT_MEM_MB", memory)
  val () = $D.bytes_free(memory)
  val c = word($D.command_directory($D.command_new(t, program, e), $D.bytes_copy(app)), "check-push")
in $D.run(t, $D.command_argument(word(c, "--repository"), $D.bytes_copy(pkg))) end

(* check-push's check 2: the binary knows it is built from P (with checks 1 and 3 passing around it) *)
fn play_check_push (t: !$D.test, binary: !$D.bytes, commit: !$D.bytes): void = let
  val pkg = $D.test_path(t, "package-repository")
  val _ = $D.expect_step(t, "package-repository", $D.make_directories(pkg))
  val () = step(t, "git init", word(word(word(word(git_in(t, pkg), "init"), "-q"), "-b"), "main"))
  val () = step(t, "git commit", word(word(word(word(word(git_in(t, pkg), "commit"), "-q"), "--allow-empty"), "-m"), "empty"))
  val pkg_head = tool_line(t, "git rev-parse", word(word(git_in(t, pkg), "rev-parse"), "HEAD"))
  val app = $D.test_path(t, "app")
  val github = $D.join_string(t, app, "/.github")
  val _ = $D.expect_step(t, "app", $D.make_directories(github))
  val () = step(t, "git init", word(word(word(word(git_in(t, app), "init"), "-q"), "-b"), "main"))
  val version = $D.join_string(t, github, "/repository-version")
  val text = $D.join_string(t, pkg_head, "\n")
  val _ = $D.expect_step(t, "repository-version", $D.write_file(version, text, 420))
  val () = $D.bytes_free(text)
  val () = $D.bytes_free(version)
  val version = $D.join_string(t, github, "/bats-version")
  val text = $D.join_string(t, commit, "\n")
  val _ = $D.expect_step(t, "bats-version", $D.write_file(version, text, 420))
  val () = $D.bytes_free(text)
  val () = $D.bytes_free(version)
  val () = step(t, "git add", word(word(git_in(t, app), "add"), "-A"))
  val () = step(t, "git commit", word(word(word(word(git_in(t, app), "commit"), "-q"), "-m"), "app"))

  val r = check_push(t, $D.bytes_copy(binary), app, pkg)
  val _ = $D.expect_ending(t, "check-push with the named compiler", r, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, "check-push: not the all-good line", r, $D.stream_stdout(), $D.text_equal($D.bytes_of_string(CHECK_PUSH_OK)))
  val () = $D.run_result_free(r)
  (* the control: the compiler that ran build-named (unnamed, or named for another commit) fails check 2 in the same app *)
  val r = check_push(t, $D.test_argument(t, 1), app, pkg)
  val _ = $D.expect_ending(t, "the unnamed compiler passed check 2", r, $D.ending_exit_not_zero())
  val () = has(t, "the unnamed compiler did not fail check 2", r, $D.stream_stderr(), "bats check-push: check 2 (compiler) failed")
  (* the fix it prints is the recipe the cases above follow *)
  val () = has(t, "the fix is not the recipe", r, $D.stream_stderr(), "make -C bootstrap/c debug/bats, then bootstrap/c/debug/bats build-named --only debug --repository <dir>")
  val () = $D.run_result_free(r)
  val () = $D.bytes_free(github)
  val () = $D.bytes_free(app)
  val () = $D.bytes_free(pkg_head)
  val () = $D.bytes_free(pkg)
in $D.case_ok(t, "check-push check 2: the built binary knows its commit") end

(* A second call of an unchanged checkout records the same *)
fn play_again (t: !$D.test, src: !$D.bytes, binary: !$D.bytes, record: !$D.bytes): void = let
  val r = $D.run(t, $D.command_argument(tool(t, "cat"), $D.bytes_copy(record)))
  val before = stdout_all(r)
  val () = $D.run_result_free(r)
  val summed = sha256_of(t, binary)
  val r = $D.run(t, named_debug(t, src))
  val _ = $D.expect_ending(t, "the second build-named", r, $D.ending_exit_is(0))
  val () = $D.run_result_free(r)
  val _ = $D.expect_file(t, "the second call recorded another line", record, $D.text_equal(before))
  val again = sha256_of(t, binary)
  val () = (if $D.bytes_equal(summed, again) then () else $D.test_fail(t, "the second call left another binary", "its sha256 changed"))
  val () = $D.bytes_free(again)
  val () = $D.bytes_free(summed)
in $D.case_ok(t, "a second call keeps the record") end

(* Every case, stopping at the first that fails, as check.sh did *)
fn play (t: !$D.test): void = let
  val src = $D.test_path(t, "bats-src")
  val commit = checkout(t, src)
  val binary = $D.join_string(t, src, "/dist/debug/bats")
  val record = $D.join_string(t, src, "/dist/debug/bats.pin")
  val () = (if passing(t) then play_refusals(t, src) else ())
  val () = (if passing(t) then play_seed(t, src) else ())
  val () = (if passing(t) then play_build(t, src, commit) else ())
  val () = (if passing(t) then play_record(t, binary, record, commit) else ())
  val () = (if passing(t) then play_check_push(t, binary, commit) else ())
  val () = (if passing(t) then play_again(t, src, binary, record) else ())
  val () = $D.bytes_free(record)
  val () = $D.bytes_free(binary)
  val () = $D.bytes_free(commit)
in $D.bytes_free(src) end

implement main0 () =
  case+ $D.test_start("build-named") of
  | ~$R.err(f) => let val () = $D.start_failure_say(f) in exit_void(1) end
  | ~$R.ok(t) => let
      val () = play(t)
      val status = $D.test_end(t)
    in exit_void(status) end
