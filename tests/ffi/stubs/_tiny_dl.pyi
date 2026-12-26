"""mypy's view of the module cffi generates from dlopen_build.py (tests/mypy_test.py), written by
hand: it has no lib, which ffi.dlopen gives (an Any)."""
from _ffi_types import FFI

ffi = FFI
