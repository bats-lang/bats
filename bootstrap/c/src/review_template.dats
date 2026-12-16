staload "./review_template.sats" staload _ = "./bats_instances/review_template.dats"
staload BATS_SELF = "./review_template.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "env/src/lib.dats" staload _ = "env/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "process/src/lib.dats" staload _ = "process/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
(* review_template -- a review in the gate's form (bats#428, keyword: review-template).
   Reviews were posted again only for their form (pwa#140, capacitor-plugins#11, bridge#175,
   repository-prototype#346, pwa#111): the gate of bridge, pwa and capacitor-plugins
   (review-gate.yml, its why_not) leaves a review pending for a header, a Verdict or Reviewed
   line, a fence or a tag that is not exactly its form.
   `bats review-template <owner/repo> <pr>` asks one `gh api repos/<owner/repo>/pulls/<pr>
   --jq .head.sha` (bats has no HTTP client; gh is the third-party tool used as it is) and prints
   the header, a Reviewer and a Kind line, `Reviewed: <the head>`, a findings line and
   `Verdict: approved`, in ASCII; an answer that is not 40 lower-case hex digits and a newline
   exits 2 with nothing on stdout.
   `bats review-template --check <file>` exits 1 and prints `refused: <the rule>` for each rule of
   bridge's CLAUDE.md "The review comment" the file breaks, else `ok: ...`; a file it cannot read
   exits 2. The rules are counted the gate's way: a line is a Verdict (Reviewed) line when the
   word follows nothing but non-word bytes or is followed by blanks and a colon, any case (its
   re.match(r"\W*verdict") and re.search(r"verdict\s*:")). Two are stricter than the gate, so a
   review --check passes is one the gate passes: any angle bracket (the gate refuses one before a
   letter or a slash, and an HTML comment), and a CR (the gate drops it, so its lines are not the
   lines written). --check does not know the head: that the Reviewed line names the current one
   is what the template gives. Limit: the gate also reads GitHub's rendering (body_text), which
   --check does not have; with no angle bracket, fence or link definition the rendering of the
   Verdict and Reviewed lines is the lines as written.
   Tested by tests/review-template/check.sh, with a stand-in gh on PATH. *)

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

(* ------------------------------------------------------------------ *)
(* Bytes (keyword: review-template) *)

fn is_word_byte (b: int): bool =
  (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b = 95

fn is_lower_hex (b: int): bool = (b >= 48 && b <= 57) || (b >= 97 && b <= 102)

fn lower (b: int): int = if b >= 65 then (if b <= 90 then b + 32 else b) else b

(* Python's \s inside a line *)
fn is_space (b: int): bool = b = 32 || b = 9 || b = 11 || b = 12

(* The first newline of bv[p, m), or m *)
fun line_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else if peek(bv, p, m) = 10 then p
  else line_end(bv, p + 1, m)

(* Whether bv[p, e) starts with the lower-case s from byte i, either case *)
fun starts_ci {l:agz}{n:pos}{m:nat | m <= n}{sn:nat}{i:nat | i <= sn}{p,e:int} .<sn - i>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, m: int m, s: string sn, sn: int sn, i: int i): bool =
  if i >= sn then true
  else if p + i >= e then false
  else if lower(peek(bv, p + i, m)) = char2int0(string_get_at(s, i)) then starts_ci(bv, p, e, m, s, sn, i + 1)
  else false

(* Whether bv from p holds the sn bytes of s from its byte i on, exactly *)
fun same_from {l:agz}{n:pos}{m:nat | m <= n}{sn:nat}{i:nat | i <= sn}{p:int} .<sn - i>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, s: string sn, sn: int sn, i: int i): bool =
  if i >= sn then true
  else if peek(bv, p + i, m) = char2int0(string_get_at(s, i)) then same_from(bv, p, m, s, sn, i + 1)
  else false

(* Whether the line bv[s, e) is exactly s *)
fn line_is {l:agz}{n:pos}{m:nat | m <= n}{sn:nat}{s,e:int}
  (bv: !$A.borrow(byte, l, n), s: int s, e: int e, m: int m, str: string sn, sn: int sn): bool =
  if e - s <> sn then false else same_from(bv, s, m, str, sn, 0)

(* The first position of bv[p, e) whose byte is not a blank, or e *)
fun skip_space {l:agz}{n:pos}{m:nat | m <= n}{p,e:int} .<max(e - p, 0)>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, m: int m): [r:int] int r =
  if p >= e then p
  else if is_space(peek(bv, p, m)) then skip_space(bv, p + 1, e, m)
  else p

