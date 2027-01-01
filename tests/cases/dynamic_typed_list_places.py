# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists whose element type is written, in dynamic code that slices, stores and tests with values of no known type."""


class Canvas:
    def __init__(self, w=4, h=2):
        self.w = w
        self.h = h
        self.buf: list[int] = [0] * (w * h * 3)

    def clear(self, color):
        r, g, b = color
        self.buf[:] = [r, g, b] * (self.w * self.h)

    def row(self, x, n, color):
        r, g, b = color
        row = [r, g, b] * n
        self.buf[x : x + len(row)] = row
        base = x * 3
        self.buf[base : base + 3] = list(color)

    def col(self, y0, n):
        buf = self.buf
        for y in range(y0, y0 + n):
            buf[y] = buf[y] + 1
        return buf


class B:
    def __init__(self):
        self.buf: list[int] = [0] * 6
        self.fs: list[float] = [0.5, 1.5, 2.5]


def fill(b, at, row):
    b.buf[at : at + len(row)] = row
    print(b.buf[at:], b.buf[at], b.buf[: at + 1])
    b.buf[at] = 9
    b.buf[at] += 1
    del b.buf[at]
    del b.buf[at : at + 1]
    print(b.buf, b.fs[at], b.fs[at:])


def local(at, v):
    xs: list[int] = [1, 2, 3, 4]
    xs[at:] = [v, v]
    ys = xs[at:]
    zs: list[int] = xs[:at]
    xs[at] = v
    xs.insert(at, v)
    xs.append(v)
    xs.extend([v])
    xs += [v]
    print(xs, ys, zs, xs[at], xs.pop(at), xs.index(v), v in xs, xs.count(v))
    xs.remove(v)
    print(xs, xs == [1, v], xs + [v], xs * at)


for c in (Canvas(), None):
    if c:
        c.clear((1, 2, 3))
        c.row(1, 2, (7, 8, 9))
        print(c.col(0, 5), c.buf)
        print(c.col(0, 5) is c.buf)
b = B()
fill(b, 1, [7, 8])
for x in (1, 2):
    for v in (5, 4):
        local(x, v)
