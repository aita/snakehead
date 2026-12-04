# error: 6:16: module variable LIMIT read where the def or class statement runs
LIMIT = 10


# CPython reads LIMIT when the def runs: not supported yet
def f(n: int = LIMIT) -> int:
    return n


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
