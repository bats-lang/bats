staload "./fetch.sats"
staload BATS_SELF = "./fetch.sats"
staload "array/src/lib.dats"
staload "builder/src/lib.dats"
staload "env/src/lib.dats"
staload "file/src/lib.dats"
staload "list/src/lib.dats"
staload "process/src/lib.dats"
staload "result/src/lib.dats"
(* fetch -- bats fetch <url> <file> --sha256 <hex>: a URL fetched to a file whose sha256 is the one given (bats-lang/bats#667; keyword: fetch) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload F = "file/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats"
staload "pins.sats"

(* cmd[from, to) as an argument for the process package *)
fn copy_arg {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), from: pos_t, to: int): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, from, to, 4096, b)
in mk_arg(b) end

(* Whether cmd[at, at + 64) holds only 0-9 and a-f (the sha256 as sha256sum writes it) *)
fun lowercase_hex {lc:agz}{at:int}{i:nat | i <= 64} .<64 - i>.
  (cmd: !$A.borrow(byte, lc, 4096), at: int at, i: int i): bool =
  if i >= 64 then true
  else let
    val c = peek(cmd, at + i, 4096)
  in
    if (c >= 48 && c <= 57) || (c >= 97 && c <= 102) then lowercase_hex(cmd, at, i + 1)
    else false
  end

(* Whether the digest g[0, gl) is the 64 digits at cmd[at, at + 64) *)
fun same_digest {lg,lc:agz}{n:pos}{m:nat | m <= n}{at:int}{i:nat | i <= 64} .<64 - i>.
  (g: !$A.borrow(byte, lg, n), gl: int m, cmd: !$A.borrow(byte, lc, 4096), at: int at, i: int i): bool =
  if i >= 64 then true
  else if peek(g, i, gl) = peek(cmd, at + i, 4096) then same_digest(g, gl, cmd, at, i + 1)
  else false

(* A file path of cmd[at, to), NUL-terminated, as the first n bytes of an array *)
fn file_path_of {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), at: pos_t, to: int): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, at, to, 4096, b)
  val () = put_char_v(b, 0)
in b end

(* Whether the sha256 of the file cmd[at, to) is the digits at cmd[hex_at, hex_at + 64); false when it cannot be read *)
fn file_has_digest {lc:agz}{hex_at:int}
  (cmd: !$A.borrow(byte, lc, 4096), at: pos_t, to: int, hex_at: int hex_at): bool = let
  val @(pa, pal) = $B.into_arr(file_path_of(cmd, at, to))
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  var got : $B.builder_v = $B.create()
  val read = put_file_sha256_m(bv_p, pal, got)
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
  val @(ga, gal) = $B.into_arr(got)
  val @(fz_g, bv_g) = $A.freeze<byte>(ga)
  val same = (if read then (if gal = 64 then same_digest(bv_g, gal, cmd, hex_at, 0) else false) else false): bool
  val () = $A.drop<byte>(fz_g, bv_g)
  val () = $A.free<byte>($A.thaw<byte>(fz_g))
in same end

