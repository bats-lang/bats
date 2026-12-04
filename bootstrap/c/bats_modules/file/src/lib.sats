staload A = "array/src/lib.sats"
staload AR = "arith/src/lib.sats"
staload R = "result/src/lib.sats"





















datatype access =
  | ReadOnly
  | WriteOnly
  | ReadWrite





datatype opening =
  | OpenExisting
  | CreateOrOpen
  | CreateOrTruncate
  | CreateOrAppend
  | TruncateExisting
  | AppendExisting




datatype io_error =
  | NotFound            (* ENOENT *)
  | PermissionDenied    (* EACCES, EPERM *)
  | AlreadyExists       (* EEXIST *)
  | NotADirectory       (* ENOTDIR *)
  | IsADirectory        (* EISDIR *)
  | DirectoryNotEmpty   (* ENOTEMPTY *)
  | ReadOnlyFilesystem  (* EROFS *)
  | FilesystemLoop      (* ELOOP *)
  | InvalidFilename     (* ENAMETOOLONG *)
  | InvalidInput        (* EINVAL *)
  | FileTooLarge        (* EFBIG, EOVERFLOW: a size or time past an int *)
  | StorageFull         (* ENOSPC, EDQUOT *)
  | TooManyOpenFiles    (* EMFILE, ENFILE *)
  | OutOfMemory         (* ENOMEM *)
  | ResourceBusy        (* EBUSY, ETXTBSY *)
  | BrokenPipe          (* EPIPE *)
  | WouldBlock          (* EAGAIN *)
  | BadDescriptor       (* EBADF *)
  | DeviceError         (* EIO *)
  | Unsupported         (* ENOTSUP *)
  | CrossesDevices      (* EXDEV *)
  | Unrecognized        (* any other errno *)


fn io_error_text (e: io_error): string





datavtype fd =
  | fd_mk of (int)





datavtype dir =
  | dir_mk of (ptr)



datavtype entries(int) =
  | {n:nat} entries_mk(n) of (ptr, int n)







fn file_open
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n,
   access: access, opening: opening, mode: int): $R.result(fd, io_error)


datavtype create_new_outcome =
  | CreatedNew of (fd)                (* this call made the file, empty, and opened it *)
  | CreateNewExists                   (* a name was at path (a file, a directory, a symlink, even a dangling one); nothing changed *)
  | CreateNewFailed of (io_error)     (* any other failure: NotFound for a missing parent, ... *)







fn file_create_new
  {lb:agz}{n:pos | n < 1048576}{m:nat | m <= 4095}
  (path: !$A.borrow(byte, lb, n), path_len: int n,
   access: access, mode: int m): create_new_outcome



fn file_read
  {l:agz}{n:pos}{o:addr}
  (f: !fd, buf: !$A.arrx(byte, l, n, o), len: int n): $R.result([k:nat | k <= n] int k, io_error)




fn file_write
  {lb:agz}{n:pos}
  (f: !fd, buf: !$A.borrow(byte, lb, n), len: int n): $R.result(int n, io_error)






datavtype write_outcome(int) =
  | {n:pos} FullWrite(n) of (int n)
  | {w,n:pos | w < n} PartialWrite(n) of (int w, int n)
  | {n:nat} EmptyWrite(n)
  | {n:nat} FailedWrite(n) of (io_error)



fn file_write_outcome
  {lb:agz}{n:nat}
  (f: !fd, buf: !$A.borrow(byte, lb, n), len: int n): write_outcome(n)

fn file_close(f: fd): $R.result(int, io_error)



fn file_size
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): $R.result([s:nat] int s, io_error)


fn fd_size(f: !fd): $R.result([s:nat] int s, io_error)




fn fd_copy(src: !fd, dst: !fd): $R.result([c:nat] int c, io_error)


datavtype read_at_outcome(n: int) =
  | {k:pos | k <= n} ReadAtSome(n) of (int k)   (* buf[0, k) is the file's bytes from the offset *)
  | ReadAtEnd(n) of ()                          (* the offset is at or past the end of the file: no byte *)
  | ReadAtFailed(n) of (io_error)










fn file_read_at
  {l:agz}{n:pos}{o:addr}{high,low:nat | high <= 2147483647; low <= 2147483647}
  (f: !fd, buf: !$A.arrx(byte, l, n, o), len: int n, high: int high, low: int low)
  : read_at_outcome(n)






datatype lock_kind =
  | LockShared
  | LockExclusive



datatype lock_wait =
  | LockWaits
  | LockFailsAtOnce











fn fd_lock(f: !fd, kind: lock_kind, wait: lock_wait): $R.result(int, io_error)


fn fd_unlock(f: !fd): $R.result(int, io_error)





fn dir_open
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): $R.result(dir, io_error)

