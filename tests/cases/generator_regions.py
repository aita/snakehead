"""Generators with a yield inside a region: nested tries, a with block, a yield in an
except, else or finally clause, except BaseException, return, break and continue out of
a try or its clauses, and loops over a generator whose try/finally has a yield, inside
another generator. Each is left normally, by an exception caught around it, by a loop
leaving it early (which closes it), and by an exception raised inside."""
from collections.abc import Iterator
from types import TracebackType


class Stop(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


class Other(Exception):
    pass


class Scope:
    def __init__(self, name: str, swallow: bool) -> None:
        self.name = name
        self.swallow = swallow

    def __enter__(self) -> "Scope":
        print("enter", self.name)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        print("exit", self.name, exc is not None)
        return self.swallow


def check(x: int) -> int:
    if x < 0:
        raise Stop(x)
    return x


def nested(xs: list[int]) -> Iterator[int]:
    try:
        yield 1
        try:
            for x in xs:
                yield check(x)
        finally:
            print("inner finally")
        yield 2
    finally:
        print("outer finally")


def nested_except(xs: list[int]) -> Iterator[int]:
    try:
        for x in xs:
            try:
                yield check(x)
            except Stop as e:
                print("inner caught", e.code)
                if e.code < -5:
                    raise Other()
    except Other:
        print("outer caught")
    finally:
        print("finally")
    yield 99


def scoped(xs: list[int], swallow: bool) -> Iterator[int]:
    with Scope("a", swallow) as sc:
        print("in", sc.name)
        for x in xs:
            yield check(x)
        with Scope("b", False):
            yield 100
    print("after with")


def in_clauses(x: int) -> Iterator[str]:
    try:
        check(x)
    except Stop as e:
        yield "except " + str(e.code)
        yield "except again"
    else:
        yield "else"
    finally:
        yield "finally"
        print("finally done")
    yield "end"


def raising_finally(x: int) -> Iterator[int]:
    try:
        yield check(x)
    finally:
        yield 50
        print("finally after yield")


def broad() -> Iterator[int]:
    try:
        yield 1
        yield 2
    except BaseException as e:
        print("broad caught")
        raise
    print("broad end")


def jumps(xs: list[int]) -> Iterator[int]:
    for x in xs:
        try:
            if x == 0:
                continue
            yield x
            if x == 3:
                break
            if x == 9:
                return
        finally:
            print("leaving", x)
    yield -1


def clause_jumps(xs: list[int]) -> Iterator[int]:
    for x in xs:
        try:
            yield check(x)
        except Stop as e:
            yield e.code
            if e.code == -1:
                continue
            if e.code == -2:
                break
            return
        else:
            if x == 7:
                return
        print("next", x)
    yield 1000


def with_jumps(xs: list[int]) -> Iterator[int]:
    for x in xs:
        with Scope(str(x), False):
            yield x
            if x == 2:
                break
    yield -1


def inner(name: str) -> Iterator[int]:
    try:
        yield 1
        yield 2
        yield 3
    finally:
        print("close", name)


def outer() -> Iterator[int]:
    for a in inner("first"):
        yield a * 10
        if a == 2:
            break
    try:
        for b in inner("second"):
            yield b * 100
    finally:
        print("outer finally")


def drain() -> Iterator[int]:
    total = 0
    for v in inner("drain"):
        total += v
        if v == 2:
            break
    yield total
    for v in inner("drain again"):
        if v == 2:
            return
    yield -1


def deep() -> Iterator[int]:
    for c in outer():
        yield c + 1


def main() -> None:
    for n in nested([5, 6]):
        print("nested", n)
    for n in nested([5, 6]):
        print("nested", n)
        if n == 5:
            break
    try:
        for n in nested([7, -1, 8]):
            print("nested", n)
    except Stop as e:
        print("stopped", e.code)

    for n in nested_except([1, -2, 3]):
        print("nested_except", n)
    for n in nested_except([1, -9, 3]):
        print("nested_except", n)
    for n in nested_except([1, 2]):
        print("nested_except", n)
        break

    for n in scoped([1, 2], False):
        print("scoped", n)
    for n in scoped([1, -3, 2], True):
        print("scoped", n)
    try:
        for n in scoped([1, -4], False):
            print("scoped", n)
    except Stop as e:
        print("scoped stopped", e.code)
    for n in scoped([1, 2], False):
        print("scoped", n)
        if n == 100:
            break
    for n in scoped([1, 2], False):
        print("scoped", n)
        break

    for s in in_clauses(4):
        print("in_clauses", s)
    for s in in_clauses(-4):
        print("in_clauses", s)
    for s in in_clauses(-4):
        print("in_clauses", s)
        if s == "end":
            break
    for s in in_clauses(4):
        print("in_clauses", s)
        if s == "finally":
            break

    try:
        for r in raising_finally(-6):
            print("raising_finally", r)
    except Stop as e:
        print("raising_finally stopped", e.code)

    for b in broad():
        print("broad", b)
    for b in broad():
        print("broad", b)
        break

    for j in jumps([1, 0, 2, 3, 4]):
        print("jumps", j)
    for j in jumps([9, 4]):
        print("jumps", j)
    for j in jumps([1, 2]):
        print("jumps", j)
        if j == 2:
            break

    for c in clause_jumps([1, -1, 2, -2, 3]):
        print("clause_jumps", c)
    for c in clause_jumps([-3, 4]):
        print("clause_jumps", c)
    for c in clause_jumps([7, 8]):
        print("clause_jumps", c)

    for w in with_jumps([1, 2, 3]):
        print("with_jumps", w)

    for o in outer():
        print("outer", o)
    for o in outer():
        print("outer", o)
        if o == 100:
            break
    for t in drain():
        print("drain", t)
    for d in deep():
        print("deep", d)
        if d == 201:
            break


if __name__ == "__main__":
    main()
