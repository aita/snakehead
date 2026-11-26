"""round (a half to even, with ndigits of floats and ints), divmod, pow with a modulus (a
negative exponent through the inverse), hex, bin, oct, format, hash (CPython 3.14's values of
ints, floats, bools, tuples, frozensets and Enum members; strs are hashed as CPython hashes
them under PYTHONHASHSEED=0, which the corpus test sets), issubclass of class names, the
iterators of iter(), reversed(), map() and filter() (in for loops, in the builtins that take
their elements, and as values with next()), and frozenset (as a dict key and a set's element).
The last line is a pow() with a modulus whose base has no inverse (ValueError)."""
from collections.abc import Iterator
from enum import Enum, IntEnum


class Shape:
    pass


class Circle(Shape):
    pass


class Color(Enum):
    RED = 1
    GREEN = 2


class Level(IntEnum):
    LOW = 1
    HIGH = 7


def noisy(x: int) -> int:
    print("noisy", x)
    return x


def double(x: int) -> int:
    return 2 * x


def is_even(x: int) -> bool:
    return x % 2 == 0


def numbers(n: int) -> Iterator[int]:
    try:
        for i in range(n):
            yield i
    finally:
        print("numbers closed")


class Feed:
    def __init__(self, items: Iterator[int]) -> None:
        self.items = items

    def drain(self) -> list[int]:
        return sorted(self.items)


def generator_values() -> None:
    # a generator held in a variable or a field, taken whole by the builtins
    g = numbers(4)
    print(list(g), list(g))
    h = numbers(5)
    print(next(h), sorted(h, reverse=True))
    print(sum(numbers(5)), max(numbers(3)), min(numbers(3)), sorted(set(numbers(3))), list(map(str, numbers(2))))
    feed = Feed(numbers(3))
    print(feed.drain(), list(feed.items))
    other = Feed(numbers(2))
    print(list(other.items))


def rounding() -> None:
    print(round(0.5), round(1.5), round(2.5), round(-0.5), round(-1.5), round(2.675, 2), round(1.005, 2))
    print(round(0.125, 2), round(0.375, 2), round(12345.678, -2), round(15.0, -1), round(25.0, -1), round(-25.0, -1))
    print(round(1e300, -301), round(5e-324, 400), round(-0.0, 1), round(1.23456789, 5), round(123456789.123456789, 3))
    print(round(7), round(7, 2), round(15, -1), round(25, -1), round(-25, -1), round(1234567, -3), round(-1250, -2))
    print(round(9223372036854775807, -18), round(4999999999999999999, -19), round(Level.HIGH), round(2.5, None))
    print(round(0.1 + 0.2, 15), round(1 / 3, 10), round(2.0 ** 60 + 0.5), round(-7.5), round(1e15 + 0.5))


def arithmetic() -> None:
    print(divmod(7, 2), divmod(-7, 2), divmod(7, -2), divmod(-7, -2), divmod(0, 5))
    print(divmod(7.5, 2), divmod(-7.5, 2), divmod(7, 2.5), divmod(-0.0, 1.0), divmod(1e300, 1e-300))
    q, r = divmod(noisy(17), noisy(5))
    print(q, r)
    print(pow(2, 10), pow(2.0, -1), pow(3, 4, 5), pow(-3, 3, 7), pow(3, 3, -7), pow(2, 0, 1), pow(5, 0, 3))
    print(pow(3, -1, 7), pow(38, -1, 97), pow(2, -3, 9), pow(123456789, 987654321, 1000000007), pow(7, 2, -1))
    print(pow(9223372036854775807, 9223372036854775807, 9223372036854775806), pow(-1, -1, 5))


def text() -> None:
    print(hex(255), hex(-255), hex(0), bin(10), bin(-3), oct(8), oct(-64), hex(True), hex(Level.HIGH))
    print(format(3.14159, ".2f"), format(42, "08b"), format("ab", ">5"), format(1234567, ","), format(7), format(2.5))
    spec = ">6" if len(hex(1)) > 0 else ""
    print(format(12, spec) + "|", format(1.5, ""), format(True, ""))


