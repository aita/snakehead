# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""pickle of plain values, whose stream is written and read at once: its bytes at the sizes where an opcode, a batch or a
frame changes, values met again, values that hold themselves, and streams with a fault."""
import datetime
import pickle


def digest(value):
    streams = [pickle.dumps(value, p) for p in (4, 5, None, 2)]
    for s in streams:
        assert pickle.dumps(pickle.loads(s), 5) == pickle.dumps(pickle.loads(streams[0]), 5)
    return " ".join(str(len(s)) + ":" + hex(int.from_bytes(s, "big") % (2**31 - 1)) for s in streams)


ints = [0, 1, 255, 256, 65535, 65536, -1, 2**31 - 1, 2**31, -(2**31), -(2**31) - 1, 2**62, -(2**62), 2**63, 2**64, -(2**64), 2**2030,
        2**2039, -(2**2039), 2**2040, 127 << 56, 128 << 56]
print(pickle.dumps(ints), digest(ints))
print(pickle.dumps([None, True, False, 1.5, -0.0, float("inf"), "", b"", "", b"", "\u00e9", "\ud800", "\U0001f600", b"\xff", (), (1,), (1, 2), (1, 2, 3), (1, 2, 3, 4), [], {}]))
for n in (0, 1, 2, 3, 999, 1000, 1001, 2000, 2001):
    print(n, digest(list(range(n))), digest({i: str(i) for i in range(n)}), digest(tuple(range(n))))
for n in (255, 256, 65535, 65536, 65537, 200000):
    print(n, digest("x" * n), digest(b"x" * n), digest(["\u00e9" * n, 1, "y" * n]))
print(digest(["a longer word %d" % i for i in range(4000)]), digest({"k%d" % i: [i, float(i)] for i in range(2600)}))
shared = ["a", "b"]
key = "key"
same = pickle.loads(pickle.dumps([shared, shared, {key: shared, "o": key}, (shared, key), (shared, key)]))
print(same, same[0] is same[1], same[2]["key"] is same[0], digest([shared, shared, {key: shared}, (key, shared)]))
pair = (1, "two")
print(pickle.dumps([pair, pair, [pair]]))
loop = [1]
loop.append(loop)
looped = pickle.loads(pickle.dumps(loop))
print(looped[1] is looped, pickle.dumps(loop))
d = {}
d["self"] = d
t = ([],)
t[0].append(t)
back = pickle.loads(pickle.dumps(t))
print(pickle.dumps(d), pickle.dumps(t), back[0][0] is back)
deep = []
for _ in range(1000):
    deep = [deep]
print(digest(deep))
day = datetime.date(1980, 5, 7)
days = [day, day, datetime.date(2024, 2, 29), (day,)]
print(pickle.dumps(days), pickle.loads(pickle.dumps(days)), pickle.dumps({day: day}))
print(pickle.dumps([{1, 2}, 3]), pickle.dumps([frozenset([1])]), pickle.dumps(bytearray(b"ab")), pickle.dumps(range(3)))
good = pickle.dumps(["abc", {"x": 1}, (1, 2)])
for at in range(0, len(good), 3):
    for bad in (good[:at], good[:at] + b"\xff" + good[at + 1:], good[:at] + b"0" + good[at:], good[:at] + b"(" + good[at:]):
        try:
            print(at, pickle.loads(bad), end=" ")
        except Exception as e:
            print(at, type(e).__name__, e, end=" ")
print()
for text in (b"\x80\x04]}.", b"\x80\x04}](K\x01K\x02u.", b"\x80\x04}(]K\x02u.", b"\x80\x04N.trailing", b"\x80\x06N.", b"\x80\x04\x8c\x01\xff.",
             b"\x80\x04K\x01K\x02\x87.", b"e.", b"\x80\x04(K\x01t.", b"\x80\x04]K\x01a.", b"\x80\x04}K\x01K\x02s.", b"\x80\x04h\x00.", b""):
    try:
        print(pickle.loads(text), end=" ")
    except Exception as e:
        print(type(e).__name__, e, end=" ")
print()
