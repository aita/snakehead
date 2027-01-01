# snakehead: mode=python
"""A canvas without hints: numbers and bytes go in, and every name has a type but the
one that holds two (tests/checks/inferred). The methods that nothing calls say nothing of the fields'."""

W = 64
H = 40
label = 0
label = "canvas"


class Canvas:
    def __init__(self, w=W, h=H):
        self.w = w
        self.h = h
        self.buf = bytearray(w * h * 3)
        self.depth = [0.0] * w

    def clear(self, rgb):
        self.buf[:] = bytes(rgb) * (self.w * self.h)

    def pixel(self, x, y, color):
        base = (y * self.w + x) * 3
        self.buf[base:base + 3] = bytes(color)
        self.depth[x] = None

    def resize(self, w, h):
        self.w = w
        self.h = h
        self.buf = [0] * (w * h)

    def column(self, x, top, bottom, tex, u, shade):
        w = self.w
        buf = self.buf
        y0 = max(0, int(top))
        y1 = min(self.h, int(bottom))
        if y1 <= y0:
            return
        size = 16
        step = size / (bottom - top)
        v = (y0 - top) * step
        base = (y0 * w + x) * 3
        for y in range(y0, y1):
            c = int(tex[(int(v) & 15) * size + u] * shade)
            if c > 255:
                c = 255
            buf[base] = c
            buf[base + 1] = c >> 1
            buf[base + 2] = c >> 2
            base += w * 3
            v += step

    def rect(self, x0, y0, x1, y1, rgb):
        x0 = max(0, x0)
        y0 = max(0, y0)
        x1 = min(self.w, x1)
        y1 = min(self.h, y1)
        r, g, b = rgb
        for y in range(y0, y1):
            i = (y * self.w + x0) * 3
            for _ in range(x0, x1):
                self.buf[i] = r
                self.buf[i + 1] = g
                self.buf[i + 2] = b
                i += 3

    def blend(self, x, y, rgb, a):
        i = (y * self.w + x) * 3
        for k in range(3):
            old = self.buf[i + k]
            self.buf[i + k] = min(255, max(0, int(old + (rgb[k] - old) * a)))

    def total(self):
        s = 0
        for b in self.buf:
            s += b
        return s


def main():
    c = Canvas()
    tex = bytes((i * 7) & 255 for i in range(256))
    c.clear((1, 2, 3))
    for x in range(c.w):
        dist = 1.0 + x / 16.0
        half = 20.0 / dist
        c.column(x, 20.0 - half, 20.0 + half, tex, x & 15, 1.0 / dist)
        c.depth[x] = dist
    c.rect(-2, 30, 10, 60, (9, 8, 7))
    c.blend(3, 3, (200, 100, 50), 0.5)
    print(label, c.total(), c.w, c.h, len(c.buf), c.buf[300], c.depth[5])


main()
