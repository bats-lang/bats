staload "./dynamic.sats"
staload BATS_SELF = "./dynamic.sats"
staload "array/src/lib.dats"
staload "builder/src/lib.dats"
staload "env/src/lib.dats"
staload "list/src/lib.dats"
staload "process/src/lib.dats"
staload "result/src/lib.dats"
(* dynamic -- bats dynamic <dir> [--repository <dir>] [--work <dir>] [--limit <seconds>]
   [--only <name>]... (bats-lang/bats#546, keyword: dynamic).

   <dir> holds dynamic test packages, each a directory with a bats.toml (a
   bin) and its src/bin/<name>.bats, as the library packages' tests/dynamic/run.sh
   (arith, array) have them. The project at the current directory is
   recorded in a git of its own (bats upload refuses a dirty tree, and a run
   judges the checkout as it is) and uploaded to a copy of --repository (else
   BATS_REPOSITORY), in place of every archive of the package, once a run.
   Each test package is copied to <work>/t-<name>, locked (bats lock --dev)
   and built (bats build --only debug --only native) against that copy, and
   its binary dist/debug/<name> is run in the copy with stdout and stderr
   together, one `ok   <name>` or `FAIL <name>: <why>` line each:

     * a binary that does not end in --limit seconds (default 300) fails, and
       so does one that exits with a status other than 0;
     * with an `expected` file in the package the output must be that file
       exactly (the failure shows the diff);
     * with a `ulimit-v` file the run is under ulimit -v of that many KiB (a
       tight address space, so malloc answers NULL), as array's run.sh has it.

   --only <name> (repeatable) runs only those packages. The exit status is 1
   when anything failed, 2 for a usage error.

   Shell: the run is one sh script of this module, as bats fixtures runs its
   upload, copy, lock and build (fixtures.bats, "Shell"): the file package has
   no copy, the process package here has no clock to bound a run (bats-lang/process#120
   is not in the version the lock holds) and no way to give a spawn an
   environment of its own. The limit is GNU coreutils' timeout (gtimeout
   where that is its name), and a machine with neither fails the test that
   would run, never runs it unbounded. The ticket that moves the script's
   steps into bats is bats-lang/bats#772. *)
#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats"

typedef xi = [i:int] int i

(* The script, as the lines of the text sh -c is given: its first argument
   is the program (bats), the second the word dynamic, the rest as the user
   gave them *)
fn dynamic_script (): $B.builder_v = let
  var s : $B.builder_v = $B.create()
  val () = bput_v(s, "usage() { echo \"usage: bats dynamic <dir> [--repository <dir>] [--wor")
  val () = bput_v(s, "k <dir>] [--limit <seconds>] [--only <name>]...\" >&2; exit 2; }\n")
  val () = bput_v(s, "prog=$1; shift 2\n")
  val () = bput_v(s, "dir=; repo=; work=; limit=300; only=\n")
  val () = bput_v(s, "while [ $# -gt 0 ]; do\n")
  val () = bput_v(s, "  case $1 in\n")
  val () = bput_v(s, "    --repository|--work|--limit|--only) [ $# -ge 2 ] || { echo \"error")
  val () = bput_v(s, ": bats dynamic: no value after $1\" >&2; usage; } ;;\n")
  val () = bput_v(s, "  esac\n")
  val () = bput_v(s, "  case $1 in\n")
  val () = bput_v(s, "    --repository) repo=$2; shift 2 ;;\n")
  val () = bput_v(s, "    --work) work=$2; shift 2 ;;\n")
  val () = bput_v(s, "    --limit) limit=$2; shift 2 ;;\n")
  val () = bput_v(s, "    --only) only=\"$only$2\n")
  val () = bput_v(s, "\"; shift 2 ;;\n")
  val () = bput_v(s, "    -*) echo \"error: bats dynamic: unknown option $1\" >&2; usage ;;\n")
  val () = bput_v(s, "    *) [ -z \"$dir\" ] || { echo \"error: bats dynamic: a second direc")
  val () = bput_v(s, "tory, $1\" >&2; usage; }; dir=${1%/}; shift ;;\n")
  val () = bput_v(s, "  esac\n")
  val () = bput_v(s, "done\n")
  val () = bput_v(s, "[ -n \"$dir\" ] || usage\n")
  val () = bput_v(s, "case $limit in ''|*[!0-9]*|0*) echo \"error: bats dynamic: --limit is ")
  val () = bput_v(s, "a whole number of seconds above 0\" >&2; exit 2 ;; esac\n")
  val () = bput_v(s, "[ -n \"$repo\" ] || repo=${BATS_REPOSITORY:-}\n")
  val () = bput_v(s, "[ -n \"$repo\" ] || { echo \"error: bats dynamic: needs the package re")
  val () = bput_v(s, "pository: --repository <dir> or BATS_REPOSITORY\" >&2; exit 2; }\n")
  val () = bput_v(s, "root=$PWD\n")
  val () = bput_v(s, "case $prog in */*) prog=$(cd \"$(dirname \"$prog\")\" && pwd)/$(basena")
  val () = bput_v(s, "me \"$prog\") ;; esac\n")
  val () = bput_v(s, "case $repo in /*) ;; *) repo=$root/$repo ;; esac\n")
  val () = bput_v(s, "case $dir in /*) ;; *) dir=$root/$dir ;; esac\n")
  val () = bput_v(s, "[ -d \"$dir\" ] || { echo \"error: bats dynamic: $dir is not a directo")
  val () = bput_v(s, "ry\" >&2; exit 2; }\n")
  val () = bput_v(s, "[ -f \"$root/bats.toml\" ] || { echo \"error: bats dynamic: no bats.to")
  val () = bput_v(s, "ml in $root, the package under test\" >&2; exit 2; }\n")
  val () = bput_v(s, "printf '%s' \"$only\" | while IFS= read -r o; do\n")
  val () = bput_v(s, "  [ -z \"$o\" ] || [ -f \"$dir/$o/bats.toml\" ] || { echo \"error: bat")
  val () = bput_v(s, "s dynamic: --only $o is no test package of $dir (a directory with a ba")
  val () = bput_v(s, "ts.toml)\" >&2; exit 1; }\n")
  val () = bput_v(s, "done || exit 2\n")
  val () = bput_v(s, "if command -v timeout >/dev/null 2>&1; then clock=timeout; elif comman")
  val () = bput_v(s, "d -v gtimeout >/dev/null 2>&1; then clock=gtimeout; else clock=; fi\n")
  val () = bput_v(s, "keep=1\n")
  val () = bput_v(s, "if [ -z \"$work\" ]; then work=$(mktemp -d) || exit 98; keep=0; fi\n")
  val () = bput_v(s, "case $work in /*) ;; *) work=$root/$work ;; esac\n")
  val () = bput_v(s, "done_with() { [ $keep = 1 ] || rm -rf \"$work\"; exit \"$1\"; }\n")
  val () = bput_v(s, "unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR\n")
  val () = bput_v(s, "rm -rf \"$work/repo\" \"$work/up\" \"$work/upsrc\"\n")
  val () = bput_v(s, "mkdir -p \"$work/repo\" \"$work/up\" \"$work/upsrc\" || done_with 98\n")
  val () = bput_v(s, "(cd \"$repo\" && tar cf - --exclude=./.git .) | (cd \"$work/repo\" && ")
  val () = bput_v(s, "tar xf -) || { echo \"FAIL the repository $repo cannot be copied\"; do")
  val () = bput_v(s, "ne_with 1; }\n")
  val () = bput_v(s, "cp -R \"$root/bats.toml\" \"$root/src\" \"$work/upsrc/\" && printf 'bu")
  val () = bput_v(s, "ild/\\ndocs/\\n' > \"$work/upsrc/.gitignore\" || done_with 98\n")
  val () = bput_v(s, "log=$work/upload.log\n")
  val () = bput_v(s, "{ cd \"$work/upsrc\" && git init -q . && git -c core.hooksPath=/dev/nu")
  val () = bput_v(s, "ll add -A && git -c user.name=bats -c user.email=bats@localhost -c com")
  val () = bput_v(s, "mit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m 'bats dynam")
  val () = bput_v(s, "ic'; } > \"$log\" 2>&1 || { echo \"FAIL git cannot record the sources ")
  val () = bput_v(s, "to upload\"; cat \"$log\"; done_with 1; }\n")
  val () = bput_v(s, "\"$prog\" upload --repository \"$work/up\" > \"$log\" 2>&1 || { echo ")
  val () = bput_v(s, "\"FAIL the project cannot be uploaded:\"; cat \"$log\"; done_with 1; }\n")
  val () = bput_v(s, "a=$(cd \"$work/up\" && find . -type f -name '*.bats'); n=$(dirname \"$")
  val () = bput_v(s, "a\"); n=${n#./}\n")
  val () = bput_v(s, "if [ -z \"$a\" ] || [ ! -f \"$work/up/$a\" ] || [ \"$n\" = . ]; then e")
  val () = bput_v(s, "cho \"FAIL bats upload left no one archive\"; done_with 1; fi\n")
  val () = bput_v(s, "rm -rf \"$work/repo/$n\" && mkdir -p \"$work/repo/$n\" && cp \"$work/u")
  val () = bput_v(s, "p/$n\"/* \"$work/repo/$n/\" || done_with 98\n")
  val () = bput_v(s, "passed=0; failed=0\n")
  val () = bput_v(s, "for d in \"$dir\"/*/; do\n")
  val () = bput_v(s, "  [ -f \"${d}bats.toml\" ] || continue\n")
  val () = bput_v(s, "  t=$(basename \"$d\")\n")
  val () = bput_v(s, "  if [ -n \"$only\" ] && ! printf '%s' \"$only\" | grep -Fqx -- \"$t\"")
  val () = bput_v(s, "; then continue; fi\n")
  val () = bput_v(s, "  w=$work/t-$t; rm -rf \"$w\"; cp -R \"$d\" \"$w\" || done_with 98\n")
  val () = bput_v(s, "  name=$(sed -n 's/^name *= *\"\\(.*\\)\"/\\1/p' \"$w/bats.toml\" | he")
  val () = bput_v(s, "ad -1)\n")
  val () = bput_v(s, "  why=\n")
  val () = bput_v(s, "  if ! (cd \"$w\" && \"$prog\" lock --dev --repository \"$work/repo\" ")
  val () = bput_v(s, "&& \"$prog\" build --only debug --only native --repository \"$work/rep")
  val () = bput_v(s, "o\") > \"$work/$t.log\" 2>&1; then\n")
  val () = bput_v(s, "    why=\"it does not lock and build:\"; cat \"$work/$t.log\" > \"$wor")
  val () = bput_v(s, "k/$t.why\"\n")
  val () = bput_v(s, "  elif [ ! -x \"$w/dist/debug/$name\" ]; then\n")
  val () = bput_v(s, "    why=\"the build made no dist/debug/$name\"; : > \"$work/$t.why\"\n")
  val () = bput_v(s, "  elif [ -z \"$clock\" ]; then\n")
  val () = bput_v(s, "    why=\"no timeout program (GNU coreutils' timeout or gtimeout) to b")
  val () = bput_v(s, "ound the run\"; : > \"$work/$t.why\"\n")
  val () = bput_v(s, "  else\n")
  val () = bput_v(s, "    ( cd \"$w\" && if [ -f ulimit-v ]; then \"$clock\" \"$limit\" sh -")
  val () = bput_v(s, "c 'ulimit -v \"$1\" && exec \"$2\"' sh \"$(cat ulimit-v)\" \"./dist/de")
  val () = bput_v(s, "bug/$name\"; else \"$clock\" \"$limit\" \"./dist/debug/$name\"; fi ) >")
  val () = bput_v(s, " \"$work/$t.out\" 2>&1\n")
  val () = bput_v(s, "    rc=$?\n")
  val () = bput_v(s, "    if [ $rc = 124 ]; then why=\"it did not end in $limit seconds\"; c")
  val () = bput_v(s, "p \"$work/$t.out\" \"$work/$t.why\"\n")
  val () = bput_v(s, "    elif [ $rc != 0 ]; then why=\"it exited with status $rc:\"; cp \"$")
  val () = bput_v(s, "work/$t.out\" \"$work/$t.why\"\n")
  val () = bput_v(s, "    elif [ -f \"$w/expected\" ] && ! diff -u \"$w/expected\" \"$work/$")
  val () = bput_v(s, "t.out\" > \"$work/$t.why\" 2>&1; then why=\"its output is not its expe")
  val () = bput_v(s, "cted:\"\n")
  val () = bput_v(s, "    fi\n")
  val () = bput_v(s, "  fi\n")
  val () = bput_v(s, "  if [ -z \"$why\" ]; then echo \"ok   $t\"; passed=$((passed + 1))\n")
  val () = bput_v(s, "  else echo \"FAIL $t: $why\"; head -n 20 \"$work/$t.why\"; failed=$((")
  val () = bput_v(s, "failed + 1)); fi\n")
  val () = bput_v(s, "done\n")
  val () = bput_v(s, "echo \"dynamic: $passed ok, $failed failed\"\n")
  val () = bput_v(s, "[ $((passed + failed)) -gt 0 ] || { echo \"error: bats dynamic: no tes")
  val () = bput_v(s, "t package in $dir (a directory with a bats.toml)\" >&2; done_with 2; }\n")
  val () = bput_v(s, "[ $failed = 0 ] || done_with 1\n")
  val () = bput_v(s, "done_with 0\n")
in s end

(* sh -c <the script> sh <the whole command line>, standard streams shared *)
fn dynamic_run {l:agz}{t:nat | t <= 65536} (bv: !$A.borrow(byte, l, 65536), t: int t): void = let
  val (nul_x | exec) = $P.path_of_string_proved("sh")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "sh")
  var b2 = $B.create()
  val () = bput_v(b2, "-c")
  var b4 = $B.create()
  val () = bput_v(b4, "sh")
  var all : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, 0, t, 65536, all)
  val argv = $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(dynamic_script()),
    $L.list_vt_cons(mk_arg(b4), split_null_to_list(all)))))
  val ran = run_program(nul_x | bv_x, argv)
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in
  case+ ran of
  | ~Exited(0) => ()
  | ~Exited(n) => set_exit_code(n)
  | ~NotStarted() => let
      val () = prerr! ("error: bats dynamic: sh cannot be run\n")
    in set_exit_code(1) end
