"""A cdef that tiny.h declares otherwise, as a cffi module, _tiny_drift (tests/ffi/drift.py):
the build stops at the C of the module, naming each line here. Compiled only."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    typedef uint64_t tiny_flags;
    tiny_flags tiny_flip(tiny_flags f);
    long tiny_load(void);
""")
ffibuilder.set_source("_tiny_drift", '#include "tiny.h"', libraries=["tiny"], include_dirs=["."])
