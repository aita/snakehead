# error: 3:12: starred unpacking (first, *rest = xs) is not supported yet
def f(xs: list[int]) -> int:
    first, *rest = xs
    return first + len(rest)


def main() -> None:
    print(f([1, 2]))


if __name__ == "__main__":
    main()
