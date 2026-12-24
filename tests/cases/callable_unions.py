# A Callable in a union: a lambda, a function's name, a method and a class where one is expected are
# the Callable; isinstance() with the other members tells which the union holds.
from typing import Callable


def sub(repl: str | Callable[[int], str], n: int) -> str:
    if isinstance(repl, str):
        return repl
    return repl(n)


def opt(f: str | Callable[[int], str] | None = None) -> str:
    if f is None:
        return "none"
    if isinstance(f, str):
        return f
    return f(9)


def hexa(n: int) -> str:
    return hex(n)


class Adder:
    def __init__(self, by: int) -> None:
        self.by = by
        self.show: str | Callable[[int], str] = hexa

    def text(self, n: int) -> str:
        return "m" + str(n + self.by)

    def shown(self, n: int) -> str:
        show = self.show
        return show + "!" if isinstance(show, str) else show(n)


class Holder[S: (str, bytes)]:
    def __init__(self, s: S) -> None:
        self.s: S = s

    def put(self, r: S | Callable[["Holder[S]"], S]) -> S:
        if isinstance(r, (str, bytes)):
            return r
        return r(self)


def twice(h: Holder[str]) -> str:
    return h.s * 2


def main() -> None:
    k = 5
    print(sub("x", 1), sub(lambda i: str(i + k), 1), sub(hexa, 255), sub(Adder(4).text, 3), sub(str, 8))
    f: str | Callable[[int], str] = hexa
    print(sub(f, 17))
    f = "now"
    print(sub(f, 17))
    print(opt(), opt("s"), opt(hexa), opt(str), opt(lambda n: "l"))
    a = Adder(1)
    print(a.shown(10))
    a.show = "text"
    print(a.shown(10))
    a.show = a.text
    print(a.shown(10))
    xs: list[str | Callable[[int], str]] = ["a", lambda n: str(n * k), hexa]
    print([sub(x, 6) for x in xs])
    print(Holder("a").put("b"), Holder("a").put(lambda h: h.s + "!"), Holder("a").put(twice))
    print(Holder(b"a").put(b"b"), Holder(b"a").put(lambda h: h.s + b"!"))


main()
