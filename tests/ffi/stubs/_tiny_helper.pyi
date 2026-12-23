"""mypy's view of the module cffi generates from helper_build.py (tests/mypy_test.py), written
by hand: binding generator (step 4) will write such stubs."""
from typing import Any

class _Lib:
    def tiny_helper(self, x: int, /) -> int: ...
    def abs(self, x: int, /) -> int: ...
    def tiny_load(self) -> int: ...

lib: _Lib
ffi: Any
