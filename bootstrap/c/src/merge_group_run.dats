staload "./merge_group_run.sats"
staload BATS_SELF = "./merge_group_run.sats"
staload "array/src/lib.dats"
staload "builder/src/lib.dats"
staload "env/src/lib.dats"
staload "list/src/lib.dats"
staload "result/src/lib.dats"
(* merge_group_run -- bats merge-group-run <owner/repo> <ref> <workflow-file> <artifact-prefix>: the run of the pull request whose build/ a merge group takes (bats-lang/bats#706; keyword: merge-group-run) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload L = "list/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats"
staload "pins.sats"
staload "merge_proof.sats"

(* ------------------------------------------------------------------ *)
(* Reading the merge group's ref (keyword: merge-group-run) *)

fn is_digit (b: int): bool = b >= 48 && b <= 57

fn is_hex (b: int): bool = is_digit(b) || (b >= 97 && b <= 102)

fn is_name_byte (b: int): bool =
  is_digit(b) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b = 45 || b = 46 || b = 95

(* Whether bv[p, e) starts with the sn bytes of s, from its byte i on *)
fun starts_at {l:agz}{p:int}{e:nat | e <= 4096}{sn:nat}{i:nat | i <= sn} .<sn - i>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, e: int e, s: string sn, sn: int sn, i: int i): bool =
  if i >= sn then true
  else if peek(bv, p + i, e) = char2int0(string_get_at(s, i)) then starts_at(bv, p, e, s, sn, i + 1)
  else false

(* The position of the last "/pr-" of bv[p, e), or last when there is none *)
fun last_marker {l:agz}{p,e:nat | p <= e; e <= 4096}{x:int} .<e - p>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, e: int e, last: int x): [r:int] int r =
  if p >= e then last
  else last_marker(bv, p + 1, e, (if starts_at(bv, p, e, "/pr-", 4, 0) then p else last): [r:int] int r)

fun digits_end {l:agz}{p,e:nat | p <= e; e <= 4096} .<e - p>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, e: int e): [r:nat | p <= r; r <= e] int r =
  if p >= e then p
  else if is_digit(peek(bv, p, e)) then digits_end(bv, p + 1, e)
  else p

fun number_of_digits {l:agz}{p,e:nat | p <= e; e <= 4096} .<e - p>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, e: int e, acc: int): int =
  if p >= e then acc
  else number_of_digits(bv, p + 1, e, acc * 10 + (peek(bv, p, e) - 48))

(* Whether the k bytes of bv[p, e) from p are all hexadecimal digits (and there are k) *)
fun hex_run {l:agz}{p,e:nat | e <= 4096}{k:nat} .<k>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, e: int e, k: int k): bool =
  if k <= 0 then true
  else if p >= e then false
  else if is_hex(peek(bv, p, e)) then hex_run(bv, p + 1, e, k - 1)
  else false

(* Whether every byte of bv[p, e) is one a name of a path may hold (a slash too when slash is set: owner/repo) *)
fun all_name {l:agz}{p,e:nat | p <= e; e <= 4096} .<e - p>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, e: int e, slash: bool): bool =
  if p >= e then true
  else if is_name_byte(peek(bv, p, e)) || (slash && peek(bv, p, e) = 47) then all_name(bv, p + 1, e, slash)
  else false

(* The number of slashes of bv[p, e) *)
fun slashes {l:agz}{p,e:nat | p <= e; e <= 4096} .<e - p>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, e: int e, n: int): int =
  if p >= e then n
  else slashes(bv, p + 1, e, (if peek(bv, p, e) = 47 then n + 1 else n))

(* The first newline of bv[p, k), or k *)
fun line_end {l:agz}{p,k:nat | p <= k; k <= 4096} .<k - p>.
  (bv: !$A.borrow(byte, l, 4096), p: int p, k: int k): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if peek(bv, p, k) = 10 then p
  else line_end(bv, p + 1, k)

