# error: 19:20: A | str has no attribute n: a field is read of a union where each member's class has it, and str has none
from dataclasses import dataclass


@dataclass
class A:
    n: int


@dataclass
class X:
    e: A | str


def f(x: X) -> int:
    match x.e:
        case A():
            x = X("s")
            return x.e.n
        case _:
            return 0


print(f(X(A(1))))
