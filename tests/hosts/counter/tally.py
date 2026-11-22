"""A program against a host API from a C++ header (counter.hpp)."""
from counter import add, label, scale, total

from snakehead import f32


def _square(i: int) -> int:
    return i * i


def main() -> None:
    for i in range(10):
        add(_square(i))
    print("total", total(), total() * total())
    print(label("tally"))
    half = scale(f32(0.5))
    print(half, scale(f32(0.1)), half * 2.0)


if __name__ == "__main__":
    main()