(* Empties the file cmd[at, to), so bytes that are not the pinned ones are never left under its name *)
fn empty_file {lc:agz}(cmd: !$A.borrow(byte, lc, 4096), at: pos_t, to: int): void = let
  val @(pa, pal) = $B.into_arr(file_path_of(cmd, at, to))
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val opened = file_open_m(bv_p, pal, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
  val () = (case+ opened of
    | ~$R.ok(fd) => $R.discard<int><$F.io_error>($F.file_close(fd))
    | ~$R.err(_) => ()): void
  val () = $A.drop<byte>(fz_p, bv_p)
in $A.free<byte>($A.thaw<byte>(fz_p)) end

(* curl, run through the process package: fixed timeouts and a few retries, http and https only (the digest, not the transport, is what is trusted), a failed answer is an error *)
fn run_curl {lc:agz}
  (cmd: !$A.borrow(byte, lc, 4096), url_at: pos_t, url_to: int, file_at: pos_t, file_to: int): int = let
  val (nul_curl | curl_exec) = $P.path_of_string_proved("curl")
  val @(fz_curl, bv_curl) = $A.barr_freeze(curl_exec)
  val argv = $L.list_vt_cons(literal_arg("curl"), $L.list_vt_cons(literal_arg("-fsSL"),
    $L.list_vt_cons(literal_arg("--proto"), $L.list_vt_cons(literal_arg("=http,https"),
    $L.list_vt_cons(literal_arg("--proto-redir"), $L.list_vt_cons(literal_arg("=http,https"),
    $L.list_vt_cons(literal_arg("--connect-timeout"), $L.list_vt_cons(literal_arg("20"),
    $L.list_vt_cons(literal_arg("--max-time"), $L.list_vt_cons(literal_arg("900"),
    $L.list_vt_cons(literal_arg("--retry"), $L.list_vt_cons(literal_arg("3"),
    $L.list_vt_cons(literal_arg("--retry-delay"), $L.list_vt_cons(literal_arg("2"),
    $L.list_vt_cons(literal_arg("--url"), $L.list_vt_cons(copy_arg(cmd, url_at, url_to),
    $L.list_vt_cons(literal_arg("-o"), $L.list_vt_cons(copy_arg(cmd, file_at, file_to),
    $L.list_vt_nil()))))))))))))))))))
  val status = run_cmd(nul_curl | bv_curl, argv)
  val () = $A.cborrow_drop(fz_curl, bv_curl)
  val () = $A.barr_free($A.barr_thaw(fz_curl))
in status end

fn usage_text (): void = let
  val () = println! ("usage: bats fetch <url> <file> --sha256 <hex>")
  val () = println! ("")
  val () = println! ("Fetch an http or https URL to <file> (curl: fixed timeouts, 3 retries, redirects followed) and check that its")
  val () = println! ("sha256 is <hex> (64 lowercase hex digits). Exit 0 when it is. Otherwise <file> is left empty and")
  val () = println! ("the exit status is 1; a malformed command line is status 2.")
in end

fn usage_error (): void = let
  val () = prerr! ("usage: bats fetch <url> <file> --sha256 <hex> (<hex>: 64 lowercase hex digits; bats fetch --help)")
  val () = prerr_newline()
in set_exit_code(2) end

(* Fetches and checks: the arguments are in place and well formed *)
fn fetch_and_check {lc:agz}{hex_at:int}
  (cmd: !$A.borrow(byte, lc, 4096), url_at: pos_t, url_to: int, file_at: pos_t, file_to: int, hex_at: int hex_at): void =
  if run_curl(cmd, url_at, url_to, file_at, file_to) <> 0 then let
    val () = empty_file(cmd, file_at, file_to)
    val () = prerr! ("error: bats fetch: the download failed, so the file was emptied")
    val () = prerr_newline()
  in set_exit_code(1) end
  else if file_has_digest(cmd, file_at, file_to, hex_at) then ()
  else let
    val () = empty_file(cmd, file_at, file_to)
    val () = prerr! ("error: bats fetch: the sha256 of the download is not the one given, so the file was emptied")
    val () = prerr_newline()
  in set_exit_code(1) end

(* Reads <url> <file> --sha256 <hex> from cmd[first, ...) and runs it; anything else is a usage error *)
fn run_fetch {lc:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, lc, 4096), first: int first, total: int): void = let
  val url_to = find_nul(cmd, first)
in
  if url_to + 1 > 4096 then usage_error()
  else let
    val file_at = url_to + 1
    val file_to = find_nul(cmd, file_at)
  in
    if file_to + 1 > 4096 then usage_error()
    else let
      val flag_at = file_to + 1
      val flag_to = find_nul(cmd, flag_at)
    in
      if flag_to + 1 > 4096 then usage_error()
      else let
        val hex_at = flag_to + 1
        val hex_to = find_nul(cmd, hex_at)
      in
        if url_to = first then usage_error()
        else if file_to = file_at then usage_error()
        else if flag_to - flag_at <> 8 then usage_error()
        else if ~named_file(cmd, flag_at, flag_to, "--sha256", 8) then usage_error()
        else if hex_to - hex_at <> 64 then usage_error()
        else if hex_to + 1 <> total then usage_error()
        else if ~lowercase_hex(cmd, hex_at, 0) then usage_error()
        else fetch_and_check(cmd, first, url_to, file_at, file_to, hex_at)
      end
    end
  end
end

(* Whether the only argument cmd[first, total) is --help *)
fn sole_help {lc:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, lc, 4096), first: int first, total: int): bool = let
  val z = find_nul(cmd, first)
in
  if z - first <> 6 then false
  else if z + 1 <> total then false
  else named_file(cmd, first, z, "--help", 6)
end

(* Where the arguments after fetch start, or ~1 when argv[1] is not fetch *)
fn arguments_at {l:agz}{t:nat | t <= 4096} (cmd: !$A.borrow(byte, l, 4096), total: int t)
  : [r:int | r == ~1 || (0 <= r && r <= 4096)] int r = let
  val a = find_nul(cmd, 0) + 1
in
  if a > 4096 then ~1
  else let
    val z = find_nul(cmd, a)
  in
    if z - a <> 5 then ~1
    else if z + 1 > 4096 then ~1
    else if named_file(cmd, a, z, "fetch", 5) then z + 1
    else ~1
  end
end

(* Runs bats fetch when that is the command given and answers true; false for any other command *)


implement fetch_main () = let
  val buf = $A.alloc<byte>(4096)
  val read = $E.args_read(buf, 4096)
  val @(fz, cmd) = $A.freeze<byte>(buf)
  val handled = (case+ read of
    | ~$R.none() => false
    | ~$R.some(total) => let
        val first = arguments_at(cmd, total)
      in
        if first < 0 then false
        else let
          val () = (if total >= 4096 then let
              val () = prerr! ("error: bats fetch: the command line is longer than 4095 bytes")
              val () = prerr_newline()
            in set_exit_code(2) end
            else if first >= total then usage_error()
            else if sole_help(cmd, first, total) then usage_text()
            else run_fetch(cmd, first, total))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
