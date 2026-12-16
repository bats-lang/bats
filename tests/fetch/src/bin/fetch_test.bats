(* bats fetch <url> <file> --sha256 <hex> (bats-lang/bats#667, keyword: fetch): the file is the URL's bytes when
   their sha256 is the one given; else it is left empty and the status is 1; a malformed command line is a usage
   error (status 2). A local http server (python3 -m http.server, a tool used as it is) stands in for the network.
   A test written in bats on the test driver (bats#760), run by tests/ats2-install/check.sh with the bats under
   test as its argument.

    * match: the digest of the bytes served, status 0, the file holds the bytes;
    * mismatch: another digest, status 1, the file is there and empty, stderr says it was emptied;
    * missing-url: a URL the server answers 404 (curl makes no file), status 1, the file is there and empty,
      stderr says the download failed and the file was emptied;
    * help: --help, status 0, the usage on stdout;
    * no-arguments, no-digest, wrong-flag, short-digest, uppercase-digest, extra-argument and empty-url: status 2,
      the usage at the start of stderr. *)
#include "share/atspre_staload.hats"

#use driver as D
#use process as P
#use result as R

#define PINNED "the pinned bytes\n"
(* sha256 of PINNED, as sha256sum writes it *)
#define WANT "7adb27e1df1ae95ae21b48d6f4f8f03af8e015180f0f43690821d9428d8c8214"
#define WRONG "0000000000000000000000000000000000000000000000000000000000000000"
#define WANT_UPPER "7ADB27E1DF1AE95AE21B48D6F4F8F03AF8E015180F0F43690821D9428D8C8214"

fn word {sn:nat | sn <= 524288} (c: $D.command, s: string sn): $D.command = $D.command_argument_string(c, s)

(* ============================================================
   The server
   ============================================================ *)

(* python3 -m http.server on a port the system picks, serving dir; its stdout unbuffered, so the line that names
   the port is in its stream file as soon as it listens *)
fn server_command (t: !$D.test, dir: !$D.bytes): $D.command = let
  val e = $D.environment_pass(t, $D.environment_pass(t, $D.environment_empty(), "PATH"), "HOME")
  val one = $D.bytes_of_string("1")
  val e = $D.environment_set(t, e, "PYTHONUNBUFFERED", one)
  val () = $D.bytes_free(one)
  val c = $D.command_new(t, $D.bytes_of_string("python3"), e)
  val c = word(word(word(word(word(word(c, "-m"), "http.server"), "0"), "--bind"), "127.0.0.1"), "--directory")
  val c = $D.command_argument(c, $D.bytes_copy(dir))
in $D.command_directory(c, $D.bytes_copy(dir)) end

(* The path of the background run's stdout file *)
fn running_stdout (r: !$D.running): $D.bytes = let
  val+ @$D.running_mk(_, _, out, _) = r
  val path = $D.bytes_copy(out)
  prval () = fold@(r)
in path end

(* The port the server's line "Serving HTTP on 127.0.0.1 port <n> ..." names, read with sed (a tool used as it
   is); empty while it has written none *)
fn port_said (t: !$D.test, out: !$D.bytes): $D.bytes = let
  val e = $D.environment_pass(t, $D.environment_empty(), "PATH")
  val c = $D.command_new(t, $D.bytes_of_string("sed"), e)
  val c = word(word(c, "-n"), "s/.*port \\([0-9][0-9]*\\).*/\\1/p")
  val r = $D.run(t, $D.command_argument(c, $D.bytes_copy(out)))
  val port = $D.stream_line(r, $D.stream_stdout())
  val () = $D.run_result_free(r)
in port end

(* The port, asked again every tenth of a second, at most tries times; empty when it never came *)
fun port_wait {k:nat} .<k>. (t: !$D.test, out: !$D.bytes, tries: int k): $D.bytes = let
  val port = port_said(t, out)
in
  if $D.bytes_length(port) > 0 then port
  else if tries <= 0 then port
  else let
    val () = $D.bytes_free(port)
    val () = (case+ $P.clock_wait(0, 100000000) of
      | ~$P.clock_waited() => ()
      | ~$P.clock_wait_failed(_) => ()): void
  in port_wait(t, out, tries - 1) end
end

(* ============================================================
   bats fetch, and what it must answer
   ============================================================ *)

(* bats fetch, with exactly the driver's PATH (curl) and HOME *)
fn fetch_command (t: !$D.test): $D.command = let
  val e = $D.environment_pass(t, $D.environment_pass(t, $D.environment_empty(), "PATH"), "HOME")
in word($D.command_new(t, $D.test_argument(t, 1), e), "fetch") end

(* bats fetch <url> <file> --sha256 <hex> *)
fn fetch_of {hn:nat | hn <= 524288} (t: !$D.test, url: !$D.bytes, file: !$D.bytes, hex: string hn): $D.command = let
  val c = $D.command_argument(fetch_command(t), $D.bytes_copy(url))
  val c = $D.command_argument(c, $D.bytes_copy(file))
in word(word(c, "--sha256"), hex) end

(* The first line of the stream starts with start, which begins with a newline (grep's ^) *)
fn starts_with {sn:nat}{pn:nat | pn <= 524288}
  (t: !$D.test, name: string sn, r: !$D.run_result, which: $D.stream_name, start: string pn): void = let
  val line = $D.stream_line(r, which)
  val newline = $D.bytes_of_string("\n")
  val marked = $D.join(t, newline, line)
  val needle = $D.bytes_of_string(start)
  val () = (if $D.bytes_has(marked, needle) then () else $D.test_fail(t, name, "no usage at the start of the stream"))
  val () = $D.bytes_free(needle)
  val () = $D.bytes_free(marked)
  val () = $D.bytes_free(newline)
in $D.bytes_free(line) end

(* Status 2, the usage at the start of stderr *)
fn usage {sn:nat} (t: !$D.test, name: string sn, c: $D.command): void = let
  val r = $D.run(t, c)
  val _ = $D.expect_ending(t, name, r, $D.ending_exit_is(2))
  val _ = $D.expect_stream(t, name, r, $D.stream_stderr(), $D.text_has($D.bytes_of_string("usage: bats fetch")))
  val () = starts_with(t, name, r, $D.stream_stderr(), "\nusage: bats fetch")
  val () = $D.run_result_free(r)
in $D.case_ok(t, name) end

(* Every case, with the server at url *)
fn play (t: !$D.test, url: !$D.bytes): void = let
  val pinned = $D.join_string(t, url, "/pinned.txt")
  val missing = $D.join_string(t, url, "/missing.txt")
  val got = $D.test_path(t, "got")
  val bad = $D.test_path(t, "bad")
  val none = $D.test_path(t, "none")
  val x = $D.test_path(t, "x")
  val empty = $D.bytes_of_string("")

  val r = $D.run(t, fetch_of(t, pinned, got, WANT))
  val _ = $D.expect_ending(t, "match", r, $D.ending_exit_is(0))
  val _ = $D.expect_file(t, "match", got, $D.text_equal($D.bytes_of_string(PINNED)))
  val () = $D.run_result_free(r)
  val () = $D.case_ok(t, "match")

  val r = $D.run(t, fetch_of(t, pinned, bad, WRONG))
  val _ = $D.expect_ending(t, "mismatch", r, $D.ending_exit_is(1))
  val _ = $D.expect_path(t, "mismatch", bad, $D.path_file())
  val _ = $D.expect_file(t, "mismatch", bad, $D.text_empty())
  val _ = $D.expect_stream(t, "mismatch", r, $D.stream_stderr(),
    $D.text_has($D.bytes_of_string("the sha256 of the download is not the one given, so the file was emptied")))
  val () = $D.run_result_free(r)
  val () = $D.case_ok(t, "mismatch")

  val r = $D.run(t, fetch_of(t, missing, none, WANT))
  val _ = $D.expect_ending(t, "missing-url", r, $D.ending_exit_is(1))
  val _ = $D.expect_path(t, "missing-url", none, $D.path_file())
  val _ = $D.expect_file(t, "missing-url", none, $D.text_empty())
  val _ = $D.expect_stream(t, "missing-url", r, $D.stream_stderr(),
    $D.text_has($D.bytes_of_string("the download failed, so the file was emptied")))
  val () = $D.run_result_free(r)
  val () = $D.case_ok(t, "missing-url")

  val r = $D.run(t, word(fetch_command(t), "--help"))
  val _ = $D.expect_ending(t, "help", r, $D.ending_exit_is(0))
  val _ = $D.expect_stream(t, "help", r, $D.stream_stdout(),
    $D.text_has($D.bytes_of_string("usage: bats fetch <url> <file> --sha256 <hex>")))
  val () = starts_with(t, "help", r, $D.stream_stdout(), "\nusage: bats fetch <url> <file> --sha256 <hex>")
  val () = $D.run_result_free(r)
  val () = $D.case_ok(t, "help")

  val () = usage(t, "no-arguments", fetch_command(t))
  val () = usage(t, "no-digest", $D.command_argument($D.command_argument(fetch_command(t), $D.bytes_copy(pinned)), $D.bytes_copy(x)))
  val () = usage(t, "wrong-flag",
    word(word($D.command_argument($D.command_argument(fetch_command(t), $D.bytes_copy(pinned)), $D.bytes_copy(x)), "--md5"), WANT))
  val () = usage(t, "short-digest", fetch_of(t, pinned, x, "abc"))
  val () = usage(t, "uppercase-digest", fetch_of(t, pinned, x, WANT_UPPER))
  val () = usage(t, "extra-argument", word(fetch_of(t, pinned, x, WANT), "more"))
  val () = usage(t, "empty-url", fetch_of(t, empty, x, WANT))

  val () = $D.bytes_free(empty)
  val () = $D.bytes_free(x)
  val () = $D.bytes_free(none)
  val () = $D.bytes_free(bad)
  val () = $D.bytes_free(got)
  val () = $D.bytes_free(missing)
in $D.bytes_free(pinned) end

(* The server started in www, the cases played on it, and the server ended *)
fn serve (t: !$D.test, www: !$D.bytes): void =
  case+ $D.start_background(t, server_command(t, www)) of
  | ~$D.started_ended(r) => let
      val () = $D.test_fail(t, "server", "the http server did not start")
      val _ = $D.expect_ending(t, "server", r, $D.ending_exit_is(0))
    in $D.run_result_free(r) end
  | ~$D.started_running(server) => let
      val out = running_stdout(server)
      val port = port_wait(t, out, 100)
      val () = $D.bytes_free(out)
      val () = (if $D.bytes_length(port) > 0 then let
          val base = $D.bytes_of_string("http://127.0.0.1:")
          val url = $D.join(t, base, port)
          val () = play(t, url)
          val () = $D.bytes_free(url)
        in $D.bytes_free(base) end
        else $D.test_fail(t, "server", "no server port")): void
      val () = $D.bytes_free(port)
      val () = (case+ $D.running_signal(server, $P.signal_terminate()) of
        | ~$P.signal_sent() => ()
        | ~$P.signal_no_process() => $D.test_fail(t, "server", "the server had ended before its signal")
        | ~$P.signal_not_permitted() => $D.test_fail(t, "server", "the server could not be signalled")
        | ~$P.signal_unexpected(_) => $D.test_fail(t, "server", "the server's signal answered an unexpected errno")): void
      val r = $D.running_wait(server)
      val _ = $D.expect_ending(t, "server", r, $D.ending_signal_is(15))
    in $D.run_result_free(r) end

implement main0 () =
  case+ $D.test_start("fetch") of
  | ~$R.err(f) => let val () = $D.start_failure_say(f) in exit_void(1) end
  | ~$R.ok(t) => let
      val www = $D.test_path(t, "www")
      val made = $D.expect_step(t, "www", $D.make_directories(www))
      val file = $D.join_string(t, www, "/pinned.txt")
      val text = $D.bytes_of_string(PINNED)
      val written = made && $D.expect_step(t, "pinned.txt", $D.write_file(file, text, 420))
      val () = $D.bytes_free(text)
      val () = $D.bytes_free(file)
      val () = (if written then serve(t, www) else ())
      val () = $D.bytes_free(www)
      val status = $D.test_end(t)
    in exit_void(status) end
