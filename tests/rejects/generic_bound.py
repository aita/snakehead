# error: 7:11: T would be str, which does not meet its bound int
def f[T: int](x: T) -> T:
    return x


def main() -> None:
    print(f("a"))


if __name__ == "__main__":
    main()