fn dir_close(d: dir): $R.result(int, io_error)




fn dir_read
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): $R.result([k:nat] entries(k), io_error)

fn entries_count {n:int} (es: !entries(n)): int n




stadef ENTRY_NAME_MAX = 1024



fn entries_name
  {n:int}{i:nat | i < n}{l:agz}{m:int | m >= ENTRY_NAME_MAX}
  (es: !entries(n), i: int i, name_buf: !$A.arr(byte, l, m), max_len: int m): [k:nat | k < ENTRY_NAME_MAX] int k

fn entries_free {n:int} (es: entries(n)): void





fn file_chdir
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): $R.result(int, io_error)



fn file_mtime
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): $R.result(int, io_error)

fn file_exists
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): bool

fn file_mkdir
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n, mode: int): $R.result(int, io_error)



fn file_mode
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): $R.result([m:nat | m <= 4095] int m, io_error)



fn file_chmod
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n, mode: int): $R.result(int, io_error)












datavtype rename_outcome =
  | Renamed                           (* source is now at destination *)
  | RenameFailed of (io_error)        (* nothing moved: CrossesDevices, DirectoryNotEmpty, ... *)





fn file_rename
  {ls,ld:agz}{ns,nd:pos | ns < 1048576; nd < 1048576}
  (source: !$A.borrow(byte, ls, ns), source_len: int ns,
   destination: !$A.borrow(byte, ld, nd), destination_len: int nd): rename_outcome


datavtype remove_outcome =
  | RemovedFile                       (* a file, or a symlink (not its target) *)
  | RemovedEmptyDirectory
  | RemoveFailed of (io_error)        (* DirectoryNotEmpty for a directory with entries *)



fn file_remove
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): remove_outcome



datatype tree_refusal =
  | RefusedRoot
  | RefusedDotName




datavtype remove_tree_outcome =
  | TreeRemoved of (int)                           (* everything is gone: how many entries *)
  | TreeAbsent                                     (* nothing was at path *)
  | TreeRefused of (tree_refusal)                  (* nothing was touched *)
  | TreeFailed of (io_error)                       (* path could not be examined *)
  | TreeLeftMounts of (int, int)                   (* removed, mount points left (the rest is gone) *)
  | TreeLeftSome of (int, int, int, io_error)      (* removed, entries that failed, mount points left, the first failure *)









fn file_remove_tree
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): remove_tree_outcome


datavtype make_directories_outcome =
  | DirectoriesCreated of (int)                    (* how many were made, 1 or more *)
  | DirectoryExisted                               (* every one was there already *)
  | MakeDirectoriesFailed of (io_error)            (* AlreadyExists for a name that is not a directory; those made before stay *)




fn file_make_directories
  {lb:agz}{n:pos | n < 1048576}{m:nat | m <= 4095}
  (path: !$A.borrow(byte, lb, n), path_len: int n, mode: int m): make_directories_outcome


datavtype temp_directory_outcome(path_len: int) =
  | TempDirectoryMade(path_len) of ()
  | TempDirectoryFailed(path_len) of (io_error)




fn file_make_temp_directory
  {lb:agz}{n:pos | n < 1048576}{lo:agz}{m:int | m >= n + 6}
  (name_prefix: !$A.borrow(byte, lb, n), name_prefix_len: int n,
   out: !$A.arr(byte, lo, m), out_size: int m): temp_directory_outcome(n + 6)


datavtype symlink_outcome =
  | SymlinkMade
  | SymlinkFailed of (io_error)       (* AlreadyExists when path is there *)


fn file_symlink
  {lt,lp:agz}{nt,np:pos | nt < 1048576; np < 1048576}
  (target: !$A.borrow(byte, lt, nt), target_len: int nt,
   path: !$A.borrow(byte, lp, np), path_len: int np): symlink_outcome


datavtype read_link_outcome(m: int) =
  | {k:nat | k < m} LinkTarget(m) of (int k)       (* the target is out[0, k) *)
  | LinkTargetTooLong(m) of ()                     (* it has m bytes or more; nothing is relied on in out *)
  | NotASymlink(m) of ()
  | ReadLinkFailed(m) of (io_error)


