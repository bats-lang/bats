staload "./merge_group_run.sats" staload _ = "./bats_instances/merge_group_run.dats"
staload BATS_SELF = "./merge_group_run.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* merge_group_run -- bats merge-group-run <owner/repo> <ref> <workflow-file> <artifact-prefix>: the run of the pull request whose build/ a merge group takes (bats-lang/bats#706; keyword: merge-group-run) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload L = "list/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "pins.sats" staload _ = "bats_instances/pins.dats"
staload "merge_proof.sats" staload _ = "bats_instances/merge_proof.dats"

(* ------------------------------------------------------------------ *)
(* Reading the merge group's ref (keyword: merge-group-run) *)

fn is_digit (byte_value: int): bool = byte_value >= 48 && byte_value <= 57

fn is_hex (byte_value: int): bool = is_digit(byte_value) || (byte_value >= 97 && byte_value <= 102)

fn is_name_byte (byte_value: int): bool =
  is_digit(byte_value) || (byte_value >= 65 && byte_value <= 90) || (byte_value >= 97 && byte_value <= 122) || byte_value = 45 || byte_value = 46 || byte_value = 95

(* Whether bv[from, upto) starts with the text_len bytes of text, from its byte index on *)
fun starts_at {addr:agz}{from:int}{upto:nat | upto <= 4096}{text_len:nat}{index:nat | index <= text_len} .<text_len - index>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, upto: int upto, text: string text_len, text_len: int text_len, index: int index): bool =
  if index >= text_len then true
  else if peek(bv, from + index, upto) = char2int0(string_get_at(text, index)) then starts_at(bv, from, upto, text, text_len, index + 1)
  else false

(* The position of the last "/pr-" of bv[from, upto), or last when there is none *)
fun last_marker {addr:agz}{from,upto:nat | from <= upto; upto <= 4096}{previous:int} .<upto - from>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, upto: int upto, last: int previous): [found:int] int found =
  if from >= upto then last
  else last_marker(bv, from + 1, upto, (if starts_at(bv, from, upto, "/pr-", 4, 0) then from else last): [found:int] int found)

fun digits_end {addr:agz}{from,upto:nat | from <= upto; upto <= 4096} .<upto - from>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, upto: int upto): [found:nat | from <= found; found <= upto] int found =
  if from >= upto then from
  else if is_digit(peek(bv, from, upto)) then digits_end(bv, from + 1, upto)
  else from

fun number_of_digits {addr:agz}{from,upto:nat | from <= upto; upto <= 4096} .<upto - from>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, upto: int upto, acc: int): int =
  if from >= upto then acc
  else number_of_digits(bv, from + 1, upto, acc * 10 + (peek(bv, from, upto) - 48))

(* Whether the count bytes of bv[from, upto) from from are all hexadecimal digits (and there are count) *)
fun hex_run {addr:agz}{from,upto:nat | upto <= 4096}{count:nat} .<count>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, upto: int upto, count: int count): bool =
  if count <= 0 then true
  else if from >= upto then false
  else if is_hex(peek(bv, from, upto)) then hex_run(bv, from + 1, upto, count - 1)
  else false

(* Whether every byte of bv[from, upto) is one a name of a path may hold (a slash too when slash is set: owner/repo) *)
fun all_name {addr:agz}{from,upto:nat | from <= upto; upto <= 4096} .<upto - from>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, upto: int upto, slash: bool): bool =
  if from >= upto then true
  else if is_name_byte(peek(bv, from, upto)) || (slash && peek(bv, from, upto) = 47) then all_name(bv, from + 1, upto, slash)
  else false

(* The number of slashes of bv[from, upto) *)
fun slashes {addr:agz}{from,upto:nat | from <= upto; upto <= 4096} .<upto - from>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, upto: int upto, seen: int): int =
  if from >= upto then seen
  else slashes(bv, from + 1, upto, (if peek(bv, from, upto) = 47 then seen + 1 else seen))

(* The first newline of bv[from, count), or count *)
fun line_end {addr:agz}{from,count:nat | from <= count; count <= 4096} .<count - from>.
  (bv: !$A.borrow(byte, addr, 4096), from: int from, count: int count): [found:nat | from <= found; found <= count] int found =
  if from >= count then from
  else if peek(bv, from, count) = 10 then from
  else line_end(bv, from + 1, count)

