# error: 7:11: comparing tuple[int, int] and tuple[float, float] is not supported yet


def main() -> None:
    a = (1, 2)
    b = (1.0, 2.0)
    print(a < b)


if __name__ == "__main__":
    main()
