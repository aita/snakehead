# error: 17:7: A.__add__ may return NotImplemented, and CPython would then call B.__radd__: not supported yet
class A:
    def __add__(self, other: "B") -> str:
        if other.n > 0:
            return "A.__add__"
        return NotImplemented


class B:
    def __init__(self, n: int) -> None:
        self.n = n

    def __radd__(self, other: A) -> str:
        return "B.__radd__"


print(A() + B(0))
