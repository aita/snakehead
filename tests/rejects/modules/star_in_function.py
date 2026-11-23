# error: 3:5: from lib.helpers import * is allowed only at the top of a module
def twice(n: int) -> int:
    from lib.helpers import *
    return double(n)


def main() -> None:
    print(twice(1))


if __name__ == "__main__":
    main()
