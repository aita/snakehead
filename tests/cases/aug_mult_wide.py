# `*=` by an int past 32 bits on an element, a field, a nonlocal and a module variable: the product is of the whole int.
class C:
    def __init__(self) -> None:
        self.v = 3
        self.d = {1: 3}

    def wide(self) -> int:
        self.v = 5
        return 2**33


G = 3


def g() -> None:
    global G
    G *= 2**40


def main() -> None:
    c = C()
    c.v *= 2**40
    xs = [3, -1]
    xs[0] *= 2**40
    xs[1] *= -(2**32)
    d = {1: 3}
    d[1] *= 2**40
    c.d[1] *= 2**33 + 1
    n = 3
    n *= 2**40
    k = 0

    def inner() -> None:
        nonlocal k
        k += 3
        k *= 2**40

    inner()
    g()
    print(c.v, xs, d, c.d, n, k, G)
    big = 2**40
    for i in range(big, big + 2):
        xs[0] *= i
        c.v *= i
        d[1] *= i
    c.v *= c.wide()
    print(c.v, xs, d)


main()
