# error: 4:31: Object is not writable: ffi.from_buffer() of a bytes, with require_writable (CPython raises BufferError)
from _mod import ffi

p = ffi.from_buffer("char[]", b"abc", require_writable=True)
