# error: 3:31: enumerate()'s start must be an int
def f(xs: list[int]) -> None:
    for i, x in enumerate(xs, 1.5):
        print(i, x)


def main() -> None:
    f([1])


if __name__ == "__main__":
    main()
