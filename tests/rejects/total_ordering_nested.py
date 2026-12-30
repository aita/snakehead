# error: 6:6: the class A, defined in a function, has a decorator, which would run once and not in each call of the function: not supported yet (define it in the module)
import functools


def f() -> None:
    @functools.total_ordering
    class A:
        def __lt__(self, other: "A") -> bool:
            return False


f()
