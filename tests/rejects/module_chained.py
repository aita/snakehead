# error: 2:1: module variable A: a chained or tuple assignment at module level is not supported yet
A = B = 3


def main() -> None:
    print(A, B)


if __name__ == "__main__":
    main()
