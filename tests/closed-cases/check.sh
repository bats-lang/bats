#!/bin/sh
# A package whose bats.toml says closed-cases = true matches each datatype it
# declares by name: a wildcard _ that matches one (an arm, a field of a
# constructor, an element of a tuple) is refused before patsopt runs, with a
# message naming the datatype; a wildcard over an open type (an int) is
# accepted, and so is any wildcard in a package that does not ask
# (closed-cases, .claude/rules/lexer.md).
# usage: tests/closed-cases/check.sh <bats-binary>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
n=0
lib() { # <closed-cases line> <body>
  n=$((n + 1)); d=$TMP/p$n
  mkdir -p "$d/src"
  printf '[package]\nname = "cc%s"\nkind = "lib"\nunsafe = false\n%s\n' "$n" "$1" > "$d/bats.toml"
  printf '#include "share/atspre_staload.hats"\n%s\n' "$2" > "$d/src/lib.bats"
}
reject() { # <name> <datatype> <body>
  lib 'closed-cases = true' "$3"
  if (cd "$d" && "$BATS" check) > "$d/log" 2>&1; then
    echo "FAIL $1: accepted"; exit 1
  fi
  grep -qF "a wildcard matches the closed datatype '$2'" "$d/log" ||
    { echo "FAIL $1: rejected, but not for the datatype $2"; grep error "$d/log" | head -3; exit 1; }
  echo "ok reject $1"
}
accept() { # <name> <closed-cases line> <body>
  lib "$2" "$3"
  (cd "$d" && "$BATS" check) > "$d/log" 2>&1 ||
    { echo "FAIL $1: rejected"; grep error "$d/log" | head -3; exit 1; }
  echo "ok accept $1"
}
shell='datatype shell = Bash | Zsh | Fish
#pub fn name_length (): int'
outcome='datatype reason = NotFound | Denied
datavtype outcome = Done of () | Failed of reason
#pub fn code (): int'

reject arm shell "$shell
fn length_of (s: shell): int = case+ s of Bash() => 4 | _ => 3
implement name_length () = length_of(Fish())"
reject field reason "$outcome
fn code_of (o: outcome): int = case+ o of ~Done() => 0 | ~Failed(_) => 1
implement code () = code_of(Failed(Denied()))"
reject tuple shell "$shell
fn same (a: shell, b: shell): bool = case+ (a, b) of (Bash(), Bash()) => true | (_, _) => false
implement name_length () = if same(Bash(), Zsh()) then 1 else 2"
reject guarded shell "$shell
fn length_of (s: shell, long: bool): int = case+ s of
  | Bash() => 4
  | _ when long => 3
  | Zsh() => 3
  | Fish() => 4
implement name_length () = length_of(Fish(), true)"

# a datatype declared in another module of the package
n=$((n + 1)); d=$TMP/p$n
mkdir -p "$d/src"
printf '[package]\nname = "cc%s"\nkind = "lib"\nunsafe = false\nclosed-cases = true\n' "$n" > "$d/bats.toml"
printf '#include "share/atspre_staload.hats"\n#pub datatype shell = Bash | Zsh | Fish\n' > "$d/src/shells.bats"
printf '#include "share/atspre_staload.hats"\nstaload "shells.sats"\n#pub fn name_length (): int\nimplement name_length () = case+ Fish() of\n  | Bash() => 4\n  | _ => 3\n' > "$d/src/lib.bats"
if (cd "$d" && "$BATS" check) > "$d/log" 2>&1; then echo "FAIL module: accepted"; exit 1; fi
grep -qF "a wildcard matches the closed datatype 'shell'" "$d/log" ||
  { echo "FAIL module: rejected, but not for shell"; grep error "$d/log" | head -3; exit 1; }
grep -qF "lib.bats:6:" "$d/log" || { echo "FAIL module: the error is not at the _"; cat "$d/log"; exit 1; }
echo "ok reject module"

accept open-type 'closed-cases = true' '#pub fn sign (x: int): int
implement sign (x) = case+ x of 0 => 0 | _ => 1'
accept int-field 'closed-cases = true' 'datavtype box = Box of int
#pub fn opened (): int
fn open_box (b: box): int = case+ b of ~Box(_) => 1
implement opened () = open_box(Box(3))'
accept many-fields 'closed-cases = true' "$outcome

datavtype entry = Entry of (reason, int)
fn count_of (e: entry): int = case+ e of ~Entry(_, w) => w
implement code () = count_of(Entry(Denied(), 1))"
accept every-name 'closed-cases = true' "$outcome
fn code_of (o: outcome): int = case+ o of ~Done() => 0 | ~Failed(NotFound()) => 1 | ~Failed(Denied()) => 2
(* case+ o of ~Done() => 0 | _ => 1 *)
fn said (): string = \"case+ s of Bash() => 4 | _ => 3\"
implement code () = code_of(Failed(Denied()))"
accept not-asked '' "$shell
fn length_of (s: shell): int = case+ s of Bash() => 4 | _ => 3
implement name_length () = length_of(Fish())"
accept asked-false 'closed-cases = false' "$shell
fn length_of (s: shell): int = case+ s of Bash() => 4 | _ => 3
implement name_length () = length_of(Fish())"
echo "closed-cases: ok"
