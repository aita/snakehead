# error: 9:12: the type of Pair.total is not known yet here (Pair.__init__ has parameters without hints and no call before this use fills them): annotate the parameters of Pair.__init__
# a field computed from the parameters rather than assigned one of them.
class Pair:
    def __init__(self, a, b):
        self.total = a + b


def show(p: Pair) -> int:
    return p.total


def main() -> None:
    pairs: list[Pair] = []
    print([show(p) for p in pairs])


if __name__ == "__main__":
    main()
