staload "./commands.sats" staload _ = "./bats_instances/commands.dats"
staload BATS_SELF = "./commands.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "arith/src/lib.dats" staload _ = "arith/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "file/src/lib.dats" staload _ = "file/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "str/src/lib.dats" staload _ = "str/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
staload "toml/src/lib.dats" staload _ = "toml/src/bats_instances/lib.dats"
(* commands -- subcommand implementations for the bats compiler *)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload AR = "arith/src/lib.sats"
staload B = "builder/src/lib.sats"
staload E = "env/src/lib.sats"
staload F = "file/src/lib.sats"
staload L = "list/src/lib.sats"
staload S = "str/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"
staload T = "toml/src/lib.sats"

staload "helpers.sats" staload _ = "bats_instances/helpers.dats"
staload "build.sats" staload _ = "bats_instances/build.dats"
staload "lexer.sats" staload _ = "bats_instances/lexer.dats"
staload "emitter.sats" staload _ = "bats_instances/emitter.dats"
staload "docs.sats" staload _ = "bats_instances/docs.dats"
staload "lock.sats" staload _ = "bats_instances/lock.dats"

(* ============================================================
   do_test: build and run tests
   ============================================================ *)

(* The tests of the .bats file at the NUL-terminated path p, as
   <targets><name>NUL entries appended to out (collect_tests); the number
   of them *)
fn file_tests {lp:agz}{np:pos}{pm:nat | pm <= np; pm <= 524288}
  (p: !$A.borrow(byte, lp, np), pm: int pm, out: !$B.builder_v >> $B.builder_v): int =
  case+ read_whole_m(p, pm) of
  | ~whole_err(_) => 0
  | ~whole_ok(ar, piece, m, n) => let
      val @(fz_s, bv_s) = $A.freeze<byte>(piece)
      val xs = lex_spans(bv_s, n, m)
      val k = collect_tests(bv_s, m, xs, out)
      val () = spans_free(xs)
      val () = $A.drop<byte>(fz_s, bv_s)
      val () = whole_free(ar, $A.thaw<byte>(fz_s))
    in k end

(* Whether t[p, p + fl) is f[0, fl) *)
fun match_here {lt,lf:agz}{nt:pos}{tm:nat | tm <= nt}{j:nat | j <= 4096} .<4096 - j>.
  (t: !$A.borrow(byte, lt, nt), tm: int tm, p: pos_t, f: !$A.borrow(byte, lf, 4096), j: int j, fl: int): bool =
  if j >= fl then true
  else if j >= 4096 then false
  else if peek(t, p + j, tm) <> byte2int0($A.read<byte>(f, j)) then false
  else match_here(t, tm, p, f, j + 1, fl)

(* Whether the name t[p, e) contains f[0, fl) (Rust: --filter, a
   substring match on the test name); t holds tm bytes *)
fun name_has {lt,lf:agz}{nt:pos}{tm:nat | tm <= nt}{p:nat | p <= tm} .<tm - p>.
  (t: !$A.borrow(byte, lt, nt), tm: int tm, p: int p, e: int, f: !$A.borrow(byte, lf, 4096), fl: int): bool =
  if p + fl > e then false
  else if match_here(t, tm, p, f, 0, fl) then true
  else if p >= tm then false
  else name_has(t, tm, p + 1, e, f, fl)

(* The calls of the selected tests among the entries t[p, e) of module
   Tm, appended to out; the number selected. A test is selected when
   its block targets the runner's target (wasm when wasm, else native)
   and its name contains the filter. *)
fun put_calls {lt,lf:agz}{nt:pos}{tm:nat | tm <= nt}{p:nat | p <= tm} .<tm - p>.
  (t: !$A.borrow(byte, lt, nt), tm: int tm, p: int p, e: int, m: int, k: int, wasm: bool,
   f: !$A.borrow(byte, lf, 4096), fl: int, out: !$B.builder_v >> $B.builder_v, sel: int): int =
  if p >= e then sel
  else if p >= tm then sel
  else let
    val targets = targets_of_byte(byte2int0($A.read<byte>(t, p)))
    val ne = find_null_bv_from(t, p + 1, tm)
    val targeted = runs_on(targets, wasm)
    val chosen = (if ~targeted then false else name_has(t, tm, p + 1, ne, f, fl)): bool
    val () = (if chosen then let
        val () = bput_v(out, "  val f = f + __bats_run($T")
        val () = put_int_v(out, m)
        val () = bput_v(out, ".__bats_test(")
        val () = put_int_v(out, k)
        val () = bput_v(out, "), \"")
        val () = copy_to_builder_v(t, p + 1, ne, tm, out)
      in bput_v(out, "\")\n") end
      else ())
    val nx = ne + 1
  in
    if nx <= p then sel
    else if nx > tm then sel
    else put_calls(t, tm, nx, e, m, k + 1, wasm, f, fl, out, (if chosen then sel + 1 else sel))
  end

(* Whether files[p] starts src/bin/ *)
fn in_src_bin {l:agz}{n:pos}{fm:nat | fm <= n} (files: !$A.borrow(byte, l, n), fm: int fm, p: pos_t): bool = let
  var c = @[char][8]('s', 'r', 'c', '/', 'b', 'i', 'n', '/')
in lit_at(files, p, fm, c, 8) end

(* The module files[p, ne) (src/<stem>.bats) with tests t[0, tlen):
   its staload as Tm appended to stl, the calls of its selected native
   tests to calls and of its selected wasm tests to wcalls; @(native
   tests selected, wasm tests selected) *)
fn add_module {lf,lt,lg:agz}{nf:pos}{fm:nat | fm <= nf}{nt:pos}{tm:nat | tm <= nt}
  (files: !$A.borrow(byte, lf, nf), fm: int fm, p: pos_t, ne: pos_t,
   t: !$A.borrow(byte, lt, nt), tlen: int tm, m: int,
   f: !$A.borrow(byte, lg, 4096), fl: int, want_native: bool, want_wasm: bool,
   stl: !$B.builder_v >> $B.builder_v, calls: !$B.builder_v >> $B.builder_v,
   wcalls: !$B.builder_v >> $B.builder_v): @(int, int) = let
  val () = bput_v(stl, "staload T")
  val () = put_int_v(stl, m)
  val () = bput_v(stl, " = \"")
  (* src/<stem>.bats: the module's .sats is <stem>.sats *)
  val () = copy_to_builder_v(files, p + 4, ne - 5, fm, stl)
  val () = bput_v(stl, ".sats\"\n")
  val sn = (if want_native then put_calls(t, tlen, 0, tlen, m, 0, false, f, fl, calls, 0) else 0): int
  val sw = (if want_wasm then put_calls(t, tlen, 0, tlen, m, 0, true, f, fl, wcalls, 0) else 0): int
in @(sn, sw) end

(* The file files[p, ne) with k tests t[0, tlen) added to the scan:
   @(native selected, wasm selected, modules, files of src/bin/ with
   tests) updated *)
fn add_file {lf,lt,lg:agz}{nf:pos}{fm:nat | fm <= nf}{nt:pos}{tm:nat | tm <= nt}
  (k: int, is_bin: bool, files: !$A.borrow(byte, lf, nf), fm: int fm, p: pos_t, ne: pos_t,
   t: !$A.borrow(byte, lt, nt), tlen: int tm,
   f: !$A.borrow(byte, lg, 4096), fl: int, want_native: bool, want_wasm: bool,
   stl: !$B.builder_v >> $B.builder_v, calls: !$B.builder_v >> $B.builder_v,
   wcalls: !$B.builder_v >> $B.builder_v,
   nat: int, was: int, m: int, bins: int): @(int, int, int, int) =
  if k <= 0 then @(nat, was, m, bins)
  else if is_bin then let
    (* The runner links the modules of src/, not the binaries *)
    val () = prerr! ("error: the tests of ")
    val () = prerr_seg(files, p, ne, fm)
    val () = prerr! (" cannot run: move them to a module of src/\n")
  in @(nat, was, m, bins + 1) end
  else let
    val @(sn, sw) = add_module(files, fm, p, ne, t, tlen, m, f, fl, want_native, want_wasm, stl, calls, wcalls)
  in @(nat + sn, was + sw, m + 1, bins) end

(* Over the sorted .bats files files[p, e) of src/: for each module of
   src/ with tests, a staload of it as Tm and the calls of its selected
   tests, appended to stl and calls. @(native tests selected, wasm tests
   selected, modules, files of src/bin/ with tests) *)
fun scan_modules {lf,lt:agz}{nf:pos}{fm:nat | fm <= nf}{p:nat | p <= fm} .<fm - p>.
  (files: !$A.borrow(byte, lf, nf), fm: int fm, p: int p, e: int,
   f: !$A.borrow(byte, lt, 4096), fl: int, want_native: bool, want_wasm: bool,
   stl: !$B.builder_v >> $B.builder_v, calls: !$B.builder_v >> $B.builder_v,
   wcalls: !$B.builder_v >> $B.builder_v,
   nat: int, was: int, m: int, bins: int): @(int, int, int, int) =
  if p >= e then @(nat, was, m, bins)
  else if p >= fm then @(nat, was, m, bins)
  else let
    val ne = find_null_bv_from(files, p, fm)
    var pb : $B.builder_v = $B.create()
    val () = copy_to_builder_v(files, p, ne + 1, fm, pb)
    val @(pa, pal) = $B.into_arr(pb)
    val @(fz_p, bv_p) = $A.freeze<byte>(pa)
    var tb : $B.builder_v = $B.create()
    val k = file_tests(bv_p, pal, tb)
    val () = $A.drop<byte>(fz_p, bv_p)
    val () = $A.free<byte>($A.thaw<byte>(fz_p))
    val @(ta, tlen) = $B.into_arr(tb)
    val @(fz_t, bv_t) = $A.freeze<byte>(ta)
    val is_bin = in_src_bin(files, fm, p)
    val @(n2, w2, m2, b2) = add_file(k, is_bin, files, fm, p, ne, bv_t, tlen, f, fl,
      want_native, want_wasm, stl, calls, wcalls, nat, was, m, bins)
    val () = $A.drop<byte>(fz_t, bv_t)
    val () = $A.free<byte>($A.thaw<byte>(fz_t))
    val nx = ne + 1
  in
    if nx <= p then @(n2, w2, m2, b2)
    else if nx > fm then @(n2, w2, m2, b2)
    else scan_modules(files, fm, nx, e, f, fl, want_native, want_wasm, stl, calls, wcalls, n2, w2, m2, b2)
  end

(* Runs sh -c cmd; its exit status *)
fn run_sh {sn:nat | sn < 524288} (cmd: string sn): int = let
  val (nul_e | exec) = $P.path_of_string_proved("sh")
  val @(fz_e, bv_e) = $A.barr_freeze(exec)
  var b1 = $B.create() val () = bput_v(b1, "sh")
  var b2 = $B.create() val () = bput_v(b2, "-c")
  var b3 = $B.create() val () = bput_v(b3, cmd)
  val argv = $L.list_vt_cons(mk_arg(b1), $L.list_vt_cons(mk_arg(b2),
    $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil())))
  val r = run_cmd(nul_e | bv_e, argv)
  val () = $A.cborrow_drop(fz_e, bv_e)
  val () = $A.barr_free($A.barr_thaw(fz_e))
in r end

