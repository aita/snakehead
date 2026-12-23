"""mypy's view of the module cffi generates from edges_build.py (tests/mypy_test.py), written by
hand."""
from typing import Any

from _ffi_types import FFI

class _Lib:
    EDGE_ALL: int
    EDGE_TOP: int
    EDGE_MOST: int
    def edge_each(self, n: int, visit: Any, data: Any, /) -> int: ...
    def edge_shout(self, s: Any, /) -> Any: ...
    def edge_one(self) -> Any: ...

lib: _Lib
ffi = FFI
