# error: 11:27: expected int, got None
from functools import reduce


def add(a: int, b: int) -> int:
    return a + b


def main() -> None:
    xs: list[int] = [1, 2]
    print(reduce(add, xs, None))


if __name__ == "__main__":
    main()