(* Changes to the directory s; whether it could *)
fn chdir_to {sn:nat | sn < 524288} (s: string sn): bool = let
  val @(pa, pa_len) = str_into_arr(s)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val ok = (case+ file_chdir_m(bv_p, pa_len) of
    | ~$R.ok(_) => true | ~$R.err(_) => false): bool
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in ok end

(* Runs the built native runner; whether its tests passed *)
fn run_native_runner (n: int): bool = let
  val () = (if ~is_quiet() then prerr! ("running ", n, " native test(s)\n") else ())
  val (nul_x | ex) = $P.path_of_string_proved("build/_bats_test/dist/debug/_bats_test")
  val @(fz_x, bv_x) = $A.barr_freeze(ex)
  var a0 = $B.create() val () = bput_v(a0, "_bats_test")
  val st = run_program(nul_x | bv_x, $L.list_vt_cons(mk_arg(a0), $L.list_vt_nil()))
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
  val passed = (case+ st of ~Exited(status) => status = 0 | ~NotStarted() => false): bool
in
  if passed then true
  else let
    val () = prerr! ("error: native test failed\n")
  in false end
end

(* Runs the built wasm runner in Node (Rust: run_wasm_tests); whether its
   tests passed *)
fn run_wasm_runner (n: int): bool = let
  val () = (if ~is_quiet() then prerr! ("running ", n, " wasm test(s)\n") else ())
  val (nul_x | ex) = $P.path_of_string_proved("node")
  val @(fz_x, bv_x) = $A.barr_freeze(ex)
  var a0 = $B.create() val () = bput_v(a0, "node")
  var a1 = $B.create() val () = bput_v(a1, "build/_bats_test_wasm/_bats_test_harness.mjs")
  val st = run_program(nul_x | bv_x, $L.list_vt_cons(mk_arg(a0), $L.list_vt_cons(mk_arg(a1), $L.list_vt_nil())))
  val () = $A.cborrow_drop(fz_x, bv_x)
  val () = $A.barr_free($A.barr_thaw(fz_x))
in
  case+ st of
  | ~Exited(0) => true
  | ~Exited(_) => let
      val () = prerr! ("error: wasm test failed\n")
    in false end
  | ~NotStarted() => let
      val () = prerr! ("error: cannot run node\n")
    in false end
end

(* Writes b to rel in the test runner's directory (build/_bats_test,
   or build/_bats_test_wasm for wasm); whether it was written whole *)
fn runner_write {sn:nat | sn < 4096} (wasm: bool, rel: string sn, b: $B.builder_v): bool = let
  var pb : $B.builder_v = $B.create()
  val () = (if wasm then bput_v(pb, "build/_bats_test_wasm/") else bput_v(pb, "build/_bats_test/"))
  val () = bput_v(pb, rel)
  val () = put_char_v(pb, 0)
  val @(pa, pal) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val r = (case+ write_settled(bv_p, pal, write_file_from_builder_m(bv_p, pal, b)) of
    | ~Settled() => true
    | ~Failed() => false): bool
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in r end

