staload "./name_cache.sats"
staload BATS_SELF = "./name_cache.sats"
staload "array/src/lib.dats"
staload "builder/src/lib.dats"
staload "env/src/lib.dats"
staload "result/src/lib.dats"
(* name_cache -- bats name-cache --project <project> --name <name> --sha <commit> [--output <file>]: the name and the key of an app's compiler cache, as outputs of a CI step (bats-lang/bats#382; keyword: name-cache)

   The two lines it writes are prefix=<project>-<name>@ and key=<project>-<name>@<commit>, appended to the output file
   (GITHUB_OUTPUT's format: name=value lines) or, with no --output, printed on stdout. No shell: the project, the name and
   the commit are checked here, and a refusal is status 2 naming the argument.

   Why this shape: the key is a locator, a name plus the commit, and not a judgement of what the cache holds (that is bats's own:
   the stamp, the memos and the content keys of build-freshness). The "@" ends the name, so quire-static@ is never a prefix of
   quire-static-memo-accepts@ (a name has no "@", and the next byte after a name inside a key is a dash or the "@"). Adopting it
   changes no key of quire's build-cache action (quire#726). A project and a name are at most 100 bytes each, so a key stays under
   the 512 bytes a GitHub cache key may have; the command line is the 4095 bytes args_read holds. *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats"
staload "pins.sats"

(* ------------------------------------------------------------------ *)
(* The command line, kept as spans of the command (keyword: name-cache). ~1 for a start is "not given". *)

val g_project_at = ref<pos_t>(~1)
val g_project_to = ref<pos_t>(0)
val g_name_at = ref<pos_t>(~1)
val g_name_to = ref<pos_t>(0)
val g_sha_at = ref<pos_t>(~1)
val g_sha_to = ref<pos_t>(0)
val g_output_at = ref<pos_t>(~1)
val g_output_to = ref<pos_t>(0)

(* ------------------------------------------------------------------ *)
(* What is said (keyword: name-cache) *)

(* A refusal: the command line is wrong, status 2, with the usage after it *)
fn refuse {sn:nat} (what: string sn): void = let
  val () = prerr! ("error: bats name-cache: ", what)
  val () = prerr_newline()
  val () = prerr! ("usage: bats name-cache --project <project> --name <name> --sha <commit> [--output <file>]")
  val () = prerr_newline()
in set_exit_code(2) end

(* cmd[p, e) said for an argument that is no option: a byte that is not printable ASCII is said as ? so that a value cannot start a line of its own *)
fun put_printable {l:agz}{p:nat | p <= 4096}{e:int} .<4096 - p>.
  (cmd: !$A.borrow(byte, l, 4096), p: int p, e: int e): void =
  if p >= e then ()
  else if p >= 4096 then ()
  else let
    val b = peek(cmd, p, 4096)
    val () = prerr_char(if b >= 32 && b <= 126 then int2char0(b) else '?')
  in put_printable(cmd, p + 1, e) end

(* ------------------------------------------------------------------ *)
(* The checks of the three values (keyword: name-cache) *)

(* The bytes of a project and of a name at most: the key is at most 100 + 1 + 100 + 1 + 40 bytes, under the 512 of a GitHub cache key *)
#define NAME_MAX 100

(* Where cmd[at, at + len) stops being a name, 1 for its first byte, 0 when it is one: words of lower-case letters and digits
   joined by single dashes, the first byte a letter (so a value that is an option, "--name", is not one) *)
fun name_fault {l:agz}{at:int}{len:nat}{k:nat | k <= len} .<len - k>.
  (cmd: !$A.borrow(byte, l, 4096), at: int at, len: int len, k: int k): int =
  if k >= len then (if len > 0 && peek(cmd, at + len - 1, 4096) = 45 then len else 0)
  else let
    val b = peek(cmd, at + k, 4096)
  in
    if b >= 97 && b <= 122 then name_fault(cmd, at, len, k + 1)
    else if b >= 48 && b <= 57 then (if k = 0 then 1 else name_fault(cmd, at, len, k + 1))
    else if b = 45 then (if k = 0 then 1 else if peek(cmd, at + k - 1, 4096) = 45 then k + 1 else name_fault(cmd, at, len, k + 1))
    else k + 1
  end

(* Where cmd[at, at + len) has a byte that is no lower-case hex digit, 1 for its first byte, 0 when all are *)
fun hex_fault {l:agz}{at:int}{len:nat}{k:nat | k <= len} .<len - k>.
  (cmd: !$A.borrow(byte, l, 4096), at: int at, len: int len, k: int k): int =
  if k >= len then 0
  else let
    val b = peek(cmd, at + k, 4096)
  in
    if (b >= 48 && b <= 57) || (b >= 97 && b <= 102) then hex_fault(cmd, at, len, k + 1) else k + 1
  end

(* Whether a project or a name (which is "--project" or "--name") is accepted; false after saying why *)
fn name_ok {l:agz}{at,to:int}{sn:nat}(cmd: !$A.borrow(byte, l, 4096), at: int at, to: int to, which: string sn): bool = let
  val len = to - at
in
  if len <= 0 then let
    val () = prerr! ("error: bats name-cache: ", which, " is empty")
    val () = prerr_newline()
  in (set_exit_code(2); false) end
  else if len > NAME_MAX then let
    val () = prerr! ("error: bats name-cache: ", which, " is ", len, " bytes, and at most ", NAME_MAX, " are kept")
    val () = prerr_newline()
  in (set_exit_code(2); false) end
  else let
    val fault = name_fault(cmd, at, len, 0)
  in
    if fault = 0 then true
    else let
      val () = prerr! ("error: bats name-cache: ", which, " is not a name (lower-case letters and digits in words joined by single dashes, the first a letter; the fault is at byte ", fault, " of it)")
      val () = prerr_newline()
    in (set_exit_code(2); false) end
  end
end

(* Whether the commit is accepted: 40 lower-case hex digits, never a branch or a tag; false after saying why *)
fn sha_ok {l:agz}(cmd: !$A.borrow(byte, l, 4096), at: pos_t, to: int): bool = let
  val len = to - at
in
  if len <> 40 then let
    val () = prerr! ("error: bats name-cache: --sha is not a full commit: 40 lowercase hex digits are needed, never a branch or a tag (CI is pinned), and it has ", len, " bytes")
    val () = prerr_newline()
  in (set_exit_code(2); false) end
  else let
    val fault = hex_fault(cmd, at, 40, 0)
  in
    if fault = 0 then true
    else let
      val () = prerr! ("error: bats name-cache: --sha is not a full commit: 40 lowercase hex digits are needed, never a branch or a tag (CI is pinned); byte ", fault, " of it is not one")
      val () = prerr_newline()
    in (set_exit_code(2); false) end
  end
end

(* ------------------------------------------------------------------ *)
(* The two lines (keyword: name-cache) *)

fn lines {l:agz}(cmd: !$A.borrow(byte, l, 4096)): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "prefix=")
  val () = copy_to_builder_v(cmd, !g_project_at, !g_project_to, 4096, b)
  val () = bput_v(b, "-")
  val () = copy_to_builder_v(cmd, !g_name_at, !g_name_to, 4096, b)
  val () = bput_v(b, "@\nkey=")
  val () = copy_to_builder_v(cmd, !g_project_at, !g_project_to, 4096, b)
  val () = bput_v(b, "-")
  val () = copy_to_builder_v(cmd, !g_name_at, !g_name_to, 4096, b)
  val () = bput_v(b, "@")
  val () = copy_to_builder_v(cmd, !g_sha_at, !g_sha_to, 4096, b)
  val () = bput_v(b, "\n")
in b end

(* The lines on stdout, for a user who gave no --output *)
fn say_lines {l:agz}(cmd: !$A.borrow(byte, l, 4096)): void = let
  val @(text, text_len) = $B.into_arr(lines(cmd))
  val @(fz, bv) = $A.freeze<byte>(text)
  val () = print_borrow(bv, 0, text_len, text_len)
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* The lines appended to the output file; a write that fails is said with the file and the system's reason by write_settled *)
fn append_lines {l:agz}(cmd: !$A.borrow(byte, l, 4096)): void = let
  var path : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, !g_output_at, !g_output_to, 4096, path)
  val @(path_arr, path_len) = $B.into_arr(path)
  val @(fz, bv) = $A.freeze<byte>(path_arr)
  val () = (case+ write_settled(bv, path_len, append_file_from_builder_m(bv, path_len, lines(cmd))) of
    | ~Settled() => ()
    (* write_settled said which file and why *)
    | ~Failed() => ())
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end

