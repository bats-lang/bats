(* bats fixtures <dir> --changed-since <rev> (bats-lang/bats#582, keyword: changed-since): prints what
   --list-affected prints for the paths `git diff --name-only <rev>` lists and the untracked ones, run in the
   project's directory. A test written in bats on the test driver (bats#760), run by tests/fixtures/check.sh
   with the bats under test as its argument.

    * a changed tracked module lists the fixture put into it, as --list-affected of its path does;
    * a deleted path (a reject's expect, which its memo key does not hold) lists its fixture;
    * an untracked path (the same expect, never added) lists its fixture;
    * a deleted tracked module, and an untracked module (one the last commit no longer holds while it stays in
      the working tree), list the fixtures that read it;
    * a staged rename lists the fixtures of the old path and of the new one (--no-renames);
    * a project in a subdirectory of the repository is read by its own paths, and a change outside it lists
      nothing (--relative);
    * no change lists nothing;
    * a listing of more than 524288 bytes, whether the untracked paths alone or the changed and the untracked
      together, is a failure (status 1) with the message and no member listed;
    * an unknown revision, and a project in no repository, are a failure (status 1) with git's reason and no
      member listed, never an empty list;
    * --bless, --prune and --list-affected are usage errors with it (status 2), so are a revision that starts
      with - or is missing, and a word after it. *)
#include "share/atspre_staload.hats"

#use array as A
#use driver as D
#use result as R

#define LIB "#include \"share/atspre_staload.hats\"\n\n#pub stadef limit = 1\n\n#pub fn f (x: int): int\n\nimplement f (x) = x + 1\n\n(* end *)\n"
#define OTHER "#include \"share/atspre_staload.hats\"\nstaload \"lib.sats\"\n\n#pub fn one (): int(limit)\n\nimplement one () = 1\n\n(* end *)\n"
#define OTHER_CHANGED "#include \"share/atspre_staload.hats\"\nstaload \"lib.sats\"\n\n#pub fn one (): int(limit)\n\nimplement one () = 1\n\n(* end *)\n(* changed *)\n"
#define THIRD "#include \"share/atspre_staload.hats\"\n\n#pub fn three (): int\n\nimplement three () = 3\n\n(* end *)\n"

(* ============================================================
   The project: planted, and a git repository
   ============================================================ *)

(* text written to <root><rel> *)
fn plant {rn,tn:nat | rn <= 524288; tn <= 524288} (t: !$D.test, root: !$D.bytes, rel: string rn, text: string tn): void = let
  val path = $D.join_string(t, root, rel)
  val contents = $D.bytes_of_string(text)
  val _ = $D.expect_step(t, rel, $D.write_file(path, contents, 420))
  val () = $D.bytes_free(contents)
in $D.bytes_free(path) end

(* The directory <root><rel> and its parents *)
fn made {rn:nat | rn <= 524288} (t: !$D.test, root: !$D.bytes, rel: string rn): void = let
  val path = $D.join_string(t, root, rel)
  val _ = $D.expect_step(t, rel, $D.make_directories(path))
in $D.bytes_free(path) end

(* <root><rel> removed *)
fn removed {rn:nat | rn <= 524288} (t: !$D.test, root: !$D.bytes, rel: string rn): void = let
  val path = $D.join_string(t, root, rel)
  val _ = $D.expect_step(t, rel, $D.remove_tree(path))
in $D.bytes_free(path) end

(* The project fx at root: three modules, and three fixtures (accept/reads-lib reads src/other.bats, accept/alone
   and reject/bad src/third.bats; reject/bad's expect is wrong on purpose); stray: accept/alone holds an expect *)
fn plant_project (t: !$D.test, root: !$D.bytes, stray: bool): void = let
  val () = made(t, root, "/src")
  val () = made(t, root, "/fx/accept/reads-lib")
  val () = made(t, root, "/fx/accept/alone")
  val () = made(t, root, "/fx/reject/bad")
  val () = plant(t, root, "/bats.toml", "[package]\nname = \"fx\"\nkind = \"lib\"\n")
  val () = plant(t, root, "/src/lib.bats", LIB)
  val () = plant(t, root, "/src/other.bats", OTHER)
  val () = plant(t, root, "/src/third.bats", THIRD)
  val () = plant(t, root, "/.gitignore", "build/\nbats_modules/\n")
  val () = plant(t, root, "/fx/accept/reads-lib/file", "src/other.bats\n")
  val () = plant(t, root, "/fx/accept/reads-lib/before", "(* end *)\n")
  val () = plant(t, root, "/fx/accept/reads-lib/snippet.bats", "fn g (x: int): int = x\n")
  val () = plant(t, root, "/fx/accept/alone/file", "src/third.bats\n")
  val () = plant(t, root, "/fx/accept/alone/before", "(* end *)\n")
  val () = plant(t, root, "/fx/accept/alone/snippet.bats", "fn g (x: int): int = x\n")
  val () = plant(t, root, "/fx/reject/bad/file", "src/third.bats\n")
  val () = plant(t, root, "/fx/reject/bad/before", "(* end *)\n")
  val () = plant(t, root, "/fx/reject/bad/snippet.bats", "fn h (x: int): int = case+ x of 0 => 1\n")
  val () = plant(t, root, "/fx/reject/bad/expect", "function h\nline 1\nstale\n")
in if stray then plant(t, root, "/fx/accept/alone/expect", "stray\n") else () end

(* git in dir, with the driver's PATH and HOME and a committer of its own *)
fn git_in (t: !$D.test, dir: !$D.bytes): $D.command = let
  val e = $D.environment_pass(t, $D.environment_pass(t, $D.environment_empty(), "PATH"), "HOME")
  val c = $D.command_new(t, $D.bytes_of_string("git"), e)
  val c = $D.command_argument_string(c, "-c")
  val c = $D.command_argument_string(c, "user.name=t")
  val c = $D.command_argument_string(c, "-c")
  val c = $D.command_argument_string(c, "user.email=t@t")
  val c = $D.command_argument_string(c, "-c")
  val c = $D.command_argument_string(c, "commit.gpgsign=false")
in $D.command_directory(c, $D.bytes_copy(dir)) end

fn word {sn:nat | sn <= 524288} (c: $D.command, s: string sn): $D.command = $D.command_argument_string(c, s)

(* A git command that must succeed *)
fn git_done {sn:nat} (t: !$D.test, name: string sn, c: $D.command): void = let
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(0))
in $D.run_result_free(r) end

(* git init, add -A and commit in dir *)
fn git_base (t: !$D.test, dir: !$D.bytes): void = let
  val () = git_done(t, "git init", word(word(git_in(t, dir), "init"), "-q"))
  val () = git_done(t, "git add", word(word(git_in(t, dir), "add"), "-A"))
in git_done(t, "git commit", word(word(word(word(git_in(t, dir), "commit"), "-q"), "-m"), "base")) end

fn git_commit {sn:nat | sn <= 524288} (t: !$D.test, dir: !$D.bytes, message: string sn): void =
  git_done(t, message, word(word(word(word(git_in(t, dir), "commit"), "-q"), "-m"), message))

(* ============================================================
   bats fixtures in a project, and what it must answer
   ============================================================ *)

(* The environment of the bats under test: exactly the driver's PATH, HOME and PATSHOME and TMPDIR in the test's
   directory (no BATS_CACHE_DIR, BATS_COMMIT, BATS_COLD, BATS_MEMO_DIR, XDG_CACHE_HOME, GIT_DIR or GIT_WORK_TREE) *)
fn bats_environment (t: !$D.test): $D.environment = let
  val e = $D.environment_pass(t, $D.environment_empty(), "PATH")
  val e = $D.environment_pass(t, e, "HOME")
  val e = $D.environment_pass(t, e, "PATSHOME")
  val tmp = $D.test_path(t, "tmp")
  val e = $D.environment_set(t, e, "TMPDIR", tmp)
  val () = $D.bytes_free(tmp)
in e end

(* bats fixtures fx --memo <memo> --work <work>, in dir *)
fn fixtures_with {wn:nat | wn <= 524288} (t: !$D.test, dir: !$D.bytes, work: string wn, e: $D.environment): $D.command = let
  val c = $D.command_new(t, $D.test_argument(t, 1), e)
  val c = word(word(c, "fixtures"), "fx")
  val c = $D.command_argument($D.command_argument_string(c, "--memo"), $D.test_path(t, "memo"))
  val c = $D.command_argument($D.command_argument_string(c, "--work"), $D.test_path(t, work))
in $D.command_directory(c, $D.bytes_copy(dir)) end

fn fixtures_in (t: !$D.test, dir: !$D.bytes): $D.command = fixtures_with(t, dir, "work", bats_environment(t))

fn since_head (t: !$D.test, dir: !$D.bytes): $D.command = word(word(fixtures_in(t, dir), "--changed-since"), "HEAD")

fn affected (t: !$D.test, dir: !$D.bytes): $D.command = word(fixtures_in(t, dir), "--list-affected")

(* Status 0, stdout exactly want, nothing on stderr: used for --changed-since, and for --list-affected of the
   same paths, so the two print the same *)
fn listed {sn:nat}{wn:nat | wn <= 524288} (t: !$D.test, name: string sn, want: string wn, c: $D.command): void = let
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, name, r, $D.stream_stdout(), $D.text_equal($D.bytes_of_string(want)))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_empty())
  val () = $D.run_result_free(r)
in $D.case_ok(t, name) end

(* No member listed on stdout, nor at a line start on stderr *)
fn none_listed {sn:nat} (t: !$D.test, name: string sn, r: !$D.run_result): void = let
  val _ = $D.expect_stream(t, name, r, $D.stream_stdout(), $D.text_lacks($D.bytes_of_string("accept/")))
  val _ = $D.expect_stream(t, name, r, $D.stream_stdout(), $D.text_lacks($D.bytes_of_string("reject/")))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_lacks($D.bytes_of_string("\naccept/")))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_lacks($D.bytes_of_string("\nreject/")))