(* ------------------------------------------------------------------ *)
(* Asking gh (keyword: merge-group-run) *)

(* gh api <path> --jq <jq>: its status and the length of its output kept in out (the answer is the first line of it) *)
fn gh_line {lo:agz}{sn:nat | sn < $B.BUILDER_CAP}
  (path: $B.builder_v, jq: string sn, out: !$A.arr(byte, lo, 4096)): @(int, [k:nat | k <= 4096] int k) =
  tool_output("gh", word("api", $L.list_vt_cons(mk_arg(path), word("--jq", word(jq, $L.list_vt_nil())))), out)

fn fail_run (): void = set_exit_code(1)

(* No build to restore: the two values are empty and the exit status is 0, so a caller gates its download on BUILD_RUN_ID *)
fn print_empty (): void = let
  val () = print_string("BUILD_RUN_ID=")
  val () = print_newline()
  val () = print_string("BUILD_ARTIFACT=")
in print_newline() end

fn say {sn:nat} (s: string sn): void = let
  val () = prerr! (s)
  val () = prerr_newline()
in () end

(* ------------------------------------------------------------------ *)
(* The three questions, each in the answer of the one before (keyword: merge-group-run) *)

(* The artifact the run kept (none: nothing to restore, exit 0, empty values): the name is the prefix and the head (bv_sha), printed with the run's id *)
fn find_artifact {lc,ls,lr:agz}{ra,rt,pa,pt:int}{rn:nat}
  (cmd: !$A.borrow(byte, lc, 4096), repo_at: int ra, repo_to: int rt, prefix_at: int pa, prefix_to: int pt, number: int,
   bv_sha: !$A.borrow(byte, ls, 4096), bv_run: !$A.borrow(byte, lr, 4096), run_n: int rn): void = let
  var path : $B.builder_v = $B.create()
  val () = bput_v(path, "repos/")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, path)
  val () = bput_v(path, "/actions/runs/")
  val () = copy_to_builder_v(bv_run, 0, run_n, 4096, path)
  val () = bput_v(path, "/artifacts?name=")
  val () = copy_to_builder_v(cmd, prefix_at, prefix_to, 4096, path)
  val () = copy_to_builder_v(bv_sha, 0, 40, 4096, path)
  val out = $A.alloc<byte>(4096)
  val @(status, kept) = gh_line(path, "[.artifacts[] | select(.expired | not)][0].name // empty", out)
  val @(fz, bv) = $A.freeze<byte>(out)
  val n = line_end(bv, 0, kept)
  val () = (if status <> 0 then let
      val () = prerr! ("error: gh api could not list the artifacts of run ")
      val () = prerr_seg(bv_run, 0, run_n, 4096)
      val () = prerr! (" (status ")
      val () = prerr! (status)
      val () = say(")")
    in fail_run() end
    else if n = 0 then let
      val () = prerr! ("no build to restore: run ")
      val () = prerr_seg(bv_run, 0, run_n, 4096)
      val () = prerr! (" of pull request ")
      val () = prerr! (number)
      val () = prerr! (" kept no artifact ")
      val () = prerr_seg(cmd, prefix_at, prefix_to, 4096)
      val () = prerr_seg(bv_sha, 0, 40, 4096)
      val () = say(" that has not expired: the pull request's build did not upload one, or its retention ended")
    in print_empty() end
    else let
      val () = print_string("BUILD_RUN_ID=")
      val () = print_borrow(bv_run, 0, run_n, 4096)
      val () = print_newline()
      val () = print_string("BUILD_ARTIFACT=")
      val () = print_borrow(bv, 0, n, 4096)
    in print_newline() end)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* The newest successful run of the workflow on the pull request's head (bv_sha) *)
