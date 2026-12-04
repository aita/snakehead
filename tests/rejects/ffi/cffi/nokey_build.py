"""A cffi module whose library key snakehead.build does not have (tests/rejects/ffi/unknown_key.py)."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("int f(void);")
ffibuilder.set_source("_nokey", "", libraries=["absent"])
