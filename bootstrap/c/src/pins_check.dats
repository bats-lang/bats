staload "./pins_check.sats" staload _ = "./bats_instances/pins_check.dats"
staload BATS_SELF = "./pins_check.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* pins_check -- bats pins-check <base> <head>: what the review of a pure pin or relock pull request verifies, as a command (bats-lang/bats#427; keyword: pins-check) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "pins.sats" staload _ = "bats_instances/pins.dats"
staload "merge_proof.sats" staload _ = "bats_instances/merge_proof.dats"
staload "check_push.sats" staload _ = "bats_instances/check_push.dats"

(* ------------------------------------------------------------------ *)
(* The command line, kept as spans of the command (keyword: pins-check). ~1 for a start is "not given". *)

val g_base_at = ref<pos_t>(0)
val g_base_to = ref<int>(0)
val g_head_at = ref<pos_t>(0)
val g_head_to = ref<int>(0)
val g_compiler_at = ref<pos_t>(~1)
val g_compiler_to = ref<int>(0)
val g_repo_at = ref<pos_t>(~1)
val g_repo_to = ref<int>(0)
val g_require_at = ref<pos_t>(~1)
val g_require_to = ref<int>(0)

(* How many NOT OK lines were printed; a file passes when this does not move while it is checked *)
val g_failures = ref<int>(0)

(* ------------------------------------------------------------------ *)
(* Reading a buffer by lines, bytes read with peek (0 outside the first m bytes) (keyword: pins-check) *)

(* The first newline of bv[p, m), or m *)
fun line_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else if peek(bv, p, m) = 10 then p
  else line_end(bv, p + 1, m)

(* The start of the line after the one at p *)
fn next_line {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p < m}
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m): [r:nat | p < r; r <= m] int r = let
  val e = line_end(bv, p, m)
in
  if e >= m then m else e + 1
end

(* The start of the first hunk of a diff (the lines before it are its headers), or m *)
fun body_start {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m): [r:nat | p <= r; r <= m] int r =
  if p >= m then m
  else if peek(bv, p, m) = 64 then p
  else body_start(bv, next_line(bv, p, m), m)

(* How many lines of bv[p, m) start with the byte ch *)
fun count_prefix {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, ch: int, count: int): int =
  if p >= m then count
  else count_prefix(bv, next_line(bv, p, m), m, ch, (if peek(bv, p, m) = ch then count + 1 else count))

(* The start of the first line of bv[p, m) that starts with the byte ch, or ~1 *)
fun find_prefix {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, ch: int): [r:int | ~1 <= r; r < m] int r =
  if p >= m then ~1
  else if peek(bv, p, m) = ch then p
  else find_prefix(bv, next_line(bv, p, m), m, ch)

(* The first byte ch of bv[p, e), or e *)
fun char_end {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, ch: int): [r:nat | p <= r; r <= e] int r =
  if p >= e then p
  else if peek(bv, p, e) = ch then p
  else char_end(bv, p + 1, e, ch)

fn is_hex (b: int): bool = (b >= 48 && b <= 57) || (b >= 97 && b <= 102)

fn is_digit (b: int): bool = b >= 48 && b <= 57

fn is_alnum (b: int): bool = is_digit(b) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)

(* Whether bv[at, at + len) is len lowercase hex digits (k of them are read) *)
fun hex_run {l:agz}{n:pos}{m:nat | m <= n}{at:int}{len:nat}{k:nat | k <= len} .<len - k>.
  (bv: !$A.borrow(byte, l, n), at: int at, m: int m, k: int k, len: int len): bool =
  if k >= len then true
  else if is_hex(peek(bv, at + k, m)) then hex_run(bv, at, m, k + 1, len)
  else false

(* The end of the run of digits of bv[p, e) *)
fun digits_end {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e): [r:nat | p <= r; r <= e] int r =
  if p >= e then p
  else if is_digit(peek(bv, p, e)) then digits_end(bv, p + 1, e)
  else p

(* The end of the run of letters and digits of bv[p, e) *)
fun alnum_end {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e): [r:nat | p <= r; r <= e] int r =
  if p >= e then p
  else if is_alnum(peek(bv, p, e)) then alnum_end(bv, p + 1, e)
  else p

(* The start of the first word of bv[p, e) (a run of letters and digits) that is 40 lowercase hex digits, or ~1:
   the form of a commit pin, which a longer or shorter run of hex digits is not *)
fun find_pin_token {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e): [r:int | r == ~1 || (0 <= r && r + 40 <= e)] int r =
  if p >= e then ~1
  else if is_alnum(peek(bv, p, e)) then let
      val j = alnum_end(bv, p + 1, e)
    in
      if j - p = 40 then (if hex_run(bv, p, e, 0, 40) then p else find_pin_token(bv, j, e))
      else find_pin_token(bv, j, e)
    end
  else find_pin_token(bv, p + 1, e)

(* Whether bv[p, e) starts with the first sn bytes of s, from its byte i on *)
fun lit_here {l:agz}{n:pos}{e:nat | e <= n}{p:nat}{sn:nat}{i:nat | i <= sn} .<sn - i>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, s: string sn, sn: int sn, i: int i): bool =
  if i >= sn then true
  else if p + i >= e then false
  else if peek(bv, p + i, e) = char2int0(string_get_at(s, i)) then lit_here(bv, p, e, s, sn, i + 1)
  else false

(* Whether bv[p, e) holds the text s *)
fun has_sub {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e}{sn:nat} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, s: string sn, sn: int sn): bool =
  if p >= e then false
  else if lit_here(bv, p, e, s, sn, 0) then true
  else has_sub(bv, p + 1, e, s, sn)

fn contains_text {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e}{sn:nat}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, s: string sn): bool =
  has_sub(bv, p, e, s, g1u2i(string1_length(s)))

(* Whether bv[p, e) is exactly the text s *)
fn span_is {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e}{sn:nat}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, s: string sn): bool = let
  val len = g1u2i(string1_length(s))
in
  if e - p <> len then false else lit_here(bv, p, e, s, len, 0)
end

(* Whether bv[a, a + len) and bv[b, b + len) hold the same bytes (k are compared) *)
fun span_eq {l:agz}{n:pos}{m:nat | m <= n}{a,b:int}{len:nat}{k:nat | k <= len} .<len - k>.
  (bv: !$A.borrow(byte, l, n), a: int a, b: int b, m: int m, len: int len, k: int k): bool =
  if k >= len then true
  else if peek(bv, a + k, m) = peek(bv, b + k, m) then span_eq(bv, a, b, m, len, k + 1)
  else false

(* ------------------------------------------------------------------ *)
(* Calendar versions (keyword: pins-check): numbers separated by dots, compared number by number *)

(* The digits bv[a, ae) against bv[b, be), as numbers: ~1, 0 or 1 *)
fun cmp_same_length {l:agz}{n:pos}{m:nat | m <= n}{a,b:int}{len:nat}{k:nat | k <= len} .<len - k>.
  (bv: !$A.borrow(byte, l, n), a: int a, b: int b, m: int m, len: int len, k: int k): int =
  if k >= len then 0
  else let
    val x = peek(bv, a + k, m)
    val y = peek(bv, b + k, m)
  in
    if x < y then ~1 else if x > y then 1 else cmp_same_length(bv, a, b, m, len, k + 1)
  end

(* The first position of bv[p, e) that is no zero *)
fun zeros_end {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e): [r:nat | p <= r; r <= e] int r =
  if p >= e then p
  else if peek(bv, p, e) = 48 then zeros_end(bv, p + 1, e)
  else p

fn cmp_digits {l:agz}{n:pos}{m:nat | m <= n}{a,ae,b,be:nat | a <= ae; ae <= m; b <= be; be <= m}
  (bv: !$A.borrow(byte, l, n), a: int a, ae: int ae, b: int b, be: int be, m: int m): int = let
  val a2 = zeros_end(bv, a, ae)
  val b2 = zeros_end(bv, b, be)
  val la = ae - a2
  val lb = be - b2
in
  if la < lb then ~1
  else if la > lb then 1
  else cmp_same_length(bv, a2, b2, m, la, 0)
end

(* The version bv[a, ea) against bv[b, eb): ~1 older, 0 the same, 1 newer, 2 when one is no run of numbers
   separated by single dots (a dev version, 2026.2.21.53844dev1, is one) *)
fun ver_cmp {l:agz}{n:pos}{m:nat | m <= n}{ea,eb:nat | ea <= m; eb <= m}{a:nat | a <= ea}{b:nat | b <= eb} .<ea - a>.
  (bv: !$A.borrow(byte, l, n), a: int a, ea: int ea, b: int b, eb: int eb, m: int m): int = let
  val ae = char_end(bv, a, ea, 46)
  val be = char_end(bv, b, eb, 46)
in
  if ae = a then 2
  else if be = b then 2
  else if digits_end(bv, a, ae) <> ae then 2
  else if digits_end(bv, b, be) <> be then 2
  else let
    val c = cmp_digits(bv, a, ae, b, be, m)
  in
    if c <> 0 then c
    else if ae >= ea then (if be >= eb then 0 else ~1)
    else if be >= eb then 1
    else ver_cmp(bv, ae + 1, ea, be + 1, eb, m)
  end
end

(* ------------------------------------------------------------------ *)
(* Running git (keyword: pins-check) *)

(* The command line's span cmd[at, to) as an argument *)
fn copy_arg {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), at: pos_t, to: int): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, at, to, 4096, b)
in mk_arg(b) end

(* base...head: the pull request's own diff, from the merge base *)
fn range_arg {lc:agz}(cmd: !$A.borrow(byte, lc, 4096)): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, !g_base_at, !g_base_to, 4096, b)
  val () = bput_v(b, "...")
  val () = copy_to_builder_v(cmd, !g_head_at, !g_head_to, 4096, b)
in mk_arg(b) end

(* head:path, the file as the head has it *)
fn head_file_arg {lc:agz}{sn:nat | sn < $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), path: string sn): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, !g_head_at, !g_head_to, 4096, b)
  val () = put_char_v(b, 58)
  val () = bput_v(b, path)
in mk_arg(b) end

(* bv[at, at + 40) and the ending, as one argument *)
fn commit_arg {l:agz}{n:pos}{m:nat | m <= n}{sn:nat | sn < $B.BUILDER_CAP}
  (bv: !$A.borrow(byte, l, n), at: pos_t, m: int m, ending: string sn): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, at, at + 40, m, b)
  val () = bput_v(b, ending)
