"""A function tiny.h declares and tiny.c leaves out, as a cffi module, _tiny_missing
(tests/ffi/missing.py). Compiled only: CPython's cffi would not link the extension."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int tiny_load(void);
    int tiny_absent(void);
""")
ffibuilder.set_source("_tiny_missing", '#include "tiny.h"', libraries=["tiny"], include_dirs=["."])
