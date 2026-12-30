staload "./lib.sats" staload _ = "./bats_instances/lib.dats"
staload BATS_SELF = "./lib.sats"
staload "array/src/lib.dats" staload _ = "array/src/bats_instances/lib.dats"
staload "arith/src/lib.dats" staload _ = "arith/src/bats_instances/lib.dats"
staload "builder/src/lib.dats" staload _ = "builder/src/bats_instances/lib.dats"
staload "list/src/lib.dats" staload _ = "list/src/bats_instances/lib.dats"
staload "result/src/lib.dats" staload _ = "result/src/bats_instances/lib.dats"
staload "file/src/lib.dats" staload _ = "file/src/bats_instances/lib.dats"
(* process -- safe process spawning with linear child handles *)
(* Linear child must be waited on. Pipes are linear fds from file package. *)
(* Type-indexed: pipe_new in config guarantees fd in result. *)
(*
   IMPORTANT: The ONLY public spawn function is `spawn`.
   It takes byte-array borrows via listv(arg_entry).
   Do NOT add string-based wrappers, builder-based wrappers,
   or any other spawn variants. Callers build arg_entry lists
   themselves. No exceptions.
*)

#include "share/atspre_staload.hats"

staload A = "array/src/lib.sats"
staload AR = "arith/src/lib.sats"
staload B = "builder/src/lib.sats"
staload L = "list/src/lib.sats"
staload R = "result/src/lib.sats"
staload F = "file/src/lib.sats"

(* ============================================================
   C runtime (the entire unsafe surface)
   ============================================================ *)


%{#
#ifndef _PROCESS_RUNTIME_DEFINED
#define _PROCESS_RUNTIME_DEFINED
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>
#include <sys/resource.h>
#include <fcntl.h>
#include <errno.h>
#include <string.h>
#include <signal.h>
#include <spawn.h>

typedef struct {
  int pid;
  int stdin_parent_fd;
  int stdout_parent_fd;
  int stderr_parent_fd;
  int directory_failed;
} _spawn_result_t;

extern char **environ;

/* execve, or, when file has no '/', execve of each PATH entry joined
   with file in turn, as execvp does: the Rust bats ran its tools by
   name through Command. Returns only if nothing could be executed, with
   errno as execvp leaves it (POSIX, glibc): ENOENT for an empty file, and
   EACCES when any entry was denied, so the answer does not depend on
   whether the last PATH entry exists. */
static void _exec_search(const char *file, char *const argv[], char *const envp[]) {
  const char *path;
  char buf[4096];
  size_t flen = strlen(file);
  int denied = 0;
  if (flen == 0) { errno = ENOENT; return; }
  if (strchr(file, '/')) { execve(file, argv, envp); return; }
  path = getenv("PATH");
  if (!path || !*path) path = "/usr/bin:/bin";
  for (;;) {
    const char *colon = strchr(path, ':');
    size_t len = colon ? (size_t)(colon - path) : strlen(path);
    if (len == 0) {
      if (flen + 1 <= sizeof buf) {
        memcpy(buf, file, flen + 1); execve(buf, argv, envp);
        if (errno == EACCES) denied = 1;
      }
    } else if (len + 1 + flen + 1 <= sizeof buf) {
      memcpy(buf, path, len); buf[len] = '/'; memcpy(buf + len + 1, file, flen + 1);
      execve(buf, argv, envp);
      if (errno == EACCES) denied = 1;
    }
    if (!colon) break;
    path = colon + 1;
  }
  if (denied) errno = EACCES;
}

/* exec-replace: the parent environment with the extra entries added or replacing. */
static char **_merged_environ(const char **extra, int ei) {
  size_t n = 0, k = 0, j;
  int e;
  char **envv;
  while (environ[n]) n++;
  envv = (char **)malloc((n + (size_t)ei + 1) * sizeof(char *));
  if (!envv) return (char **)0;
  for (j = 0; j < n; j++) {
    size_t len = strcspn(environ[j], "=");
    int replaced = 0;
    for (e = 0; e < ei; e++)
      if (strncmp(extra[e], environ[j], len) == 0 && extra[e][len] == '=') replaced = 1;
    if (!replaced) envv[k++] = environ[j];
  }
  for (e = 0; e < ei; e++) envv[k++] = (char *)extra[e];
  envv[k] = (char *)0;
  return envv;
}

/* exec-replace: execve with the PATH search, returns only the errno on failure. */
static int _proc_exec(const char *path, const char *argv_buf, int argv_count,
                      const char *extra_buf, int extra_count) {
  int i, e;
  const char *p;
  char **envv;
  const char **argv_ptrs = (const char **)malloc(((size_t)(argv_count > 0 ? argv_count : 0) + 1) * sizeof(char *));
  const char **extra_ptrs = (const char **)malloc(((size_t)(extra_count > 0 ? extra_count : 0) + 1) * sizeof(char *));
  if (!argv_ptrs || !extra_ptrs) { free(argv_ptrs); free(extra_ptrs); return ENOMEM; }
  p = argv_buf;
  for (i = 0; i < argv_count; i++) { argv_ptrs[i] = p; p += strlen(p) + 1; }
  argv_ptrs[argv_count] = (const char *)0;
  p = extra_buf;
  for (i = 0; i < extra_count; i++) { extra_ptrs[i] = p; p += strlen(p) + 1; }
  extra_ptrs[extra_count] = (const char *)0;
  envv = _merged_environ(extra_ptrs, extra_count);
  if (!envv) { free(argv_ptrs); free(extra_ptrs); return ENOMEM; }
  _exec_search(path, (char *const *)argv_ptrs, envv);
  e = errno;
  free(envv); free(argv_ptrs); free(extra_ptrs);
  return e > 0 ? e : 1;
}

/* Global to pass result back (avoids returning struct by value issues) */
static _spawn_result_t _spawn_res;

/* address-limit: RLIMIT_AS, soft and hard, as ulimit -v sets both; 0 or -1 with errno. */
static int _set_address_limit(int bytes) {
  struct rlimit rl;
  rl.rlim_cur = (rlim_t)bytes;
  rl.rlim_max = (rlim_t)bytes;
  return setrlimit(RLIMIT_AS, &rl);
}

/* spawn-open: the file action that sets one standard stream (target 0, 1 or 2)
   as the fork child does: mode 0 its end of the pipe (pipefd[0] for stdin,
   pipefd[1] for the others), both ends closed after; 1 the descriptor fd,
   closed after; 2 /dev/null; 3 as the parent has it. Returns 0 or an errno. */
static int _stream_action(posix_spawn_file_actions_t *fa, int mode, int target,
                          const int *pipefd, int fd) {
  int rc = 0;
  if (mode == 0) {
    int mine = target == 0 ? pipefd[0] : pipefd[1];
    int other = target == 0 ? pipefd[1] : pipefd[0];
    if (mine != target) {
      rc = posix_spawn_file_actions_adddup2(fa, mine, target);
      if (rc == 0) rc = posix_spawn_file_actions_addclose(fa, mine);
    }
    if (rc == 0 && other != target) rc = posix_spawn_file_actions_addclose(fa, other);
  } else if (mode == 1) {
    if (fd != target) {
      rc = posix_spawn_file_actions_adddup2(fa, fd, target);
      if (rc == 0) rc = posix_spawn_file_actions_addclose(fa, fd);
    }
  } else if (mode == 2) {
    rc = posix_spawn_file_actions_addopen(fa, target, "/dev/null",
                                          target == 0 ? O_RDONLY : O_WRONLY, 0);
  }
  return rc;
}

/* spawn-open: posix_spawnp (glibc makes the child with CLONE_VFORK, so this
   process waits, uninterruptibly, until the child has run its file actions
   and exec'd) with the streams set as _proc_spawn sets them and then
   open_path opened read-only on open_fd in the child before the exec. The
   outcome of an action or the exec is the return value, an errno or 0 with
   the pid in *pid. */
static int _spawn_opening(int *pid, const char *path,
                          char *const *argv, char *const *envv,
                          int stdin_mode, const int *stdin_pipe, int stdin_fd,
                          int stdout_mode, const int *stdout_pipe, int stdout_fd,
                          int stderr_mode, const int *stderr_pipe, int stderr_fd,
                          const char *open_path, int open_fd) {
  posix_spawn_file_actions_t fa;
  pid_t made = 0;
  int rc = posix_spawn_file_actions_init(&fa);
  if (rc != 0) return rc;
  rc = _stream_action(&fa, stdin_mode, 0, stdin_pipe, stdin_fd);
  if (rc == 0) rc = _stream_action(&fa, stdout_mode, 1, stdout_pipe, stdout_fd);
  if (rc == 0) rc = _stream_action(&fa, stderr_mode, 2, stderr_pipe, stderr_fd);
  if (rc == 0) rc = posix_spawn_file_actions_addopen(&fa, open_fd, open_path, O_RDONLY, 0);
  if (rc == 0) rc = posix_spawnp(&made, path, &fa, (const posix_spawnattr_t *)0, argv, envv);
  posix_spawn_file_actions_destroy(&fa);
  if (rc == 0) *pid = (int)made;
  return rc;
}

/* file-size-limit: RLIMIT_FSIZE, soft and hard, as ulimit -f sets both, with
   SIGXFSZ ignored first (the ignore survives exec), so a write past the limit
   fails with EFBIG and the process is not signalled; 0 or -1 with errno. */
static int _set_file_size_limit(int bytes) {
  struct rlimit rl;
  signal(SIGXFSZ, SIG_IGN);
  rl.rlim_cur = (rlim_t)bytes;
  rl.rlim_max = (rlim_t)bytes;
  return setrlimit(RLIMIT_FSIZE, &rl);
}

/* spawn-directory: dir is the child's working directory, or NULL to keep the
   parent's; a chdir that fails is reported apart from an exec that fails
   (_spawn_res.directory_failed is 1, the errno is returned as for exec).
   address-limit: address_limit < 0 is no limit; else the child's RLIMIT_AS in
   bytes, set between fork and exec (a failure is reported as an exec's is).
   file-size-limit: file_size_limit < 0 is no limit; else the child's
   RLIMIT_FSIZE in bytes with SIGXFSZ ignored, set the same way.
   spawn-open: open_path (not NULL) is opened read-only on descriptor open_fd
   (0 to 2) in the child before the exec, which then is made by posix_spawnp
   (_spawn_opening), not fork; with it dir must be NULL and address_limit and
   file_size_limit < 0 (else EINVAL), and a failed open or exec is the errno
   returned, as an exec that could not run is. */
static int _proc_spawn(
  const char *path,
  const char *dir,
  const char *argv_buf, int argv_count,
  const char *envp_buf, int envp_count,
  int stdin_mode, int stdin_fd,
  int stdout_mode, int stdout_fd,
  int stderr_mode, int stderr_fd,
  int address_limit,
  int file_size_limit,
  const char *open_path, int open_fd
) {
  /* spawn-open: a spawn by posix_spawn has no chdir and no setrlimit between
     the clone and the exec, so a directory or a limit with an opened
     path is refused (EINVAL), never ignored; no typed spawn asks for both */
  if (open_path && (dir || address_limit >= 0 || file_size_limit >= 0)) return -EINVAL;
  _spawn_res.pid = -1;
  _spawn_res.stdin_parent_fd = -1;
  _spawn_res.stdout_parent_fd = -1;
  _spawn_res.stderr_parent_fd = -1;
  _spawn_res.directory_failed = 0;

  int stdin_pipe[2] = {-1, -1};
  int stdout_pipe[2] = {-1, -1};
  int stderr_pipe[2] = {-1, -1};

  if (stdin_mode == 0) {
    if (pipe(stdin_pipe) < 0) return -(errno > 0 ? errno : 1);
  }
  if (stdout_mode == 0) {
    if (pipe(stdout_pipe) < 0) {
      int e = errno;
      if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); close(stdin_pipe[1]); }
      return -(e > 0 ? e : 1);
    }
  }
  if (stderr_mode == 0) {
    if (pipe(stderr_pipe) < 0) {
      int e = errno;
      if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); close(stdin_pipe[1]); }
      if (stdout_pipe[0] >= 0) { close(stdout_pipe[0]); close(stdout_pipe[1]); }
      return -(e > 0 ? e : 1);
    }
  }

  /* The child writes which step failed (0 exec, 1 chdir) and its errno
     here; close-on-exec, so a successful exec closes it and the parent
     reads nothing (as Rust's Command::spawn does) */
  int exec_err[2] = {-1, -1};
  if (pipe(exec_err) < 0
      || fcntl(exec_err[0], F_SETFD, FD_CLOEXEC) < 0
      || fcntl(exec_err[1], F_SETFD, FD_CLOEXEC) < 0) {
    int e = errno;
    if (exec_err[0] >= 0) { close(exec_err[0]); close(exec_err[1]); }
    if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); close(stdin_pipe[1]); }
    if (stdout_pipe[0] >= 0) { close(stdout_pipe[0]); close(stdout_pipe[1]); }
    if (stderr_pipe[0] >= 0) { close(stderr_pipe[0]); close(stderr_pipe[1]); }
    return -(e > 0 ? e : 1);
  }

  /* envp_count >= 0: exactly the envp_count entries of envp_buf.
     envp_count = -(k + 1): the parent's environment, with the k
     NAME=VALUE entries of envp_buf added or replacing. */
  int inherit = envp_count < 0;
  int nlist = inherit ? -envp_count - 1 : envp_count;
  /* Sized by the counts: every argument and entry is passed */
  const char **argv_ptrs = (const char **)malloc(((size_t)(argv_count > 0 ? argv_count : 0) + 1) * sizeof(char *));
  const char **envp_ptrs = (const char **)malloc(((size_t)(nlist > 0 ? nlist : 0) + 1) * sizeof(char *));
  if (!argv_ptrs || !envp_ptrs) {
    free(argv_ptrs); free(envp_ptrs);
    close(exec_err[0]); close(exec_err[1]);
    if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); close(stdin_pipe[1]); }
    if (stdout_pipe[0] >= 0) { close(stdout_pipe[0]); close(stdout_pipe[1]); }
    if (stderr_pipe[0] >= 0) { close(stderr_pipe[0]); close(stderr_pipe[1]); }
    return -ENOMEM;
  }
  int ai = 0;
  const char *p = argv_buf;
  int i;
  for (i = 0; i < argv_count; i++) {
    argv_ptrs[ai++] = p;
    p += strlen(p) + 1;
  }
  argv_ptrs[ai] = (const char *)0;
  int ei = 0;
  p = envp_buf;
  for (i = 0; i < nlist; i++) {
    envp_ptrs[ei++] = p;
    p += strlen(p) + 1;
  }
  envp_ptrs[ei] = (const char *)0;

  char **envv = (char **)0;
  if (inherit) {
    envv = _merged_environ(envp_ptrs, ei);
    if (!envv) {
      free(argv_ptrs); free(envp_ptrs);
      close(exec_err[0]); close(exec_err[1]);
      if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); close(stdin_pipe[1]); }
      if (stdout_pipe[0] >= 0) { close(stdout_pipe[0]); close(stdout_pipe[1]); }
      if (stderr_pipe[0] >= 0) { close(stderr_pipe[0]); close(stderr_pipe[1]); }
      return -ENOMEM;
    }
  }

  int pid;
  if (open_path) {
    int rc = _spawn_opening(&pid, path, (char *const *)argv_ptrs,
      inherit ? envv : (char *const *)envp_ptrs,
      stdin_mode, stdin_pipe, stdin_fd, stdout_mode, stdout_pipe, stdout_fd,
      stderr_mode, stderr_pipe, stderr_fd, open_path, open_fd);
    if (rc != 0) { pid = -1; errno = rc; }
  } else pid = fork();
  if (pid < 0) {
    int e = errno;
    free(envv); free(argv_ptrs); free(envp_ptrs);
    close(exec_err[0]); close(exec_err[1]);
    if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); close(stdin_pipe[1]); }
    if (stdout_pipe[0] >= 0) { close(stdout_pipe[0]); close(stdout_pipe[1]); }
    if (stderr_pipe[0] >= 0) { close(stderr_pipe[0]); close(stderr_pipe[1]); }
    return -(e > 0 ? e : 1);
  }

  if (pid == 0) {
    close(exec_err[0]);
    if (stdin_mode == 0) {
      dup2(stdin_pipe[0], 0); close(stdin_pipe[0]); close(stdin_pipe[1]);
    } else if (stdin_mode == 1) {
      if (stdin_fd != 0) { dup2(stdin_fd, 0); close(stdin_fd); }
    } else if (stdin_mode == 2) {
      int dn = open("/dev/null", O_RDONLY); if (dn >= 0) { dup2(dn, 0); close(dn); }
    }
    if (stdout_mode == 0) {
      dup2(stdout_pipe[1], 1); close(stdout_pipe[0]); close(stdout_pipe[1]);
    } else if (stdout_mode == 1) {
      if (stdout_fd != 1) { dup2(stdout_fd, 1); close(stdout_fd); }
    } else if (stdout_mode == 2) {
      int dn = open("/dev/null", O_WRONLY); if (dn >= 0) { dup2(dn, 1); close(dn); }
    }
    if (stderr_mode == 0) {
      dup2(stderr_pipe[1], 2); close(stderr_pipe[0]); close(stderr_pipe[1]);
    } else if (stderr_mode == 1) {
      if (stderr_fd != 2) { dup2(stderr_fd, 2); close(stderr_fd); }
    } else if (stderr_mode == 2) {
      int dn = open("/dev/null", O_WRONLY); if (dn >= 0) { dup2(dn, 2); close(dn); }
    }
    {
      int report[2] = {0, 0};
      ssize_t w;
      if ((address_limit < 0 || _set_address_limit(address_limit) == 0)
          && (file_size_limit < 0 || _set_file_size_limit(file_size_limit) == 0)) {
        if (dir && chdir(dir) < 0) report[0] = 1;
        else _exec_search(path, (char *const *)argv_ptrs,
               inherit ? envv : (char *const *)envp_ptrs);
      }
      report[1] = errno;
      do { w = write(exec_err[1], report, sizeof report); } while (w < 0 && errno == EINTR);
    }
    _exit(127);
  }

  free(envv); free(argv_ptrs); free(envp_ptrs);
  close(exec_err[1]);
  {
    int report[2] = {0, 0};
    int e;
    ssize_t r;
    do { r = read(exec_err[0], report, sizeof report); } while (r < 0 && errno == EINTR);
    close(exec_err[0]);
    e = report[1];
    if (r == (ssize_t)sizeof report) {
      _spawn_res.directory_failed = report[0];
      int st;
      while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
      if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); close(stdin_pipe[1]); }
      if (stdout_pipe[0] >= 0) { close(stdout_pipe[0]); close(stdout_pipe[1]); }
      if (stderr_pipe[0] >= 0) { close(stderr_pipe[0]); close(stderr_pipe[1]); }
      if (stdin_mode == 1) close(stdin_fd);
      if (stdout_mode == 1) close(stdout_fd);
      if (stderr_mode == 1) close(stderr_fd);
      return -(e > 0 ? e : 1);
    }
  }
  if (stdin_pipe[0] >= 0) { close(stdin_pipe[0]); _spawn_res.stdin_parent_fd = stdin_pipe[1]; }
  if (stdout_pipe[1] >= 0) { close(stdout_pipe[1]); _spawn_res.stdout_parent_fd = stdout_pipe[0]; }
  if (stderr_pipe[1] >= 0) { close(stderr_pipe[1]); _spawn_res.stderr_parent_fd = stderr_pipe[0]; }
  if (stdin_mode == 1) close(stdin_fd);
  if (stdout_mode == 1) close(stdout_fd);
  if (stderr_mode == 1) close(stderr_fd);
  _spawn_res.pid = pid;
  return pid;
}