fn find_run {lc,ls:agz}{ra,rt,fa,ft,pa,pt:int}
  (cmd: !$A.borrow(byte, lc, 4096), repo_at: int ra, repo_to: int rt, flow_at: int fa, flow_to: int ft,
   prefix_at: int pa, prefix_to: int pt, number: int, bv_sha: !$A.borrow(byte, ls, 4096)): void = let
  var path : $B.builder_v = $B.create()
  val () = bput_v(path, "repos/")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, path)
  val () = bput_v(path, "/actions/workflows/")
  val () = copy_to_builder_v(cmd, flow_at, flow_to, 4096, path)
  val () = bput_v(path, "/runs?event=pull_request&status=success&per_page=1&head_sha=")
  val () = copy_to_builder_v(bv_sha, 0, 40, 4096, path)
  val out = $A.alloc<byte>(4096)
  val @(status, kept) = gh_line(path, ".workflow_runs[0].id // empty", out)
  val @(fz, bv) = $A.freeze<byte>(out)
  val n = line_end(bv, 0, kept)
  val () = (if status <> 0 then let
      val () = prerr! ("error: gh api could not list the runs of the workflow (status ")
      val () = prerr! (status)
      val () = say(")")
    in fail_run() end
    else if n = 0 then let
      val () = prerr! ("no build to restore: pull request ")
      val () = prerr! (number)
      val () = prerr! (" has no successful pull_request run of ")
      val () = prerr_seg(cmd, flow_at, flow_to, 4096)
      val () = prerr! (" on its head ")
      val () = prerr_seg(bv_sha, 0, 40, 4096)
      val () = say(" (the run is not finished, failed, or its record is gone)")
    in print_empty() end
    else if n > 18 || digits_end(bv, 0, n) <> n then let
      val () = prerr! ("error: gh api answered a run id that is not a number of at most 18 digits for pull request ")
      val () = prerr! (number)
      val () = say("")
    in fail_run() end
    else find_artifact(cmd, repo_at, repo_to, prefix_at, prefix_to, number, bv_sha, bv, n))
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* The head of the pull request *)
fn find_head {lc:agz}{ra,rt,fa,ft,pa,pt:int}
  (cmd: !$A.borrow(byte, lc, 4096), repo_at: int ra, repo_to: int rt, flow_at: int fa, flow_to: int ft,
   prefix_at: int pa, prefix_to: int pt, number: int): void = let
  var path : $B.builder_v = $B.create()
  val () = bput_v(path, "repos/")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, path)
  val () = bput_v(path, "/pulls/")
  val () = put_int_v(path, number)
  val out = $A.alloc<byte>(4096)
  val @(status, kept) = gh_line(path, ".head.sha", out)
  val @(fz, bv) = $A.freeze<byte>(out)
  val n = line_end(bv, 0, kept)
  val () = (if status <> 0 then let
      val () = prerr! ("error: gh api could not read pull request ")
      val () = prerr! (number)
      val () = prerr! (" (status ")
      val () = prerr! (status)
      val () = say(")")
    in fail_run() end
    else if n <> 40 || not(hex_run(bv, 0, n, 40)) then let
      val () = prerr! ("error: gh api did not answer a head of 40 lowercase hex digits for pull request ")
      val () = prerr! (number)
      val () = say("")
    in fail_run() end
    else find_run(cmd, repo_at, repo_to, flow_at, flow_to, prefix_at, prefix_to, number, bv))
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* ------------------------------------------------------------------ *)
(* The command (keyword: merge-group-run) *)

fn usage_error (): void = let
  val () = prerr! ("usage: bats merge-group-run <owner/repo> <ref> <workflow-file> <artifact-prefix> (a merge group's ref is gh-readonly-queue/<base>/pr-<number>-<sha>; the names hold letters, digits, - . _ only)")
  val () = prerr_newline()
in set_exit_code(2) end