in mk_arg(b) end

(* git's output for rest in the 65536 bytes of out: its status, what was kept and whether there was more *)
fn git_wide {lo:agz}(rest: $L.listv($P.arg_entry), out: !$A.arr(byte, lo, 65536))
  : @(int, [k:nat | k <= 65536] int k, bool) = tool_output_wide("git", rest, out)

(* The diff of one path over the pull request, without context lines or renames: only the changed lines *)
fn diff_of {lc,lo:agz}{sn:nat | sn < $B.BUILDER_CAP}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, out: !$A.arr(byte, lo, 65536))
  : @(int, [k:nat | k <= 65536] int k, bool) =
  git_wide(word("diff", word("--no-color", word("--no-ext-diff", word("--no-renames", word("-U0",
    $L.list_vt_cons(range_arg(cmd), word("--", word(path, $L.list_vt_nil())))))))), out)

(* git -C dir rest, the dir being the checkout that holds the pin's repository: which 0 the compiler's, 1 the package repository's *)
fn dir_known (which: int): bool =
  if which = 0 then !g_compiler_at >= 0 else repository_known(!g_repo_at)

fn dir_arg {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), which: int): $P.arg_entry =
  if which = 0 then copy_arg(cmd, !g_compiler_at, !g_compiler_to) else repository_arg(cmd, !g_repo_at, !g_repo_to)

fn in_dir {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), which: int, rest: $L.listv($P.arg_entry))
  : $L.listv($P.arg_entry) = $L.list_vt_cons(literal_arg("-C"), $L.list_vt_cons(dir_arg(cmd, which), rest))

fn say_dir {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), which: int): void =
  if which = 0 then print_borrow(cmd, !g_compiler_at, !g_compiler_to, 4096)
  else if !g_repo_at >= 0 then print_borrow(cmd, !g_repo_at, !g_repo_to, 4096)
  else print! ("$BATS_REPOSITORY")

(* ------------------------------------------------------------------ *)
(* The verdicts and their exit statuses (keyword: pins-check) *)

(* The start of a NOT OK line about a path; the reason follows, then a newline *)
fn not_ok_head (path: string): void = let
  val () = print! ("NOT OK: ", path, ": ")
  val () = (!g_failures := !g_failures + 1)
in (if get_exit_code() = 0 then set_exit_code(1) else ()) end

fn not_ok (path: string, why: string): void = let
  val () = not_ok_head(path)
  val () = print! (why)
in print_newline() end

fn git_error (what: string): void = let
  val () = prerr! ("error: bats pins-check: ", what)
  val () = prerr_newline()
in set_exit_code(2) end

fn dir_missing (which: int): void =
  if which = 0 then git_error("the checkout of the compiler is not named: --compiler <dir>")
  else git_error("the package repository is not named: --repository <dir>")

(* ------------------------------------------------------------------ *)
(* A pin: 40 lowercase hex digits that a commit of its repository's checkout has (keyword: pins-check) *)

(* Whether the checkout has the commit bv[at, at + 40) *)
fn commit_exists {lc,lb:agz}{n:pos}{m:nat | m <= n}
  (cmd: !$A.borrow(byte, lc, 4096), which: int, bv: !$A.borrow(byte, lb, n), at: pos_t, m: int m): bool =
  git_status(in_dir(cmd, which, word("cat-file", word("-e",
    $L.list_vt_cons(commit_arg(bv, at, m, "^{commit}"), $L.list_vt_nil()))))) = 0

(* The required commit (--require-contains) against the pin bv[at, at + 40): 1 when the checkout has the required
   commit, and then the pin must have it as an ancestor or be it; 0 when the checkout does not have it *)
fn required_in {lc,lb:agz}{n:pos}{m:nat | m <= n}{sn:nat | sn < $B.BUILDER_CAP}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, which: int, bv: !$A.borrow(byte, lb, n), at: pos_t, m: int m): int =
  if !g_require_at < 0 then 0
  else let
    var req : $B.builder_v = $B.create()
    val () = copy_to_builder_v(cmd, !g_require_at, !g_require_to, 4096, req)
    val () = bput_v(req, "^{commit}")
    val has = git_status(in_dir(cmd, which, word("cat-file", word("-e", $L.list_vt_cons(mk_arg(req), $L.list_vt_nil())))))
  in
    if has <> 0 then 0
    else let
      val contained = git_status(in_dir(cmd, which, word("merge-base", word("--is-ancestor",
        $L.list_vt_cons(copy_arg(cmd, !g_require_at, !g_require_to),
        $L.list_vt_cons(commit_arg(bv, at, m, ""), $L.list_vt_nil()))))))
    in
      if contained = 0 then 1
      else let
        val () = not_ok_head(path)
        val () = print! ("the pin ")
        val () = print_borrow(bv, at, at + 40, m)
        val () = print! (" does not contain the required commit ")
        val () = print_borrow(cmd, !g_require_at, !g_require_to, 4096)
        val () = print_newline()
      in 1 end
    end
  end

(* A pin bv[at, at + 40) that moved: 0 when its checkout has no such commit (said), else 1, or 2 when the required
   commit was looked for in this checkout *)
fn pin_commit {lc,lb:agz}{n:pos}{m:nat | m <= n}{sn:nat | sn < $B.BUILDER_CAP}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, which: int, bv: !$A.borrow(byte, lb, n), at: pos_t, m: int m): int =
  if ~dir_known(which) then let
    val () = dir_missing(which)
  in 0 end
  else if ~commit_exists(cmd, which, bv, at, m) then let
    val () = not_ok_head(path)
    val () = print! ("the pin ")
    val () = print_borrow(bv, at, at + 40, m)
    val () = print! (" is not a commit of ")
    val () = say_dir(cmd, which)
    val () = print_newline()
  in 0 end
  else if required_in(cmd, path, which, bv, at, m) = 1 then 2
  else 1

(* The new pin bv[at, at + 40) against the old one bv[old_at, old_at + 40): the old is an ancestor of the new *)
fn pin_ahead {lc,lb:agz}{n:pos}{m:nat | m <= n}{sn:nat | sn < $B.BUILDER_CAP}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, which: int, bv: !$A.borrow(byte, lb, n), at: pos_t, old_at: pos_t, m: int m): void = let
  val status = git_status(in_dir(cmd, which, word("merge-base", word("--is-ancestor",
    $L.list_vt_cons(commit_arg(bv, old_at, m, ""), $L.list_vt_cons(commit_arg(bv, at, m, ""), $L.list_vt_nil()))))))
in
  if status = 0 then ()
  else if status = 1 then let
    (* not ahead: behind when the new pin is an ancestor of the old, else the two have diverged (the old one was never on the
       history of the new, as a commit that a rewrite of main dropped is) and the move is said, not refused *)
    val behind = git_status(in_dir(cmd, which, word("merge-base", word("--is-ancestor",
      $L.list_vt_cons(commit_arg(bv, at, m, ""), $L.list_vt_cons(commit_arg(bv, old_at, m, ""), $L.list_vt_nil()))))))
  in
    if behind = 0 then let
      val () = not_ok_head(path)
      val () = print! ("the new pin ")
      val () = print_borrow(bv, at, at + 40, m)
      val () = print! (" is behind the old pin ")
      val () = print_borrow(bv, old_at, old_at + 40, m)
      val () = print_newline()
    in () end
    else let
      val () = print! ("note: ", path, ": the old pin ")
      val () = print_borrow(bv, old_at, old_at + 40, m)
      val () = print! (" is not an ancestor of the new pin ")
      val () = print_borrow(bv, at, at + 40, m)
      val () = print! (" (the two have diverged)")
    in print_newline() end
  end
  else let
    val () = not_ok_head(path)
    val () = print! ("the old pin ")
    val () = print_borrow(bv, old_at, old_at + 40, m)
    val () = print! (" is not a commit of ")
    val () = say_dir(cmd, which)
    val () = print_newline()
  in () end
end

(* The old line of a pin file (bv[b, m) is the diff's hunk): when there is one it is a pin too, and the new pin is ahead of it *)
fn old_pin {lc,lb:agz}{n:pos}{m:nat | m <= n}{b:nat | b <= m}{sn:nat | sn < $B.BUILDER_CAP}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, which: int, bv: !$A.borrow(byte, lb, n), b: int b, m: int m, at: pos_t): void = let
  val os = find_prefix(bv, b, m, 45)
in
  if os < 0 then ()
  else let
    val oe = line_end(bv, os + 1, m)
  in
    if oe - (os + 1) <> 40 then not_ok(path, "the old line is not a pin of 40 hex digits")
    else if ~hex_run(bv, os + 1, m, 0, 40) then not_ok(path, "the old line is not a pin of 40 lowercase hex digits")
    else pin_ahead(cmd, path, which, bv, at, os + 1, m)
  end
end

(* The new pin of a pin file *)
fn new_pin {lc,lb:agz}{n:pos}{m:nat | m <= n}{b:nat | b <= m}{ps:nat | ps < m}{sn:nat | sn < $B.BUILDER_CAP}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, which: int, bv: !$A.borrow(byte, lb, n), b: int b, m: int m, ps: int ps): int = let
  val pe = line_end(bv, ps + 1, m)
in
  if pe - (ps + 1) <> 40 then let
    val () = not_ok(path, "the new line is not a pin of 40 hex digits")
  in 0 end
  else if ~hex_run(bv, ps + 1, m, 0, 40) then let
    val () = not_ok(path, "the new line is not a pin of 40 lowercase hex digits")
  in 0 end
  else let
    val here = pin_commit(cmd, path, which, bv, ps + 1, m)
    val () = (if here >= 1 then old_pin(cmd, path, which, bv, b, m, ps + 1) else ())
  in (if here = 2 then 1 else 0) end
end

(* A pin file the diff touches: it ends up holding one line, a pin that exists, ahead of the one before.
   Answers 1 when the required commit was looked for in the checkout of its pin. *)
