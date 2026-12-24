# error: 18:9: expected A, got B
from typing import TypedDict


class A(TypedDict):
    x: int


class B(A):
    y: int


def f(a: A) -> int:
    return a["x"]


b: B = {"x": 1, "y": 2}
print(f(b))
