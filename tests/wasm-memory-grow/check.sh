#!/bin/sh
# The wasm runtime's allocator grows the memory when the heap passes its
# end. A wasm page is 65536 bytes; with 524288 taken for it, the
# allocator thought the memory 8 times as large as it is, never grew it,
# and the first write past the initial 16 MiB trapped. main0 allocates
# 40 blocks of 1 MiB, keeps them all, writes the last byte of each, and
# reports the sum of those bytes read back.
# usage: tests/wasm-memory-grow/check.sh <bats-binary> <repository-dir>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=$(cd "$2" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
. "$(dirname "$0")/../keep-on-fail.sh"
mkdir -p "$TMP/p/src/bin"
printf '[package]\nname = "wm"\nkind = "bin"\nunsafe = true\n' > "$TMP/p/bats.toml"
cat > "$TMP/p/src/bin/web.bats" <<'BATS'
#target wasm binary

#include "share/atspre_staload.hats"

$UNSAFE begin
%{
__attribute__((import_module("env"), import_name("report")))
extern void web_report(int);
static int grow_sum(void) {
  unsigned char *blocks[40];
  int i, sum = 0;
  for (i = 0; i < 40; i++) {
    blocks[i] = (unsigned char *)malloc(1048576);
    if (!blocks[i]) return -1;
    blocks[i][1048575] = (unsigned char)(i + 1);
  }
  for (i = 0; i < 40; i++) sum += blocks[i][1048575];
  for (i = 0; i < 40; i++) free(blocks[i]);
  return sum;
}
%}
extern fun report (v: int): void = "mac#web_report"
extern fun grow_sum (): int = "mac#grow_sum"
end

implement main0 () = report(grow_sum())
BATS
cd "$TMP/p"
"$BATS" build --only debug > out 2> err || { echo "FAIL: build"; cat err out; exit 1; }
cat > run.mjs <<'JS'
import { readFileSync } from "node:fs";
const mod = new WebAssembly.Module(readFileSync("dist/debug/web.wasm"));
let seen = null;
const env = { report: (v) => { seen = v; } };
const { exports } = new WebAssembly.Instance(mod, { env });
exports.bats_dynload();
try { exports.mainats_0_void(); }
catch (e) { console.log("FAIL: " + e.message); process.exit(1); }
if (seen !== 820) { console.log("FAIL: the sum is " + seen + ", not 820"); process.exit(1); }
JS
node run.mjs
echo "wasm-memory-grow: ok"

# wasm-malloc-refused (bats#814): tests/wasm-malloc-refused, a package whose tests are bats, run in a copy by bats test.
# Shell, because fixture-shards runs a group by its check.sh, and check.yml is a copy of repository-prototype's check-bats.yml template
cp -R "$HERE/../wasm-malloc-refused" "$TMP/refused"
cd "$TMP/refused"
"$BATS" test --only wasm --repository "$REPO" || { echo "FAIL: a refused malloc changed something"; exit 1; }
echo "wasm-malloc-refused: ok"

# bats_alloc (bats#816): a constructor allocated when the memory is full. ATS_MALLOC is bats_alloc, which in wasm was a bare
# malloc, so the NULL of a refused allocation was written through (the constructor's fields land near address 0, in the
# program's own data). The native runtime exits there (bats#510): the wasm one must stop too, through bats_host_exit.
# main0 takes all the memory it can, then allocates a constructor of two ints, then reports how many bytes below the heap
# differ from before. A run that reaches the report did not stop: it fails (and says how many bytes were written).
# The run must stop through bats_host_exit with code 1 after one print of 20 bytes ("bats: out of memory\n"); the host's print reads no memory, so the message content is not asserted.
mkdir -p "$TMP/q/src/bin"
printf '[package]\nname = "wa"\nkind = "bin"\nunsafe = true\n' > "$TMP/q/bats.toml"
cat > "$TMP/q/src/bin/web.bats" <<'BATS'
#target wasm binary

#include "share/atspre_staload.hats"

$UNSAFE begin
%{
__attribute__((import_module("env"), import_name("report")))
extern void web_report(int);
extern unsigned char __heap_base;
static volatile unsigned int alloc_start = 0;
static unsigned char *alloc_copy;
static int alloc_size;
/* Copies the bytes below the heap, then takes every block the memory can still give, 1 MiB down to 16 bytes. */
static void alloc_fill(void) {
  volatile unsigned char *low = (volatile unsigned char *)alloc_start;
  int sizes[4] = {1048576, 65536, 1024, 16}, s, i;
  alloc_size = (int)&__heap_base;
  alloc_copy = (unsigned char *)malloc(alloc_size);
  if (!alloc_copy) { web_report(-1); return; }
  for (s = 0; s < 4; s++) while (malloc(sizes[s])) { }
  for (i = 0; i < alloc_size; i++) alloc_copy[i] = low[i];
}
/* Reached only when the constructor's allocation did not stop the program. */
static void alloc_report(void) {
  volatile unsigned char *low = (volatile unsigned char *)alloc_start;
  int i, changed = 0;
  for (i = 0; i < alloc_size; i++) changed += alloc_copy[i] != low[i];
  web_report(changed);
}
%}
extern fun alloc_fill (): void = "mac#alloc_fill"
extern fun alloc_report (): void = "mac#alloc_report"
end

datavtype cell = cell_mk of (int, int)

implement main0 () = let
  val () = alloc_fill ()
  val c = cell_mk (1515870810, 1515870810)
  val () = alloc_report ()
in
  case+ c of ~cell_mk (_, _) => ()
end
BATS
cd "$TMP/q"
"$BATS" build --only debug > out 2> err || { echo "FAIL: build"; cat err out; exit 1; }
cat > run.mjs <<'JS'
import { readFileSync } from "node:fs";
const mod = new WebAssembly.Module(readFileSync("dist/debug/web.wasm"));
let seen = null, stopped = false, said = "", exitCode = null;
const env = {
  report: (v) => { seen = v; },
  bats_host_print: (p, n) => { said += "[" + n + " bytes] "; },
  bats_host_exit: (code) => { stopped = true; exitCode = code; throw new Error("exit " + code); },
};
const { exports } = new WebAssembly.Instance(mod, { env });
exports.bats_dynload();
try { exports.mainats_0_void(); }
catch (e) { if (!stopped) { console.log("FAIL: " + e.message); process.exit(1); } }
if (!stopped) { console.log("FAIL: the program went on after a refused allocation, " + seen + " bytes below the heap changed"); process.exit(1); }
if (exitCode !== 1) { console.log("FAIL: stopped with code " + exitCode + ", not 1"); process.exit(1); }
if (said !== "[20 bytes] ") { console.log("FAIL: printed " + said + "before it stopped, not one message of 20 bytes"); process.exit(1); }
if (seen !== null) { console.log("FAIL: reported " + seen + " before it stopped"); process.exit(1); }
JS
node run.mjs
echo "wasm-bats-alloc-refused: ok"
