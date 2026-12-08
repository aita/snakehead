"""Constrained generic methods (the method form of D4): a method of a
non-generic class whose own type parameters are all constrained is checked once per
combination of them, as a constrained generic function is; each combination is an explicit
specialisation of the member template, and calls name their type arguments."""


class Calc:
    def twice[T: (int, float)](self, x: T) -> T:
        return x * 2

    def scale[T: (int, float), U: (int, float)](self, x: T, k: U) -> float:
        return x * k * 1.0

    def label[S: (str, int)](self, x: S) -> str:
        return str(x) + "!"

    def total[T: (int, float)](self, xs: list[T]) -> T:
        t = xs[0] - xs[0]
        for x in xs:
            t = t + x
        return t

    def last_of[T: (int, float)](self, xs: list[T]) -> T:
        return self.total(xs) * 1


class Counter:
    def __init__(self, n: int) -> None:
        self.n = n

    def add[T: (int, float)](self, x: T) -> T:
        self.n = self.n + 1
        return x * 2


def main() -> None:
    c = Calc()
    print(c.twice(21), c.twice(1.25))
    print(c.scale(2, 3), c.scale(2.5, 2), c.scale(1, 0.5))
    print(c.label("hi"), c.label(3))
    print(c.total([1, 2, 3]), c.total([0.5, 0.25]))
    print(c.last_of([1.5, 2.5]))
    k = Counter(0)
    print(k.add(3), k.add(2.5), k.n)


if __name__ == "__main__":
    main()
