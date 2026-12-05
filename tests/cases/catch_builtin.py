"""Errors of operations are catchable exceptions of CPython's classes (SPEC.md 4.1, 4.2; C1):
`except KeyError`, a tuple of classes, a bare except, `except Exception` around code whose
operations raise, the built-in classes raised with arguments, and a fault's exception through a
finally and a with."""
from types import TracebackType


class Codes(ValueError):
    pass


class Manager:
    def __init__(self, name: str, swallow: bool) -> None:
        self.name = name
        self.swallow = swallow

    def __enter__(self) -> "Manager":
        print("enter", self.name)
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        print("exit", self.name, exc is not None)
        return self.swallow


def lookup(d: dict[str, int], k: str) -> int:
    try:
        return d[k]
    except KeyError:
        return -1


def element(xs: list[int], i: int) -> int:
    return xs[i]


def nested(xs: list[int], i: int) -> int:
    # the IndexError comes from a callee, through no guard of its own
    try:
        return element(xs, i) * 2
    except IndexError:
        return -2


def divide(a: int, b: int) -> int:
    try:
        return a // b
    except ArithmeticError:
        print("arithmetic")
        return 0


def either(d: dict[str, int], xs: list[int], k: str, i: int) -> int:
    try:
        return d[k] + xs[i]
    except (KeyError, IndexError) as e:
        print("lookup failed", type(e).__name__)
        return 0


def anything(xs: list[int]) -> str:
    try:
        xs[10] = 1
    except:
        return "bare"
    return "none"


def broad(s: str) -> int:
    try:
        return int(s)
    except Exception:
        return -3


def check(n: int) -> int:
    if n < 0:
        raise ValueError("negative", n)
    if n == 0:
        raise Codes()
    return n


def checked(n: int) -> str:
    try:
        return str(check(n))
    except Codes:
        return "codes"
    except ValueError:
        return "value"


def cleanup(xs: list[int]) -> int:
    try:
        try:
            return xs[5]
        finally:
            print("finally ran")
    except IndexError:
        return -4


def managed(xs: list[int], swallow: bool) -> int:
    try:
        with Manager("m", swallow):
            print("inside")
            return xs[7]
    except IndexError:
        return -5
    return -6


def outer_catches(d: dict[str, int]) -> int:
    try:
        try:
            return d["missing"]
        except IndexError:
            return -7
    except LookupError:
        return -8


def asserts(n: int) -> str:
    try:
        assert n > 0, "must be positive"
        return "ok"
    except AssertionError:
        return "assert"


def main() -> None:
    d = {"a": 1}
    xs = [1, 2, 3]
    print(lookup(d, "a"), lookup(d, "b"))
    print(nested(xs, 1), nested(xs, 9))
    print(divide(7, 2), divide(7, 0))
    print(either(d, xs, "a", 0), either(d, xs, "b", 0), either(d, xs, "a", 5))
    print(anything(xs))
    print(broad("12"), broad("x"))
    print(checked(3), checked(0), checked(-1))
    print(cleanup(xs))
    print(managed(xs, False))
    print(managed(xs, True))
    print(outer_catches(d))
    print(asserts(1), asserts(-1))
    try:
        raise KeyError("k")
    except KeyError:
        print("raised KeyError caught")
    try:
        raise RuntimeError
    except RuntimeError:
        print("raised RuntimeError caught")


if __name__ == "__main__":
    main()
