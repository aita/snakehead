# SPDX-License-Identifier: MIT
"""zlib as a cffi module, _zlib. (deflateInit() and inflateInit() are macros of zlib.h: the functions
they call are declared.)"""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    #define Z_OK ...
    #define Z_STREAM_END ...
    #define Z_FINISH ...
    #define Z_NO_FLUSH ...
    #define Z_BEST_COMPRESSION ...

    typedef unsigned char Bytef;
    typedef unsigned int uInt;
    typedef unsigned long uLong;
    typedef uLong uLongf;

    typedef struct z_stream_s {
        const Bytef *next_in;
        uInt avail_in;
        uLong total_in;
        Bytef *next_out;
        uInt avail_out;
        uLong total_out;
        const char *msg;
        ...;
    } z_stream;

    const char *zlibVersion(void);
    uLong crc32(uLong crc, const Bytef *buf, uInt len);
    uLong compressBound(uLong sourceLen);
    int compress2(Bytef *dest, uLongf *destLen, const Bytef *source, uLong sourceLen, int level);
    int uncompress(Bytef *dest, uLongf *destLen, const Bytef *source, uLong sourceLen);
    int deflateInit_(z_stream *strm, int level, const char *version, int stream_size);
    int deflate(z_stream *strm, int flush);
    int deflateEnd(z_stream *strm);
""")
ffibuilder.set_source("_zlib", "#include <zlib.h>", libraries=["z"])

if __name__ == "__main__":
    ffibuilder.compile(verbose=False)
