"""Traceback entries: each function below is called under a host entry, which prints the
entries of the exception that leaves it (tracebacks_run.cpp; run.py under CPython, through
the traceback module): each entry's function and line, outermost first (review).
"""
from collections.abc import Iterator
from types import TracebackType
from typing import Literal


def g() -> Iterator[int]:
    try:
        yield 1
        raise KeyError("k")
    finally:
        pass


def closing_loop() -> None:
    """A loop that closes its generator when it lets go: next() raising ends it."""
    for x in g():
        print(x)


class ExitRaises:
    def __enter__(self) -> None:
        pass

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> bool:
        raise ValueError("exit")


class EnterRaises:
    def __enter__(self) -> None:
        raise LookupError("enter")

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> Literal[False]:
        return False


def exit_raises() -> None:
    with ExitRaises():
        print("in")


def enter_raises() -> None:
    with EnterRaises():
        print("in")


def nested_with() -> None:
    try:
        exit_raises()
    finally:
        print("finally")


def boom(n: int) -> int:
    if n == 0:
        raise ValueError("zero")
    return 10 // n


def continuation_line() -> int:
    """A call on a continuation line of its statement: the entry gives the call's line."""
    y = (1 +
         boom(0))
    return y


def down(n: int) -> int:
    return down(n + 1) + 1


def recursion() -> int:
    """RecursionError: raised at the entry of the call that would be the 1001st activation,
    so its innermost entry is the caller's, at the line of the call (C1 part 4). The
    drivers print the two outermost and the two innermost entries: the depth differs, since
    CPython counts the driver's frames too (SPEC.md 8.1 item 3)."""
    return down(0)