fun skip_nonword {l:agz}{n:pos}{m:nat | m <= n}{p,e:int} .<max(e - p, 0)>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, m: int m): [r:int] int r =
  if p >= e then p
  else if is_word_byte(peek(bv, p, m)) then p
  else skip_nonword(bv, p + 1, e, m)

(* Whether the name and then blanks and a colon are somewhere in bv[p, e) *)
fun colon_after {l:agz}{n:pos}{m:nat | m <= n}{sn:nat}{p,e:int} .<max(e - p, 0)>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, m: int m, name: string sn, sn: int sn): bool =
  if p >= e then false
  else let
    val q = skip_space(bv, p + sn, e, m)
  in
    if starts_ci(bv, p, e, m, name, sn, 0) && q < e && peek(bv, q, m) = 58 then true
    else colon_after(bv, p + 1, e, m, name, sn)
  end

(* Whether bv[s, e) is a field line as the gate counts one (keyword: review-template) *)
fn is_field {l:agz}{n:pos}{m:nat | m <= n}{sn:nat}{s,e:int}
  (bv: !$A.borrow(byte, l, n), s: int s, e: int e, m: int m, name: string sn, sn: int sn): bool =
  if starts_ci(bv, skip_nonword(bv, s, e, m), e, m, name, sn, 0) then true
  else colon_after(bv, s, e, m, name, sn)

(* Whether bv[p, e) is lower-case hex digits *)
fun hex_run {l:agz}{n:pos}{m:nat | m <= n}{p,e:int} .<max(e - p, 0)>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, m: int m): bool =
  if p >= e then true
  else if is_lower_hex(peek(bv, p, m)) then hex_run(bv, p + 1, e, m)
  else false

(* The first ] of bv[p, e), or e *)
fun close_bracket {l:agz}{n:pos}{m:nat | m <= n}{p,e:int} .<max(e - p, 0)>.
  (bv: !$A.borrow(byte, l, n), p: int p, e: int e, m: int m): [r:int] int r =
  if p >= e then e
  else if peek(bv, p, m) = 93 then p
  else close_bracket(bv, p + 1, e, m)

(* Whether bv[s, e) is a link or footnote definition, as the gate reads one *)
fn link_definition {l:agz}{n:pos}{m:nat | m <= n}{s,e:int}
  (bv: !$A.borrow(byte, l, n), s: int s, e: int e, m: int m): bool = let
  val a = (if peek(bv, s, m) <> 32 then s
    else if peek(bv, s + 1, m) <> 32 then s + 1
    else if peek(bv, s + 2, m) <> 32 then s + 2
    else s + 3): [a:int] int a
in
  if a >= e then false
  else if peek(bv, a, m) <> 91 then false
  else let
    val c = close_bracket(bv, a + 1, e, m)
  in c + 1 < e && peek(bv, c + 1, m) = 58 end
end

