"""A C++ line over the width is broken at an argument list, never inside a string literal: the
literals here hold brackets with commas, quotes and escapes, on lines long enough to be wrapped."""


def show(a: str, b: str) -> None:
    print(a + b)


def main() -> None:
    print("a message long enough to pass the C++ line width of one hundred columns (here, say)")
    print("a message long enough to pass the C++ line width of one hundred columns {here, say} ok")
    print("a message long enough to pass the C++ line width of one hundred columns \"(here, say)\" ok")
    show("a message long enough to pass the C++ line width of one hundred (here, say, so)", "(x, y)")
    show("a message long enough to pass the C++ line width of one hundred columns ((here, say)", ")")


if __name__ == "__main__":
    main()
