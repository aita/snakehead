# SPDX-License-Identifier: MIT
# snakehead: mode=python
import struct
def f(d, fmt): return struct.unpack_from(fmt, d)