fn pin_file {lc:agz}{sn:nat | sn < $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), path: string sn, which: int): int = let
  val buf = $A.alloc<byte>(65536)
  val @(status, kept, longer) = diff_of(cmd, path, buf)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val before = !g_failures
  val resolved = (if status <> 0 then let
      val () = git_error("git did not answer for the diff of a pin file")
    in 0 end
    else if longer then let
      val () = not_ok(path, "the diff is longer than a pin move is")
    in 0 end
    else let
      val b = body_start(bv, 0, kept)
      val plus = count_prefix(bv, b, kept, 43, 0)
      val minus = count_prefix(bv, b, kept, 45, 0)
    in
      if plus <> 1 then let
        val () = not_ok(path, "the file does not end up holding exactly one line (deleted, or more than one new line)")
      in 0 end
      else if minus > 1 then let
        val () = not_ok(path, "the file had more than one line")
      in 0 end
      else let
        val ps = find_prefix(bv, b, kept, 43)
      in
        if ps < 0 then 0 else new_pin(cmd, path, which, bv, b, kept, ps)
      end
    end): int
  val () = (if !g_failures = before && get_exit_code() = 0 then println! ("ok   ", path) else ())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in resolved end

(* ------------------------------------------------------------------ *)
(* A file that equals a pin-audit template with its holes filled (keyword: pins-check template, bats#711) *)

(* The text bv[0, n) with the prefix before it and the suffix after it, as one argument *)
fn text_arg {l:agz}{n:pos}{m:nat | m <= n}{sp,ss:nat | sp < $B.BUILDER_CAP; ss < $B.BUILDER_CAP}
  (lead: string sp, bv: !$A.borrow(byte, l, n), m: int m, max: int n, tail: string ss): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, lead)
  val () = copy_to_builder_v(bv, 0, m, max, b)
  val () = bput_v(b, tail)
in mk_arg(b) end

(* The head's revision with the prefix before it, as one argument *)
fn head_text_arg {lc:agz}{sp:nat | sp < $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), lead: string sp): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, lead)
  val () = copy_to_builder_v(cmd, !g_head_at, !g_head_to, 4096, b)
in mk_arg(b) end

(* The checkout --repository names with the suffix after it, as one argument *)
fn repository_text_arg {lc:agz}{ss:nat | ss < $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), tail: string ss): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, !g_repo_at, !g_repo_to, 4096, b)
  val () = bput_v(b, tail)
in mk_arg(b) end

(* The audit of the checkout --repository names, run on the head's file in a directory made for it: 0 when it says the file is a template
   with its holes filled (`pin_audit --check` of that file alone says "1 passed by a template"; an allowlisted hash is not a pass), 3 when
   tools/pin-audit/dist/debug/pin_audit is not built there, 1 otherwise. It is the audit's own judgement and not a second copy of it.
   Direct calls, no shell of ours: `test -x` for the build, `mktemp -d` for the directory, `git --work-tree=<dir> restore --source=<head>`
   to put the head's file in it (git makes its directories and touches no index), the file package for the list of changed paths (one line),
   `env -C <repository>` to run the audit in the checkout (the audit reads the templates and the allowlist of its working directory; the
   process package has a spawn with a directory, helpers.bats has no capture that takes it), and `rm -rf` (keyword: pins-check template) *)
fn template_equal_bytes {lc,lp:agz}{pk:nat | pk <= $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), pbv: !$A.borrow(byte, lp, $B.BUILDER_CAP), pk: int pk): int =
  if ~repository_known(!g_repo_at) then 1
  else let
    val probe = $A.alloc<byte>(4096)
    val @(built, _) = tool_output("test", word("-x", $L.list_vt_cons(repository_text_arg(cmd, "/tools/pin-audit/dist/debug/pin_audit"), $L.list_vt_nil())), probe)
    val () = $A.free<byte>(probe)
  in
    if built <> 0 then 3
    else let
      val dir = $A.alloc<byte>(4096)
      val @(made, dir_len) = tool_output("mktemp", word("-d", $L.list_vt_nil()), dir)
      val @(dir_fz, dir_bv) = $A.freeze<byte>(dir)
      val named = (if made <> 0 then 0 else if dir_len <= 1 then 0 else if peek(dir_bv, dir_len - 1, 4096) = 10 then dir_len - 1 else dir_len): [k:nat | k <= 4096] int k
      val verdict = (if named <= 0 then 1
        else if named > 4000 then 1
        else let
          val put = $A.alloc<byte>(4096)
          val @(restored, _) = tool_output("git", $L.list_vt_cons(text_arg("--work-tree=", dir_bv, named, 4096, ""),
            word("restore", $L.list_vt_cons(head_text_arg(cmd, "--source="), word("--", $L.list_vt_cons(text_arg("", pbv, pk, 524288, ""), $L.list_vt_nil()))))), put)
          val () = $A.free<byte>(put)
          val listed = (if restored <> 0 then false else let
              var where_b : $B.builder_v = $B.create()
              val () = copy_to_builder_v(dir_bv, 0, named, 4096, where_b)
              val () = bput_v(where_b, "/changes.txt")
              val @(where_arr, where_len) = $B.into_arr(where_b)
              val @(where_fz, where_bv) = $A.freeze<byte>(where_arr)
              var line : $B.builder_v = $B.create()
              val () = copy_to_builder_v(pbv, 0, pk, 524288, line)
              val () = put_char_v(line, 10)
              val ok = (case+ write_settled(where_bv, where_len, write_file_from_builder_m(where_bv, where_len, line)) of
                | ~Settled() => true
                | ~Failed() => false): bool
              val () = $A.drop<byte>(where_fz, where_bv)
              val () = $A.free<byte>($A.thaw<byte>(where_fz))
            in ok end): bool
        in
          if ~listed then 1
          else let
            val out = $A.alloc<byte>(65536)
            val @(audited, kept, _) = tool_output_wide("env", $L.list_vt_cons(literal_arg("-C"), $L.list_vt_cons(copy_arg(cmd, !g_repo_at, !g_repo_to),
              word("tools/pin-audit/dist/debug/pin_audit", word("--check", word("head", $L.list_vt_cons(text_arg("", dir_bv, named, 4096, ""),
              $L.list_vt_cons(text_arg("", dir_bv, named, 4096, "/changes.txt"), $L.list_vt_nil()))))))), out)
            val @(out_fz, out_bv) = $A.freeze<byte>(out)
            val passed = (audited = 0 && contains_text(out_bv, 0, kept, "1 passed by a template")): bool
            val () = $A.drop<byte>(out_fz, out_bv)
            val () = $A.free<byte>($A.thaw<byte>(out_fz))
          in (if passed then 0 else 1) end
        end): int
      val () = (if named > 0 then let
          val gone = $A.alloc<byte>(4096)
          val _ = tool_output("rm", word("-rf", word("--", $L.list_vt_cons(text_arg("", dir_bv, named, 4096, ""), $L.list_vt_nil()))), gone)
        in $A.free<byte>(gone) end
        else ())
      val () = $A.drop<byte>(dir_fz, dir_bv)
      val () = $A.free<byte>($A.thaw<byte>(dir_fz))
    in verdict end
  end

(* template_equal_bytes of the path a builder holds (the builder is used up) *)
fn template_equal_builder {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), path: $B.builder_v): int = let
  val @(arr, len) = $B.to_arr(path)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val verdict = template_equal_bytes(cmd, bv, len)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in verdict end

(* Whether the file `path` of the head is a template with its holes filled: 0 yes, 3 the audit is not built, 1 otherwise *)
fn template_equal {lc:agz}{sn:nat | sn < $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), path: string sn): int = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, path)
in template_equal_builder(cmd, b) end

(* The same for the file bv[a, e) of a diff's header *)
fn template_equal_span {lc,lb:agz}{n:pos}{m:nat | m <= n}{a:nat}
  (cmd: !$A.borrow(byte, lc, 4096), bv: !$A.borrow(byte, lb, n), a: int a, e: int, m: int m): int = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(bv, a, e, m, b)
in template_equal_builder(cmd, b) end

(* Whether the templates of the checkout --repository names (tools/pin-audit/templates, the working tree the audit reads) are shown to be those of the
   commit the head's .github/repository-version names: true only when `git diff --quiet <commit> -- tools/pin-audit/templates` there says they are
   the same; false when they differ and when that could not be had (no such file at the head, the commit is not in the checkout), since the audit's
   templates are then not shown to be the pin's. The relock writes a workflow file from the template of the commit it pins, so an audit of another
   commit judges another text (bats#743) *)
fn checkout_has_pin_templates {lc:agz}(cmd: !$A.borrow(byte, lc, 4096)): bool = let
  val pin = $A.alloc<byte>(4096)
  val @(shown, kept) = tool_output("git", word("show", $L.list_vt_cons(head_file_arg(cmd, ".github/repository-version"), $L.list_vt_nil())), pin)
  val @(pin_fz, pin_bv) = $A.freeze<byte>(pin)
  val verdict = (if shown <> 0 then false
    else if kept < 40 then false
    else if kept > 4096 then false
    else if ~hex_run(pin_bv, 0, 4096, 0, 40) then false
    else let
      val diff = $A.alloc<byte>(4096)
      val @(same, _) = tool_output("git", $L.list_vt_cons(literal_arg("-C"), $L.list_vt_cons(repository_text_arg(cmd, ""),
        word("diff", word("--quiet", $L.list_vt_cons(commit_arg(pin_bv, 0, 4096, ""), word("--", word("tools/pin-audit/templates", $L.list_vt_nil()))))))), diff)
      val () = $A.free<byte>(diff)
    in (if same = 0 then true else false) end): bool
  val () = $A.drop<byte>(pin_fz, pin_bv)
  val () = $A.free<byte>($A.thaw<byte>(pin_fz))
in verdict end

(* Why a refused file may be a template the audit could not judge: 3 the audit is not built in the package repository, 4 its templates are those of
   another commit than the head's repository-version, 0 neither *)
fn audit_trouble {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), equal: int): int =
  if equal = 3 then 3
  else if equal <> 1 then 0
  else if checkout_has_pin_templates(cmd) then 0
  else 4

(* The reason of audit_trouble 3 or 4, after the head of a note *)
fn audit_reason (trouble: int): void = let
  val () = (if trouble = 3
    then print! ("the audit is not built in the package repository (tools/pin-audit/dist/debug/pin_audit), so a file equal to a template is not recognised")
    else print! ("the templates of the package repository checkout (tools/pin-audit/templates) are not those of the commit of .github/repository-version (or that could not be told), so a file the relock wrote from that commit's template is not recognised: check out that commit there and build tools/pin-audit"))
in print_newline() end

(* Said when a file the line rule refused might be a template, and the audit that would say so is not built or is of another commit *)
fn audit_note {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), path: string, equal: int): void = let
  val trouble = audit_trouble(cmd, equal)
in
  if trouble = 0 then ()
  else let
    val () = print! ("note: ", path, ": ")
  in audit_reason(trouble) end
end

(* ------------------------------------------------------------------ *)
(* A workflow: every changed line is a pin, and a pin of the compiler or the package repository exists (keyword: pins-check) *)

fn say_line {l:agz}{n:pos}{m:nat | m <= n}(bv: !$A.borrow(byte, l, n), p: pos_t, e: int, m: int m): void = let
  val () = print_borrow(bv, p, e, m)
in print_newline() end

(* The first position of bv[p, e) that is no space, or e *)
fun spaces_end {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e): [r:nat | p <= r; r <= e] int r =
  if p >= e then p
  else if peek(bv, p, e) = 32 then spaces_end(bv, p + 1, e)
  else p

(* Whether the changed line bv[p, e) (p after its +/-) is `uses: <owner>/<repo>/<path>@<40 hex> # <comment>` (after an optional `- ` of a step) and nothing else, the pin starting at t
   (keyword: pins-check uses line) *)
fn uses_pin_line {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e}{t:nat}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, t: int t): bool = let
  val q = spaces_end(bv, p, e)
  val u = (if lit_here(bv, q, e, "uses: ", 6, 0) then q
    else if lit_here(bv, q, e, "- uses: ", 8, 0) then q + 2
    else ~1): int
in
  if u < 0 then false
  else if t < u + 6 + 2 then false
  else if peek(bv, t - 1, e) <> 64 then false
  else if t + 44 > e then false
  else lit_here(bv, t + 40, e, " # ", 3, 0)
end

(* How far from p the first position of bv[p, e) is that holds the text s from there on, or ~1 *)
fun find_lit {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e}{sn:nat} .<e - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, s: string sn, sn: int sn): [k:int | ~1 <= k; k < e - p] int k =
  if p >= e then ~1
  else if lit_here(bv, p, e, s, sn, 0) then 0
  else let val k = find_lit(bv, p + 1, e, s, sn) in (if k < 0 then ~1 else k + 1) end

