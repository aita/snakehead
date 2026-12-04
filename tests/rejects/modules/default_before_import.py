# error: 3:1: the def statement of f uses consts, which the import at line 7 binds only later
# CPython raises NameError when the def runs: consts is imported below
def f(x: int = consts.C) -> int:
    return x


from lib import consts  # noqa: E402


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