(* ------------------------------------------------------------------ *)
(* The command line (keyword: name-cache) *)

(* Whether cmd[at, to) is exactly the flag s *)
fn flag_is {lc:agz}{at,to:int}{sn:nat}(cmd: !$A.borrow(byte, lc, 4096), at: int at, to: int to, s: string sn): bool = let
  val len = g1u2i(string1_length(s))
in
  if to - at <> len then false else named_file(cmd, at, to, s, len)
end

(* An option given twice, or without its value *)
fn option_twice {sn:nat}(which: string sn): bool = let
  val () = prerr! ("error: bats name-cache: ", which, " is given twice")
  val () = prerr_newline()
in (set_exit_code(2); false) end

fn option_valueless {sn:nat}(which: string sn): bool = let
  val () = prerr! ("error: bats name-cache: ", which, " needs a value after it")
  val () = prerr_newline()
in (set_exit_code(2); false) end

(* The command line cannot be read to its end: said, status 2 *)
fn unterminated (): bool = let
  val () = prerr! ("error: bats name-cache: the command line does not end where it should (an argument has no end)")
  val () = prerr_newline()
in (set_exit_code(2); false) end

(* An argument that is none of the four options, said as far as it is printable *)
fn not_an_option {lc:agz}{p:nat | p <= 4096}{e:int}(cmd: !$A.borrow(byte, lc, 4096), p: int p, e: int e): bool = let
  val () = prerr! ("error: bats name-cache: '")
  val () = put_printable(cmd, p, e)
  val () = prerr! ("' is not one of --project, --name, --sha and --output")
  val () = prerr_newline()
  val () = prerr! ("usage: bats name-cache --project <project> --name <name> --sha <commit> [--output <file>]")
  val () = prerr_newline()