(* The end of the span in the first removed line of the hunks bv[p, m) that holds bv[q, q + len) right after its -, or ~1: the position after the span,
   which is no later than that line's end (the rest of the removed line is read from there on) *)
fun find_removed_with {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{q:nat}{len:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, q: int q, len: int len): [r:int | ~1 <= r; r <= m] int r =
  if p >= m then ~1
  else if peek(bv, p, m) <> 45 then find_removed_with(bv, next_line(bv, p, m), m, q, len)
  else if line_end(bv, p, m) < p + 1 + len then find_removed_with(bv, next_line(bv, p, m), m, q, len)
  else if span_eq(bv, p + 1, q, m, len, 0) then p + 1 + len
  else find_removed_with(bv, next_line(bv, p, m), m, q, len)

(* Whether the hunks bv[p, m) have a removed line that is bv[q, q + len), then 40 hex digits and ` # `: the line a new `uses:` line replaces
   (the indentation, the owner and the repository are the same, only the commit and the tag move; the step's name is not compared; bats#710) *)
fun find_replaced {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{q:nat}{len:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, q: int q, len: int len): bool =
  if p >= m then false
  else let
    val e = line_end(bv, p, m)
  in
    if peek(bv, p, m) = 45 && e >= p + 1 + len + 43 && span_eq(bv, p + 1, q, m, len, 0)
       && hex_run(bv, p + 1 + len, m, 0, 40) && lit_here(bv, p + 1 + len + 40, e, " # ", 3, 0) then true
    else find_replaced(bv, next_line(bv, p, m), m, q, len)
  end

(* Whether the hunks bv[p, m) have a line that starts with sign and is the changed line bv[q, q + len) + 40 hex digits + bv[s, s + slen) and nothing more:
   the same line with another commit (the counterpart of a moved pin in a `run:` line, bats#795) *)
fun find_moved {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{q:nat}{len:nat}{s:nat}{slen:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, sign: int, q: int q, len: int len, s: int s, slen: int slen): bool =
  if p >= m then false
  else let
    val e = line_end(bv, p, m)
  in
    if peek(bv, p, m) = sign && e = p + 1 + len + 40 + slen && span_eq(bv, p + 1, q, m, len, 0)
       && hex_run(bv, p + 1 + len, m, 0, 40) && span_eq(bv, p + 1 + len + 40, s, m, slen, 0) then true
    else find_moved(bv, next_line(bv, p, m), m, sign, q, len, s, slen)
  end

(* How a changed line bv[p, e) (p after its +/-) with the pin at t is judged as the `run:` line that installs a tool from a git commit
   (`run: pipx run --spec "git+https://github.com/<owner>/<repo>@<40 hex>"` and the rest of the line, whose commit is the only part that moves): 0 it is
   no such line, 1 it is one with no counterpart (the line of the other sign that is the same but for its commit), 2 it has one. The line the
   judgement is made of is the one a workflow of the comment-stripped form has, which is no template, so the audit does not pass it (keyword: pins-check run line, bats#795) *)
fn pipx_move {l:agz}{n:pos}{m:nat | m <= n}{h:nat | h <= m}{e:nat | e <= m}{p:nat | p <= e}{t:nat | p < t; t + 40 <= e}
  (bv: !$A.borrow(byte, l, n), hunk_at: int h, m: int m, p: int p, e: int e, t: int t, sign: int): int = let
  val q = spaces_end(bv, p, e)
in
  if ~lit_here(bv, q, e, "run: pipx run --spec \"git+https://github.com/", 45, 0) then 0
  else if peek(bv, t - 1, e) <> 64 then 0
  else if peek(bv, t + 40, e) <> 34 then 0
  else if find_moved(bv, hunk_at, m, (if sign = 43 then 45 else 43), p, t - p, t + 40, e - (t + 40)) then 2
  else 1
end

(* Whether bv[p, e) holds the text s from p on *)
fn starts_at {l:agz}{n:pos}{e:nat | e <= n}{p:nat}{sn:nat}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, s: string sn): bool =
  lit_here(bv, p, e, s, g1u2i(string1_length(s)), 0)

(* The start of the 40 lowercase hex digits that follow the text s at p, or ~1 when bv[p, e) is not s and then such a pin *)
fn pin_after {l:agz}{n:pos}{e:nat | e <= n}{p:nat}{sn:nat}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, s: string sn): [r:int | r == ~1 || (0 <= r && r + 40 <= e)] int r = let
  val len = g1u2i(string1_length(s))
in
  if p + len + 40 > e then ~1
  else if ~starts_at(bv, p, e, s) then ~1
  else if ~hex_run(bv, p + len, e, 0, 40) then ~1
  else p + len
end

(* The pin of the line bv[p, e) when it is `tools-ref: <40 hex>` and nothing else, else ~1 *)
fn tools_ref_pin {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e): [r:int | r == ~1 || (0 <= r && r + 40 <= e)] int r = let
  val at = pin_after(bv, spaces_end(bv, p, e), e, "tools-ref: ")
in
  if at < 0 then ~1
  else if at + 40 <> e then ~1
  else at
end

(* Each changed line of the hunks bv[p, m), a comment line (the first byte that is no space is #) being no code: the sum of the answers of pin_commit for the new lines of the compiler's or the package repository's
   workflows, in the form 1 when the required commit was looked for *)
fun workflow_lines {lc,lb:agz}{n:pos}{m:nat | m <= n}{h:nat | h <= m}{p:nat | p <= m}{sn:nat | sn < $B.BUILDER_CAP}{u:int} .<m - p>.
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, strict: bool, tpl: bool, bv: !$A.borrow(byte, lb, n), hunk_at: int h, p: int p, m: int m, resolved: int, use_pin: int u): int =
  if p >= m then resolved
  else let
    val e = line_end(bv, p, m)
    val c = peek(bv, p, m)
    val next = next_line(bv, p, m)
  in
    if c <> 43 && c <> 45 then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin)
    else if e < p + 1 then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin)
    else if peek(bv, spaces_end(bv, p + 1, e), e) = 35 then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin)
    else let
      val t = find_pin_token(bv, p + 1, e)
    in
      if t < 0 then
        (if tpl then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin) else let
          val () = not_ok_head(path)
          val () = print! ("a changed line holds no pin of 40 hex digits: ")
          val () = say_line(bv, p, e, m)
        in workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin) end)
      else if tools_ref_pin(bv, p + 1, e) >= 0 then
        (if c = 45 || tpl then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin)
        else if use_pin >= 0 && span_eq(bv, use_pin, t, m, 40, 0) then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin)
        else let
          val () = not_ok_head(path)
          val () = print! ("the tools-ref is not the commit of the pin of the uses line before it: ")
          val () = say_line(bv, p, e, m)
        in workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin) end)
      else if strict && ~uses_pin_line(bv, p + 1, e, t) then
        (if tpl then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin) else let
          val moved = (if t <= p + 1 then 0 else pipx_move(bv, hunk_at, m, p + 1, e, t, c)): int
        in
          if moved = 2 then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin)
          else let
            val () = not_ok_head(path)
            val () = (if moved = 0 then print! ("a changed line is not a `uses: <owner>/<repo>/<path>@<40 hex> # <comment>` line: ")
              else if c = 43 then print! ("a changed line is not the removed line with another commit: ")
              else print! ("a changed line is not the added line with another commit: "))
            val () = say_line(bv, p, e, m)
          in workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin) end
        end)
      else if c = 45 then workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin)
      else let
        val which = (if contains_text(bv, p + 1, e, "bats-lang/repository-prototype/") then 1
          else if contains_text(bv, p + 1, e, "bats-lang/bats/") then 0
          else ~1): int
        val replaced = (if which >= 0 || ~strict || tpl then true
          else if t <= p + 1 then false
          else find_replaced(bv, hunk_at, m, p + 1, t - (p + 1))): bool
      in
        if ~replaced then let
          val () = not_ok_head(path)
          val () = print! ("the line is not the removed line with another commit and tag: ")
          val () = say_line(bv, p, e, m)
        in workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved, use_pin) end
        else let
          val here = (if which >= 0 then pin_commit(cmd, path, which, bv, t, m) else 0): int
          val counted = (if here = 2 then 1 else 0): int
          val use_pin_here = (if uses_pin_line(bv, p + 1, e, t) then t else use_pin): [r:int] int r
        in workflow_lines(cmd, path, strict, tpl, bv, hunk_at, next, m, resolved + counted, use_pin_here) end
      end
    end
  end

