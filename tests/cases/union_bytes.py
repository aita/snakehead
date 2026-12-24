# SPDX-License-Identifier: MIT
# bytes and bytearray in a union: bytes | None, what get() and pop() of a dict of them give.
def show(x: bytes | None) -> str:
    if x is None:
        return "none"
    return f"{x!r} {len(x)} {x[0]}"


def many(x: bytes | str | int | None) -> str:
    if isinstance(x, bytes):
        return "b" + x.decode()
    if isinstance(x, str):
        return "s" + x
    return str(x)


class H:
    def __init__(self) -> None:
        self.data: bytes | None = None
        self.buf: bytearray | int = 3

    def put(self, b: bytes) -> None:
        self.data = b
        self.buf = bytearray(b)


d: dict[bytes, bytes] = {b"a": b"x", b"e": b""}
print(d.get(b"a"), d.get(b"z"), d.get(b"e"))
v = d.get(b"a")
if v is not None:
    print(v[0], len(v))
print(d.get(b"q", b"dflt"), show(d.get(b"a")), show(d.get(b"zz")))
print(many(b"q"), many("q"), many(1), many(None), many(d.pop(b"a", None)), len(d))
h = H()
print(h.data, h.buf)
h.put(b"xy")
print(h.data, h.buf, h.data == b"xy", h.data is None)
xs: list[bytes | None] = [b"1", None, b""]
print(xs, [repr(x) if x is not None else "-" for x in xs])
e: dict[int, bytearray] = {1: bytearray(b"z")}
w = e.get(1)
if w is not None:
    w.append(33)
print(e, e.get(2), d.get(b"e") == b"", d.get(b"n") == None)
