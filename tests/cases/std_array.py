"""array.array: the constructor, items, slices, methods, operators and errors, of ints and floats."""

import array
from array import array as arr
from collections.abc import Callable
from typing import Final

CODE: Final = "H"


def total(a: arr[int]) -> int:
    n = 0
    for x in a:
        n += x
    return n


def fill(a: arr[float], v: float) -> None:
    for i in range(len(a)):
        a[i] = v * float(i)
        a[i] += 0.5


class Mesh:
    def __init__(self) -> None:
        self.points = arr("f")
        self.index: arr[int] = arr("I", [0, 1, 2])


def attempt(what: str, f: Callable[[], None]) -> None:
    try:
        f()
        print(what, "ok")
    except (TypeError, ValueError, IndexError, OverflowError) as e:
        print(what, type(e).__name__, e)


def items() -> None:
    a = array.array("I", [1, 2, 3])
    a.append(4)
    a.extend([5, 6])
    a.extend(arr("I", (7, 8)))
    a.insert(1, 99)
    print(len(a), total(a), a[0], a[-1], a.pop(), a.pop(0), list(a), a.tolist())
    a.remove(99)
    print(a.index(4), a.count(4), 4 in a, 100 in a, a.typecode, a.itemsize)
    a.reverse()
    print(a.tobytes(), bytes(a) == a.tobytes())
    b = arr(CODE, b"\x01\x00\x02\x00")
    b.frombytes(b"\xff\xff")
    b.fromlist([7])
    print(list(b), b.itemsize)
    f = arr("f", [0.1] * 3)
    fill(f, 1.5)
    print(list(f), f.typecode)
    d = arr("d", range(0))
    print(len(d), bool(d), bool(f), not d)
    m = Mesh()
    m.points.append(1.25)
    m.index.append(7)
    m.index[0] += 5
    print(list(m.points), list(m.index), sum(m.index))
    print([x * 2 for x in m.index], arr("q", (i * i for i in range(4))).tolist())
    c = a
    c.append(1)
    print(a is c, len(a), max(arr("q", [3, 9, 2])), sorted(arr("d", [2.0, 1.0])), tuple(arr("B", b"ab")))
    n = 0
    xs = arr("b", [1, 2])
    for x in xs:
        if len(xs) < 5:
            xs.append(x)
        n += x
    print(n, xs, array.typecodes)


def slices() -> None:
    a = arr("i", [5, 1, 4, 2, 3])
    print(a, repr(a), arr("f"), arr("d", [1.5, -0.0]), f"{a}")
    print(a[1:3], a[::-1], a[-2:], a[10:], a[::2])
    a[1:2] = arr("i", [7, 8, 9])
    print(a)
    a[::2] = arr("i", [0, 0, 0, 0])
    print(a)
    a[2:6] = a
    print(a)
    a[1:4] = arr("i")
    print(a)
    del a[0]
    del a[1:3]
    print(a, len(a))
    del a[::-2]
    print(a)


def operators() -> None:
    a = arr("i", [0, 0])
    b = a + arr("i", [1])
    print(b, b * 2, 2 * b, b * -1, b == a, b != a, a < b, a <= a, b > a, a >= b)
    c = b
    b += arr("i", [6])
    b *= 2
    print(b, c is b)
    b.byteswap()
    print(b)
    b.clear()
    print(b, a == arr("h", a), not b)
    print(arr("i", [1, 2, 1]).index(1, 1), arr("i", [1, 2, 1]).index(1, -1), array.array("Q", [2**64 - 1]))
    nan = arr("d", [float("nan")])
    print(nan == nan, nan < nan, nan != nan, nan >= nan, arr("d", [1.0]) < arr("d", [1.0, 0.0]))


def errors() -> None:
    a = arr("i", [1, 2, 3])
    u = arr("I")
    empty = arr("d")

    def set_far() -> None:
        a[100] = 1

    def delete_far() -> None:
        del a[-4]

    def stepped() -> None:
        a[::2] = arr("i", [1, 2, 3, 4])

    def other_kind() -> None:
        a[0:1] = arr("h", [1])

    attempt("negative", lambda: u.append(-1))
    attempt("large", lambda: u.append(2**64))   # (between, the message is of the size of C's long)
    attempt("huge", lambda: u.append(2**70))
    attempt("extend", lambda: u.extend([1, 2, -3, 4]))
    print(u)
    attempt("get", lambda: print(a[3]))
    attempt("set", set_far)
    attempt("del", delete_far)
    attempt("stepped", stepped)
    attempt("other kind", other_kind)
    attempt("extend by another", lambda: a.extend(arr("h", [1])))
    attempt("add another", lambda: print(a + arr("h", [1])))
    attempt("pop empty", lambda: print(empty.pop()))
    attempt("pop far", lambda: print(a.pop(7)))
    attempt("remove", lambda: a.remove(9))
    attempt("index", lambda: print(a.index(1, 1)))
    attempt("bytes", lambda: a.frombytes(b"abc"))
    attempt("make", lambda: print(arr("b", [128])))
    attempt("make", lambda: print(arr("b", [-40000])))
    attempt("make", lambda: print(arr("B", [-1])))
    attempt("make", lambda: print(arr("h", [2**15])))
    attempt("make", lambda: print(arr("H", [2**16])))
    try:
        print(arr("i", [2**31]))
    except OverflowError:
        print("make i")   # (its text tells whether a C long has 32 bits, as on WebAssembly)
    attempt("make", lambda: print(arr("l", [2**63])))
    attempt("make", lambda: print(arr("q", [2**63])))
    attempt("make", lambda: print(arr("Q", [-1])))
    attempt("make", lambda: print(arr("Q", [2**64])))
    print(a)


def main() -> None:
    items()
    slices()
    operators()
    errors()


if __name__ == "__main__":
    main()