(* The pull request number of a merge group's ref cmd[at, to): gh-readonly-queue/<base>/pr-<number>-<40 hex>, with refs/heads/ before it or not; -1 when it is not one *)
fn number_of_ref {l:agz}{at,to:nat | at <= to; to <= 4096}
  (cmd: !$A.borrow(byte, l, 4096), at: int at, to: int to): int = let
  val base = (if starts_at(cmd, at, to, "refs/heads/", 11, 0) then at + 11 else at): [start:nat] int start
in
  if not(starts_at(cmd, base, to, "gh-readonly-queue/", 18, 0)) then ~1
  else let
    val marker_at = (if base + 18 > to then ~1 else last_marker(cmd, base + 18, to, ~1)): [marker_at:int] int marker_at
  in
    if marker_at < 0 then ~1
    else if marker_at + 4 > to then ~1
    else let
      val digits_to = digits_end(cmd, marker_at + 4, to)
    in
      if digits_to = marker_at + 4 then ~1
      else if digits_to - (marker_at + 4) > 7 then ~1
      else if peek(cmd, digits_to, to) <> 45 then ~1
      else if digits_to + 41 <> to then ~1
      else if not(hex_run(cmd, digits_to + 1, to, 40)) then ~1
      else number_of_digits(cmd, marker_at + 4, digits_to, 0)
    end
  end
end

fn run_merge_group_run {l:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, l, 4096), first: int first, total: int): void = let
  val repo_to = find_nul(cmd, first)
  val ref_at = repo_to + 1
in
  if ref_at > 4096 then usage_error()
  else let
    val ref_to = find_nul(cmd, ref_at)
    val flow_at = ref_to + 1
  in
    if flow_at > 4096 then usage_error()
    else let
      val flow_to = find_nul(cmd, flow_at)
      val prefix_at = flow_to + 1
    in
      if prefix_at > 4096 then usage_error()
      else let
        val prefix_to = find_nul(cmd, prefix_at)
      in
        if repo_to = first || ref_to = ref_at || flow_to = flow_at || prefix_to = prefix_at then usage_error()
        else if prefix_to + 1 <> total then usage_error()
        else if not(all_name(cmd, first, repo_to, true)) || slashes(cmd, first, repo_to, 0) <> 1 then usage_error()
        else if not(all_name(cmd, flow_at, flow_to, false)) || not(all_name(cmd, prefix_at, prefix_to, false)) then usage_error()
        else let
          val number = number_of_ref(cmd, ref_at, ref_to)
        in
          if number < 0 then let
            val () = prerr! ("error: ")
            val () = prerr_seg(cmd, ref_at, ref_to, 4096)
            val () = say(" is not a merge group's ref (gh-readonly-queue/<base>/pr-<number>-<40 hex digits>): there is no pull request to take a build from")
          in set_exit_code(2) end
          else find_head(cmd, first, repo_to, flow_at, flow_to, prefix_at, prefix_to, number)
        end
      end
    end
  end
end

(* Where the arguments start (keyword: merge-group-run) *)
fn arguments_at {l:agz}
  (cmd: !$A.borrow(byte, l, 4096)): [r:int | r == ~1 || (0 <= r && r <= 4096)] int r = let
  val a = find_nul(cmd, 0) + 1
in
  if a > 4096 then ~1
  else let
    val z = find_nul(cmd, a)
  in
    if z - a <> 15 then ~1
    else if z + 1 > 4096 then ~1
    else if named_file(cmd, a, z, "merge-group-run", 15) then z + 1
    else ~1
  end
end

(* Runs the command when it is the one given (keyword: merge-group-run) *)


implement merge_group_run_main () = let
  val buf = $A.alloc<byte>(4096)
  val read = $E.args_read(buf, 4096)
  val @(fz, cmd) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(total) => let
        val first = arguments_at(cmd)
      in
        if first < 0 then false
        else let
          val () = (if total >= 4096 then let
              val () = prerr! ("error: bats merge-group-run: the command line is longer than 4095 bytes")
              val () = prerr_newline()
            in set_exit_code(2) end
            else if first >= total then usage_error()
            else run_merge_group_run(cmd, first, total))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
