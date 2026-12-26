# error: 7:5: field x redefines a base class's field of type int with type str: not supported
class A:
    x: int


class B(A):
    x: str


print(B())
