"""slice as a type: a parameter, isinstance(), slice(...), xs[k] of one, and o[a:b:c] given to a class's methods."""
from typing import overload


class Row:
    def __init__(self, d: list[int]) -> None:
        self.d = d

    def __getitem__(self, k: int | slice) -> int | list[int]:
        if isinstance(k, slice):
            print("slice", k, k.start, k.step is None)
            return self.d[k]
        return self.d[k]

    def __setitem__(self, k: int | slice, v: int) -> None:
        if isinstance(k, slice):
            for i in range(*k.indices(len(self.d))):
                self.d[i] = v
        else:
            self.d[k] = v

    def __delitem__(self, k: slice) -> None:
        del self.d[k]


class Text:
    def __init__(self, s: str) -> None:
        self.s = s

    @overload
    def __getitem__(self, k: int) -> str: ...
    @overload
    def __getitem__(self, k: slice) -> "Text": ...
    def __getitem__(self, k: int | slice) -> "str | Text":
        if isinstance(k, int):
            return self.s[k]
        return Text(self.s[k])


def show(s: slice) -> None:
    start, stop, step = s.indices(5)
    print(s, start, stop, step, s == slice(1, 2), s != slice(1, 2), [i for i in range(*s.indices(6))])


def noisy(n: int) -> int:
    print("noisy", n)
    return n


def every() -> None:
    bounds: list[int | None] = [None, -7, -5, -2, -1, 0, 1, 3, 5, 9]
    steps: list[int | None] = [None, 1, 2, -1, -2, -9]
    xs = [0, 1, 2, 3, 4]
    total = 0
    for a in bounds:
        for b in bounds:
            for c in steps:
                k = slice(a, b, c)
                got = xs[k]
                assert got == [xs[i] for i in range(*k.indices(5))]
                assert "01234"[k] == "".join([str(x) for x in got])
                assert bytes(xs)[k] == bytes(got)
                assert tuple(xs)[k] == tuple(got)
                total = (total * 31 + sum(got) * 7 + len(got)) % 1000003
                ys = xs[:]
                del ys[k]
                total = (total * 31 + sum(ys)) % 1000003
                if c is None or c == 1:
                    ys = xs[:]
                    ys[k] = [7, 8, 9]
                    total = (total * 31 + sum(ys) + ys[0]) % 1000003
    print(total)


def main() -> None:
    r = Row([1, 2, 3, 4, 5])
    print(r[1], r[1:], r[::-1], r[:-1], r[noisy(0):noisy(3):noisy(2)])
    r[1:3] = 9
    r[0] = 8
    print(r.d)
    del r[::2]
    print(r.d)
    t = Text("hello")
    print(t[1], t[1:3].s, t[::-1][0])
    for s in [slice(1, 2), slice(3), slice(None), slice(None, None, -1), slice(4, 0, -2), slice(-2, None)]:
        show(s)
    every()
    ba = bytearray(b"abcdef")
    k = slice(1, 3)
    ba[k] = b"XYZ"
    print(ba, ba[k])
    xs = [1, 2, 3, 4]
    xs[slice(None, None, 2)] = [10, 30]
    print(xs)
    for bad in [slice(None, None, 0), slice(0, 1, 2)]:
        try:
            print(xs[bad])
            xs[bad] = [1, 2, 3]
        except ValueError as e:
            print("ValueError", e)
    try:
        print(slice(1).indices(-1))
    except ValueError as e:
        print("ValueError", e)


main()
