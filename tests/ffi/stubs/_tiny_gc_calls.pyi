"""mypy's view of the module cffi generates from destructor_calls_build.py (tests/mypy_test.py), written by
hand."""
from typing import Any

from _ffi_types import FFI

class _Lib:
    on_close: Any
    def res_open(self, id: int, /) -> Any: ...
    def res_close(self, r: Any, /) -> None: ...
    def res_close_calling(self, r: Any, /) -> None: ...
    def log_len(self) -> int: ...

lib: _Lib
ffi = FFI
