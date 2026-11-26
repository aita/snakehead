# error: 6:12: module lib.reexporter imports double but does not re-export it
import lib.reexporter


def twice(n: int) -> int:
    return lib.reexporter.double(n)


def main() -> None:
    print(twice(1))


if __name__ == "__main__":
    main()
