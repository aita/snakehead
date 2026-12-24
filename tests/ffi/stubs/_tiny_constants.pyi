"""mypy's view of the module cffi generates from constants_build.py (tests/mypy_test.py), written
by hand."""
from typing import Any

from _ffi_types import FFI

class _Lib:
    TINY_MAX: int
    TINY_MASK: int
    TINY_LOW: int
    TINY_VERSION: int
    TINY_HUGE: int
    TINY_BYTE: int
    TINY_FLAGS: int
    TINY_STATIC: int
    TINY_RATIO: float
    TINY_THIRD: float
    TINY_CHAR: bytes
    TINY_YES: int
    TINY_NAME: Any
    TINY_WORDS: Any
    TINY_TRANSIENT: Any
    TINY_RED: int
    TINY_GREEN: int
    TINY_BLUE: int
    TINY_UP: int
    TINY_DOWN: int
    TINY_SIDE: int
    TINY_LETTER: int
    TINY_LAST: int
    def tiny_next(self, c: int, /) -> int: ...
    def tiny_turn(self, d: int, /) -> int: ...
    def tiny_total(self, xs: Any, /) -> int: ...

lib: _Lib
ffi = FFI
