from dataclasses import dataclass


@dataclass
class A:
    n: int


def same(a: A, b: A) -> bool:
    return a == b
