"""Control flow through guards: break, continue and return inside try and with,
else clauses, re-raising, nested handlers and raising calls inside expressions."""
from types import TracebackType


class Oops(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


class Worse(Oops):
    pass


class Scope:
    def __init__(self, name: str) -> None:
        self.name = name
        self.depth = 0

    def __enter__(self) -> "Scope":
        print("enter", self.name)
        self.depth += 1
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit", self.name, exc is not None)


def check(n: int) -> int:
    if n % 3 == 0:
        raise Oops(n)
    if n % 5 == 0:
        raise Worse(n)
    return n * 2


def total(limit: int) -> int:
    s = 0
    for i in range(limit):
        try:
            s += check(i)
        except Worse as e:
            print("worse", e.code)
            if e.code > 10:
                break
            continue
        except Oops as e:
            print("oops", e.code)
        else:
            print("fine", i)
        finally:
            s += 1
    return s


def first_big(xs: list[int], bound: int) -> int:
    with Scope("search") as sc:
        for x in xs:
            if x > bound:
                return x * sc.depth
    return -1


def relay(n: int) -> int:
    try:
        return check(n) + check(n + 1)
    except Oops as e:
        print("relay caught", e.code)
        raise


def outer(n: int) -> int:
    try:
        return relay(n)
    except Worse:
        return -2
    except Oops:
        return -1


def count_down(n: int) -> int:
    steps = 0
    while n > 0:
        try:
            n = n - check(n) // 2 - 1
        except Oops:
            n -= 1
        steps += 1
    return steps


def main() -> None:
    print("total", total(20))
    print("first_big", first_big([1, 5, 9, 12], 8))
    print("first_big", first_big([1, 2], 8))
    for n in [1, 2, 4, 6, 9]:
        print("outer", n, outer(n))
    print("count_down", count_down(17))
    try:
        with Scope("fails"):
            check(3)
            print("not reached")
    except Oops as e:
        print("after with", e.code)
    print("done")


if __name__ == "__main__":
    main()
