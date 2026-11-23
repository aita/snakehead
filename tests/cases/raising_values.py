"""Function values that raise user exceptions: what a call of a Callable may raise flows
through its type from the closures, functions and bound methods made of that type; the
exception is caught around the call, passed through functions taking the value, and leaves
main uncaught at the end (Stop)."""
from collections.abc import Callable


class Stop(Exception):
    def __init__(self, why: str) -> None:
        super().__init__()
        self.why = why


class Retry(Exception):
    pass


def check_positive(x: int) -> int:
    if x <= 0:
        raise Stop("not positive: " + str(x))
    return x * 2


def apply(f: Callable[[int], int], x: int) -> int:
    return f(x) + 1


def apply_all(fs: list[Callable[[int], int]], x: int) -> list[int]:
    out: list[int] = []
    for f in fs:
        try:
            out.append(f(x))
        except Stop as e:
            print("stopped:", e.why)
            out.append(-1)
    return out


def run(action: Callable[[], None]) -> str:
    try:
        action()
        return "ok"
    except Retry:
        return "retry"


def first_of[T](xs: list[T], test: Callable[[T], bool]) -> T:
    for x in xs:
        if test(x):
            return x
    raise Stop("none matched")


class Gate:
    def __init__(self, limit: int) -> None:
        self.limit = limit

    def pass_(self, x: int) -> int:
        if x > self.limit:
            raise Stop("over the limit")
        return x


def main() -> None:
    print(apply(check_positive, 3))
    try:
        print(apply(check_positive, -1))
    except Stop as e:
        print("caught", e.why)
    limit = 10

    def capped(x: int) -> int:
        if x > limit:
            raise Stop("too big")
        return x
    print(apply_all([check_positive, capped, lambda x: x - 1], 20))
    print(apply_all([check_positive, capped], -5))
    attempts = 0

    def flaky() -> None:
        nonlocal attempts
        attempts += 1
        if attempts < 2:
            raise Retry()
    print(run(flaky), run(flaky), attempts)
    g = Gate(5)
    check = g.pass_
    print(check(4), apply(g.pass_, 5))
    try:
        check(6)
    except Stop as e:
        print("gate:", e.why)
    print(first_of([1, 5, 9], lambda x: x > 4))
    print(first_of(["a", "b"], lambda s: s == "z"))


if __name__ == "__main__":
    main()
