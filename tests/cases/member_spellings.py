"""Fields and methods spelled as the members a class struct gets: gc_type and
trace_fields of every heap class, init_, repr_ and str_ of __init__, __repr__ and __str__,
eq_ and hash_ of a dataclass's generated ones, and a local self_ beside the self_ a closure
holds the captured self in. Each is a program name of its own."""

from collections.abc import Callable
from dataclasses import dataclass


class W:
    def __init__(self) -> None:
        self.gc_type = 4
        self.trace_fields = 5
        self.init_ = 6
        self.descriptor = 7

    def __repr__(self) -> str:
        return "W()"

    def repr_(self) -> str:
        return "own repr_"

    def str_(self) -> str:
        return "own str_"


class K:
    def __init__(self) -> None:
        self.n = 3

    def make(self) -> Callable[[], int]:
        self_ = 10

        def f() -> int:
            return self.n + self_
        return f


class NoInit:
    def init_(self) -> str:
        return "own init_"


@dataclass(frozen=True)
class P:
    eq_: int
    hash_: int
    lt_: str = "a"

    def format_(self) -> str:
        return "own format_"


def run() -> None:
    w = W()
    print(w.gc_type, w.trace_fields, w.init_, w.descriptor)
    print(repr(w), str(w), w.repr_(), w.str_())
    print(NoInit().init_(), K().make()())
    p = P(1, 2)
    print(p, p == P(1, 2), p.eq_ + p.hash_, p.lt_, p.format_())


if __name__ == "__main__":
    run()
