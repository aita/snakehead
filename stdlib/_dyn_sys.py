# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What dynamic code asks of sys beside what the compiler knows, and sys itself as a value
(compiler/ocaml/src/syntax/sys_forms.ml). The version is that of the CPython whose behaviour is Snakehead's.
"""

import sys
from typing import NamedTuple

from _dyn_modules import module_of


class _VersionInfo(NamedTuple):
    major: int
    minor: int
    micro: int
    releaselevel: str
    serial: int

    def __repr__(self) -> str:
        return "sys.version_info(major=3, minor=14, micro=0, releaselevel='final', serial=0)"


class _IntInfo(NamedTuple):
    bits_per_digit: int
    sizeof_digit: int
    default_max_str_digits: int
    str_digits_check_threshold: int

    def __repr__(self) -> str:
        return (
            "sys.int_info(bits_per_digit=30, sizeof_digit=4, default_max_str_digits=4300, "
            "str_digits_check_threshold=640)"
        )


class _HashInfo(NamedTuple):
    width: int
    modulus: int
    inf: int
    nan: int
    imag: int
    algorithm: str
    hash_bits: int
    seed_bits: int
    cutoff: int

    def __repr__(self) -> str:
        return (
            "sys.hash_info(width=64, modulus=2305843009213693951, inf=314159, nan=0, imag=1000003, "
            "algorithm='siphash13', hash_bits=64, seed_bits=128, cutoff=0)"
        )


version_info = _VersionInfo(3, 14, 0, "final", 0)
version = "3.14.0 (Snakehead)"
hexversion = 0x030E00F0
api_version = 1013
copyright = "Copyright (c) 2001 Python Software Foundation.\nAll Rights Reserved."
float_repr_style = "short"
int_info = _IntInfo(30, 4, 4300, 640)
hash_info = _HashInfo(
    64, 2305843009213693951, 314159, 0, 1000003, "siphash13", 64, 128, 0
)


class _Implementation:
    def __init__(self):
        self.name = "snakehead"
        self.cache_tag = None
        self.version = version_info
        self.hexversion = hexversion

    def __repr__(self):
        return f"namespace(name={self.name!r}, cache_tag=None, version={self.version!r}, hexversion={self.hexversion!r})"


implementation = _Implementation()
# a program has no interpreter: CPython has "" where it cannot tell which it is
executable = ""
prefix = ""
base_prefix = ""
exec_prefix = ""
base_exec_prefix = ""
dont_write_bytecode = True
warnoptions = []
orig_argv = list(sys.argv)


# (what `from sys import ...` asks for)
maxsize = sys.maxsize
argv = sys.argv


def exception():
    return sys.exception()


def getrecursionlimit():
    return sys.getrecursionlimit()


def setrecursionlimit(limit, /):
    sys.setrecursionlimit(int(limit))


def intern(string, /):
    if type(string) is not str:
        raise TypeError(
            f"can't intern {type(string).__name__}"
            if isinstance(string, str)
            else f"intern() argument must be str, not {type(string).__name__}"
        )
    return string


def exc_info():
    e = sys.exception()
    return (None, None, None) if e is None else (type(e), e, e.__traceback__)


def get_int_max_str_digits():
    return 4300


def is_finalizing():
    return False


def gettrace():
    return None


def getprofile():
    return None


def getfilesystemencodeerrors():
    return "surrogateescape"


def _get(n):
    if n == "stdout":
        return sys.stdout
    if n == "stderr":
        return sys.stderr
    if n == "stdin":
        return sys.stdin
    if n == "argv":
        return sys.argv
    if n == "platform":
        return sys.platform
    if n == "byteorder":
        return sys.byteorder
    if n == "maxsize":
        return sys.maxsize
    if n == "maxunicode":
        return sys.maxunicode
    if n == "float_info":
        return sys.float_info
    if n == "getrecursionlimit":
        return lambda: sys.getrecursionlimit()
    if n == "exception":
        return lambda: sys.exception()
    if n == "getdefaultencoding":
        return lambda: "utf-8"
    if n == "getfilesystemencoding":
        return lambda: "utf-8"
    if n in _values:
        return _values[n]
    if n in _others:
        raise TypeError(f"sys.{n} of sys as a value is not supported by Snakehead yet")
    raise AttributeError(f"module 'sys' has no attribute '{n}'")


_values = {
    "version_info": version_info,
    "version": version,
    "hexversion": hexversion,
    "api_version": api_version,
    "copyright": copyright,
    "float_repr_style": float_repr_style,
    "int_info": int_info,
    "hash_info": hash_info,
    "implementation": implementation,
    "executable": executable,
    "prefix": prefix,
    "base_prefix": base_prefix,
    "exec_prefix": exec_prefix,
    "base_exec_prefix": base_exec_prefix,
    "dont_write_bytecode": dont_write_bytecode,
    "warnoptions": warnoptions,
    "orig_argv": orig_argv,
    "intern": intern,
    "exc_info": exc_info,
    "get_int_max_str_digits": get_int_max_str_digits,
    "is_finalizing": is_finalizing,
    "gettrace": gettrace,
    "getprofile": getprofile,
    "getfilesystemencodeerrors": getfilesystemencodeerrors,
}
_others = (
    "path abiflags activate_stack_trampoline addaudithook audit breakpointhook builtin_module_names call_tracing "
    "deactivate_stack_trampoline displayhook excepthook exit flags get_asyncgen_hooks "
    "get_coroutine_origin_tracking_depth getallocatedblocks getdlopenflags getrefcount getsizeof getswitchinterval "
    "getunicodeinternedsize meta_path modules monitoring path_hooks path_importer_cache platlibdir pycache_prefix "
    "set_asyncgen_hooks set_coroutine_origin_tracking_depth set_int_max_str_digits setdlopenflags setprofile "
    "setrecursionlimit setswitchinterval settrace stdlib_module_names thread_info unraisablehook"
).split()
itself = module_of("sys", _get)
