# error: 15:8: a A | None as a condition is not supported yet: B, a class below A, defines __bool__


class A:
    def __init__(self) -> None:
        self.x = 1


class B(A):
    def __bool__(self) -> bool:
        return False


def f(a: A | None) -> int:
    if a:
        return 1
    return 0


print(f(B()), f(None))
