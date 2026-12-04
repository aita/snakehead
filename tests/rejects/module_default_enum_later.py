# error: 3:1: the def statement of f uses Color, which is defined only later in the module's top (line 10)
# CPython raises NameError when the def runs: Color is defined below
def f(c: "Color" = Color.RED) -> int:
    return c.value


from enum import Enum  # noqa: E402


class Color(Enum):
    RED = 1


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
