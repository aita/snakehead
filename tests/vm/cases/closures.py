# SPDX-License-Identifier: MIT
from collections.abc import Callable, Iterator


def make_adder(n: int) -> Callable[[int], int]:
    def add(x: int) -> int:
        return x + n

    return add


def make_counter() -> Callable[[], int]:
    count = 0

    def step() -> int:
        nonlocal count
        count += 1
        return count

    return step


def apply_twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x))


def square(x: int) -> int:
    return x * x


def compose(f: Callable[[int], int], g: Callable[[int], int]) -> Callable[[int], int]:
    return lambda x: f(g(x))


class Greeter:
    def __init__(self, name: str) -> None:
        self.name = name

    def greet(self, who: str) -> str:
        return f"{self.name} greets {who}"

    def greeter_for(self, who: str) -> Callable[[], str]:
        return lambda: self.greet(who)


class Loud(Greeter):
    def greet(self, who: str) -> str:
        return f"{self.name.upper()} GREETS {who.upper()}"


def handlers() -> list[Callable[[str], str]]:
    prefix = ">"
    out: list[Callable[[str], str]] = []
    out.append(lambda s: prefix + s)
    out.append(lambda s: s + "<")
    out.append(lambda s: s.upper())
    return out


def accumulate(xs: list[int]) -> list[int]:
    total = 0
    sums: list[int] = []

    def add(x: int) -> None:
        nonlocal total
        total += x
        sums.append(total)

    for x in xs:
        add(x)
    return sums


def gen_with_closure(k: int) -> Iterator[int]:
    scale = lambda x: x * k
    for i in range(3):
        yield scale(i)


def outer_inner(a: int) -> int:
    def middle(b: int) -> int:
        def inner(c: int) -> int:
            return a + b + c

        return inner(10)

    return middle(100)


def main() -> None:
    add5 = make_adder(5)
    print(add5(1), make_adder(-1)(1))
    c1 = make_counter()
    c2 = make_counter()
    print(c1(), c1(), c1(), c2())
    print(apply_twice(add5, 0), apply_twice(square, 3))
    inc_then_square = compose(square, add5)
    print(inc_then_square(2))
    g = Greeter("ann")
    print(g.greeter_for("bob")())
    l = Loud("cy")
    hello: Callable[[str], str] = l.greet
    print(hello("dee"), l.greeter_for("eve")())
    for h in handlers():
        print(h("x"))
    print(accumulate([1, 2, 3, 4]))
    print([v for v in gen_with_closure(7)])
    print(outer_inner(1))
    print(sum(x * 2 for x in range(5)), any(x > 3 for x in [1, 5]))
    fs = [make_adder(i) for i in range(3)]
    print([f(10) for f in fs])


main()