def hashing() -> None:
    print(hash(0), hash(1), hash(-1), hash(-2), hash(2 ** 61 - 1), hash(2 ** 61), hash(-(2 ** 61)), hash(9223372036854775807))
    print(hash(-9223372036854775807 - 1), hash(True), hash(False), hash(1.0), hash(1.5), hash(-1.5), hash(0.1), hash(-0.0))
    print(hash(1e300), hash(float("inf")), hash(float("-inf")), hash(2.0 ** 70), hash(5e-324), hash(123456.789))
    print(hash((1, 2)), hash((1, 2, 3)), hash(()), hash((1.5, "")), hash(((1, 2), 3)), hash((True, False)))
    print(hash(""), hash("a"), hash("abc"), hash("héllo"), hash("日本語"), hash("😀"), hash(("x", 1)))
    print(hash(frozenset([1, 2, 3])), hash(frozenset([3, 2, 1])), hash(frozenset([1.5])), hash(frozenset(["a", "b"])))
    empty: frozenset[int] = frozenset()
    print(hash(empty), hash(Color.RED), hash(Level.HIGH), hash(1) == hash(1.0) == hash(True))


def classes() -> None:
    print(issubclass(Circle, Shape), issubclass(Shape, Circle), issubclass(Circle, Circle), issubclass(Shape, (Circle, Shape)))


def iterators() -> None:
    xs = [3, 1, 4, 1, 5, 9, 2, 6]
    seen: list[int] = []
    for x in reversed(xs):
        seen.append(x)
    print(seen)
    seen = []
    for i in reversed(range(5)):
        seen.append(i)
    for i in reversed(range(2, 11, 3)):
        seen.append(i)
    for i in reversed(range(10, 0, -3)):
        seen.append(i)
    for i in reversed(range(noisy(4), 1)):
        print("never", i)
    for i in reversed(range(len(xs) - 6, noisy(4))):
        seen.append(i)
    print(seen, [i * i for i in reversed(range(4))])
    print(list(reversed(xs)), list(reversed("héllo")), [c for c in reversed("abc")], sorted(reversed(xs)))
    print(list(map(double, xs)), list(map(str, xs)), sum(map(double, xs)), list(map(lambda a, b: a * b, xs, [1, 2, 3])))
    print(list(filter(is_even, xs)), list(filter(None, [0, 1, 2, 0, 3])), list(filter(lambda s: s, ["", "a", "", "b"])))
    print(max(map(abs, [-7, 3, -2])), min(filter(is_even, xs)), any(map(is_even, xs)), all(map(is_even, xs)))
    print(", ".join(map(str, xs)), sorted(set(map(double, [1, 1, 2]))), sorted(map(str.upper, ["b", "a"])))
    print([y for y in map(double, filter(is_even, xs))], list(map(len, ["a", "bb", "ccc"])))
    words: list[str] = []
    for word in map(str.upper, ["x", "y"]):
        words.append(word)
    for n in filter(is_even, xs):
        words.append(str(n))
    for x in iter(xs):
        words.append(str(x))
    print(words)
    it = iter([10, 20, 30])
    print(next(it), next(it), list(it), list(it))
    m = map(double, numbers(4))
    print(next(m), next(m))
    for v in m:
        print("rest", v)
    for v in map(double, numbers(5)):
        if v > 2:
            break
        print("took", v)
    g = numbers(3)
    for v in map(double, g):
        print("borrowed", v)
        break
    print("still", next(g), list(g))
    rs = reversed(xs)
    xs.pop()
    xs.pop()
    print(list(rs))
    grow = [1, 2]
    for v in iter(grow):
        if v < 4:
            grow.append(v + 2)
    print(grow, list(map(double, iter(grow))))


def frozensets() -> None:
    a = frozenset([1, 2, 3])
    b = frozenset({3, 4})
    print(len(a), 2 in a, 5 not in a, sorted(a | b), sorted(a & b), sorted(a - b), sorted(a ^ b))
    print(a == frozenset([3, 2, 1]), a != b, frozenset([1]) <= a, a < a, a >= frozenset([1, 2]), a.isdisjoint(b))
    print(sorted(a.union(b)), sorted(a.intersection(b)), sorted(a.difference(b)), a.issubset(a | b), a.issuperset(b))
    d: dict[frozenset[int], str] = {a: "a", b: "b"}
    print(d[frozenset([3, 1, 2])], frozenset([4, 3]) in d, len(d))
    s: set[frozenset[str]] = set()
    s.add(frozenset(["x", "y"]))
    s.add(frozenset(["y", "x"]))
    print(len(s), frozenset(c for c in "hello") == frozenset("leho"), sorted(frozenset(map(double, [1, 2, 1]))))
    if frozenset(x for x in [1] if x > 1):
        print("never")
    print(bool(a), frozenset(a) == a)


def main() -> None:
    rounding()
    arithmetic()
    text()
    hashing()
    classes()
    iterators()
    generator_values()
    frozensets()
    print(pow(4, -1, 8))


if __name__ == "__main__":
    main()
