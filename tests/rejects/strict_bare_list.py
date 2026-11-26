# error: 2:11: list needs its type arguments: write list[T]
def f(xs: list) -> int:
    return len(xs)


def main() -> None:
    print(f([1]))


if __name__ == "__main__":
    main()
