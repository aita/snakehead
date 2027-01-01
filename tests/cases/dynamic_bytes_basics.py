# SPDX-License-Identifier: MIT
# snakehead: mode=python
# bytes and bytearray of dynamic code: a name, items, keys, a buffer changed, methods.
name = b"POSS"
print(name)
print(name[0], name[1:3], len(name), name[-1], name[::-1])
d = {name: 1, b"x": 2}
print(d[b"POSS"], d.get(b"x"), d.get(b"q"), b"x" in d, d)
ba = bytearray(b"hello")
ba[0] = 72
ba[1:3] = b"EYA"
ba.append(33)
ba += b"??"
print(ba, len(ba), ba[1], bytes(ba))
for c in name:
    print(c, end=" ")
print()
print(name == b"POSS", name != b"x", name < b"Q", name == "POSS")
print(name.lower(), name.find(b"S"), name.decode(), name.hex(), name + b"!", name * 2)


def f(x: bytes) -> int:
    return len(x)


def g(x: bytearray) -> None:
    x.append(1)


print(f(name), isinstance(name, bytes), isinstance(ba, bytes), isinstance(ba, bytearray))
g(ba)
print(ba, type(name).__name__, type(ba) is bytearray)
print({b"a", b"b", b"a"} == {b"b", b"a"}, hash(name) == hash(b"POSS"))
e = b""
print(e, len(e), bool(e), e == b"", e is None, [e, e], {e: 1})
print("s".encode(), "é".encode("latin-1"), str(b"abc", "ascii"), list(name), sorted(name), max(name))
