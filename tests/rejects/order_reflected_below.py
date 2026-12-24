# error: 12:7: B, a class below A, defines __gt__, which CPython calls before A's __lt__ where the right operand is an object of it: not supported yet (define __gt__ in A too)
class A:
    def __lt__(self, other: "A") -> bool:
        return False


class B(A):
    def __gt__(self, other: A) -> bool:
        return True


print(A() < A())