in end

(* Status 1, git's reason and bats's said, no member listed *)
fn failed {sn:nat}{yn:nat | yn <= 524288} (t: !$D.test, name: string sn, why: string yn, c: $D.command): void = let
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(1))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string(why)))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string("the changed paths are not known")))
  val () = none_listed(t, name, r)
  val () = $D.run_result_free(r)
in $D.case_ok(t, name) end

(* Status 1, the text said, no member listed *)
fn too_long {sn:nat}{xn:nat | xn <= 524288} (t: !$D.test, name: string sn, text: string xn, dir: !$D.bytes): void = let
  val r = $D.run(t, since_head(t, dir))
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(1))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string(text)))
  val () = none_listed(t, name, r)
  val () = $D.run_result_free(r)
in $D.case_ok(t, name) end

(* Status 2, the text said *)
fn usage {sn:nat}{xn:nat | xn <= 524288} (t: !$D.test, name: string sn, text: string xn, c: $D.command): void = let
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(2))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string(text)))
  val () = $D.run_result_free(r)
in $D.case_ok(t, name) end

(* ============================================================
   Many files with long names
   ============================================================ *)

(* The decimal digits of number, the last at position p, down to position 2 *)
fun put_digits {l:agz}{p:nat | p < 202} .<p>. (a: !$A.arr(byte, l, 202), p: int p, number: int): void =
  if p < 2 then ()
  else let val () = $A.set<byte>(a, p, int2byte0(48 + number % 10)) in put_digits(a, p - 1, number / 10) end

