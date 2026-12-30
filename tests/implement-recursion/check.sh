#!/bin/sh
# An implement's body is not checked for termination (a metric cannot be
# given to a .sats declaration), so bats check and bats build reject an
# implement on a call cycle: one that calls itself, through other
# implements, through a local fn, or in a dependency; a shared one
# (#pub implement) as any other. Recursion in a
# fun with a metric, a call through a qualified name, and a name in a
# string or a comment are not calls.
#
# usage: tests/implement-recursion/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
HERE=$(cd "$(dirname "$0")" && pwd)
. "$(dirname "$0")/../keep-on-fail.sh"
p=$TMP/p
mkdir -p "$p/src/bin" "$p/bats_modules/dep/src"
printf '[package]\nname = "ir"\nkind = "bin"\n' > "$p/bats.toml"
printf '[package]\nname = "dep"\nkind = "lib"\n' > "$p/bats_modules/dep/bats.toml"
cat > "$p/src/self.bats" <<'X'
#pub fn down (n: int): int

implement down (n) = if n > 0 then down(n - 1) else 0
X
cat > "$p/src/ping.bats" <<'X'
#pub fn ping (n: int): int

implement ping (n) = if n > 0 then pong(n - 1) else 0
X
cat > "$p/src/pong.bats" <<'X'
staload "./ping.sats"

#pub fn pong (n: int): int

implement pong (n) = ping(n)
X
cat > "$p/src/helper.bats" <<'X'
#pub fn outer (): int

fn helper (): int = outer()

implement outer () = helper()
X
cat > "$p/src/fine.bats" <<'X'
#pub fn total (): int

fun count {n:nat} .<n>. (n: int n): int =
  if n = 0 then 0 else 1 + count(n - 1)

(* total, as a comment would name it *)
implement total () = let
  val s = "total"
in count(3) end
X
cat > "$p/bats_modules/dep/src/lib.bats" <<'X'
#pub fn spin (): int

implement spin () = spin()
X
# share-instance: a '#pub implement' (bats#660) is a definition as any implement is: one that calls itself, and one
# on a cycle whose other side is a plain implement; share_fine's calls only a fun with a metric, and neither it nor
# what comes after it is on a cycle.
cat > "$p/src/share_self.bats" <<'X'
#pub fn{a:t@ype} show (x: a, n: int): int

#pub implement show<int> (x, n) = if n > 0 then show<int>(x, n - 1) else 0
X
cat > "$p/src/share_ask.bats" <<'X'
staload "./share_reply.sats"

#pub fn{a:t@ype} ask (x: a, n: int): int

#pub implement ask<int> (x, n) = if n > 0 then reply(n - 1) else 0
X
cat > "$p/src/share_reply.bats" <<'X'
staload "./share_ask.sats"

#pub fn reply (n: int): int

implement reply (n) = ask<int>(0, n)
X
cat > "$p/src/share_fine.bats" <<'X'
#pub fn{a:t@ype} size (x: a): int

#pub fn sized (): int

#pub fun tally {n:nat} (n: int n): int

#pub implement size<int> (x) = tally(3)

implement sized () = size<int>(0)

implement tally (n) = let
  fun loop {n:nat} .<n>. (n: int n): int = if n = 0 then 0 else 1 + loop(n - 1)
in loop(n) end
X
printf 'implement main0 () = ()\n' > "$p/src/bin/m.bats"
for cmd in check build; do
  rc=0
  (cd "$p" && NO_COLOR=1 "$BATS" $cmd) > "$TMP/out" 2> "$TMP/err" || rc=$?
  [ "$rc" = 1 ] || { echo "FAIL: $cmd: rc $rc"; cat "$TMP/err"; exit 1; }
  cmp -s "$TMP/err" "$HERE/expected.txt" || { echo "FAIL: $cmd"; diff "$HERE/expected.txt" "$TMP/err"; exit 1; }
  [ ! -d "$p/build" ] || { echo "FAIL: $cmd: ran patsopt"; exit 1; }
done
echo "implement-recursion: ok"
