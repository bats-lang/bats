---
paths:
  - src/bin/bats.bats
  - src/commands.bats
  - src/text_lint.bats
  - src/text_lint_tests.bats
---

# Command line and repository

bats uses `--only <value>` (repeatable) instead of the old Rust bats' `--release` flag and `--only native|wasm`. The entry point rename (`implement main0` → `implement __BATS_main0`) applies to code only. The Rust bats renamed the first occurrence anywhere in the emitted text, including inside a string literal or a comment, which broke the build (`tests/main0-string`).

`BATS_REPOSITORY` names the package repository when `--repository` is not given; the flag wins (`tests/repository-env`). The Rust bats had only the flag.

## bats text-lint (bats-lang/bats#431; keyword: text-lint)

`bats text-lint body <file> <phrases> <head SHA>`, `bats text-lint review <file> <phrases>` and `bats text-lint brief <file> <phrases> <ticket file>` lint a text an agent writes against a phrase list and the form of its kind, and exit 1 with one line for each finding (each ends with its check in parentheses), 0 with `bats text-lint: ok`, 2 for a usage error or a file that cannot be read (`src/text_lint.bats`). It is the command quire's stopgap `tests/static/guidelines.py` (`--pr-body`, `--review`, `--brief`) names as its move; the reusable workflow that sets the status is bats#476, quire's switch quire#813.

* **Phrases** (keyword: text-lint phrases, text-lint pattern): the file is the format of bats-lang/repository-prototype's `tools/text-lint/phrases.txt` (a label, a pattern, an example and what to do instead, separated by tabs; `#` lines and blank lines skipped), and the pattern language is that tool's `pattern.bats` (characters, `\s \d \w \b`, `\<c>`, classes, `? + *`, no group, no alternation, compared lowercased), so the organisation's list is read as it is. Every line of the text a pattern is found in is a finding (guidelines.py reads line by line; the shared tool reported the first place only). A line of the file that is not four fields, or has an empty pattern (which would match every line), is a finding `phrases-file`. In a review a code span is linted as text (quire#943).
* **Session URL** (keyword: text-lint session URL): the text is read scrubbed of the URL the harness appends (repository-prototype#559): a line that is only `https://claude.ai/code/session_...` becomes blanks, and the `/session_...` of a `[Claude Code](...)` link moves to blanks at the end of its line, so line numbers stay the text's. The brief's Done-when check reads the brief as written.
* **Body** (keyword: text-lint body): the shared tool's checks: `first-line` (the first line that is not blank is `Fixes #N` or `Fixes owner/repo#N`), `one-ticket` (every `Fixes` names the same ticket), `head` (a line `Head: <40 hex>`, the last one equal to the head given; a head that is not 40 bytes is a finding), `evidence` (an Evidence heading and a fenced block whose first line starts `$ `). A footer is not checked (repository-prototype#615).
* **Review** (keyword: text-lint review): a first line `## Adversarial review` is the gate's form of bridge, pwa and capacitor-plugins: exactly one line holds `Verdict:` and it is `Verdict: approved` or `Verdict: changes needed` (`verdict`), and exactly one holds `Reviewed:` and it is `Reviewed: <40 lowercase hex>` (`reviewed`, the two-`Reviewed:` comment the gate refuses). Any other first line must be quire's ungated one, `Independent review (a separate reviewer agent, not the author) of head <SHA>: approved` or `: changes needed` (`review-first-line`).
* **Brief** (keyword: text-lint brief): each line of the ticket's Done when section (from a heading `#... Done when` to the next heading), blanks around it taken off, is in the brief word for word (`done-when`); a ticket without the section is a finding.
* Not ported from guidelines.py: quire's own lines (worker-brief lines, quarantine and race lines, overlap lines, test.fixme marks), which are quire's policy on top of the form; a phrase file can carry phrase rules for them.
* Tests (keyword: text-lint tests): `src/text_lint_tests.bats`, run by `bats test`: one rejecting case for each check and the accepting ones, each asserting the number of findings and the text of the one it tests (`text_lint_fixture`).
