# SPDX-License-Identifier: MIT
"""!s and !r of an f-string, str.format() and %: the str() or repr() of the value, which is then formatted; an object's own
__format__ is asked only without a conversion."""
from dataclasses import dataclass


class A:
    def __format__(self, spec: str) -> str:
        return f"<F{spec}>"

    def __str__(self) -> str:
        return "S"

    def __repr__(self) -> str:
        return "R"


class B(A):
    pass


class C:
    def __repr__(self) -> str:
        return "Cr"

    def __format__(self, spec: str) -> str:
        return "CF"


@dataclass
class D:
    n: int = 1

    def __format__(self, spec: str) -> str:
        return "DF" + spec


class Base:
    pass


class E(Base):
    def __str__(self) -> str:
        return "Es"

    def __format__(self, spec: str) -> str:
        return "EF"


def base(e: E) -> str:
    return f"{e!s}{e}"


def g[T: A](x: T) -> str:
    return f"{x!s}|{x!r:>4}|{x}|{x:z}"


def main() -> None:
    a, b, c = A(), B(), C()
    w = 5
    print(f"{a}|{a!s}|{a!r}|{a:q}|{a!s:>4}|{a!r:<4}|{a!s:{w}}|")
    print(f"{b}|{b!s}|{b!r}|{b:q}|{b!s:>4}|{b!r:<4}|")
    print(f"{c}|{c!s}|{c!r}|{c!s:^6}|")
    print(format(str(a), ">5"), format(repr(a), ">5"), format(a, "u"), format(a), str(a), repr(a), format(str(c)))
    print(g(a), g(b))
    y: A = b
    print(f"{y!s}{y=}{y=!s}{y=:k}")
    print(f"{[a]!s}|{(a, 1)!r}|{1.5!s:>6}|{3!r:>4}|{None!s:>6}|{True!r}")
    o: A | None = a if w > 2 else None
    n: A | None = None if w > 2 else a
    s: str | None = "q" if w > 2 else None
    u: A | int = a if w > 2 else 3
    print(f"{o!s}|{o!r}|{n!s}|{n!r}|{s!s}|{s!r}|{u!s}|{u!r}|{s!r:>5}|{o!s:>3}|{u!r:>3}")
    print("{}|{!s}|{!r}|{:>3}|{!s:>4}|{!r:<4}|".format(a, a, a, a, a, a))
    print("%s|%r|%4s|%-4r|%s" % (a, a, a, a, b), "%s" % a, "%r" % (c,))
    one = {1: a}
    print(str([a, b]), f"{[a, b]}", f"{one}", f"{(a, b)!s:>10}")
    print(f"{D()!s}|{D()!r}|{D()}|{D():x}|{E()!s}|{E()}|{E():x}")
    x = 3
    print(f"{x!s}{x!r}{x!s:>3}{x + 1!r:<3}|{2.5!s:>5}|{'s'!r:>5}|{True!s:>5}")


if __name__ == "__main__":
    main()
