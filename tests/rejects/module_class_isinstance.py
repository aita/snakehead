# error: 11:1: f() uses L, which is defined only later in the module's top (line 14)
class B:
    pass


def f(x: B) -> bool:
    return isinstance(x, L)


# CPython raises NameError here: isinstance() names L, defined below
R = f(B())


class L(B):
    pass


def main() -> None:
    print(R)


if __name__ == "__main__":
    main()
