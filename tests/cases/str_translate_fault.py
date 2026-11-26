"""A translate table mapping to a code point beyond range(0x110000): the ValueError CPython
raises, at the translate."""


def table(n: int) -> dict[int, int]:
    return {ord("a"): ord("b"), ord("z"): n}


def main() -> None:
    print("abc".translate(table(0x110000)))
    print("xyz".translate(table(0x110000)))


if __name__ == "__main__":
    main()
