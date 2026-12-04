# error: 3:17: zip() takes no keyword arguments here (strict= is not supported yet)
def f(xs: list[int], ys: list[str]) -> None:
    for a, b in zip(xs, ys, strict=True):
        print(a, b)


def main() -> None:
    f([1], ["a"])


if __name__ == "__main__":
    main()
