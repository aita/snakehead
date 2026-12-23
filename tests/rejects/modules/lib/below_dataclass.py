from dataclasses import astuple, dataclass


@dataclass
class A:
    n: int


def d(a: A) -> None:
    print(astuple(a))