/* strerror(code) copied into buf[0, max); its length */
static int _proc_error_text(int code, char *buf, int max) {
  const char *s = strerror(code);
  size_t n = s ? strlen(s) : 0;
  if (n > (size_t)max) n = (size_t)max;
  if (n) memcpy(buf, s, n);
  return (int)n;
}

static int _spawn_get_stdin_fd(void) { return _spawn_res.stdin_parent_fd; }
static int _spawn_get_stdout_fd(void) { return _spawn_res.stdout_parent_fd; }
static int _spawn_get_stderr_fd(void) { return _spawn_res.stderr_parent_fd; }
static int _spawn_get_directory_failed(void) { return _spawn_res.directory_failed; }

static int _proc_wait(int pid) {
  int status;
  if (waitpid(pid, &status, 0) < 0) return -1;
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  return -1;
}

static int _proc_try_wait(int pid) {
  int status;
  int r = waitpid(pid, &status, WNOHANG);
  if (r == 0) return -2;
  if (r < 0) return -1;
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  return -1;
}

/* child_wait_outcome (process#52): the wait status decoded by the platform's
   own macros, the kind returned and its number written to *number.
   kind 0 exited (number: exit status), 1 ended by a signal (number: the
   signal), 2 waitpid failed (number: errno), 3 a status that is neither
   (number: the raw status), 4 no child has ended yet (WNOHANG only). */
static int _proc_wait_outcome(int pid, int nohang, int *number) {
  int status = 0;
  int r;
  do { r = waitpid(pid, &status, nohang ? WNOHANG : 0); }
  while (r < 0 && errno == EINTR);
  if (r < 0) { *number = errno; return 2; }
  if (r == 0) { *number = 0; return 4; }
  if (WIFEXITED(status)) { *number = WEXITSTATUS(status); return 0; }
  if (WIFSIGNALED(status)) { *number = WTERMSIG(status); return 1; }
  *number = status;
  return 3;
}

/* signal-send (process#116): kill(2) of one process (pid > 0 by the
   bats type) with the signal named by which, 0 to 8 by the bats type,
   mapped to the platform's own number. kind 0 sent, 1 ESRCH, 2 EPERM,
   3 any other errno (written to *number). */
static const int _proc_signals[9] =
  { SIGHUP, SIGINT, SIGQUIT, SIGKILL, SIGTERM, SIGUSR1, SIGUSR2, SIGSTOP, SIGCONT };
static int _proc_signal(int pid, int which, int *number) {
  *number = 0;
  if (kill((pid_t)pid, _proc_signals[which]) == 0) return 0;
  *number = errno;
  if (*number == ESRCH) return 1;
  if (*number == EPERM) return 2;
  return 3;
}
#endif
%}


(* ============================================================
   Types
   ============================================================ *)




(* Type-level conditional: pipe_fd iff b=true *)




