# isinstance() of a value dataclass a call gives, always true: the call is made.
from dataclasses import dataclass


@dataclass(frozen=True)
class F:
    x: int


def f() -> F:
    print("f")
    return F(1)


print(isinstance(f(), F))


def test(n: int) -> int:
    if isinstance(f(), F) and n > 0:
        return 1
    while n < 0 and isinstance(f(), F):
        n += 1
    return n


print(test(1), test(-2))