(* ------------------------------------------------------------------ *)
(* Asking gh (keyword: merge-group-run) *)

(* gh api <path> --jq <jq>: its status and the length of its output kept in out (the answer is the first line of it) *)
fn gh_line {out_addr:agz}
  (path: $B.builder_v, jq: $B.builder_v, out: !$A.arr(byte, out_addr, 4096)): @(int, [count:nat | count <= 4096] int count) =
  tool_output("gh", word("api", $L.list_vt_cons(mk_arg(path), word("--jq", $L.list_vt_cons(mk_arg(jq), $L.list_vt_nil())))), out)

(* A jq program that is a fixed text *)
fn fixed_jq {text_len:nat} (text: string text_len): $B.builder_v = let
  var query : $B.builder_v = $B.create()
  val () = bput_v(query, text)
in query end

fn fail_run (): void = set_exit_code(1)

(* No build to restore: the two values are empty and the exit status is 0, so a caller gates its download on BUILD_RUN_ID *)
fn print_empty (): void = let
  val () = print_string("BUILD_RUN_ID=")
  val () = print_newline()
  val () = print_string("BUILD_ARTIFACT=")
in print_newline() end

fn say {text_len:nat} (text: string text_len): void = let
  val () = prerr! (text)
  val () = prerr_newline()
in () end

(* ------------------------------------------------------------------ *)
(* The three questions, each in the answer of the one before (keyword: merge-group-run) *)

(* The artifact the run kept (none: nothing to restore, exit 0, empty values): the name is the prefix and the head (bv_sha), printed with the run's id *)
fn find_artifact {cmd_addr,sha_addr,run_addr:agz}{repo_at,repo_to,prefix_at,prefix_to:int}{run_n:nat}
  (cmd: !$A.borrow(byte, cmd_addr, 4096), repo_at: int repo_at, repo_to: int repo_to, prefix_at: int prefix_at, prefix_to: int prefix_to, number: int,
   bv_sha: !$A.borrow(byte, sha_addr, 4096), bv_run: !$A.borrow(byte, run_addr, 4096), run_n: int run_n): void = let
  var path : $B.builder_v = $B.create()
  val () = bput_v(path, "repos/")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, path)
  val () = bput_v(path, "/actions/runs/")
  val () = copy_to_builder_v(bv_run, 0, run_n, 4096, path)
  val () = bput_v(path, "/artifacts?name=")
  val () = copy_to_builder_v(cmd, prefix_at, prefix_to, 4096, path)
  val () = copy_to_builder_v(bv_sha, 0, 40, 4096, path)
  val out = $A.alloc<byte>(4096)
  val @(status, kept) = gh_line(path, fixed_jq("[.artifacts[] | select(.expired | not)][0].name // empty"), out)
  val @(fz, bv) = $A.freeze<byte>(out)
  val seen = line_end(bv, 0, kept)
  val () = (if status <> 0 then let
      val () = prerr! ("error: gh api could not list the artifacts of run ")
      val () = prerr_seg(bv_run, 0, run_n, 4096)
      val () = prerr! (" (status ")
      val () = prerr! (status)
      val () = say(")")
    in fail_run() end
    else if seen = 0 then let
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
      val () = print_borrow(bv, 0, seen, 4096)
    in print_newline() end)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* The newest successful run of the workflow on the pull request's head (bv_sha) *)
