# error: 3:5: cannot write the type of f: the function stored there is called with several types
def doubled[T: (int, float)](xs: list[T]) -> list[T]:
    f = lambda v: v * 2
    return [f(x) for x in xs]


def main() -> None:
    print(doubled([1, 2, 3]))
    print(doubled([0.5, 1.5]))


if __name__ == "__main__":
    main()
