# int parameters and results whose every value the compiler proves to be a small int, of 62 bits, are machine integers
# (Semantic.Field_ranges, from every call of the program); one given its own value and a small constant more or less is tested
# at the call. Each function here has a value at an edge, or a caller that the proof must see.
from collections.abc import Callable
from typing import Protocol


def least(n: int) -> int:
    return n - 1


def most(n: int) -> int:
    return n + 1


def past(n: int) -> int:
    """Given 2**62 too: an int of any size."""
    return n * 2


def down(n: int, seen: list[int]) -> int:
    if n == -3:
        return 0
    seen.append(n)
    return 1 + down(n - 1, seen)


def near_the_end(n: int) -> int:
    """A step from a value that nothing counted: no small int, and no error."""
    return n if n > 2**62 else near_the_end(n + 200)


def masked(h: int) -> int:
    return (h * 31 + 7) & (2**62 - 1)


def given_masked(h: int) -> int:
    return h % 1000


def defaults(a: int, b: int = 7, *, c: int = -(2**20)) -> str:
    return f"{a} {b} {c}"


def big_default(a: int = 2**70) -> int:
    return a + 1


def assigned(n: int) -> int:
    while n < 2**64:
        n = n * n + 1
    return n


def as_value(n: int) -> int:
    return n + 1


def apply(f: Callable[[int], int], n: int) -> int:
    return f(n)


def cleaned(n: int) -> int:
    try:
        return 100 // n
    except ZeroDivisionError:
        return -1
    finally:
        print("cleaned", n)


def either(n: int, big: bool) -> int:
    return 2**80 if big else n


def shared(n: int) -> Callable[[], int]:
    def more() -> int:
        nonlocal n
        n += 2**61
        return n

    return more


def fib(n: int) -> int:
    return n if n < 2 else fib(n - 1) + fib(n - 2)


def tak(x: int, y: int, z: int) -> int:
    return z if y >= x else tak(tak(x - 1, y, z), tak(y - 1, z, x), tak(z - 1, x, y))


def ordered(a: int, b: int) -> int:
    return a * 10 + b


def traced(n: int, log: list[int]) -> int:
    log.append(n)
    return n


class Base:
    def __init__(self, size: int, rest: int = 3) -> None:
        self.size = size
        self.rest = rest

    def of(self, n: int) -> int:
        return n + self.size

    def alone(self, n: int) -> int:
        return n - self.size

    @staticmethod
    def fixed(n: int) -> int:
        return n & 255

    def __getitem__(self, n: int) -> int:
        return n + 1


class Below(Base):
    def __init__(self, n: int) -> None:
        super().__init__(n - 1, rest=n)

    def of(self, n: int) -> int:
        return n - self.size


class Asked(Protocol):
    def ask(self, n: int) -> int: ...


class Answers:
    def ask(self, n: int) -> int:
        return n + 5


def ask(a: Asked, n: int) -> int:
    return a.ask(n)


class Ring[T]:
    """The int fields and parameters of a generic class."""

    def __init__(self, size: int, empty: T) -> None:
        self.items = [empty] * size
        self.at = 0
        self.count = 0

    def put(self, x: T, times: int = 1) -> None:
        for _ in range(times):
            self.items[self.at] = x
            self.at = (self.at + 1) % len(self.items)
            self.count += 1

    def back(self, n: int) -> T:
        return self.items[self.at - n]


class Marks:
    """A field that is given what a parameter counted to, and one step more."""

    def __init__(self) -> None:
        self.last = 0
        self.depth = 0

    def visit(self, depth: int, left: int) -> None:
        self.depth = depth
        if self.last < depth + 1:
            self.last = depth + 1
        if left > 0:
            self.visit(depth + 1, left - 1)


print(least(-(2**62) + 1), least(0), most(2**62 - 2), most(-(2**62)))
print(past(3), past(2**62), past(-(2**63)))
seen: list[int] = []
print(down(4, seen), seen)
print(near_the_end(2**62 - 1000) - 2**62, near_the_end(0 + 2**62 - 7) - 2**62)
print(masked(masked(12345)), given_masked(masked(99)))
print(defaults(1), defaults(1, 2), defaults(b=5, a=6), defaults(1, c=9))
print(big_default(), big_default(4))
print(assigned(3), assigned(-1))
print(apply(as_value, 2**62), as_value(3))
print(cleaned(7), cleaned(0))
print(either(3, False), either(3, True))
more = shared(5)
print(more(), more(), more())
print(fib(20), tak(12, 8, 4))
log: list[int] = []
print(ordered(b=traced(1, log), a=traced(2, log)), log)
b = Base(4)
d = Below(10)
print(b.size, b.rest, d.size, d.rest, [o.of(100) for o in (b, d)], d.alone(3), Base.fixed(1000), b[2**62])
print(ask(Answers(), 2**62), Answers().ask(1))
r = Ring(3, "")
for word in ["a", "b", "c", "d"]:
    r.put(word)
r.put("e", times=2)
print(r.back(1), r.back(3), r.at, r.count, Ring(2, 0).back(1))
m = Marks()
m.visit(0, 12)
print(m.last, m.depth)


# A method of a class below a generic one that gives its type parameter as int: it overrides, whatever the base's arguments are


class Shelf[K, V]:
    def __init__(self) -> None:
        self.puts = 0

    def key(self, v: V, i: int) -> int:
        return i

    def put(self, i: int) -> int:
        self.puts += 1
        return i + self.puts


class Numbers(Shelf[str, int]):
    def key(self, v: int, i: int) -> int:
        return v + i

    def put(self, i: int) -> int:
        return i * 2


class Counted(Numbers):
    def own(self, j: int) -> int:
        return j + 1


shelf: Shelf[str, int] = Shelf()
numbers: Shelf[str, int] = Numbers()
print(shelf.key(3, 4), numbers.key(3, 2**70), shelf.put(5), numbers.put(2**62), Counted().own(4), Counted().put(2), shelf.puts)
