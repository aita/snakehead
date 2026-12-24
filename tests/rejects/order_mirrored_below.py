# error: 17:12: B, a class below A, defines __lt__, which CPython calls before C's __gt__: not supported yet (define __lt__ in A too)
class A:
    pass


class B(A):
    def __lt__(self, other: "C") -> bool:
        return True


class C:
    def __gt__(self, other: A) -> bool:
        return False


def f(a: A, c: C) -> bool:
    return a < c


print(f(B(), C()))
