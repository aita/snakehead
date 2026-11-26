# error: 3:12: type comments are not supported: write an annotation
def f() -> int:
    x = 1  # type: str
    return x


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
