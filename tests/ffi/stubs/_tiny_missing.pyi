"""mypy's view of the module cffi would generate from missing_build.py (tests/mypy_test.py),
written by hand: binding generator (step 4) will write such stubs."""
from typing import Any

class _Lib:
    def tiny_load(self) -> int: ...
    def tiny_absent(self) -> int: ...

lib: _Lib
ffi: Any
