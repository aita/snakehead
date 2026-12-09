"""Parameters and calls, grouped: positional, keyword and default arguments; keyword-only
and positional-only parameters; *args collected as a tuple and spread from a list; lambdas,
nested functions, closures sharing a cell (nonlocal) and `global`; module functions and bound
methods as values; the order arguments are evaluated in."""
from collections.abc import Callable

COUNTER = 0
LABEL = "start"


def bump(step: int = 1) -> int:
    global COUNTER
    COUNTER += step
    return COUNTER


def set_label(text: str) -> str:
    global LABEL
    LABEL = text
    return LABEL


def sum_all(*xs: int, start: int = 0) -> int:
    total = start
    for x in xs:
        total += x
    return total


def tag(name: str, *values: str, sep: str = ",", prefix: str = "#", end: str = "!") -> str:
    return prefix + name + sep + sep.join([v for v in values]) + end


def divide(a: int, b: int, /, mode: str = "text") -> str:
    q, r = divmod(a, b)
    if mode == "text":
        return str(q) + "r" + str(r)
    return str(a / b)


def make_counter(start: int) -> Callable[[int], int]:
    count = start

    def step(by: int) -> int:
        nonlocal count
        count += by
        return count

    return step


def make_adder(n: int) -> Callable[[int], int]:
    return lambda x: x + n


def compose(f: Callable[[int], int], g: Callable[[int], int]) -> Callable[[int], int]:
    return lambda x: f(g(x))


def outer(n: int) -> int:
    acc = 0

    def inner(x: int) -> int:
        nonlocal acc
        acc += x * n
        return acc

    for i in [1, 2, 3]:
        inner(i)
    return acc


def fact(n: int) -> int:
    def go(k: int, acc: int = 1) -> int:
        if k <= 1:
            return acc
        return go(k - 1, acc * k)
    return go(n)


def defaults(x: int, scale: int = 10, offset: int = -1) -> int:
    return x * scale + offset


class Greeter:
    def __init__(self, prefix: str) -> None:
        self.prefix = prefix

    def greet(self, name: str, *, loud: bool = False) -> str:
        text = self.prefix + " " + name
        return text.upper() if loud else text


class Plain:
    def __init__(self, n: int) -> None:
        self.n = n

    def add(self, x: int) -> int:
        return self.n + x


def apply(f: Callable[[int], int], xs: list[int]) -> list[int]:
    return [f(x) for x in xs]


def order(tag_name: str) -> int:
    print("eval", tag_name)
    return len(tag_name)


def main() -> None:
    print(bump(), bump(2), COUNTER, bump())
    print(set_label("new"), LABEL)
    print(sum_all(), sum_all(1, 2, 3), sum_all(1, 2, start=10), sum_all(*[4, 5]), sum_all(1, *[2, 3]))
    print(tag("t"), tag("t", "a", "b"), tag("t", "a", sep="|", prefix="@", end="?"), tag("u", *["a", "b"]))
    print(divide(17, 5), divide(17, 5, "float"), divide(17, 5, mode="text"))
    c = make_counter(10)
    print(c(1), c(5), c(1), make_counter(0)(3))
    add5 = make_adder(5)
    print(add5(1), compose(add5, make_adder(2))(10))
    print(outer(2), fact(5), defaults(3), defaults(3, offset=0), defaults(3, 2))
    g = Greeter("hello")
    print(g.greet("bob"), g.greet("bo", loud=True))
    p = Plain(5)
    method = p.add
    print(method(2), p.add(3))
    print(apply(add5, [1, 2, 3]), apply(lambda x: x * x, [1, 2, 3]))

    # arguments are evaluated in source order
    print(order("a") + order("bb"))

    def nested(x: int) -> int:
        def deep(y: int) -> int:
            return y + x
        return deep(10)

    print(nested(5))
    f: Callable[[int], int] = lambda x: x - 1
    mul: Callable[[int, int], int] = lambda a, b: a * b
    print(f(1), mul(3, 4))


main()
