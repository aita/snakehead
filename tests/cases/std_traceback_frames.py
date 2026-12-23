"""Traceback entries the frames add: a method, a compound statement's header (if, while, for, with's
__enter__), a finally passed, a handler that raises (and the context's), a lambda, a loop's
statement, a bare raise and `raise e` of one exception, and the module's top."""
import traceback
from collections.abc import Callable
from types import TracebackType


def lines(tb: TracebackType | None) -> list[int]:
    out: list[int] = []
    while tb is not None:
        out.append(tb.tb_lineno)
        tb = tb.tb_next
    return out


def names(e: BaseException) -> list[str]:
    return [f.name for f in traceback.extract_tb(e.__traceback__)]


class Box:
    def __init__(self, n: int) -> None:
        self.n = n

    def get(self, i: int) -> int:
        xs = [1, 2]
        return xs[i] + self.n

    def twice(self, i: int) -> int:
        return self.get(i) * 2


def fails(k: int) -> bool:
    if k > 2:
        raise ValueError("big")
    return k > 0


def cleanup(k: int) -> int:
    try:
        return 10 // k
    finally:
        print("cleanup", k)


def handler_raises() -> None:
    try:
        raise KeyError("a")
    except KeyError:
        raise ValueError("in handler")


def main() -> None:
    b = Box(1)
    try:
        b.twice(5)
    except IndexError as e:
        print(lines(e.__traceback__), names(e))
    try:
        if fails(3):
            print("no")
    except ValueError as e:
        print(lines(e.__traceback__), names(e))
    try:
        while fails(5):
            pass
    except ValueError as e:
        print(lines(e.__traceback__), names(e))
    try:
        for i in range(10 // 0):
            print(i)
    except ZeroDivisionError as e:
        print(lines(e.__traceback__), names(e))
    try:
        cleanup(0)
    except ZeroDivisionError as e:
        print(lines(e.__traceback__), names(e))
    try:
        handler_raises()
    except ValueError as e:
        print(lines(e.__traceback__), names(e))
        ctx = e.__context__
        if ctx is not None:
            print(lines(ctx.__traceback__), names(ctx))
    f: Callable[[int], int] = lambda x: 10 // x
    try:
        f(0)
    except ZeroDivisionError as e:
        print(lines(e.__traceback__), names(e))
    try:
        xs = [1]
        for k in [0, 1, 2]:
            xs.append(xs[k + 5])
    except IndexError as e:
        print(lines(e.__traceback__), names(e))
    e2 = ValueError("fresh")
    print(e2.__traceback__ is None)
    try:
        try:
            raise e2
        except ValueError:
            raise
    except ValueError as e:
        print(lines(e.__traceback__))
    try:
        raise e2
    except ValueError as e:
        print(lines(e.__traceback__))


main()
try:
    main_x = [1][3]
except IndexError as e:
    print(lines(e.__traceback__), names(e))
