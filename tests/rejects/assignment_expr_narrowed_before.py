# error: 11:15: this value may be None: test `is not None` first
class N:
    k = 1

    def g(self, o: "N | None") -> int:
        return 1


def main(x: N | None, y: N) -> None:
    if x is not None:
        print(x.g(x := None), x)
        print(y.g(x), x.k)
