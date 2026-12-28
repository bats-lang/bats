(* wasm-malloc-refused -- a request the wasm runtime's malloc cannot have is refused, and nothing else changes
   (bats#814). memory.grow answers -1 at the module's limit (256 MiB); malloc then zeroed the memory from address 0,
   the program's own data and the allocator's state with it, and the next call gave a block at address 8.
   Each path of malloc has two tests: blocks are taken until one is refused, then a value the program made
   at its start is still there, or the same request is refused again. The paths are its buckets, the largest 1 MiB
   (alloc_checked), and the sizes over them, here 4 MiB (arena_create_class).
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

$UNITTEST.run(wasm) begin

(* Made at the program's start. Where it lies is in the program's data, at the start of the memory *)
val kept_cell = ref<int>(MARK)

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

(* The bucket path. 256 blocks and their headers do not fit in 256 MiB, so one is refused *)
fn test_refused_block_leaves_memory (): bool = let
  val @(refused, taken) = take_blocks(256, blocks_end())
  val same = !kept_cell = MARK
  val () = give_blocks(taken)
in refused && same end

fn test_refused_block_is_refused_again (): bool = let
  val @(refused, taken) = take_blocks(256, blocks_end())
  val @(again, all_taken) = take_blocks(1, taken)
  val () = give_blocks(all_taken)
in refused && again end

(* The path over the buckets. 64 arenas and their headers do not fit in 256 MiB, so one is refused *)
fn test_refused_arena_leaves_memory (): bool = let
  val @(refused, taken) = take_arenas(64, arenas_end())
  val same = !kept_cell = MARK
  val () = give_arenas(taken)
in refused && same end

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