in (set_exit_code(2); false) end

(* The flag cmd[p, z) and its value cmd[value_at, value_to): kept in the spans above, false after saying why *)
fn keep_option {lc:agz}{p:nat | p <= 4096}{z:nat | z < 4096}{value_at:nat | value_at <= 4096}{value_to:nat | value_at <= value_to; value_to < 4096}
  (cmd: !$A.borrow(byte, lc, 4096), p: int p, z: int z, value_at: int value_at, value_to: int value_to): bool =
  if flag_is(cmd, p, z, "--project") then
    (if !g_project_at >= 0 then option_twice("--project") else let
      val () = (!g_project_at := value_at)
      val () = (!g_project_to := value_to)
    in true end)
  else if flag_is(cmd, p, z, "--name") then
    (if !g_name_at >= 0 then option_twice("--name") else let
      val () = (!g_name_at := value_at)
      val () = (!g_name_to := value_to)
    in true end)
  else if flag_is(cmd, p, z, "--sha") then
    (if !g_sha_at >= 0 then option_twice("--sha") else let
      val () = (!g_sha_at := value_at)
      val () = (!g_sha_to := value_to)
    in true end)
  else
    (if !g_output_at >= 0 then option_twice("--output") else let
      val () = (!g_output_at := value_at)
      val () = (!g_output_to := value_to)
    in true end)

(* The options cmd[p, total), each a flag and its value, each at most once; they are kept in the spans above, false after saying why *)
fun options {lc:agz}{p:nat | p <= 4096} .<4096 - p>.
  (cmd: !$A.borrow(byte, lc, 4096), p: int p, total: int): bool =
  if p >= total then true
  else let
    val z = find_nul(cmd, p)
  in
    if z >= 4096 then unterminated()
    else if ~(flag_is(cmd, p, z, "--project") || flag_is(cmd, p, z, "--name") || flag_is(cmd, p, z, "--sha") || flag_is(cmd, p, z, "--output"))
      then not_an_option(cmd, p, z)
    else if z + 1 >= total then
      (if flag_is(cmd, p, z, "--project") then option_valueless("--project")
      else if flag_is(cmd, p, z, "--name") then option_valueless("--name")
      else if flag_is(cmd, p, z, "--sha") then option_valueless("--sha")
      else option_valueless("--output"))
    else let
      val value_to = find_nul(cmd, z + 1)
    in
      if value_to >= 4096 then unterminated()
      else if keep_option(cmd, p, z, z + 1, value_to) then options(cmd, value_to + 1, total)
      else false
    end
  end

(* Reads the options after the command name, checks them and writes the two lines *)
fn run_name_cache {lc:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, lc, 4096), first: int first, total: int): void =
  if ~options(cmd, first, total) then ()
  else if !g_project_at < 0 then refuse("--project is needed: the project the cache is of (quire)")
  else if !g_name_at < 0 then refuse("--name is needed: the name of the cache inside the project (static)")
  else if !g_sha_at < 0 then refuse("--sha is needed: the commit the key names")
  else if ~name_ok(cmd, !g_project_at, !g_project_to, "--project") then ()
  else if ~name_ok(cmd, !g_name_at, !g_name_to, "--name") then ()
  else if ~sha_ok(cmd, !g_sha_at, !g_sha_to) then ()
  else if !g_output_at < 0 then say_lines(cmd)
  else if !g_output_to = !g_output_at then refuse("--output is empty: give a file, or leave --output out to print the two lines")
  else append_lines(cmd)

(* Where the arguments start, or ~1 when argv[1] is not name-cache *)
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
    else if named_file(cmd, a, z, "name-cache", 10) then z + 1
    else ~1
  end
end

(* Runs the command when it is the one given (keyword: name-cache) *)


implement name_cache_main () = let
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
          val () = (if total >= 4096 then refuse("the command line is longer than 4095 bytes")
            else run_name_cache(cmd, first, total))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
