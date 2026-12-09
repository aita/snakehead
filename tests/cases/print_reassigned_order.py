"""print() evaluates its arguments in order before converting any to text: a variable read
before a later argument assigns it shows its old value, as CPython does (the review's
case was a walrus, which the subset does not take: a call assigning a module variable does the
same)."""


class P:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        return "P" + str(self.n)


p = P(1)
n = 1


def bump() -> P:
    global p, n
    p = P(p.n + 1)
    n = n + 1
    return p


def main() -> None:
    print(p, bump())
    print(p, bump(), sep="-")
    print(n, bump(), n)
    print(n, p, end=str(bump()) + "\n")


if __name__ == "__main__":
    main()
