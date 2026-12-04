"""q_twice, which tiny does not have and the static archive libq.a does, as a cffi module, _q
(tests/ffi/archive/archive.py). Compiled only: cffi links the archive too (libraries= or
extra_objects=), but the test builds no CPython module of it."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int tiny_load(void);
    int q_twice(int x);
""")
ffibuilder.set_source("_q", '#include "q.h"\n#include "../tiny.h"', libraries=["tiny"], include_dirs=["."])