fn find_run {cmd_addr,sha_addr:agz}{repo_at,repo_to,flow_at,flow_to,prefix_at,prefix_to:int}
  (cmd: !$A.borrow(byte, cmd_addr, 4096), repo_at: int repo_at, repo_to: int repo_to, flow_at: int flow_at, flow_to: int flow_to,
   prefix_at: int prefix_at, prefix_to: int prefix_to, number: int, bv_sha: !$A.borrow(byte, sha_addr, 4096)): void = let
  var path : $B.builder_v = $B.create()
  val () = bput_v(path, "repos/")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, path)
  val () = bput_v(path, "/actions/workflows/")
  val () = copy_to_builder_v(cmd, flow_at, flow_to, 4096, path)
  val () = bput_v(path, "/runs?event=pull_request&status=success&per_page=1&head_sha=")
  val () = copy_to_builder_v(bv_sha, 0, 40, 4096, path)
  val out = $A.alloc<byte>(4096)
  val @(status, kept) = gh_line(path, fixed_jq(".workflow_runs[0].id // empty"), out)
  val @(fz, bv) = $A.freeze<byte>(out)
  val seen = line_end(bv, 0, kept)
  val () = (if status <> 0 then let
      val () = prerr! ("error: gh api could not list the runs of the workflow (status ")
      val () = prerr! (status)
      val () = say(")")
    in fail_run() end
    else if seen = 0 then let
      val () = prerr! ("no build to restore: pull request ")
      val () = prerr! (number)
      val () = prerr! (" has no successful pull_request run of ")
      val () = prerr_seg(cmd, flow_at, flow_to, 4096)
      val () = prerr! (" on its head ")
      val () = prerr_seg(bv_sha, 0, 40, 4096)
      val () = say(" (the run is not finished, failed, or its record is gone)")
    in print_empty() end
    else if seen > 18 || digits_end(bv, 0, seen) <> seen then let
      val () = prerr! ("error: gh api answered a run id that is not a number of at most 18 digits for pull request ")
      val () = prerr! (number)
      val () = say("")
    in fail_run() end
    else find_artifact(cmd, repo_at, repo_to, prefix_at, prefix_to, number, bv_sha, bv, seen))
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* The head of the pull request *)
fn find_head {cmd_addr:agz}{repo_at,repo_to,flow_at,flow_to,prefix_at,prefix_to:int}
  (cmd: !$A.borrow(byte, cmd_addr, 4096), repo_at: int repo_at, repo_to: int repo_to, flow_at: int flow_at, flow_to: int flow_to,
   prefix_at: int prefix_at, prefix_to: int prefix_to, number: int): void = let
  var path : $B.builder_v = $B.create()
  val () = bput_v(path, "repos/")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, path)
  val () = bput_v(path, "/pulls/")
  val () = put_int_v(path, number)
  val out = $A.alloc<byte>(4096)
  var query : $B.builder_v = $B.create()
  val () = bput_v(query, "if ((.head.repo.full_name // \"\") | ascii_downcase) == (\"")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, query)
  val () = bput_v(query, "\" | ascii_downcase) then .head.sha else \"other-repository\" end")
  val @(status, kept) = gh_line(path, query, out)
  val @(fz, bv) = $A.freeze<byte>(out)
  val seen = line_end(bv, 0, kept)
  val () = (if status <> 0 then let
      val () = prerr! ("error: gh api could not read pull request ")
      val () = prerr! (number)
      val () = prerr! (" (status ")
      val () = prerr! (status)
      val () = say(")")
    in fail_run() end
    else if seen = 16 && starts_at(bv, 0, seen, "other-repository", 16, 0) then let
      val () = prerr! ("no build to restore: pull request ")
      val () = prerr! (number)
      val () = say(" is from another repository, and the build of a run of code nobody here reviewed is not restored")
    in print_empty() end
    else if seen <> 40 || not(hex_run(bv, 0, seen, 40)) then let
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
fn number_of_ref {addr:agz}{at,to:nat | at <= to; to <= 4096}
  (cmd: !$A.borrow(byte, addr, 4096), at: int at, to: int to): int = let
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

fn run_merge_group_run {addr:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, addr, 4096), first: int first, total: int): void = let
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
fn arguments_at {addr:agz}
  (cmd: !$A.borrow(byte, addr, 4096)): [found:int | found == ~1 || (0 <= found && found <= 4096)] int found = let
  val word_at = find_nul(cmd, 0) + 1
in
  if word_at > 4096 then ~1
  else let
    val word_to = find_nul(cmd, word_at)
  in
    if word_to - word_at <> 15 then ~1
    else if word_to + 1 > 4096 then ~1
    else if named_file(cmd, word_at, word_to, "merge-group-run", 15) then word_to + 1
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
