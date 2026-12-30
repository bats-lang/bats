staload "./build_named.sats" staload _ = "./bats_instances/build_named.dats"
staload BATS_SELF = "./build_named.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* build_named -- bats build-named [--only debug|release] [--repository <dir>]: the compiler of the checked-out commit,
   built by the running bats with BATS_COMMIT set to it, and a bats.pin beside each binary (bats-lang/bats#669; keyword: build-named) *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "pins.sats" staload _ = "bats_instances/pins.dats"

(* What the arguments say: debug and release named by --only (neither: both), and the repository cmd[at, to), or at < 0 *)
datavtype named_args =
  | NamedArgs of (bool, bool, pos_t, int)
  | NamedUsage of ()

fn usage_error (): void = let
  val () = prerr! ("usage: bats build-named [--only debug|release] [--repository <dir>]")
  val () = prerr_newline()
in set_exit_code(2) end

fn failed (what: string): void = let
  val () = prerr! ("bats build-named: ", what)
  val () = prerr_newline()
in set_exit_code(1) end

(* Each argument is a flag and its value: --only debug, --only release, --repository <dir> (keyword: build-named) *)
fun read_args {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (cmd: !$A.borrow(byte, l, 4096), p: int p, total: int,
   debug: bool, release: bool, repo_at: pos_t, repo_to: int): named_args =
  if p >= total then NamedArgs(debug, release, repo_at, repo_to)
  else let
    val flag_to = find_nul(cmd, p)
  in
    if flag_to + 1 > 4096 then NamedUsage()
    else if flag_to + 1 >= total then NamedUsage()
    else let
      val value_at = flag_to + 1
      val value_to = find_nul(cmd, value_at)
    in
      if value_to = value_at then NamedUsage()
      else if value_to + 1 > 4096 then NamedUsage()
      else if flag_to - p = 6 && named_file(cmd, p, flag_to, "--only", 6) then
        (if value_to - value_at = 5 && named_file(cmd, value_at, value_to, "debug", 5) then
          read_args(cmd, value_to + 1, total, true, release, repo_at, repo_to)
        else if value_to - value_at = 7 && named_file(cmd, value_at, value_to, "release", 7) then
          read_args(cmd, value_to + 1, total, debug, true, repo_at, repo_to)
        else NamedUsage())
      else if flag_to - p = 12 && named_file(cmd, p, flag_to, "--repository", 12) then
        read_args(cmd, value_to + 1, total, debug, release, value_at, value_to)
      else NamedUsage()
    end
  end

(* The checked-out commit, 40 hex digits and a newline from git, in out[0, 40); false when git names none *)
fn head_commit {lo:agz} (out: !$A.arr(byte, lo, 4096)): bool = let
  val @(status, kept) = tool_output("git",
    $L.list_vt_cons(literal_arg("rev-parse"), $L.list_vt_cons(literal_arg("--verify"), $L.list_vt_cons(literal_arg("--quiet"),
    $L.list_vt_cons(literal_arg("HEAD^{commit}"), $L.list_vt_nil())))), out)
in status = 0 && kept = 41 end

(* Whether git status lists a change of the working tree (tracked or not, ignored files aside): a compiler built from it is not the commit's *)
fn tree_changed (): bool = let
  val out = $A.alloc<byte>(4096)
  val @(status, kept) = tool_output("git",
    $L.list_vt_cons(literal_arg("status"), $L.list_vt_cons(literal_arg("--porcelain"), $L.list_vt_nil())), out)
  val @(fz, bv) = $A.freeze<byte>(out)
  val () = (if kept > 0 then prerr_seg(bv, 0, kept, 4096) else ())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in status <> 0 || kept > 0 end

(* The word as an argument *)
fn word_arg {sn:nat | sn < $B.BUILDER_CAP} (s: string sn, rest: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  $L.list_vt_cons(literal_arg(s), rest)

(* The build's arguments after `build`: native only, the profile named alone, the repository *)
fn build_args {lc:agz}
  (cmd: !$A.borrow(byte, lc, 4096), debug: bool, release: bool, repo_at: pos_t, repo_to: int): $L.listv($P.arg_entry) = let
  val tail = (if repo_at >= 0 then let
      var b : $B.builder_v = $B.create()
      val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, b)
    in word_arg("--repository", $L.list_vt_cons(mk_arg(b), $L.list_vt_nil())) end
    else $L.list_vt_nil()): $L.listv($P.arg_entry)
  val tail = (if debug && ~release then word_arg("--only", word_arg("debug", tail))
    else if release && ~debug then word_arg("--only", word_arg("release", tail))
    else tail): $L.listv($P.arg_entry)
in word_arg("build", word_arg("--only", word_arg("native", tail))) end

(* Runs this bats (argv[0], cmd[0, argv0_to)) with the build's arguments and BATS_COMMIT=commit[0, 40), on this process's
   streams; its exit status, 127 when it did not start (keyword: build-named) *)
fn run_build {lc,lh:agz}
  (cmd: !$A.borrow(byte, lc, 4096), argv0_to: int, commit: !$A.borrow(byte, lh, 4096),
   debug: bool, release: bool, repo_at: pos_t, repo_to: int): int = let
  var program : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, 0, argv0_to, 4096, program)
  var argv0 : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, 0, argv0_to, 4096, argv0)
  val argv = $L.list_vt_cons(mk_arg(argv0), build_args(cmd, debug, release, repo_at, repo_to))
  var named : $B.builder_v = $B.create()
  val () = bput_v(named, "BATS_COMMIT=")
  val () = copy_to_builder_v(commit, 0, 40, 4096, named)
  val extra = $L.list_vt_cons(mk_arg(named), $L.list_vt_nil())
  val (nul | exec, _) = $P.path_of_builder_proved(program)
  val @(fz, bv) = $A.barr_freeze(exec)
  val spawned = spawn_child_with(nul | bv, argv, extra, $P.dev_null(), $P.inherit(), $P.inherit())
  val status = (case+ spawned of
    | ~$R.err(_) => 127
    | ~$R.ok(sp) => let
        val+ ~$P.spawn_pipes_mk(child, in_end, out_end, err_end) = sp
        val () = $P.pipe_end_close(in_end)
        val () = $P.pipe_end_close(out_end)
        val () = $P.pipe_end_close(err_end)
      in
        case+ $P.child_wait_outcome(child) of
        | ~$P.child_exited(n) => n
        | ~$P.child_signaled(n) => 128 + n
        | ~$P.child_wait_failed(_) => 1
        | ~$P.child_wait_unexpected(_) => 1
      end): int
  val () = $A.cborrow_drop(fz, bv)
  val () = $A.barr_free($A.barr_thaw(fz))
in status end

(* Writes <binary>.pin as "<commit> <sha256 of the binary>\n", quire's record of a compiler's commit beside it, and says so;
   false when the binary cannot be read or the record written (keyword: build-named) *)
fn write_pin {lh:agz}{bn,pn:nat | bn < $B.BUILDER_CAP; pn < $B.BUILDER_CAP}
  (commit: !$A.borrow(byte, lh, 4096), binary: string bn, record: string pn): bool = let
  val @(pa, pal) = str_into_arr(binary)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val @(hashed, line) = let
    var made : $B.builder_v = $B.create()
    val () = copy_to_builder_v(commit, 0, 40, 4096, made)
    val () = bput_v(made, " ")
    val read = put_file_sha256_m(bv_p, pal, made)
    val () = bput_v(made, "\n")
  in @(read, made) end
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in
  if ~hashed then let
    val () = $B.builder_free(line)
    val () = failed("the built binary cannot be read to record its sha256")
  in false end
  else (case+ write_changed(record, line) of
    | FileSame() => let val () = println! ("bats build-named: ", record, " records the build") in true end
    | FileWritten() => let val () = println! ("bats build-named: ", record, " records the build") in true end
    | FileNotWritten() => let val () = failed("the record beside the binary cannot be written") in false end)
end

(* The whole command once the arguments are read (keyword: build-named) *)
fn build_named {lc:agz}
  (cmd: !$A.borrow(byte, lc, 4096), argv0_to: int, debug: bool, release: bool, repo_at: pos_t, repo_to: int): void = let
  val head = $A.alloc<byte>(4096)
  val named = head_commit(head)
  val @(fz_h, bv_h) = $A.freeze<byte>(head)
  val () = (if ~named then failed("git names no checked-out commit here; run it at the root of a checkout of bats")
    else if tree_changed() then failed("the working tree differs from the checked-out commit (above), so the compiler would not be that commit's; commit or remove the changes")
    else let
      val status = run_build(cmd, argv0_to, bv_h, debug, release, repo_at, repo_to)
    in
      if status <> 0 then failed("the build of the compiler failed")
      else let
        val () = print! ("bats build-named: built from ")
        val () = print_borrow(bv_h, 0, 40, 4096)
        val () = print_newline()
        val both = debug = release
        val debug_ok = (if debug || both then write_pin(bv_h, "dist/debug/bats", "dist/debug/bats.pin") else true): bool
      in
        if debug_ok && (release || both) then let val _ = write_pin(bv_h, "dist/release/bats", "dist/release/bats.pin") in () end
        else ()
      end
    end)
  val () = $A.drop<byte>(fz_h, bv_h)
in $A.free<byte>($A.thaw<byte>(fz_h)) end

(* Where the arguments after build-named start, or ~1 when argv[1] is not build-named *)
fn arguments_at {l:agz} (cmd: !$A.borrow(byte, l, 4096)): [r:int | r == ~1 || (0 <= r && r <= 4096)] int r = let
  val a = find_nul(cmd, 0) + 1
in
  if a > 4096 then ~1
  else let
    val z = find_nul(cmd, a)
  in
    if z - a <> 11 then ~1
    else if z + 1 > 4096 then ~1
    else if named_file(cmd, a, z, "build-named", 11) then z + 1
    else ~1
  end
end

(* Runs bats build-named when that is the command given and answers true; false for any other command *)


implement build_named_main () = let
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
              val () = prerr! ("error: bats build-named: the command line is longer than 4095 bytes")
              val () = prerr_newline()
            in set_exit_code(2) end
            else (case+ read_args(cmd, first, total, false, false, ~1, 0) of
              | ~NamedUsage() => usage_error()
              | ~NamedArgs(debug, release, repo_at, repo_to) =>
                build_named(cmd, find_nul(cmd, 0), debug, release, repo_at, repo_to)))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
