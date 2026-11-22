"""Closures: nested functions and lambdas that read outer variables assigned once; module
functions as values; Callable parameters, results, locals, list elements and fields; a
closure made inside a closure. The last call indexes past the end of a captured list
(IndexError)."""
import sys
from collections.abc import Callable
from dataclasses import dataclass


@dataclass
class Item:
    name: str
    price: int


def double(x: int) -> int:
    return x * 2


def apply_all(fs: list[Callable[[int], int]], x: int) -> list[int]:
    out: list[int] = []
    for f in fs:
        out.append(f(x))
    return out


def make_adder(n: int) -> Callable[[int], int]:
    def add(x: int) -> int:
        return x + n
    return add


def make_scaler(k: float) -> Callable[[float], float]:
    return lambda v: v * k


def compose(f: Callable[[int], int], g: Callable[[int], int]) -> Callable[[int], int]:
    return lambda x: g(f(x))


def count_if(items: list[Item], test: Callable[[Item], bool]) -> int:
    n = 0
    for it in items:
        if test(it):
            n += 1
    return n


def make_counter_text(prefix: str) -> Callable[[int], str]:
    sep = ": "

    def text(i: int) -> str:
        def inner(j: int) -> str:
            return prefix + sep + str(j)
        return inner(i * 10)
    return text


class Button:
    def __init__(self, label: str, on_click: Callable[[], None]) -> None:
        self.label = label
        self.on_click = on_click

    def click(self) -> None:
        print("click", self.label)
        self.on_click()


class Counter:
    def __init__(self, step: int) -> None:
        self.step = step
        self.total = 0

    def adder(self) -> Callable[[int], int]:
        # a closure in a method: it captures self
        return lambda x: x * self.step + self.total

    def bump_all(self, xs: list[int]) -> None:
        def bump(x: int) -> None:
            self.total += x * self.step
        for x in xs:
            bump(x)

    def label(self) -> Callable[[str], str]:
        prefix = "#"

        def show(name: str) -> str:
            inner: Callable[[], str] = lambda: prefix + name + "=" + str(self.total)
            return inner()
        return show


def say_hello() -> None:
    print("hello")


def pick(xs: list[int]) -> Callable[[int], int]:
    return lambda i: xs[i]


def main() -> None:
    add5 = make_adder(5)
    print(add5(1), make_adder(-2)(10))
    print(apply_all([double, add5, lambda x: x - 1], 7))
    half = make_scaler(0.5)
    print(half(3.0))
    both = compose(double, add5)
    print(both(4), compose(add5, double)(4))
    items = [Item("apple", 120), Item("pear", 80), Item("fig", 300)]
    limit = 100
    print(count_if(items, lambda it: it.price > limit), count_if(items, lambda it: len(it.name) == 4))
    t = make_counter_text("row")
    print(t(3))
    b = Button("ok", say_hello)
    b.click()
    greeting = "bye"
    b2 = Button("quit", lambda: print(greeting))
    b2.click()
    f: Callable[[int], int] = lambda x: x * x
    print(f(9))
    c = Counter(3)
    add = c.adder()
    print(add(2))
    c.bump_all([1, 2])
    print(c.total, add(2), c.label()("n"))
    get = pick([1, 2, 3])
    print(get(0), get(len(sys.argv) + 5))


if __name__ == "__main__":
    main()
