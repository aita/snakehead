# error: 12:1: Definition of field "x" of C incompatible with a base's: str and int
from typing import TypedDict


class A(TypedDict):
    x: str

class B(TypedDict):
    x: int


class C(A, B):
    y: int
