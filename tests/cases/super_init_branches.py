"""More item 6 beside super_init_skipped.py: a base field the subclass sets itself on
one branch only (a field of the class itself set on some paths is still rejected:
rejects/field_on_some_paths.py); super().__init__ under a `match`, a `try` and a `with`; a
generic class (PEP 695) skipping its plain base's __init__; a skipping class in the middle of a
chain whose base has no __init__ of its own (it inherits one), with a subclass reading the
fields; and many such objects made, some of them by an __init__ that raises after part of the
object is built, a few kept, so the collector traces and frees half-set objects. The last line
reads a base field set on the other branch only (AttributeError)."""
from types import TracebackType


class Bad(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


class Base:
    def __init__(self, n: int) -> None:
        self.n = n
        self.label = ""
        self.label = self.describe()

    def describe(self) -> str:
        return "base " + str(self.n)


class Half(Base):
    def __init__(self, on: bool) -> None:
        self.on = on
        if on:
            self.n = 5
        else:
            self.label = "off"

    def describe(self) -> str:
        return "half"


class Matched(Base):
    def __init__(self, kind: str) -> None:
        self.kind = kind
        match kind:
            case "one":
                super().__init__(1)
            case _:
                self.n = -1


class Tried(Base):
    def __init__(self, n: int) -> None:
        self.ok = False
        try:
            if n < 0:
                raise Bad(n)
            super().__init__(n)
            self.ok = True
        except Bad as e:
            self.n = e.code


class Quiet:
    def __enter__(self) -> "Quiet":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        pass


class Within(Base):
    def __init__(self, n: int) -> None:
        self.extra = n
        with Quiet():
            super().__init__(n * 2)


class Holder[T](Base):
    def __init__(self, item: T, ready: bool) -> None:
        self.items = [item]
        if ready:
            super().__init__(len(self.items))


class A:
    def __init__(self) -> None:
        self.a = 1


class B(A):
    pass


class C(B):
    def __init__(self, go: bool) -> None:
        self.c = 3
        if go:
            super().__init__()
        else:
            self.a = 10


class D(C):
    def __init__(self) -> None:
        super().__init__(False)
        self.d = self.a + self.c


class Checked:
    def __init__(self, n: int) -> None:
        self.n = n
        self.names = ["n" + str(n)]
        self.tail = [n, n]
        self.check()

    def check(self) -> None:
        if self.n < 0:
            raise Bad(0)


class Picky(Checked):
    def check(self) -> None:
        if self.n % 3 == 0:
            raise Bad(self.n)


class Lazy(Picky):
    def __init__(self, n: int) -> None:
        self.mine = [str(n)] * 3
        if n % 2 == 0:
            super().__init__(n)


def show(b: Base) -> str:
    return b.label + " / " + str(b.n)


def churn(count: int) -> None:
    made = 0
    bad = 0
    kept: list[Checked] = []
    for i in range(count):
        try:
            p: Checked = Picky(i)
            if i % 5 == 0:
                p = Lazy(i)
            made += 1
            if i % 997 == 0:
                kept.append(p)
        except Bad as e:
            bad += e.code % 7
    t = 0
    for p in kept:
        if isinstance(p, Lazy):
            t += len(p.mine)
        else:
            t += len(p.names) + len(p.tail)
    print(made, bad, len(kept), t)


def main() -> None:
    h = Half(True)
    print(h.n, h.on)
    h.label = "late"
    print(show(h), Half(False).label)
    print(show(Matched("one")), Matched("two").n)
    print(show(Tried(4)), Tried(4).ok, Tried(-3).n, Tried(-3).ok)
    print(show(Within(3)), Within(3).extra)
    print(Holder("a", True).n, len(Holder(1, False).items), Holder[int](2, True).label)
    print(C(True).a, C(False).a, D().d, B().a)
    churn(30000)
    print(Half(True).label)


if __name__ == "__main__":
    main()