end

(* The end of the word at p of the NUL-separated arguments *)
fun word_stop {l:agz}{t:nat | t <= 65536}{p:nat | p <= t} .<t - p>.
  (bv: !$A.borrow(byte, l, 65536), t: int t, p: int p): [r:nat | p <= r; r <= t] int r =
  if p >= t then p
  else if peek(bv, p, 65536) = 0 then p
  else word_stop(bv, t, p + 1)

fun word_is_from {l:agz}{sl:nat}{i:nat | i <= sl} .<sl - i>.
  (bv: !$A.borrow(byte, l, 65536), p: xi, s: string sl, slen: int sl, i: int i): bool =
  if i >= slen then true
  else if peek(bv, p + i, 65536) = char2int0(string_get_at(s, i)) then
    word_is_from(bv, p, s, slen, i + 1)
  else false

(* Whether argv[1] is dynamic *)
fn names_dynamic {l:agz}{t:nat | t <= 65536} (bv: !$A.borrow(byte, l, 65536), t: int t): bool = let
  val a0 = word_stop(bv, t, 0)
in
  if a0 + 1 >= t then false
  else if word_stop(bv, t, a0 + 1) - (a0 + 1) <> 7 then false
  else word_is_from(bv, a0 + 1, "dynamic", 7, 0)
end

(* Runs bats dynamic when that is the command given and answers true; false for any other
   command, which is left to the caller *)


implement dynamic_main () = let
  val buf = $A.alloc<byte>(65536)
  val read = $E.args_read(buf, 65536)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(total) =>
        if names_dynamic(bv, total) then
          (* args_read fills the buffer when the line is not shorter, so a full buffer may be a cut
             line: refused and said, never run on its first words *)
          (if total >= 65536 then let
            val () = prerr! ("error: bats dynamic: the command line is 65536 bytes or longer; ",
              "name fewer --only packages\n")
          in set_exit_code(2); true end
          else let val () = dynamic_run(bv, total) in true end)
        else false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
