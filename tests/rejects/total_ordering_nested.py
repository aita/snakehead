# error: 6:6: functools.total_ordering of f.<locals>.A, which has no __eq__, is not supported yet: the orders it adds compare with ==, so write one
import functools


def f() -> None:
    @functools.total_ordering
    class A:
        def __lt__(self, other: "A") -> bool:
            return False


f()
