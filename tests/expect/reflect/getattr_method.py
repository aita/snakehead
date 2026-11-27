# expect: TypeError: 'hit' is a method: getattr() of a method (the bound method) is reflection's step 3
# expect-line: 19
"""section 6: getattr() of a method's name gives CPython's bound method; compiled code
faults until step 3 (R5). hasattr() of it is True on both sides."""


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
