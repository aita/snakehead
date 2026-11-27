"""Closures that share variables with their function: `nonlocal` assignments, outer variables
assigned again after the closure is made (it reads them when it runs, as CPython does), a
nested function calling itself; default parameter values of nested functions; closures in
__init__ and in methods of a frozen value dataclass; bound methods as values. The last call
indexes past the end of a list a counter fills (IndexError)."""
from collections.abc import Callable
from dataclasses import dataclass


def make_counter(start: int) -> tuple[Callable[[], int], Callable[[], int]]:
    count = start

    def bump() -> int:
        nonlocal count
        count += 1
        return count

    def peek() -> int:
        return count
    return (bump, peek)


def running_text() -> Callable[[str], str]:
    text = ""

    def add(s: str) -> str:
        nonlocal text
        if text:
            text = text + "," + s
        else:
            text = s
        return text
    return add


def late_binding() -> list[int]:
    x = 1
    f: Callable[[], int] = lambda: x * 10
    first = f()
    x = 2
    return [first, f()]


def factorial(n: int) -> int:
    def fact(k: int) -> int:
        if k <= 1:
            return 1
        return k * fact(k - 1)
    return fact(n)


def fib_memo(n: int) -> int:
    memo: dict[int, int] = {}

    def fib(k: int) -> int:
        if k < 2:
            return k
        if k in memo:
            return memo[k]
        r = fib(k - 1) + fib(k - 2)
        memo[k] = r
        return r
    return fib(n)


def greet_all(names: list[str]) -> list[str]:
    def greet(name: str, greeting: str = "hello", times: int = 1) -> str:
        return (greeting + " " + name + "! ") * times
    out: list[str] = []
    for n in names:
        out.append(greet(n))
    out.append(greet("bob", "hi"))
    out.append(greet("cy", times=2))
    out.append(greet("dee", greeting="yo", times=3))
    return out


class Button:
    def __init__(self, label: str) -> None:
        self.label = label
        self.clicks = 0
        self.on_click: Callable[[], str] = lambda: self.label + " clicked " + str(self.clicks)

    def click(self) -> str:
        self.clicks += 1
        return self.on_click()


@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    def scaler(self) -> "Callable[[float], Vec]":
        return lambda k: Vec(self.x * k, self.y * k)

    def dot(self, other: "Vec") -> float:
        return self.x * other.x + self.y * other.y


class Account:
    def __init__(self, owner: str) -> None:
        self.owner = owner
        self.balance = 0

    def deposit(self, n: int) -> int:
        self.balance += n
        return self.balance


class Savings(Account):
    def deposit(self, n: int) -> int:
        self.balance += n * 2
        return self.balance


def apply_twice(f: Callable[[int], int], x: int) -> int:
    f(x)
    return f(x)


def main() -> None:
    bump, peek = make_counter(10)
    print(bump(), bump(), peek())
    bump2, peek2 = make_counter(0)
    print(bump2(), peek(), peek2())
    add = running_text()
    add("a")
    add("b")
    print(add("c"))
    print(late_binding(), factorial(10), fib_memo(30))
    print(greet_all(["ann"]))
    b = Button("ok")
    b.click()
    print(b.click())
    v = Vec(1.0, 2.0)
    s = v.scaler()
    print(s(3.0), s(0.5).dot(v))
    acct = Account("ann")
    dep = acct.deposit
    print(dep(5), apply_twice(acct.deposit, 10), acct.balance)
    sav: Account = Savings("bob")
    print(apply_twice(sav.deposit, 1))
    dot_v: Callable[[Vec], float] = v.dot
    print(dot_v(Vec(3.0, 4.0)))
    seen: list[int] = []

    def remember(k: int) -> None:
        seen.append(k)
    for i in range(3):
        remember(i * i)
    total = 0

    def add_seen() -> None:
        nonlocal total
        for k in seen:
            total += k
    add_seen()
    print(assigned_inside())
    print(seen, total, seen[total])


def assigned_inside() -> tuple[int, int]:
    # a plain assignment to a nonlocal variable (no +=) reaches the enclosing function, also
    # from a function nested two deep; total is read from its cell after the call assigning it
    k = 1
    total = 0

    def setk(v: int) -> None:
        nonlocal k
        k = v

    def outer() -> int:
        def deep() -> None:
            nonlocal total
            total = 7
        deep()
        return total
    setk(5)
    return (k, outer() + total)


if __name__ == "__main__":
    main()
