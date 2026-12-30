staload A = "array/src/lib.sats"
staload AR = "arith/src/lib.sats"
staload B = "builder/src/lib.sats"
staload L = "list/src/lib.sats"
staload R = "result/src/lib.sats"
staload F = "file/src/lib.sats"






























datavtype child =
  | child_mk of (int)


datavtype pipe_end(b:bool) =
  | pipe_fd(true) of ($F.fd)
  | pipe_none(false) of ()






datavtype stream_config(b:bool) =
  | pipe_new(true) of ()
  | inherit_fd(false) of ($F.fd)
  | dev_null(false) of ()
  | inherit(false) of ()


datavtype spawn_pipes(sin:bool, sout:bool, serr:bool) =
  | spawn_pipes_mk(sin, sout, serr) of (
      child,
      pipe_end(sin),
      pipe_end(sout),
      pipe_end(serr)
    )





datavtype unreaped_child =
  | {p:pos} unreaped_child_mk of (int p)


datavtype spawned(sin:bool, sout:bool, serr:bool) =
  | spawned_mk(sin, sout, serr) of (
      unreaped_child,
      pipe_end(sin),
      pipe_end(sout),
      pipe_end(serr)
    )







datavtype spawn_outcome(sin:bool, sout:bool, serr:bool) =
  | spawn_started(sin, sout, serr) of (spawn_pipes(sin, sout, serr))
  | spawn_failed(sin, sout, serr) of (int)
  | spawn_directory_failed(sin, sout, serr) of (int)


stadef ARG_ENTRY_MAX = 524288





stadef ARG_TOTAL_MAX = 524287






vtypedef arg_entry =
  [l:agz][cap:pos][n:nat | n <= cap; cap <= ARG_ENTRY_MAX]
  @($A.arr(byte, l, cap), int n)







dataprop NUL_AT($A.cells, int, int) =
  | {cs:$A.cells}{n:nat}{k:nat | k < n}
    NUL_mk(cs, n, k) of ($A.CLEN(cs, n), $A.NTH(cs, k, 0))











datavtype child_outcome =
  | child_exited of (int)
  | child_signaled of (int)
  | child_wait_failed of (int)
  | child_wait_unexpected of (int)


datavtype child_poll =
  | child_running of ()
  | child_ended of (child_outcome)


fn child_wait_outcome(c: child): child_outcome



fn child_try_wait_outcome(c: !child): child_poll



datatype signal_name =
  | signal_hangup of ()
  | signal_interrupt of ()
  | signal_quit of ()
  | signal_kill of ()
  | signal_terminate of ()
  | signal_user1 of ()
  | signal_user2 of ()
  | signal_stop of ()
  | signal_continue of ()





datavtype signal_outcome =
  | signal_sent of ()
  | signal_no_process of ()
  | signal_not_permitted of ()
  | signal_unexpected of (int)





fn child_signal(c: !unreaped_child, s: signal_name): signal_outcome



datavtype unreaped_poll =
  | unreaped_running of (unreaped_child)
  | unreaped_ended of (child_outcome)



fn unreaped_wait(c: unreaped_child): child_outcome



fn unreaped_try_wait(c: unreaped_child): unreaped_poll


fn unreaped_pid(c: !unreaped_child): [p:pos] int p



fn pid_signal {p:pos} (pid: int p, s: signal_name): signal_outcome


fn child_wait(c: child): $R.result(int, int)


fn child_try_wait(c: !child): $R.option(int)

fn child_pid(c: !child): int

fn pipe_end_close {b:bool} (p: pipe_end(b)): void



fn os_error_text {l:agz}{n:pos}
  (code: int, buf: !$A.arr(byte, l, n), max: int n): [k:nat | k <= n] int k










fn spawn
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}
  (path: !$A.borrow(byte, lp, 524288),
   argv: $L.listv(arg_entry),
   envp: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)






fn spawn_inherit_env_with
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}
  (path: !$A.borrow(byte, lp, 524288),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)





fn spawn_inherit_env
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}
  (path: !$A.borrow(byte, lp, 524288),
   argv: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)




fn path_of_string_proved {sn:nat | sn < $B.BUILDER_CAP} (s: string sn)
  : [l:agz][n:pos][cs:$A.cells][k:nat | k < n]
    (NUL_AT(cs, n, k) | $A.barr(l, n, cs))








fn path_of_builder_proved {bn:nat | bn <= $B.BUILDER_CAP} (b: $B.builder(bn))
  : [l:agz][cs:$A.cells] (NUL_AT(cs, bn + 1, bn) | $A.barr(l, bn + 1, cs), int bn)






fn spawn_proved
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   envp: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)



fn spawn_inherit_env_with_proved
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)


fn spawn_inherit_env_proved
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)


fn spawn_unreaped
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   envp: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawned(sin, sout, serr), int)



fn spawn_inherit_env_with_unreaped
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawned(sin, sout, serr), int)



fn spawn_inherit_env_unreaped
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawned(sin, sout, serr), int)





fn spawn_inherit_env_with_address_limit
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}{bytes:pos}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   address_limit_bytes: int bytes,
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)






fn spawn_inherit_env_with_file_size_limit
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}{bytes:nat}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   file_size_limit_bytes: int bytes,
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int)






