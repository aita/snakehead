# error: 22:7: B.__gt__, which CPython calls first where the right operand's class derives from the left's, may return NotImplemented for an object of A, and CPython would then call A.__lt__: not supported yet
class A:
    def __init__(self, n: int) -> None:
        self.n = n
    def __lt__(self, o: object) -> bool:
        if not isinstance(o, A):
            return NotImplemented
        return self.n < o.n
    def __gt__(self, o: object) -> bool:
        if not isinstance(o, A):
            return NotImplemented
        return self.n > o.n


class B(A):
    def __gt__(self, o: object) -> bool:
        if not isinstance(o, B):
            return NotImplemented
        return self.n > o.n


print(A(3) < A(1))
