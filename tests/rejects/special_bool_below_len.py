# error: 14:17: a A as a condition is not supported yet: B, a class below A, defines __bool__


class A:
    def __len__(self) -> int:
        return 1


class B(A):
    def __bool__(self) -> bool:
        return False


def f(a: A) -> int:
    return 1 if a else 0


print(f(B()))
