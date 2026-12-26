# A big int an operation gives back at once (a * a * k.f(a), kept across the call of k.f): the memory
# goes to objects of other classes, or to objects of another size, before the next collection.
import gc


class A:
    def __init__(self, v: int) -> None:
        self.v = v

    def m(self) -> int:
        return self.v


class B(A):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.b = v
        self.b2 = v

    def m(self) -> int:
        return self.b + 1


class C(B):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.c = v
        self.c2 = v

    def m(self) -> int:
        return self.c + 2


class D(C):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.d = v
        self.d2 = v

    def m(self) -> int:
        return self.d + 3


class Keep:
    def __init__(self, many: bool) -> None:
        self.keep: list[A] = []
        self.many = many
        self.t: list[A] = []
        self.n = 0

    def f(self, v: int) -> int:
        for i in range(70):
            self.keep.append(A(i))
            self.keep.append(B(i))
            if not self.many:
                self.keep.append(C(i))
                self.keep.append(D(i))
        if self.many:
            self.t = [A(i) for i in range(30000)]
        else:
            gc.collect()
        self.n = (self.n + 7) % len(self.keep)
        return v + self.keep[self.n].m() * 0


def products(a: int, k: Keep, rounds: int) -> int:
    t = 0
    for _ in range(rounds):
        q = a * a * k.f(a) * k.f(a)
        t += k.f(q)
    return t


class Five:
    def __init__(self, v: int) -> None:
        self.a = v
        self.b = v
        self.c = v
        self.d = v
        self.e = v


class One:
    def __init__(self, v: int) -> None:
        self.a = v


class Pages:
    def __init__(self) -> None:
        self.pad: list[int] = []
        self.five: list[Five] = []
        self.one: list[One] = []

    def f(self, v: int) -> int:
        return v + 1

    # the pages of the ints are freed, and laid out for objects of another size
    def heavy(self, q: int) -> int:
        self.pad = []
        gc.collect()
        gc.collect()
        self.five = [Five(i) for i in range(20000)]
        gc.collect()
        self.five = []
        gc.collect()
        self.one = [One(i) for i in range(20000)]
        gc.collect()
        self.one = []
        return q


def paged(a: int, k: Pages) -> int:
    t = 0
    for _ in range(3):
        k.pad = [a * a * a + j for j in range(300)]
        q = a * a * k.f(a) * k.f(a)
        t += k.heavy(q)
    return t


def main() -> None:
    for e in range(20, 81, 10):
        print(e, products(2**e, Keep(False), 6) % 1000003, products(2**e, Keep(True), 2) % 1000003)
    k = Pages()
    for e in (100, 300, 500, 600, 1300, 1500):
        print(e, paged(2**e, k) % 1000003)


if __name__ == "__main__":
    main()
