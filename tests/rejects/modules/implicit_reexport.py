# error: 2:28: module lib.reexporter imports double but does not re-export it
from lib.reexporter import double


def twice(n: int) -> int:
    return double(n)


def main() -> None:
    print(twice(1))


if __name__ == "__main__":
    main()
