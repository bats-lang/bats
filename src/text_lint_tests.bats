(* text_lint_tests -- the tests of bats text-lint (bats-lang/bats#431; keyword: text-lint tests) *)

#include "share/atspre_staload.hats"

staload "text_lint.sats"

(* ------------------------------------------------------------------ *)
(* Tests (keyword: text-lint tests): each runs a text held in memory and answers how many findings it had, or ~1 when no
   finding holds the text the test names. A module of its own, which does not staload helpers.sats (keyword: test dispatch). *)

$UNITTEST.run begin

val head = "0123456789abcdef0123456789abcdef01234567"
val phrases = "# a comment\n\nwaiting\tnext run\\b\tafter the next run\tA red test is root-caused.\nunverified\thaven'?t verified\tI havent verified\tVerify it.\nhalf-done\t\\bpar[t]ly\\b\t-\tThe Done-when is met as written.\n"
val body_ok = "Fixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\n## Evidence\n\n```\n$ bats text-lint review r p\nbats text-lint: ok\n```\n"

(* A PR body in form, with no phrase, has no finding *)
fn test_body_ok (): bool = text_lint_fixture(0, body_ok, head, phrases, "") = 0

(* first-line: a body that starts with Refs *)
fn test_body_first_line (): bool =
  text_lint_fixture(0, "Refs #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "(first-line)") = 1

(* one-ticket: Fixes of two tickets *)
fn test_body_two_tickets (): bool =
  text_lint_fixture(0, "Fixes #431\nFixes #476\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "(one-ticket)") = 1

(* one-ticket: the same ticket twice, once in other case, is one ticket *)
fn test_body_same_ticket_twice (): bool =
  text_lint_fixture(0, "Fixes #431\nfixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "") = 0

(* head: a body that names no head, and one that went stale after a push *)
fn test_body_no_head (): bool =
  text_lint_fixture(0, "Fixes #431\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "no line Head: <the commit SHA>; the body names the head it describes (head)") = 1

fn test_body_stale_head (): bool =
  text_lint_fixture(0, "Fixes #431\n\nHead: 1111111111111111111111111111111111111111\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "it describes head 1111111111111111111111111111111111111111 but the head is 0123456789abcdef0123456789abcdef01234567; rewrite the body for the head (head)") = 1

(* evidence: no heading, and a heading with no command block *)
fn test_body_no_evidence (): bool =
  text_lint_fixture(0, "Fixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\nIt works.\n", head, phrases, "no Evidence heading") = 1

fn test_body_no_command (): bool =
  text_lint_fixture(0, "Fixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\n## Evidence\n\nIt works.\n", head, phrases, "no fenced block that starts with $ <command>") = 1

(* phrases: each phrase found is a finding naming the line, the label and the phrases line, one per line it is on *)
fn test_body_phrase (): bool =
  text_lint_fixture(0, "Fixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\nIt is green after the next run.\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "PR body:5: waiting: a refused phrase (phrases line 3): A red test is root-caused. (phrases)") = 1

fn test_body_phrase_two_lines (): bool =
  text_lint_fixture(0, "Fixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\nI havent verified it.\nI haven't verified that.\nIt is PARTLY done.\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "PR body:6: unverified") = 3

(* phrases: a word edge keeps a longer word out (partlyx), and the case of the text does not matter *)
fn test_body_phrase_word_edge (): bool =
  text_lint_fixture(0, "Fixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\nThe partlyx and the next runner.\n\n## Evidence\n\n```\n$ x\n```\n", head, phrases, "") = 0

(* The session URL the harness appends is not read by any check *)
fn test_body_session_url (): bool =
  text_lint_fixture(0, "Fixes #431\n\nHead: 0123456789abcdef0123456789abcdef01234567\n\n## Evidence\n\n```\n$ x\n```\n\nhttps://claude.ai/code/session_01-partly-x\n", head, phrases, "") = 0

(* A line of the phrases file that is not four fields, or has an empty pattern *)
fn test_phrases_malformed (): bool =
  text_lint_fixture(0, body_ok, head, "label\tonly two\nempty\t\tx\ty\n", "phrases:1: not a label") = 2

(* review: the gate's form, approved and with changes needed *)
fn test_review_gate_ok (): bool =
  text_lint_fixture(1, "## Adversarial review\n\nReviewer: a separate reviewer agent\nReviewed: 0123456789abcdef0123456789abcdef01234567\n\nVerdict: approved\n", "", phrases, "") = 0

fn test_review_gate_changes (): bool =
  text_lint_fixture(1, "## Adversarial review\n\nReviewed: 0123456789abcdef0123456789abcdef01234567\n\nVerdict: changes needed\n", "", phrases, "") = 0

(* review: two Reviewed: lines, which the gate refuses *)
fn test_review_two_reviewed (): bool =
  text_lint_fixture(1, "## Adversarial review\n\nReviewed: 0123456789abcdef0123456789abcdef01234567\nAs Reviewed: above.\n\nVerdict: approved\n", "", phrases, "(found 2 lines); do not write the word in any other line (reviewed)") = 1

(* review: a short SHA, and a verdict in bold *)
fn test_review_short_sha (): bool =
  text_lint_fixture(1, "## Adversarial review\n\nReviewed: 0123456\n\nVerdict: approved\n", "", phrases, "(reviewed)") = 1

fn test_review_bold_verdict (): bool =
  text_lint_fixture(1, "## Adversarial review\n\nReviewed: 0123456789abcdef0123456789abcdef01234567\n\n**Verdict: approved**\n", "", phrases, "(verdict)") = 1

(* review: the first line of a repository without a gate, and a first line of neither form *)
fn test_review_ungated_ok (): bool =
  text_lint_fixture(1, "Independent review (a separate reviewer agent, not the author) of head 0123456789abcdef0123456789abcdef01234567: approved\n\nAll checked.\n", "", phrases, "") = 0

fn test_review_first_line (): bool =
  text_lint_fixture(1, "Review of the head: approved\n", "", phrases, "(review-first-line)") = 1

(* review: a phrase in a review, in a code span too *)
fn test_review_phrase (): bool =
  text_lint_fixture(1, "## Adversarial review\n\nReviewed: 0123456789abcdef0123456789abcdef01234567\n\nIt is `partly` done.\n\nVerdict: approved\n", "", phrases, "review:5: half-done") = 1

(* brief: every line of the ticket's Done when is in it *)
val ticket = "# T\n\nWhy.\n\n## Done when\n\n* bats has a command that lints a text.\n* it exits 1 with one line per finding.\n\n## Not in this ticket\n\n* the workflow\n"

fn test_brief_ok (): bool =
  text_lint_fixture(2, "Work the ticket.\nDone when:\n* bats has a command that lints a text.\n* it exits 1 with one line per finding.\n", ticket, phrases, "") = 0

(* brief: a Done-when line restated, and the lines after the next heading are not asked for *)
fn test_brief_restated (): bool =
  text_lint_fixture(2, "Work the ticket.\n* bats has a command that lints a text.\n* it exits 1 with a line for each finding.\n", ticket, phrases, "brief: line 8 of the ticket's Done when is not in the brief word for word: * it exits 1 with one line per finding. (done-when)") = 1

(* brief: a ticket with no Done when section *)
fn test_brief_no_section (): bool =
  text_lint_fixture(2, "Work the ticket.\n", "# T\n\nWhy.\n", phrases, "ticket: it has no Done when section") = 1

(* brief: a phrase in the brief *)
fn test_brief_phrase (): bool =
  text_lint_fixture(2, "Work the ticket; it is green after the next run.\n* bats has a command that lints a text.\n* it exits 1 with one line per finding.\n", ticket, phrases, "brief:1: waiting") = 1

end
