"""raise X from Y and the chain (C2, SPEC.md 4.2): __cause__ and __suppress_context__ from
`from` (an exception, a class, None), __context__ from the exception being handled, in a handler, a
finally and an __exit__, and across a call."""
from types import TracebackType


def describe(e: BaseException) -> None:
    print(type(e).__name__, repr(e.__cause__), repr(e.__context__), e.__suppress_context__)


def fail_inside() -> None:
    raise RuntimeError("from a call")


class Exit:
    def __enter__(self) -> "Exit":
        return self

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: TracebackType | None) -> None:
        raise LookupError("from __exit__")


def main() -> None:
    try:
        try:
            raise KeyError("k")
        except KeyError as k:
            raise ValueError("v") from k
    except ValueError as v:
        describe(v)
        print(v.__cause__ is v.__context__)
    try:
        try:
            raise KeyError("k")
        except KeyError:
            raise ValueError("v") from None
    except ValueError as v:
        describe(v)
    try:
        raise ValueError("v") from KeyError
    except ValueError as v:
        describe(v)
    try:
        cause = OSError("disk")
        raise ValueError("v") from cause
    except ValueError as v:
        describe(v)
    try:
        try:
            raise KeyError("k")
        except KeyError:
            raise ValueError("ctx")
    except ValueError as v:
        describe(v)
    try:
        try:
            raise KeyError("k")
        except KeyError:
            fail_inside()
    except RuntimeError as r:
        describe(r)
    try:
        try:
            raise KeyError("in try")
        finally:
            raise ValueError("in finally")
    except ValueError as v:
        describe(v)
    try:
        with Exit():
            raise KeyError("in with")
    except LookupError as e:
        describe(e)
    try:
        try:
            raise KeyError("k")
        except KeyError as k:
            raise k from k
    except KeyError as again:
        print(again.__cause__ is again, again.__context__)
    plain = ValueError("never raised")
    describe(plain)


main()
