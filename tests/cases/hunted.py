"""Programs that once compiled to something other than what CPython does (found by the
bug hunt over generators, unions, closures, modules and the newer str and list features),
each a small function; the comments name what went wrong."""
from collections.abc import Generator
from dataclasses import dataclass
from enum import Flag, IntFlag, auto
from typing import Final

LOWEST: Final = -9223372036854775807 - 1


class Perm(Flag):
    R = auto()
    W = auto()
    X = auto()


class Bits(IntFlag):
    ONE = 1
    TWO = 2


@dataclass
class Item:
    v: int


def narrowed_updates() -> None:
    # an augmented assignment to a local narrowed to one member of its union was the
    # variant's own `+=` (C++ that did not compile); an assignment of the member's type
    # ended the narrowing, so `u *= 2` after `u = u + 1` was rejected
    v: int | None = 4
    if v is not None:
        v += 1
        v *= 3
    w: int | str = "a"
    if isinstance(w, str):
        w += "é"
    else:
        w -= 1
    u: int | str = 4
    if isinstance(u, int):
        u = u + 1
        u *= 2
    f: float | None = None
    for i in range(3):
        if f is None:
            f = 0.5
        else:
            f += i
    print(v, w, u, f)


def drop(xs: list[Item], x: Item) -> int:
    xs.remove(x)
    return len(xs)


def removed_between_reads() -> None:
    # remove() on a list of dataclasses (snakehead::py_remove) counted as pure and not writing
    # the list, so the calls of drop() were not kept between the reads of the list around
    # them (C++ evaluates arguments and operands in any order)
    xs = [Item(1), Item(2), Item(3), Item(4)]
    print(len(xs), drop(xs, Item(2)), len(xs))
    t = xs[-1].v + drop(xs, Item(4)) * 100 + xs[-1].v * 10000
    print(t, xs.index(Item(3)), xs.count(Item(1)))


def repeated_text() -> None:
    # "ab" * n with a literal and a range counter (a std::int64_t) or a literal count was
    # `"ab" * i` in the C++, which did not compile
    for i in range(3):
        a = "é" * i
        b = i * "ab"
        print(a, b, f"{'x' * i}|", len("z" * i), "-" * (i + 1), 2 * "=")


def zero_padding() -> None:
    # a 0 before the width: a str was rejected ("'=' alignment not allowed"), as before
    # CPython 3.10, where it now pads with zeros and stays left-aligned; with an alignment
    # given, the fill stayed a space where CPython's is zeros
    s = "é"
    n = -5
    x = 2.5
    print(f"[{s:010}] [{s:>05}] [{s:x>05}] [{n:>05}] [{n:^07}] [{x:<07}] [{x:>010,.2f}]")
    for w in ["0", "05", ">05", "x<05"]:
        print(f"[{s:{w}}] [{n:{w}}] [{x:{w}}]")


