staload A = "array/src/lib.sats"
staload B = "builder/src/lib.sats"
staload F = "file/src/lib.sats"
staload L = "list/src/lib.sats"
staload P = "process/src/lib.sats"
staload R = "result/src/lib.sats"












staload "helpers.sats"






datavtype check_outcome =
  | CheckEnded of (int)
  | CheckPastTime of (int)
  | CheckPastOutput of (int)
  | CheckNotStarted of ()
  | CheckLost of ()






































































































fn check_bounded
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}{sn:nat}{s:nat | s <= 86400}{b:nat}
  (nul: $P.NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs), argv: $L.listv($P.arg_entry),
   log: string sn, seconds: int s, output_bytes: int b): check_outcome

































fn check_bound_fixture {n:nat}{s:nat | s <= 86400}{b:nat}
  (script: string n, seconds: int s, output_bytes: int b): check_outcome















fn check_bound_status {n:nat} (script: string n): int