(* Enters the test runner's directory; whether it could *)
fn runner_enter (wasm: bool): bool =
  if wasm then chdir_to("build/_bats_test_wasm") else chdir_to("build/_bats_test")

(* The Node harness of the wasm runner: it gives the runner print and
   exit (the wasm runtime's bats_host_print and bats_host_exit), runs its
   dynload and main0, and exits with its status *)
fn wasm_harness (): $B.builder_v = let
  var h : $B.builder_v = $B.create()
  val () = bput_v(h, "import { readFileSync, writeSync } from \"node:fs\";\n")
  val () = bput_v(h, "const bytes = readFileSync(new URL(\"./dist/debug/_bats_test.wasm\", import.meta.url));\n")
  val () = bput_v(h, "let memory = null;\n")
  val () = bput_v(h, "const env = {\n  bats_host_print: (p, n) => { writeSync(1, new Uint8Array(memory.buffer, p, n)); },\n  bats_host_exit: (c) => { process.exit(c); },\n};\n")
  val () = bput_v(h, "const { instance } = await WebAssembly.instantiate(bytes, { env });\n")
  val () = bput_v(h, "memory = instance.exports.memory;\ninstance.exports.bats_dynload();\ninstance.exports.mainats_0_void();\n")
in h end

(* Builds the test runner in dir (build/_bats_test, or
   build/_bats_test_wasm for wasm), a copy of the package's src/ modules
   with one binary whose main0 runs the selected tests, and runs it
   (natively, or in Node): stl[0, sl) staloads the modules, calls runs
   the n tests. Whether the tests passed; the error is reported. *)
fn run_runner {ls:agz}{ns:pos}{sn:nat | sn <= ns}
  (wasm: bool, stl: !$A.borrow(byte, ls, ns), sl: int sn, calls: $B.builder_v, n: int): bool = let
  val rc = (if wasm then run_sh("rm -rf build/_bats_test_wasm && mkdir -p build/_bats_test_wasm/src/bin && cp src/*.bats build/_bats_test_wasm/src/ && ln -s ../../bats_modules build/_bats_test_wasm/bats_modules")
            else run_sh("rm -rf build/_bats_test && mkdir -p build/_bats_test/src/bin && cp src/*.bats build/_bats_test/src/ && ln -s ../../bats_modules build/_bats_test/bats_modules")): int
  var toml : $B.builder_v = $B.create()
  val () = bput_v(toml, "[package]\nname = \"_bats_test\"\nkind = \"bin\"\n")
  val () = (if read_unsafe_flag() then bput_v(toml, "unsafe = true\n") else ())
  val w1 = runner_write(wasm, "bats.toml", toml)
  var runner : $B.builder_v = $B.create()
  val () = (if wasm then bput_v(runner, "#target wasm binary\n\n") else ())
  val () = bput_v(runner, "#include \"share/atspre_staload.hats\"\n\n")
  val () = copy_to_builder_v(stl, 0, sl, sl, runner)
  val () = bput_v(runner, "\n(* 1 when the test failed; its PASS or FAIL line, as the Rust bats's runner prints it *)\n")
  val () = bput_v(runner, "fn __bats_run (ok: bool, name: string): int =\n  if ok then let val () = println! (\"  PASS \", name) in 0 end\n  else let val () = println! (\"  FAIL \", name) in 1 end\n\n")
  val () = bput_v(runner, "implement main0 () = let\n  val f = 0\n")
  val () = append_builder(runner, calls)
  (* The Rust bats's wasm harness also printed the counts *)
  val () = (if wasm then let
      val () = bput_v(runner, "  val () = println! (")
      val () = put_int_v(runner, n)
    in bput_v(runner, " - f, \" passed, \", f, \" failed\")\n") end
    else ())
  val () = bput_v(runner, "in if f > 0 then exit_void(1) else () end\n")
  val w2 = runner_write(wasm, "src/bin/_bats_test.bats", runner)
  val w3 = (if wasm then runner_write(wasm, "_bats_test_harness.mjs", wasm_harness()) else true): bool
in
  if rc <> 0 then let
    val () = prerr! ("error: cannot set up the test runner in build/\n")
  in false end
  else if ~w1 then let
    val () = prerr! ("error: cannot write the test runner's bats.toml\n")
  in false end
  else if ~w2 then let
    val () = prerr! ("error: cannot write the test runner\n")
  in false end
  else if ~w3 then let
    val () = prerr! ("error: cannot write the wasm test harness\n")
  in false end
  else if ~runner_enter(wasm) then let
    val () = prerr! ("error: cannot enter the test runner's directory\n")
  in false end
  else let
    (* The runner is built as any binary, but not announced *)
    val q = is_quiet()
    val () = set_quiet(true)
    val () = do_build_plain(Debug(), (if wasm then Wasm() else Native()): target, ThroughLink())
    val () = set_quiet(q)
    val back = chdir_to("../..")
  in
    if ~back then let
      val () = prerr! ("error: cannot leave the test runner's directory\n")
    in false end
    else if has_build_err() then false
    else if wasm then run_wasm_runner(n)
    else run_native_runner(n)
  end
end

(* bats test (Rust: build::test): the tests of the $UNITTEST.run blocks
   of src/, those whose name contains f[0, fl), run natively; "no tests
   found" when none is selected, "all tests passed" when all pass. *)


(* What the scan found: an error for tests in src/bin/, "no tests found",
   or the native runner then the wasm runner (Rust: build::test) *)
fn finish_test (nn: int, nw: int, bins: int, stl: $B.builder_v, calls: $B.builder_v, wcalls: $B.builder_v): void =
  if bins > 0 then let
    val () = $B.builder_free(stl)
    val () = $B.builder_free(calls)
    val () = $B.builder_free(wcalls)
  in set_build_err() end
  else if nn + nw = 0 then let
    val () = $B.builder_free(stl)
    val () = $B.builder_free(calls)
    val () = $B.builder_free(wcalls)
  in if is_quiet() then () else prerr! ("no tests found\n") end
  else let
    val @(sa, sl) = $B.into_arr(stl)
    val @(fz_s, bv_s) = $A.freeze<byte>(sa)
    val () = set_test_mode(true)
    val ok_n = (if nn > 0 then run_runner(false, bv_s, sl, calls, nn)
                else let val () = $B.builder_free(calls) in true end): bool
    val ok_w = (if ~ok_n then let val () = $B.builder_free(wcalls) in false end
                else if nw > 0 then run_runner(true, bv_s, sl, wcalls, nw)
                else let val () = $B.builder_free(wcalls) in true end): bool
    val () = set_test_mode(false)
    val () = $A.drop<byte>(fz_s, bv_s)
    val () = $A.free<byte>($A.thaw<byte>(fz_s))
  in
    if ~ok_w then set_build_err()
    else if is_quiet() then ()
    else prerr! ("all tests passed\n")
  end

implement do_test (f, fl, want_native, want_wasm) = let
  var sd : $B.builder_v = $B.create()
  val () = bput_v(sd, "src")
  val @(fa, flen) = sorted_bats_files_m(sd)
  val @(fz_f, bv_f) = $A.freeze<byte>(fa)
  var stl : $B.builder_v = $B.create()
  var calls : $B.builder_v = $B.create()
  var wcalls : $B.builder_v = $B.create()
  val @(nn, nw, _, bins) = scan_modules(bv_f, flen, 0, flen, f, fl, want_native, want_wasm, stl, calls, wcalls, 0, 0, 0, 0)
  val () = $A.drop<byte>(fz_f, bv_f)
  val () = $A.free<byte>($A.thaw<byte>(fz_f))
in finish_test(nn, nw, bins, stl, calls, wcalls) end

(* ============================================================
   upload: package library for repository
   ============================================================ *)

(* The sidecar line in sc (the hash so far) completed and written to
   zp + ".sha256", or the error when the archive could not be hashed *)
fn finish_sidecar {lz:agz}{nz:pos}{zm:nat | zm <= nz; zm <= 524288}
  (ok: bool, sc: $B.builder_v, zp: !$A.borrow(byte, lz, nz), zm: int zm, zlen: int): void =
  if ~ok then let
    val () = $B.builder_free(sc)
    val () = set_build_err()
  in prerr! ("error: cannot read archive for checksum\n") end
  else let
    var line = sc
    val () = bput_v(line, "  ")
    val base = find_basename_start(zp, 0, zm, ~1)
    val () = copy_to_builder_v(zp, base, zlen, zm, line)
    val () = bput_v(line, "\n")
    var sp: $B.builder_v = $B.create()
    val () = copy_to_builder_v(zp, 0, zlen, zm, sp)
    val () = bput_v(sp, ".sha256")
    val () = put_char_v(sp, 0)
    val @(spa, spl) = $B.into_arr(sp)
    val @(fz_sp, bv_sp) = $A.freeze<byte>(spa)
    (* said, and the build failed, if the sidecar cannot be written *)
    val () = (case+ write_settled(bv_sp, spl, write_file_from_builder_m(bv_sp, spl, line)) of
      | ~Settled() => ()
      (* nothing follows the sidecar *)
      | ~Failed() => ())
    val () = $A.drop<byte>(fz_sp, bv_sp)
    val () = $A.free<byte>($A.thaw<byte>(fz_sp))
  in end

(* Writes "<sha256 of the archive>  <archive filename>\n" to the sidecar
   of the archive at zp[0, zlen) (NUL-terminated), as the Rust bats did *)
fn write_sidecar {lz:agz}{nz:pos}{zm:nat | zm <= nz; zm <= 524288} (zp: !$A.borrow(byte, lz, nz), zm: int zm, zlen: int): void = let
  var sc: $B.builder_v = $B.create()
  val ok = put_file_sha256_m(zp, zm, sc)
in finish_sidecar(ok, sc, zp, zm, zlen) end

(* The end of the line starting at i: the next '\n', or len *)
fun line_end {l:agz}{n:pos}{i,len:nat | i <= len; len <= n} .<len - i>.
  (b: !$A.borrow(byte, l, n), i: int i, len: int len): [e:nat | i <= e; e <= len] int e =
  if i >= len then i
  else if byte2int0($A.read<byte>(b, i)) = 10 then i
  else line_end(b, i + 1, len)

(* Whether c is whitespace as Rust's str::trim sees it (ASCII) *)
fn is_ws (c: int): bool =
  $AR.eq_int_int(c, 32) || $AR.eq_int_int(c, 9) || $AR.eq_int_int(c, 10) ||
  $AR.eq_int_int(c, 11) || $AR.eq_int_int(c, 12) || $AR.eq_int_int(c, 13)

(* The first non-whitespace position in [i, e), or e *)
fun skip_ws {l:agz}{n:pos}{i,e:nat | i <= e; e <= n} .<e - i>.
  (b: !$A.borrow(byte, l, n), i: int i, e: int e): [r:nat | i <= r; r <= e] int r =
  if i >= e then e
  else if is_ws(byte2int0($A.read<byte>(b, i))) then skip_ws(b, i + 1, e)
  else i

(* The end of [s, e) with trailing whitespace dropped *)
fun trim_end {l:agz}{n:pos}{s,e:nat | s <= e; e <= n} .<e - s>.
  (b: !$A.borrow(byte, l, n), s: int s, e: int e): [r:nat | s <= r; r <= e] int r =
  if e <= s then s
  else if is_ws(byte2int0($A.read<byte>(b, e - 1))) then trim_end(b, s, e - 1)
  else e

(* Whether [i, e) holds a '=' *)
fun has_eq {l:agz}{n:pos}{i,e:nat | i <= e; e <= n} .<e - i>.
  (b: !$A.borrow(byte, l, n), i: int i, e: int e): bool =
  if i >= e then false
  else if byte2int0($A.read<byte>(b, i)) = 61 then true
  else has_eq(b, i + 1, e)

(* Rust's inject_version: a line whose trim starts with "version" and
   holds '=' *)
fn is_version_line {l:agz}{n:pos}{s,e:nat | s <= e; e <= n}
  (b: !$A.borrow(byte, l, n), s: int s, e: int e, n: int n): bool = let
  var c = @[char][7]('v', 'e', 'r', 's', 'i', 'o', 'n')
  val t = skip_ws(b, s, e)
in
  if t + 7 > e then false
  else if lit_at(b, t, n, c, 7) then has_eq(b, s, e)
  else false
end

(* Whether the trimmed line is "[package]" *)
fn is_package_line {l:agz}{n:pos}{s,e:nat | s <= e; e <= n}
  (b: !$A.borrow(byte, l, n), s: int s, e: int e, n: int n): bool = let
  var c = @[char][9]('\[', 'p', 'a', 'c', 'k', 'a', 'g', 'e', ']')
  val t = skip_ws(b, s, e)
  val te = trim_end(b, t, e)
in
  if te - t <> 9 then false else lit_at(b, t, n, c, 9)
end

(* Whether any line of b[i, len) is a version line *)
fun any_version_line {l:agz}{n:pos}{i,len:nat | i <= len; len <= n} .<len - i>.
  (b: !$A.borrow(byte, l, n), i: int i, len: int len, n: int n): bool =
  if i >= len then false
  else let
    val e = line_end(b, i, len)
  in
    if is_version_line(b, i, e, n) then true
    else if e >= len then false
    else any_version_line(b, e + 1, len, n)
  end

(* version = "<v>" and a newline *)
fn put_version_line {lv:agz}{vn:pos}{nv:nat | nv <= vn}
  (out: !$B.builder_v >> $B.builder_v,
   v: !$A.borrow(byte, lv, vn), vlen: int, nv: int nv): void = let
  val () = bput_v(out, "version = \"")
  val () = copy_to_builder_v(v, 0, vlen, nv, out)
in bput_v(out, "\"\n") end

(* One line b[i, ce) of inject_lines *)
fn inject_line {l:agz}{n:pos}{lv:agz}{vn:pos}{nv:nat | nv <= vn}
  (b: !$A.borrow(byte, l, n), i: pos_t, ce: pos_t, n: int n,
   replace: bool, ver_line: bool, pkg_line: bool,
   v: !$A.borrow(byte, lv, vn), vlen: int, nv: int nv,
   out: !$B.builder_v >> $B.builder_v): void =
  if replace && ver_line then put_version_line(out, v, vlen, nv)
  else let
    val () = copy_to_builder_v(b, i, ce, n, out)
    val () = put_char_v(out, 10)
  in
    if replace then ()
    else if pkg_line then put_version_line(out, v, vlen, nv)
    else ()
  end

(* The end of the line [i, e) without a trailing '\r' *)
fn chop_cr {l:agz}{n:pos}{i,e:nat | i <= e; e <= n}
  (b: !$A.borrow(byte, l, n), i: int i, e: int e): [r:nat | i <= r; r <= e] int r =
  if e <= i then e
  else if byte2int0($A.read<byte>(b, e - 1)) = 13 then e - 1
  else e

(* Rust's inject_version over the lines of b[i, len): with a version
   line present (replace), each one becomes the new version line;
   otherwise the version line goes after "[package]". Every line ends
   with '\n' and loses a trailing '\r', as str::lines does. *)
fun inject_lines {l:agz}{n:pos}{lv:agz}{vn:pos}{nv:nat | nv <= vn}{i,len:nat | i <= len; len <= n} .<len - i>.
  (b: !$A.borrow(byte, l, n), i: int i, len: int len, n: int n, replace: bool,
   v: !$A.borrow(byte, lv, vn), vlen: int, nv: int nv,
   out: !$B.builder_v >> $B.builder_v): void =
  if i >= len then ()
  else let
    val e = line_end(b, i, len)
    val ce = chop_cr(b, i, e)
    val ver_line = is_version_line(b, i, ce, n)
    val pkg_line = is_package_line(b, i, ce, n)
    val () = inject_line(b, i, ce, n, replace, ver_line, pkg_line, v, vlen, nv, out)
  in if e >= len then () else inject_lines(b, e + 1, len, n, replace, v, vlen, nv, out) end

(* Frees an argument list that will not be run *)
fun free_args {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n)): void =
  case+ xs of
  | ~$L.list_vt_cons(a, rest) => let
      val @(arr, _) = a
      val () = $A.free<byte>(arr)
    in free_args(rest) end
  | ~$L.list_vt_nil() => ()

(* Writes bats.toml with the version injected (Rust: write_with_version)
   to build/upload/bats.toml; 0 on success *)
fn write_with_version {lv:agz}{vn:pos}{nv:nat | nv <= vn}
  (v: !$A.borrow(byte, lv, vn), vlen: int, nv: int nv): int = let
  val @(manifest_path, manifest_path_len) = str_into_arr("bats.toml")
  val @(fz_path, bv_path) = $A.freeze<byte>(manifest_path)
  val whole = read_whole_m(bv_path, manifest_path_len)
  val () = $A.drop<byte>(fz_path, bv_path)
  val () = $A.free<byte>($A.thaw<byte>(fz_path))
in
  case+ whole of
  | ~whole_ok(ar, piece, size, length) => let
      (* the manifest whole, not a prefix: it is zipped into the archive (manifest) *)
      val @(fz_text, bv_text) = $A.freeze<byte>(piece)
      val replace = any_version_line(bv_text, 0, length, size)
      var out: $B.builder_v = $B.create()
      val () = inject_lines(bv_text, 0, length, size, replace, v, vlen, nv, out)
      val () = $A.drop<byte>(fz_text, bv_text)
      val () = whole_free(ar, $A.thaw<byte>(fz_text))
      var dir: $B.builder_v = $B.create()
      val () = bput_v(dir, "build/upload")
      val _ = run_mkdir(dir)
      val @(upath, upath_len) = str_into_arr("build/upload/bats.toml")
      val @(fz_op, bv_op) = $A.freeze<byte>(upath)
      val rc = (case+ write_settled(bv_op, upath_len, write_file_from_builder_m(bv_op, upath_len, out)) of
        | ~Settled() => 0
        | ~Failed() => ~1): int
      val () = $A.drop<byte>(fz_op, bv_op)
      val () = $A.free<byte>($A.thaw<byte>(fz_op))
    in rc end
  | ~whole_err(_) => 1
end

(* repo: the --repository path in repo[0, rplen); rplen is 0 when it
   was not given. *)
(* git rev-parse --git-dir's exit code: 0 in a repository, > 0 outside
   one, -errno when git could not be run (Rust: resolve_version) *)
fn git_dir_rc (): int = let
  val (nul_ge | git_exec) = $P.path_of_string_proved("git")
  val @(fz_ge, bv_ge) = $A.barr_freeze(git_exec)
  var b1 = $B.create()
  val () = bput_v(b1, "git")
  var b2 = $B.create()
  val () = bput_v(b2, "rev-parse")
  var b3 = $B.create()
  val () = bput_v(b3, "--git-dir")
  val argv = $L.list_vt_cons(mk_arg(b1),
    $L.list_vt_cons(mk_arg(b2), $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil())))
  val out = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_ge | bv_ge, argv, out)
  val rc = (case+ outcome of
    | ~CaptureFits(_) => 0
    | ~CaptureFailed(status, _) => status
    | ~CaptureLonger(status, _, _) => status
    | ~CaptureReadFailed(_, _) => ~1
    | ~CaptureWaitFailed(_, _, _) => ~1
    | ~CaptureNotRun(e) => 0 - e): int
  val () = $A.free<byte>(out)
  val () = $A.cborrow_drop(fz_ge, bv_ge)
  val () = $A.barr_free($A.barr_thaw(fz_ge))
in rc end

(* Whether git status --porcelain lists anything (Rust: resolve_version) *)
fn git_tree_dirty (): bool = let
  val (nul_ge | git_exec) = $P.path_of_string_proved("git")
  val @(fz_ge, bv_ge) = $A.barr_freeze(git_exec)
  var b1 = $B.create()
  val () = bput_v(b1, "git")
  var b2 = $B.create()
  val () = bput_v(b2, "status")
  var b3 = $B.create()
  val () = bput_v(b3, "--porcelain")
  val argv = $L.list_vt_cons(mk_arg(b1),
    $L.list_vt_cons(mk_arg(b2), $L.list_vt_cons(mk_arg(b3), $L.list_vt_nil())))
  val out = $A.alloc<byte>(4096)
  val outcome = run_cmd_capture_outcome(nul_ge | bv_ge, argv, out)
  (* dirty when git printed anything, a longer output included; one that did not run says nothing (capture area) *)
  val dirty = (case+ outcome of
    | ~CaptureFits(n) => n > 0
    | ~CaptureFailed(_, n) => n > 0
    | ~CaptureLonger(_, _, _) => true
    | ~CaptureReadFailed(n, _) => n > 0
    | ~CaptureWaitFailed(n, _, _) => n > 0
    | ~CaptureNotRun(_) => false): bool
  val () = $A.free<byte>(out)
  val () = $A.cborrow_drop(fz_ge, bv_ge)
  val () = $A.barr_free($A.barr_thaw(fz_ge))
in dirty end

(* Whether a[0, t) and b[0, t) hold the same bytes *)
fun same_bytes {la,lb:agz}{na,nb:pos}{t:nat | t <= na; t <= nb}{i:nat | i <= t} .<t - i>.
  (a: !$A.arr(byte, la, na), b: !$A.arr(byte, lb, nb), t: int t, i: int i): bool =
  if i >= t then true
  else if $AR.eq_int_int(byte2int0($A.get<byte>(a, i)), byte2int0($A.get<byte>(b, i)))
  then same_bytes(a, b, t, i + 1)
  else false

(* A byte array with its size and the length of its contents *)
vtypedef filled_arr = [l:agz][n:pos][t:nat | t <= n] @($A.arr(byte, l, n), int n, int t)

(* The trunk when bats.toml sets none (Rust: config::load) *)
fn default_trunk (): filled_arr = let
  var main_c = @[char][4]('m', 'a', 'i', 'n')
  val a = $S.from_char_array(main_c, 4)
in @(a, 4, 4) end

(* The [package] value of key in bats.toml with its length, when set
   (Rust: config::load) *)
fn package_value {lk:agz}{nk:pos}
  (key: !$A.borrow(byte, lk, nk), klen: int nk): $R.option(filled_arr) =
  (case+ read_manifest() of
  | ~$R.ok(doc) => let
      var sec_c = @[char][7]('p', 'a', 'c', 'k', 'a', 'g', 'e')
      val @(fz_s, bv_s) = $A.freeze<byte>($S.from_char_array(sec_c, 7))
      val vbuf = $A.alloc<byte>(256)
      val vr = $T.get(doc, bv_s, 7, key, klen, vbuf, 256)
      val () = $A.drop<byte>(fz_s, bv_s)
      val () = $A.free<byte>($A.thaw<byte>(fz_s))
      val () = $T.toml_free(doc)
    in
      (case+ vr of
      | ~$R.some(k) => $R.some(@(vbuf, 256, k))
      | ~$R.none() => let
          val () = $A.free<byte>(vbuf)
        in $R.none() end): $R.option(filled_arr)
    end
  | ~$R.err(f) => let val () = toml_failure_free(f) in $R.none() end): $R.option(filled_arr)

(* [package] trunk from bats.toml with its length *)
fn read_trunk (): filled_arr = let
  var key_c = @[char][5]('t', 'r', 'u', 'n', 'k')
  val @(fz_k, bv_k) = $A.freeze<byte>($S.from_char_array(key_c, 5))
  val v = package_value(bv_k, 5)
  val () = $A.drop<byte>(fz_k, bv_k)
  val () = $A.free<byte>($A.thaw<byte>(fz_k))
in
  case+ v of
  | ~$R.some(a) => a
  | ~$R.none() => default_trunk()
end

(* Whether git rev-parse --abbrev-ref HEAD's output out[0, olen) names
   the trunk: the name and a newline. Detached HEAD never does.
   (Rust: resolve_version) *)
fn on_trunk {lo:agz}{b:nat | b <= 4096}{lt:agz}{n:pos}{t:nat | t <= n}
  (out: !$A.arr(byte, lo, 4096), olen: int b,
   trunk: !$A.arr(byte, lt, n), t: int t): bool = let
  var head_c = @[char][4]('H', 'E', 'A', 'D')
  val head = $S.from_char_array(head_c, 4)
  val head_match = same_bytes(out, head, 4, 0)
  val () = $A.free<byte>(head)
  val detached = (if t = 4 then head_match else false): bool
in
  if detached then false
  else if olen <> t + 1 then false
  else if $AR.eq_int_int(byte2int0($A.get<byte>(out, t)), 10) (* \n *)
  then same_bytes(out, trunk, t, 0)
  else false
end

(* A version: bytes with the array's size, the length, and whether it
   came from [package] version (true) or from git (false) *)
vtypedef version_arr = [l:agz][n:pos][m:nat | m <= n] @($A.arr(byte, l, n), int m, int, bool)

(* The bytes of a git answer a caller may read: what fits; none when the output was longer than
   the buffer or could not be read, since a timestamp or a branch name is not that long (capture area) *)
fn usable_len (outcome: capture_outcome): [k:nat | k <= 4096] int k =
  case+ outcome of
  | ~CaptureFits(n) => n
  | ~CaptureFailed(_, n) => n
  | ~CaptureLonger(_, _, _) => 0
  | ~CaptureReadFailed(_, _) => 0
  | ~CaptureWaitFailed(_, _, _) => 0
  | ~CaptureNotRun(_) => 0

(* The version from git: the last commit's date and seconds since
   midnight, with dev1 off the trunk (Rust: resolve_version) *)
fn git_version (): version_arr = let
  (* Get version from git commit timestamp *)
  val (nul_ge | git_exec) = $P.path_of_string_proved("git")
  val @(fz_ge, bv_ge) = $A.barr_freeze(git_exec)
  (* Get commit timestamp *)
  var ts_b1 = $B.create()
  val () = bput_v(ts_b1, "git")
  var ts_b2 = $B.create()
  val () = bput_v(ts_b2, "log")
  var ts_b3 = $B.create()
  val () = bput_v(ts_b3, "-1")
  var ts_b4 = $B.create()
  val () = bput_v(ts_b4, "--format=%ct")
  val ts_argv = $L.list_vt_cons(mk_arg(ts_b1),
    $L.list_vt_cons(mk_arg(ts_b2), $L.list_vt_cons(mk_arg(ts_b3),
    $L.list_vt_cons(mk_arg(ts_b4), $L.list_vt_nil()))))
  val ts_out = $A.alloc<byte>(4096)
  val ts_len = usable_len(run_cmd_capture_outcome(nul_ge | bv_ge, ts_argv, ts_out))
  val ts = parse_decimal(ts_out, ts_len, 4096)
  val () = $A.free<byte>(ts_out)
  val @(yr, mo, dy, secs) = timestamp_to_calver(ts)
  (* Check if on main branch *)
  var br_b1 = $B.create()
  val () = bput_v(br_b1, "git")
  var br_b2 = $B.create()
  val () = bput_v(br_b2, "rev-parse")
  var br_b3 = $B.create()
  val () = bput_v(br_b3, "--abbrev-ref")
  var br_b4 = $B.create()
  val () = bput_v(br_b4, "HEAD")
  val br_argv = $L.list_vt_cons(mk_arg(br_b1),
    $L.list_vt_cons(mk_arg(br_b2), $L.list_vt_cons(mk_arg(br_b3),
    $L.list_vt_cons(mk_arg(br_b4), $L.list_vt_nil()))))
  val br_out = $A.alloc<byte>(4096)
  val br_len = usable_len(run_cmd_capture_outcome(nul_ge | bv_ge, br_argv, br_out))
  val @(trunk, _, tlen) = read_trunk()
  val is_main = on_trunk(br_out, br_len, trunk, tlen)
  val () = $A.free<byte>(trunk)
  val () = $A.free<byte>(br_out)
  val () = $A.cborrow_drop(fz_ge, bv_ge)
  val () = $A.barr_free($A.barr_thaw(fz_ge))
  (* Build version string *)
  var vb_b: $B.builder_v = $B.create()
  val () = put_int_v(vb_b, yr)
  val () = put_char_v(vb_b, 46) (* . *)
  val () = put_int_v(vb_b, mo)
  val () = put_char_v(vb_b, 46)
  val () = put_int_v(vb_b, dy)
  val () = put_char_v(vb_b, 46)
  val () = put_int_v(vb_b, secs)
  val () = (if ~is_main then bput_v(vb_b, "dev1") else bput_v(vb_b, ""))
  val @(va, vl) = $B.into_arr(vb_b)
in @(va, vl, vl, false) end

(* Prints Rust's "invalid version part '<part>' in '<version>'" *)
fn invalid_version_part {l:agz}{n:pos}
  (b: !$A.borrow(byte, l, n), ps: pos_t, pe: pos_t, t: int, n: int n): void = let
  val () = prerr! ("error: invalid version part '")
  val () = prerr_seg(b, ps, pe, n)
  val () = prerr! ("' in '")
  val () = prerr_seg(b, 0, t, n)
in prerr! ("'\n") end

(* The upload version (Rust: resolve_version): [package] version when
   set; otherwise from git, which fails with 1 outside a git repository
   and 2 on a dirty working tree *)
(* Why there is no upload version (Rust: resolve_version) *)
datavtype version_failure =
  | GitNotFound of int   (* git could not be run: its errno *)
  | NotARepository
  | DirtyTree
  | InvalidVersion       (* printed where it was found *)

fn resolve_version (): $R.result(version_arr, version_failure) = let
  var key_c = @[char][7]('v', 'e', 'r', 's', 'i', 'o', 'n')
  val @(fz_k, bv_k) = $A.freeze<byte>($S.from_char_array(key_c, 7))
  val v = package_value(bv_k, 7)
  val () = $A.drop<byte>(fz_k, bv_k)
  val () = $A.free<byte>($A.thaw<byte>(fz_k))
in
  case+ v of
  | ~$R.some(a) => let
      (* Rust: Version::parse, then its rendering: dev1 split off, each
         part a u32 printed without '+' or leading zeros *)
      val @(arr, n, t) = a
      val @(fz_a, bv_a) = $A.freeze<byte>(arr)
      var d_c = @[char][4]('d', 'e', 'v', '1')
      val dev = (if t >= 4 then lit_at(bv_a, t - 4, n, d_c, 4) else false): bool
      val be = (if dev then t - 4 else t): pos_t
      var out: $B.builder_v = $B.create()
      val @(bad_s, bad_e) = parse_version_parts(bv_a, 0, be, n, out)
      val () = put_dev1(out, dev)
      val @(va, vl) = $B.into_arr(out)
      val () = (if bad_s >= 0 then invalid_version_part(bv_a, bad_s, bad_e, t, n) else ())
      val () = $A.drop<byte>(fz_a, bv_a)
      val () = $A.free<byte>($A.thaw<byte>(fz_a))
    in
      if bad_s >= 0 then let
        val () = $A.free<byte>(va)
      in $R.err(InvalidVersion()) end
      else $R.ok(@(va, vl, vl, true))
    end
  | ~$R.none() =>
    let
      val rc = git_dir_rc()
    in
      if rc < 0 then $R.err(GitNotFound(0 - rc))
      else if rc > 0 then $R.err(NotARepository())
      else if git_tree_dirty() then $R.err(DirtyTree())
      else $R.ok(git_version())
    end
end

(* Rust's "git not found: <OS error text> (os error <e>)" *)
fn git_not_found (e: int): void = let
  val buf = $A.alloc<byte>(256)
  val k = $P.os_error_text(e, buf, 256)
  val @(fz_b, bv_b) = $A.freeze<byte>(buf)
  val () = prerr! ("error: git not found: ")
  val () = prerr_seg(bv_b, 0, k, 256)
  val () = $A.drop<byte>(fz_b, bv_b)
  val () = $A.free<byte>($A.thaw<byte>(fz_b))
in prerr! (" (os error ", e, ")\n") end

(* Prints resolve_version's error; an invalid version was printed where
   it was found *)
fn version_error (failure: version_failure): void =
  case+ failure of
  | ~GitNotFound(e) => git_not_found(e)
  | ~NotARepository() => prerr! ("error: not a git repository (required for auto-versioning)\n")
  | ~DirtyTree() => prerr! ("error: working tree is dirty (commit or stash changes before upload)\n")
  | ~InvalidVersion() => ()



(* Read bats.toml for package name and verify kind = "lib" *)
implement do_upload {lr} (repo, rplen) =
  case+ read_manifest() of
      | ~$R.ok(doc) => let
          val sec = $A.alloc<byte>(7)
          val () = make_package(sec)
          val @(fz_s, bv_s) = $A.freeze<byte>(sec)
          (* Get package name *)
          val kn = $A.alloc<byte>(4)
          val () = make_name(kn)
          val @(fz_kn, bv_kn) = $A.freeze<byte>(kn)
          val nbuf = $A.alloc<byte>(256)
          val nr = $T.get(doc, bv_s, 7, bv_kn, 4, nbuf, 256)
          val () = $A.drop<byte>(fz_kn, bv_kn)
          val () = $A.free<byte>($A.thaw<byte>(fz_kn))
          (* Get package kind *)
          val kk = $A.alloc<byte>(4)
          val () = $A.set<byte>(kk, 0, int2byte0(107)) (* k *)
          val () = $A.set<byte>(kk, 1, int2byte0(105)) (* i *)
          val () = $A.set<byte>(kk, 2, int2byte0(110)) (* n *)
          val () = $A.set<byte>(kk, 3, int2byte0(100)) (* d *)
          val @(fz_kk, bv_kk) = $A.freeze<byte>(kk)
          val kbuf = $A.alloc<byte>(32)
          val kr = $T.get(doc, bv_s, 7, bv_kk, 4, kbuf, 32)
          val () = $A.drop<byte>(fz_kk, bv_kk)
          val () = $A.free<byte>($A.thaw<byte>(fz_kk))
          val () = $A.drop<byte>(fz_s, bv_s)
          val () = $A.free<byte>($A.thaw<byte>(fz_s))
          val () = $T.toml_free(doc)
          (* Check kind is "lib" (3 chars, l=108, i=105, b=98) *)
          val is_lib = (case+ kr of
            | ~$R.some(klen) => (if klen = 3 then let
                val @(fz_kb, bv_kb) = $A.freeze<byte>(kbuf)
                val k0 = byte2int0($A.read<byte>(bv_kb, 0))
                val () = $A.drop<byte>(fz_kb, bv_kb)
                val () = $A.free<byte>($A.thaw<byte>(fz_kb))
              in $AR.eq_int_int(k0, 108) end
              else let val () = $A.free<byte>(kbuf) in false end): bool
            | ~$R.none() => let val () = $A.free<byte>(kbuf) in false end): bool
        in
          case+ nr of
          | ~$R.some(nlen) =>
            if is_lib then
              if rplen > 0 then let
                (* Docs first, so the archive carries them (Rust: build::upload) *)
                val @(fz_dn, bv_dn) = $A.freeze<byte>(nbuf)
                val drc = generate_docs(bv_dn, nlen, 256)
                val () = $A.drop<byte>(fz_dn, bv_dn)
                val nbuf = $A.thaw<byte>(fz_dn)
              in
                if drc < 0 then let
                  val () = $A.free<byte>(nbuf)
                  val () = set_build_err()
                in prerr! ("error: upload failed\n") end
                else let
                val vr = resolve_version()
              in
                case+ vr of
                | ~$R.err(failure) => let
                    val () = $A.free<byte>(nbuf)
                    val () = set_build_err()
                  in version_error(failure) end
                | ~$R.ok(ver) => let
                val @(verbuf, vmax, verlen, explicit) = ver
                val @(fz_vb, bv_vb) = $A.freeze<byte>(verbuf)
                (* Build output zip path: repo/pkg/prefix_ver.bats *)
                var zip_path: $B.builder_v = $B.create()
                val () = copy_to_builder_v(repo, 0, rplen, 4096, zip_path)
                val () = bput_v(zip_path, "/")
                val @(fz_nb, bv_nb) = $A.freeze<byte>(nbuf)
                val () = copy_to_builder_v(bv_nb, 0, nlen, 256, zip_path)
                val () = bput_v(zip_path, "/")
                (* Build prefix: replace '/' with '_' in name *)
                var pfx: $B.builder_v = $B.create()
                fun copy_replace_slash {l:agz}{i:nat | i <= 256} .<256 - i>.
                  (bv: !$A.borrow(byte, l, 256), i: int i, len: int,
                   b: !$B.builder_v >> $B.builder_v): void =
                  if i >= len then () else if i >= 256 then ()
                  else let
                    val byte_val = byte2int0($A.read<byte>(bv, i))
                    val () = put_char_v(b, (if $AR.eq_int_int(byte_val, 47) then 95 else byte_val): int)
                  in copy_replace_slash(bv, i + 1, len, b) end
                val () = copy_replace_slash(bv_nb, 0, nlen, pfx)
                val @(pfx_arr, pfx_len) = $B.into_arr(pfx)
                val @(fz_px, bv_px) = $A.freeze<byte>(pfx_arr)
                val () = copy_to_builder_v(bv_px, 0, pfx_len, pfx_len, zip_path)
                val () = bput_v(zip_path, "_")
                val () = copy_to_builder_v(bv_vb, 0, verlen, vmax, zip_path)
                val () = bput_v(zip_path, ".bats")
                val () = put_char_v(zip_path, 0)
                val @(zpa, zpa_len) = $B.into_arr(zip_path)
                val @(fz_zp, bv_zp) = $A.freeze<byte>(zpa)
                (* mkdir + zip *)
                var mkd: $B.builder_v = $B.create()
                val () = copy_to_builder_v(repo, 0, rplen, 4096, mkd)
                val () = bput_v(mkd, "/")
                val () = copy_to_builder_v(bv_nb, 0, nlen, 256, mkd)
                val _ = run_mkdir(mkd)
                val (nul_ze | zip_exec) = $P.path_of_string_proved("zip")
                val @(fz_ze, bv_ze) = $A.barr_freeze(zip_exec)
                var za1 = $B.create()
                val () = bput_v(za1, "zip")
                var za2 = $B.create()
                val () = bput_v(za2, "-r")
                var za3 = $B.create()
                val () = copy_to_builder_v(bv_zp, 0, zpa_len - 1, zpa_len, za3)
                var za5 = $B.create()
                val () = bput_v(za5, "src/")
                (* Rust: "uploaded <name> v<version> to <repository>" *)
                var um: $B.builder_v = $B.create()
                val () = bput_v(um, "uploaded ")
                val () = copy_to_builder_v(bv_nb, 0, nlen, 256, um)
                val () = bput_v(um, " v")
                val () = copy_to_builder_v(bv_vb, 0, verlen, vmax, um)
                val () = bput_v(um, " to ")
                val () = copy_to_builder_v(repo, 0, rplen, 4096, um)
                val @(uma, umlen) = $B.into_arr(um)
                val @(fz_um, bv_um) = $A.freeze<byte>(uma)
                val () = $A.drop<byte>(fz_nb, bv_nb)
                val () = $A.free<byte>($A.thaw<byte>(fz_nb))
                val () = $A.drop<byte>(fz_px, bv_px)
                val () = $A.free<byte>($A.thaw<byte>(fz_px))
                val @(dp, dp_len) = str_into_arr("docs")
                val @(fz_dp, bv_dp) = $A.freeze<byte>(dp)
                val has_docs = file_exists_m(bv_dp, dp_len)
                val () = $A.drop<byte>(fz_dp, bv_dp)
                val () = $A.free<byte>($A.thaw<byte>(fz_dp))
                val zip_docs = (if has_docs then let
                    var za6 = $B.create()
                    val () = bput_v(za6, "docs/")
                  in $L.list_vt_cons(mk_arg(za6), $L.list_vt_nil()) end
                  else $L.list_vt_nil()): $L.listv($P.arg_entry)
                val src_docs = $L.list_vt_cons(mk_arg(za5), zip_docs)
                (* An explicit version packages bats.toml as it is; one from
                   git goes into a copy with the version injected, added
                   first under the name bats.toml (Rust: build::upload) *)
                val toml_rc = (if explicit then 0 else let
                    val wrc = write_with_version(bv_vb, verlen, vmax)
                  in
                    if wrc <> 0 then wrc else let
                      var zj1 = $B.create()
                      val () = bput_v(zj1, "zip")
                      var zj2 = $B.create()
                      val () = bput_v(zj2, "-j")
                      var zj3 = $B.create()
                      val () = copy_to_builder_v(bv_zp, 0, zpa_len - 1, zpa_len, zj3)
                      var zj4 = $B.create()
                      val () = bput_v(zj4, "build/upload/bats.toml")
                    in run_cmd(nul_ze | bv_ze, $L.list_vt_cons(mk_arg(zj1),
                         $L.list_vt_cons(mk_arg(zj2), $L.list_vt_cons(mk_arg(zj3),
                         $L.list_vt_cons(mk_arg(zj4), $L.list_vt_nil()))))) end
                  end): int
                val zip_files = (if explicit then let
                    var za4 = $B.create()
                    val () = bput_v(za4, "bats.toml")
                  in $L.list_vt_cons(mk_arg(za4), src_docs) end
                  else src_docs): $L.listv($P.arg_entry)
                val zip_argv = $L.list_vt_cons(mk_arg(za1),
                  $L.list_vt_cons(mk_arg(za2), $L.list_vt_cons(mk_arg(za3),
                  zip_files)))
                val rc = (if toml_rc <> 0 then let
                    val () = free_args(zip_argv)
                  in toml_rc end
                  else run_cmd(nul_ze | bv_ze, zip_argv)): int
                val () = $A.cborrow_drop(fz_ze, bv_ze)
                val () = $A.barr_free($A.barr_thaw(fz_ze))
              in
                if rc <> 0 then let
                  val () = $A.drop<byte>(fz_zp, bv_zp)
                  val () = $A.free<byte>($A.thaw<byte>(fz_zp))
                  val () = $A.drop<byte>(fz_vb, bv_vb)
                  val () = $A.free<byte>($A.thaw<byte>(fz_vb))
                  val () = $A.drop<byte>(fz_um, bv_um)
                  val () = $A.free<byte>($A.thaw<byte>(fz_um))
                  val () = set_build_err()
                in prerr! ("error: upload failed\n") end
                else let
                  (* The sidecar zip_path + ".sha256" *)
                  val () = write_sidecar(bv_zp, zpa_len, zpa_len - 1)
                  val () = $A.drop<byte>(fz_zp, bv_zp)
                  val () = $A.free<byte>($A.thaw<byte>(fz_zp))
                  val () = $A.drop<byte>(fz_vb, bv_vb)
                  val () = $A.free<byte>($A.thaw<byte>(fz_vb))
                  val () = (if is_quiet() then () else let
                      val () = prerr_seg(bv_um, 0, umlen, umlen)
                    in prerr_newline() end)
                  val () = $A.drop<byte>(fz_um, bv_um)
                  val () = $A.free<byte>($A.thaw<byte>(fz_um))
                in () end
              end
              end
              end
              else let
                val () = $A.free<byte>(nbuf)
                val () = set_build_err()
              in prerr! ("error: 'bats upload' requires --repository <dir>\n") end
            else let
              val () = $A.free<byte>(nbuf)
              val () = set_build_err()
            in prerr! ("error: 'bats upload' is only for library packages (kind = \"lib\")\n") end
          | ~$R.none() => let
              val () = $A.free<byte>(nbuf)
              val () = set_build_err()
            in prerr! ("error: package.name not found in bats.toml\n") end
        end
      | ~$R.err(failure) => let
          val () = set_build_err()
        in
          (* each failure of read_toml is its own message (manifest, toml-parse-whole) *)
          case+ failure of
          | ~Toml_unreadable(_) => prerr! ("error: cannot read './bats.toml'\n")
          | ~Toml_too_many_bytes() => prerr! ("error: './bats.toml' is over 65536 bytes\n")
          | ~Toml_too_many_entries() => prerr! ("error: './bats.toml' has more than 256 entries (a [section] header is an entry)\n")
        end

(* ============================================================
   completions: generate shell completion scripts
   ============================================================ *)

(* The shells bats completions writes a script for *)




implement do_completions(target) =
  case+ target of
  | Bash() =>
    print_string "# bash completions\ncomplete -W 'build check clean lock run test tree add remove upload init ats2 clone-repository record-commit check-pins lint merge-proof pins-check check-push completions with-env fixtures fixture-shards' bats\n"
  | Zsh() =>
    print_string "#compdef bats\n_bats_cmds=(build check clean lock run test tree add remove upload init ats2 clone-repository record-commit check-pins lint merge-proof pins-check check-push completions with-env fixtures fixture-shards)\ncompadd $_bats_cmds\n"
  | Fish() =>
    print_string "# fish completions\nfor c in build check clean lock run test tree add remove upload init ats2 clone-repository record-commit check-pins lint merge-proof pins-check check-push completions with-env fixtures fixture-shards; complete -c bats -n __fish_use_subcommand -a $c; end\n"

(* Check if a file exists by trying to open it *)



implement file_exists(path) = let
  val @(pa, pa_len) = str_into_arr(path)
  val @(fz, bv) = $A.freeze<byte>(pa)
  val fex_or = file_open_m(bv, pa_len, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in case+ fex_or of
  | ~$R.ok(fd) => let
      val cr = $F.file_close(fd)
      val () = $R.discard<int><$F.io_error>(cr)
    in true end
  | ~$R.err(_) => false
end

(* ============================================================
   write_claude_rules: create the bats rules file of the project
   ============================================================ *)



implement write_claude_rules() = let
  var cmd = $B.create()
  val () = $B.bput(cmd, ".claude/rules")
  val _ = run_mkdir(cmd)
  var rb = $B.create()
  val () = $B.bput(rb, "# Writing Bats\n\n")
  val () = $B.bput(rb, "Bats is a language that compiles to ATS2.\n\n")
  val () = $B.bput(rb, "## Build commands\n\n")
  val () = $B.bput(rb, "```bash\n")
  val () = $B.bput(rb, "bats build    # Build binary project\n")
  val () = $B.bput(rb, "bats check    # Type-check without linking\n")
  val () = $B.bput(rb, "bats clean    # Remove generated artifacts\n")
  val () = $B.bput(rb, "```\n\n")
  val () = $B.bput(rb, "## Project layout\n\n")
  val () = $B.bput(rb, "- `bats.toml` -- package config\n")
  val () = $B.bput(rb, "- `src/lib.bats` -- library entry point (kind = \"lib\")\n")
  val () = $B.bput(rb, "- `src/bin/<name>.bats` -- binary entry points (kind = \"bin\")\n\n")
  val () = $B.bput(rb, "## Bats-specific syntax\n\n")
  val () = $B.bput(rb, "### `#pub` -- public declarations\n\n")
  val () = $B.bput(rb, "```bats\n")
  val () = $B.bput(rb, "#pub fun greet (name: string): void\n")
  val () = $B.bput(rb, "implement greet (name) = println! (\"hello \", name)\n")
  val () = $B.bput(rb, "```\n\n")
  val () = $B.bput(rb, "### `#use` -- package imports\n\n")
  val () = $B.bput(rb, "```bats\n")
  val () = $B.bput(rb, "#use mylib as M\n")
  val () = $B.bput(rb, "val x = $M.greeting ()\n")
  val () = $B.bput(rb, "```\n\n")
  val () = $B.bput(rb, "## ATS2 essentials\n\n")
  val () = $B.bput(rb, "- `println!` has a bang\n")
  val () = $B.bput(rb, "- `fun` declares functions, `val` binds values\n")
  val () = $B.bput(rb, "- Pattern matching: `case+ x of | 0 => ... | n => ...`\n")
  val () = $B.bput(rb, "- Types: `int`, `string`, `bool`, `void`\n")
  val () = $B.bput(rb, "- No semicolons at end of expressions\n")
  val @(rp, rp_len) = str_into_arr(".claude/rules/bats.md")
  val @(fz_rp, bv_rp) = $A.freeze<byte>(rp)
  val () = (case+ write_settled(bv_rp, rp_len, write_file_from_builder_m(bv_rp, rp_len, rb)) of
    | ~Settled() => ()
    (* nothing follows the rules file *)
    | ~Failed() => ())
  val () = $A.drop<byte>(fz_rp, bv_rp)
  val () = $A.free<byte>($A.thaw<byte>(fz_rp))
in end

(* ============================================================
   init: create a new bats project
   ============================================================ *)

(* a[0, alen) = w[0, n) *)
fun arg_is {l:agz}{n:pos}{i:nat | i <= n} .<n - i>.
  (a: !$A.borrow(byte, l, 4096), alen: int, w: &(@[char][n]), n: int n, i: int i): bool =
  if alen <> n then false
  else if i >= n then true
  else if peek(a, i, 4096) <> char2int0(w.[i]) then false
  else arg_is(a, alen, w, n, i + 1)

(* The project kind named by bats init's argument, as the Rust bats
   accepted it: binary or bin, library or lib; none otherwise. *)
fn init_kind {l:agz} (a: !$A.borrow(byte, l, 4096), alen: int): $R.option(package_kind) = let
  var w1 = @[char][6]('b', 'i', 'n', 'a', 'r', 'y')
  var w2 = @[char][3]('b', 'i', 'n')
  var w3 = @[char][7]('l', 'i', 'b', 'r', 'a', 'r', 'y')
  var w4 = @[char][3]('l', 'i', 'b')
in
  if arg_is(a, alen, w1, 6, 0) then $R.some(Binary())
  else if arg_is(a, alen, w2, 3, 0) then $R.some(Binary())
  else if arg_is(a, alen, w3, 7, 0) then $R.some(Library())
  else if arg_is(a, alen, w4, 3, 0) then $R.some(Library())
  else $R.none()
end

(* Whether the NUL-terminated path in p exists. *)
fn path_exists {l:agz}{n:pos}{m:nat | m <= n; m <= 524288} (p: !$A.borrow(byte, l, n), m: int m): bool =
  case+ file_open_m(p, m, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.ok(fd) => let val () = $R.discard<int><$F.io_error>($F.file_close(fd)) in true end
  | ~$R.err(_) => false

(* The project name, as the Rust bats chose it: the current directory's
   last component, or "myproject". Appended to b. *)
fn add_project_name (b: !$B.builder_v >> $B.builder_v): void = let
  val cwd = $A.alloc<byte>(4096)
  val k = (case+ $E.cwd_read(cwd, 4096) of | ~$R.some(k) => k | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val @(fz_c, bv_c) = $A.freeze<byte>(cwd)
  val start = find_basename_start(bv_c, 0, 4096, ~1)
  val () = (if start < k then copy_to_builder_v(bv_c, start, k, 4096, b)
    else bput_v(b, "myproject"))
  val () = $A.drop<byte>(fz_c, bv_c)
in $A.free<byte>($A.thaw<byte>(fz_c)) end

(* The NUL-terminated path "src/bin/<name>.bats" or "src/lib.bats". *)
fn init_source_path {ln:agz}{nn:pos}{nm:nat | nm <= nn}
  (kind: package_kind, name: !$A.borrow(byte, ln, nn), nlen: int nm): $B.builder_v = let
  var p: $B.builder_v = $B.create()
  val () = (case+ kind of
    | Binary() => let
        val () = bput_v(p, "src/bin/")
        val () = copy_to_builder_v(name, 0, nlen, nlen, p)
      in bput_v(p, ".bats") end
    | Library() => bput_v(p, "src/lib.bats")): void
  val () = put_char_v(p, 0)
in p end

(* Writes b to the NUL-terminated path in p; whether it was written whole. *)
fn write_to {lp:agz}{n:pos}{m:nat | m <= n; m <= 524288} (p: !$A.borrow(byte, lp, n), m: int m, b: $B.builder_v): bool =
  case+ write_settled(p, m, write_file_from_builder_m(p, m, b)) of
  | ~Settled() => true
  | ~Failed() => false

(* bats init <kind>: as the Rust bats's cmd_init. arg: the kind argument
   in arg[0, alen). *)


implement do_init {la} (arg, alen, claude) =
  case+ init_kind(arg, alen) of
  | ~$R.none() => let
    val () = prerr! ("error: unknown project kind '")
    val () = prerr_seg(arg, 0, alen, 4096)
    val () = prerr! ("', use 'binary' or 'library'")
    val () = prerr_newline()
  in set_build_err() end
  | ~$R.some(kind) => let
    var nb: $B.builder_v = $B.create()
    val () = add_project_name(nb)
    val @(na, nlen) = $B.into_arr(nb)
    val @(fz_n, bv_n) = $A.freeze<byte>(na)
    val sp = init_source_path(kind, bv_n, nlen)
    val @(spa, splen) = $B.into_arr(sp)
    val @(fz_sp, bv_sp) = $A.freeze<byte>(spa)
    val @(tp, tp_len) = str_into_arr("bats.toml")
    val @(fz_tp, bv_tp) = $A.freeze<byte>(tp)
    val @(gp, gp_len) = str_into_arr(".gitignore")
    val @(fz_gp, bv_gp) = $A.freeze<byte>(gp)
    val c_toml = path_exists(bv_tp, tp_len)
    val c_src = path_exists(bv_sp, splen)
    val c_gi = path_exists(bv_gp, gp_len)
    val () = (if c_toml || c_src || c_gi then let
        val () = prerr! ("error: refusing to overwrite existing files:")
        val () = prerr_newline()
        val () = (if c_toml then let val () = prerr! ("  bats.toml") in prerr_newline() end else ())
        val () = (if c_src then let
            val () = prerr! ("  ")
            val () = prerr_seg(bv_sp, 0, splen - 1, splen)
          in prerr_newline() end else ())
        val () = (if c_gi then let val () = prerr! ("  .gitignore") in prerr_newline() end else ())
      in set_build_err() end
      else let
        var toml: $B.builder_v = $B.create()
        val () = bput_v(toml, "[package]\nname = \"")
        val () = copy_to_builder_v(bv_n, 0, nlen, nlen, toml)
        val () = (case+ kind of
          | Binary() => bput_v(toml, "\"\nkind = \"bin\"\n")
          | Library() => bput_v(toml, "\"\nkind = \"lib\"\n")): void
        val r1 = write_to(bv_tp, tp_len, toml)
        var dir: $B.builder_v = $B.create()
        val () = (case+ kind of Binary() => bput_v(dir, "src/bin") | Library() => bput_v(dir, "src")): void
        val _ = run_mkdir(dir)
        var src: $B.builder_v = $B.create()
        (* split so the emitter does not take the text for this file's main0 *)
        val () = (case+ kind of
          | Binary() => let
              val () = bput_v(src, "implement ")
            in bput_v(src, "main0 () = println! (\"hello, world!\")\n") end
          | Library() => bput_v(src, "#pub fun hello(): void\n\nimplement hello () = println! (\"hello from library\")\n")): void
        val r2 = write_to(bv_sp, splen, src)
        var gi: $B.builder_v = $B.create()
        val () = bput_v(gi, "build/\ndist/\ndocs/\nbats_modules/\n")
        val r3 = write_to(bv_gp, gp_len, gi)
      in
        if ~r1 then let
          val () = prerr! ("error: cannot write bats.toml")
          val () = prerr_newline()
        in set_build_err() end
        else if ~r2 then let
          val () = prerr! ("error: cannot write ")
          val () = prerr_seg(bv_sp, 0, splen - 1, splen)
          val () = prerr_newline()
        in set_build_err() end
        else if ~r3 then let
          val () = prerr! ("error: cannot write .gitignore")
          val () = prerr_newline()
        in set_build_err() end
        else let
          val () = (if claude then write_claude_rules() else ())
        in
          if is_quiet() then ()
          else let
            val () = prerr! ("created ")
            val () = prerr_seg(arg, 0, alen, 4096)
            val () = prerr! (" project '")
            val () = prerr_seg(bv_n, 0, nlen, nlen)
            val () = prerr! ("'")
          in prerr_newline() end
        end
      end)
    val () = $A.drop<byte>(fz_gp, bv_gp)
    val () = $A.free<byte>($A.thaw<byte>(fz_gp))
    val () = $A.drop<byte>(fz_tp, bv_tp)
    val () = $A.free<byte>($A.thaw<byte>(fz_tp))
    val () = $A.drop<byte>(fz_sp, bv_sp)
    val () = $A.free<byte>($A.thaw<byte>(fz_sp))
    val () = $A.drop<byte>(fz_n, bv_n)
  in $A.free<byte>($A.thaw<byte>(fz_n)) end

(* ============================================================
   tree: display dependency tree from bats.lock
   ============================================================ *)



implement do_tree() = let
  val @(la, la_len) = str_into_arr("bats.lock")
  val @(fz_la, bv_la) = $A.freeze<byte>(la)
  val lock_whole = read_whole_m(bv_la, la_len)
  val () = $A.drop<byte>(fz_la, bv_la)
  val () = $A.free<byte>($A.thaw<byte>(fz_la))
in
  case+ lock_whole of
  | ~whole_ok(ar, lock_buf, lock_cap, lock_len) => let
      val @(fz_lb, bv_lb) = $A.freeze<byte>(lock_buf)
      (* Use C helper to print Unicode tree *)
      val () = (if lock_len > 0 then print_borrow(bv_lb, 0, lock_len, lock_len) else ())
      val () = $A.drop<byte>(fz_lb, bv_lb)
      val () = whole_free(ar, $A.thaw<byte>(fz_lb))
    in
      if lock_len > 0 then ()
      else println! ("no dependencies")
    end
  | ~whole_err(_) => println! ("error: no bats.lock found (run lock first)")
end

(* ============================================================
   add: add a dependency to bats.toml
   ============================================================ *)





implement do_add(bv, pkg_start, pkg_len, max) = let
  (* the line is appended and the file never rewritten (manifest) *)
  val @(tp, tp_len) = str_into_arr("bats.toml")
  val @(fz_tp, bv_tp) = $A.freeze<byte>(tp)
  var dependency_line: $B.builder_v = $B.create()
  val () = bput_v(dependency_line, "\"")
  val () = copy_to_builder_v(bv, pkg_start, pkg_start + pkg_len, max, dependency_line)
  val () = bput_v(dependency_line, "\" = \"\"\n")
  val () = (case+ write_settled(bv_tp, tp_len, append_file_from_builder_m(bv_tp, tp_len, dependency_line)) of
    | ~Settled() => let
        val () = print! ("added '")
        val () = print_borrow(bv, pkg_start, pkg_start + pkg_len, max)
      in println! ("' to [dependencies]") end
    (* write_settled said which file and why *)
    | ~Failed() => ())
  val () = $A.drop<byte>(fz_tp, bv_tp)
in
  $A.free<byte>($A.thaw<byte>(fz_tp))
end

(* ============================================================
   remove: remove a dependency from bats.toml
   ============================================================ *)





(* Whether b[s, e) starts with the quoted package name "<pkg>" (manifest) *)
fun line_names_package {lt:agz}{nt:pos}{lp:agz}{np:pos}{s,e:nat | s <= e; e <= nt}{ps:int}{k:nat | k <= np + 2} .<np + 2 - k>.
  (text: !$A.borrow(byte, lt, nt), s: int s, e: int e,
   pkg: !$A.borrow(byte, lp, np), pkg_start: int ps, np: int np,
   k: int k, total: int): bool =
  if k >= total then true
  else if k >= np + 2 then false
  else if s + k >= e then false
  else let
    val index = pkg_start + k - 1
    val want = (if k = 0 then 34
      else if k = total - 1 then 34
      else if index < 0 then 0 - 1
      else if index >= np then 0 - 1
      else byte2int0($A.read<byte>(pkg, index))): int
  in
    if byte2int0($A.read<byte>(text, s + k)) = want
    then line_names_package(text, s, e, pkg, pkg_start, np, k + 1, total)
    else false
  end

(* One kept line, and its newline when more follow (manifest) *)
fn copy_line_kept {lt:agz}{nt:pos}{s,e,len:nat | s <= e; e <= len; len <= nt}
  (named: bool, text: !$A.borrow(byte, lt, nt), text_size: int nt, s: int s, e: int e, len: int len,
   out: !$B.builder_v >> $B.builder_v): void =
  if named then ()
  else let
    val () = copy_to_builder_v(text, s, e, text_size, out)
  in
    if e < len then put_char_v(out, 10) else ()
  end

(* Copies the lines of b[i, len) not naming the package into out, counting those left out (manifest) *)
fun copy_without_package {lt:agz}{nt:pos}{lp:agz}{np:pos}{ps:int}{i,len,r:nat | i <= len; len <= nt} .<len - i>.
  (text: !$A.borrow(byte, lt, nt), text_size: int nt, i: int i, len: int len,
   pkg: !$A.borrow(byte, lp, np), pkg_start: int ps, pkg_len: int, np: int np,
   out: !$B.builder_v >> $B.builder_v, removed: int r): [q:nat] int q =
  if i >= len then removed
  else let
    val e = line_end(text, i, len)
    val named = line_names_package(text, i, e, pkg, pkg_start, np, 0, pkg_len + 2)
    val () = copy_line_kept(named, text, text_size, i, e, len, out)
    val removed2 = (if named then removed + 1 else removed): [q:nat] int q
    val next = (if e >= len then len else e + 1): [n:nat | i < n; n <= len] int n
  in
    copy_without_package(text, text_size, next, len, pkg, pkg_start, pkg_len, np, out, removed2)
  end

implement do_remove(bv, pkg_start, pkg_len, max) = let
  val @(tp, tp_len) = str_into_arr("bats.toml")
  val @(fz_tp, bv_tp) = $A.freeze<byte>(tp)
  val whole = read_whole_m(bv_tp, tp_len)
in
  case+ whole of
  | ~whole_ok(ar, piece, size, length) => let
      (* the manifest is read whole and written whole, with no tool between (manifest) *)
      val @(fz_text, bv_text) = $A.freeze<byte>(piece)
      var out: $B.builder_v = $B.create()
      val removed = copy_without_package(bv_text, size, 0, length, bv, pkg_start, pkg_len, max, out, 0)
      val () = $A.drop<byte>(fz_text, bv_text)
      val () = whole_free(ar, $A.thaw<byte>(fz_text))
      val built = out
    in
      if removed > 0 then let
        val () = (case+ write_settled(bv_tp, tp_len, write_file_from_builder_m(bv_tp, tp_len, built)) of
          | ~Settled() => let
              val () = print! ("removed '")
              val () = print_borrow(bv, pkg_start, pkg_start + pkg_len, max)
            in println! ("' from [dependencies]") end
          (* write_settled said which file and why *)
          | ~Failed() => ())
        val () = $A.drop<byte>(fz_tp, bv_tp)
      in
        $A.free<byte>($A.thaw<byte>(fz_tp))
      end
      else let
        val () = $A.drop<byte>(fz_tp, bv_tp)
        val () = $A.free<byte>($A.thaw<byte>(fz_tp))
        val () = $B.builder_free(built)
        val () = print! ("error: package '")
        val () = print_borrow(bv, pkg_start, pkg_start + pkg_len, max)
      in println! ("' not found in [dependencies]") end
    end
  | ~whole_err(_) => let
      val () = $A.drop<byte>(fz_tp, bv_tp)
      val () = $A.free<byte>($A.thaw<byte>(fz_tp))
    in println! ("error: cannot open bats.toml") end
end

(* ============================================================
   Process spawning
   ============================================================ *)



implement run_process_demo() = let
  val (nul_exec | exec) = $P.path_of_string_proved("echo")
  val @(fz_exec, bv_exec) = $A.barr_freeze(exec)
  var ba1 = $B.create()
  val () = bput_v(ba1, "echo")
  var ba2 = $B.create()
  val () = bput_v(ba2, "check passed")
  val argv = $L.list_vt_cons(mk_arg(ba1),
    $L.list_vt_cons(mk_arg(ba2), $L.list_vt_nil()))
  val spawn_r = spawn_child(nul_exec | bv_exec, argv,
    $P.dev_null(), $P.pipe_new(), $P.dev_null())
  val () = $A.cborrow_drop(fz_exec, bv_exec)
  val () = $A.barr_free($A.barr_thaw(fz_exec))
in
  case+ spawn_r of
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
      val () = $P.pipe_end_close(sin_p)
      val () = $P.pipe_end_close(serr_p)
      val+ ~$P.pipe_fd(stdout_fd) = sout_p
      val out_buf = $A.alloc<byte>(256)
      val read_r = $F.file_read(stdout_fd, out_buf, 256)
      val out_len = (case+ read_r of
        | ~$R.ok(n) => n
        | ~$R.err(_) => 0): int
      val fcr = $F.file_close(stdout_fd)
      val () = $R.discard<int><$F.io_error>(fcr)
      val exit_code = wait_exit_status(child)
      val () = print! ("  process: ")
      val () = print_arr(out_buf, 0, out_len, 256)
      val () = println! ("  exit code: ", exit_code)
      val () = $A.free<byte>(out_buf)
    in end
  | ~$R.err(e) =>
      println! ("  spawn failed: ", e)
end


(* ============================================================
   run: build then execute the binary
   ============================================================ *)

(* The NUL-terminated strings in bv[start, total) as argv entries,
   empty ones included, reversed onto acc. *)
fun extra_arg_list {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (bv: !$A.borrow(byte, l, 4096), start: int p, total: int,
   acc: $L.listv($P.arg_entry)): $L.listv($P.arg_entry) =
  if start >= total then acc
  else let
    val np = $S.find_null_bv_at(bv, start, 4096)
    val e = (if np < total then np else total): int
    var wb = $B.create()
    val () = copy_to_builder_v(bv, start, e, 4096, wb)
    val acc2 = $L.list_vt_cons(mk_arg(wb), acc)
  in if np >= 4096 then acc2 else extra_arg_list(bv, np + 1, total, acc2) end

(* Whether dist/<mode>/NAME exists, for NAME = ent[0, len). *)
fn is_built {le:agz} (ent: !$A.borrow(byte, le, 1024), len: int, release: profile): bool = let
  var pb: $B.builder_v = $B.create()
  val () = (if is_release(release) then bput_v(pb, "dist/release/") else bput_v(pb, "dist/debug/"))
  val () = copy_to_builder_v(ent, 0, len, 1024, pb)
  val () = put_char_v(pb, 0)
  val @(pa, pal) = $B.into_arr(pb)
  val @(fz_p, bv_p) = $A.freeze<byte>(pa)
  val built = (case+ file_open_m(bv_p, pal, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.ok(fd) => let val () = $R.discard<int><$F.io_error>($F.file_close(fd)) in true end
    | ~$R.err(_) => false): bool
  val () = $A.drop<byte>(fz_p, bv_p)
  val () = $A.free<byte>($A.thaw<byte>(fz_p))
in built end

fn add_name {le:agz}
  (names: !$B.builder_v >> $B.builder_v, ent: !$A.borrow(byte, le, 1024), len: int): void = let
  val () = copy_to_builder_v(ent, 0, len, 1024, names)
in put_char_v(names, 0) end

(* Appends to names, each NUL-terminated and in name order, every NAME
   of src/bin/NAME.bats (entries i.. of es) for which the build produced
   dist/<mode>/NAME; returns count plus how many. *)
fun collect_built_from {n,i:nat | i <= n} .<n - i>.
  (es: !$F.entries(n), i: int i, n: int n,
   names: !$B.builder_v >> $B.builder_v, release: profile, count: int): int =
  if i >= n then count
  else let
    val ent = $A.alloc<byte>(1024)
    val el = $F.entries_name(es, i, ent, 1024)
  in
    if ~has_bats_ext(ent, el, 1024) then let
      val () = $A.free<byte>(ent)
    in collect_built_from(es, i + 1, n, names, release, count) end
    else let
      val @(fz_e, bv_e) = $A.freeze<byte>(ent)
      val built = is_built(bv_e, el - 5, release)
      val () = (if built then add_name(names, bv_e, el - 5) else ())
      val () = $A.drop<byte>(fz_e, bv_e)
      val () = $A.free<byte>($A.thaw<byte>(fz_e))
      val inc = (if built then 1 else 0): int
    in collect_built_from(es, i + 1, n, names, release, count + inc) end
  end

fn collect_built (names: !$B.builder_v >> $B.builder_v, release: profile): int = let
  val @(sb, sb_len) = str_into_arr("src/bin")
  val @(fz_sb, bv_sb) = $A.freeze<byte>(sb)
  val count = (case+ dir_read_m(bv_sb, sb_len) of
    | ~$R.ok(es) => let
        val c = collect_built_from(es, 0, $F.entries_count(es), names, release, 0)
        val () = $F.entries_free(es)
      in c end
    | ~$R.err(_) => 0): int
  val () = $A.drop<byte>(fz_sb, bv_sb)
  val () = $A.free<byte>($A.thaw<byte>(fz_sb))
in count end

(* Which binary bats run runs: the one --bin names, the only one built,
   or none (an error was printed) *)
datatype binary_choice = NamedBinary | OnlyBinary | NoBinary

(* Appends the chosen binary's name: bin[0, blen) for the one --bin
   names, the first entry of n for the only one, nothing for none. *)
fn add_choice {lb,ln:agz}{nn:pos}{nl:nat | nl <= nn}
  (cmd: !$B.builder_v >> $B.builder_v, choice: binary_choice,
   bin: !$A.borrow(byte, lb, 256), blen: int, n: !$A.borrow(byte, ln, nn), nlen: int nl): void =
  case+ choice of
  | NamedBinary() => copy_to_builder_v(bin, 0, blen, 256, cmd)
  | OnlyBinary() => copy_to_builder_v(n, 0, find_null_bv_from(n, 0, nlen), nlen, cmd)
  | NoBinary() => ()

(* Whether the entry at n[s, NUL) equals b[0, blen); the list n holds nl bytes. *)
fun entry_eq {ln,lb:agz}{nn:pos}{nl:nat | nl <= nn}{s,i:nat | s + i <= nl; i <= 256} .<256 - i>.
  (n: !$A.borrow(byte, ln, nn), nl: int nl, s: int s,
   b: !$A.borrow(byte, lb, 256), blen: int, i: int i): bool =
  if s + i >= nl then false
  else if i >= blen then byte2int0($A.read<byte>(n, s + i)) = 0
  else if i >= 256 then false
  else if byte2int0($A.read<byte>(n, s + i)) <> byte2int0($A.read<byte>(b, i)) then false
  else entry_eq(n, nl, s, b, blen, i + 1)

(* Whether some entry of the NUL-terminated list n[s, nlen) is b[0, blen). *)
fun list_has {ln,lb:agz}{nn:pos}{nl:nat | nl <= nn}{s:nat | s <= nl} .<nl - s>.
  (n: !$A.borrow(byte, ln, nn), nlen: int nl, s: int s,
   b: !$A.borrow(byte, lb, 256), blen: int): bool =
  if s >= nlen then false
  else if entry_eq(n, nlen, s, b, blen, 0) then true
  else let
    val e = nul_in(n, s, nlen)
  in if e >= nlen then false else list_has(n, nlen, e + 1, b, blen) end


(* The NUL-terminated entries of n[s, nlen) to stderr, ", "-separated. *)
fun prerr_names {ln:agz}{nn:pos}{nl:nat | nl <= nn}{s:nat | s <= nl} .<nl - s>.
  (n: !$A.borrow(byte, ln, nn), nlen: int nl, s: int s, first: bool): void =
  if s >= nlen then ()
  else let
    val e = nul_in(n, s, nlen)
    val () = (if first then () else prerr! (", "))
    val () = prerr_seg(n, s, e, nlen)
  in if e >= nlen then () else prerr_names(n, nlen, e + 1, false) end

(* bin: the --bin name in bin[0, blen); blen is 0 when it was not
   given. extra: the arguments
   after "--", NUL-terminated, in extra[0, elen). *)




(* The project's lock lk is released once the build is done, so the
   program run holds nothing: a server run with bats run does not stop
   the project from being built meanwhile *)
implement do_run {lb,le} (release, bin, blen, extra, elen, lk) = let
  val () = do_build_plain(release, Native(), ThroughLink())
  val () = project_lock_release(lk)
  (* The binaries the build produced, NUL-terminated, in name order *)
  var names: $B.builder_v = $B.create()
  val count = collect_built(names, release)
  val @(na, nlen) = $B.into_arr(names)
  val @(fz_n, bv_n) = $A.freeze<byte>(na)
  (* As the Rust bats: --bin names one of them; without it there must be
     exactly one. *)
  val choice = (if blen > 0 then
      if list_has(bv_n, nlen, 0, bin, blen) then NamedBinary()
      else let
        val () = prerr! ("error: binary '")
        val () = prerr_seg(bin, 0, blen, 256)
        val () = prerr! ("' not found. Available: ")
        val () = prerr_names(bv_n, nlen, 0, true)
        val () = prerr_newline()
      in NoBinary() end
    else if count = 1 then OnlyBinary()
    else let
      val () = prerr! ("error: multiple binaries available, specify one with --bin <name>: ")
      val () = prerr_names(bv_n, nlen, 0, true)
      val () = prerr_newline()
    in NoBinary() end): binary_choice
  var cmd: $B.builder_v = $B.create()
  val () = (if is_release(release) then bput_v(cmd, "./dist/release/")
    else bput_v(cmd, "./dist/debug/"))
  val () = add_choice(cmd, choice, bin, blen, bv_n, nlen)
  val chosen = (case+ choice of NoBinary() => false | _ => true): bool
  val () = $A.drop<byte>(fz_n, bv_n)
  val () = $A.free<byte>($A.thaw<byte>(fz_n))
  val (nul_ea | exec_a, exec_len) = $P.path_of_builder_proved(cmd)
  val @(fz_ea, bv_ea) = $A.barr_freeze(exec_a)
in
  if ~chosen then let
    val () = $A.cborrow_drop(fz_ea, bv_ea)
    val () = $A.barr_free($A.barr_thaw(fz_ea))
  in set_exit_code(1) end
  else let
    val view_ea = $A.cborrow_view(fz_ea, bv_ea)
    var run_b1 = $B.create()
    val () = copy_to_builder_v(view_ea, 0, exec_len, exec_len, run_b1)
    val extras = rev_arg_list(extra_arg_list(extra, 0, elen, $L.list_vt_nil()), $L.list_vt_nil())
    val run_argv = $L.list_vt_cons(mk_arg(run_b1), extras)
    val () = (case+ run_program(nul_ea | bv_ea, run_argv) of
    | ~NotStarted() => let
      val () = prerr! ("error: cannot run '")
      val () = prerr_seg(view_ea, 0, exec_len, exec_len)
      val () = prerr! ("'")
      val () = prerr_newline()
    in set_exit_code(1) end
    | ~Exited(status) => set_exit_code(status)): void
    val () = $A.cborrow_view_drop(fz_ea, view_ea)
    val () = $A.cborrow_drop(fz_ea, bv_ea)
  in $A.barr_free($A.barr_thaw(fz_ea)) end
end

(* ============================================================
   do_check: the .bats emitted, patsopt and bats's own checks; no C preprocessed, no object, no link
   (bats#812, keyword: check compiles nothing)
   ============================================================ *)



implement do_check() = let
  val () = clear_build_err()
  (* Check mode: the project's $UNITTEST blocks are type-checked too (Rust:
     build::check preprocesses with check_mode); a dependency's are not (keyword: dependency tests) *)
  val () = set_test_mode(true)
  val () = do_build_plain(Debug(), Native(), CheckOnly())
  val () = do_build_plain(Debug(), Wasm(), CheckOnly())
  val () = set_test_mode(false)
  (* A seed project's C is built again without the $UNITTEST blocks, which the seed does not
     have, and read by clang -fsyntax-only against the runtime header alone, which makes no object
     (runtime-header keyword, bats#624) *)
  val () = (if read_seed_flag() then do_build_plain(Debug(), Native(), CheckOnly()) else ())
in
  (* The error is already reported, as Rust's check reports it *)
  if has_build_err() then ()
  else let
    val written = generate_lib_docs()
  in
    case+ written of
    | DocsFailed() => let
        val () = set_build_err()
      in println! ("check failed") end
    (* As the Rust bats's build::check *)
    | Written() => if is_quiet() then () else prerr! ("check passed (library)\n")
    | NotLibrary() => if is_quiet() then () else prerr! ("check passed (binary)\n")
  end
end
