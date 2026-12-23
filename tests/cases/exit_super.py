"""super().__exit__ given object parameters, None and narrowed ones, and an override that uses
arguments its base does not."""

from types import TracebackType


class A:
    def __enter__(self) -> None:
        pass

    def __exit__(self, a: object, b: object, c: object) -> bool:
        print("A", a is None, isinstance(b, ValueError), c is None)
        return isinstance(b, KeyError)


class B(A):
    def __exit__(self, a: object, b: object, c: object) -> bool:
        print("B", b is None)
        return super().__exit__(a, b, c)


class C:
    def __enter__(self) -> None:
        pass

    def __exit__(
        self,
        a: type[BaseException] | None,
        b: BaseException | None,
        c: TracebackType | None,
    ) -> bool:
        print("C", b)
        return isinstance(b, KeyError)


class F(C):
    def __exit__(
        self,
        a: type[BaseException] | None,
        b: BaseException | None,
        c: TracebackType | None,
    ) -> bool:
        super().__exit__(None, None, None)
        print("F", a is None, c is None)
        return super().__exit__(a, b, c)


class D(A):
    def __exit__(self, a: object, b: object, c: object) -> bool:
        if isinstance(b, ValueError):
            print("D", b)
            super().__exit__(a, b, c)
        r = super().__exit__(a, KeyError(1), c)
        with A():
            r = super().__exit__(None, None, c) or r
        return r


class E(A):
    def __exit__(self, a: object, b: object, c: object) -> bool:
        print("E")
        return True


class Typed:
    def __enter__(self) -> None:
        pass

    def __exit__(
        self,
        a: type[BaseException] | None,
        b: BaseException | None,
        c: TracebackType | None,
    ) -> None:
        print("Typed", b)


def made(text: str) -> TracebackType | None:
    print("made", text)
    return None


class Closing(Typed):
    """The base's __exit__, which uses the exception alone and is not overridden, from close()."""

    def close(self) -> None:
        super().__exit__(None, None, None)
        super().__exit__(ValueError, ValueError(5), made("tb"))


class ClosingObjects(A):
    def close(self) -> bool:
        super().__exit__(None, None, None)
        return super().__exit__(KeyError, KeyError(6), None)


def f(m: A, e: Exception | None) -> None:
    try:
        with m:
            if e is not None:
                raise e
    except Exception as x:
        print("out", x)


def g(m: C) -> None:
    try:
        with m:
            raise ValueError(3)
    except ValueError as x:
        print("out", x)


g(C())
g(F())
ms: list[A] = [A(), B(), D(), E()]
for m in ms:
    f(m, None)
    f(m, ValueError(1))
    f(m, KeyError(2))
Closing().close()
print(ClosingObjects().close())
with Closing():
    pass
