# SPDX-License-Identifier: MIT
"""bytes and str searches of short needles at every place about a word's end, hex() and fromhex(), and ASCII and other text of every
length through encode() and decode()."""

import random

r = random.Random(7)


def naive(s: bytes, p: bytes, start: int) -> int:
    for i in range(start, len(s) - len(p) + 1):
        if s[i : i + len(p)] == p:
            return i
    return -1


checked = 0
for _ in range(20000):
    n = r.randrange(40)
    s = bytes([97 + r.randrange(3) for _ in range(n)])
    p = bytes([97 + r.randrange(3) for _ in range(r.randrange(5))])
    start = r.randrange(6)
    assert s.find(p, start) == (naive(s, p, start) if start <= n else -1)
    assert s.decode().find(p.decode(), start) == s.find(p, start)
    if p:
        assert s.replace(p, b"xy") == b"xy".join(s.split(p))
        assert s.count(p) == len(s.split(p)) - 1
        checked += 1
print(checked)
odd = bytes([0, 128, 255, 1, 127, 129])
for _ in range(5000):
    s = bytes([odd[r.randrange(6)] for _ in range(r.randrange(30))])
    p = bytes([odd[r.randrange(6)] for _ in range(1 + r.randrange(3))])
    assert s.find(p) == naive(s, p, 0)
for n in range(140):
    b = bytes([(i * 37 + n) % 256 for i in range(n)])
    assert (
        bytes.fromhex(b.hex()) == b
        and bytes.fromhex(b.hex(" ")) == b
        and bytes.fromhex(b.hex().upper()) == b
    )
    a = "".join([chr(32 + (i * 7 + n) % 90) for i in range(n)])
    for at in range(0, n, 13):
        t = a[:at] + "é" + a[at:]
        assert t.encode().decode() == t and len(t.encode()) == n + 2
        try:
            (a[:at].encode() + b"\xff" + a[at:].encode()).decode()
        except UnicodeDecodeError as e:
            assert e.start == at
    assert a.encode().decode() == a
table = {ord("a"): "xy", ord("b"): None, ord("c"): "C", ord("é"): "e"}
for n in (0, 1, 5, 255, 256, 257, 600):
    s2 = "".join([chr(97 + (i * i) % 7) for i in range(n)])
    want = s2.replace("a", "xy").replace("b", "").replace("c", "C")
    assert s2.translate(table) == want and (s2 + "é").translate(table) == want + "e"
print("done")
