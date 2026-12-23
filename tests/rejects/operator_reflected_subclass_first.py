# error: 16:11: B, a class below A, defines __radd__, which CPython calls before A's __add__ where the right operand is an object of it: not supported yet
class A:
    def __add__(self, other: "A") -> str:
        return "A.__add__"

    def __radd__(self, other: "A") -> str:
        return "A.__radd__"


class B(A):
    def __radd__(self, other: A) -> str:
        return "B.__radd__"


def f(x: A, y: A) -> None:
    print(x + y)


f(A(), B())