fn file_read_link
  {lb:agz}{n:pos | n < 1048576}{lo:agz}{m:pos}
  (path: !$A.borrow(byte, lb, n), path_len: int n,
   out: !$A.arr(byte, lo, m), out_size: int m): read_link_outcome(m)



datatype file_kind =
  | RegularFile
  | Directory
  | Symlink
  | OtherFile                         (* a device, a pipe, a socket *)



datavtype file_info_outcome =
  | {s,m,o:nat | m <= 4095} FileInfo of (file_kind, int s, int m, int o)
  | FileInfoFailed of (io_error)      (* FileTooLarge for a size or an owner past an int *)

fn file_info
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): file_info_outcome





datavtype file_u64 =
  | {a,b,c,d:nat | a < 65536; b < 65536; c < 65536; d < 65536}
    FileU64 of (int a, int b, int c, int d)



datavtype file_birth =
  | {ns:nat | ns < 1000000000} BirthTime of (file_u64, int ns)  (* seconds since the epoch, nanoseconds *)
  | BirthNotReported                  (* the system or the file system gave none for this file *)
  | BirthNotOnPlatform                (* this platform's stat has no birth time *)
  | BirthBeforeEpoch                  (* a time before 1970, which the seconds do not hold *)




datavtype file_info_ext_outcome =
  | {s,m,o:nat | m <= 4095} FileInfoExt of (file_kind, int s, int m, int o, file_u64, file_birth)
  | FileInfoExtFailed of (io_error)   (* FileTooLarge for a size or an owner past an int *)

fn file_info_ext
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): file_info_ext_outcome




datavtype id_change =
  | KeepId
  | {u:nat | u <= 2147483647} SetId of (int u)


datavtype chown_outcome =
  | Chowned                           (* the owner and group are as asked *)
  | ChownFailed of (io_error)         (* PermissionDenied (EPERM) when the caller may not make that change, NotFound, ... *)








fn file_chown
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n,
   owner: id_change, group: id_change): chown_outcome


fn mode_is_executable {m:nat | m <= 4095} (mode: int m): bool


datavtype emptiness_outcome =
  | DirectoryIsEmpty
  | DirectoryHasEntries
  | PathIsNotADirectory               (* including a symlink to a directory *)
  | EmptinessFailed of (io_error)

fn directory_emptiness
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n): emptiness_outcome





stadef BUF_SIZE = 4096





datavtype buf_reader =
  | {lb:agz}{f,p:nat | p <= f; f <= BUF_SIZE}
    buf_reader_mk of (fd, $A.arr(byte, lb, BUF_SIZE), int f, int p)


fn buf_reader_create(f: fd): buf_reader


fun buf_read
  {l:agz}{n:pos}
  (r: !buf_reader, buf: !$A.arr(byte, l, n), len: int n): $R.option(int)


fun buf_read_line
  {l:agz}{n:pos}
  (r: !buf_reader, buf: !$A.arr(byte, l, n), max_len: int n): $R.option(int)


fn buf_reader_close(r: buf_reader): $R.result(int, io_error)








datavtype buf_writer =
  | {lb:agz}{p:nat | p < BUF_SIZE}
    buf_writer_mk of (fd, $A.arr(byte, lb, BUF_SIZE), int p)


fn buf_writer_create(f: fd): buf_writer


fn buf_write
  {lb:agz}{n:pos}
  (w: !buf_writer, data: !$A.borrow(byte, lb, n), len: int n): $R.result(int, io_error)


fn buf_write_byte(w: !buf_writer, b: int): $R.result(int, io_error)


fn buf_flush(w: !buf_writer): $R.result(int, io_error)






fn buf_write_outcome
  {lb:agz}{n:pos}
  (w: !buf_writer, data: !$A.borrow(byte, lb, n), len: int n): write_outcome(n)




fn buf_write_byte_outcome(w: !buf_writer, b: int): write_outcome(1)




fn buf_flush_outcome(w: !buf_writer): [p:nat] write_outcome(p)


fn buf_writer_close(w: buf_writer): $R.result(int, io_error)



datavtype close_outcome =
  | Closed                                         (* flushed and closed *)
  | FlushFailed of (io_error)                      (* final write failed, closed *)
  | CloseFailed of (io_error)                      (* flushed, close failed *)
  | FlushAndCloseFailed of (io_error, io_error)    (* flush's, then close's *)


fn buf_writer_close_checked(w: buf_writer): close_outcome










absvtype content_writer(written: $A.cells)





