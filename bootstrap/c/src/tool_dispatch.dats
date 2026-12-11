staload "./tool_dispatch.sats"
staload BATS_SELF = "./tool_dispatch.sats"
staload "array/src/lib.dats"
staload "builder/src/lib.dats"
staload "env/src/lib.dats"
staload "list/src/lib.dats"
staload "process/src/lib.dats"
staload "result/src/lib.dats"
(* tool_dispatch -- bats <word>, for a word the core does not know, replaces itself with bats-<word> (bats-lang/bats#755, step 1 of bats#501; keyword: tool dispatch).

   The program is the bats-<word> beside this bats's own executable (the directory of argv[0] when it has a '/'),
   else the first on PATH, as cargo runs cargo-<word> and git runs git-<word>. It gets the arguments after the
   word and this process's environment unchanged (process's exec_inherit_env_with); its argv[0] is bats-<word>.
   A word that names no such program returns here and bats goes on as before: the usage error and its status. *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats"

(* tool dispatch: the end of the word that starts at p, its NUL, else k *)
fun word_end {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else word_end(buf, k, p + 1)

(* tool dispatch: buf[p, e) appended to out *)
fun put_span {l:agz}{e:nat | e <= 4096}{p:nat | p <= e} .<e - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e, out: !$B.builder_v >> $B.builder_v): void =
  if p >= e then ()
  else let
    val () = put_char_v(out, byte2int0($A.get<byte>(buf, p)))
  in put_span(buf, p + 1, e, out) end

(* tool dispatch: whether buf[p, e) holds the byte b *)
fun has_byte {l:agz}{e:nat | e <= 4096}{p:nat | p <= e} .<e - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e, b: int): bool =
  if p >= e then false
  else if byte2int0($A.get<byte>(buf, p)) = b then true
  else has_byte(buf, p + 1, e, b)

(* tool dispatch: where the last '/' of buf[p, e) is, ~1 when there is none *)
fun last_slash {l:agz}{e:nat | e <= 4096}{p:nat | p <= e} .<e - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e, found: [f:int | ~1 <= f; f < e] int f)
  : [r:int | ~1 <= r; r < e] int r =
  if p >= e then found
  else last_slash(buf, p + 1, e, (if byte2int0($A.get<byte>(buf, p)) = 47 then p else found))

(* tool dispatch: whether buf[p, e) is exactly the text s *)
fn word_is {l:agz}{e:nat | e <= 4096}{p:nat | p <= e}{sn:nat}
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e, s: string sn): bool = let
  fun loop {i:nat | i <= sn} .<sn - i>.
    (buf: !$A.arr(byte, l, 4096), s: string sn, n: int sn, i: int i): bool =
    if i >= n then true
    else if p + i >= e then false
    else if byte2int0($A.get<byte>(buf, p + i)) <> char2int0(string_get_at(s, i)) then false
    else loop(buf, s, n, i + 1)
  val n = g1u2i(string1_length(s))
in e - p = n && loop(buf, s, n, 0) end

(* tool dispatch: the commands of the core, which bats runs itself (the tools of main0 answer before this) *)
fn core_word {l:agz}{e:nat | e <= 4096}{p:nat | p <= e}
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e): bool =
  word_is(buf, p, e, "build") || word_is(buf, p, e, "check") || word_is(buf, p, e, "clean")
  || word_is(buf, p, e, "lock") || word_is(buf, p, e, "run") || word_is(buf, p, e, "init")
  || word_is(buf, p, e, "test") || word_is(buf, p, e, "tree") || word_is(buf, p, e, "upload")
  || word_is(buf, p, e, "add") || word_is(buf, p, e, "remove") || word_is(buf, p, e, "completions")
  || word_is(buf, p, e, "ats2") || word_is(buf, p, e, "clone-repository")
  || word_is(buf, p, e, "record-commit") || word_is(buf, p, e, "version")

(* tool dispatch: bats-<the word buf[p, e)> *)
fn tool_name {l:agz}{e:nat | e <= 4096}{p:nat | p <= e}
  (buf: !$A.arr(byte, l, 4096), p: int p, e: int e): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "bats-")
  val () = put_span(buf, p, e, b)
in b end

(* tool dispatch: the words of buf[p, k) as entries, reversed onto acc *)
fun words_from {l:agz}{k:nat | k <= 4096}{p:nat | p <= k} .<k - p>.
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p, acc: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  if p >= k then acc
  else let
    val e = word_end(buf, k, p)
    var b : $B.builder_v = $B.create()
    val () = put_span(buf, p, e, b)
    val acc2 = $L.list_vt_cons(mk_arg(b), acc)
  in if e >= k then acc2 else words_from(buf, k, e + 1, acc2) end

(* tool dispatch: bats-<word> and the arguments after the word buf[p, e) *)
fn tool_argv {l:agz}{k:nat | k <= 4096}{e:nat | e <= k}{p:nat | p <= e}
  (buf: !$A.arr(byte, l, 4096), k: int k, p: int p, e: int e): $L.listv($P.arg_entry) = let
  val after = words_from(buf, k, min(e + 1, k), $L.list_vt_nil())
in $L.list_vt_cons(mk_arg(tool_name(buf, p, e)), rev_arg_list(after, $L.list_vt_nil())) end

(* tool dispatch: path replaces this process with argv; returns only when the exec failed *)
fn exec_path (path: $B.builder_v, argv: $L.listv($P.arg_entry)): void = let
  val (nul | program, _) = path_of_builder(path)
  val @(fz, bv) = $A.barr_freeze(program)
  val _ = $P.exec_inherit_env_with(nul | bv, argv, $L.list_vt_nil())
  val () = $A.cborrow_drop(fz, bv)
in $A.barr_free($A.barr_thaw(fz)) end

(* tool dispatch: the bats-<word> beside argv[0] buf[0, z), then the one on PATH; returns when neither runs *)
fn exec_tool {l:agz}{k:nat | k <= 4096}{z:nat | z <= k}{e:nat | e <= k}{p:nat | p <= e}
  (buf: !$A.arr(byte, l, 4096), k: int k, z: int z, p: int p, e: int e): void = let
  val slash = last_slash(buf, 0, z, ~1)
  val () = (if slash >= 0 then let
      var beside : $B.builder_v = $B.create()
      val () = put_span(buf, 0, slash + 1, beside)
      val () = bput_v(beside, "bats-")
      val () = put_span(buf, p, e, beside)
    in exec_path(beside, tool_argv(buf, k, p, e)) end
    else ())
in exec_path(tool_name(buf, p, e), tool_argv(buf, k, p, e)) end

(* tool dispatch: runs bats-<word> when argv[1] of buf[0, k) is a word the core does not know (not an option, no '/',
   not a core command, the command line read whole) *)
fn dispatch_words {l:agz}{k:nat | k <= 4096} (buf: !$A.arr(byte, l, 4096), k: int k): void = let
  val z = word_end(buf, k, 0)
  val p = min(z + 1, k)
  val e = word_end(buf, k, p)
  val first = (if e > p then byte2int0($A.get<byte>(buf, p)) else 0): int
in
  if k < 4096 && e > p && first <> 45 && ~has_byte(buf, p, e, 47) && ~core_word(buf, p, e) then exec_tool(buf, k, z, p, e)
  else ()
end

(* tool dispatch: runs bats-<word> for a word the core does not know; returns when there is no such program *)


implement tool_dispatch () = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.args_read(buf, 4096) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val () = dispatch_words(buf, k)
in $A.free<byte>(buf) end
