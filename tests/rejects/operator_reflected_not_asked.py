# error: 12:7: CPython calls A.__add__ first, which does not take this B nor return NotImplemented: return NotImplemented there for other types
class A:
    def __add__(self, other: int) -> int:
        return other


class B:
    def __radd__(self, other: A) -> str:
        return "B.__radd__"


print(A() + B())
