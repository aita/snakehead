"""Functions a looked-up module has outside its library, as a cffi module, _tiny_helper
(tests/ffi/helper.py): a static function of set_source's code and a function of the C runtime,
which cffi calls as it calls the library's. tiny's GetProcAddress (Windows) has neither, and
dlsym (Linux) only the second; snakehead.ffi calls both, through the C of the module."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int tiny_helper(int x);
    int abs(int);
    int tiny_load(void);
""")
ffibuilder.set_source(
    "_tiny_helper",
    """
#include <stdlib.h>
#include "tiny.h"
static int tiny_helper(int x) { return x + 1; }
""",
    libraries=["tiny"],
    include_dirs=["."],
    library_dirs=["../../build/ffi"],
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
