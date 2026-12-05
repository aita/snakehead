"""for x in (a, b, c): a loop over a tuple display whose items share one type, or join to one (a subclass
and its base, a class and None, an int and None): as CPython runs it."""


class R:
    def __init__(self, n: int) -> None:
        self.n = n


class S(R):
    pass


def total(a: int, b: int, c: int) -> int:
    t = 0
    for x in (a, b, c):
        t += x
    return t


def main() -> None:
    print(total(1, 2, 3))
    for s in ("a", "b"):
        print(s)
    r = R(1)
    for o in (r, S(2), None):
        print(o is None)
    for i in (1, None, 3):
        print(i)
    for x in (r, S(5)):
        print(x.n)
    for f in (1.5, 2.5):
        print(f)
    n = 0
    for _ in (n, n + 1):
        n += 1
    print(n)


if __name__ == "__main__":
    main()
