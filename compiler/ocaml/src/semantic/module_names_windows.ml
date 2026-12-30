(* SPDX-License-Identifier: MIT *)
(* The names of CPython 3.14's standard modules on Windows, those that are the system's: written by tools/module_names.py; do not edit. *)

let names = [
  ("errno", "E2BIG EACCES EADDRINUSE EADDRNOTAVAIL EAFNOSUPPORT EAGAIN EALREADY EBADF EBADMSG EBUSY ECANCELED ECHILD \
    ECONNABORTED ECONNREFUSED ECONNRESET EDEADLK EDEADLOCK EDESTADDRREQ EDOM EDQUOT EEXIST EFAULT EFBIG EHOSTDOWN \
    EHOSTUNREACH EIDRM EILSEQ EINPROGRESS EINTR EINVAL EIO EISCONN EISDIR ELOOP EMFILE EMLINK EMSGSIZE \
    ENAMETOOLONG ENETDOWN ENETRESET ENETUNREACH ENFILE ENOBUFS ENODATA ENODEV ENOENT ENOEXEC ENOLCK ENOLINK ENOMEM \
    ENOMSG ENOPROTOOPT ENOSPC ENOSR ENOSTR ENOSYS ENOTCONN ENOTDIR ENOTEMPTY ENOTRECOVERABLE ENOTSOCK ENOTSUP \
    ENOTTY ENXIO EOPNOTSUPP EOVERFLOW EOWNERDEAD EPERM EPFNOSUPPORT EPIPE EPROTO EPROTONOSUPPORT EPROTOTYPE ERANGE \
    EREMOTE EROFS ESHUTDOWN ESOCKTNOSUPPORT ESPIPE ESRCH ESTALE ETIME ETIMEDOUT ETOOMANYREFS ETXTBSY EUSERS \
    EWOULDBLOCK EXDEV WSABASEERR WSAEACCES WSAEADDRINUSE WSAEADDRNOTAVAIL WSAEAFNOSUPPORT WSAEALREADY WSAEBADF \
    WSAECONNABORTED WSAECONNREFUSED WSAECONNRESET WSAEDESTADDRREQ WSAEDISCON WSAEDQUOT WSAEFAULT WSAEHOSTDOWN \
    WSAEHOSTUNREACH WSAEINPROGRESS WSAEINTR WSAEINVAL WSAEISCONN WSAELOOP WSAEMFILE WSAEMSGSIZE WSAENAMETOOLONG \
    WSAENETDOWN WSAENETRESET WSAENETUNREACH WSAENOBUFS WSAENOPROTOOPT WSAENOTCONN WSAENOTEMPTY WSAENOTSOCK \
    WSAEOPNOTSUPP WSAEPFNOSUPPORT WSAEPROCLIM WSAEPROTONOSUPPORT WSAEPROTOTYPE WSAEREMOTE WSAESHUTDOWN \
    WSAESOCKTNOSUPPORT WSAESTALE WSAETIMEDOUT WSAETOOMANYREFS WSAEUSERS WSAEWOULDBLOCK WSANOTINITIALISED \
    WSASYSNOTREADY WSAVERNOTSUPPORTED __doc__ __loader__ __name__ __package__ __spec__ errorcode");
  ("mmap", "ACCESS_COPY ACCESS_DEFAULT ACCESS_READ ACCESS_WRITE ALLOCATIONGRANULARITY PAGESIZE __doc__ __loader__ __name__ \
    __package__ __spec__ error mmap");
  ("os", "DirEntry EX_OK F_OK GenericAlias Mapping MutableMapping O_APPEND O_BINARY O_CREAT O_EXCL O_NOINHERIT O_RANDOM \
    O_RDONLY O_RDWR O_SEQUENTIAL O_SHORT_LIVED O_TEMPORARY O_TEXT O_TRUNC O_WRONLY P_DETACH P_NOWAIT P_NOWAITO \
    P_OVERLAY P_WAIT PathLike R_OK SEEK_CUR SEEK_END SEEK_SET TMP_MAX W_OK X_OK _AddedDllDirectory _Environ \
    __all__ __builtins__ __doc__ __file__ __loader__ __name__ __package__ __spec__ _check_methods _create_environ \
    _execvpe _exists _exit _fspath _get_exports_list _walk_symlinks_as_files _wrap_close abc abort access \
    add_dll_directory altsep chdir chmod close closerange cpu_count curdir defpath device_encoding devnull dup \
    dup2 environ error execl execle execlp execlpe execv execve execvp execvpe extsep fchmod fdopen fsdecode \
    fsencode fspath fstat fsync ftruncate get_blocking get_exec_path get_handle_inheritable get_inheritable \
    get_terminal_size getcwd getcwdb getenv getlogin getpid getppid isatty kill lchmod linesep link listdir \
    listdrives listmounts listvolumes lseek lstat makedirs mkdir name open pardir pathsep pipe popen \
    process_cpu_count putenv read readinto readlink reload_environ remove removedirs rename renames replace rmdir \
    scandir sep set_blocking set_handle_inheritable set_inheritable spawnl spawnle spawnv spawnve st startfile \
    stat stat_result statvfs_result strerror supports_bytes_environ supports_dir_fd supports_effective_ids \
    supports_fd supports_follow_symlinks symlink sys system terminal_size times times_result truncate umask \
    uname_result unlink unsetenv urandom utime waitpid waitstatus_to_exitcode walk write");
  ("stat", "FILE_ATTRIBUTE_ARCHIVE FILE_ATTRIBUTE_COMPRESSED FILE_ATTRIBUTE_DEVICE FILE_ATTRIBUTE_DIRECTORY \
    FILE_ATTRIBUTE_ENCRYPTED FILE_ATTRIBUTE_HIDDEN FILE_ATTRIBUTE_INTEGRITY_STREAM FILE_ATTRIBUTE_NORMAL \
    FILE_ATTRIBUTE_NOT_CONTENT_INDEXED FILE_ATTRIBUTE_NO_SCRUB_DATA FILE_ATTRIBUTE_OFFLINE FILE_ATTRIBUTE_READONLY \
    FILE_ATTRIBUTE_REPARSE_POINT FILE_ATTRIBUTE_SPARSE_FILE FILE_ATTRIBUTE_SYSTEM FILE_ATTRIBUTE_TEMPORARY \
    FILE_ATTRIBUTE_VIRTUAL IO_REPARSE_TAG_APPEXECLINK IO_REPARSE_TAG_MOUNT_POINT IO_REPARSE_TAG_SYMLINK SF_APPEND \
    SF_ARCHIVED SF_DATALESS SF_FIRMLINK SF_IMMUTABLE SF_NOUNLINK SF_RESTRICTED SF_SETTABLE SF_SNAPSHOT ST_ATIME \
    ST_CTIME ST_DEV ST_GID ST_INO ST_MODE ST_MTIME ST_NLINK ST_SIZE ST_UID S_ENFMT S_IEXEC S_IFBLK S_IFCHR S_IFDIR \
    S_IFDOOR S_IFIFO S_IFLNK S_IFMT S_IFPORT S_IFREG S_IFSOCK S_IFWHT S_IMODE S_IREAD S_IRGRP S_IROTH S_IRUSR \
    S_IRWXG S_IRWXO S_IRWXU S_ISBLK S_ISCHR S_ISDIR S_ISDOOR S_ISFIFO S_ISGID S_ISLNK S_ISPORT S_ISREG S_ISSOCK \
    S_ISUID S_ISVTX S_ISWHT S_IWGRP S_IWOTH S_IWRITE S_IWUSR S_IXGRP S_IXOTH S_IXUSR UF_APPEND UF_COMPRESSED \
    UF_DATAVAULT UF_HIDDEN UF_IMMUTABLE UF_NODUMP UF_NOUNLINK UF_OPAQUE UF_SETTABLE UF_TRACKED __builtins__ \
    __doc__ __file__ __loader__ __name__ __package__ __spec__ _filemode_table filemode");
  ("subprocess", "ABOVE_NORMAL_PRIORITY_CLASS BELOW_NORMAL_PRIORITY_CLASS CREATE_BREAKAWAY_FROM_JOB CREATE_DEFAULT_ERROR_MODE \
    CREATE_NEW_CONSOLE CREATE_NEW_PROCESS_GROUP CREATE_NO_WINDOW CalledProcessError CompletedProcess \
    DETACHED_PROCESS DEVNULL HIGH_PRIORITY_CLASS Handle IDLE_PRIORITY_CLASS NORMAL_PRIORITY_CLASS PIPE Popen \
    REALTIME_PRIORITY_CLASS STARTF_FORCEOFFFEEDBACK STARTF_FORCEONFEEDBACK STARTF_USESHOWWINDOW \
    STARTF_USESTDHANDLES STARTUPINFO STDOUT STD_ERROR_HANDLE STD_INPUT_HANDLE STD_OUTPUT_HANDLE SW_HIDE \
    SubprocessError TimeoutExpired _HAVE_POSIX_SPAWN_CLOSEFROM _USE_POSIX_SPAWN __all__ __builtins__ __doc__ \
    __file__ __loader__ __name__ __package__ __spec__ _active _args_from_interpreter_flags _can_fork_exec _cleanup \
    _mswindows _optim_args_from_interpreter_flags _text_encoding _time _use_posix_spawn _winapi builtins call \
    check_call check_output contextlib errno fcntl getoutput getstatusoutput io list2cmdline locale msvcrt os run \
    signal sys threading time types warnings");
  ("sys", "__breakpointhook__ __displayhook__ __doc__ __excepthook__ __loader__ __name__ __package__ __spec__ __stderr__ \
    __stdin__ __stdout__ __unraisablehook__ _base_executable _baserepl _clear_internal_caches _clear_type_cache \
    _clear_type_descriptors _current_exceptions _current_frames _debugmallocstats _dump_tracelets \
    _enablelegacywindowsfsencoding _framework _get_cpu_count_config _getframe _getframemodulename _git _home \
    _is_gil_enabled _is_immortal _is_interned _jit _setprofileallthreads _settraceallthreads _stdlib_dir _vpath \
    _xoptions activate_stack_trampoline addaudithook api_version argv audit base_exec_prefix base_prefix \
    breakpointhook builtin_module_names byteorder call_tracing copyright deactivate_stack_trampoline displayhook \
    dllhandle dont_write_bytecode exc_info excepthook exception exec_prefix executable exit flags float_info \
    float_repr_style get_asyncgen_hooks get_coroutine_origin_tracking_depth get_int_max_str_digits \
    getallocatedblocks getdefaultencoding getfilesystemencodeerrors getfilesystemencoding getprofile \
    getrecursionlimit getrefcount getsizeof getswitchinterval gettrace getunicodeinternedsize getwindowsversion \
    hash_info hexversion implementation int_info intern is_finalizing is_remote_debug_enabled \
    is_stack_trampoline_active maxsize maxunicode meta_path modules monitoring orig_argv path path_hooks \
    path_importer_cache platform platlibdir prefix pycache_prefix remote_exec set_asyncgen_hooks \
    set_coroutine_origin_tracking_depth set_int_max_str_digits setprofile setrecursionlimit setswitchinterval \
    settrace stderr stdin stdlib_module_names stdout thread_info unraisablehook version version_info warnoptions \
    winver");
  ("time", "_STRUCT_TM_ITEMS __doc__ __loader__ __name__ __package__ __spec__ altzone asctime ctime daylight \
    get_clock_info gmtime localtime mktime monotonic monotonic_ns perf_counter perf_counter_ns process_time \
    process_time_ns sleep strftime strptime struct_time thread_time thread_time_ns time time_ns timezone tzname");
]
