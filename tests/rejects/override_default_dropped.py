# error: 13:5: missing argument x
class A:
    def f(self, x: int = 1) -> int:
        return x


class B(A):
    def f(self, x: int) -> int:
        return x + 100


def main(b: B) -> None:
    b.f()
