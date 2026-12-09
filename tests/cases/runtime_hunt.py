"""Runtime behaviours found apart from CPython's: a float ** out of range is the catchable
OverflowError (SPEC.md 4.3); a dict iteration checks the size and the entries left, as
CPython's dictiter (a key deleted and another added go on); an empty value assigned to a
bytearray's extended slice deletes it; a dataclass's repr of itself is "..." (reprlib's
recursive_repr); "%c" % n past the range is OverflowError; a run of surrogates printed is one
UnicodeEncodeError over its positions; and a str literal holding surrogates."""

from dataclasses import dataclass, field


def float_pow() -> None:
    # (the exponents are whole: no warning about a negative base; the OverflowError's text is
    # the C library's errno text, which differs between platforms)
    b, two, half = 10.0, 2.0, 0.5
    try:
        print(b**10000.0)
    except OverflowError as e:
        print(type(e).__name__)
    try:
        print(two**1024.0)
    except OverflowError as e:
        print(type(e).__name__)
    try:
        print(half**-2000.0)
    except OverflowError as e:
        print(type(e).__name__)
    n = 10
    try:
        print(n**400.0)
    except OverflowError:
        print("OverflowError")
    print(two**1023.0, half**1074.0)


def dict_iteration() -> None:
    d = {1: 1, 2: 2, 3: 3}
    seen: list[int] = []
    for k in d:
        seen.append(k)
        if k == 2:
            del d[3]
            d[4] = 4
    print(seen, d)
    # the same size, but an entry beyond as many as there were: "keys changed"
    e = {1: 1, 2: 2}
    got: list[int] = []
    try:
        for k in e:
            got.append(k)
            if k == 2:
                del e[1]
                e[5] = 5
    except RuntimeError as err:
        print("RuntimeError", err, got)
    f = {1: 1, 2: 2}
    try:
        for k in f:
            f[k + 10] = 0
    except RuntimeError as err:
        print("RuntimeError", err)
    g = {"a": 1, "b": 2, "c": 3}
    vals: list[int] = []
    for v in g.values():
        vals.append(v)
        if v == 1:
            del g["c"]
            g["d"] = 4
    print(vals)
    # after "keys changed" the iterator is over: StopIteration, as CPython's
    h = {1: 1, 2: 2}
    it = iter(h.keys())
    print(next(it), next(it))
    del h[1]
    h[3] = 3
    try:
        print(next(it))
    except RuntimeError as err:
        print("RuntimeError", err)
    try:
        print(next(it))
    except StopIteration:
        print("StopIteration")


def bytearray_slices() -> None:
    b = bytearray(b"abcdef")
    b[::2] = b""
    print(b)
    c = bytearray(b"abcdefgh")
    c[1:7:3] = bytearray()
    print(c)
    d = bytearray(b"abc")
    d[::-1] = b""
    print(d)
    e = bytearray(b"abc")
    try:
        e[::2] = b"x"
    except ValueError as err:
        print("ValueError", err)


class Boom:
    def __init__(self, i: int) -> None:
        self.i = i

    def __repr__(self) -> str:
        return str([1, 2][self.i])


@dataclass
class N:
    v: int
    nxt: "N | None" = None
    kids: "list[N]" = field(default_factory=list)
    boom: Boom | None = None


@dataclass
class Spelled:
    # fields spelled as the locals a generated repr declares
    repr_running_: int
    recursion_depth_: int
    other: "Spelled | None" = None


def dataclass_repr() -> None:
    a = N(1)
    a.nxt = a
    print(a)
    b = N(2)
    c = N(3, b)
    b.kids.append(c)
    b.kids.append(b)
    print(repr(b))
    print([a, b])
    # an error inside a repr leaves no object marked as under way
    d = N(4)
    d.nxt = d
    d.boom = Boom(5)
    try:
        print(d)
    except IndexError as err:
        print("IndexError", err)
    d.boom = Boom(1)
    print(d)
    sp = Spelled(1, 2)
    sp.other = sp
    print(sp)


def percent_c() -> None:
    print("%c|%3c|%-3c|" % (65, 66, 67))
    for n in [0x110000, -1]:
        try:
            print("%c" % n)
        except OverflowError as e:
            print("OverflowError", e)
        try:
            print(chr(n))
        except ValueError as e:
            print("ValueError", e)


def surrogates() -> None:
    s = "a\ud800b\udc807"  # lone surrogates in a literal (octal escapes in the C++)
    print(len(s), repr(s), repr("\udfff\udbff"))
    for t in [s, "xy" + chr(0xD800), chr(0xDC00) * 3 + "z", "\udfff\udbff"]:
        try:
            print(t)
        except UnicodeEncodeError as e:
            print("UnicodeEncodeError", e)


float_pow()
dict_iteration()
bytearray_slices()
dataclass_repr()
percent_c()
surrogates()
