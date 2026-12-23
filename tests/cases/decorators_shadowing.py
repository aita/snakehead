"""Names of a decorator bound again inside its wrapper, and arguments its tests narrow."""

from collections.abc import Callable


def times(n: int) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def inner(x: int) -> int:
            def helper(n: int) -> int:
                return n + 1

            return f(x) + helper(10)

        return inner

    return deco


def lam(n: int) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def inner(x: int) -> int:
            g: Callable[[int], int] = lambda n: n * 2
            return f(x) + g(10) + n

        return inner

    return deco


def comp(n: int) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def inner(x: int) -> int:
            return f(x) + n + sum([n for n in range(4)])

        return inner

    return deco


def caught(n: int) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def inner(x: int) -> int:
            def risky(s: str) -> str:
                try:
                    return str(int(s))
                except ValueError as n:
                    return str(n)

            print(risky("q"), n)
            return f(x) + n

        return inner

    return deco


def shadow(f: Callable[[int], int]) -> Callable[[int], int]:
    def inner(x: int) -> int:
        def helper(f: int) -> int:
            return f + 1

        return f(x) + helper(3)

    return inner


def opt(pre: str | None) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def inner(x: int) -> int:
            if pre is not None:
                print(pre.upper())
            return f(x)

        return inner

    return deco


def limit(
    n: int = 0, scale: float = 1.5
) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def inner(x: int) -> int:
            if n == 0:
                return -f(x)
            return f(x) // n + int(scale)

        return inner

    return deco


def quiet[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        r = f(*args, **kwargs)
        out: R = r
        last = out
        print("done", last)
        return last

    return wrapper


def shown[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        r = f(*args, **kwargs)

        def show() -> None:
            print("result", r)

        show()
        match f.__name__:
            case "bye":
                t = f(*args, **kwargs)
                print(t)
            case _:
                pass
        return r

    return wrapper


@times(5)
def a(x: int) -> int:
    return x + 1


@lam(7)
def b(x: int) -> int:
    return x + 1


@comp(100)
def c(x: int) -> int:
    return x + 1


@shadow
def d(x: int) -> int:
    return x + 1


@caught(3)
def caught_one(x: int) -> int:
    return x + 1


@opt("a")
@opt(None)
def e(x: int) -> int:
    return x + 1


@limit(0)
def g(x: int) -> int:
    return x + 1


@limit(2, scale=2.5)
def h(x: int) -> int:
    return x + 1


@quiet
def say(s: str) -> None:
    print(s)


@quiet
def two(s: str) -> str:
    return s * 2


print(a(1), b(1), c(1), d(1), e(1), g(1), h(7), two("x"))
print(caught_one(1))
say("hi")


@shown
def bye(s: str) -> None:
    print(s)


bye("bye")
