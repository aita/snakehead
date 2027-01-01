# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A struct format in a variable of the module, read before the top gives it a value: CPython's NameError."""
import struct

D = b"\x01\x00"


def field():
    return struct.Struct(LAST).unpack_from(D)


def tried(f):
    try:
        return f()
    except NameError as e:
        return str(e)


print(tried(field))
LAST = "<h"
print(tried(field))
