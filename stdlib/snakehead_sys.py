# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""The parts of sys that are neither the compiler's (argv, maxsize, exit() as a statement) nor io's
(stdin, stdout, stderr): the compiler reads sys.platform as _sys_platform here, and so on
(Syntax.Implicit_import). They need no files, so a program under a host has them too.

The docstrings are CPython 3.14's Python/sysmodule.c. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; float_info is an object and not a named tuple."""

import sys

from snakehead import cpp

__all__ = ["_sys_byteorder", "_sys_exit", "_sys_float_info", "_sys_flush", "_sys_getdefaultencoding", "_sys_getfilesystemencoding",
           "_sys_maxunicode", "_sys_platform", "float_info"]


@cpp("snakehead::sys_platform", raises=False, allocates="allocates a str")
def _platform() -> str: ...


_sys_platform: str = _platform()
_sys_byteorder: str = "little"
_sys_maxunicode: int = 0x10FFFF


class float_info:
    """sys.float_info

    A named tuple holding information about the float type. It contains low level
    information about the precision and internal representation. Please study
    your system's :file:`float.h` for more information."""

    def __init__(self) -> None:
        self.max = 1.7976931348623157e308
        self.max_exp = 1024
        self.max_10_exp = 308
        self.min = 2.2250738585072014e-308
        self.min_exp = -1021
        self.min_10_exp = -307
        self.dig = 15
        self.mant_dig = 53
        self.epsilon = 2.220446049250313e-16
        self.radix = 2
        self.rounds = 1

    def __repr__(self) -> str:
        return (f"sys.float_info(max={self.max}, max_exp={self.max_exp}, max_10_exp={self.max_10_exp}, min={self.min}, "
                f"min_exp={self.min_exp}, min_10_exp={self.min_10_exp}, dig={self.dig}, mant_dig={self.mant_dig}, "
                f"epsilon={self.epsilon}, radix={self.radix}, rounds={self.rounds})")


_sys_float_info = float_info()


def _sys_getdefaultencoding() -> str:
    """Return the current default encoding used by the Unicode implementation."""
    return "utf-8"


def _sys_getfilesystemencoding() -> str:
    """Return the encoding used to convert Unicode filenames to OS filenames."""
    return "utf-8"


def _sys_exit(status: int | str | None = None, /) -> None:
    """Exit the interpreter by raising SystemExit(status).

    If the status is omitted or None, it defaults to zero (i.e., success).
    If the status is an integer, it will be used as the system exit status.
    If it is another kind of object, it will be printed and the system
    exit status will be one (i.e., failure)."""
    sys.exit(status)


@cpp("snakehead::flush_output", raises=False, allocates=None)
def _flush(which: int, /) -> int: ...


def _sys_flush(which: int) -> None:
    """print(..., flush=True) in a build without files: the output's own (1) or the errors' (2)."""
    _flush(which)
