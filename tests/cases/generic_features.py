"""Generic functions beyond inference from positional arguments: bounds (T: Shape, T: int)
and constraints (T: (int, str)), keyword arguments and defaults in a generic call, a generic
function as a value, closures inside a generic function, generic methods. The last call takes the first
element of an empty list (IndexError)."""
from collections.abc import Callable


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 0.0


class Square(Shape):
    def __init__(self, side: float) -> None:
        super().__init__("square")
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Circle(Shape):
    def __init__(self, r: float) -> None:
        super().__init__("circle")
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r


def largest[S: Shape](shapes: list[S]) -> S:
    best = shapes[0]
    for s in shapes:
        if s.area() > best.area():
            best = s
    return best


def describe[S: Shape](s: S) -> str:
    return s.name + " " + str(s.area())


def total[N: int](xs: list[N]) -> int:
    t = 0
    for x in xs:
        t += x
    return t


def twice[T: (int, str)](x: T) -> T:
    return x + x


def biggest[T: (int, float, str)](a: T, b: T) -> T:
    return a if a > b else b


def pad[T](xs: list[T], fill: T, n: int = 3) -> list[T]:
    out: list[T] = []
    for x in xs:
        out.append(x)
    while len(out) < n:
        out.append(fill)
    return out


def first[T](xs: list[T]) -> T:
    return xs[0]


def apply[T, U](f: Callable[[T], U], x: T) -> U:
    return f(x)


def counter_of[T](xs: list[T]) -> Callable[[T], int]:
    def count(y: T) -> int:
        return len(pad(xs, y, len(xs) + 2))
    return count


def map_with[T](xs: list[T], f: Callable[[T], T], times: int) -> list[T]:
    out: list[T] = []
    for x in xs:
        step: Callable[[T], T] = lambda v: f(v)
        y = x
        for _ in range(times):
            y = step(y)
        out.append(y)
    return out


class Labeler:
    def __init__(self, prefix: str) -> None:
        self.prefix = prefix
        self.count = 0

    def tag[T](self, x: T) -> tuple[str, T]:
        self.count += 1
        return (self.prefix + str(self.count), x)

    def pick[T](self, xs: list[T], i: int = 0) -> T:
        label, v = self.tag(xs[i])
        return v


def main() -> None:
    sq = [Square(2.0), Square(3.0), Square(1.5)]
    big = largest(sq)
    print(big.side, big.area())
    mixed: list[Shape] = [Circle(1.0), Square(2.0)]
    print(largest(mixed).name, describe(Circle(2.0)), describe(big))
    print(total([1, 2, 3, 4]))
    print(twice(21), twice("ab"), biggest(3, 7), biggest(2.5, -1.0), biggest("pear", "apple"))
    print(pad([1, 2], 0), pad(["a"], "-", n=4), pad(fill=9, xs=[5]), pad(n=2, fill="z", xs=["x"]))
    pick: Callable[[list[str]], str] = first
    print(pick(["p", "q"]))
    get_int: Callable[[list[int]], int] = first
    print(apply(get_int, [4, 5]))
    words = ["a", "b", "a"]
    c = counter_of(words)
    print(c(words[0]), c(words[1]))
    print(map_with([1, 2], lambda v: v * 3, 2), map_with(["x"], lambda s: s + "!", 3))
    lab = Labeler("#")
    print(lab.tag(3.5), lab.tag("s"), lab.pick([10, 20], 1), lab.pick(i=0, xs=["k"]), lab.count)
    empty: list[int] = []
    print(first(empty))


if __name__ == "__main__":
    main()
