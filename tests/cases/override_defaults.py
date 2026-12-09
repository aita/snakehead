# An override's default argument values are the receiver's class's, as in CPython: a call that
# leaves an argument out takes the default of the method it dispatches to, through a base
# reference too.
class A:
    def f(self, x: int = 1, y: str = "a") -> str:
        return "A" + str(x) + y

    def g(self, x: float = 1.5) -> float:
        return x

    def h(self, *, k: int = 0) -> int:
        return k

    def show(self, x: int = 7) -> None:
        print("show", x)


class B(A):
    def f(self, x: int = 5, y: str = "a") -> str:
        return "B" + str(x) + y

    def g(self, x: float = 2.5) -> float:
        return x * 10

    def h(self, *, k: int = 3) -> int:
        return k + 100

    def show(self, x: int = 8) -> None:
        print("show B", x)


class C(B):
    def f(self, x: int = 9, y: str = "c") -> str:
        return "C" + str(x) + y


def through(a: A) -> None:
    print(a.f(), a.f(2), a.f(y="z"), a.g(), a.h(), a.h(k=1))
    a.show()


def main() -> None:
    through(A())
    through(B())
    through(C())
    b = B()
    print(b.f(), b.g(), b.h())
    c: B = C()
    print(c.f(), c.f(x=4))
    items: list[A] = [A(), B(), C()]
    for it in items:
        print(it.f(), it.g())


main()
