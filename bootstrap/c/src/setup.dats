staload "./setup.sats" staload _ = "./bats_instances/setup.dats"
staload BATS_SELF = "./setup.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* setup -- what a CI job does after bats is built (bats-lang/bats#283):
   `bats clone-repository <commit>` and `bats record-commit <commit>`.

   Both take a full commit (40 lowercase hex digits, never a branch or a
   tag: CI is pinned) and print the environment a later step needs as
   NAME=VALUE lines on stdout, everything else on stderr, so a CI step
   redirects stdout to its environment file (GITHUB_ENV's format is this
   one) and bats knows nothing of any CI. git is run through the process
   package; cloning without git is out of scope. *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"

#define REPOSITORY_URL "https://github.com/bats-lang/repository-prototype.git"

(* sh -c script with up to three arguments; sh's exit status. Its stdout
   and stderr are both captured and shown on stderr when it fails: stdout is
   the caller's environment file. *)
fn sh_exec {sn:nat}
  (script: string sn, a1: $B.builder_v, a2: $B.builder_v, a3: $B.builder_v): int = let
  val (nul_x | exec) = $P.path_of_string_proved("sh")
  val @(fz_x, bv_x) = $A.barr_freeze(exec)
  var b1 = $B.create()
  val () = bput_v(b1, "sh")
  var b2 = $B.create()
  val () = bput_v(b2, "-c")
  var b3 = $B.create()
  val () = bput_v(b3, script)
  var b4 = $B.create()
  val () = bput_v(b4, "sh")
  val out = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_x | bv_x, $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_cons(mk_arg(b4),
    $L.list_vt_cons(mk_arg(a1), $L.list_vt_cons(mk_arg(a2),
    $L.list_vt_cons(mk_arg(a3), $L.list_vt_nil()))))))), out)
  (* a longer output keeps its first 4096 bytes, said on a failure, and the child's own status (capture area) *)
  val @(rc, k) = (case+ outcome of
    | ~CaptureFits(n) => @(0, n)
    | ~CaptureFailed(status, n) => @(status, n)
    | ~CaptureLonger(status, _, _) => @(status, 4096)
    | ~CaptureReadFailed(n, _) => @(~1, n)
    | ~CaptureWaitFailed(n, _, _) => @(~1, n)
    | ~CaptureNotRun(e) => @(0 - e, 0)): @(int, [k:nat | k <= 4096] int k)
  val @(fz_o, bv_o) = $A.freeze<byte>(out)
  val () = (if rc <> 0 && k > 0 then prerr_seg(bv_o, 0, k, 4096) else ())
  val () = $A.drop<byte>(fz_o, bv_o)
  val () = $A.free<byte>($A.thaw<byte>(fz_o))
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in rc end

fn bytes_arg {l:agz} (bv: !$A.borrow(byte, l, 4096), n: int): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, 0, n, 4096, b)
in b end

fn text_arg {sn:nat} (s: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, s)
in b end