(* Stream config indexed by bool — pipe_new proves b=true.
   pipe_new: a new pipe, whose other end the parent gets.
   inherit_fd: the given fd, which the parent gives up.
   dev_null: /dev/null.
   inherit: the parent's own stream, shared and left open. *)






(* Spawn result indexed by which streams are piped *)








(* unreaped-child (process#121): a linear child handle whose pid is positive
   in its type, so it never names a process group or every process. Made by
   the _unreaped spawns; consumed by unreaped_wait, and by unreaped_try_wait
   once the child has ended, so no handle outlives the reap. *)



(* unreaped-child: spawn_pipes with an unreaped_child for the child *)








(* spawn-directory: how a spawn in a directory ended, each outcome its own
   constructor. spawn_started: the child runs, in the directory. spawn_failed:
   the errno (> 0) of a pipe, a fork, an exec that could not run (ENOENT for a
   command found nowhere) or a list too long (E2BIG), as spawn's err.
   spawn_directory_failed: the child could not enter the directory, with
   chdir's errno (ENOENT for a missing one, ENOTDIR for a file); nothing ran. *)





(* The most bytes one argv/envp entry's array may hold. *)


(* The most bytes all the entries of one list may take together, each
   with the NUL spawn writes after it (a list that takes more is E2BIG).
   One less than ARG_ENTRY_MAX, so the array spawn builds from a list
   always ends in a zero byte past the last NUL. *)


(* An argv/envp entry: an owned array of cap bytes (cap is the entry's
   own, 1 to ARG_ENTRY_MAX: an argument needs no more than it takes) and
   the content length n <= cap, which is the first n bytes of the array.
   Consumed by spawn. An array of ARG_ENTRY_MAX bytes with its length
   (a builder's to_arr) is an entry, as is a builder's into_arr. *)




(* The NUL of a path: byte k of the n bytes whose cells are cs is zero, so
   the C string spawn reads from the path ends at k, inside the array. Made
   only by path_of_string_proved and path_of_builder_proved, from the array package's own proofs of the cells
   (CLEN: n cells; NTH: cell k is 0). spawn_proved borrows the path with the same
   cells (cborrow), so the bytes it reads are the ones the proof names. A
   dataprop is not linear, so one proof serves every spawn of the path. *)




(* ============================================================
   Public API
   ============================================================ *)

(* How a waited child ended (process#52), each outcome its own constructor.
   child_exited: it exited with that status. child_signaled: a signal with
   that number ended it (WTERMSIG: SIGKILL is 9, SIGTERM 15; a shell reports
   128 + n). child_wait_failed: waitpid failed with that errno, so nothing is
   known of the child. child_wait_unexpected: waitpid answered with that raw
   status, which is neither an exit nor a signal. *)






(* The answer of a wait that does not block: no child end yet, or an outcome. *)




(* Waits for the child and says how it ended; it consumes the child. *)


(* Asks without blocking whether the child has ended; an ended child is
   reaped, as child_try_wait does. *)


(* signal-send (process#116): the signals a process can be sent, by name;
   each is the platform's own number (SIGUSR1 is 10 on Linux, 30 on macOS). *)











(* signal-send: what kill(2) answered. signal_sent: the signal was sent.
   signal_no_process: no such process (ESRCH). signal_not_permitted: this
   process may not signal it (EPERM). signal_unexpected: any other errno,
   which kill does not document for a valid signal and a pid > 0. *)






(* signal-send: sends the signal to the child, which stays the caller's to
   wait for (a stopped or killed child is still reaped by a wait). The child
   is an unreaped_child (unreaped-child): its pid is positive, and the handle
   a spawn made no longer exists once a wait has reaped the child. *)


(* unreaped-child: the answer of unreaped_try_wait. unreaped_running gives the
   handle back; unreaped_ended has reaped the child, so there is no handle. *)




(* unreaped-child: waits for the child and says how it ended, as
   child_wait_outcome does; the handle is spent. *)


(* unreaped-child: asks without blocking whether the child has ended, as
   child_try_wait_outcome does; the handle comes back only while it runs. *)


(* unreaped-child: the child's pid, positive in its type *)


(* signal-send: sends the signal to the process pid; pid > 0 in the type, so
   a process group (0, -n) or every process (-1) cannot be named. *)


(* Deprecated, kept for compatibility: wait/signal folds a signal into a failed wait, process#81 removes it; use child_wait_outcome. *)


(* Deprecated, kept for compatibility: wait/signal folds a signal into none, process#81 removes it; use child_try_wait_outcome. *)






(* The OS's description of error code (strerror), which Rust's io::Error
   shows before " (os error <code>)", copied into buf; its length *)



(* The unproved form, kept for compatibility (#64): path is an array of
   524288 bytes whose NUL the types do not place, so a caller must know it
   holds one. A dependent moves to spawn_proved in a pull request of its
   own; this stays until every dependent has.

   path: an executable's path, or a command name without '/', looked up
   on this process's PATH as execvp does. Fails with the errno (> 0) of
   what went wrong, including an exec that could not run (ENOENT for a
   command found nowhere), as Rust's Command::spawn does. *)











(* The unproved form, kept for compatibility (#64), as spawn is; the
   proved one is spawn_inherit_env_with_proved.

   As spawn, with the parent's environment plus the NAME=VALUE entries
   of extra, each added or replacing that variable. *)











(* The unproved form, kept for compatibility (#64), as spawn is; the
   proved one is spawn_inherit_env_proved.

   As spawn, with the parent's environment instead of an envp list. *)










(* A path for spawn: the bytes of s, then a zero, in an array of the
   builder's own (at least sn + 1 bytes, not a copy of a fixed size). The
   zero is the last byte written, at index sn, and its proof is NUL_AT. *)




(* path-of-builder (bats-lang/bats#471): a path for spawn from a builder's
   bytes, the builder consumed. Its n bytes are copied into an array of
   exactly n + 1 bytes and the zero is byte n, so a builder full to
   BUILDER_CAP still has room for its NUL (path_of_string_proved puts the zero
   in the builder, which a full builder has no room for). The answer's int is
   n, the index of the NUL. A zero among the builder's bytes ends the C string
   there, as for path_of_string_proved. *)



(* path: an executable's path, or a command name without '/', looked up
   on this process's PATH as execvp does, with its NUL (nul) proved in
   the path's own cells. Fails with the errno (> 0) of what went wrong,
   including an exec that could not run (ENOENT for a command found
   nowhere), as Rust's Command::spawn does. *)











(* As spawn_proved, with the parent's environment plus the NAME=VALUE entries
   of extra, each added or replacing that variable. *)











(* As spawn_proved, with the parent's environment instead of an envp list. *)










(* unreaped-child: spawn_proved, with the child as an unreaped_child *)











(* unreaped-child: spawn_inherit_env_with_proved, with the child as an
   unreaped_child *)











(* unreaped-child: spawn_inherit_env_proved, with the child as an
   unreaped_child *)










(* address-limit: as spawn_inherit_env_with_proved, with the child's address
   space (RLIMIT_AS, soft and hard) limited to address_limit_bytes, set in the
   child between fork and exec; a limit the system refuses fails the spawn with
   its errno, as an exec that could not run does. Detail in CLAUDE.md. *)












(* file-size-limit: as spawn_inherit_env_with_proved, with the child's file
   size (RLIMIT_FSIZE, soft and hard) limited to file_size_limit_bytes and
   SIGXFSZ ignored in the child, so a write past the limit fails with EFBIG
   and no signal ends the child. A limit of 0 is allowed; one the system
   refuses fails the spawn with its errno, as address_limit's does. *)












(* spawn-directory: as spawn_inherit_env_with_proved, with the child started in
   directory, whose NUL (directory_nul) is proved in its own cells as the
   path's is. A relative directory is taken from this process's working
   directory; the child enters it before the exec, so a relative path or PATH
   entry is then taken from directory. This process's directory is unchanged. *)














(* spawn-open (process#128): as spawn_inherit_env_with_unreaped, with open_path
   opened read-only on descriptor open_fd (0, 1 or 2) in the child before the
   exec, after the streams are set, so it replaces what the stream's config put
   there. The child is made by posix_spawn (vfork semantics): this process waits,
   uninterruptibly, until the child has opened the path and exec'd, so a FIFO
   nobody writes holds it in state D. A path that cannot be opened (ENOENT,
   EACCES, ...) and an exec that cannot run both fail the spawn with their errno,
   as an exec that could not run does. The path's NUL is proved as the executable's
   is. *)















(* exec-replace: replaces this process, returns only an errno; detail in CLAUDE.md. *)







(* ============================================================
   Internal helpers
   ============================================================ *)

(* Build pipe_end from config and raw fd.
   The config pattern match IS the proof that b matches reality. *)
fn _build_pipe_end {b:bool}
  (cfg_mode: int, rawfd: int, cfg: !stream_config(b)): pipe_end(b) =
  case+ cfg of
  | pipe_new() => pipe_fd($F.fd_mk(rawfd))
  | inherit_fd(_) => pipe_none()
  | dev_null() => pipe_none()
  | inherit() => pipe_none()

fn _cfg_mode {b:bool} (cfg: !stream_config(b)): int =
  case+ cfg of
  | pipe_new() => 0
  | inherit_fd(_) => 1
  | dev_null() => 2
  | inherit() => 3

fn _cfg_fd {b:bool} (cfg: !stream_config(b)): int =
  case+ cfg of
  | pipe_new() => ~1
  | inherit_fd(f) => let
      val+ @$F.fd_mk(rawfd) = f
      val r = rawfd
      prval () = fold@(f)
    in r end
  | dev_null() => ~1
  | inherit() => ~1

fn _consume_cfg {b:bool} (cfg: stream_config(b)): void =
  case+ cfg of
  | ~pipe_new() => ()
  | ~inherit_fd(f) => let val+ ~$F.fd_mk(_) = f in end
  | ~dev_null() => ()
  | ~inherit() => ()

(* A builder holding at most ARG_TOTAL_MAX bytes: the entries of a list
   and their NULs, as far as they fit *)
vtypedef _fitted = [n:nat | n <= ARG_TOTAL_MAX] $B.builder(n)

(* The entries of xs, each NUL-terminated, in one builder, and their
   count; false when they do not all fit (ARG_TOTAL_MAX bytes of entries
   and NULs, the builder's type), which spawn reports as E2BIG rather
   than run the program on a cut-short list. Each byte read is proved
   inside its entry's array: i < n <= cap. *)
fn _build_from_list(xs: $L.listv(arg_entry)): @(_fitted, int, bool) = let
  fun loop {n:nat} .<n>.
    (xs: $L.list_vt(arg_entry, n),
     b: !_fitted >> _fitted, count: int, fits: bool): @(int, bool) =
    case+ xs of
    | ~$L.list_vt_nil() => @(count, fits)
    | ~$L.list_vt_cons(@(arr, len), tl) => let
        val @(fz, bv) = $A.freeze<byte>(arr)
        (* bv[i, len) into b, whether it all fit *)
        fun copy {lb:agz}{cap:pos}{k:nat | k <= cap}{i:nat | i <= k} .<k - i>.
          (bv: !$A.borrow(byte, lb, cap),
           b: !_fitted >> _fitted,
           i: int i, len: int k): bool =
          if i >= len then true
          else if $B.length(b) >= 524287 then false
          else let
            val () = $B.put_char(b, $AR.low_byte(byte2int0($A.read<byte>(bv, i))))
          in copy(bv, b, i + 1, len) end
        val all = copy(bv, b, 0, len)
        val room = $B.length(b) < 524287
        val () = (if room then $B.put_char(b, 0) else ())
        val () = $A.drop<byte>(fz, bv)
        val () = $A.free<byte>($A.thaw<byte>(fz))
      in loop(tl, b, count + 1, fits && all && room) end
  var b = $B.create()
  val @(count, fits) = loop(xs, b, 0, true)
in @(b, count, fits) end

(* E2BIG ("Argument list too long"), 7 on Linux, macOS and the BSDs *)
#define E2BIG 7

(* ============================================================
   Implementations
   ============================================================ *)

(* The C spawn on raw pointers: path and directory (null: the parent's) are
   C strings, argv and envp the joined lists. Every typed spawn comes here. *)
fn _spawn_ptrs
  {sin:bool}{sout:bool}{serr:bool}
  (path: ptr, directory: ptr,
   argv: ptr, argv_count: int,
   envp: ptr, envp_count: int,
   address_limit: int,
   file_size_limit: int,
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : spawn_outcome(sin, sout, serr) = let
  val sin_mode = _cfg_mode(stdin_cfg)
  val sin_fd = _cfg_fd(stdin_cfg)
  val sout_mode = _cfg_mode(stdout_cfg)
  val sout_fd = _cfg_fd(stdout_cfg)
  val serr_mode = _cfg_mode(stderr_cfg)
  val serr_fd = _cfg_fd(stderr_cfg)
  val pid =  $extfcall(int, "_proc_spawn",
    path, directory, argv, argv_count, envp, envp_count,
    sin_mode, sin_fd, sout_mode, sout_fd, serr_mode, serr_fd, address_limit, file_size_limit,
    the_null_ptr, ~1) 
in
  if pid >= 0 then let
    val stdin_pfd =  $extfcall(int, "_spawn_get_stdin_fd") 
    val stdout_pfd =  $extfcall(int, "_spawn_get_stdout_fd") 
    val stderr_pfd =  $extfcall(int, "_spawn_get_stderr_fd") 
    val sin_end = _build_pipe_end(sin_mode, stdin_pfd, stdin_cfg)
    val sout_end = _build_pipe_end(sout_mode, stdout_pfd, stdout_cfg)
    val serr_end = _build_pipe_end(serr_mode, stderr_pfd, stderr_cfg)
    val () = _consume_cfg(stdin_cfg)
    val () = _consume_cfg(stdout_cfg)
    val () = _consume_cfg(stderr_cfg)
  in
    spawn_started(spawn_pipes_mk(child_mk(pid), sin_end, sout_end, serr_end))
  end
  else let
    val () = _consume_cfg(stdin_cfg)
    val () = _consume_cfg(stdout_cfg)
    val () = _consume_cfg(stderr_cfg)
    val in_directory =  $extfcall(int, "_spawn_get_directory_failed") 
  in
    if in_directory = 1 then spawn_directory_failed(0 - pid)
    else spawn_failed(0 - pid)
  end
end

(* The forms without a directory: the C is given none, so a chdir cannot
   fail and spawn_directory_failed does not come; its errno is kept all the same. *)
fn _result_of_outcome {sin,sout,serr:bool}
  (o: spawn_outcome(sin, sout, serr)): $R.result(spawn_pipes(sin, sout, serr), int) =
  case+ o of
  | ~spawn_started(sp) => $R.ok(sp)
  | ~spawn_failed(e) => $R.err(e)
  | ~spawn_directory_failed(e) => $R.err(e)

fn _spawn_raw
  {lp:agz}
  {la:agz}{na:pos}
  {le:agz}{ne:pos}
  {sin:bool}{sout:bool}{serr:bool}
  (path: !$A.borrow(byte, lp, 524288),
   argv: !$A.borrow(byte, la, na), argv_count: int,
   envp: !$A.borrow(byte, le, ne), envp_count: int,
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int) =
  _result_of_outcome(_spawn_ptrs(
     $UNSAFE.castvwtp1{ptr}(path) , the_null_ptr,
     $UNSAFE.castvwtp1{ptr}(argv) , argv_count,
     $UNSAFE.castvwtp1{ptr}(envp) , envp_count, ~1, ~1,
    stdin_cfg, stdout_cfg, stderr_cfg))

implement child_wait(c) = let
  val+ ~child_mk(pid) = c
  val status =  $extfcall(int, "_proc_wait", pid) 
in
  if status >= 0 then $R.ok(status)
  else $R.err(status)
end

implement child_try_wait(c) = let
  val+ @child_mk(pid) = c
  val status =  $extfcall(int, "_proc_try_wait", pid) 
  prval () = fold@(c)
in
  if status >= 0 then $R.some(status)
  else $R.none()
end

implement child_wait_outcome(c) = let
  val+ ~child_mk(pid) = c
  var number: int = 0
  val kind =  $extfcall(int, "_proc_wait_outcome", pid, 0, addr@number) 
in
  if kind = 0 then child_exited(number)
  else if kind = 1 then child_signaled(number)
  else if kind = 2 then child_wait_failed(number)
  else child_wait_unexpected(number)
end

implement child_try_wait_outcome(c) = let
  val+ @child_mk(pid) = c
  var number: int = 0
  val kind =  $extfcall(int, "_proc_wait_outcome", pid, 1, addr@number) 
  prval () = fold@(c)
in
  if kind = 4 then child_running()
  else if kind = 0 then child_ended(child_exited(number))
  else if kind = 1 then child_ended(child_signaled(number))
  else if kind = 2 then child_ended(child_wait_failed(number))
  else child_ended(child_wait_unexpected(number))
end

(* signal-send: the index of a signal in _proc_signals *)
fn _signal_index (s: signal_name): [w:nat | w < 9] int w =
  case+ s of
  | signal_hangup() => 0
  | signal_interrupt() => 1
  | signal_quit() => 2
  | signal_kill() => 3
  | signal_terminate() => 4
  | signal_user1() => 5
  | signal_user2() => 6
  | signal_stop() => 7
  | signal_continue() => 8

fn _signal_send (pid: int, s: signal_name): signal_outcome = let
  var number: int = 0
  val kind =  $extfcall(int, "_proc_signal", pid, _signal_index(s), addr@number) 
in
  if kind = 0 then signal_sent()
  else if kind = 1 then signal_no_process()
  else if kind = 2 then signal_not_permitted()
  else signal_unexpected(number)
end

implement child_signal(c, s) = let
  val+ @unreaped_child_mk(pid) = c
  val p = pid
  prval () = fold@(c)
in _signal_send(p, s) end

implement unreaped_wait(c) = let
  val+ ~unreaped_child_mk(pid) = c
  var number: int = 0
  val kind =  $extfcall(int, "_proc_wait_outcome", pid, 0, addr@number) 
in
  if kind = 0 then child_exited(number)
  else if kind = 1 then child_signaled(number)
  else if kind = 2 then child_wait_failed(number)
  else child_wait_unexpected(number)
end

implement unreaped_try_wait(c) = let
  val+ ~unreaped_child_mk(pid) = c
  var number: int = 0
  val kind =  $extfcall(int, "_proc_wait_outcome", pid, 1, addr@number) 
in
  if kind = 4 then unreaped_running(unreaped_child_mk(pid))
  else if kind = 0 then unreaped_ended(child_exited(number))
  else if kind = 1 then unreaped_ended(child_signaled(number))
  else if kind = 2 then unreaped_ended(child_wait_failed(number))
  else unreaped_ended(child_wait_unexpected(number))
end

implement unreaped_pid(c) = let
  val+ @unreaped_child_mk(pid) = c
  val p = pid
  prval () = fold@(c)
in p end

(* unreaped-child: a spawned as the published spawn_pipes *)
fn _spawned_as_pipes {sin,sout,serr:bool}
  (r: $R.result(spawned(sin, sout, serr), int)): $R.result(spawn_pipes(sin, sout, serr), int) =
  case+ r of
  | ~$R.ok(sp) => let
      val+ ~spawned_mk(c, i, o, e) = sp
      val+ ~unreaped_child_mk(pid) = c
    in $R.ok(spawn_pipes_mk(child_mk(pid), i, o, e)) end
  | ~$R.err(n) => $R.err(n)

implement pid_signal {p} (pid, s) = _signal_send(pid, s)

implement child_pid(c) = let
  val+ @child_mk(pid) = c
  val p = pid
  prval () = fold@(c)
in p end

implement os_error_text {l}{n} (code, buf, max) =
   $extfcall([k:nat | k <= n] int k, "_proc_error_text", code,
    $UNSAFE.castvwtp1{ptr}(buf), max) 

(* Static test: os_error_text's length indexes its buffer *)
fn _last_byte {l:agz}{n:pos}{k:nat | k <= n}
  (buf: !$A.arr(byte, l, n), k: int k): int =
  if k > 0 then byte2int0($A.get<byte>(buf, k - 1)) else 0

fn _test_os_error_text_bounded (): void = let
  val buf = $A.alloc<byte>(64)
  val k = os_error_text(2, buf, 64)
  val _ = _last_byte(buf, k)
in $A.free<byte>(buf) end

implement pipe_end_close {b} (p) =
  case+ p of
  | ~pipe_fd(f) => $R.discard<int><$F.io_error>($F.file_close(f))
  | ~pipe_none() => ()

(* E2BIG for an argument or environment list that does not fit;
   consumes the stream configurations as a spawn does *)
fn _too_big {sin,sout,serr:bool}
  (stdin_cfg: stream_config(sin), stdout_cfg: stream_config(sout), stderr_cfg: stream_config(serr))
  : $R.result(spawn_pipes(sin, sout, serr), int) = let
  val () = _consume_cfg(stdin_cfg)
  val () = _consume_cfg(stdout_cfg)
  val () = _consume_cfg(stderr_cfg)
in $R.err(E2BIG) end

implement spawn {sin}{sout}{serr}{lp}
  (path, argv, envp, stdin_cfg, stdout_cfg, stderr_cfg) = let
  val @(argv_b, argc, argv_fits) = _build_from_list(argv)
  val @(argv_arr, _) = $B.into_arr(argv_b)
  val @(fz_a, bv_a) = $A.freeze<byte>(argv_arr)
  val @(envp_b, envp_c, envp_fits) = _build_from_list(envp)
  val @(envp_arr, _) = $B.into_arr(envp_b)
  val @(fz_e, bv_e) = $A.freeze<byte>(envp_arr)
  val r = (if argv_fits && envp_fits then
    _spawn_raw(path, bv_a, argc, bv_e, envp_c, stdin_cfg, stdout_cfg, stderr_cfg)
    else _too_big(stdin_cfg, stdout_cfg, stderr_cfg)): $R.result(spawn_pipes(sin, sout, serr), int)
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
in r end

implement spawn_inherit_env {sin}{sout}{serr}{lp}
  (path, argv, stdin_cfg, stdout_cfg, stderr_cfg) =
  spawn_inherit_env_with(path, argv, $L.list_vt_nil(), stdin_cfg, stdout_cfg, stderr_cfg)

implement spawn_inherit_env_with {sin}{sout}{serr}{lp}
  (path, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg) = let
  val @(argv_b, argc, argv_fits) = _build_from_list(argv)
  val @(argv_arr, _) = $B.into_arr(argv_b)
  val @(fz_a, bv_a) = $A.freeze<byte>(argv_arr)
  val @(envp_b, extra_c, extra_fits) = _build_from_list(extra)
  val @(envp_arr, _) = $B.into_arr(envp_b)
  val @(fz_e, bv_e) = $A.freeze<byte>(envp_arr)
  val r = (if argv_fits && extra_fits then
    _spawn_raw(path, bv_a, argc, bv_e, ~(extra_c + 1), stdin_cfg, stdout_cfg, stderr_cfg)
    else _too_big(stdin_cfg, stdout_cfg, stderr_cfg)): $R.result(spawn_pipes(sin, sout, serr), int)
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
in r end

(* ============================================================
   The proved spawns (#61, kept beside the unproved ones by #64)
   ============================================================ *)

fn _spawn_raw_proved
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  {la:agz}{na:pos}
  {le:agz}{ne:pos}
  {sin:bool}{sout:bool}{serr:bool}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: !$A.borrow(byte, la, na), argv_count: int,
   envp: !$A.borrow(byte, le, ne), envp_count: int,
   address_limit: int,
   file_size_limit: int,
   open_path: ptr, open_fd: int,
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawned(sin, sout, serr), int) = let
  val sin_mode = _cfg_mode(stdin_cfg)
  val sin_fd = _cfg_fd(stdin_cfg)
  val sout_mode = _cfg_mode(stdout_cfg)
  val sout_fd = _cfg_fd(stdout_cfg)
  val serr_mode = _cfg_mode(stderr_cfg)
  val serr_fd = _cfg_fd(stderr_cfg)
  (* unreaped-child: _proc_spawn returns the child's pid (> 0) or minus an
     errno; the branch on it below is what proves the pid positive *)
  val pid =  $extfcall([r:int] int r, "_proc_spawn",
    $UNSAFE.castvwtp1{ptr}(path), the_null_ptr,
    $UNSAFE.castvwtp1{ptr}(argv), argv_count,
    $UNSAFE.castvwtp1{ptr}(envp), envp_count,
    sin_mode, sin_fd, sout_mode, sout_fd, serr_mode, serr_fd, address_limit, file_size_limit,
    open_path, open_fd) 
in
  if pid > 0 then let
    val stdin_pfd =  $extfcall(int, "_spawn_get_stdin_fd") 
    val stdout_pfd =  $extfcall(int, "_spawn_get_stdout_fd") 
    val stderr_pfd =  $extfcall(int, "_spawn_get_stderr_fd") 
    val sin_end = _build_pipe_end(sin_mode, stdin_pfd, stdin_cfg)
    val sout_end = _build_pipe_end(sout_mode, stdout_pfd, stdout_cfg)
    val serr_end = _build_pipe_end(serr_mode, stderr_pfd, stderr_cfg)
    val () = _consume_cfg(stdin_cfg)
    val () = _consume_cfg(stdout_cfg)
    val () = _consume_cfg(stderr_cfg)
  in
    $R.ok(spawned_mk(unreaped_child_mk(pid), sin_end, sout_end, serr_end))
  end
  else let
    val () = _consume_cfg(stdin_cfg)
    val () = _consume_cfg(stdout_cfg)
    val () = _consume_cfg(stderr_cfg)
  in $R.err(0 - pid) end
end

implement path_of_string_proved {sn} (s) = let
  var b = $B.create()
  val () = $B.bput(b, s)
  val () = $B.put_char(b, 0)
  val @(arr, len) = $B.into_arr(b)
  val (cells | a) = $A.barr_of_arr(arr)
  val (set | a) = $A.barr_set(a, len - 1, 0)
  prval len_ok = $A.setc_len(set, cells)
  prval nul_ok = $A.setc_nth_same(set)
  prval nul = NUL_mk(len_ok, nul_ok)
in (nul | a) end

implement path_of_builder_proved {bn} (b) = let
  val @(small, len) = $B.into_arr(b)
  val grown = $A.alloc<byte>(len + 1)
  val @(fz, bv) = $A.freeze<byte>(small)
  val @(text, rest) = $A.borrow_split<byte>(fz, bv, len)
  val () = $A.write_borrow(grown, 0, text, len)
  val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, text, rest))
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val (cells | a) = $A.barr_of_arr(grown)
  val (set | a) = $A.barr_set(a, len, 0)
  prval len_ok = $A.setc_len(set, cells)
  prval nul_ok = $A.setc_nth_same(set)
  prval nul = NUL_mk(len_ok, nul_ok)
in (nul | a, len) end

(* E2BIG, as _too_big, for the unreaped spawns *)
fn _spawned_too_big {sin,sout,serr:bool}
  (stdin_cfg: stream_config(sin), stdout_cfg: stream_config(sout), stderr_cfg: stream_config(serr))
  : $R.result(spawned(sin, sout, serr), int) = let
  val () = _consume_cfg(stdin_cfg)
  val () = _consume_cfg(stdout_cfg)
  val () = _consume_cfg(stderr_cfg)
in $R.err(E2BIG) end

implement spawn_unreaped {sin}{sout}{serr}{lp}{np}{cs}{k}
  (nul | path, argv, envp, stdin_cfg, stdout_cfg, stderr_cfg) = let
  val @(argv_b, argc, argv_fits) = _build_from_list(argv)
  val @(argv_arr, _) = $B.into_arr(argv_b)
  val @(fz_a, bv_a) = $A.freeze<byte>(argv_arr)
  val @(envp_b, envp_c, envp_fits) = _build_from_list(envp)
  val @(envp_arr, _) = $B.into_arr(envp_b)
  val @(fz_e, bv_e) = $A.freeze<byte>(envp_arr)
  val r = (if argv_fits && envp_fits then
    _spawn_raw_proved(nul | path, bv_a, argc, bv_e, envp_c, ~1, ~1, the_null_ptr, ~1, stdin_cfg, stdout_cfg, stderr_cfg)
    else _spawned_too_big(stdin_cfg, stdout_cfg, stderr_cfg)): $R.result(spawned(sin, sout, serr), int)
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
in r end

implement spawn_inherit_env_unreaped {sin}{sout}{serr}{lp}{np}{cs}{k}
  (nul | path, argv, stdin_cfg, stdout_cfg, stderr_cfg) =
  spawn_inherit_env_with_unreaped(nul | path, argv, $L.list_vt_nil(), stdin_cfg, stdout_cfg, stderr_cfg)

(* The parent's environment plus extra; address_limit and file_size_limit < 0 are no limit (address-limit, file-size-limit) *)
fn _spawn_env_with
  {sin:bool}{sout:bool}{serr:bool}
  {lp:agz}{np:pos}{cs:$A.cells}{k:nat | k < np}
  (nul: NUL_AT(cs, np, k) | path: !$A.cborrow(lp, np, cs),
   argv: $L.listv(arg_entry),
   extra: $L.listv(arg_entry),
   address_limit: int,
   file_size_limit: int,
   open_path: ptr, open_fd: int,
   stdin_cfg: stream_config(sin),
   stdout_cfg: stream_config(sout),
   stderr_cfg: stream_config(serr))
  : $R.result(spawned(sin, sout, serr), int) = let
  val @(argv_b, argc, argv_fits) = _build_from_list(argv)
  val @(argv_arr, _) = $B.into_arr(argv_b)
  val @(fz_a, bv_a) = $A.freeze<byte>(argv_arr)
  val @(envp_b, extra_c, extra_fits) = _build_from_list(extra)
  val @(envp_arr, _) = $B.into_arr(envp_b)
  val @(fz_e, bv_e) = $A.freeze<byte>(envp_arr)
  val r = (if argv_fits && extra_fits then
    _spawn_raw_proved(nul | path, bv_a, argc, bv_e, ~(extra_c + 1), address_limit, file_size_limit, open_path, open_fd, stdin_cfg, stdout_cfg, stderr_cfg)
    else _spawned_too_big(stdin_cfg, stdout_cfg, stderr_cfg)): $R.result(spawned(sin, sout, serr), int)
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
in r end

(* The published proved spawns are the unreaped ones with the child given as a
   child (unreaped-child) *)
implement spawn_inherit_env_with_unreaped {sin}{sout}{serr}{lp}{np}{cs}{k}
  (nul | path, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg) =
  _spawn_env_with(nul | path, argv, extra, ~1, ~1, the_null_ptr, ~1, stdin_cfg, stdout_cfg, stderr_cfg)

implement spawn_proved {sin}{sout}{serr}{lp}{np}{cs}{k}
  (nul | path, argv, envp, stdin_cfg, stdout_cfg, stderr_cfg) =
  _spawned_as_pipes(spawn_unreaped(nul | path, argv, envp, stdin_cfg, stdout_cfg, stderr_cfg))

implement spawn_inherit_env_proved {sin}{sout}{serr}{lp}{np}{cs}{k}
  (nul | path, argv, stdin_cfg, stdout_cfg, stderr_cfg) =
  _spawned_as_pipes(spawn_inherit_env_unreaped(nul | path, argv, stdin_cfg, stdout_cfg, stderr_cfg))

implement spawn_with_opened_path {sin}{sout}{serr}{lp}{np}{cs}{k}{lo}{no}{os}{ko}{fd}
  (nul, open_nul | path, open_path, open_fd, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg) =
  _spawn_env_with(nul | path, argv, extra, ~1, ~1,
     $UNSAFE.castvwtp1{ptr}(open_path) , open_fd,
    stdin_cfg, stdout_cfg, stderr_cfg)

implement spawn_inherit_env_with_proved {sin}{sout}{serr}{lp}{np}{cs}{k}
  (nul | path, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg) =
  _spawned_as_pipes(spawn_inherit_env_with_unreaped(nul | path, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg))

implement spawn_inherit_env_with_address_limit {sin}{sout}{serr}{lp}{np}{cs}{k}{bytes}
  (nul | path, argv, extra, address_limit_bytes, stdin_cfg, stdout_cfg, stderr_cfg) =
  _spawned_as_pipes(_spawn_env_with(nul | path, argv, extra, address_limit_bytes, ~1, the_null_ptr, ~1, stdin_cfg, stdout_cfg, stderr_cfg))

implement spawn_inherit_env_with_file_size_limit {sin}{sout}{serr}{lp}{np}{cs}{k}{bytes}
  (nul | path, argv, extra, file_size_limit_bytes, stdin_cfg, stdout_cfg, stderr_cfg) =
  _spawned_as_pipes(_spawn_env_with(nul | path, argv, extra, ~1, file_size_limit_bytes, the_null_ptr, ~1, stdin_cfg, stdout_cfg, stderr_cfg))

(* spawn-directory: both NULs proved, the C reads path and directory as strings. *)
implement spawn_in_directory_proved {sin}{sout}{serr}{lp}{np}{cs}{k}{ld}{nd}{ds}{kd}
  (nul, directory_nul | path, directory, argv, extra, stdin_cfg, stdout_cfg, stderr_cfg) = let
  val @(argv_b, argc, argv_fits) = _build_from_list(argv)
  val @(argv_arr, _) = $B.into_arr(argv_b)
  val @(fz_a, bv_a) = $A.freeze<byte>(argv_arr)
  val @(envp_b, extra_c, extra_fits) = _build_from_list(extra)
  val @(envp_arr, _) = $B.into_arr(envp_b)
  val @(fz_e, bv_e) = $A.freeze<byte>(envp_arr)
  val r = (if argv_fits && extra_fits then
    _spawn_ptrs(
       $UNSAFE.castvwtp1{ptr}(path) ,
       $UNSAFE.castvwtp1{ptr}(directory) ,
       $UNSAFE.castvwtp1{ptr}(bv_a) , argc,
       $UNSAFE.castvwtp1{ptr}(bv_e) , ~(extra_c + 1), ~1, ~1,
      stdin_cfg, stdout_cfg, stderr_cfg)
    else let
      val () = _consume_cfg(stdin_cfg)
      val () = _consume_cfg(stdout_cfg)
      val () = _consume_cfg(stderr_cfg)
    in spawn_failed(E2BIG) end): spawn_outcome(sin, sout, serr)
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
in r end

implement exec_inherit_env_with {lp}{np}{cs}{k} (nul | path, argv, extra) = let
  val @(argv_b, argc, argv_fits) = _build_from_list(argv)
  val @(argv_arr, _) = $B.into_arr(argv_b)
  val @(fz_a, bv_a) = $A.freeze<byte>(argv_arr)
  val @(extra_b, extra_c, extra_fits) = _build_from_list(extra)
  val @(extra_arr, _) = $B.into_arr(extra_b)
  val @(fz_e, bv_e) = $A.freeze<byte>(extra_arr)
  val e = (if argv_fits && extra_fits then
     $extfcall([e:pos] int e, "_proc_exec",
      $UNSAFE.castvwtp1{ptr}(path),
      $UNSAFE.castvwtp1{ptr}(bv_a), argc,
      $UNSAFE.castvwtp1{ptr}(bv_e), extra_c) 
    else E2BIG): [e:pos] int e
  val () = $A.drop<byte>(fz_a, bv_a)
  val () = $A.free<byte>($A.thaw<byte>(fz_a))
  val () = $A.drop<byte>(fz_e, bv_e)
  val () = $A.free<byte>($A.thaw<byte>(fz_e))
in e end

(* ============================================================
   Clocks (process#120, keyword: clock)
   ============================================================ *)


%{#
#ifndef _PROCESS_CLOCK_DEFINED
#define _PROCESS_CLOCK_DEFINED
#include <errno.h>
#include <time.h>
/* clock: clock_gettime of CLOCK_REALTIME (wall) or CLOCK_MONOTONIC, decoded
   once: kind 0 read (tv_nsec in [0, 1e9)), 1 failed (errno in *error),
   2 read with tv_nsec out of that range (both raw). */
static int _proc_clock_read(int wall, long long *seconds, long long *nanoseconds, int *error) {
  struct timespec now;
  if (clock_gettime(wall ? CLOCK_REALTIME : CLOCK_MONOTONIC, &now) != 0) {
    *error = errno; return 1;
  }
  *seconds = (long long)now.tv_sec;
  *nanoseconds = (long long)now.tv_nsec;
  if (now.tv_nsec < 0 || now.tv_nsec >= 1000000000L) return 2;
  return 0;
}
/* clock: kind 0's nanoseconds, in range by _proc_clock_read's decoding. */
static int _proc_clock_nanoseconds(long long nanoseconds) { return (int)nanoseconds; }
/* clock wait: nanosleep, resumed with what is left after EINTR; 0 or errno. */
static int _proc_clock_wait(int seconds, int nanoseconds) {
  struct timespec want, left;
  want.tv_sec = seconds;
  want.tv_nsec = nanoseconds;
  while (nanosleep(&want, &left) != 0) {
    if (errno != EINTR) return errno;
    want = left;
  }
  return 0;
}
#endif
%}


(* A reading of the monotonic clock (CLOCK_MONOTONIC: never set, never
   stepped, from an unspecified start), each outcome its own constructor.
   monotonic_at: seconds and nanoseconds (under 1000000000) since the start.
   monotonic_failed: clock_gettime failed with that errno.
   monotonic_unexpected: it answered nanoseconds outside [0, 1000000000),
   kept raw with the seconds. Its own type, so it is never taken for a wall
   reading. *)





(* A reading of the wall clock (CLOCK_REALTIME: seconds since 1970-01-01
   UTC, which the system may set or step), each outcome its own constructor,
   as for monotonic_reading. *)





(* The answer of a clock wait: the time has passed, or nanosleep failed
   with that errno (an interruption by a signal is resumed, not a failure). *)




(* Reads the monotonic clock. *)


(* Reads the wall clock. *)


(* Waits for seconds and nanoseconds (under 1000000000) of time, the
   arguments of nanosleep, so a wait it refuses (EINVAL) has no type. *)



implement monotonic_now() = let
  var seconds: llint = 0LL
  var nanoseconds: llint = 0LL
  var error: int = 0
  val kind =  $extfcall(int, "_proc_clock_read", 0, addr@seconds, addr@nanoseconds, addr@error) 
in
  if kind = 0 then monotonic_at(seconds, 
    $extfcall([ns:nat | ns < 1000000000] int ns, "_proc_clock_nanoseconds", nanoseconds) )
  else if kind = 1 then monotonic_failed(error)
  else monotonic_unexpected(seconds, nanoseconds)
end

implement wall_now() = let
  var seconds: llint = 0LL
  var nanoseconds: llint = 0LL
  var error: int = 0
  val kind =  $extfcall(int, "_proc_clock_read", 1, addr@seconds, addr@nanoseconds, addr@error) 
in
  if kind = 0 then wall_at(seconds, 
    $extfcall([ns:nat | ns < 1000000000] int ns, "_proc_clock_nanoseconds", nanoseconds) )
  else if kind = 1 then wall_failed(error)
  else wall_unexpected(seconds, nanoseconds)
end

implement clock_wait {s}{ns} (seconds, nanoseconds) = let
  val e =  $extfcall(int, "_proc_clock_wait", seconds, nanoseconds) 
in
  if e = 0 then clock_waited() else clock_wait_failed(e)
end

(* ============================================================
   Run or fail (process#130, keyword: run-or-fail)
   ============================================================ *)


%{#
#ifndef _PROCESS_RUN_OR_FAIL_DEFINED
#define _PROCESS_RUN_OR_FAIL_DEFINED
#include <errno.h>
#include <poll.h>
#include <unistd.h>
/* run-or-fail: waits (poll) until the child's stdout (output_fd) or stderr
   (error_fd) can be read, a stream that has ended being < 0 (poll skips it),
   and reads once from it into buf[0, len): the count, 0 when that stream
   ended. The kind (*stream) is 0 for stdout, 1 for stderr, 2 when poll or
   read failed (the errno in *error, the count 0); _read_ready decodes it once.
   Both calls are retried on EINTR. Trusted: the count is at most len, and buf
   holds len bytes. poll, not a thread per stream (Go) or Python's
   communicate: one process, no threads, POSIX on Linux, macOS and the BSDs. */
static int _proc_read_ready(int output_fd, int error_fd, char *buf, int len,
                            int *stream, int *error) {
  struct pollfd fds[2];
  int r, which;
  ssize_t n;
  fds[0].fd = output_fd; fds[0].events = POLLIN; fds[0].revents = 0;
  fds[1].fd = error_fd; fds[1].events = POLLIN; fds[1].revents = 0;
  do { r = poll(fds, 2, -1); } while (r < 0 && errno == EINTR);
  if (r < 0) { *stream = 2; *error = errno; return 0; }
  which = fds[0].revents ? 0 : 1;
  do { n = read(fds[which].fd, buf, (size_t)len); } while (n < 0 && errno == EINTR);
  if (n < 0) { *stream = 2; *error = errno; return 0; }
  *stream = which;
  return (int)n;
}
#endif
%}


(* run-or-fail: how a run that did not succeed ended, each kind its own
   constructor. run_not_started: the spawn's errno (ENOENT, 2, for a program
   found nowhere on PATH). run_exited: a status other than 0. run_signaled: the
   signal that ended it. run_wait_failed: waitpid's errno. run_wait_unexpected:
   the raw status waitpid answered, neither an exit nor a signal.
   run_output_failed: poll or read of its stdout or stderr failed, the errno.
   run_output_too_long: it wrote more than _OUTPUT_MAX bytes to them, together.
   run_output_unexpected: the C that reads them answered a kind that is none of
   stdout, stderr or a failure, kept raw. *)










(* run-or-fail: the error of run_or_fail: the command (the program and its
   arguments, joined by spaces), how it ended, and what it wrote to stderr. *)



(* run-or-fail: runs the program (a name without '/' is looked up on PATH)
   with the arguments (the program is added before them as argv[0]), the
   parent's environment, stdin /dev/null, and stdout and stderr read until
   both end; then waits for it. Its stdout when it exited with status 0, else
   the failure (run_failure_message says it). Added beside the spawn and wait
   API, which it calls (spawn_inherit_env_unreaped, unreaped_wait) and leaves
   unchanged. Tested by the $UNITTEST.run block at the end of this file (bats
   test), tests/dynamic/runorfail (valgrind) and tests/static accept/run-end-all,
   reject/run-end-not-matched. *)



(* run-or-fail: the message of a failure, in one place: "<command> failed:
   <what>", a line; its stderr, or a line that it wrote none; "next step:
   <step>", a line. Each kind has its own words and its own step. *)


(* run-or-fail-keeping-output (process#133): the error of
   run_or_fail_keeping_output: the command, how it ended, what it wrote to
   stdout, and what it wrote to stderr. run_failure is unchanged (the overlap
   rule) and this is the value beside it that holds the stdout too. *)



(* run-or-fail-keeping-output: run_or_fail whose failure holds the stdout the
   run wrote before it ended, whatever the end (an exit with a status, a
   signal, a wait that failed, a reading that failed); a program that could not
   start holds none. The same run as run_or_fail, which is this call with the
   stdout dropped from a failure. Tested by the $UNITTEST.run block at the end
   of this file, tests/dynamic/runorfailkeep (valgrind) and tests/static
   accept/run-keeping-end-all, reject/run-keeping-output-not-freed. *)



(* run-or-fail-keeping-output: the message of a failure, as run_failure_message's
   with the stdout under its own heading before the stderr: "its standard
   output:" and its lines, or a line that it wrote none. *)


(* run-status (process#137): an exit of any status, status 0 included, with the
   stdout and the stderr the run wrote: an answer, not a failure. *)



(* run-status: run_or_fail with every exit an answer, as Python's subprocess.run
   without check, Rust's Command::output and Go's ExitError are: the status
   and what it wrote, for an exit of any status, and the failure only for a
   run that did not exit (could not be started, ended by a signal, a wait or a
   read that failed, a status that is neither), which run_failure_message says;
   an exit is never a run_failure. The same run as run_or_fail and
   run_or_fail_keeping_output, which are this call with an exit other than 0
   made a failure. Calls spawn_inherit_env_unreaped and unreaped_wait and
   leaves them and run_or_fail unchanged. Tested by the $UNITTEST.run block at
   the end of this file, tests/dynamic/runstatus (valgrind) and tests/static
   accept/run-exit-all, reject/run-exit-not-freed. *)



(* run-status: frees a run_exit, its stdout and its stderr *)


(* run-or-fail-directory (process#132): how a run in a directory did not
   succeed. run_directory_not_entered: the child could not enter the directory,
   chdir's errno (ENOENT for a missing one, ENOTDIR for a file); nothing ran.
   run_directory_ended: the run started in it and ended as run_or_fail's does,
   in the run_end of that kind. A type beside run_end, so run_end's constructors
   are unchanged (the overlap rule). *)




(* run-or-fail-directory: the error of run_or_fail_in_directory: the command
   (as run_failure's), the directory, how it ended, and what it wrote to stderr. *)



(* run-or-fail-directory: run_or_fail with the child started in directory (a
   relative one is taken from this process's working directory; a relative
   program path or PATH entry is then taken from it; this process's directory
   is unchanged). The stdout of an exit with status 0, else the failure
   (run_directory_failure_message says it). The strings' NULs are proved inside
   (path_of_string_proved), so a caller passes the two strings and nothing
   else. Calls spawn_in_directory_proved and child_wait_outcome and leaves them
   and run_or_fail unchanged. Tested by the $UNITTEST.run block at the end of
   this file, tests/dynamic/runorfaildir (valgrind) and tests/static
   accept/run-directory-end-all, reject/run-directory-end-not-matched. *)




(* run-or-fail-directory: the message of a failure, as run_failure_message's
   with the directory named: "<command> failed in <directory>: <what>", then
   the same stderr lines and "next step:" line. A directory that could not be
   entered has its own words and its own step. *)


(* run-or-fail-keeping-output: run_directory_failure with the stdout the run
   wrote before it ended, beside it as run_failure_with_output is beside
   run_failure: the command, the directory, how it ended, stdout and stderr. *)




(* run-or-fail-keeping-output: run_or_fail_in_directory whose failure holds the
   stdout, as run_or_fail_keeping_output's does; a directory that could not be
   entered and a program that could not start hold none. *)




(* run-or-fail-keeping-output: the message of such a failure, as
   run_directory_failure_message's with the stdout under its own heading. *)


(* run-directory-bytes (process#138): the directory as bytes, with its NUL
   proved in their own cells (NUL_AT, made by path_of_string_proved or by
   setting a zero in an array's cells) and a cborrow of those cells, as
   spawn_in_directory_proved takes it; directory_size is the number of cells,
   the one the proof and the borrow state. Beside the string forms, which are
   unchanged (the overlap rule): a directory that is bytes of a program's
   arguments, made at run time, is given as it is. The failure names the
   directory by its bytes before the first zero. The NUL of another array than
   the directory's is rejected (tests/static/reject/run-directory-nul-other-array). *)








(* run-directory-bytes: run_or_fail_in_directory_proved whose failure holds the
   stdout, as run_or_fail_in_directory_keeping_output's does *)








(* run-directory-bytes: run_status in a directory given as bytes: an exit of
   any status is the answer (run_exit), and only a run that did not exit, or
   whose directory could not be entered, is the failure. *)








(* run-or-fail: the bytes read from a child's stream at a time, and the most
   its stdout and stderr may hold together: the bytes read are an int, and the
   bound is _drain's termination metric *)
#define _READ_SIZE 65536
#define _OUTPUT_MAX 1073741824

fn _rope_free (r: $B.sized_rope): void = $B.rope_sized_list_free($B.sized_rope_chunks(r))

(* run-or-fail: the arguments, each appended to command after a space; the
   list is given back as it was *)
fun _arguments_shown {n:nat} .<n>.
  (command: !$B.sized_rope, xs: $L.list_vt(arg_entry, n)): $L.list_vt(arg_entry, n) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_nil()
  | ~$L.list_vt_cons(@(entry, used), rest) => let
      val () = $B.sized_rope_put(command, 32)
      val @(frozen, view) = $A.freeze<byte>(entry)
      val () = $B.sized_rope_copy(command, view, 0, used)
      val () = $A.drop<byte>(frozen, view)
      val entry = $A.thaw<byte>(frozen)
    in $L.list_vt_cons(@(entry, used), _arguments_shown(command, rest)) end

(* run-or-fail: how the reading of a child's streams ended *)
datavtype _drained =
  | _drained_all of ()
  | _drain_failed of (int)
  | _drain_too_long of ()
  | _drain_unexpected of (int)

(* run-or-fail: one answer of _proc_read_ready, decoded once: count bytes of
   stdout or of stderr (0: that stream ended), poll or read failed with the
   errno, or a kind that is none of these, raw *)
datavtype _ready =
  | {k:nat | k <= _READ_SIZE} _ready_output of (int k)
  | {k:nat | k <= _READ_SIZE} _ready_errors of (int k)
  | _ready_failed of (int)
  | _ready_unexpected of (int)

fn _read_ready {l:agz} (buffer: !$A.arr(byte, l, _READ_SIZE), output_fd: int, error_fd: int): _ready = let
  var stream: int = 0
  var error: int = 0
  val count =  $extfcall([k:nat | k <= _READ_SIZE] int k, "_proc_read_ready",
    output_fd, error_fd, $UNSAFE.castvwtp1{ptr}(buffer), _READ_SIZE, addr@stream, addr@error) 
in
  if stream = 0 then _ready_output(count)
  else if stream = 1 then _ready_errors(count)
  else if stream = 2 then _ready_failed(error)
  else _ready_unexpected(stream)
end

(* run-or-fail: reads the child's stdout into output and its stderr into
   errors until both end (a stream that ended is -1, which poll skips), so
   a child that fills one pipe while the other is read does not block. open
   is the streams not yet ended and read the bytes read: each step reads a
   byte or ends a stream, which is the metric. *)
fun _drain {l:agz}{open:nat}{read:nat | read <= _OUTPUT_MAX} .<_OUTPUT_MAX - read, open>.
  (buffer: $A.arr(byte, l, _READ_SIZE), output_fd: int, error_fd: int, open: int open, read: int read,
   output: !$B.sized_rope, errors: !$B.sized_rope): @($A.arr(byte, l, _READ_SIZE), _drained) =
  if open = 0 then @(buffer, _drained_all())
  else (case+ _read_ready(buffer, output_fd, error_fd) of
    | ~_ready_failed(errno) => @(buffer, _drain_failed(errno))
    | ~_ready_unexpected(kind) => @(buffer, _drain_unexpected(kind))
    | ~_ready_output(count) =>
      if count = 0 then _drain(buffer, ~1, error_fd, open - 1, read, output, errors)
      else if read + count > _OUTPUT_MAX then @(buffer, _drain_too_long())
      else let
        val @(frozen, view) = $A.freeze<byte>(buffer)
        val () = $B.sized_rope_copy(output, view, 0, count)
        val () = $A.drop<byte>(frozen, view)
      in _drain($A.thaw<byte>(frozen), output_fd, error_fd, open, read + count, output, errors) end
    | ~_ready_errors(count) =>
      if count = 0 then _drain(buffer, output_fd, ~1, open - 1, read, output, errors)
      else if read + count > _OUTPUT_MAX then @(buffer, _drain_too_long())
      else let
        val @(frozen, view) = $A.freeze<byte>(buffer)
        val () = $B.sized_rope_copy(errors, view, 0, count)
        val () = $A.drop<byte>(frozen, view)
      in _drain($A.thaw<byte>(frozen), output_fd, error_fd, open, read + count, output, errors) end)

(* run-or-fail: the raw descriptor of a pipe's end *)
fn _pipe_raw (p: !pipe_end(true)): int = let
  val+ @pipe_fd(f) = p
  val+ @$F.fd_mk(raw) = f
  val r = raw
  prval () = fold@(f)
  prval () = fold@(p)
in r end

(* run-or-fail: a wait's outcome that is not said, as the reading of the
   streams failed first (the run_end says that) *)
fn _outcome_free (outcome: child_outcome): void =
  case+ outcome of
  | ~child_exited(_) => ()
  | ~child_signaled(_) => ()
  | ~child_wait_failed(_) => ()
  | ~child_wait_unexpected(_) => ()

(* run-status: a run that exited, with any status, before it is told a success
   or a failure: the command, the status, the stdout and the stderr *)
datavtype _exited =
  | _exited_mk of ($B.sized_rope, int, $B.sized_rope, $B.sized_rope)

(* run-or-fail: how a run whose streams were read ended, from how the reading
   ended and how the child ended: an exit of any status, or the failure of every
   other end, with as much of its stdout as was read (process#133). The one
   place that tells an exit from the rest, for run_status and run_or_fail. *)
fn _ended_of (command: $B.sized_rope, drained: _drained, outcome: child_outcome,
  output: $B.sized_rope, errors: $B.sized_rope): $R.result(_exited, run_failure_with_output) =
  case+ drained of
  | ~_drain_failed(errno) => let
      val () = _outcome_free(outcome)
    in $R.err(run_failure_with_output_mk(command, run_output_failed(errno), output, errors)) end
  | ~_drain_too_long() => let
      val () = _outcome_free(outcome)
    in $R.err(run_failure_with_output_mk(command, run_output_too_long(), output, errors)) end
  | ~_drain_unexpected(kind) => let
      val () = _outcome_free(outcome)
    in $R.err(run_failure_with_output_mk(command, run_output_unexpected(kind), output, errors)) end
  | ~_drained_all() => (case+ outcome of
      | ~child_exited(status) => $R.ok(_exited_mk(command, status, output, errors))
      | ~child_signaled(signal) =>
        $R.err(run_failure_with_output_mk(command, run_signaled(signal), output, errors))
      | ~child_wait_failed(errno) =>
        $R.err(run_failure_with_output_mk(command, run_wait_failed(errno), output, errors))
      | ~child_wait_unexpected(status) =>
        $R.err(run_failure_with_output_mk(command, run_wait_unexpected(status), output, errors)))

(* run-or-fail: the answer of a run that ended: its stdout for an exit of 0, and
   kept in the failure of every other end, an exit with a status among them *)
fn _answered (ended: $R.result(_exited, run_failure_with_output))
  : $R.result($B.sized_rope, run_failure_with_output) =
  case+ ended of
  | ~$R.err(failure) => $R.err(failure)
  | ~$R.ok(exited) => let
      val+ ~_exited_mk(command, status, output, errors) = exited
    in
      if status = 0 then let
        val () = _rope_free(command)
        val () = _rope_free(errors)
      in $R.ok(output) end
      else $R.err(run_failure_with_output_mk(command, run_exited(status), output, errors))
    end

fn _answer_of (command: $B.sized_rope, drained: _drained, outcome: child_outcome,
  output: $B.sized_rope, errors: $B.sized_rope): $R.result($B.sized_rope, run_failure_with_output) =
  _answered(_ended_of(command, drained, outcome, output, errors))

(* run-or-fail: a failure without the stdout it kept, the run_failure of
   run_or_fail *)
fn _failure_without_output (failure: run_failure_with_output): run_failure = let
  val+ ~run_failure_with_output_mk(command, ending, output, errors) = failure
  val () = _rope_free(output)
in run_failure_mk(command, ending, errors) end

fn _without_output (answer: $R.result($B.sized_rope, run_failure_with_output))
  : $R.result($B.sized_rope, run_failure) =
  case+ answer of
  | ~$R.ok(output) => $R.ok(output)
  | ~$R.err(failure) => $R.err(_failure_without_output(failure))

(* run-or-fail: reads both pipes of a child to their ends and closes them *)
fn _read_both (output_end: pipe_end(true), error_end: pipe_end(true))
  : @($B.sized_rope, $B.sized_rope, _drained) = let
  val output = $B.sized_rope_create()
  val errors = $B.sized_rope_create()
  val @(buffer, drained) = _drain($A.alloc<byte>(_READ_SIZE),
    _pipe_raw(output_end), _pipe_raw(error_end), 2, 0, output, errors)
  val () = $A.free<byte>(buffer)
  (* closed before the wait, so a child still writing after a failed read ends *)
  val () = pipe_end_close(output_end)
  val () = pipe_end_close(error_end)
in @(output, errors, drained) end

(* run-or-fail: the run itself, for each call that answers it: spawned,
   its streams read, waited for, and told an exit or not *)
fn _run_ended {sn:nat | sn < $B.BUILDER_CAP}
  (program: string sn, arguments: $L.listv(arg_entry)): $R.result(_exited, run_failure_with_output) = let
  val command = $B.sized_rope_create()
  val () = $B.sized_rope_bput(command, program)
  val arguments = _arguments_shown(command, arguments)
  var name = $B.create()
  val () = $B.bput(name, program)
  val @(name_array, name_used) = $B.into_arr(name)
  val (nul | path) = path_of_string_proved(program)
  val @(frozen, view) = $A.barr_freeze(path)
  val spawned = spawn_inherit_env_unreaped(nul | view,
    $L.list_vt_cons(@(name_array, name_used), arguments), dev_null(), pipe_new(), pipe_new())
  val () = $A.cborrow_drop(frozen, view)
  val () = $A.barr_free($A.barr_thaw(frozen))
in
  case+ spawned of
  | ~$R.err(errno) => $R.err(run_failure_with_output_mk(command, run_not_started(errno),
      $B.sized_rope_create(), $B.sized_rope_create()))
  | ~$R.ok(started) => let
      val+ ~spawned_mk(child, input, output_end, error_end) = started
      val () = pipe_end_close(input)
      val @(output, errors, drained) = _read_both(output_end, error_end)
    in _ended_of(command, drained, unreaped_wait(child), output, errors) end
end

implement run_or_fail_keeping_output {sn} (program, arguments) =
  _answered(_run_ended(program, arguments))

implement run_or_fail {sn} (program, arguments) =
  _without_output(run_or_fail_keeping_output(program, arguments))

(* run-status: the answer of a run that ended: the exit of any status, or the
   failure of a run that did not exit, without the stdout (run_failure holds none) *)
fn _status_answered (ended: $R.result(_exited, run_failure_with_output))
  : $R.result(run_exit, run_failure) =
  case+ ended of
  | ~$R.err(failure) => $R.err(_failure_without_output(failure))
  | ~$R.ok(exited) => let
      val+ ~_exited_mk(command, status, output, errors) = exited
      val () = _rope_free(command)
    in $R.ok(run_exit_mk(status, output, errors)) end

implement run_status {sn} (program, arguments) =
  _status_answered(_run_ended(program, arguments))

implement run_exit_free (e) = let
  val+ ~run_exit_mk(_, output, errors) = e
  val () = _rope_free(output)
  val () = _rope_free(errors)
in end

(* run-or-fail: " errno <n> (<strerror>)" *)
fn _put_errno (message: !$B.sized_rope, errno: int): void = let
  var number = $B.create()
  val () = $B.put_int(number, errno)
  val () = $B.sized_rope_bput(message, " errno ")
  val () = $B.sized_rope_append(message, number)
  val text = $A.alloc<byte>(256)
  val used = os_error_text(errno, text, 256)
  val @(frozen, view) = $A.freeze<byte>(text)
  val () = $B.sized_rope_bput(message, " (")
  val () = $B.sized_rope_copy(message, view, 0, used)
  val () = $B.sized_rope_bput(message, ")")
  val () = $A.drop<byte>(frozen, view)
in $A.free<byte>($A.thaw<byte>(frozen)) end

fn _put_number (message: !$B.sized_rope, n: int): void = let
  var number = $B.create()
  val () = $B.put_int(number, n)
in $B.sized_rope_append(message, number) end

(* run-or-fail: what failed, for each kind *)
fn _put_what (message: !$B.sized_rope, ending: !run_end): void =
  case+ ending of
  | run_not_started(errno) => let
      val () = $B.sized_rope_bput(message, "could not be started,")
    in _put_errno(message, errno) end
  | run_exited(status) => let
      val () = $B.sized_rope_bput(message, "exited with status ")
    in _put_number(message, status) end
  | run_signaled(signal) => let
      val () = $B.sized_rope_bput(message, "was killed by signal ")
    in _put_number(message, signal) end
  | run_wait_failed(errno) => let
      val () = $B.sized_rope_bput(message, "could not be waited for,")
    in _put_errno(message, errno) end
  | run_wait_unexpected(status) => let
      val () = $B.sized_rope_bput(message, "waitpid answered status ")
      val () = _put_number(message, status)
    in $B.sized_rope_bput(message, ", which is neither an exit nor a signal") end
  | run_output_failed(errno) => let
      val () = $B.sized_rope_bput(message, "its output could not be read,")
    in _put_errno(message, errno) end
  | run_output_too_long() => let
      val () = $B.sized_rope_bput(message, "it wrote more than ")
      val () = _put_number(message, _OUTPUT_MAX)
    in $B.sized_rope_bput(message, " bytes to stdout and stderr together") end
  | run_output_unexpected(kind) => let
      val () = $B.sized_rope_bput(message, "the reading of its output answered kind ")
      val () = _put_number(message, kind)
    in $B.sized_rope_bput(message, ", which is none of stdout, stderr or a failure") end

(* run-or-fail: the step to take, for each kind *)
fn _put_step (message: !$B.sized_rope, ending: !run_end): void =
  case+ ending of
  | run_not_started(_) =>
    $B.sized_rope_bput(message, "check that the program is installed, executable and on PATH")
  | run_exited(_) =>
    $B.sized_rope_bput(message, "read its standard error above and fix what it names")
  | run_signaled(_) =>
    $B.sized_rope_bput(message, "find what sent the signal (a memory or time limit, a person, a crash) and run it again")
  | run_wait_failed(_) =>
    $B.sized_rope_bput(message, "its end is not known: check that nothing else in this process reaps its children (SIGCHLD ignored, another waitpid), then run it again")
  | run_wait_unexpected(_) =>
    $B.sized_rope_bput(message, "file a bug against bats-lang/process with this message")
  | run_output_failed(_) =>
    $B.sized_rope_bput(message, "its output is lost: check this process's limits (open files, memory), then run it again")
  | run_output_too_long() =>
    $B.sized_rope_bput(message, "have it write its output to a file, and read the file")
  | run_output_unexpected(_) =>
    $B.sized_rope_bput(message, "file a bug against bats-lang/process with this message (_proc_read_ready)")

(* run-or-fail: a kind of end, once said *)
fn _run_end_free (ending: run_end): void =
  case+ ending of
  | ~run_not_started(_) => ()
  | ~run_exited(_) => ()
  | ~run_signaled(_) => ()
  | ~run_wait_failed(_) => ()
  | ~run_wait_unexpected(_) => ()
  | ~run_output_failed(_) => ()
  | ~run_output_too_long() => ()
  | ~run_output_unexpected(_) => ()

(* run-or-fail: the bytes the chunks hold *)
fun _chunks_size {k:nat} .<k>. (chunks: !$B.rope_sized_list(k)): int =
  case+ chunks of
  | @$B.rope_sized_cons(_, used, rest) => let
      val size = used + _chunks_size(rest)
      prval () = fold@(chunks)
    in size end
  | $B.rope_sized_nil() => 0

(* run-or-fail: appends the chunks' bytes to message and frees them; the last
   byte, or last when they hold none *)
fun _chunks_copy {k:nat} .<k>.
  (message: !$B.sized_rope, chunks: $B.rope_sized_list(k), last: int): int =
  case+ chunks of
  | ~$B.rope_sized_nil() => last
  | ~$B.rope_sized_cons(chunk, used, rest) => let
      val @(frozen, view) = $A.freeze<byte>(chunk)
      val () = $B.sized_rope_copy(message, view, 0, used)
      val now = (if used > 0 then byte2int0($A.read<byte>(view, used - 1)) else last): int
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in _chunks_copy(message, rest, now) end

(* run-or-fail: a stream, ending in a newline, under the line that names it;
   or the line that it wrote none *)
fn _put_stream {sh:nat | sh < $B.BUILDER_CAP}{sn:nat | sn < $B.BUILDER_CAP}
  (message: !$B.sized_rope, stream: $B.sized_rope, heading: string sh, none: string sn): void = let
  val chunks = $B.sized_rope_chunks(stream)
in
  if _chunks_size(chunks) = 0 then let
    val () = $B.rope_sized_list_free(chunks)
  in $B.sized_rope_bput(message, none) end
  else let
    val () = $B.sized_rope_bput(message, heading)
    val last = _chunks_copy(message, chunks, 10)
  in if last = 10 then () else $B.sized_rope_put(message, 10) end
end

fn _put_errors (message: !$B.sized_rope, errors: $B.sized_rope): void =
  _put_stream(message, errors, "its standard error:\n", "it wrote nothing to standard error\n")

(* run-or-fail-keeping-output: the stdout, as the stderr is *)
fn _put_output (message: !$B.sized_rope, output: $B.sized_rope): void =
  _put_stream(message, output, "its standard output:\n", "it wrote nothing to standard output\n")

implement run_failure_message (f) = let
  val+ ~run_failure_mk(message, ending, errors) = f
  val () = $B.sized_rope_bput(message, " failed: ")
  val () = _put_what(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _put_errors(message, errors)
  val () = $B.sized_rope_bput(message, "next step: ")
  val () = _put_step(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _run_end_free(ending)
in message end

implement run_failure_with_output_message (f) = let
  val+ ~run_failure_with_output_mk(message, ending, output, errors) = f
  val () = $B.sized_rope_bput(message, " failed: ")
  val () = _put_what(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _put_output(message, output)
  val () = _put_errors(message, errors)
  val () = $B.sized_rope_bput(message, "next step: ")
  val () = _put_step(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _run_end_free(ending)
in message end

(* run-or-fail-directory: a rope of the string's bytes *)
fn _rope_of_string {sn:nat | sn < $B.BUILDER_CAP} (text: string sn): $B.sized_rope = let
  val r = $B.sized_rope_create()
  val () = $B.sized_rope_bput(r, text)
in r end

(* run-directory-bytes: a run that exited, with any status, in a directory
   named by its rope: the directory, the command, the status, stdout, stderr *)
datavtype _exited_in_directory =
  | _exited_in_directory_mk of ($B.sized_rope, $B.sized_rope, int, $B.sized_rope, $B.sized_rope)

(* run-or-fail-directory: the end of a run that started in directory, as
   run_or_fail's, with the directory said in its failure *)
fn _directory_ended (directory: $B.sized_rope, ended: $R.result(_exited, run_failure_with_output))
  : $R.result(_exited_in_directory, run_directory_failure_with_output) =
  case+ ended of
  | ~$R.ok(exited) => let
      val+ ~_exited_mk(command, status, output, errors) = exited
    in $R.ok(_exited_in_directory_mk(directory, command, status, output, errors)) end
  | ~$R.err(failure) => let
      val+ ~run_failure_with_output_mk(command, ending, output, errors) = failure
    in $R.err(run_directory_failure_with_output_mk(command, directory, run_directory_ended(ending), output, errors)) end

(* run-or-fail-directory: the answer of a run in a directory that ended: its
   stdout for an exit of 0, and kept in the failure of every other end *)
fn _directory_answered (ended: $R.result(_exited_in_directory, run_directory_failure_with_output))
  : $R.result($B.sized_rope, run_directory_failure_with_output) =
  case+ ended of
  | ~$R.err(failure) => $R.err(failure)
  | ~$R.ok(exited) => let
      val+ ~_exited_in_directory_mk(directory, command, status, output, errors) = exited
    in
      if status = 0 then let
        val () = _rope_free(directory)
        val () = _rope_free(command)
        val () = _rope_free(errors)
      in $R.ok(output) end
      else $R.err(run_directory_failure_with_output_mk(command, directory,
        run_directory_ended(run_exited(status)), output, errors))
    end

(* run-or-fail-directory: a failure without the stdout it kept, the
   run_directory_failure of run_or_fail_in_directory *)
fn _directory_failure_without_output (failure: run_directory_failure_with_output): run_directory_failure = let
  val+ ~run_directory_failure_with_output_mk(command, directory, ending, output, errors) = failure
  val () = _rope_free(output)
in run_directory_failure_mk(command, directory, ending, errors) end

fn _directory_without_output (answer: $R.result($B.sized_rope, run_directory_failure_with_output))
  : $R.result($B.sized_rope, run_directory_failure) =
  case+ answer of
  | ~$R.ok(output) => $R.ok(output)
  | ~$R.err(failure) => $R.err(_directory_failure_without_output(failure))

(* run-directory-bytes: the answer of a run in a directory that ended: the exit
   of any status, or the failure, without the stdout *)
fn _directory_status_answered (ended: $R.result(_exited_in_directory, run_directory_failure_with_output))
  : $R.result(run_exit, run_directory_failure) =
  case+ ended of
  | ~$R.err(failure) => $R.err(_directory_failure_without_output(failure))
  | ~$R.ok(exited) => let
      val+ ~_exited_in_directory_mk(directory, command, status, output, errors) = exited
      val () = _rope_free(directory)
      val () = _rope_free(command)
    in $R.ok(run_exit_mk(status, output, errors)) end

(* run-directory-bytes: the directory's bytes before the first zero, as the C
   reads them; each byte is read at an index the size bounds *)
fun _directory_shown {ld:agz}{nd:nat}{ds:$A.cells}{i:nat | i <= nd} .<nd - i>.
  (directory: !$A.cborrow(ld, nd, ds), size: int nd, at: int i, shown: !$B.sized_rope): void =
  if at >= size then ()
  else let
    val (_ | value) = $A.cborrow_get(directory, at)
  in
    if value = 0 then ()
    else let
      val () = $B.sized_rope_put(shown, value)
    in _directory_shown(directory, size, at + 1, shown) end
  end

(* run-or-fail-directory: the run itself in a directory, for each call that
   answers it, as _run_ended is for the calls that name none: shown is the
   directory as the failure says it *)
fn _run_ended_in_directory {sn:nat | sn < $B.BUILDER_CAP}
  {ld:agz}{nd:pos}{ds:$A.cells}{kd:nat | kd < nd}
  (directory_nul: NUL_AT(ds, nd, kd) |
   program: string sn, shown: $B.sized_rope, directory: !$A.cborrow(ld, nd, ds),
   arguments: $L.listv(arg_entry))
  : $R.result(_exited_in_directory, run_directory_failure_with_output) = let
  val command = $B.sized_rope_create()
  val () = $B.sized_rope_bput(command, program)
  val arguments = _arguments_shown(command, arguments)
  var name = $B.create()
  val () = $B.bput(name, program)
  val @(name_array, name_used) = $B.into_arr(name)
  val (nul | path) = path_of_string_proved(program)
  val @(frozen, view) = $A.barr_freeze(path)
  val spawned = spawn_in_directory_proved(nul, directory_nul | view, directory,
    $L.list_vt_cons(@(name_array, name_used), arguments), $L.list_vt_nil(),
    dev_null(), pipe_new(), pipe_new())
  val () = $A.cborrow_drop(frozen, view)
  val () = $A.barr_free($A.barr_thaw(frozen))
in
  case+ spawned of
  | ~spawn_failed(errno) =>
    $R.err(run_directory_failure_with_output_mk(command, shown,
      run_directory_ended(run_not_started(errno)), $B.sized_rope_create(), $B.sized_rope_create()))
  | ~spawn_directory_failed(errno) =>
    $R.err(run_directory_failure_with_output_mk(command, shown,
      run_directory_not_entered(errno), $B.sized_rope_create(), $B.sized_rope_create()))
  | ~spawn_started(started) => let
      val+ ~spawn_pipes_mk(child, input, output_end, error_end) = started
      val () = pipe_end_close(input)
      val @(output, errors, drained) = _read_both(output_end, error_end)
    in _directory_ended(shown, _ended_of(command, drained, child_wait_outcome(child), output, errors)) end
end

(* run-directory-bytes: the directory a string names, as a path with its NUL
   proved, run through _run_ended_in_directory *)
fn _run_ended_in_directory_of_string {sn:nat | sn < $B.BUILDER_CAP}{sd:nat | sd < $B.BUILDER_CAP}
  (program: string sn, directory: string sd, arguments: $L.listv(arg_entry))
  : $R.result(_exited_in_directory, run_directory_failure_with_output) = let
  val (directory_nul | directory_path) = path_of_string_proved(directory)
  val @(directory_frozen, directory_view) = $A.barr_freeze(directory_path)
  val ended = _run_ended_in_directory(directory_nul | program, _rope_of_string(directory), directory_view, arguments)
  val () = $A.cborrow_drop(directory_frozen, directory_view)
  val () = $A.barr_free($A.barr_thaw(directory_frozen))
in ended end

(* run-directory-bytes: the same for a directory given as bytes *)
fn _run_ended_in_directory_of_bytes {sn:nat | sn < $B.BUILDER_CAP}
  {ld:agz}{nd:pos}{ds:$A.cells}{kd:nat | kd < nd}
  (directory_nul: NUL_AT(ds, nd, kd) |
   program: string sn, directory: !$A.cborrow(ld, nd, ds), directory_size: int nd,
   arguments: $L.listv(arg_entry))
  : $R.result(_exited_in_directory, run_directory_failure_with_output) = let
  val shown = $B.sized_rope_create()
  val () = _directory_shown(directory, directory_size, 0, shown)
in _run_ended_in_directory(directory_nul | program, shown, directory, arguments) end

implement run_or_fail_in_directory_keeping_output {sn}{sd} (program, directory, arguments) =
  _directory_answered(_run_ended_in_directory_of_string(program, directory, arguments))

implement run_or_fail_in_directory_keeping_output_proved {sn}{ld}{nd}{ds}{kd}
  (directory_nul | program, directory, directory_size, arguments) =
  _directory_answered(_run_ended_in_directory_of_bytes(directory_nul | program, directory, directory_size, arguments))

implement run_or_fail_in_directory_proved {sn}{ld}{nd}{ds}{kd}
  (directory_nul | program, directory, directory_size, arguments) =
  _directory_without_output(run_or_fail_in_directory_keeping_output_proved(directory_nul |
    program, directory, directory_size, arguments))

implement run_status_in_directory_proved {sn}{ld}{nd}{ds}{kd}
  (directory_nul | program, directory, directory_size, arguments) =
  _directory_status_answered(_run_ended_in_directory_of_bytes(directory_nul | program, directory, directory_size, arguments))

implement run_or_fail_in_directory {sn}{sd} (program, directory, arguments) =
  _directory_without_output(run_or_fail_in_directory_keeping_output(program, directory, arguments))

(* run-or-fail-directory: what failed, for each kind; a run that started says
   it as run_or_fail does *)
fn _put_directory_what (message: !$B.sized_rope, ending: !run_directory_end): void =
  case+ ending of
  | run_directory_not_entered(errno) => let
      val () = $B.sized_rope_bput(message, "the directory could not be entered,")
    in _put_errno(message, errno) end
  | run_directory_ended(inner) => _put_what(message, inner)

fn _put_directory_step (message: !$B.sized_rope, ending: !run_directory_end): void =
  case+ ending of
  | run_directory_not_entered(_) =>
    $B.sized_rope_bput(message, "check that the directory exists, is a directory and may be entered")
  | run_directory_ended(inner) => _put_step(message, inner)

fn _directory_end_free (ending: run_directory_end): void =
  case+ ending of
  | ~run_directory_not_entered(_) => ()
  | ~run_directory_ended(inner) => _run_end_free(inner)

implement run_directory_failure_with_output_message (f) = let
  val+ ~run_directory_failure_with_output_mk(message, directory, ending, output, errors) = f
  val () = $B.sized_rope_bput(message, " failed in ")
  val _ = _chunks_copy(message, $B.sized_rope_chunks(directory), 10)
  val () = $B.sized_rope_bput(message, ": ")
  val () = _put_directory_what(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _put_output(message, output)
  val () = _put_errors(message, errors)
  val () = $B.sized_rope_bput(message, "next step: ")
  val () = _put_directory_step(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _directory_end_free(ending)
in message end

implement run_directory_failure_message (f) = let
  val+ ~run_directory_failure_mk(message, directory, ending, errors) = f
  val () = $B.sized_rope_bput(message, " failed in ")
  val _ = _chunks_copy(message, $B.sized_rope_chunks(directory), 10)
  val () = $B.sized_rope_bput(message, ": ")
  val () = _put_directory_what(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _put_errors(message, errors)
  val () = $B.sized_rope_bput(message, "next step: ")
  val () = _put_directory_step(message, ending)
  val () = $B.sized_rope_put(message, 10)
  val () = _directory_end_free(ending)
in message end

(* run-or-fail: the tests of every outcome; each failure's message is
   compared whole (bats test) *)



























































































































































































































































































































































































































































































































































































