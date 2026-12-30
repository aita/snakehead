# SPDX-License-Identifier: MIT
# snakehead: dynamic
import struct
def f(d, fmt): return struct.unpack_from(fmt, d)
