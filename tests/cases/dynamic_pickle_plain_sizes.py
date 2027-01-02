# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""pickle of plain values, whose stream is written and read at once: its bytes at the sizes where a batch or a frame changes."""
import pickle


def digest(value):
    streams = [pickle.dumps(value, p) for p in (4, 5, None, 2)]
    for s in streams:
        assert pickle.dumps(pickle.loads(s), 5) == pickle.dumps(pickle.loads(streams[0]), 5)
    return " ".join(str(len(s)) + ":" + hex(int.from_bytes(s, "big") % (2**31 - 1)) for s in streams)


for n in (0, 1, 2, 3, 999, 1000, 1001, 2000, 2001):
    print(n, digest(list(range(n))), digest({i: str(i) for i in range(n)}), digest(tuple(range(n))))
for n in (255, 256, 65535, 65536, 65537, 200000):
    print(n, digest("x" * n), digest(b"x" * n), digest(["\u00e9" * n, 1, "y" * n]))
print(digest(["a longer word %d" % i for i in range(4000)]), digest({"k%d" % i: [i, float(i)] for i in range(2600)}))
