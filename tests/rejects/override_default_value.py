# error: 8:5: f overrides A.f with different default argument values
class A:
    def f(self, x: int = 1) -> int:
        return x


class B(A):
    def f(self, x: int = 5) -> int:
        return x + 100
