"""*args and keyword-only parameters: `*args: T` collects the extra positional arguments as a
tuple[T, ...] (read by index, `in`, len(), loops, slices, sorted(), sum(), min(), max(),
printed as a tuple); `f(*xs)` spreads a list or a tuple into *args, or a tuple variable into
parameters by position; parameters after `*` or `*args` are passed only by keyword, those
before `/` only by position. Methods, constructors, generators, nested functions and
generic functions take them too. The last call indexes past the end of the arguments
(IndexError)."""
from collections.abc import Iterator


def total(*xs: int) -> int:
    t = 0
    for x in xs:
        t += x
    return t


def describe(label: str, *values: float, sep: str = ", ", scale: float = 1.0) -> str:
    return label + ": " + sep.join([f"{v * scale:.1f}" for v in values])


def show(*args: str) -> None:
    print(len(args), args, repr(args), f"{args}", str(args))
    if args:
        print("first", args[0], "last", args[-1], "has b", "b" in args, "not z", "z" not in args)
    else:
        print("no args")


def clamp(x: int, /, lo: int = 0, hi: int = 10) -> int:
    return max(lo, min(x, hi))


def window(*, width: int, height: int = 2) -> int:
    return width * height


def stats(*xs: int) -> tuple[int, int, int]:
    return (sum(xs), min(xs), max(xs))


def rest(*xs: int) -> tuple[int, ...]:
    return xs[1:]


def every_other(*xs: str) -> tuple[str, ...]:
    return xs[::2]


def forward(*xs: int) -> int:
    # *args passed on: the same tuple's elements
    return total(*xs) + total(0, *xs, 100)


def counts(*words: str) -> list[str]:
    return [f"{w}={words.count(w)}@{words.index(w)}" for w in sorted(words)]


def pick(xs: tuple[int, ...], i: int) -> int:
    return xs[i]


class Part:
    def __init__(self, text: str) -> None:
        self.text = text


class Logger:
    def __init__(self, prefix: str, *tags: str) -> None:
        self.prefix = prefix
        self.tags = tags

    def log(self, *parts: Part, level: int = 0) -> None:
        print(self.prefix, self.tags, level, [p.text for p in parts])

    def numbers(self, *ns: int) -> Iterator[str]:
        for n in ns:
            yield f"{self.prefix}{n}"


def squares(*ns: int) -> Iterator[int]:
    for n in ns:
        yield n * n


def biggest[T: (int, str)](first: T, *more: T) -> T:
    best = first
    for m in more:
        if m > best:
            best = m
    return best


def count_all[T](*items: T) -> int:
    return len(items)


def point(x: int, y: int, z: int = 0) -> str:
    return f"({x}, {y}, {z})"


def head_tail(first: int, *others: int) -> str:
    return f"{first} then {others}"


class Base:
    def area(self, *, scale: int = 1) -> int:
        return scale


class Child(Base):
    def area(self, *, scale: int = 1) -> int:
        return 10 * scale


def order(tag: str) -> int:
    print("  evaluated", tag)
    return len(tag)


def nested() -> None:
    base = 100

    def add(*xs: int, extra: int = 0) -> int:
        return base + sum(xs) + extra

    print(add(), add(1, 2), add(1, 2, extra=3), add(*[4, 5]))


def main() -> None:
    print(total(), total(1), total(1, 2, 3))
    nums = [4, 5, 6]
    print(total(*nums), total(1, *nums), total(*nums, 1), total(*nums, *nums))
    pair = (7, 8)
    print(total(*pair), total(*(1, 2, 3)))
    print(describe("plain"), describe("v", 1.0, 2.5), describe("s", 1.0, 2.0, sep=" | ", scale=2.0))
    show()
    show("a")
    show("a", "b", "c")
    print(clamp(15), clamp(-3), clamp(5, 6), clamp(5, hi=4), clamp(12, lo=1, hi=11))
    print(window(width=3), window(height=5, width=2))
    print(stats(3, 1, 2), rest(1, 2, 3), rest(1), rest(), every_other("a", "b", "c", "d", "e"))
    print(forward(1, 2), forward())
    print(counts("b", "a", "b", "c", "b"))
    print(pick((1, 2, 3), -1), pick(rest(9, 8, 7), 0))
    t: tuple[int, ...] = (10, 20, 30)
    print(t, len(t), list(t), sorted(t, reverse=True), 20 in t, [x * 2 for x in t])
    lg = Logger("[x]", "net", "io")
    lg.log(Part("hello"), Part("world"), level=2)
    lg.log()
    print(Logger("[y]").tags, [s for s in lg.numbers(1, 2)], [q for q in squares(*nums)], [q for q in squares()])
    print(biggest(3), biggest(3, 9, 4), biggest("pear", "apple", "zoo"))
    print(count_all(1.5, 2.5), count_all(*["a", "b", "c"]))
    nested()
    xy = (3, 4)
    xyz = (1, 2, 3)
    print(point(*xy), point(*xyz), point(*xy, z=9), point(*(5, 6)), point(*[7, 8]))
    print(head_tail(*xy), head_tail(*xyz), head_tail(*xy, *nums), head_tail(0, *xy), head_tail(*[1]))
    shapes: list[Base] = [Base(), Child()]
    print([b.area() for b in shapes], [b.area(scale=3) for b in shapes])
    # arguments are evaluated in source order, *args among them
    print(describe("order", float(order("ab")), float(order("cde")), scale=float(order("f"))))
    print(pick((1, 2), 2))


if __name__ == "__main__":
    main()
