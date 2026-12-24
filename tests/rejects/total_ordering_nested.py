# error: 6:6: functools.total_ordering is supported only as a decorator of a class at the module's top
import functools


def f() -> None:
    @functools.total_ordering
    class A:
        def __lt__(self, other: "A") -> bool:
            return False


f()