(* ------------------------------------------------------------------ *)
(* The gate's rules for a review, rule k bit 2^k of a mask (keyword: review-template) *)

fn rule_bit (k: int): int =
  if k = 1 then 2 else if k = 2 then 4 else if k = 3 then 8 else if k = 4 then 16 else if k = 5 then 32
  else if k = 6 then 64 else if k = 7 then 128 else if k = 8 then 256 else 1

fn has_rule (mask: int, k: int): bool = (mask / rule_bit(k)) mod 2 = 1

fn with_rule (mask: int, k: int): int = if has_rule(mask, k) then mask else mask + rule_bit(k)

fn rule_text (k: int): string =
  if k = 1 then "its first line is exactly ## Adversarial review"
  else if k = 2 then "it has exactly one line with Verdict: in it, and that line is exactly Verdict: approved or Verdict: changes needed"
  else if k = 3 then "it has exactly one line with Reviewed: in it, and that line is exactly Reviewed: and the full 40-digit lowercase SHA of the head"
  else if k = 4 then "its letters are ASCII: no non-ASCII letter, invisible character or combining mark"
  else if k = 5 then "no code fence (three backticks or three tildes, anywhere): use inline code"
  else if k = 6 then "no HTML comment or tag: no angle bracket"
  else if k = 7 then "no link or footnote definition (a line starting [...]:)"
  else if k = 8 then "no carriage return: the gate drops it, so the lines it reads are not the lines written; end lines with LF"
  else ""

(* The rules the bytes of bv[p, m) break, added to mask *)
fun byte_rules {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, mask: int): int =
  if p >= m then mask
  else let
    val b = peek(bv, p, m)
    val m4 = (if b > 127 then with_rule(mask, 4) else mask): int
    val m5 = (if (b = 96 || b = 126) && peek(bv, p + 1, m) = b && peek(bv, p + 2, m) = b then with_rule(m4, 5) else m4): int
    val m6 = (if b = 60 || b = 62 then with_rule(m5, 6) else m5): int
    val m8 = (if b = 13 then with_rule(m6, 8) else m6): int
  in byte_rules(bv, p + 1, m, m8) end

(* The Verdict and Reviewed lines of bv[p, m), the exact ones, and a link definition *)
fun line_counts {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m, verdicts: int, verdicts_exact: int,
   reviewed: int, reviewed_exact: int, link: bool): @(int, int, int, int, bool) = let
  val e = line_end(bv, p, m)
  val is_verdict = is_field(bv, p, e, m, "verdict", 7)
  val exact_verdict = line_is(bv, p, e, m, "Verdict: approved", 17) || line_is(bv, p, e, m, "Verdict: changes needed", 23)
  val is_reviewed = is_field(bv, p, e, m, "reviewed", 8)
  val exact_reviewed = (e - p = 50) && same_from(bv, p, m, "Reviewed: ", 10, 0) && hex_run(bv, p + 10, e, m)
  val v = (if is_verdict then verdicts + 1 else verdicts): int
  val ve = (if is_verdict && exact_verdict then verdicts_exact + 1 else verdicts_exact): int
  val r = (if is_reviewed then reviewed + 1 else reviewed): int
  val re = (if is_reviewed && exact_reviewed then reviewed_exact + 1 else reviewed_exact): int
  val k = (link || link_definition(bv, p, e, m)): bool
in
  if e >= m then @(v, ve, r, re, k) else line_counts(bv, e + 1, m, v, ve, r, re, k)
end

(* The rules bv[0, m) breaks, 0 for the gate's form (keyword: review-template) *)



implement review_form_problems (bv, m) = let
  val first = line_end(bv, 0, m)
  val m1 = (if line_is(bv, 0, first, m, "## Adversarial review", 21) then 0 else with_rule(0, 1)): int
  val @(verdicts, verdicts_exact, reviewed, reviewed_exact, link) = line_counts(bv, 0, m, 0, 0, 0, 0, false)
  val m2 = (if verdicts = 1 && verdicts_exact = 1 then m1 else with_rule(m1, 2)): int
  val m3 = (if reviewed = 1 && reviewed_exact = 1 then m2 else with_rule(m2, 3)): int
  val m7 = (if link then with_rule(m3, 7) else m3): int
in byte_rules(bv, 0, m, m7) end

(* Prints each rule of the mask from rule k on (keyword: review-template) *)
fun print_rules {k:nat | k <= 9} .<9 - k>. (mask: int, k: int k): void =
  if k >= 9 then ()
  else let
    val () = (if has_rule(mask, k) then println! ("refused: ", rule_text(k)) else ())
  in print_rules(mask, k + 1) end

(* ------------------------------------------------------------------ *)
(* The command (keyword: review-template) *)

fn usage_error (): void = let
  val () = prerr! ("usage: bats review-template <owner/repo> <pull request number>  (prints the review's form for the head)")
  val () = prerr_newline()
  val () = prerr! ("       bats review-template --check <file>  (exit 1 and the rule for each rule of the gate the review breaks)")
  val () = prerr_newline()
in set_exit_code(2) end

fn fail_with (why: string): void = let
  val () = prerr! ("error: bats review-template: ", why)
  val () = prerr_newline()
in set_exit_code(2) end

(* --check: the file cmd[at, to) judged by the gate's rules *)
fn run_check {lc:agz}{at,to:int}(cmd: !$A.borrow(byte, lc, 4096), at: int at, to: int to): void = let
  var path : $B.builder_v = $B.create()
  val () = copy_to_builder_v(cmd, at, to, 4096, path)
  val () = put_char_v(path, 0)
  val @(path_a, path_len) = $B.into_arr(path)
  val @(fz_p, bv_p) = $A.freeze<byte>(path_a)
  val () = (case+ read_whole_m(bv_p, path_len) of
    | ~whole_err(_) => fail_with("the review file cannot be read")
    | ~whole_ok(ar, piece, size, length) => let
        val @(fz, bv) = $A.freeze<byte>(piece)
        val mask = review_form_problems(bv, length)
        val () = (if mask = 0 then println! ("ok: the review is in the gate's form")
          else let val () = print_rules(mask, 1) in set_exit_code(1) end)
        val () = $A.drop<byte>(fz, bv)
      in whole_free(ar, $A.thaw<byte>(fz)) end)
  val () = $A.drop<byte>(fz_p, bv_p)
in $A.free<byte>($A.thaw<byte>(fz_p)) end

(* The slashes of cmd[p, e), or ~1 for a byte no repository name has *)
fun repo_bytes {lc:agz}{p,e:int} .<max(e - p, 0)>.
  (cmd: !$A.borrow(byte, lc, 4096), p: int p, e: int e, slashes: int): int =
  if p >= e then slashes
  else let
    val b = peek(cmd, p, 4096)
  in
    if b = 47 then repo_bytes(cmd, p + 1, e, slashes + 1)
    else if is_word_byte(b) || b = 45 || b = 46 then repo_bytes(cmd, p + 1, e, slashes)
    else ~1
  end

fn repo_ok {lc:agz}{at,to:int}(cmd: !$A.borrow(byte, lc, 4096), at: int at, to: int to): bool =
  if to <= at then false
  else if peek(cmd, at, 4096) = 47 then false
  else if peek(cmd, to - 1, 4096) = 47 then false
  else repo_bytes(cmd, at, to, 0) = 1

fun digits_only {lc:agz}{p,e:int} .<max(e - p, 0)>.
  (cmd: !$A.borrow(byte, lc, 4096), p: int p, e: int e): bool =
  if p >= e then true
  else let val b = peek(cmd, p, 4096) in
    if b >= 48 && b <= 57 then digits_only(cmd, p + 1, e) else false
  end

(* Whether out[0, 40) is 40 lower-case hex digits *)
fun head_hex {lo:agz}{i:nat | i <= 40} .<40 - i>. (out: !$A.arr(byte, lo, 4096), i: int i): bool =
  if i >= 40 then true
  else if is_lower_hex(peek_arr(out, i, 4096)) then head_hex(out, i + 1)
  else false

fun print_head {lo:agz}{i:nat | i <= 40} .<40 - i>. (out: !$A.arr(byte, lo, 4096), i: int i): void =
  if i >= 40 then ()
  else let val () = print_char(int2char0(peek_arr(out, i, 4096))) in print_head(out, i + 1) end

(* The template for the head out[0, 40), in the gate's form (keyword: review-template) *)
fn print_template {lo:agz}(out: !$A.arr(byte, lo, 4096)): void = let
  val () = println! ("## Adversarial review")
  val () = print_newline()
  val () = println! ("Reviewer: (the reviewer agent or person, not the author)")
  val () = println! ("Kind: (the kind of change the diff shows)")
  val () = print! ("Reviewed: ")
  val () = print_head(out, 0)
  val () = print_newline()
  val () = print_newline()
  val () = println! ("(the findings, each with its evidence, in plain text and inline code)")
  val () = print_newline()
in println! ("Verdict: approved") end

(* gh's API path of the pull request cmd[pr_at, pr_to) of cmd[repo_at, repo_to) *)
fn pulls_path {lc:agz}{ra,rt,pa,pt:int}
  (cmd: !$A.borrow(byte, lc, 4096), repo_at: int ra, repo_to: int rt, pr_at: int pa, pr_to: int pt): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = bput_v(b, "repos/")
  val () = copy_to_builder_v(cmd, repo_at, repo_to, 4096, b)
  val () = bput_v(b, "/pulls/")
  val () = copy_to_builder_v(cmd, pr_at, pr_to, 4096, b)
in b end

(* Whether one gh api call answered the head into out[0, 40) (keyword: review-template) *)
fn gh_head {lo:agz}(path: $B.builder_v, out: !$A.arr(byte, lo, 4096)): bool = let
  val @(status, kept) = tool_output("gh", word("api", $L.list_vt_cons(mk_arg(path), word("--jq", word(".head.sha", $L.list_vt_nil())))), out)
  val after = peek_arr(out, 40, 4096)
  val hex = head_hex(out, 0)
in status = 0 && (kept = 40 || (kept = 41 && after = 10)) && hex end

(* The template, or what gh answered instead *)
fn report {lo:agz}(answered: bool, out: !$A.arr(byte, lo, 4096)): void =
  if answered then print_template(out)
  else fail_with("gh api did not answer the pull request's head as 40 lower-case hex digits")

(* The template for the pull request, its head asked of gh *)
fn run_template {lc:agz}{ra,rt,pa,pt:int}
  (cmd: !$A.borrow(byte, lc, 4096), repo_at: int ra, repo_to: int rt, pr_at: int pa, pr_to: int pt): void = let
  val out = $A.alloc<byte>(4096)
  val answered = gh_head(pulls_path(cmd, repo_at, repo_to, pr_at, pr_to), out)
  val () = report(answered, out)
in $A.free<byte>(out) end

(* Reads the arguments after the command name *)
fn run_review_template {l:agz}{first:nat | first <= 4096}
  (cmd: !$A.borrow(byte, l, 4096), first: int first, total: int): void = let
  val a_to = find_nul(cmd, first)
in
  if a_to = first then usage_error()
  else if a_to + 1 > 4096 then usage_error()
  else let
    val b_at = a_to + 1
    val b_to = find_nul(cmd, b_at)
  in
    if b_to = b_at then usage_error()
    else if b_to + 1 <> total then usage_error()
    else if a_to - first = 7 && named_file(cmd, first, a_to, "--check", 7) then run_check(cmd, b_at, b_to)
    else if ~repo_ok(cmd, first, a_to) then usage_error()
    else if b_to - b_at > 9 then usage_error()
    else if ~digits_only(cmd, b_at, b_to) then usage_error()
    else run_template(cmd, first, a_to, b_at, b_to)
  end
end

(* Where the arguments start *)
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
    else if named_file(cmd, a, z, "review-template", 15) then z + 1
    else ~1
  end
end

(* Runs the command when it is the one given (keyword: review-template) *)


implement review_template_main () = let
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
          val () = (if total >= 4096 then fail_with("the command line is longer than 4095 bytes")
            else if first >= total then usage_error()
            else run_review_template(cmd, first, total))
        in true end
      end): bool
  val () = $A.drop<byte>(fz, cmd)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in handled end
