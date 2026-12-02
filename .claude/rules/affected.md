---
paths:
  - src/affected.bats
  - tests/affected/**
  - .github/workflows/check.yml
---

# The affected rule of check.yml (bats#481, bats#597)

`bats affected <base> <head>` prints `inert=true` or `inert=false` on stdout and its reason on stderr (exit 0), so a CI step appends its stdout to `$GITHUB_OUTPUT`. Inert means nothing the compiler, its tests, `bootstrap/c` or the workflow reads (`grep` of `src/`, `scripts/`, `tests/` and `.github/` for `.md` finds only `tests/docs/expected/index.md`, under `tests/`, and the rules named in comments).

The rule is a subcommand written in bats (`src/affected.bats`, run before bats's own arguments are read, as `check-pins` is; quire#646; deprecated by bats#597, removed by bats#598), because the cheap job had only the seed compiler (built from `bootstrap/c` in seconds, no ATS2) and a separate bats program could not be compiled there. The pathspec limits the diff before git pairs a rename, so a source file moved to a `.md` name is listed at its old path (removing `--no-renames` from the call changed no fixture, so the flag is not there). No file time is read.

`check.yml`: A skipped job counts as passed for the branch rule that requires `check`. The cached binary is only a locator by content: it is the function of `bootstrap/c` alone and is used for `check-pins` only; the compiler that CI judges is the one `check` builds, whose C the "bootstrap/c matches" and fixpoint steps compare.

## The rule in check.yml is dorny/paths-filter; `bats affected` is deprecated (bats#597)

The owner's ruling (2026-10-30): the rule is two path patterns and nothing in it is bats's own, so `check.yml`'s `affected` job decides with a pinned third-party filter, `dorny/paths-filter` (v4.0.3, by commit), and `bats affected` stays beside it, deprecated, for one version (overlap rule); bats#598 (p2) removes it, its tests and this note's first part. The step:

* `token: ''`, so the action diffs with git (`git diff --no-renames --name-status base..head`) for every event and never lists a pull request's files by the API. `base` is the pull request event's `pull_request.base.sha` (the base the merge checkout was made on, its `HEAD^1`, when the base has not moved since the event), a push's `github.event.before` (the action fetches it, depth 1), or for a dispatch `github.sha` with `ref` the same, an empty change. `ref` is `github.sha` except on a pull request, where the action ignores it and diffs to the checked-out merge commit.
* Two filters, matched by picomatch with `dot: true`, `predicate-quantifier` left at `some`: `changed` (`**`, true when any path changed) and `not_inert` (`!**/*.md`, `tests/**`, `bootstrap/**`: true when a changed path is not a `*.md` file or is under one of the two). The job's output is `inert: changed == 'true' && not_inert == 'false'`, so an empty change is not inert, and a step that fails (an unknown base: `git fetch` fails, the action exits 1) fails the job, whose dependents run because `affected` did not succeed.
* `--no-renames` lists a rename as its old path deleted and its new path added, so a source file renamed to a `.md` name is not inert, as with `bats affected`'s pathspec.
* The "Fetch the commit the push replaced" step is gone: the action fetches `base` itself when it is not in the checkout.

Searched and not chosen: GitHub's own `paths`/`paths-ignore` (a workflow skipped whole leaves the required `check` pending); `tj-actions/changed-files` (its tags were rewritten to a secret-dumping commit in March 2025, CVE-2025-30066, and it is a much larger action); `step-security/changed-files` (that one's hardened fork, the same size); a `run:` step of `git diff` and `grep` (shell of our own, which the rule against shell refuses when a third-party tool does it). `dorny/paths-filter` is the one the ruling names, is MIT, and is a filter only.

Shown equal (bats#597's pull request): every fixture of `tests/affected/check.sh` that is a change (markdown outside `tests/` and `bootstrap/`, markdown inside each, a source change, the renames, a mix, an empty change) run through `bats affected` and through the action's `dist/index.js` at the pinned commit with the step's inputs, as a push and as a pull request: the same answer on all 17.

Comparable: GitHub's `paths-ignore` leaves a required check pending when the whole workflow is skipped, which is why the filter is a job whose dependents are skipped; `dorny/paths-filter` does the same with a JS action; quire's `scripts/affected.py` (quire#619) is the model, a rule table with a test table. Tested: `tests/affected/check.sh` (a fixture for each kind of change, renames, an unknown revision, no repository, the arguments).
