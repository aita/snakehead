"""A program against a host API from a C++ header (counter.hpp)."""
from counter import add, label, scale, share, total

from snakehead.types import f32


def _square(i: int) -> int:
    return i * i


def main() -> None:
    for i in range(10):
        add(_square(i))
    print("total", total(), total() * total())
    print(label("tally"))
    half = scale(f32(0.5))
    print(half, scale(f32(0.1)), half * 2.0)
    print(share(5))
    try:
        add(2**70)   # past the host's std::int64_t: an OverflowError, and add is not entered
    except OverflowError as e:
        print("OverflowError:", e, total())
    print(share(0))   # the host reports a ZeroDivisionError, raised at this line


if __name__ == "__main__":
    main()
