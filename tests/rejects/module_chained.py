# error: 2:1: module variable A: only constants (NAME: Final = ...) are supported yet
A = B = 3


def main() -> None:
    print(A, B)


if __name__ == "__main__":
    main()
