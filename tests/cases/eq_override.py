"""An __eq__ that takes `other: object` overriding a base's that takes it too: the same signature
(other is the base's class, narrowed with isinstance), called as CPython calls it (the reflected
operand of a subclass first); a __ne__ beside it overrides the default one."""
class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, A):
            return NotImplemented
        return self.n == other.n


class B(A):
    def __init__(self, n: int, m: int) -> None:
        super().__init__(n)
        self.m = m

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, B):
            return False
        return self.n == other.n and self.m == other.m

    def __ne__(self, other: object) -> bool:
        return not isinstance(other, B) or self.m != other.m or self.n != other.n


class C(B):
    def __eq__(self, other: object) -> bool:
        return True


def run() -> None:
    a = A(1)
    b = B(1, 2)
    print(a == A(1), a == b, b == a, b == B(1, 2), b == B(1, 3), b != B(1, 3))
    c = C(0, 0)
    print(c == a, a == c, b == c, c != b)
    xs: list[A] = [a, b, c]
    print([x == A(1) for x in xs])


class A2:
    def __eq__(self, other: object) -> bool:
        return True


class B2(A2):
    def __eq__(self, other: object) -> bool:
        return False


run()
print(A2() == B2(), B2() == B2())