(* How many changed lines of the hunks bv[p, m) start with sign (43 added, 45 removed) and are `tools-ref: <40 hex>` and nothing else *)
fun count_tools_ref {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, sign: int): int =
  if p >= m then 0
  else let
    val e = line_end(bv, p, m)
    val here = (if peek(bv, p, m) <> sign then 0
      else if e < p + 1 then 0
      else if tools_ref_pin(bv, p + 1, e) >= 0 then 1
      else 0): int
  in here + count_tools_ref(bv, next_line(bv, p, m), m, sign) end

(* The changed lines of one workflow file: its tools-ref lines added are as many as the ones removed (the copy of a pin moves, it is neither dropped nor
   repeated: the count text-lint.yml's rule makes with exactly one), then each changed line (keyword: pins-check tools-ref) *)
fn workflow_changes {lc,lb:agz}{n:pos}{m:nat | m <= n}{h:nat | h <= m}{sn:nat | sn < $B.BUILDER_CAP}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, strict: bool, tpl: bool, bv: !$A.borrow(byte, lb, n), hunks: int h, m: int m): int = let
  val added = count_tools_ref(bv, hunks, m, 43)
  val removed = count_tools_ref(bv, hunks, m, 45)
  val () = (if tpl || added = removed then ()
    else let
      val () = not_ok_head(path)
    in println! ("a tools-ref line is added or removed without its pair: ", added, " added, ", removed, " removed") end)
in workflow_lines(cmd, path, strict, tpl, bv, hunks, hunks, m, 0, ~1) end

fn workflow_file {lc:agz}{sn:nat | sn < $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), path: string sn, strict: bool): int = let
  val buf = $A.alloc<byte>(65536)
  val @(status, kept, longer) = diff_of(cmd, path, buf)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val before = !g_failures
  val equal = template_equal(cmd, path)
  val resolved = (if status <> 0 then let
      val () = git_error("git did not answer for the diff of a workflow")
    in 0 end
    else if longer then let
      val () = not_ok(path, "the diff is longer than a pin move is")
    in 0 end
    else let
      val hunks = body_start(bv, 0, kept)
    in workflow_changes(cmd, path, strict, equal = 0, bv, hunks, kept) end): int
  val () = (if !g_failures > before then audit_note(cmd, path, equal) else ())
  val () = (if !g_failures = before && get_exit_code() = 0 then println! ("ok   ", path) else ())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in resolved end

(* ------------------------------------------------------------------ *)
(* text-lint.yml: its changed lines are the pin of text-lint-check.yml and the tools-ref copy of it, one commit (keyword: pins-check text-lint pin) *)

(* The start of the 40 lowercase hex digits of `uses: bats-lang/repository-prototype/.github/workflows/<wf>@<40 hex>` at p, or ~1 *)
fn pin_after_wf {l:agz}{n:pos}{e:nat | e <= n}{p:nat}{sw:nat}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, wf: string sw): [r:int | r == ~1 || (0 <= r && r + 40 <= e)] int r = let
  val head = "uses: bats-lang/repository-prototype/.github/workflows/"
  val hl = g1u2i(string1_length(head))
  val wl = g1u2i(string1_length(wf))
in
  if p + hl + wl + 41 > e then ~1
  else if ~starts_at(bv, p, e, head) then ~1
  else if ~lit_here(bv, p + hl, e, wf, wl, 0) then ~1
  else if peek(bv, p + hl + wl, e) <> 64 then ~1
  else if ~hex_run(bv, p + hl + wl + 1, e, 0, 40) then ~1
  else p + hl + wl + 1
end

(* The pin of the line bv[p, e) when it is `uses: bats-lang/repository-prototype/.github/workflows/<wf>@<40 hex> # <comment>`
   (indented by spaces, a comment of at least one byte), else ~1 *)
fn reusable_uses {l:agz}{n:pos}{e:nat | e <= n}{p:nat | p <= e}{sw:nat}
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, wf: string sw): [r:int | r == ~1 || (0 <= r && r + 40 <= e)] int r = let
  val at = pin_after_wf(bv, spaces_end(bv, p, e), e, wf)
in
  if at < 0 then ~1
  else if at + 44 > e then ~1
  else if ~starts_at(bv, at + 40, e, " # ") then ~1
  else at
end

(* What the changed lines of a caller of one reusable workflow wf add up to: one new uses line and one new tools-ref line, the same commit.
   up and rp are the starts of the pins of the new lines (nup and nrp of them); resolved is the sum of the answers of pin_commit *)
fn reusable_end {lb:agz}{n:pos}{m:nat | m <= n}{sn:nat | sn < $B.BUILDER_CAP}{up,rp:int}
  (path: string sn, wf: string, tpl: bool, bv: !$A.borrow(byte, lb, n), m: int m, up: int up, nup: int, rp: int rp, nrp: int, resolved: int): int =
  if tpl then resolved
  else if nup <> 1 || nrp <> 1 then let
    val () = not_ok_head(path)
    val () = print! ("a pin move adds exactly one uses line of ", wf, " and one tools-ref line")
    val () = print_newline()
  in 0 end
  else if ~span_eq(bv, up, rp, m, 40, 0) then let
    val () = not_ok_head(path)
    val () = print! ("the tools-ref is not the commit of the ", wf, " pin")
    val () = print_newline()
  in 0 end
  else resolved

