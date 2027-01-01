# SPDX-License-Identifier: MIT
# snakehead: mode=python
# bytes(x) and bytearray(x) of an object of the program: its __bytes__ (bytes alone asks it), __index__ or __iter__
class B:
    def __bytes__(self):
        return b"own"


class I:
    def __index__(self):
        return 3


class L:
    def __iter__(self):
        return iter([1, 2])


class Bad:
    def __bytes__(self):
        return "no"


b = [bytes, 1][0]
ba = [bytearray, 1][0]
for v in (B(), I(), L(), Bad(), 2, [65, 66], b"x", "s", None, bytearray(b"q")):
    for f in (b, ba):
        try:
            print(f(v))
        except Exception as e:
            print(type(e).__name__, e)
    try:
        print(bytes(v))
    except Exception as e:
        print(type(e).__name__, e)
