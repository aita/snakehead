# expect: 'hit' is a method of 'Enemy': getattr() of a method, the bound method, is not supported yet
# expect-line: 20
"""SPEC.md 4.3 row 17: getattr() of a method's name gives CPython's bound method; compiled code
stops with the fatal error "a value the subset cannot represent" until reflection's step 3
(R5). hasattr() of it is True on both sides."""


class Enemy:
    def __init__(self) -> None:
        self.hp = 3

    def hit(self) -> None:
        self.hp -= 1


def main() -> None:
    e = Enemy()
    for name in ["hp", "hit"]:
        print(name, hasattr(e, name))
    m = getattr(e, "hi" + "t")
    print(m is None)


if __name__ == "__main__":
    main()
