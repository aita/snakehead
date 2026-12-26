# error: 9:5: Definition of field "x" of B incompatible with a base's: str and int
from typing import TypedDict


class A(TypedDict):
    x: str

class B(A):
    x: int