fn spawn_in_directory_proved
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  {ld:agz}{nd:pos}{ds:$A.cells}{kd:nat | kd < nd}
  (nul: NUL_AT(cs, np, k), directory_nul: NUL_AT(ds, nd, kd) |
   path: !$A.cborrow(lp, np, cs),
   directory: !$A.cborrow(ld, nd, ds),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : spawn_outcome(sin, sout, serr)










fn spawn_with_opened_path
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  {lo:agz}{no:pos}{os:$A.cells}{ko:nat | ko < no}{fd:nat | fd <= 2}
  (nul: NUL_AT(cs, np, k), open_nul: NUL_AT(os, no, ko) |
   path: !$A.cborrow(lp, np, cs),
   open_path: !$A.cborrow(lo, no, os),
   open_fd: int fd,
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawned(sin, sout, serr), int)


fn exec_inherit_env_with
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry))
  : [e:pos] int e



















































































































































































































































































































































































































































































































































































datavtype monotonic_reading =
  | {ns:nat | ns < 1000000000} monotonic_at of (llint, int ns)
  | monotonic_failed of (int)
  | monotonic_unexpected of (llint, llint)




datavtype wall_reading =
  | {ns:nat | ns < 1000000000} wall_at of (llint, int ns)
  | wall_failed of (int)
  | wall_unexpected of (llint, llint)



datavtype clock_wait_outcome =
  | clock_waited of ()
  | clock_wait_failed of (int)


fn monotonic_now(): monotonic_reading


fn wall_now(): wall_reading



fn clock_wait {s:nat}{ns:nat | ns < 1000000000}
  (seconds: int s, nanoseconds: int ns): clock_wait_outcome












































datavtype run_end =
  | run_not_started of (int)
  | run_exited of (int)
  | run_signaled of (int)
  | run_wait_failed of (int)
  | run_wait_unexpected of (int)
  | run_output_failed of (int)
  | run_output_too_long of ()
  | run_output_unexpected of (int)



datavtype run_failure =
  | run_failure_mk of ($B.sized_rope, run_end, $B.sized_rope)










fn run_or_fail {sn:nat | sn < $B.BUILDER_CAP}
  (program: string sn, arguments: $L.listv(arg_entry)): $R.result($B.sized_rope, run_failure)




fn run_failure_message (f: run_failure): $B.sized_rope





datavtype run_failure_with_output =
  | run_failure_with_output_mk of ($B.sized_rope, run_end, $B.sized_rope, $B.sized_rope)








fn run_or_fail_keeping_output {sn:nat | sn < $B.BUILDER_CAP}
  (program: string sn, arguments: $L.listv(arg_entry)): $R.result($B.sized_rope, run_failure_with_output)




fn run_failure_with_output_message (f: run_failure_with_output): $B.sized_rope



datavtype run_exit =
  | run_exit_mk of (int, $B.sized_rope, $B.sized_rope)












fn run_status {sn:nat | sn < $B.BUILDER_CAP}
  (program: string sn, arguments: $L.listv(arg_entry)): $R.result(run_exit, run_failure)


fn run_exit_free (e: run_exit): void







datavtype run_directory_end =
  | run_directory_not_entered of (int)
  | run_directory_ended of (run_end)



datavtype run_directory_failure =
  | run_directory_failure_mk of ($B.sized_rope, $B.sized_rope, run_directory_end, $B.sized_rope)











fn run_or_fail_in_directory {sn:nat | sn < $B.BUILDER_CAP}{sd:nat | sd < $B.BUILDER_CAP}
  (program: string sn, directory: string sd, arguments: $L.listv(arg_entry))
  : $R.result($B.sized_rope, run_directory_failure)





fn run_directory_failure_message (f: run_directory_failure): $B.sized_rope




datavtype run_directory_failure_with_output =
  | run_directory_failure_with_output_mk of
    ($B.sized_rope, $B.sized_rope, run_directory_end, $B.sized_rope, $B.sized_rope)




fn run_or_fail_in_directory_keeping_output {sn:nat | sn < $B.BUILDER_CAP}{sd:nat | sd < $B.BUILDER_CAP}
  (program: string sn, directory: string sd, arguments: $L.listv(arg_entry))
  : $R.result($B.sized_rope, run_directory_failure_with_output)



fn run_directory_failure_with_output_message (f: run_directory_failure_with_output): $B.sized_rope










fn run_or_fail_in_directory_proved
  {sn:nat | sn < $B.BUILDER_CAP}
  {ld:agz}{nd:pos}{ds:$A.cells}{kd:nat | kd < nd}
  (directory_nul: NUL_AT(ds, nd, kd) |
   program: string sn, directory: !$A.cborrow(ld, nd, ds), directory_size: int nd,
   arguments: $L.listv(arg_entry))
  : $R.result($B.sized_rope, run_directory_failure)



fn run_or_fail_in_directory_keeping_output_proved
  {sn:nat | sn < $B.BUILDER_CAP}
  {ld:agz}{nd:pos}{ds:$A.cells}{kd:nat | kd < nd}
  (directory_nul: NUL_AT(ds, nd, kd) |
   program: string sn, directory: !$A.cborrow(ld, nd, ds), directory_size: int nd,
   arguments: $L.listv(arg_entry))
  : $R.result($B.sized_rope, run_directory_failure_with_output)




fn run_status_in_directory_proved
  {sn:nat | sn < $B.BUILDER_CAP}
  {ld:agz}{nd:pos}{ds:$A.cells}{kd:nat | kd < nd}
  (directory_nul: NUL_AT(ds, nd, kd) |
   program: string sn, directory: !$A.cborrow(ld, nd, ds), directory_size: int nd,
   arguments: $L.listv(arg_entry))
  : $R.result(run_exit, run_directory_failure)








































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































