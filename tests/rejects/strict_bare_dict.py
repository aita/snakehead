# error: 3:8: dict needs its type arguments: write dict[K, V]
def f() -> None:
    d: dict = {}
    del d


def main() -> None:
    f()


if __name__ == "__main__":
    main()
