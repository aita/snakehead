# SPDX-License-Identifier: MIT
# snakehead: mode=python
# bytes and bytearray held as Anys: operators, items and slices, as keys, in loops, and where typed
# code takes and gives them.
import copy
from dataclasses import dataclass


@dataclass
class Rec:
    tag: bytes
    buf: bytearray
    opt: bytes | None = None
    n: int = 0


class Free:
    def __init__(self, data):
        self.data = data
        self.parts = [data, bytearray(data)]


class Ix:
    def __init__(self, i):
        self.i = i

    def __index__(self):
        return self.i


def tr(f, *a):
    try:
        r = f(*a)
        print(r)
    except Exception as e:
        print(type(e).__name__, e)


def seti(b, i, x):
    b[i] = x
    return b


def deli(b, i):
    del b[i]
    return b


def sets(b, x):
    b[0:2] = x
    return b


def sets2(b, x):
    b[::2] = x
    return b


def dels(b):
    del b[1:3]
    return b


def dels2(b):
    del b[::2]
    return b


def join_typed(xs: list[bytes]) -> bytes:
    return b"-".join(xs)


def opt(x: bytes | None) -> str:
    return "none" if x is None else repr(x)


def either(x: bytes | str | int) -> str:
    if isinstance(x, bytes):
        return f"b {len(x)}"
    if isinstance(x, str):
        return f"s {len(x)}"
    return f"i {x + 1}"


def pair(x: tuple[bytes, int]) -> str:
    return repr(x)


def rest(*xs: bytes) -> int:
    return sum([len(x) for x in xs])


def make(k: int) -> bytes:
    return bytes([k, k + 1])


def parts() -> list[bytes]:
    return b"a,b,c".split(b",")


def run(b):
    tr(seti, bytearray(b), 0, 65)
    tr(seti, bytearray(b), Ix(1), Ix(66))
    tr(seti, bytearray(b), 9, 1)
    tr(seti, bytearray(b), 0, 256)
    tr(seti, bytearray(b), 0, "a")
    tr(seti, bytearray(b), "a", 1)
    tr(seti, b, 0, 1)
    tr(deli, bytearray(b), -1)
    tr(deli, bytearray(b), 9)
    tr(deli, bytearray(b), "a")
    tr(deli, b, 0)
    for x in [b"XYZ", bytearray(b"Q"), [1, 2], (3,), 5, 3.5, "ab", None, [1, 300], [1, "a"], b""]:
        tr(sets, bytearray(b), x)
        tr(sets2, bytearray(b), x)
    tr(sets, b, b"q")
    tr(dels, bytearray(b))
    tr(dels2, bytearray(b))
    tr(dels, b)
    r = Rec(b, bytearray(b))
    r.buf.append(1)
    r.opt = b
    print(r, r.tag, r.buf, r.opt)
    r.tag = b"new"
    print(r.tag[0], r)

    print(join_typed([b, b"x"]), opt(b), opt(None), either(b), either("abc"), either(4), pair((b, 1)))
    print(rest(b, b"zz"), make(65), parts(), make(1) in [b"\x01\x02"])
    f = Free(b)
    f.parts[1][0] = 90
    print(f.data, f.parts)
    c = copy.copy(f)
    d = copy.deepcopy(f)
    d.parts[1][0] = 89
    print(f.parts, d.parts, c.parts is f.parts)
    x = y = bytearray(b)
    x += b"++"
    x *= 2
    print(x, y, x is y)
    z = b
    z += b"!"
    print(z, b)
    p, q, *s = b
    print(p, q, s)
    ba = bytearray(b"ab")
    for v in ba:
        print(v, end=" ")
        if len(ba) < 6:
            ba.append(v + 1)
    print(ba)
    it = iter(b)
    print(next(it), list(it))
    print(f"{b} {b!r} {b!s}", "%s" % b, "{}".format(b), str(b))
    print({b: 1, bytearray(b).decode(): 2}, {b, b}, (b, 1) in {(b, 1): 2})
    print(b"".join([bytes([i]) for i in b]), dict(enumerate(b)), list(zip(b, b"xyz")), sum(b), b or 1, not b)
    print(getattr(b, "hex")(), hasattr(b, "append"), hasattr(bytearray(), "append"), [m(b) for m in (len, max, bytes, bytearray)])
    print(isinstance(b, (str, bytes)), isinstance(b, (int, str)), type(b), type(b) == bytes, type(b) is bytearray)
    print(b is b, b"" == bytes(), b == bytearray(b), b[:0], b[5:], b[-2:])


run(b"abcd")
try:
    raise ValueError(b"bad", bytearray(b"x"))
except ValueError as e:
    print(e, repr(e), e.args)
try:
    {b"a": 1}[b"zz"]
except KeyError as e:
    print("KeyError", e)
h = "616263"
print(b"abc".rfind(b"c"), b"abc".title(), bytes.fromhex(h), bytearray.fromhex(h), b"abc".join([b"1", b"2"]))
n = 258
print((258).to_bytes(2, "big"), n.to_bytes(2, "little"))
