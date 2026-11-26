# error: 1:1: tuple needs its type arguments
def f(t: 'tuple') -> int:
    return 1


def main() -> None:
    print(f((1, 2)))


if __name__ == "__main__":
    main()
