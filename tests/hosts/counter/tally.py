"""A program against a host API from a C++ header (counter.hpp)."""
from counter import add, label, total


def _square(i: int) -> int:
    return i * i


def main() -> None:
    for i in range(10):
        add(_square(i))
    print("total", total(), total() * total())
    print(label("tally"))


if __name__ == "__main__":
    main()