def smallest_int() -> None:
    # -9223372036854775807 - 1, folded, was written `std::int64_t{-9223372036854775808}`:
    # C++ has no such literal (it negates one beyond int64), so it did not compile
    best = -9223372036854775807 - 1
    xs = [LOWEST, best, LOWEST // 2]
    print(best, xs, best + 1, f"{LOWEST:x}", LOWEST == best)
    for i in range(LOWEST, LOWEST + 2):
        print(i)


class Perms:
    def __init__(self) -> None:
        self.p = Perm.R
        self.all = [Perm.R, Perm.W]


def flag_updates() -> None:
    # x |= F.A of a Flag value was rejected ("unsupported operand types"), though x | F.A
    # was accepted; an IntFlag's took the int path of the C++
    x = Perm.R
    x |= Perm.X
    x &= ~Perm.R
    x ^= Perm.W
    o = Perms()
    o.p |= Perm.W
    o.all[1] ^= Perm.W | Perm.X
    g = Bits.ONE
    g |= Bits.TWO
    g |= 4
    print(x, o.p, o.all, g, int(g))


@dataclass
class Link:
    v: int
    nxt: "Link | None" = None


def narrowed_in_values() -> None:
    # `and` and `or` as a value (not a condition) did not narrow their later operands:
    # `x.nxt is not None and x.nxt.v == 2` was rejected ("this value may be None")
    lst = Link(1, Link(2, Link(3)))
    a = lst.nxt is not None and lst.nxt.v == 2
    m: int | str = "x"
    b = isinstance(m, str) and m.upper() == "X"
    c = lst.nxt is None or lst.nxt.v > 5
    ns: list[Link | None] = [lst, lst.nxt, None]
    print(a, b, c, [n is not None and n.v > 1 for n in ns], isinstance(m, int) or len(m) == 1)


class Shade:
    def name(self) -> str:
        return "shade"


class Light(Shade):
    def name(self) -> str:
        return "light"


class Dark(Shade):
    pass


def shade_of(k: int) -> Shade:
    return Light() if k > 1 else Shade()


def maybe_shade(k: int) -> Shade | None:
    return Dark() if k > 1 else (Light() if k == 1 else None)


def subclass_branches() -> None:
    # `Sub() if c else Base()` where a Base is expected was rejected ("the branches have
    # different types"), and two subclasses' objects made a C++ conditional of unrelated
    # pointer types
    b: Shade = Light() if len("x") == 1 else Dark()
    p = maybe_shade(2)
    print(b.name(), [shade_of(k).name() for k in range(3)], p.name() if p is not None else "-", maybe_shade(0) is None)


def literal_chains() -> None:
    # a comparison chain with two str literals side by side compared them as C++ pointers:
    # `"abc" < "abd" < "b"` was False (a single comparison made one a snakehead::str)
    w = "m"
    print("a" < "b" < "c", "abc" < "abd" < "b", "x" == "x" == "x", "b" > "a" >= "a", w < "n" < "o")


def empty_strs() -> None:
    # an empty str made from an empty view (a slice past the end, an empty join) passed its
    # null data() to memcpy, undefined behaviour that UBSan reports (SNAKEHEAD_CLANG_FLAGS=
    # "-fsanitize=address,undefined" in WSL)
    s = "héllo"
    parts: list[str] = []
    print(repr(s[10:]), repr(s[3:1]), repr("".join(parts)), repr(s[::-1][5:]), len(s[2:2] + ""))


class Tree:
    def __init__(self, name: str) -> None:
        self.name = name
        self.kids: list[Tree] | None = None
        self.tags: dict[str, int] | None = None

    def reset(self) -> None:
        self.kids = []
        self.tags = {}


def empty_into_unions() -> None:
    # an empty list or dict where a union of one list (dict) type is expected was rejected
    # ("an empty list needs a type"), though the annotation gives it
    t = Tree("r")
    t.reset()
    xs: list[int] | None = []
    ys: list[str] | int = ["q"]
    print(t.kids is not None and len(t.kids) == 0, t.tags, xs, ys)


def unicode_decimals() -> None:
    # int() and float() of Unicode decimal digits (`int("٣٤")`, which isdigit() accepts) were
    # a ValueError fault; CPython takes any decimal digit as its ASCII digit
    for s in ["٣٤", " -۱۲ ", "１２３", "𝟘𝟙𝟚", "1٢3", "٣_٤", " ٧　"]:
        print(repr(s), int(s), float(s))
    print(float("٣.٥"), float("-١e٢"))


def converted_with_spec() -> None:
    # !s or !r with a format spec formatted the value itself: f"{True!s:>5}" was "    1"
    # (the bool as an int) and f"{5!r:3}" right-aligned, where CPython formats the str
    t = True
    n = 5
    x = 2.5
    w = 6
    print(f"[{t!s:>5}] [{t!r:^7}] [{n!r:3}] [{n!s:>4}] [{x!s:<6}] [{x!r:>{w}}] [{Perm.W!s:>8}] [{'é'!r:>5}]")


@dataclass
class Twig:
    v: int
    kids: list["Twig"]


def self_holding_dataclass() -> None:
    # a dataclass holding a list of itself sent the checks of print and == into an endless
    # walk over its field types: the compiler never finished
    a = Twig(0, [Twig(1, []), Twig(2, [Twig(3, [])])])
    b = Twig(0, [Twig(1, []), Twig(2, [Twig(3, [])])])
    print(a, a == b, a.kids[1] in b.kids, b.kids.count(Twig(1, [])))
    b.kids[1].kids[0].v = 4
    print(a == b, a != b)


def accumulate() -> Generator[int, int | None, None]:
    total = 0
    while True:
        x = yield total
        if x is None:
            total = 0
        else:
            total += x


def accumulate_twice() -> Generator[int, int | None, None]:
    yield from accumulate()


def none_sent() -> None:
    # next() of a generator whose send type has None (`int | None`) resumed its yield with the
    # union's first member, 0, where CPython sends None
    g = accumulate()
    h = accumulate_twice()
    print(next(g), g.send(5), g.send(None), g.send(3), next(g), next(h), h.send(4), next(h))


def triangle(n: int) -> list[list[int]]:
    rows: list[list[int]] = [[1]]
    for _ in range(n - 1):
        prev = rows[-1]
        rows.append([1] + [prev[i] + prev[i + 1] for i in range(len(prev) - 1)] + [1])
    return rows


def negative_literal_index() -> None:
    # `f()[-1]` of a function with effects stopped the compiler ("internal error: Cpp_shape.
    # needs_pre is true, but the lowering wrote no statements"): -1 counted as a negation that
    # may overflow, so the call was to go into a temporary, which the lowering (rightly) did
    # not make
    print(triangle(6)[-1], triangle(60)[-1][30], triangle(3)[-2][-1])


def constant_indexes() -> None:
    # as negative_literal_index, for folded constant operands (`f()[1 + 1]`, `f()[0 - 1]`)
    print(triangle(5)[1 + 1], triangle(5)[0 - 1][2 * 2 - 5], triangle(4)[7 // 2][-(1)])


def main() -> None:
    narrowed_updates()
    removed_between_reads()
    repeated_text()
    zero_padding()
    smallest_int()
    flag_updates()
    narrowed_in_values()
    subclass_branches()
    literal_chains()
    empty_strs()
    empty_into_unions()
    unicode_decimals()
    converted_with_spec()
    self_holding_dataclass()
    none_sent()
    negative_literal_index()
    constant_indexes()


if __name__ == "__main__":
    main()