(* Each changed line of the hunks bv[p, m): the uses line or the tools-ref line, whatever its sign (a comment is no exception);
   a new line's pin is looked up in the package repository *)
fun reusable_lines {lc,lb:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{sn:nat | sn < $B.BUILDER_CAP}{sw:nat}{up,rp:int} .<m - p>.
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, wf: string sw, tpl: bool, bv: !$A.borrow(byte, lb, n), p: int p, m: int m,
   up: int up, nup: int, rp: int rp, nrp: int, resolved: int): int =
  if p >= m then reusable_end(path, wf, tpl, bv, m, up, nup, rp, nrp, resolved)
  else let
    val e = line_end(bv, p, m)
    val c = peek(bv, p, m)
    val next = next_line(bv, p, m)
  in
    if c <> 43 && c <> 45 then reusable_lines(cmd, path, wf, tpl, bv, next, m, up, nup, rp, nrp, resolved)
    else if e < p + 1 then reusable_lines(cmd, path, wf, tpl, bv, next, m, up, nup, rp, nrp, resolved)
    else let
      val u = reusable_uses(bv, p + 1, e, wf)
      val r = tools_ref_pin(bv, p + 1, e)
    in
      if u < 0 && r < 0 then
        (if tpl then reusable_lines(cmd, path, wf, tpl, bv, next, m, up, nup, rp, nrp, resolved) else let
          val () = not_ok_head(path)
          val () = print! ("a changed line is neither the ", wf, " pin nor its tools-ref: ")
          val () = say_line(bv, p, e, m)
        in reusable_lines(cmd, path, wf, tpl, bv, next, m, up, nup, rp, nrp, resolved) end)
      else if c = 45 then reusable_lines(cmd, path, wf, tpl, bv, next, m, up, nup, rp, nrp, resolved)
      else let
        val here = (if u >= 0 then pin_commit(cmd, path, 1, bv, u, m) else 0): int
        val counted = (if here = 2 then 1 else 0): int
      in
        if u >= 0 then reusable_lines(cmd, path, wf, tpl, bv, next, m, u, nup + 1, rp, nrp, resolved + counted)
        else reusable_lines(cmd, path, wf, tpl, bv, next, m, up, nup, r, nrp + 1, resolved + counted)
      end
    end
  end

(* The caller path of one reusable workflow wf: its changed lines are the pin of wf and the tools-ref copy (keyword: pins-check text-lint pin) *)
fn reusable_file {lc:agz}{sn:nat | sn < $B.BUILDER_CAP}{sw:nat}
  (cmd: !$A.borrow(byte, lc, 4096), path: string sn, wf: string sw): int = let
  val buf = $A.alloc<byte>(65536)
  val @(status, kept, longer) = diff_of(cmd, path, buf)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val before = !g_failures
  val equal = template_equal(cmd, path)
  val resolved = (if status <> 0 then let
      val () = git_error("git did not answer for the diff of a workflow")
    in 0 end
    else if longer then let
      val () = not_ok(path, "the diff is longer than a pin move is")
    in 0 end
    else reusable_lines(cmd, path, wf, equal = 0, bv, body_start(bv, 0, kept), kept, ~1, 0, ~1, 0, 0)): int
  val () = (if !g_failures > before then audit_note(cmd, path, equal) else ())
  val () = (if !g_failures = before && get_exit_code() = 0 then println! ("ok   ", path) else ())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in resolved end

(* ------------------------------------------------------------------ *)
(* bats.lock: its new lines are well formed, move forward, and have the sha256 of the sidecar (keyword: pins-check) *)

(* The start of the removed line of the package bv[name_at, name_to) in the hunks bv[p, m), or ~1 *)
fun find_removed {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{na,nt:nat | na <= nt; nt <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, name_at: int na, name_to: int nt): [r:int | r == ~1 || (0 <= r && r < m)] int r =
  if p >= m then ~1
  else let
    val e = line_end(bv, p, m)
    val next = next_line(bv, p, m)
    val len = name_to - name_at
  in
    if peek(bv, p, m) <> 45 then find_removed(bv, next, m, name_at, name_to)
    else if p + 1 + len >= e then find_removed(bv, next, m, name_at, name_to)
    else if peek(bv, p + 1 + len, m) <> 32 then find_removed(bv, next, m, name_at, name_to)
    else if span_eq(bv, p + 1, name_at, m, len, 0) then p
    else find_removed(bv, next, m, name_at, name_to)
  end

(* The head of a NOT OK line about a lock entry *)
fn lock_head {l:agz}{n:pos}{m:nat | m <= n}
  (bv: !$A.borrow(byte, l, n), name_at: pos_t, version_to: int, m: int m): void = let
  val () = not_ok_head("bats.lock")
  val () = print_borrow(bv, name_at, version_to, m)
in print! (": ") end

(* One new line of the lock, whose name is bv[name_at, name_to), version bv[version_at, version_to) and sha256 at sha_at;
   the hunks are bv[b, kept) *)
fn lock_entry {lc,lb,lp:agz}{kept:nat | kept <= 65536}{b:nat | b <= kept}{na,nt,va,vt,sa:nat | na <= nt; nt < va; va <= vt; vt < sa; sa <= kept}
  (cmd: !$A.borrow(byte, lc, 4096), bv: !$A.borrow(byte, lb, 65536), pin: !$A.borrow(byte, lp, 4096),
   b: int b, kept: int kept, name_at: int na, name_to: int nt, version_at: int va, version_to: int vt, sha_at: int sa): void = let
  val removed = find_removed(bv, b, kept, name_at, name_to)
  val () = (if removed < 0 then ()
    else let
      val old_end = line_end(bv, removed, kept)
      val old_version_at = removed + 1 + (name_to - name_at) + 1
    in
      if old_version_at > old_end then ()
      else let
        val old_version_to = char_end(bv, old_version_at, old_end, 32)
        val order = ver_cmp(bv, version_at, version_to, old_version_at, old_version_to, kept)
      in
        if order = 2 then let
          val () = lock_head(bv, name_at, version_to, kept)
        in println! ("a version is not numbers separated by dots, so it cannot be compared with the old line") end
        else if order < 0 then let
          val () = lock_head(bv, name_at, version_to, kept)
        in println! ("the version moves backwards") end
        else if order = 0 && ~span_eq(bv, sha_at, old_version_to + 1, kept, 64, 0) then let
          val () = lock_head(bv, name_at, version_to, kept)
        in println! ("the version stayed and its sha256 changed") end
        else ()
      end
    end)
  val () = (case+ check_entry(bv, name_at, name_to, version_at, version_to, sha_at, 65536, pin, cmd, !g_repo_at, !g_repo_to) of
    | LocksPassed() => ()
    | LocksNotInRepository() => let
        val () = lock_head(bv, name_at, version_to, kept)
      in println! ("is not in the package repository at the commit of .github/repository-version") end
    | LocksDiffers() => let
        val () = lock_head(bv, name_at, version_to, kept)
      in println! ("has another sha256 than the sidecar of the package repository at the commit of .github/repository-version") end
    | LocksGitFailed() => let
        val () = lock_head(bv, name_at, version_to, kept)
      in println! ("could not be looked up: git did not run") end
    | _ => let
        val () = lock_head(bv, name_at, version_to, kept)
      in println! ("could not be checked against the package repository") end)
in () end

fn lock_bad {l:agz}{n:pos}{m:nat | m <= n}(bv: !$A.borrow(byte, l, n), p: pos_t, e: int, m: int m): void = let
  val () = not_ok_head("bats.lock")
  val () = print! ("a new line is not `<package> <version> <sha256>`: ")
in say_line(bv, p, e, m) end

(* Each new line of the hunks bv[p, kept) of the lock *)
fun lock_lines {lc,lb,lp:agz}{kept:nat | kept <= 65536}{b:nat | b <= kept}{p:nat | p <= kept} .<kept - p>.
  (cmd: !$A.borrow(byte, lc, 4096), bv: !$A.borrow(byte, lb, 65536), pin: !$A.borrow(byte, lp, 4096),
   b: int b, p: int p, kept: int kept): void =
  if p >= kept then ()
  else let
    val e = line_end(bv, p, kept)
    val next = next_line(bv, p, kept)
  in
    if peek(bv, p, kept) <> 43 then lock_lines(cmd, bv, pin, b, next, kept)
    else if e < p + 1 then lock_lines(cmd, bv, pin, b, next, kept)
    else let
      val name_at = p + 1
      val name_to = char_end(bv, name_at, e, 32)
      val () = (if name_to <= name_at then lock_bad(bv, p, e, kept)
        else if name_to >= e then lock_bad(bv, p, e, kept)
        else let
          val version_at = name_to + 1
          val version_to = char_end(bv, version_at, e, 32)
        in
          if version_to <= version_at then lock_bad(bv, p, e, kept)
          else if version_to >= e then lock_bad(bv, p, e, kept)
          else let
            val sha_at = version_to + 1
          in
            if e - sha_at <> 64 then lock_bad(bv, p, e, kept)
            else if ~hex_run(bv, sha_at, kept, 0, 64) then lock_bad(bv, p, e, kept)
            else lock_entry(cmd, bv, pin, b, kept, name_at, name_to, version_at, version_to, sha_at)
          end
        end)
    in lock_lines(cmd, bv, pin, b, next, kept) end
  end

(* The head's .github/repository-version, whose commit the sidecars are read at *)
fn lock_with_pin {lc,lb:agz}{kept:nat | kept <= 65536}{b:nat | b <= kept}
  (cmd: !$A.borrow(byte, lc, 4096), bv: !$A.borrow(byte, lb, 65536), b: int b, kept: int kept): void = let
  val pin_buf = $A.alloc<byte>(4096)
  val @(status, pin_len) = tool_output("git", word("show", $L.list_vt_cons(head_file_arg(cmd, ".github/repository-version"), $L.list_vt_nil())), pin_buf)
  val @(fz_pin, pin) = $A.freeze<byte>(pin_buf)
  val () = (if status <> 0 then not_ok("bats.lock", "the sidecars are read at the commit of .github/repository-version, which the head does not have")
    else if pin_len < 40 then not_ok("bats.lock", ".github/repository-version is not a pin of 40 hex digits")
    else if ~hex_run(pin, 0, 4096, 0, 40) then not_ok("bats.lock", ".github/repository-version is not a pin of 40 lowercase hex digits")
    else if ~repository_known(!g_repo_at) then dir_missing(1)
    else lock_lines(cmd, bv, pin, b, b, kept))
  val () = $A.drop<byte>(fz_pin, pin)
  val () = $A.free<byte>($A.thaw<byte>(fz_pin))
in () end

fn lock_file {lc:agz}(cmd: !$A.borrow(byte, lc, 4096)): void = let
  val buf = $A.alloc<byte>(65536)
  val @(status, kept, longer) = diff_of(cmd, "bats.lock", buf)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val before = !g_failures
  val () = (if status <> 0 then git_error("git did not answer for the diff of bats.lock")
    else if longer then not_ok("bats.lock", "the diff is longer than 65536 bytes, which a lock move is not")
    else lock_with_pin(cmd, bv, body_start(bv, 0, kept), kept))
  val () = (if !g_failures = before && get_exit_code() = 0 then println! ("ok   bats.lock") else ())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* ------------------------------------------------------------------ *)
(* The files that hold a pin, not a fixed list of them (keyword: pins-check pin files, bats#710) *)

(* Whether the path bv[a, b) is the file name of a workflow of the ten files that have a rule of their own above *)
fn own_rule_workflow {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}
  (bv: !$A.borrow(byte, l, n), a: int a, b: int b): bool =
  span_is(bv, a, b, ".github/workflows/relock.yml") || span_is(bv, a, b, ".github/workflows/publish.yml")
  || span_is(bv, a, b, ".github/workflows/check.yml") || span_is(bv, a, b, ".github/workflows/deploy.yml")
  || span_is(bv, a, b, ".github/workflows/mutation.yml") || span_is(bv, a, b, ".github/workflows/text-lint.yml")
  || span_is(bv, a, b, ".github/workflows/canonical-files.yml")

(* The start of the first line of bv[p, m) that opens the diff of a file, or m *)
fun next_header {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m): [r:nat | p <= r; r <= m] int r =
  if p >= m then m
  else if starts_at(bv, p, line_end(bv, p, m), "diff --git a/") then p
  else next_header(bv, next_line(bv, p, m), m)

(* The head of a NOT OK line about the file bv[a, b) *)
fn not_ok_range {l:agz}{n:pos}{m:nat | m <= n}(bv: !$A.borrow(byte, l, n), a: pos_t, b: pos_t, m: int m): void = let
  val () = print! ("NOT OK: ")
  val () = print_borrow(bv, a, b, m)
  val () = print! (": ")
  val () = (!g_failures := !g_failures + 1)
in (if get_exit_code() = 0 then set_exit_code(1) else ()) end

(* A new line of tools/android-sdk-pins/pins.txt (bv[q, e), q after its +): `<name> https://dl.google.com/android/repository/<file> <40 hex digits> <the rest>`, the removed line
   of the same name having the same rest (the install directories): the url and the sha1 are what moves. hunk_at is where the file's hunks start *)
fn android_pins_line {l:agz}{n:pos}{m:nat | m <= n}{h:nat | h <= m}{q:nat}{e:nat | q <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), q: int q, e: int e, m: int m, hunk_at: int h): bool = let
  val sp = char_end(bv, q, e, 32)
in
  if sp >= e then false
  else let
    val wl = sp + 1 - q
    val os = find_removed_with(bv, hunk_at, m, q, wl)
  in
    if os < 0 then false
    else if ~lit_here(bv, sp + 1, e, "https://dl.google.com/android/repository/", 41, 0) then false
    else let
      val ue = char_end(bv, sp + 1, e, 32)
      val oe = line_end(bv, os, m)
    in
      if ue + 41 > e then false
      else if ~hex_run(bv, ue + 1, e, 0, 40) then false
      else let
        val ou = char_end(bv, os, oe, 32)
      in
        if ou + 41 > oe then false
        else if ~hex_run(bv, ou + 1, oe, 0, 40) then false
        else if e - (ue + 41) <> oe - (ou + 41) then false
        else span_eq(bv, ue + 41, ou + 41, m, e - (ue + 41), 0)
      end
    end
  end
end

(* Whether bv[p, stop) is a run of tags (`<`, bytes that are no `<` or `>`, `>`) with only digits between them: the numbers inside a package.xml's `<revision>`,
   and no text. intag: whether p is inside a tag *)
fun revision_middle {l:agz}{n:pos}{stop:nat | stop <= n}{p:nat | p <= stop} .<stop - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, stop: int stop, intag: bool): bool =
  if p >= stop then ~intag
  else let
    val c = peek(bv, p, stop)
  in
    if intag then
      (if c = 60 then false
       else if c = 62 then revision_middle(bv, p + 1, stop, false)
       else revision_middle(bv, p + 1, stop, true))
    else
      (if c = 60 then revision_middle(bv, p + 1, stop, true)
       else if c >= 48 && c <= 57 then revision_middle(bv, p + 1, stop, false)
       else false)
  end

(* A new line of a package.xml of tools/android-sdk-pins/ (bv[q, e), q after its +): the removed line is the same but for the numbers inside `<revision>`, which hold
   tags and digits only (`<major>35</major>`), no text, and are at most 200 bytes *)
fn android_xml_line {l:agz}{n:pos}{m:nat | m <= n}{h:nat | h <= m}{q:nat}{e:nat | q <= e; e <= m}
  (bv: !$A.borrow(byte, l, n), q: int q, e: int e, m: int m, hunk_at: int h): bool = let
  val k = find_lit(bv, q, e, "<revision>", 10)
in
  if k < 0 then false
  else let
    val r = q + k
    val k2 = find_lit(bv, r, e, "</revision>", 11)
  in
    if k2 < 0 then false
    else if k2 > 200 then false
    else if ~revision_middle(bv, r, r + k2, false) then false
    else let
      val len = k + 10
      val r2 = r + k2
      val os = find_removed_with(bv, hunk_at, m, q, len)
    in
      if os < 0 then false
      else let
        val oe = line_end(bv, os, m)
        val k3 = find_lit(bv, os, oe, "</revision>", 11)
      in
        if k3 < 0 then false
        else let
          val orr = os + k3
        in
          if e - r2 <> oe - orr then false
          else span_eq(bv, r2, orr, m, e - r2, 0)
        end
      end
    end
  end
end

(* The changed lines of one file of tools/android-sdk-pins/ (xml: a package.xml, else pins.txt): every new line is a pin move of the file, and as
   many lines are removed as are added; the file is the path bv[na, nt) *)
fun android_lines {l:agz}{n:pos}{m:nat | m <= n}{h:nat | h <= m}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, xml: bool, hunk_at: int h, na: pos_t, nt: pos_t): void =
  if p >= m then ()
  else let
    val q = p + 1
    val e = line_end(bv, q, m)
    val next = next_line(bv, p, m)
    val c = peek(bv, p, m)
  in
    if c <> 43 then android_lines(bv, next, m, xml, hunk_at, na, nt)
    else if (if xml then android_xml_line(bv, q, e, m, hunk_at) else android_pins_line(bv, q, e, m, hunk_at)) then
      android_lines(bv, next, m, xml, hunk_at, na, nt)
    else let
      val () = not_ok_range(bv, na, nt, m)
      val () = (if xml then print! ("a changed line is not the removed line with another revision: ")
        else print! ("a changed line is not the removed line with another url and sha1: "))
      val () = say_line(bv, p, e, m)
    in android_lines(bv, next, m, xml, hunk_at, na, nt) end
  end

(* Each file of the diff bv[p, m) of the directory kind (0: .github/workflows, 1: tools/android-sdk-pins), judged as a pin file: a workflow by its
   `uses:` lines, a file of the android pins by the rule of its kind. The ten workflows of their own rule are not judged here. The resolved pins counted *)
fun directory_files {lc,lb:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (cmd: !$A.borrow(byte, lc, 4096), bv: !$A.borrow(byte, lb, n), p: int p, m: int m, kind: int): int = let
  val h = next_header(bv, p, m)
in
  if h >= m then 0
  else let
    val e = line_end(bv, h, m)
    val after = next_line(bv, h, m)
    val seg_end = next_header(bv, after, m)
  in
    if h + 13 > e then directory_files(cmd, bv, seg_end, m, kind)
    else let
      val na = h + 13
      val nt = char_end(bv, na, e, 32)
      val skipped = (kind = 0 && own_rule_workflow(bv, na, nt)): bool
      val before = !g_failures
      val hunks = body_start(bv, after, seg_end)
      val equal = (if skipped || kind <> 0 then 1 else template_equal_span(cmd, bv, na, nt, m)): int
      val resolved = (if skipped then 0
        else if kind = 0 then workflow_changes(cmd, ".github/workflows/*.yml", true, equal = 0, bv, hunks, seg_end)
        else let
          val pins_txt = span_is(bv, na, nt, "tools/android-sdk-pins/pins.txt")
          val balanced = (count_prefix(bv, hunks, seg_end, 43, 0) = count_prefix(bv, hunks, seg_end, 45, 0)): bool
          val () = (if balanced then ()
            else let
              val () = not_ok_range(bv, na, nt, m)
            in println! ("the lines added and the lines removed are not as many") end)
          val () = android_lines(bv, hunks, seg_end, ~pins_txt, hunks, na, nt)
        in 0 end): int
      val () = (if skipped then ()
        else if !g_failures > before then let
          val () = print! ("note: the lines above are of ")
          val () = print_borrow(bv, na, nt, m)
          val () = print_newline()
          val trouble = (if kind = 0 then audit_trouble(cmd, equal) else 0): int
          val () = (if trouble = 0 then ()
            else let
              val () = print! ("note: ")
              val () = print_borrow(bv, na, nt, m)
              val () = print! (": ")
            in audit_reason(trouble) end)
        in () end
        else if get_exit_code() = 0 then let
          val () = print! ("ok   ")
          val () = print_borrow(bv, na, nt, m)
        in print_newline() end
        else ())
      val rest = directory_files(cmd, bv, seg_end, m, kind): int
    in resolved + rest end
  end
end

(* The pathspecs that leave out the ten workflows of their own rule (in a diff of .github/workflows) *)
fn own_rule_excludes (kind: int): $L.listv($P.arg_entry) =
  if kind = 0 then
    word(":(exclude).github/workflows/relock.yml", word(":(exclude).github/workflows/publish.yml", word(":(exclude).github/workflows/check.yml",
    word(":(exclude).github/workflows/deploy.yml", word(":(exclude).github/workflows/mutation.yml", word(":(exclude).github/workflows/text-lint.yml",
    word(":(exclude).github/workflows/canonical-files.yml", $L.list_vt_nil())))))))
  else $L.list_vt_nil()

(* The diff of the files of the directory dir (a path) that have no rule of their own, as the second pass over the pull request: the resolved pins *)
fn directory_diff {lc:agz}{sd:nat | sd < $B.BUILDER_CAP}(cmd: !$A.borrow(byte, lc, 4096), dir: string sd, kind: int): int = let
  val buf = $A.alloc<byte>(65536)
  val @(status, kept, longer) = git_wide(word("diff", word("--no-color", word("--no-ext-diff", word("--no-renames", word("-U0",
    $L.list_vt_cons(range_arg(cmd), word("--", word(dir, own_rule_excludes(kind))))))))), buf)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val resolved = (if status <> 0 then let
      val () = git_error("git did not answer for the diff of a directory")
    in 0 end
    else if longer then let
      val () = not_ok(dir, "the diff is longer than a pin move is")
    in 0 end
    else if kept = 0 then 0
    else directory_files(cmd, bv, 0, kept, kind)): int
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in resolved end

(* ------------------------------------------------------------------ *)
(* Which files changed (keyword: pins-check) *)

(* Whether one line of the names is the path *)
fun names_has {l:agz}{m:nat | m <= 65536}{p:nat | p <= m}{sn:nat} .<m - p>.
  (names: !$A.borrow(byte, l, 65536), p: int p, m: int m, path: string sn): bool =
  if p >= m then false
  else if span_is(names, p, line_end(names, p, m), path) then true
  else names_has(names, next_line(names, p, m), m, path)

(* Whether a line of the names starts with the text s *)
fun names_has_dir {l:agz}{m:nat | m <= 65536}{p:nat | p <= m}{sn:nat} .<m - p>.
  (names: !$A.borrow(byte, l, 65536), p: int p, m: int m, s: string sn): bool =
  if p >= m then false
  else if starts_at(names, p, line_end(names, p, m), s) then true
  else names_has_dir(names, next_line(names, p, m), m, s)

(* Whether the path names[p, e) is under bootstrap/c/, the C a moved bats.lock regenerates (keyword: pins-check bootstrap) *)
fn in_bootstrap {l:agz}{e:nat | e <= 65536}{p:nat | p <= e}
  (names: !$A.borrow(byte, l, 65536), p: int p, e: int e): bool =
  starts_at(names, p, e, "bootstrap/c/")

(* How many changed paths are under bootstrap/c/ *)
fun names_bootstrap {l:agz}{m:nat | m <= 65536}{p:nat | p <= m} .<m - p>.
  (names: !$A.borrow(byte, l, 65536), p: int p, m: int m): int =
  if p >= m then 0
  else let
    val here = (if in_bootstrap(names, p, line_end(names, p, m)) then 1 else 0): int
    val rest = names_bootstrap(names, next_line(names, p, m), m): int
  in here + rest end

(* Whether the path names[p, e) is a file of the directory dir (no deeper) that ends with the suffix *)
fn directory_file {l:agz}{e:nat | e <= 65536}{p:nat | p <= e}{sd:nat}{ss:nat}
  (names: !$A.borrow(byte, l, 65536), p: int p, e: int e, dir: string sd, suffix: string ss): bool = let
  val dl = g1u2i(string1_length(dir))
  val sl = g1u2i(string1_length(suffix))
in
  if ~starts_at(names, p, e, dir) then false
  else if e - p < dl + sl + 1 then false
  else if char_end(names, p + dl, e, 47) < e then false
  else lit_here(names, e - sl, e, suffix, sl, 0)
end

(* Whether the changed paths hold a workflow that has no rule of its own *)
fun names_has_other_workflow {l:agz}{m:nat | m <= 65536}{p:nat | p <= m} .<m - p>.
  (names: !$A.borrow(byte, l, 65536), p: int p, m: int m): bool =
  if p >= m then false
  else let
    val e = line_end(names, p, m)
  in
    if directory_file(names, p, e, ".github/workflows/", ".yml") && ~own_rule_workflow(names, p, e) then true
    else names_has_other_workflow(names, next_line(names, p, m), m)
  end

(* Whether the path names[p, e) is the file `name`, at the root or in a directory: a file the relock's npm and Gradle steps move (bats-lang/repository-prototype#826) *)
fn dependency_file {l:agz}{e:nat | e <= 65536}{p:nat | p <= e}{name_size:nat}
  (names: !$A.borrow(byte, l, 65536), p: int p, e: int e, name: string name_size): bool = let
  val name_length = g1u2i(string1_length(name))
in
  if span_is(names, p, e, name) then true
  else if e - p < name_length + 1 then false
  else if ~lit_here(names, e - name_length, e, name, name_length, 0) then false
  else peek(names, e - name_length - 1, e) = 47
end

(* Whether the path names[p, e) is a file of the npm dependencies or of the Gradle wrapper, which the relock moves in its one pull request (#392, #415, #416) *)
fn in_dependencies {l:agz}{e:nat | e <= 65536}{p:nat | p <= e}
  (names: !$A.borrow(byte, l, 65536), p: int p, e: int e): bool =
  dependency_file(names, p, e, "package.json") || dependency_file(names, p, e, "pnpm-lock.yaml")
    || dependency_file(names, p, e, "gradle/wrapper/gradle-wrapper.properties") || dependency_file(names, p, e, "gradle/wrapper/gradle-wrapper.jar")
    || dependency_file(names, p, e, "gradlew") || dependency_file(names, p, e, "gradlew.bat")

(* Each changed path that is not a pin file is said; a path under bootstrap/c/ is one when bats.lock moved (lock) *)
fun names_check {l:agz}{m:nat | m <= 65536}{p:nat | p <= m} .<m - p>.
  (names: !$A.borrow(byte, l, 65536), p: int p, m: int m, lock: bool): void =
  if p >= m then ()
  else let
    val e = line_end(names, p, m)
    val allowed = ((lock && in_bootstrap(names, p, e)) || span_is(names, p, e, ".github/bats-version") || span_is(names, p, e, ".github/repository-version")
      || span_is(names, p, e, "bats.lock") || span_is(names, p, e, ".github/workflows/relock.yml")
      || span_is(names, p, e, ".github/workflows/publish.yml")
      || span_is(names, p, e, ".github/workflows/check.yml")
      || span_is(names, p, e, ".github/workflows/deploy.yml")
      || span_is(names, p, e, ".github/workflows/mutation.yml")
      || span_is(names, p, e, ".github/workflows/text-lint.yml")
      || span_is(names, p, e, ".github/workflows/canonical-files.yml")
      || directory_file(names, p, e, ".github/workflows/", ".yml") || directory_file(names, p, e, "tools/android-sdk-pins/", ".xml")
      || span_is(names, p, e, "tools/android-sdk-pins/pins.txt") || in_dependencies(names, p, e)): bool
    val () = (if allowed then () else let
        val () = not_ok_head("the diff")
        val () = print_borrow(names, p, e, m)
      in println! (" is not a pin file (only .github/bats-version, .github/repository-version, bats.lock, .github/workflows/relock.yml, .github/workflows/publish.yml, .github/workflows/check.yml, .github/workflows/deploy.yml, .github/workflows/mutation.yml, .github/workflows/text-lint.yml and .github/workflows/canonical-files.yml are, any other .github/workflows/*.yml whose changed lines are all `uses:` pins, tools/android-sdk-pins/pins.txt and tools/android-sdk-pins/*.xml, package.json, pnpm-lock.yaml and the Gradle wrapper's gradle-wrapper.properties, gradle-wrapper.jar, gradlew and gradlew.bat, which the relock moves, and the files of bootstrap/c/ when bats.lock moves too)") end)
  in names_check(names, next_line(names, p, m), m, lock) end

(* ------------------------------------------------------------------ *)
(* The checks, over the files the diff touches (keyword: pins-check) *)

fn prove {lc:agz}(cmd: !$A.borrow(byte, lc, 4096)): void = let
  val buf = $A.alloc<byte>(65536)
  val @(status, kept, longer) = git_wide(word("diff", word("--name-only", word("--no-renames", word("--no-color",
    $L.list_vt_cons(range_arg(cmd), $L.list_vt_nil()))))), buf)
  val @(fz, names) = $A.freeze<byte>(buf)
  val () = (if status <> 0 then git_error("git did not answer for the diff of the two revisions")
    else if longer then not_ok("the diff", "it has more changed paths than a pin move has")
    else if kept = 0 then not_ok("the diff", "no file changed")
    else let
      val lock_moved = names_has(names, 0, kept, "bats.lock")
      val () = names_check(names, 0, kept, lock_moved)
      val regenerated = (if lock_moved then names_bootstrap(names, 0, kept) else 0): int
      val () = (if regenerated > 0
        then println! ("ok   bootstrap/c: ", regenerated, " files, the C regenerated from the moved bats.lock; checked by CI's step \"Verify bootstrap/c matches sources\", not here")
        else ())
      val from_compiler = (if names_has(names, 0, kept, ".github/bats-version")
        then pin_file(cmd, ".github/bats-version", 0) else 0): int
      val from_repository = (if names_has(names, 0, kept, ".github/repository-version")
        then pin_file(cmd, ".github/repository-version", 1) else 0): int
      val from_relock = (if names_has(names, 0, kept, ".github/workflows/relock.yml")
        then workflow_file(cmd, ".github/workflows/relock.yml", false) else 0): int
      val from_publish = (if names_has(names, 0, kept, ".github/workflows/publish.yml")
        then workflow_file(cmd, ".github/workflows/publish.yml", false) else 0): int
      val from_check = (if names_has(names, 0, kept, ".github/workflows/check.yml")
        then workflow_file(cmd, ".github/workflows/check.yml", false) else 0): int
      val from_deploy = (if names_has(names, 0, kept, ".github/workflows/deploy.yml")
        then workflow_file(cmd, ".github/workflows/deploy.yml", true) else 0): int
      val from_mutation = (if names_has(names, 0, kept, ".github/workflows/mutation.yml")
        then workflow_file(cmd, ".github/workflows/mutation.yml", true) else 0): int
      val from_text_lint = (if names_has(names, 0, kept, ".github/workflows/text-lint.yml")
        then reusable_file(cmd, ".github/workflows/text-lint.yml", "text-lint-check.yml") else 0): int
      val from_canonical = (if names_has(names, 0, kept, ".github/workflows/canonical-files.yml")
        then reusable_file(cmd, ".github/workflows/canonical-files.yml", "canonical-files-check.yml") else 0): int
      val from_other_workflows = (if names_has_other_workflow(names, 0, kept) then directory_diff(cmd, ".github/workflows", 0) else 0): int
      val from_android = (if names_has_dir(names, 0, kept, "tools/android-sdk-pins/") then directory_diff(cmd, "tools/android-sdk-pins", 1) else 0): int
      val resolved = from_compiler + from_repository + from_relock + from_publish + from_check + from_deploy + from_mutation + from_text_lint + from_canonical + from_other_workflows + from_android
      val () = (if lock_moved then lock_file(cmd) else ())
      val () = (if !g_require_at >= 0 && resolved = 0 && !g_failures = 0
        then not_ok("--require-contains", "no moved pin is in a checkout that has the required commit, so none could be shown to contain it")
        else ())
    in
      if !g_failures = 0 && get_exit_code() = 0 then let
        val () = print! ("OK: ")
        val () = print_borrow(cmd, !g_base_at, !g_base_to, 4096)
        val () = print! ("...")
        val () = print_borrow(cmd, !g_head_at, !g_head_to, 4096)
      in println! (" changes only pins") end
      else ()
    end)
  val () = $A.drop<byte>(fz, names)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* ------------------------------------------------------------------ *)
(* The command line (keyword: pins-check) *)

fn usage_error (): void = let
  val () = prerr! ("usage: bats pins-check <base> <head> [--compiler <dir>] [--repository <dir>] [--require-contains <sha>] (neither revision starts with -)")
  val () = prerr_newline()
in set_exit_code(2) end

(* Whether cmd[at, to) is exactly the flag s *)
fn flag_is {lc:agz}{at,to:int}{sn:nat}(cmd: !$A.borrow(byte, lc, 4096), at: int at, to: int to, s: string sn): bool = let
  val len = g1u2i(string1_length(s))
in
  if to - at <> len then false else named_file(cmd, at, to, s, len)
end

(* The options cmd[p, total), each a flag and its value, each at most once; they are kept in the spans above *)
fun options {lc:agz}{p:nat | p <= 4096} .<4096 - p>.
  (cmd: !$A.borrow(byte, lc, 4096), p: int p, total: int): bool =
  if p >= total then true
  else let
    val z = find_nul(cmd, p)
  in
    if z + 1 > 4096 then false
    else let
      val value_at = z + 1
      val value_to = find_nul(cmd, value_at)
    in
      if value_to = value_at then false
      else if value_to + 1 > 4096 then false
      else if flag_is(cmd, p, z, "--compiler") then
        (if !g_compiler_at >= 0 then false else let
          val () = (!g_compiler_at := value_at)
          val () = (!g_compiler_to := value_to)
        in options(cmd, value_to + 1, total) end)
      else if flag_is(cmd, p, z, "--repository") then
        (if !g_repo_at >= 0 then false else let
          val () = (!g_repo_at := value_at)
          val () = (!g_repo_to := value_to)
        in options(cmd, value_to + 1, total) end)
      else if flag_is(cmd, p, z, "--require-contains") then
        (if !g_require_at >= 0 then false
        else if value_to - value_at <> 40 then false
        else if ~hex_run(cmd, value_at, 4096, 0, 40) then false
        else let
          val () = (!g_require_at := value_at)
          val () = (!g_require_to := value_to)
        in options(cmd, value_to + 1, total) end)
      else false
    end
  end

(* Reads the arguments after the command name *)
fn run_pins_check {lc:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, lc, 4096), first: int first, total: int): void = let
  val base_to = find_nul(cmd, first)
in
  if base_to = first then usage_error()
  else if base_to + 1 > 4096 then usage_error()
  else let
    val head_at = base_to + 1
    val head_to = find_nul(cmd, head_at)
  in
    if head_to = head_at then usage_error()
    else if head_to + 1 > 4096 then usage_error()
    else if peek(cmd, first, 4096) = 45 then usage_error()
    else if peek(cmd, head_at, 4096) = 45 then usage_error()
    else let
      val () = (!g_base_at := first)
      val () = (!g_base_to := base_to)
      val () = (!g_head_at := head_at)
      val () = (!g_head_to := head_to)
    in
      if options(cmd, head_to + 1, total) then prove(cmd) else usage_error()
    end
  end
end

(* Where the arguments start, or ~1 when argv[1] is not pins-check *)
fn arguments_at {l:agz}
  (cmd: !$A.borrow(byte, l, 4096)): [r:int | r == ~1 || (0 <= r && r <= 4096)] int r = let
  val a = find_nul(cmd, 0) + 1
in
  if a > 4096 then ~1
  else let
    val z = find_nul(cmd, a)
  in
    if z - a <> 10 then ~1
    else if z + 1 > 4096 then ~1
    else if named_file(cmd, a, z, "pins-check", 10) then z + 1
    else ~1
  end
end

(* Runs the command when it is the one given (keyword: pins-check) *)


implement pins_check_main () = let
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
              val () = prerr! ("error: bats pins-check: the command line is longer than 4095 bytes")
              val () = prerr_newline()
            in set_exit_code(2) end
            else if first >= total then usage_error()
            else run_pins_check(cmd, first, total))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