(* clone-repository ($1 commit, $2 directory, $3 URL; exit 10: already at the commit): a clone is made beside the target and moved in, and a run that loses that move to a concurrent run judges the target again, at most 5 times (a guard against a target made and unmade for ever, not a count of runs); detail: .claude/rules/ats2-install.md, keyword "clone-repository" *)
#define CLONE "exec 2>&1\nset -e\ncase $1 in *[!0-9a-f]*|'') echo \"error: '$1' is not a full commit: 40 lowercase hex digits are needed, never a branch or a tag (CI is pinned)\"; exit 1 ;; esac\n[ ${#1} -eq 40 ] || { echo \"error: '$1' is not a full commit: 40 lowercase hex digits are needed\"; exit 1; }\n[ \"$(printf '%s' \"$2\" | tr -d '[:cntrl:]')\" = \"$2\" ] || { echo \"error: the directory has a control character in its name, which an environment file cannot hold\"; exit 1; }\np=$2\nwhile [ ${#p} -gt 1 ] && [ \"${p%/}\" != \"$p\" ]; do p=${p%/}; done\nif [ -L \"$p\" ]; then echo \"error: $p is a symbolic link, which is neither followed nor replaced\"; exit 1; fi\nreuse() {\n  origin=$(git -C \"$p\" config --get remote.origin.url 2>/dev/null || true)\n  [ \"$origin\" = \"$2\" ] || { if [ -z \"$origin\" ]; then echo \"error: $p is a git repository with no origin, so it is not a clone of the package repository (a repository made by git init, as the old setup action made one, has none): it is not touched; remove it to clone again\"; else echo \"error: $p is a git repository but not a clone of the package repository (its origin is '$origin'), so it is not touched\"; fi; exit 1; }\n  if [ \"$(git -C \"$p\" rev-parse HEAD 2>/dev/null)\" = \"$1\" ]; then exit 10; fi\n  git -C \"$p\" fetch -q --depth 1 origin \"$1\"\n  git -C \"$p\" checkout -q FETCH_HEAD\n  exit 0\n}\noccupied() { if [ -e \"$p\" ] && { [ ! -d \"$p\" ] || [ -n \"$(ls -A -- \"$p\")\" ]; }; then if [ -d \"$p/.git\" ]; then reuse \"$1\" \"$2\"; fi; echo \"error: $p exists and is neither an empty directory nor a clone of the package repository, so it is not replaced\"; exit 1; fi; }\nif [ -d \"$p/.git\" ]; then reuse \"$1\" \"$3\"; fi\noccupied \"$1\" \"$3\"\ntop=$p; q=$p\nwhile :; do q=$(dirname -- \"$q\"); [ -e \"$q\" ] && break; top=$q; done\nmkdir -p -- \"$(dirname -- \"$p\")\"\nt=\nundo() { [ -z \"$t\" ] || rm -rf -- \"$t\"; [ \"$top\" = \"$p\" ] && return 0; q=$(dirname -- \"$p\"); while rmdir -- \"$q\" 2>/dev/null && [ \"$q\" != \"$top\" ]; do q=$(dirname -- \"$q\"); done; return 0; }\ntrap undo EXIT\nfor old in \"$p\".new.*; do\n  if [ -d \"$old\" ] && [ ! -L \"$old\" ] && [ -f \"$old/.bats-clone-pending\" ] && ! kill -0 \"$(cat \"$old/.bats-clone-pending\")\" 2>/dev/null; then rm -rf -- \"$old\"; fi\ndone\nt=$(mktemp -d -- \"$p.new.XXXXXX\")\ntrap 'exit 1' INT TERM\necho $$ > \"$t/.bats-clone-pending\"\ngit init -q -- \"$t\"\ngit -C \"$t\" remote add origin \"$3\"\ngit -C \"$t\" fetch -q --depth 1 origin \"$1\"\ngit -C \"$t\" checkout -q FETCH_HEAD\nrm -f -- \"$t/.bats-clone-pending\"\nbase=$(basename -- \"$t\")\ntries=0\nwhile :; do\ntries=$((tries + 1))\nlost=\nmx=\nif [ -d \"$p\" ]; then\n  m=$(ls -ld -- \"$p\" 2>/dev/null | cut -c2-10)\n  if [ ${#m} -ne 9 ]; then lost=1; else\n  rwx=$(echo \"$m\" | sed 's/[st]/x/g; s/[ST]/-/g')\n  mx=\"u=$(echo \"$rwx\" | cut -c1-3 | tr -d -)$(echo \"$m\" | cut -c3 | sed -n 's/[sS]/s/p'),g=$(echo \"$rwx\" | cut -c4-6 | tr -d -)$(echo \"$m\" | cut -c6 | sed -n 's/[sS]/s/p'),o=$(echo \"$rwx\" | cut -c7-9 | tr -d -)$(echo \"$m\" | cut -c9 | sed -n 's/[tT]/t/p')\"\n  chmod -- \"$mx\" \"$t\"\n  rmdir -- \"$p\" 2>/dev/null || lost=1\n  fi\nelse\n  chmod 755 -- \"$t\"\nfi\nif [ -z \"$lost\" ]; then\n  if ! mv -- \"$t\" \"$p\"; then [ -z \"$mx\" ] || { mkdir -- \"$p\" && chmod -- \"$mx\" \"$p\"; }; exit 1; fi\n  if [ ! -e \"$p/$base\" ]; then trap - EXIT; exit 0; fi\n  mv -- \"$p/$base\" \"$t\" || { rm -rf -- \"$p/$base\"; t=; exit 1; }\nfi\nif [ -d \"$p/.git\" ]; then reuse \"$1\" \"$3\"; fi\noccupied \"$1\" \"$3\"\n[ $tries -lt 5 ] || { echo \"error: $p kept changing while this run moved its clone into place, so it is left as it is; run again\"; exit 1; }\ndone\n"

(* $1 the commit: it has to be in the repository of the working directory *)
#define RECORD "exec 2>&1\nset -e\ncase $1 in *[!0-9a-f]*|'') echo \"error: '$1' is not a full commit: 40 lowercase hex digits are needed, never a branch or a tag (CI is pinned)\" >&2; exit 1 ;; esac\n[ ${#1} -eq 40 ] || { echo \"error: '$1' is not a full commit: 40 lowercase hex digits are needed\" >&2; exit 1; }\ngit cat-file -e \"$1^{commit}\" 2>/dev/null || { echo \"error: commit $1 is not in the checkout: a pull request's head is the merge's second parent, so check out with fetch-depth: 2 (or fetch the commit)\" >&2; exit 1; }\n"

(* Prints NAME=VALUE for the caller's environment file *)
fn put_env {l:agz} (name: string, bv: !$A.borrow(byte, l, 4096), n: int): void = let
  val () = print_string(name)
  val () = print_borrow(bv, 0, n, 4096)
in print_newline() end





implement clone_repository (commit, clen, dir, dlen) =
  if clen <= 0 then let
    val () = prerr! ("error: specify the commit of the package repository\nusage: bats clone-repository <commit> --repository <dir>\n")
  in false end
  else if dlen <= 0 then let
    val () = prerr! ("error: specify the directory with --repository <dir> (or BATS_REPOSITORY)\nusage: bats clone-repository <commit> --repository <dir>\n")
  in false end
  else let
    val rc = sh_exec(CLONE, bytes_arg(commit, clen), bytes_arg(dir, dlen), text_arg(REPOSITORY_URL))
  in
    if rc = 0 || rc = 10 then let
      val () = (if rc = 10 then prerr! ("the package repository is at the commit already\n") else ())
      val () = put_env("BATS_REPOSITORY=", dir, dlen)
    in true end
    else false
  end




implement record_commit (commit, clen) =
  if clen <= 0 then let
    val () = prerr! ("error: specify the commit the version names\nusage: bats record-commit <commit>\n")
  in false end
  else let
    val rc = sh_exec(RECORD, bytes_arg(commit, clen), text_arg(""), text_arg(""))
  in
    if rc = 0 then let
      val () = put_env("BATS_COMMIT=", commit, clen)
    in true end
    else false
  end
