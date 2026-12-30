(* wasm-malloc-refused -- a request the wasm runtime's malloc cannot have is refused, and nothing else changes
   (bats#814). memory.grow answers -1 at the module's limit (256 MiB); malloc then zeroed the memory from address 0,
   the program's own data and the allocator's state with it, and the next call gave a block at address 8.
   Each path of malloc has two tests: no byte below the heap differs after a refused request (the module's data, the
   allocator's state and the stack), and after a refusal the same request is refused again. The paths are its buckets,
   the largest 1 MiB, and the sizes over them, whose list of freed blocks holds one too small.
   Unsafe for its C alone: no bats type names the bytes below the heap.
   Run by tests/wasm-memory-grow/check.sh with bats test --only wasm. *)
#include "share/atspre_staload.hats"

#use array as A

#pub stadef MARKED = 64
#define MARKED_BYTES 64
#define MARK 7

#pub stadef BLOCK = 1048576
#define BLOCK_BYTES 1048576

(* The blocks taken, to be given back *)
#pub datavtype blocks(count:int) =
  | blocks_end(0) of ()
  | {l:agz}{count:nat} blocks_more(count + 1) of ($A.arr(byte, l, BLOCK), blocks(count))

#pub datavtype arenas(count:int) =
  | arenas_end(0) of ()
  | {l:agz}{count:nat} arenas_more(count + 1) of ($A.arena(byte, l, 4194304, 0, 0), arenas(count))

#target wasm begin
$UNSAFE begin
%{
extern unsigned char __heap_base;
#define REFUSED_HOLD 241172480 /* 230 MiB of the 256: few blocks are left to take */
#define REFUSED_BLOCKS 64
/* Takes blocks of request bytes until one is refused. How many bytes below the heap differ from just before
   that request; -1 when none was refused or there was no room for the copy. The held block lies first in the
   heap, so the copy after it is past what a wipe from address 0 reaches. */
static int refused_changes(int request) {
  volatile unsigned int start = 0;
  volatile unsigned char *low = (volatile unsigned char *)start;
  int size = (int)&__heap_base, count = 0, changed = -1, i;
  void *held = malloc(REFUSED_HOLD);
  unsigned char *copy = (unsigned char *)malloc(size);
  void *taken[REFUSED_BLOCKS];
  if (held && copy) {
    free(malloc(1572864)); /* too small for the request over the buckets, so its search passes a freed block */
    while (count < REFUSED_BLOCKS) {
      for (i = 0; i < size; i++) copy[i] = low[i];
      void *block = malloc(request);
      if (!block) {
        changed = 0;
        for (i = 0; i < size; i++) changed += copy[i] != low[i];
        break;
      }
      taken[count++] = block;
    }
    if (changed <= 0) while (count > 0) free(taken[--count]);
  }
  free(copy);
  free(held);
  return changed;
}
%}
extern fun refused_changes (request: int): int = "mac#refused_changes"
end
end

$UNITTEST.run(wasm) begin

fun mark_from {l:agz}{i:nat | i <= MARKED} .<MARKED - i>. (kept: !$A.arr(byte, l, MARKED), i: int i): void =
  if i >= MARKED_BYTES then ()
  else let
    val () = $A.set<byte>(kept, i, $A.int2byte(MARK))
  in mark_from(kept, i + 1) end

(* Every byte of kept from i on is value *)
fun all_from {l:agz}{n:pos}{i:nat | i <= n} .<n - i>. (kept: !$A.arr(byte, l, n), n: int n, i: int i, value: int): bool =
  if i >= n then true
  else if byte2int0($A.get<byte>(kept, i)) = value then all_from(kept, n, i + 1, value)
  else false

(* Takes blocks of 1 MiB until one is refused; false when none of limit was *)
fun take_blocks {limit,count:nat} .<limit>.
  (limit: int limit, taken: blocks(count)): [total:nat] @(bool, blocks(total)) =
  if limit <= 0 then @(false, taken)
  else (case+ $A.alloc_checked<byte>(BLOCK_BYTES) of
    | ~$A.alloc_none() => @(true, taken)
    | ~$A.alloc_some(block) => take_blocks(limit - 1, blocks_more(block, taken)))

fun give_blocks {count:nat} .<count>. (taken: blocks(count)): void =
  case+ taken of
  | ~blocks_end() => ()
  | ~blocks_more(block, rest) => let
      val () = $A.free<byte>(block)
    in give_blocks(rest) end

(* Takes arenas of 4 MiB until one is refused; false when none of limit was *)
fun take_arenas {limit,count:nat} .<limit>.
  (limit: int limit, taken: arenas(count)): [total:nat] @(bool, arenas(total)) =
  if limit <= 0 then @(false, taken)
  else (case+ $A.arena_create_class<byte>($A.Arena4MiB() | 4194304) of
    | ~$A.arena_none() => @(true, taken)
    | ~$A.arena_some(arena) => take_arenas(limit - 1, arenas_more(arena, taken)))

fun give_arenas {count:nat} .<count>. (taken: arenas(count)): void =
  case+ taken of
  | ~arenas_end() => ()
  | ~arenas_more(arena, rest) => let
      val () = $A.arena_destroy<byte>(arena)
    in give_arenas(rest) end

(* The number of bytes that changed is printed when it is not 0: on a wipe the words of a message are gone too *)
fn nothing_changed (request: int): bool = let
  val changed = refused_changes(request)
  val () = if changed != 0 then println! (changed)
in changed = 0 end

(* These two run first: they need the heap not yet cut into the blocks of the others *)
fn test_refused_block_changes_no_byte (): bool = nothing_changed(1048576)

fn test_refused_large_changes_no_byte (): bool = nothing_changed(5242880)

(* 256 blocks and their headers do not fit in 256 MiB, so one is refused *)
fn test_refused_block_is_refused_again (): bool = let
  val @(refused, taken) = take_blocks(256, blocks_end())
  val @(again, all_taken) = take_blocks(1, taken)
  val () = give_blocks(all_taken)
in refused && again end

(* Over the buckets: 64 arenas and their headers do not fit in 256 MiB, so one is refused *)
fn test_refused_arena_is_refused_again (): bool = let
  val @(refused, taken) = take_arenas(64, arenas_end())
  val @(again, all_taken) = take_arenas(1, taken)
  val () = give_arenas(all_taken)
in refused && again end

(* Control: a block given back and taken again is zeroed, as before *)
fn test_block_taken_again_is_zero (): bool = let
  val first = $A.alloc<byte>(MARKED_BYTES)
  val () = mark_from(first, 0)
  val () = $A.free<byte>(first)
  val second = $A.alloc<byte>(MARKED_BYTES)
  val zero = all_from(second, MARKED_BYTES, 0, 0)
  val () = $A.free<byte>(second)
in zero end

end
