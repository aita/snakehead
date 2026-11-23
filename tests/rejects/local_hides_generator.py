# error: 12:14: local variable gen is used before it is assigned
from typing import Iterator
class Stop(Exception):
    pass


def gen() -> Iterator[int]:
    yield 1


def main() -> None:
    for x in gen():
        print(x)
    gen = 3
    print(gen)


if __name__ == "__main__":
    main()
