# error: 3:17: is not supported: snakehead checks every line
def f() -> int:
    x: int = 1  # type: ignore
    return x


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
