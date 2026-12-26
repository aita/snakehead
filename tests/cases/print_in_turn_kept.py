# print() of several lists made for it: each is kept while the texts of those before it are made
class R:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        junk = [[i] for i in range(300)]
        return "R" + str(self.n + len(junk))


def mk(n: int) -> list[R]:
    return [R(n + i) for i in range(3)]


def main() -> None:
    for i in range(3):
        print(mk(i), mk(i + 10), mk(i + 20))
        a = mk(i)
        b = mk(i + 5)
        print(a, b)


main()