absprop FILE_HOLDS(written: $A.cells)



fn content_create
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n, mode: int)
  : $R.result(content_writer($A.cnil()), io_error)



datavtype content_write_outcome($A.cells, $A.cells) =
  | {written,chunk,both:$A.cells}
    content_wrote(written, chunk) of ($A.APPEND(written, chunk, both) | content_writer(both))
  | {written,chunk:$A.cells}
    content_write_failed(written, chunk) of (io_error)


fn content_write_byte
  {written:$A.cells}{b:nat | b < 256}
  (cw: content_writer(written), b: int b)
  : content_write_outcome(written, $A.ccons(b, $A.cnil()))


fn content_write
  {written:$A.cells}{l:agz}{n:pos}{k:pos}{run_cells:$A.cells}
  (cw: content_writer(written), fz: !$A.cfrozen(l, n, k, run_cells),
   run: !$A.cborrow(l, n, run_cells), len: int n)
  : content_write_outcome(written, run_cells)


fn content_write_prefix
  {written:$A.cells}{l:agz}{n:pos}{k:pos}{run_cells,chunk:$A.cells}{m:pos | m <= n}
  (holds: $A.HOLDS(run_cells, chunk), size: $A.CLEN(chunk, m) |
   cw: content_writer(written), fz: !$A.cfrozen(l, n, k, run_cells),
   run: !$A.cborrow(l, n, run_cells), count: int m)
  : content_write_outcome(written, chunk)


datavtype content_flush_outcome($A.cells) =
  | {written:$A.cells} content_flushed(written) of (content_writer(written))
  | {written:$A.cells} content_flush_failed(written) of (io_error)

fn content_flush {written:$A.cells} (cw: content_writer(written))
  : content_flush_outcome(written)




datavtype content_close_outcome($A.cells) =
  | {written:$A.cells} content_closed(written) of (FILE_HOLDS(written) | int)
  | {written:$A.cells} content_close_failed(written) of (io_error)

fn content_close {written:$A.cells} (cw: content_writer(written))
  : content_close_outcome(written)








absvtype content_reader(consumed: $A.cells, start: int, limit: int)






absprop FILE_READ(consumed: $A.cells, start: int, limit: int)


stadef CONTENT_READ_ALL = 2147483647


fn content_reader_open_range
  {lb:agz}{n:pos | n < 1048576}{start,limit:nat}
  (path: !$A.borrow(byte, lb, n), path_len: int n, start: int start, limit: int limit)
  : $R.result(content_reader($A.cnil(), start, limit), io_error)


fn content_reader_open
  {lb:agz}{n:pos | n < 1048576}
  (path: !$A.borrow(byte, lb, n), path_len: int n)
  : $R.result(content_reader($A.cnil(), 0, CONTENT_READ_ALL), io_error)







datavtype content_read_outcome($A.cells, int, int, addr, int, $A.cells) =
  | {consumed,chunk,more,buf,buf2:$A.cells}{start,limit:nat}{l:agz}{n:pos}{k:pos | k <= n}
    content_read_some(consumed, start, limit, l, n, buf)
      of ($A.CLEN(chunk, k), $A.HOLDS(buf2, chunk), $A.APPEND(consumed, chunk, more) |
          content_reader(more, start, limit), $A.barr(l, n, buf2), int k)
  | {consumed,buf:$A.cells}{start,limit:nat}{l:agz}{n:pos}
    content_read_limit(consumed, start, limit, l, n, buf)
      of (FILE_READ(consumed, start, limit), $A.CLEN(consumed, limit) | $A.barr(l, n, buf))
  | {consumed,buf:$A.cells}{start,limit:nat}{l:agz}{n:pos}
    content_read_eof(consumed, start, limit, l, n, buf)
      of (FILE_READ(consumed, start, limit) | $A.barr(l, n, buf))
  | {consumed,buf:$A.cells}{start,limit:nat}{l:agz}{n:pos}
    content_read_failed(consumed, start, limit, l, n, buf) of (io_error, $A.barr(l, n, buf))

fn content_read
  {consumed,buf:$A.cells}{start,limit:nat}{l:agz}{n:pos}
  (cr: content_reader(consumed, start, limit), buf: $A.barr(l, n, buf), len: int n)
  : content_read_outcome(consumed, start, limit, l, n, buf)



fn content_reader_close {consumed:$A.cells}{start,limit:nat}
  (cr: content_reader(consumed, start, limit)): void
































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































































