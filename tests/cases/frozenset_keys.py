"""frozensets of nested tuples compared and used as keys, inside lists and dicts too, and
fixed-width keys (specification 3.4), as CPython compares them."""
from snakehead.types import i32


def main() -> None:
    a = frozenset([((1, 2), 3), ((0, 1), 2)])
    b = frozenset([((0, 1), 2), ((1, 2), 3)])
    print(a == b, [a] == [b], {a: 1} == {b: 1}, len(a))
    keys = {i32(3): "x", i32(-1): "y"}
    print(keys, keys[i32(3)], frozenset([i32(1)]) == frozenset([i32(1)]))


if __name__ == "__main__":
    main()
