# error: 8:18: len() of a Seq is not supported yet
# A user __len__ is not called by len() yet, so a base's __init__ cannot reach a subclass's
# override through len(self); when it is supported, this belongs in init_dispatch_more.
class Seq:
    def __init__(self) -> None:
        self.items = [1, 2]
        self.n = 0
        self.n = len(self)

    def __len__(self) -> int:
        return len(self.items)


class Longer(Seq):
    def __len__(self) -> int:
        return 10


def main() -> None:
    print(Seq().n, Longer().n)


if __name__ == "__main__":
    main()
