# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""re's flags where an Any holds them, for a program that gives re's functions other values (compiler/ocaml/src/syntax/module_stores.ml)."""

from _enum import IntEnum as Number   # (an int to the runtime; made here, not by a class statement's names)

NAMES = [(256, "ASCII"), (2, "IGNORECASE"), (4, "LOCALE"), (32, "UNICODE"), (8, "MULTILINE"), (16, "DOTALL"), (64, "VERBOSE"), (128, "DEBUG")]


def shown(value):
    """As re.RegexFlag's repr has it."""
    if value == 0:
        return "re.NOFLAG"
    return "|".join(["re." + name for bit, name in NAMES if value & bit])


class RegexFlag(Number):
    def __init__(self, value):
        super().__init__(shown(value).replace("re.", ""), value)

    def __repr__(self):
        return shown(self._value_)

    def __str__(self):
        return shown(self._value_)

    def __format__(self, spec):
        return format(shown(self._value_), spec)

    def __or__(self, other):
        return RegexFlag(self._value_ | int(other))

    __ror__ = __or__

    def __and__(self, other):
        return RegexFlag(self._value_ & int(other))

    __rand__ = __and__

    def __xor__(self, other):
        return RegexFlag(self._value_ ^ int(other))

    __rxor__ = __xor__


NOFLAG = RegexFlag(0)
ASCII = RegexFlag(256)
A = ASCII
IGNORECASE = RegexFlag(2)
I = IGNORECASE
LOCALE = RegexFlag(4)
L = LOCALE
UNICODE = RegexFlag(32)
U = UNICODE
MULTILINE = RegexFlag(8)
M = MULTILINE
DOTALL = RegexFlag(16)
S = DOTALL
VERBOSE = RegexFlag(64)
X = VERBOSE
DEBUG = RegexFlag(128)
