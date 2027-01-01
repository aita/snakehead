# SPDX-License-Identifier: MIT AND PSF-2.0
"""errno: the numbers of the system's errors, those that Linux, macOS and Windows all have, and
errorcode, their names by number.

The docstring below is CPython 3.14's Modules/errnomodule.c. Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's
LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: none.

This module makes available standard errno system symbols.

The value of each symbol is the corresponding integer value,
e.g., on most systems, errno.ENOENT equals the integer 2.

The dictionary errno.errorcode maps numeric codes to symbol names,
e.g., errno.errorcode[2] could be the string 'ENOENT'.
"""

from snakehead_system import lib

# (in the order of sys_errno's table, snakehead_system_build.py)
EPERM = lib.sys_errno(0)
ENOENT = lib.sys_errno(1)
ESRCH = lib.sys_errno(2)
EINTR = lib.sys_errno(3)
EIO = lib.sys_errno(4)
ENXIO = lib.sys_errno(5)
E2BIG = lib.sys_errno(6)
ENOEXEC = lib.sys_errno(7)
EBADF = lib.sys_errno(8)
ECHILD = lib.sys_errno(9)
EAGAIN = lib.sys_errno(10)
ENOMEM = lib.sys_errno(11)
EACCES = lib.sys_errno(12)
EFAULT = lib.sys_errno(13)
EBUSY = lib.sys_errno(14)
EEXIST = lib.sys_errno(15)
EXDEV = lib.sys_errno(16)
ENODEV = lib.sys_errno(17)
ENOTDIR = lib.sys_errno(18)
EISDIR = lib.sys_errno(19)
EINVAL = lib.sys_errno(20)
ENFILE = lib.sys_errno(21)
EMFILE = lib.sys_errno(22)
ENOTTY = lib.sys_errno(23)
EFBIG = lib.sys_errno(24)
ENOSPC = lib.sys_errno(25)
ESPIPE = lib.sys_errno(26)
EROFS = lib.sys_errno(27)
EMLINK = lib.sys_errno(28)
EPIPE = lib.sys_errno(29)
EDOM = lib.sys_errno(30)
ERANGE = lib.sys_errno(31)
EDEADLK = lib.sys_errno(32)
ENAMETOOLONG = lib.sys_errno(33)
ENOLCK = lib.sys_errno(34)
ENOSYS = lib.sys_errno(35)
ENOTEMPTY = lib.sys_errno(36)
EILSEQ = lib.sys_errno(37)
EWOULDBLOCK = lib.sys_errno(38)
EINPROGRESS = lib.sys_errno(39)
EALREADY = lib.sys_errno(40)
ENOTSOCK = lib.sys_errno(41)
EDESTADDRREQ = lib.sys_errno(42)
EMSGSIZE = lib.sys_errno(43)
EPROTOTYPE = lib.sys_errno(44)
ENOPROTOOPT = lib.sys_errno(45)
EPROTONOSUPPORT = lib.sys_errno(46)
EOPNOTSUPP = lib.sys_errno(47)
EAFNOSUPPORT = lib.sys_errno(48)
EADDRINUSE = lib.sys_errno(49)
EADDRNOTAVAIL = lib.sys_errno(50)
ENETDOWN = lib.sys_errno(51)
ENETUNREACH = lib.sys_errno(52)
ENETRESET = lib.sys_errno(53)
ECONNABORTED = lib.sys_errno(54)
ECONNRESET = lib.sys_errno(55)
ENOBUFS = lib.sys_errno(56)
EISCONN = lib.sys_errno(57)
ENOTCONN = lib.sys_errno(58)
ETIMEDOUT = lib.sys_errno(59)
ECONNREFUSED = lib.sys_errno(60)
ELOOP = lib.sys_errno(61)
EHOSTUNREACH = lib.sys_errno(62)
ECANCELED = lib.sys_errno(63)
EOVERFLOW = lib.sys_errno(64)
ENOTSUP = lib.sys_errno(65)
EPROTO = lib.sys_errno(66)
EIDRM = lib.sys_errno(67)
ENOMSG = lib.sys_errno(68)

_names = """EPERM ENOENT ESRCH EINTR EIO ENXIO E2BIG ENOEXEC
EBADF ECHILD EAGAIN ENOMEM EACCES EFAULT EBUSY EEXIST
EXDEV ENODEV ENOTDIR EISDIR EINVAL ENFILE EMFILE ENOTTY
EFBIG ENOSPC ESPIPE EROFS EMLINK EPIPE EDOM ERANGE
EDEADLK ENAMETOOLONG ENOLCK ENOSYS ENOTEMPTY EILSEQ EWOULDBLOCK EINPROGRESS
EALREADY ENOTSOCK EDESTADDRREQ EMSGSIZE EPROTOTYPE ENOPROTOOPT EPROTONOSUPPORT EOPNOTSUPP
EAFNOSUPPORT EADDRINUSE EADDRNOTAVAIL ENETDOWN ENETUNREACH ENETRESET ECONNABORTED ECONNRESET
ENOBUFS EISCONN ENOTCONN ETIMEDOUT ECONNREFUSED ELOOP EHOSTUNREACH ECANCELED
EOVERFLOW ENOTSUP EPROTO EIDRM ENOMSG""".split()

# (Winsock's go by their own names, which CPython has beside the others and puts here)
errorcode = {
    lib.sys_errno(i): "WSA" + name if lib.sys_errno(i) > 10000 else name
    for i, name in enumerate(_names)
}
