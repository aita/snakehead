# A fault in a generic method (a member template, kept in its class) is reported at its line under
# MSVC's dev build too, not at its call (item 2).


class Box:
    def __init__(self, a: int) -> None:
        self.a = a

    def pick[U](self, x: U, limit: int) -> U:
        if self.a > limit:
            raise ValueError("too big")
        return x


def main() -> None:
    b = Box(5)
    print(b.pick("s", 10))
    print(b.pick(2.5, 1))


if __name__ == "__main__":
    main()