(* "/" then the letter then number in 200 digits, zeros first (printf's %0200d) *)
fn long_name (letter: int, number: int): $D.bytes = let
  val a = $A.alloc<byte>(202)
  val () = $A.set<byte>(a, 0, int2byte0(47))
  val () = $A.set<byte>(a, 1, int2byte0(letter))
  val () = put_digits(a, 201, number)
in $D.bytes_mk(a, 202) end

(* Files 1 to n named by the letter in dir, each holding text *)
fun long_files {n:nat}{i:nat | i <= n} .<n - i>.
  (t: !$D.test, dir: !$D.bytes, letter: int, text: !$D.bytes, n: int n, i: int i): void =
  if i >= n then ()
  else let
    val name = long_name(letter, i + 1)
    val path = $D.join(t, dir, name)
    val written = $D.expect_step(t, "a file of many", $D.write_file(path, text, 420))
    val () = $D.bytes_free(name)
    val () = $D.bytes_free(path)
  in if written then long_files(t, dir, letter, text, n, i + 1) else () end

(* ============================================================
   The cases
   ============================================================ *)

(* The project is a repository whose one commit holds everything but reject/bad's expect *)
fn play_project (t: !$D.test, p: !$D.bytes): void = let
  val () = plant_project(t, p, false)
  val () = git_done(t, "git init", word(word(git_in(t, p), "init"), "-q"))
  val () = git_done(t, "git add", word(word(git_in(t, p), "add"), "-A"))
  val () = git_done(t, "git rm", word(word(word(word(git_in(t, p), "rm"), "-q"), "--cached"), "fx/reject/bad/expect"))
  val () = git_commit(t, p, "base")
  (* the memo is filled by a run of the fixtures (reject/bad's expect is wrong on purpose: its entry is kept all the same) *)
  val r = $D.run(t, fixtures_in(t, p))
  val _ = $D.expect_stream(t, "fill", r, $D.stream_stdout(), $D.text_has($D.bytes_of_string("ok   accept/reads-lib")))
  val () = $D.run_result_free(r)
  val () = $D.case_ok(t, "fill")
  (* an untracked path: reject/bad's expect, never added *)
  val () = listed(t, "untracked", "reject/bad\n", since_head(t, p))
  val () = listed(t, "untracked same", "reject/bad\n", word(affected(t, p), "fx/reject/bad/expect"))
  val () = listed(t, "untracked-control", "", affected(t, p))
  (* no change: the expect committed, nothing is listed *)
  val () = git_done(t, "git add", word(word(git_in(t, p), "add"), "fx/reject/bad/expect"))
  val () = git_commit(t, p, "expect")
  val () = listed(t, "none", "", since_head(t, p))
  (* a deleted path: the expect removed from the working tree *)
  val () = removed(t, p, "/fx/reject/bad/expect")
  val () = listed(t, "deleted", "reject/bad\n", since_head(t, p))
  val () = listed(t, "deleted same", "reject/bad\n", word(affected(t, p), "fx/reject/bad/expect"))
  val () = git_done(t, "git checkout", word(word(word(git_in(t, p), "checkout"), "--"), "fx/reject/bad/expect"))
  (* a changed tracked module *)
  val () = plant(t, p, "/src/other.bats", OTHER_CHANGED)
  val () = listed(t, "module", "accept/reads-lib\n", since_head(t, p))
  val () = listed(t, "module same", "accept/reads-lib\n", word(affected(t, p), "src/other.bats"))
  (* a revision before the change: the same, from the base commit *)
  val () = listed(t, "module-base", "accept/reads-lib\nreject/bad\n", word(word(fixtures_in(t, p), "--changed-since"), "HEAD~1"))
  val () = listed(t, "module-base same", "accept/reads-lib\nreject/bad\n",
    word(word(affected(t, p), "src/other.bats"), "fx/reject/bad/expect"))
  val () = git_done(t, "git checkout", word(word(word(git_in(t, p), "checkout"), "--"), "src/other.bats"))
  (* a deleted tracked module: the fixtures that read src/third.bats *)
  val () = removed(t, p, "/src/third.bats")
  val () = listed(t, "module-deleted", "accept/alone\nreject/bad\n", since_head(t, p))
  val () = listed(t, "module-deleted same", "accept/alone\nreject/bad\n", word(affected(t, p), "src/third.bats"))
  val () = git_done(t, "git checkout", word(word(word(git_in(t, p), "checkout"), "--"), "src/third.bats"))
  (* an untracked module: src/third.bats taken out of the last commit, kept in the working tree *)
  val () = git_done(t, "git rm", word(word(word(word(git_in(t, p), "rm"), "-q"), "--cached"), "src/third.bats"))
  val () = git_commit(t, p, "untrack")
  val () = listed(t, "module-untracked", "accept/alone\nreject/bad\n", since_head(t, p))
  val () = listed(t, "module-untracked same", "accept/alone\nreject/bad\n", word(affected(t, p), "src/third.bats"))
  val () = git_done(t, "git add", word(word(git_in(t, p), "add"), "src/third.bats"))
  val () = git_commit(t, p, "track")
  val () = listed(t, "module-tracked-again", "", since_head(t, p))
  (* a staged rename: an expect in an accept fixture's directory (the key of a fixture does not hold it, so only
     the change list names that fixture) moved into another accept fixture's directory: both paths are changed,
     the old one's fixture and the new one's (--no-renames; with git's rename detection only the new path is
     listed and accept/alone is missed) *)
  val () = plant(t, p, "/fx/accept/alone/expect", "stray\n")
  val () = git_done(t, "git add", word(word(git_in(t, p), "add"), "fx/accept/alone/expect"))
  val () = git_commit(t, p, "stray")
  val () = listed(t, "stray", "", since_head(t, p))
  val () = git_done(t, "git mv", word(word(word(git_in(t, p), "mv"), "fx/accept/alone/expect"), "fx/accept/reads-lib/expect"))
  val () = listed(t, "rename", "accept/alone\naccept/reads-lib\n", since_head(t, p))
  val () = listed(t, "rename same", "accept/alone\naccept/reads-lib\n",
    word(word(affected(t, p), "fx/accept/alone/expect"), "fx/accept/reads-lib/expect"))
  val () = git_done(t, "git mv", word(word(word(git_in(t, p), "mv"), "fx/accept/reads-lib/expect"), "fx/accept/alone/expect"))
in listed(t, "rename-undone", "", since_head(t, p)) end

(* The project in a subdirectory of the repository: paths as the project names them (--relative), a change outside
   the project is not a change of it (src/other.bats of the repository is not the project's src/other.bats, a path
   the project's fixtures read) *)
fn play_subdirectory (t: !$D.test): void = let
  val s = $D.test_path(t, "sub")
  val app = $D.test_path(t, "sub/app")
  val () = plant_project(t, app, true)
  val () = made(t, s, "/src")
  val () = plant(t, s, "/src/other.bats", "one\n")
  val () = git_base(t, s)
  val () = plant(t, s, "/src/other.bats", "two\n")
  val () = listed(t, "sub-outside", "", since_head(t, app))
  val () = plant(t, app, "/src/other.bats", OTHER_CHANGED)
  val () = listed(t, "sub", "accept/reads-lib\n", since_head(t, app))
  val () = listed(t, "sub same", "accept/reads-lib\n", word(affected(t, app), "src/other.bats"))
  val () = $D.bytes_free(s)
in $D.bytes_free(app) end

(* More than 524288 bytes of paths: status 1, the message, no member listed. The untracked paths alone (git's
   listing is cut at the limit), then the changed and the untracked paths, each under the limit *)
fn play_too_long (t: !$D.test): void = let
  val b = $D.test_path(t, "big")
  val many = $D.test_path(t, "big/many")
  val empty = $D.bytes_of_string("")
  val x = $D.bytes_of_string("x\n")
  val () = plant_project(t, b, true)
  val () = git_base(t, b)
  val () = made(t, many, "")
  val () = long_files(t, many, 117, empty, 3200, 0)
  val () = too_long(t, "untracked-too-long", "listed more than 524288 bytes", b)
  val () = removed(t, many, "")
  val () = made(t, many, "")
  val () = long_files(t, many, 116, empty, 1500, 0)
  val () = git_done(t, "git add", word(word(git_in(t, b), "add"), "many"))
  val () = git_commit(t, b, "many")
  val () = long_files(t, many, 116, x, 1500, 0)
  val () = long_files(t, many, 117, empty, 1500, 0)
  val () = too_long(t, "both-too-long", "changed and untracked paths are more than 524288 bytes", b)
  val () = $D.bytes_free(empty)
  val () = $D.bytes_free(x)
  val () = $D.bytes_free(many)
in $D.bytes_free(b) end

(* git fails: never an empty list *)
fn play_git_fails (t: !$D.test, p: !$D.bytes): void = let
  val () = failed(t, "unknown-revision", "Needed a single revision", word(word(fixtures_in(t, p), "--changed-since"), "no-such-revision"))
  (* a project in no repository: git looks no higher than the test's directory *)
  val n = $D.test_path(t, "norepo")
  val () = plant_project(t, n, true)
  val ceiling = $D.test_directory(t)
  val e = $D.environment_set(t, bats_environment(t), "GIT_CEILING_DIRECTORIES", ceiling)
  val () = $D.bytes_free(ceiling)
  val r = $D.run(t, word(word(fixtures_with(t, n, "work-norepo", e), "--changed-since"), "HEAD"))
  val _ = $D.expect_ending(t, "norepo", r, $D.ending_exit_is(1))
  val _ = $D.expect_stream(t, "norepo", r, $D.stream_stderr(), $D.text_has($D.bytes_of_string("not a git repository")))
  val () = none_listed(t, "norepo", r)
  val _ = $D.expect_stream(t, "norepo: git diff ran outside a repository", r, $D.stream_stderr(),
    $D.text_lacks($D.bytes_of_string("usage: git diff")))
  val () = $D.run_result_free(r)
  val () = $D.case_ok(t, "norepo")
in $D.bytes_free(n) end

(* usage errors *)
fn play_usage (t: !$D.test, p: !$D.bytes): void = let
  val () = usage(t, "bless", "--bless writes expects and --changed-since", word(word(word(fixtures_in(t, p), "--bless"), "--changed-since"), "HEAD"))
  val () = usage(t, "bless-after", "--bless writes expects and --changed-since", word(since_head(t, p), "--bless"))
  val () = usage(t, "prune", "--changed-since runs no fixture", word(since_head(t, p), "--prune"))
  val () = usage(t, "list", "--changed-since and --list-affected", word(word(since_head(t, p), "--list-affected"), "src/lib.bats"))
  val () = usage(t, "list-before", "--changed-since and --list-affected",
    word(word(word(affected(t, p), "src/lib.bats"), "--changed-since"), "HEAD"))
  val () = usage(t, "dash", "not empty and not starting with -", word(word(fixtures_in(t, p), "--changed-since"), "--cold"))
  val () = usage(t, "no-value", "no value after", word(fixtures_in(t, p), "--changed-since"))
in usage(t, "extra", "a second directory", word(since_head(t, p), "src/lib.bats")) end

implement main0 () =
  case+ $D.test_start("changed-since") of
  | ~$R.err(f) => let val () = $D.start_failure_say(f) in exit_void(1) end
  | ~$R.ok(t) => let
      val tmp = $D.test_path(t, "tmp")
      val _ = $D.expect_step(t, "tmp", $D.make_directories(tmp))
      val () = $D.bytes_free(tmp)
      val p = $D.test_path(t, "proj")
      val () = play_project(t, p)
      val () = play_subdirectory(t)
      val () = play_too_long(t)
      val () = play_git_fails(t, p)
      val () = play_usage(t, p)
      val () = $D.bytes_free(p)
      val status = $D.test_end(t)
    in exit_void(status) end
