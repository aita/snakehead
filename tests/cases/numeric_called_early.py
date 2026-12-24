"""Methods with a T: Numeric, or a T: (int, float), that call one written after them, in their class or another."""
from snakehead.types import Numeric


class K:
    def go[T: Numeric](self, x: T) -> T:
        return self.go2(x) + 1

    def go2[T: Numeric](self, x: T) -> T:
        return x * 2

    def lo[T: (int, float)](self, x: T) -> T:
        return self.lo2(x) + 1

    def lo2[T: (int, float)](self, x: T) -> T:
        return x * 2


    def plain(self) -> float:
        return self.after(2.0) + self.go(1) + later.go3(4)

    def after[T: Numeric](self, x: T) -> T:
        return x - 1


class Later:
    def go3[T: Numeric](self, x: T) -> T:
        return self.go4(x) * 2

    def go4[T: Numeric](self, x: T) -> T:
        return x + 1


later = Later()


class V[T: Numeric]:
    def __init__(self, x: T) -> None:
        self.x = x

    def a(self) -> T:
        return self.b() + 1

    def b(self) -> T:
        return self.x * 2


def f[T: Numeric](x: T) -> T:
    return g(x) + 1


def g[T: Numeric](x: T) -> T:
    return x * 3


k = K()
print(k.plain(), k.go(1), k.go(1.5), k.lo(2), k.lo(2.5), V(3).a(), V(1.5).a(), f(1), f(0.5))
