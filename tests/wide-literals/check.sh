#!/bin/sh
# bats check refuses an integer literal of 2 to the 29 (536870912) or more where the constraint solver
# reads it, in a constraint, a quantifier, a dataprop, a prfun, a stadef, a datatype, a datavtype, a
# typedef or a vtypedef, and a #define of one used there, naming the line and column; 2 to the 29 minus 1
# is accepted, and so is the same number as a run-time value (no marker), in a comment, in a string and
# as a #define used at run time (keyword: wide literal).
# usage: tests/wide-literals/check.sh <bats-binary>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
n=0
lib() { # <body>
  n=$((n + 1)); d=$TMP/p$n
  mkdir -p "$d/src"
  printf '[package]\nname = "wl%s"\nkind = "lib"\nunsafe = false\n' "$n" > "$d/bats.toml"
  printf '#include "share/atspre_staload.hats"\n%s\n' "$1" > "$d/src/lib.bats"
}
reject() { # <name> <message start> <line:column> <body>
  lib "$4"
  if (cd "$d" && "$BATS" check) > "$d/log" 2>&1; then
    echo "FAIL $1: accepted"; exit 1
  fi
  grep -qF "error: $2" "$d/log" ||
    { echo "FAIL $1: rejected, but not for the literal"; grep error "$d/log" | head -3; exit 1; }
  grep -qF " --> lib.bats:$3" "$d/log" ||
    { echo "FAIL $1: rejected, but not at lib.bats:$3"; grep -- '-->' "$d/log" | head -3; exit 1; }
  echo "ok reject $1"
}
accept() { # <name> <body>
  lib "$2"
  (cd "$d" && "$BATS" check) > "$d/log" 2>&1 ||
    { echo "FAIL $1: rejected"; grep error "$d/log" | head -3; exit 1; }
  echo "ok accept $1"
}
literal="'536870912' is an integer literal of 2 to the 29 or more in a static position"

# 2 to the 29 where the solver reads it
reject constraint "$literal" 2:25 'fn narrow {n:int | n <= 536870912} (x: int n): int n = x'
reject dataprop "$literal" 3:14 'dataprop below_p(n:int) =
  | below_mk(536870912)'
reject prfun "$literal" 2:27 'prfun widen {n:nat | n <= 536870912} .<n>. (): void = ()'
reject stadef "$literal" 2:17 'stadef wide_n = 536870912'
reject existential "$literal" 2:27 'fn zero (): [n:int | n <= 536870912] int n = 0'
reject hexadecimal "'0x20000000' is an integer literal of 2 to the 29 or more in a static position" 2:25 \
  'fn narrow {n:int | n <= 0x20000000} (x: int n): int n = x'
reject named "'WIDE_MAX' is a constant of 2 to the 29 or more, used in a static position" 3:25 \
  '#define WIDE_MAX 536870912
fn narrow {n:int | n <= WIDE_MAX} (x: int n): int n = x'
# a type declaration is static throughout: its indices are read by the solver
reject datatype "$literal" 2:32 'datatype big_t(int) = | big_mk(536870912) of ()'
reject datavtype "$literal" 2:33 'datavtype big_v(int) = | big_vk(536870912) of ()'
reject typedef "$literal" 2:19 'typedef big = int(536870912)'
reject vtypedef "$literal" 2:24 'vtypedef big_v = @(int(536870912), int)'

# every one is named, in the order of the file
reject several "'1073741824' is an integer literal of 2 to the 29 or more in a static position" 2:24 \
  'fn first {n:int | n <= 1073741824} (x: int n): int n = x
fn second {n:int | n <= 2147483647} (x: int n): int n = x'
grep -qF " --> lib.bats:3:25" "$d/log" || { echo "FAIL several: the second literal is not named"; exit 1; }

# 2 to the 29 minus 1 in the same places
accept constraint-below 'fn narrow {n:int | n <= 536870911} (x: int n): int n = x'
accept dataprop-below 'dataprop below_p(n:int) =
  | below_mk(536870911)'
accept prfun-below 'prfun widen {n:nat | n <= 536870911} .<n>. (): void = ()'
accept stadef-below 'stadef wide_n = 536870911'
accept existential-below 'fn zero (): [n:int | n <= 536870911] int n = 0'
accept hexadecimal-below 'fn narrow {n:int | n <= 0x1fffffff} (x: int n): int n = x'
accept named-below '#define WIDE_MAX 536870911
fn narrow {n:int | n <= WIDE_MAX} (x: int n): int n = x'
accept datatype-below 'datatype big_t(int) = | big_mk(536870911) of ()'
accept datavtype-below 'datavtype big_v(int) = | big_vk(536870911) of ()'
accept typedef-below 'typedef big = int(536870911)'
accept vtypedef-below 'vtypedef big_v = @(int(536870911), int)'

# the number as a run-time value, with no marker; a #define used at run time
accept run-time 'fn limit (): int = 1073741824
fn over (n: int): bool = n >= 2147483647
#define WIDE_RUN 1073741824
fn cap (): int = WIDE_RUN'

# the number in a comment, inside a group, and in a string
accept comment-and-string '(* n <= 1073741824 *)
fn narrow {n:int (* 1073741824 *) | n <= 5} (x: int n): int n = x
fn text (): string = "{n:int | n <= 1073741824}"'
echo "wide-literals: ok"
